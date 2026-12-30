// hsdevices: per-device control of the hotspot. While sharing runs, every two seconds, it looks up which
// device has which address and keeps the kernel's packet filter (pf) in line with what was set per device
// (Shared/OKHotspot.h):
//
//   data use     a "no dummynet" rule per device and direction, which does nothing but count bytes
//   speed limit  the same rule with a dummynet pipe of that bandwidth instead
//   blocking     "block return quick" ahead of everything else, for what the device sends to the internet, and
//                for new connections to this phone (its proxy and DNS would be a way around)
//   VPN          a list for pftun of whose traffic to take
//
// The rules sit in the main ruleset, apart from misd's and pftun's own; both kinds find their packets by the
// device's address, so a new address is followed within two seconds. Local traffic isn't counted.
//
// usage: hsdevices run | clear | status
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/pfvar.h>
#include <netinet/in.h>
#include <netinet/in_systm.h>
#include <netinet/ip.h>
#include <netinet/icmp6.h>
#include <netinet/ip_icmp.h>
#include <netinet/tcp.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>
#import "clients.h"
#import "../../Shared/OKHotspot.h"
#import "../../Shared/OKRelay.h"

// SystemConfiguration, which the iOS SDK marks unavailable.
typedef const struct __SCDynamicStore *SCDynamicStoreRef;
extern SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef, CFStringRef name, void (*changed)(SCDynamicStoreRef, CFArrayRef, void *), void *context);
extern Boolean SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef, CFArrayRef keys, CFArrayRef patterns);
extern Boolean SCDynamicStoreSetDispatchQueue(SCDynamicStoreRef, dispatch_queue_t);

#define TICK    2.0
#define SAVE    60            // seconds between saves nobody waits for
#define FORGET  (90 * 86400)
#define AWAY    (20 * 60)     // a device without IPv4 is gone after this long without traffic: as the ARP table has it
#define PIPES   42000         // our pipes are numbered from here
#define PROXY   1080          // socksd.py; OK_RELAY_PORT is the other one
#define BRIDGE  "bridge100"
#define PREFIX  "okd "        // of our rules' labels: "okd <what> <address> <pipe>"

static int hPF = -1;
static NSDictionary *hPrefs;
static NSMutableDictionary<NSString *, NSMutableDictionary *> *hUse;       // as in OK_HSUSAGE_PATH
static NSMutableDictionary<NSString *, NSNumber *> *hCounted;              // rule label -> bytes at the last look
static NSMutableDictionary<NSString *, NSString *> *hOwner;                // rule label -> MAC
static NSMutableDictionary<NSString *, NSNumber *> *hSlots;                // MAC -> its pipes
static NSMutableDictionary<NSNumber *, NSNumber *> *hPipes;                // pipe -> kbit/s it's set to
static BOOL hOn, hDirty, hFirst;   // hFirst: never ran before, so whoever is here already isn't new
static CFAbsoluteTime hLast, hSaved, hWatched;
static dispatch_source_t hTimer;

static void HLog(NSString *m) {
    char t[32];
    time_t now = time(NULL);
    struct tm tm;
    strftime(t, sizeof t, "%F %T", localtime_r(&now, &tm));
    printf("%s %s\n", t, m.UTF8String);
    fflush(stdout);
}

#pragma mark - pf

// pf only looks at packets while someone wants it on. iOS does for its NAT; don't depend on that.
static uint64_t hToken;
static void HEnable(BOOL on) {
    if (on && !hToken) { if (ioctl(hPF, DIOCSTARTREF, &hToken) < 0) { hToken = 0; HLog([NSString stringWithFormat:@"pf can't be turned on: %s", strerror(errno)]); } }
    if (!on && hToken) {
        struct pfioc_remove_token t = { .token_value = hToken };
        ioctl(hPF, DIOCSTOPREF, &t);
        hToken = 0;
    }
}

@interface HRule : NSObject {
@public
    struct pf_rule r;
}
@property (copy) NSString *label, *mac, *ip;
@end
@implementation HRule
@end

static void HAddress(struct pf_rule_addr *to, sa_family_t af, NSString *ip, int bits, BOOL neg) {
    to->addr.type = PF_ADDR_ADDRMASK;
    to->neg = neg;
    inet_pton(af, ip.UTF8String, &to->addr.v.a.addr);
    for (int i = 0; i < (af == AF_INET ? 1 : 4); i++) {
        int b = bits - 32 * i;
        to->addr.v.a.mask.addr32[i] = b >= 32 ? 0xffffffffu : b <= 0 ? 0 : htonl(0xffffffffu << (32 - b));
    }
}

static HRule *HMake(int action, int direction, sa_family_t af, NSString *label, NSString *mac, NSString *ip) {
    HRule *h = [HRule new];
    h.label = label;
    h.mac = mac;
    h.ip = ip;
    h->r.action = action;
    h->r.direction = direction;
    h->r.af = af;
    h->r.quick = 1;
    strlcpy(h->r.ifname, BRIDGE, sizeof h->r.ifname);
    strlcpy(h->r.label, label.UTF8String, sizeof h->r.label);
    if (action == PF_DROP) {
        h->r.rule_flag = PFRULE_RETURN;   // an answer, so the device doesn't wait for one
        h->r.return_icmp = (ICMP_UNREACH << 8) | 13;   // administratively prohibited
        h->r.return_icmp6 = (ICMP6_DST_UNREACH << 8) | ICMP6_DST_UNREACH_ADMIN;
    }
    return h;
}

// Our rules in the filter (PF_DROP) or dummynet (PF_DUMMYNET) list: label -> bytes. nil if pf can't be read.
static NSDictionary *HRead(int kind) {
    struct pfioc_rule q = { 0 };
    q.rule.action = kind;
    if (ioctl(hPF, DIOCGETRULES, &q) < 0) return nil;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (unsigned i = 0; i < q.nr; i++) {
        struct pfioc_rule r = { 0 };
        r.ticket = q.ticket;
        r.nr = i;
        r.rule.action = kind;
        if (ioctl(hPF, DIOCGETRULE, &r) < 0) return nil;   // someone changed them just now: next time
        if (!strncmp(r.rule.label, PREFIX, strlen(PREFIX))) d[@(r.rule.label)] = @(r.rule.bytes[0] + r.rule.bytes[1]);
    }
    return d;
}

static BOOL HAdd(HRule *h) {
    struct pfioc_pooladdr pp = { 0 };
    if (ioctl(hPF, DIOCBEGINADDRS, &pp) < 0) return NO;
    struct pfioc_rule q = { 0 };
    q.rule.action = h->r.action;
    if (ioctl(hPF, DIOCGETRULES, &q) < 0) return NO;
    struct pfioc_rule a = { 0 };
    a.action = PF_CHANGE_ADD_HEAD;
    a.ticket = q.ticket;
    a.pool_ticket = pp.ticket;
    a.rule = h->r;
    if (ioctl(hPF, DIOCCHANGERULE, &a) == 0) return YES;
    HLog([NSString stringWithFormat:@"rule “%@” refused: %s", h.label, strerror(errno)]);
    return NO;
}

// Every rule of ours of this kind that isn't in `keep`.
static void HRemove(int kind, NSSet *keep) {
    for (int guard = 0; guard < 1000; guard++) {   // one at a time: each removal renumbers them
        struct pfioc_rule q = { 0 };
        q.rule.action = kind;
        if (ioctl(hPF, DIOCGETRULES, &q) < 0) return;
        BOOL found = NO;
        for (unsigned i = 0; i < q.nr && !found; i++) {
            struct pfioc_rule r = { 0 };
            r.ticket = q.ticket;
            r.nr = i;
            r.rule.action = kind;
            if (ioctl(hPF, DIOCGETRULE, &r) < 0) return;
            if (strncmp(r.rule.label, PREFIX, strlen(PREFIX)) || [keep containsObject:@(r.rule.label)]) continue;
            found = YES;
            struct pfioc_rule d = { 0 };
            d.action = PF_CHANGE_REMOVE;
            d.ticket = q.ticket;
            d.nr = i;
            d.rule.action = kind;
            if (ioctl(hPF, DIOCCHANGERULE, &d) < 0) return;
        }
        if (!found) return;
    }
}

// Open connections go on past new rules until pf forgets them.
static void HKill(NSString *ip) {
    struct pfioc_state_kill k = { 0 };
    k.psk_af = [ip containsString:@":"] ? AF_INET6 : AF_INET;
    HAddress((struct pf_rule_addr *)&k.psk_src, k.psk_af, ip, k.psk_af == AF_INET ? 32 : 128, NO);
    ioctl(hPF, DIOCKILLSTATES, &k);
}

#pragma mark - Pipes

// struct dn_pipe_64 of the kernel's netinet/ip_dummynet.h, which it takes from 64-bit programs; only what we set.
typedef struct __attribute__((packed)) {
    uint64_t next;
    int32_t number, bandwidth /* bit/s */, delay;
    uint8_t skip1[178 - 20];
    uint16_t flags;
    uint8_t skip2[200 - 180];
    int32_t queue;
    uint8_t skip3[352 - 204];
} HPipe;
_Static_assert(sizeof(HPipe) == 352 && offsetof(HPipe, flags) == 178 && offsetof(HPipe, queue) == 200, "dn_pipe_64");
#define DN_QSIZE_IS_BYTES 0x0008
#define DN_IS_PIPE        0x4000

static BOOL HPipeSet(int number, int kbit) {
    if (kbit && [hPipes[@(number)] intValue] == kbit) return YES;
    int s = socket(AF_INET, SOCK_RAW, IPPROTO_RAW);
    if (s < 0) return NO;
    HPipe p = { 0 };
    p.number = number;
    p.bandwidth = MIN(kbit, 2000000) * 1000;
    p.flags = DN_QSIZE_IS_BYTES;
    // A quarter of a second, and room for a few packets: less makes it stutter, more makes it lag.
    p.queue = MAX(16 * 1024, MIN(1024 * 1024, kbit * 1000 / 8 / 4));
    int r = setsockopt(s, IPPROTO_IP, kbit ? IP_DUMMYNET_CONFIGURE : IP_DUMMYNET_DEL, &p, sizeof p);
    if (r && kbit) HLog([NSString stringWithFormat:@"pipe %d refused: %s", number, strerror(errno)]);
    close(s);
    if (kbit && !r) hPipes[@(number)] = @(kbit); else [hPipes removeObjectForKey:@(number)];
    return r == 0;
}

// Two pipes per device for as long as this runs.
static int HPipeFor(NSString *mac, BOOL down) {
    if (!hSlots[mac]) hSlots[mac] = @(hSlots.count);
    return PIPES + hSlots[mac].intValue % 1000 * 2 + (down ? 1 : 0);
}

#pragma mark - Asking

// An alert over whatever is on the screen, the Lock Screen too. `done` gets 0 for the first button, 1 for the
// second. One per device; without a title the one it has goes, because the question was settled elsewhere.
static void HAsk(NSString *mac, NSString *title, NSString *text, NSString *first, NSString *second, void (^done)(int button)) {
    static CFTypeRef (*create)(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *, CFDictionaryRef);
    static SInt32 (*receive)(CFTypeRef, CFTimeInterval, CFOptionFlags *), (*cancel)(CFTypeRef);
    static NSMutableDictionary *asking;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        create = dlsym(RTLD_DEFAULT, "CFUserNotificationCreate");
        receive = dlsym(RTLD_DEFAULT, "CFUserNotificationReceiveResponse");
        cancel = dlsym(RTLD_DEFAULT, "CFUserNotificationCancel");
        asking = [NSMutableDictionary dictionary];
    });
    if (!create || !receive || !cancel) return;
    if (asking[mac]) { cancel((__bridge CFTypeRef)asking[mac]); [asking removeObjectForKey:mac]; }
    if (!title) return;
    SInt32 e = 0;
    NSDictionary *d = @{ @"AlertHeader": title, @"AlertMessage": text, @"DefaultButtonTitle": first, @"AlternateButtonTitle": second, @"AlertTopMost": @YES, @"SBUserNotificationAllowLockscreenDismissalKey": @YES };
    id n = CFBridgingRelease(create(NULL, 0, 3 /* plain */, &e, (__bridge CFDictionaryRef)d));
    if (!n) { HLog([NSString stringWithFormat:@"no alert: %d", (int)e]); return; }
    asking[mac] = n;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CFOptionFlags f = 3;
        SInt32 r = receive((__bridge CFTypeRef)n, 0, &f);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (asking[mac] != n) return;
            [asking removeObjectForKey:mac];
            if (r == 0 && (f & 3) < 2) done((int)(f & 3));
        });
    });
}

#pragma mark - The round

static NSString *HNameOf(NSString *mac, NSDictionary *rules) {
    return OKHSName(rules[mac], hUse[mac], [NSDictionary dictionaryWithContentsOfFile:OK_DEVICES_PATH][mac]);
}

static void HSave(void) {
    NSDictionary *d = @{ @"on": @(hOn), @"updated": NSDate.date, @"devices": hUse };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if ([data writeToFile:OK_HSUSAGE_PATH atomically:YES]) lchown(OK_HSUSAGE_PATH.fileSystemRepresentation, 501, 501);
    hSaved = CFAbsoluteTimeGetCurrent();
    hDirty = NO;
    notify_post(OK_NOTIFY_HSUSAGE);
}

static void HVPNList(NSDictionary *rules, NSDictionary<NSString *, NSArray *> *ips) {
    BOOL all = OKBool(hPrefs, @"hotspotVPN");
    NSMutableString *s = [NSMutableString stringWithString:all ? @"except\n" : @"only\n"];
    for (NSString *mac in [ips.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if ([rules[mac][@"vpn"] isEqual:all ? @"off" : @"on"]) for (NSString *ip in ips[mac]) [s appendFormat:@"%@\n", ip];
    if ([s isEqual:[NSString stringWithContentsOfFile:OK_HSVPN_PATH encoding:NSUTF8StringEncoding error:nil]]) return;
    [NSFileManager.defaultManager createDirectoryAtPath:OK_HSVPN_PATH.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [s writeToFile:OK_HSVPN_PATH atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void HAddUse(NSMutableDictionary *u, double up, double down, double seconds) {
    NSString *day = OKHSPeriod(@"day"), *month = OKHSPeriod(@"month");
    if (![u[@"day"] isEqual:day]) { u[@"day"] = day; u[@"dayUp"] = u[@"dayDown"] = @0; }
    if (![u[@"month"] isEqual:month]) { u[@"month"] = month; u[@"monthUp"] = u[@"monthDown"] = @0; }
    for (NSString *k in @[ @"day", @"month" ]) {
        NSString *a = [k stringByAppendingString:@"Up"], *b = [k stringByAppendingString:@"Down"];
        u[a] = @(OKHSNumber(u[a]) + up);
        u[b] = @(OKHSNumber(u[b]) + down);
    }
    u[@"up"] = @(round(up / seconds));
    u[@"down"] = @(round(down / seconds));
    if (up + down > 0) { u[@"seen"] = NSDate.date; hDirty = YES; }
}

static NSString *HPeriod(NSDictionary *rule) { return [rule[@"period"] isEqual:@"month"] ? @"month" : @"day"; }

// Why a device has no internet; nil when it has.
static NSString *HWhy(NSMutableDictionary *u, NSDictionary *rule, BOOL ask) {
    if (u[@"waiting"] && (!ask || rule[@"block"])) [u removeObjectForKey:@"waiting"];
    double limit = OKHSNumber(rule[@"limit"]) * 1e6;
    BOOL spent = limit > 0 && OKHSUsed(u, HPeriod(rule)) >= limit && ![rule[@"over"] isEqual:OKHSPeriod(HPeriod(rule))];
    return [rule[@"block"] boolValue] ? @"you" : u[@"waiting"] ? @"new" : spent ? @"limit" : nil;
}

static void HRound(void) {
    NSString *own = nil;
    NSArray *clients = OKHotspotClients(&own);
    NSDictionary<NSString *, NSArray *> *v6 = OKHotspotIPv6();
    if (!own || !clients || !v6) return;   // not known this time: what's in force stays
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    double seconds = MAX(0.5, now - hLast);
    NSDictionary *have = HRead(PF_DUMMYNET), *blocks = HRead(PF_DROP);
    if (!have || !blocks) return;
    hLast = now;

    // What each device sent and received since the last round, by who had the address then.
    NSMutableDictionary<NSString *, NSNumber *> *up = [NSMutableDictionary dictionary], *down = [NSMutableDictionary dictionary];
    for (NSString *label in have) {
        NSString *mac = hOwner[label];
        double n = OKHSNumber(have[label]), before = [hCounted[label] doubleValue], new = n >= before ? n - before : n;   // less: the rules were loaded again
        hCounted[label] = have[label];
        if (!mac) continue;
        NSMutableDictionary *to = [[label substringFromIndex:strlen(PREFIX)].lowercaseString hasPrefix:@"u"] ? up : down;
        to[mac] = @(OKHSNumber(to[mac]) + new);
    }
    for (NSString *mac in hUse) HAddUse(hUse[mac], up[mac].doubleValue, down[mac].doubleValue, seconds);

    // Who's here.
    NSMutableDictionary *rules = OKHSRules();
    // A device can have several addresses at once (a new lease, or one it gave itself): the rules are for all.
    NSMutableDictionary<NSString *, NSArray *> *v4 = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSDictionary *> *main = [NSMutableDictionary dictionary];   // the one heard from last
    for (NSDictionary *c in clients) {
        NSString *mac = c[@"mac"];
        v4[mac] = [v4[mac] ?: @[] arrayByAddingObject:c[@"ip"]];
        if (!main[mac] || [c[@"expire"] longLongValue] > [main[mac][@"expire"] longLongValue]) main[mac] = c;
    }
    // Some have only IPv6, on networks where the phone itself has no IPv4.
    for (NSString *mac in v6) if (!main[mac]) main[mac] = @{ @"mac": mac, @"ip": v6[mac][0], @"v6": @YES };
    NSMutableSet<NSString *> *here = [NSMutableSet set];
    BOOL ask = OKBool(hPrefs, @"hotspotAskNew"), urgent = NO, joined = NO;
    for (NSString *mac in main) {
        NSDictionary *c = main[mac];
        NSMutableDictionary *u = hUse[mac];
        if (!u || !c[@"v6"] || -[u[@"seen"] timeIntervalSinceNow] < AWAY) [here addObject:mac];
        if (!u) {
            u = hUse[mac] = [@{ @"seen": NSDate.date } mutableCopy];
            HAddUse(u, 0, 0, 1);
            if (ask && !hFirst && !rules[mac][@"block"]) u[@"waiting"] = @YES;
        }
        if (![here containsObject:mac]) continue;
        if ([c[@"name"] length] && ![u[@"name"] isEqual:c[@"name"]]) { u[@"name"] = c[@"name"]; urgent = YES; }
        if (![u[@"here"] boolValue] || ![u[@"ip"] isEqual:c[@"ip"]]) { u[@"here"] = @YES; u[@"ip"] = c[@"ip"]; urgent = joined = YES; if (!c[@"v6"]) u[@"seen"] = NSDate.date; }
    }
    for (NSString *mac in hUse.allKeys) {
        NSMutableDictionary *u = hUse[mac];
        if (![here containsObject:mac] && [u[@"here"] boolValue]) { u[@"here"] = @NO; urgent = YES; }
        // Unblocked, or a new day, while it was away. Reasons to block it are looked at when it's back.
        if (!main[mac] && u[@"why"] && !HWhy(u, rules[mac], ask)) { [u removeObjectForKey:@"why"]; urgent = YES; }
        if (!main[mac] && !rules[mac] && -[u[@"seen"] timeIntervalSinceNow] > FORGET) [hUse removeObjectForKey:mac];
    }

    hFirst = NO;

    // What should apply to them.
    NSMutableArray<HRule *> *shape = [NSMutableArray array], *block = [NSMutableArray array];
    // Changes nothing (what no rule matches passes anyway), but such a packet's bytes would be added to the
    // dummynet rule a second time. This rule gets them instead.
    HRule *rest = HMake(PF_PASS, PF_INOUT, 0, @PREFIX "rest", nil, nil);
    rest->r.quick = 0;
    [block addObject:rest];
    char net[INET_ADDRSTRLEN] = "";
    int bits = 28;
    struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) == 0) {
        for (struct ifaddrs *i = ifs; i; i = i->ifa_next) {
            if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !i->ifa_netmask || strcmp(i->ifa_name, BRIDGE)) continue;
            uint32_t mask = ((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr;
            struct in_addr n = { ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr & mask };
            inet_ntop(AF_INET, &n, net, sizeof net);
            bits = __builtin_popcount(mask);
        }
        freeifaddrs(ifs);
    }
    NSString *hotspot = @(net);
    if (!hotspot.length) return;
    NSMutableArray<NSNumber *> *proxies = [NSMutableArray array];   // ports where the phone fetches things for a device
    if (OKBool(hPrefs, @"hotspotProxy")) [proxies addObject:@PROXY];
    if (OKBool(hPrefs, @"relayEnabled") && OKBool(hPrefs, @"relayLAN")) [proxies addObject:@OK_RELAY_PORT];
    BOOL shared = OKBool(hPrefs, @"hotspotVPN");
    for (NSString *mac in main) {
        NSDictionary *rule = rules[mac];
        NSMutableDictionary *u = hUse[mac];
        NSString *ip = main[mac][@"ip"];
        NSString *period = HPeriod(rule), *why = HWhy(u, rule, ask);
        if (why != u[@"why"] && ![why isEqual:u[@"why"]]) {
            NSString *name = HNameOf(mac, rules);
            HLog([NSString stringWithFormat:@"%@ %@", ip, why ? [@"blocked: " stringByAppendingString:why] : @"allowed"]);
            u[@"why"] = why;
            urgent = YES;
            HAsk(mac, nil, nil, nil, nil, nil);
            if ([why isEqual:@"new"]) HAsk(mac, [NSString stringWithFormat:@"“%@” Joined Your Hotspot", name], [NSString stringWithFormat:@"It has no internet until you allow it.\n%@", ip], @"Allow", @"Don’t Allow", ^(int b) {
                OKHSEdit(mac, ^(NSMutableDictionary *r) { r[@"block"] = b ? @YES : @NO; });
            });
            if ([why isEqual:@"limit"]) HAsk(mac, [NSString stringWithFormat:@"“%@” Reached Its Data Limit", name], [NSString stringWithFormat:@"It used %@ and has no internet until %@.", [NSByteCountFormatter stringFromByteCount:(long long)OKHSUsed(u, period) countStyle:NSByteCountFormatterCountStyleFile], [period isEqual:@"day"] ? @"tomorrow" : @"next month"],
                @"OK", [period isEqual:@"day"] ? @"Allow Today" : @"Allow This Month", ^(int b) { if (b) OKHSEdit(mac, ^(NSMutableDictionary *r) { r[@"over"] = OKHSPeriod(period); }); });
        }
        int rate[2] = { (int)OKHSNumber(rule[@"up"]), (int)OKHSNumber(rule[@"down"]) }, pipes[2];
        for (int d = 0; d < 2; d++) {
            int n = HPipeFor(mac, d);
            pipes[d] = rate[d] > 0 && HPipeSet(n, rate[d]) ? n : 0;
        }
        int upPipe = pipes[0], downPipe = pipes[1];
        HRule *(^count)(NSString *, int, sa_family_t, NSString *) = ^(NSString *what, int d, sa_family_t af, NSString *address) {
            int pipe = d ? downPipe : upPipe;
            HRule *h = HMake(pipe ? PF_DUMMYNET : PF_NODUMMYNET, d ? PF_OUT : PF_IN, af, [NSString stringWithFormat:@PREFIX "%@ %@ %d", what, address, pipe], mac, address);
            h->r.dnpipe = pipe;
            h->r.dntype = pipe ? DN_IS_PIPE : 0;
            HAddress(d ? &h->r.dst : &h->r.src, af, address, af == AF_INET ? 32 : 128, NO);
            [shape addObject:h];
            return h;
        };
        for (NSString *a4 in v4[mac]) {
            HAddress(&count(@"u", 0, AF_INET, a4)->r.dst, AF_INET, hotspot, bits, YES);
            HAddress(&count(@"d", 1, AF_INET, a4)->r.src, AF_INET, hotspot, bits, YES);
            for (NSNumber *port in proxies) for (int d = 0; d < 2; d++) {   // the phone fetches it, but the device used it
                HRule *h = count([NSString stringWithFormat:@"%s%@", d ? "D" : "U", port], d, AF_INET, a4);
                struct pf_rule_addr *a = d ? &h->r.src : &h->r.dst;
                h->r.proto = IPPROTO_TCP;
                HAddress(a, AF_INET, own, 32, NO);
                a->xport.range.op = PF_OP_EQ;
                a->xport.range.port[0] = htons(port.unsignedShortValue);
            }
        }
        for (NSString *a in v6[mac]) {
            HAddress(&count(@"u6", 0, AF_INET6, a)->r.dst, AF_INET6, @"fe80::", 10, YES);
            HAddress(&count(@"d6", 1, AF_INET6, a)->r.src, AF_INET6, @"fe80::", 10, YES);
        }
        HRule *(^stop)(NSString *, sa_family_t, NSString *) = ^(NSString *what, sa_family_t af, NSString *address) {
            HRule *h = HMake(PF_DROP, PF_IN, af, [NSString stringWithFormat:@PREFIX "%@ %@", what, address], mac, address);
            HAddress(&h->r.src, af, address, af == AF_INET ? 32 : 128, NO);
            [block addObject:h];
            return h;
        };
        // The VPN only carries IPv4 (pftun). Devices that use it get no IPv6, which would go around it: with Share
        // VPN on pftun refuses it for everyone, and the ones set to never use the VPN are let past here.
        BOOL never = shared && [rule[@"vpn"] isEqual:@"off"], always = !shared && [rule[@"vpn"] isEqual:@"on"];
        if (!why) {
            if (never || always) for (NSString *a in v6[mac]) {
                HRule *h = never ? HMake(PF_PASS, PF_IN, AF_INET6, [NSString stringWithFormat:@PREFIX "pass6 %@", a], nil, a) : stop(@"vpn6", AF_INET6, a);
                if (never) { HAddress(&h->r.src, AF_INET6, a, 128, NO); [block addObject:h]; }
                HAddress(&h->r.dst, AF_INET6, @"fe80::", 10, YES);
            }
            continue;
        }
        for (NSString *a4 in v4[mac]) {
            HAddress(&stop(@"block", AF_INET, a4)->r.dst, AF_INET, hotspot, bits, YES);
            HRule *t = stop(@"tcp", AF_INET, a4);
            t->r.proto = IPPROTO_TCP;
            t->r.flags = TH_SYN;               // new ones only: answers to what this phone asks it still get through
            t->r.flagset = TH_SYN | TH_ACK;
            HAddress(&t->r.dst, AF_INET, own, 32, NO);
            for (NSNumber *port in proxies) {   // what it already has open there too
                HRule *p = stop([@"proxy" stringByAppendingString:port.stringValue], AF_INET, a4);
                p->r.proto = IPPROTO_TCP;
                HAddress(&p->r.dst, AF_INET, own, 32, NO);
                p->r.dst.xport.range.op = PF_OP_EQ;
                p->r.dst.xport.range.port[0] = htons(port.unsignedShortValue);
            }
            HRule *n = stop(@"dns", AF_INET, a4);
            n->r.proto = IPPROTO_UDP;
            HAddress(&n->r.dst, AF_INET, own, 32, NO);
            n->r.dst.xport.range.op = PF_OP_EQ;
            n->r.dst.xport.range.port[0] = htons(53);
        }
        for (NSString *a in v6[mac]) HAddress(&stop(@"block6", AF_INET6, a)->r.dst, AF_INET6, @"fe80::", 10, YES);
    }

    // Make pf match, touching only what differs.
    for (NSArray *k in @[ @[ @(PF_DUMMYNET), shape, have ], @[ @(PF_DROP), block, blocks ] ]) {
        NSMutableSet *want = [NSMutableSet set];
        for (HRule *h in k[1]) [want addObject:h.label];
        NSSet *old = [NSSet setWithArray:[k[2] allKeys]];
        if (![old isSubsetOfSet:want]) HRemove([k[0] intValue], want);
        for (HRule *h in k[1]) {
            if (h.mac && h->r.action != PF_DROP) hOwner[h.label] = h.mac;
            if ([old containsObject:h.label]) continue;
            [hCounted removeObjectForKey:h.label];
            if (HAdd(h) && h->r.action == PF_DROP) HKill(h.ip);
        }
        if ([k[0] intValue] == PF_DUMMYNET) for (NSString *l in hOwner.allKeys) if (![want containsObject:l]) { [hOwner removeObjectForKey:l]; [hCounted removeObjectForKey:l]; }
    }
    HVPNList(rules, v4);
    if (joined) notify_post(OK_NOTIFY_HSJOINED);
    if (urgent || now - hWatched < OK_HSWATCH || (hDirty && now - hSaved > SAVE)) HSave();
}

static void HClear(void) {
    HRemove(PF_DUMMYNET, nil);
    HRemove(PF_DROP, nil);
    for (NSNumber *n in hPipes.allKeys) HPipeSet(n.intValue, 0);
}

// Work only while there's a hotspot.
static void HCheck(void) {
    NSString *own = nil;
    OKHotspotClients(&own);
    if (hOn == (own != nil)) return;
    hOn = own != nil;
    HLog(hOn ? @"hotspot on" : @"hotspot off");
    if (hTimer) { dispatch_source_cancel(hTimer); hTimer = nil; }
    [hCounted removeAllObjects];
    HEnable(hOn);
    if (hOn) { HPipeSet(PIPES - 1, 1000); HPipeSet(PIPES - 1, 0); }   // the kernel looks at no dummynet rule before the first pipe
    if (!hOn) {
        HClear();
        for (NSString *mac in hUse) { HAsk(mac, nil, nil, nil, nil, nil); hUse[mac][@"here"] = @NO; [hUse[mac] removeObjectForKey:@"why"]; hUse[mac][@"up"] = hUse[mac][@"down"] = @0; }
        HSave();
        return;
    }
    hLast = CFAbsoluteTimeGetCurrent();
    hTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(hTimer, DISPATCH_TIME_NOW, (uint64_t)(TICK * NSEC_PER_SEC), NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(hTimer, ^{ @autoreleasepool { HRound(); } });
    dispatch_resume(hTimer);
}

static void HChanged(SCDynamicStoreRef s, CFArrayRef keys, void *info) { @autoreleasepool { HCheck(); } }

static int HRun(void) {
    hPrefs = OKReadPrefs();
    hUse = [NSMutableDictionary dictionary];
    hCounted = [NSMutableDictionary dictionary];
    hOwner = [NSMutableDictionary dictionary];
    hSlots = [NSMutableDictionary dictionary];
    hPipes = [NSMutableDictionary dictionary];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:OK_HSUSAGE_PATH][@"devices"];
    for (NSString *mac in [old isKindOfClass:NSDictionary.class] ? old : @{}) {
        hUse[mac] = [old[mac] mutableCopy];
        hUse[mac][@"here"] = @NO;
        [hUse[mac] removeObjectForKey:@"why"];   // decided again, and asked again: an alert of an earlier run is gone
    }
    hFirst = !old;
    HClear();   // left by one that was killed
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t term = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(term, ^{ HClear(); HEnable(NO); HSave(); exit(0); });
    dispatch_resume(term);
    int t;
    dispatch_queue_t q = dispatch_get_main_queue();
    void (^again)(int) = ^(int x) { @autoreleasepool { hPrefs = OKReadPrefs(); if (hOn) HRound(); } };
    notify_register_dispatch(OK_NOTIFY_APPLY, &t, q, again);
    notify_register_dispatch(OK_NOTIFY_HSRULES, &t, q, again);
    notify_register_dispatch(OK_NOTIFY_HSWATCH, &t, q, ^(int x) { hWatched = CFAbsoluteTimeGetCurrent(); });
    SCDynamicStoreRef store = SCDynamicStoreCreate(NULL, CFSTR("okasikit-hsdevices"), HChanged, NULL);
    if (store) {
        SCDynamicStoreSetNotificationKeys(store, (__bridge CFArrayRef)@[ @"State:/Network/Interface" ], (__bridge CFArrayRef)@[ @"State:/Network/Interface/" BRIDGE "/.*" ]);
        SCDynamicStoreSetDispatchQueue(store, q);
    }
    HLog(@"started");
    HCheck();
    HSave();
    // In case a change goes by unseen.
    dispatch_source_t slow = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(slow, DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC, 10 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(slow, ^{ @autoreleasepool { HCheck(); } });
    dispatch_resume(slow);
    CFRunLoopRun();
    return 0;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        NSString *cmd = argc > 1 ? @(argv[1]) : @"";
        hPF = open("/dev/pf", O_RDWR);
        if (hPF < 0) { perror("/dev/pf"); return 1; }
        if ([cmd isEqual:@"run"]) return HRun();
        if ([cmd isEqual:@"clear"]) { HClear(); return 0; }
        if ([cmd isEqual:@"status"]) {
            for (NSNumber *k in @[ @(PF_DUMMYNET), @(PF_DROP) ]) {
                NSDictionary *d = HRead(k.intValue);
                if (!d) perror("pf");
                for (NSString *l in d) printf("%s  %s bytes\n", l.UTF8String, [d[l] stringValue].UTF8String);
            }
            return 0;
        }
        fprintf(stderr, "usage: hsdevices run | clear | status\n");
        return 2;
    }
}
