// The web dashboard: a small HTTP server for the page in web/.
//
// okctl starts it (Remote Access → Web Dashboard). It listens on the phone's
// own address only, where Tailscale delivers what arrives for this port, and on
// the local network when that's allowed too. It runs as mobile, without okctl's
// entitlements: it reads the files okctl writes for the Settings pane, and
// changes settings the way the pane does.
//
// usage: okasikit-dashboard local|lan [port], or reset (puts back what a crashed one left changed)
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <notify.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include "../../Shared/OKPrefs.h"
#include "../../Shared/OKRelay.h"
#include "../../Shared/OKDNS.h"
#include "../../Shared/OKHistory.h"
#import "screen.h"
#import "control.h"
#include "pause.h"
#import "video.h"
#import "../../Shared/OKHotspot.h"

extern char **environ;

#define WEB_DIR   @"/var/jb/usr/share/okasikit/dashboard"
#define PANE_DIR  @"/var/jb/Library/PreferenceBundles/OkasiKitPrefs.bundle"
#define LOG_DIR   @"/var/jb/var/log"
#define SESSION_LIFE (7 * 86400)
#define MAX_CONNECTIONS 48
#define MAX_PER_PEER 16           // so that one can't keep the others out
#define HEAD_TIME 6               // seconds for a whole request to arrive
#define MAX_VIEWERS 2
#define MAX_CONTROLS 4
#define IN_USE 60                 // seconds after the last request that count as using the iPhone

static void DLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void DLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    char when[32];
    time_t t = time(NULL);
    struct tm tm;
    strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime_r(&t, &tm));
    fprintf(stderr, "%s %s\n", when, m.UTF8String);
}

#pragma mark - Requests and answers


@interface DRequest : NSObject
@property NSString *method, *path, *host, *origin, *cookie, *peer, *socketKey;
@property NSDictionary<NSString *, NSString *> *query;
@property NSData *body;
@property NSUInteger length;
@end
@implementation DRequest
- (NSDictionary *)json {
    id o = self.body.length ? [NSJSONSerialization JSONObjectWithData:self.body options:0 error:nil] : nil;
    return [o isKindOfClass:NSDictionary.class] ? o : @{};
}
@end

static BOOL DSend(int fd, const void *p, size_t n) {
    while (n) {
        ssize_t w = send(fd, p, n, 0);
        if (w < 0 && errno == EINTR) continue;
        if (w <= 0) return NO;
        p = (const char *)p + w; n -= (size_t)w;
    }
    return YES;
}

static BOOL DHead(int fd, int code, NSString *type, long long length, NSString *extra) {
    NSString *reason = @{ @200: @"OK", @204: @"No Content", @400: @"Bad Request", @401: @"Unauthorized", @403: @"Forbidden", @404: @"Not Found",
                          @405: @"Method Not Allowed", @413: @"Too Large", @429: @"Too Many Requests", @500: @"Error", @501: @"Not Implemented", @503: @"Unavailable" }[@(code)] ?: @"Error";
    NSMutableString *h = [NSMutableString stringWithFormat:@"HTTP/1.1 %d %@\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
                          "X-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\nCross-Origin-Resource-Policy: same-origin\r\n"
                          "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src blob:; connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'\r\n"
                          "Content-Type: %@\r\n", code, reason, type];
    if (length >= 0) [h appendFormat:@"Content-Length: %lld\r\n", length];
    [h appendFormat:@"%@\r\n", extra ?: @""];
    return DSend(fd, h.UTF8String, strlen(h.UTF8String));
}

static void DAnswer(int fd, int code, NSString *type, NSData *body, NSString *extra) {
    if (DHead(fd, code, type, (long long)body.length, extra)) DSend(fd, body.bytes, body.length);
}

static void DJSON(int fd, int code, id object) {
    DAnswer(fd, code, @"application/json", [NSJSONSerialization dataWithJSONObject:object options:0 error:nil] ?: [NSData data], nil);
}

static void DError(int fd, int code, NSString *text) { DJSON(fd, code, @{ @"error": text }); }

// One request per connection. nil: not HTTP, or too large.
static DRequest *DRead(int fd) {
    NSMutableData *d = [NSMutableData data];
    char buf[4096];
    NSRange end = { NSNotFound, 0 };
    NSData *mark = [NSData dataWithBytes:"\r\n\r\n" length:4];
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + HEAD_TIME;
    while (end.location == NSNotFound) {
        if (d.length > 16384 || CFAbsoluteTimeGetCurrent() > until) return nil;
        ssize_t n = recv(fd, buf, sizeof buf, 0);
        if (n <= 0) return nil;
        [d appendBytes:buf length:(NSUInteger)n];
        end = [d rangeOfData:mark options:0 range:NSMakeRange(0, d.length)];
    }
    NSString *head = [[NSString alloc] initWithData:[d subdataWithRange:NSMakeRange(0, end.location)] encoding:NSISOLatin1StringEncoding];
    NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"], *first = [lines[0] componentsSeparatedByString:@" "];
    if (first.count != 3 || ![first[1] hasPrefix:@"/"]) return nil;
    DRequest *r = [DRequest new];
    r.method = first[0];
    NSRange q = [first[1] rangeOfString:@"?"];
    r.path = q.location == NSNotFound ? first[1] : [first[1] substringToIndex:q.location];
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    if (q.location != NSNotFound)
        for (NSString *kv in [[first[1] substringFromIndex:q.location + 1] componentsSeparatedByString:@"&"]) {
            NSRange e = [kv rangeOfString:@"="];
            if (e.location != NSNotFound) query[[kv substringToIndex:e.location]] = [kv substringFromIndex:e.location + 1].stringByRemovingPercentEncoding ?: @"";
        }
    r.query = query;
    for (NSUInteger i = 1; i < lines.count; i++) {
        NSRange c = [lines[i] rangeOfString:@":"];
        if (c.location == NSNotFound) continue;
        NSString *k = [lines[i] substringToIndex:c.location].lowercaseString;
        NSString *v = [[lines[i] substringFromIndex:c.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([k isEqual:@"host"]) r.host = v;
        else if ([k isEqual:@"origin"]) r.origin = v;
        else if ([k isEqual:@"cookie"]) r.cookie = v;
        else if ([k isEqual:@"sec-websocket-key"]) r.socketKey = v;
        else if ([k isEqual:@"content-length"]) r.length = (NSUInteger)MAX(0, v.longLongValue);
        else if ([k isEqual:@"transfer-encoding"]) return nil;
    }
    if (r.length > 65536) return nil;
    NSMutableData *body = [[d subdataWithRange:NSMakeRange(NSMaxRange(end), d.length - NSMaxRange(end))] mutableCopy];
    while (body.length < r.length) {
        if (CFAbsoluteTimeGetCurrent() > until) return nil;
        ssize_t n = recv(fd, buf, MIN(sizeof buf, r.length - body.length), 0);
        if (n <= 0) return nil;
        [body appendBytes:buf length:(NSUInteger)n];
    }
    r.body = body;
    return r;
}

#pragma mark - Logging in

static NSMutableDictionary<NSString *, NSDate *> *gSessions;   // cookie: valid until
static NSString *gPassword;       // the stored hash
static NSString *gPasswordIs;     // the setting that says which one
static BOOL gScreenAllowed, gControlAllowed;
static NSMutableDictionary<NSNumber *, NSString *> *gControls;   // open control sockets: their session
// Wrong passwords per address, so that one who guesses doesn't lock the others out. Everything through
// Tailscale counts as one: tailscaled passes it on from this phone's own address.
@interface DTries : NSObject
@property int n;
@property CFAbsoluteTime last, until;
@end
@implementation DTries
@end
static NSMutableDictionary<NSString *, DTries *> *gTries;
static NSObject *gLock;
static NSCountedSet<NSString *> *gOpen;   // connections by address

static NSString *DSession(DRequest *r) {
    for (NSString *c in [r.cookie componentsSeparatedByString:@";"]) {
        NSString *t = [c stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (![t hasPrefix:@"okasikit="]) continue;
        NSString *s = [t substringFromIndex:9];
        @synchronized (gLock) { if (gSessions[s].timeIntervalSinceNow > 0) return s; }
    }
    return nil;
}

// Is this the dashboard's password? Answers the request itself if not, a wrong one with `wrong`.
static BOOL DCheckPassword(int fd, NSString *password, NSString *peer, int wrong) {
    if (![password isKindOfClass:NSString.class] || password.length > 256) { DError(fd, 400, @"No password."); return NO; }
    BOOL ok = NO;
    // One try at a time, and after five wrong ones a growing pause.
    @synchronized (gLock) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        for (NSString *k in gTries.allKeys) if (now - gTries[k].last > 2 * 3600) [gTries removeObjectForKey:k];   // forgotten
        DTries *t = gTries[peer];
        double wait = t.until - now;
        if (wait > 0) { DError(fd, 429, [NSString stringWithFormat:@"Too many wrong passwords. Try again in %.0f seconds.", ceil(wait)]); return NO; }
        ok = OKDashCheck(password, gPassword);
        if (ok) [gTries removeObjectForKey:peer];
        else {
            if (!t) t = gTries[peer] = [DTries new];
            t.last = CFAbsoluteTimeGetCurrent();
            if (++t.n >= 5) {
                double pause = MIN(900, 30 * pow(2, t.n - 5));
                t.until = t.last + pause;
                DLog(@"%d wrong passwords from %@: locked for %.0f s", t.n, peer, pause);
            }
        }
    }
    if (!ok) DError(fd, wrong, @"Wrong password.");
    return ok;
}

static void DLogin(int fd, DRequest *r) {
    if (!DCheckPassword(fd, r.json[@"password"], r.peer, 401)) return;
    uint8_t b[32];
    arc4random_buf(b, sizeof b);
    NSString *s = OKDashHex(b, sizeof b);
    @synchronized (gLock) {
        for (NSString *k in gSessions.allKeys) if (gSessions[k].timeIntervalSinceNow <= 0) [gSessions removeObjectForKey:k];
        gSessions[s] = [NSDate dateWithTimeIntervalSinceNow:SESSION_LIFE];
    }
    DLog(@"logged in from %@", r.peer);
    DAnswer(fd, 200, @"application/json", [@"{}" dataUsingEncoding:NSUTF8StringEncoding],
            [NSString stringWithFormat:@"Set-Cookie: okasikit=%@; Path=/; HttpOnly; SameSite=Strict; Max-Age=%d\r\n", s, SESSION_LIFE]);
}

// After a logout, a new password, or Remote Control being turned off: with gLock.
static void DDropControls(void) {
    for (NSNumber *fd in gControls) if (!gControlAllowed || gSessions[gControls[fd]].timeIntervalSinceNow <= 0) shutdown(fd.intValue, SHUT_RDWR);
}

static void DUnused(void);
static void DLoadPrefs(void) {
    NSDictionary *p = OKReadPrefs();
    NSString *is = [p[@"dashPassword"] isKindOfClass:NSString.class] ? p[@"dashPassword"] : @"";
    @synchronized (gLock) {
        if (![is isEqual:gPasswordIs]) {
            if (gPasswordIs) [gSessions removeAllObjects];   // a new password logs everyone out
            gPassword = is.length ? OKDashStored() : @"";
            gPasswordIs = is;
        }
        gControlAllowed = OKBool(p, @"dashControl");
        gScreenAllowed = gControlAllowed || OKBool(p, @"dashScreen");   // who may use it may see it
        DDropControls();
    }
    if (!gControlAllowed) DUnused();
}

#pragma mark - Status

static NSDictionary *DPlist(NSString *path) { return [NSDictionary dictionaryWithContentsOfFile:path] ?: @{}; }
static id DStr(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }
static id DNum(id v) { return [v isKindOfClass:NSNumber.class] ? v : @0; }

static NSString *DDeviceName(void) {
    CFStringRef n = CFPreferencesCopyValue(CFSTR("UserAssignedDeviceName"), CFSTR("com.apple.mobilegestalt"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    char h[256] = "";
    gethostname(h, sizeof h);
    NSString *host = @(h);
    if ([host hasSuffix:@".local"]) host = [host substringToIndex:host.length - 6];
    return n ? (__bridge_transfer NSString *)n : host;
}

static NSDictionary *DState(void) {
    NSDictionary *p = OKReadPrefs(), *b = DPlist(OK_BATTERY_PATH), *t = DPlist(OK_TAILSCALE_PATH), *d = DPlist(OK_DNS_PATH);
    struct utsname u;
    uname(&u);
    struct timeval boot = { 0 };
    size_t len = sizeof boot;
    sysctlbyname("kern.boottime", &boot, &len, NULL, 0);
    struct statfs fs;
    unsigned long long total = 0, avail = 0;
    if (statfs("/var", &fs) == 0) { total = (unsigned long long)fs.f_blocks * fs.f_bsize; avail = (unsigned long long)fs.f_bavail * fs.f_bsize; }

    BOOL ts = OKBool(p, @"tailscaleEnabled");
    NSMutableArray *clients = [NSMutableArray array];
    for (NSDictionary *c in ts && [t[@"clients"] isKindOfClass:NSArray.class] ? t[@"clients"] : @[]) {
        NSDictionary *i = [c[@"info"] isKindOfClass:NSDictionary.class] ? c[@"info"] : @{};
        [clients addObject:@{ @"name": [DStr(c[@"name"]) length] ? c[@"name"] : DStr(i[@"name"]), @"ip": DStr(c[@"ip"]), @"mac": DStr(c[@"mac"]), @"kind": DStr(i[@"kind"]) }];
    }
    // Device Controls knows more, and works without Tailscale.
    BOOL controls = OKBool(p, @"hotspotDevices");
    NSDictionary *usage = controls ? DPlist(OK_HSUSAGE_PATH) : nil;
    if (controls) {
        notify_post(OK_NOTIFY_HSWATCH);
        [clients removeAllObjects];
        NSDictionary *rules = OKHSRules(), *known = DPlist(OK_DEVICES_PATH), *all = [usage[@"devices"] isKindOfClass:NSDictionary.class] ? usage[@"devices"] : @{};
        for (NSString *mac in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSDictionary *c = all[mac], *i = [known[mac][@"info"] isKindOfClass:NSDictionary.class] ? known[mac][@"info"] : @{};
            BOOL blocked = [rules[mac][@"block"] boolValue];
            if (![c[@"here"] boolValue] && !blocked) continue;
            [clients addObject:@{ @"name": OKHSName(rules[mac], c, known[mac]), @"ip": [c[@"here"] boolValue] ? DStr(c[@"ip"]) : @"", @"mac": mac, @"kind": DStr(i[@"kind"]), @"up": DNum(c[@"up"]), @"down": DNum(c[@"down"]),
                                  @"day": @(OKHSUsed(c, @"day")), @"month": @(OKHSUsed(c, @"month")), @"why": blocked ? @"you" : DStr(c[@"why"]) }];
        }
    }
    NSMutableArray *providers = [NSMutableArray array];
    for (NSDictionary *x in OKDNSProviders()) [providers addObject:@{ @"id": x[@"id"], @"name": x[@"name"], @"detail": x[@"detail"] }];
    NSString *provider = OKDNSProvider(p[@"dnsProvider"]) ? p[@"dnsProvider"] : @"system";
    BOOL checked = [d[@"provider"] isEqual:provider];
    return @{
        @"device": @{ @"name": DDeviceName(), @"model": @(u.machine), @"ios": DStr(DPlist(@"/System/Library/CoreServices/SystemVersion.plist")[@"ProductVersion"]),
                      @"uptime": @(boot.tv_sec ? time(NULL) - boot.tv_sec : 0), @"free": @(avail), @"total": @(total) },
        @"battery": @{ @"level": DNum(b[@"level"]), @"charging": DNum(b[@"charging"]), @"plugged": DNum(b[@"plugged"]), @"paused": DNum(b[@"paused"]), @"wireless": DNum(b[@"wireless"]),
                       @"watts": DNum(b[@"watts"]), @"power": DNum(b[@"batteryWatts"]), @"temperature": DNum(b[@"temperature"]), @"cycles": DNum(b[@"cycles"]),
                       @"capacity": DNum(b[@"capacity"]), @"design": DNum(b[@"design"]) },
        @"hotspot": @{ @"known": @(ts || controls), @"controls": @(controls), @"on": DNum(controls ? usage[@"on"] : t[@"hotspotOn"]), @"clients": clients },
        @"tailscale": @{ @"on": @(ts), @"state": DStr(t[@"state"]), @"name": DStr(t[@"dnsName"]), @"ip": DStr(t[@"ip"]) },
        @"dns": @{ @"provider": provider, @"custom": DStr(p[@"dnsCustom"]), @"providers": providers, @"checked": @(checked), @"online": DNum(d[@"online"]),
                   @"adsBlocked": DNum(d[@"adsBlocked"]), @"error": DStr(d[@"error"]) },
        @"relay": @{ @"on": @(OKBool(p, @"relayEnabled") && [DStr(p[@"relayPassword"]) length]), @"lan": @(OKBool(p, @"relayLAN")), @"password": @([DStr(p[@"relayPassword"]) length] > 0),
                     @"port": @OK_RELAY_PORT, @"available": DPlist(OK_RELAY_PATH)[@"available"] ?: NSNull.null },
        @"screen": @(gScreenAllowed), @"control": @(gControlAllowed),
    };
}

// At most `points` averages per series, so a year is as small as a day.
static NSDictionary *DHistory(double hours) {
    const int points = 360;
    NSData *d = OKHistoryLoad(OK_HISTORY_PATH);
    NSUInteger n;
    const OKBatSample *s = OKSamples(d, &n);
    uint32_t to = (uint32_t)time(NULL), from = hours > 0 ? to - (uint32_t)(MIN(hours, 24 * 3650) * 3600) : n ? MIN(s[0].time, to - 86400) : to - 86400;
    int design = [DPlist(OK_BATTERY_PATH)[@"design"] intValue];
    NSMutableArray *rows = [NSMutableArray array];
    double span = MAX(1, (double)to - from);
    for (NSUInteger i = 0; i < n;) {
        if (s[i].time < from || s[i].time > to) { i++; continue; }
        int slot = (int)((s[i].time - from) / span * points), count = 0, plugged = 0, temps = 0, caps = 0;   // 0 means not known for these two
        double t = 0, level = 0, temp = 0, power = 0, cap = 0;
        for (; i < n && s[i].time <= to && (int)((s[i].time - from) / span * points) == slot; i++, count++) {
            t += s[i].time - from; level += s[i].level; temp += s[i].temp / 100.0; power += s[i].power / 100.0; cap += s[i].capacity;
            temps += s[i].temp != 0; caps += s[i].capacity != 0;
            plugged += !!(s[i].flags & OKBatPlugged);
        }
        [rows addObject:@[ @(from + lround(t / count)), @(round(level / count * 10) / 10), @(round(temp / MAX(1, temps) * 10) / 10), @(round(power / count * 100) / 100),
                           @(plugged * 2 >= count), design ? @(round(cap / MAX(1, caps) / design * 1000) / 10) : @0 ]];
    }
    return @{ @"from": @(from), @"to": @(to), @"gap": @(MAX(OK_HISTORY_GAP, span / points * 3)), @"rows": rows };
}

#pragma mark - Settings

// The pane's own pages say what can be changed: their switches, choices and sliders.
static NSArray *DPages(void) {
    return @[ @[ @"Hotspot", @"Personal Hotspot" ], @[ @"RemoteAccess", @"Remote Access" ], @[ @"Update", @"Software Update" ], @[ @"AppStore", @"App Store" ],
              @[ @"KeepRunning", @"Keep Running" ], @[ @"Animations", @"Animations" ], @[ @"LockScreen", @"Lock Screen" ],
              @[ @"Notifications", @"Notifications" ], @[ @"ControlCenter", @"Control Center" ], @[ @"Battery", @"Battery" ], @[ @"Performance", @"Performance" ],
              @[ @"CleanUp", @"Clean Up" ], @[ @"Security", @"Security Fixes" ] ];
}

// Never from the web: a stolen session mustn't be able to widen its own access, or open locked containers, which
// turning Containers off does. Private Relay's have a card of their own (DRelay).
static BOOL DForbidden(NSString *key) { return [key hasPrefix:@"dash"] || [key hasPrefix:@"relay"] || [key isEqual:@"containersEnabled"]; }

static NSArray *DSettings(void) {
    NSDictionary *p = OKReadPrefs(), *defaults = OKDefaults();
    NSMutableArray *pages = [NSMutableArray array];
    for (NSArray *pg in DPages()) {
        NSMutableArray *items = [NSMutableArray array];
        NSString *group = @"";
        for (NSDictionary *i in DPlist([PANE_DIR stringByAppendingFormat:@"/%@.plist", pg[0]])[@"items"]) {
            NSString *cell = i[@"cell"], *key = i[@"key"];
            if ([cell isEqual:@"PSGroupCell"]) { group = DStr(i[@"label"]); continue; }
            if (!key || DForbidden(key)) continue;
            id value = p[key] ?: i[@"default"] ?: defaults[key] ?: @NO;
            NSMutableDictionary *o = [@{ @"key": key, @"label": [DStr(i[@"label"]) length] ? i[@"label"] : group, @"value": value } mutableCopy];
            if ([cell isEqual:@"PSSwitchCell"]) o[@"type"] = @"switch";
            else if ([cell isEqual:@"PSSegmentCell"] || [cell isEqual:@"PSLinkListCell"]) { o[@"type"] = @"choice"; o[@"values"] = i[@"validValues"] ?: @[]; o[@"titles"] = i[@"validTitles"] ?: @[]; }
            else if ([cell isEqual:@"PSSliderCell"]) { o[@"type"] = @"slider"; o[@"min"] = i[@"min"] ?: @0; o[@"max"] = i[@"max"] ?: @1; }
            else continue;
            if ([key isEqual:@"chargeLimit"]) o[@"label"] = @"Stop At";
            if ([key isEqual:@"bannerTintStrength"]) o[@"label"] = @"Tint Strength";
            if ([key isEqual:@"wirelessCurrent"]) o[@"label"] = @"Wireless Charging Speed";
            [items addObject:o];
        }
        if (items.count) [pages addObject:@{ @"title": pg[1], @"items": items }];
    }
    return pages;
}

// As the pane does it: cfprefsd, then the file everything reads, then tell them.
static BOOL DStore(NSString *key, id value) {
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)OK_DOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    return OKWriteSetting(key, value);
}

static void DSet(int fd, NSDictionary *j, NSString *peer) {
    NSString *key = DStr(j[@"key"]);
    id value = j[@"value"];
    if ([key isEqual:@"dns"]) {
        NSString *pid = DStr(value), *custom = DStr(j[@"custom"]);
        if (!OKDNSProvider(pid)) { DError(fd, 400, @"No such resolver."); return; }
        if ([pid isEqual:@"custom"] && (custom.length > 500 || !OKDNSCustomURL(custom))) { DError(fd, 400, @"Enter an https:// address (DNS over HTTPS) or a host name (DNS over TLS)."); return; }
        if ([pid isEqual:@"custom"]) DStore(@"dnsCustom", custom);
        if (!DStore(@"dnsProvider", pid)) { DError(fd, 500, @"Couldn't save."); return; }
        DLog(@"%@ set Private DNS to %@", peer, pid);
        notify_post(OK_NOTIFY_APPLY);
        DJSON(fd, 200, @{});
        return;
    }
    @synchronized (gLock) {
        for (NSDictionary *page in DSettings())
            for (NSDictionary *i in page[@"items"]) {
                if (![i[@"key"] isEqual:key]) continue;
                NSString *type = i[@"type"];
                id v = nil;
                if ([type isEqual:@"switch"] && [value isKindOfClass:NSNumber.class]) v = @([value boolValue]);
                if ([type isEqual:@"choice"]) for (id x in i[@"values"]) if ([x isEqual:value]) v = x;
                if ([type isEqual:@"slider"] && [value isKindOfClass:NSNumber.class]) {
                    double x = MIN([i[@"max"] doubleValue], MAX([i[@"min"] doubleValue], [value doubleValue]));
                    v = [key isEqual:@"chargeLimit"] ? @(lround(x / 5) * 5) : @(x);
                }
                if (!v) { DError(fd, 400, @"That value isn't possible."); return; }
                if (!DStore(key, v)) { DError(fd, 500, @"Couldn't save."); return; }
                DLog(@"%@ set %@ to %@", peer, key, v);
                notify_post(OK_NOTIFY_APPLY);
                DJSON(fd, 200, @{ @"value": v });
                return;
            }
    }
    DError(fd, 404, @"No such setting.");
}

static void DAction(int fd, NSString *what, NSString *peer) {
    if ([what isEqual:@"clean"]) {
        // Wait for okctl's answer, to say how much was freed.
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        int token;
        notify_register_dispatch(OK_NOTIFY_CLEAN_DONE, &token, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(int t) { dispatch_semaphore_signal(done); });
        notify_post(OK_NOTIFY_CLEAN);
        long late = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 90 * NSEC_PER_SEC));
        notify_cancel(token);
        if (late) { DError(fd, 503, @"OkasiKit's helper didn't answer."); return; }
        NSDictionary *c = DPlist(OK_CLEAN_PATH);
        DJSON(fd, 200, @{ @"bytes": DNum(c[@"bytes"]), @"items": DNum(c[@"items"]) });
    } else if ([what isEqual:@"respring"]) {
        DLog(@"%@ asked for a respring", peer);
        DJSON(fd, 200, @{});
        pid_t pid;
        char *args[] = { "sbreload", NULL };
        posix_spawn(&pid, "/var/jb/usr/bin/sbreload", NULL, NULL, args, environ);
    } else DError(fd, 404, @"No such action.");
}

// Share Private Relay. Choosing its password takes the dashboard's again: whoever has it uses the owner's Apple Account.
static void DRelay(int fd, NSDictionary *j, NSString *peer) {
    NSString *password = j[@"password"];
    BOOL ok = YES, has = [DStr(OKReadPrefs()[@"relayPassword"]) length] > 0;
    if (password) {
        if (![password isKindOfClass:NSString.class] || password.length < OK_DASH_MIN_PASSWORD || password.length > 128) { DError(fd, 400, [NSString stringWithFormat:@"The password needs at least %d characters.", OK_DASH_MIN_PASSWORD]); return; }
        if (!DCheckPassword(fd, j[@"dashboard"], peer, 403)) return;
        NSString *hash = OKDashHash(password, nil), *is = hash ? OKPasswordStore(OK_RELAY_PASSWORD_PATH, hash) : nil;
        ok = is && DStore(@"relayPassword", is);
        has = has || ok;
        if (ok) DLog(@"%@ set a Private Relay password", peer);
    }
    for (NSArray *k in @[ @[ @"lan", @"relayLAN" ], @[ @"on", @"relayEnabled" ] ]) {
        NSNumber *v = j[k[0]];
        if (!ok || ![v isKindOfClass:NSNumber.class]) continue;
        if ([k[0] isEqual:@"on"] && v.boolValue && !has) { DError(fd, 400, @"Choose a password first."); return; }
        ok = DStore(k[1], @(v.boolValue));
        if (ok) DLog(@"%@ set %@ to %d", peer, k[1], v.boolValue);
    }
    notify_post(OK_NOTIFY_APPLY);
    if (ok) DJSON(fd, 200, @{}); else DError(fd, 500, @"Couldn't save.");
}

// Blocks a hotspot device or lets it back on, past its data limit too.
static void DHotspot(int fd, NSDictionary *j, NSString *peer) {
    NSString *mac = DStr(j[@"mac"]);
    NSDictionary *u = DPlist(OK_HSUSAGE_PATH)[@"devices"];
    if (![u isKindOfClass:NSDictionary.class] || !u[mac] || ![j[@"block"] isKindOfClass:NSNumber.class]) { DError(fd, 404, @"No such device."); return; }
    if (!OKBool(OKReadPrefs(), @"hotspotDevices")) { DError(fd, 403, @"Device Controls is off."); return; }
    BOOL block = [j[@"block"] boolValue], spent = [u[mac][@"why"] isEqual:@"limit"], ok;
    @synchronized (gLock) {
        ok = OKHSEdit(mac, ^(NSMutableDictionary *r) { r[@"block"] = @(block); if (!block && spent) r[@"over"] = OKHSPeriod(r[@"period"]); });
    }
    if (!ok) { DError(fd, 500, @"Couldn't save."); return; }
    DLog(@"%@ %@ a hotspot device", peer, block ? @"blocked" : @"allowed");
    DJSON(fd, 200, @{});
}

#pragma mark - Logs

static NSArray *DLogs(void) {
    return @[ @"okctl.log", @"dashboard.log", @"relay.log", @"hsguard.log", @"keepawake.log", @"hshold.log", @"pftun.log", @"hsdevices.log", @"socksd.log", @"tailscaled.log" ];
}

static void DLogFile(int fd, NSString *name) {
    if (![DLogs() containsObject:name]) { DError(fd, 404, @"No such log."); return; }
    int f = open([LOG_DIR stringByAppendingPathComponent:name].fileSystemRepresentation, O_RDONLY);
    if (f < 0) { DAnswer(fd, 200, @"text/plain; charset=utf-8", [NSData data], nil); return; }
    off_t size = lseek(f, 0, SEEK_END), want = MIN(size, 65536);
    lseek(f, size - want, SEEK_SET);
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)want];
    ssize_t n = read(f, d.mutableBytes, (size_t)want);
    close(f);
    d.length = (NSUInteger)MAX(0, n);
    if (size > want) {   // from the first whole line
        NSRange nl = [d rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, d.length)];
        if (nl.location != NSNotFound) [d replaceBytesInRange:NSMakeRange(0, nl.location + 1) withBytes:NULL length:0];
    }
    DAnswer(fd, 200, @"text/plain; charset=utf-8", d, nil);
}

static NSArray *DCrashes(void) {
    NSString *dir = @"/var/mobile/Library/Logs/CrashReporter";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
        if (![f.pathExtension isEqual:@"ips"]) continue;
        NSDate *m = [fm attributesOfItemAtPath:[dir stringByAppendingPathComponent:f] error:nil].fileModificationDate;
        NSRange r = [f rangeOfString:@"-20"];   // "SpringBoard-2026-12-27-021040.ips"
        if (m) [all addObject:@{ @"name": r.location == NSNotFound ? f.stringByDeletingPathExtension : [f substringToIndex:r.location], @"time": @((long)m.timeIntervalSince1970) }];
    }
    [all sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"time" ascending:NO] ]];
    return all.count > 12 ? [all subarrayWithRange:NSMakeRange(0, 12)] : all;
}

#pragma mark - Screen

static atomic_int gViewers;
static dispatch_source_t gUse;   // runs out when nobody has asked for anything lately
static BOOL gInUse;

static void DTellViewers(void) {
    static int token = -1;
    @synchronized (gLock) {
        if (token == -1 && notify_register_check(OK_NOTIFY_VIEWERS, &token) != NOTIFY_STATUS_OK) { token = -1; return; }
        notify_set_state(token, (uint64_t)atomic_load(&gViewers) + gControls.count + gInUse);
        notify_post(OK_NOTIFY_VIEWERS);
    }
}

// As video (video.h), or frames as a 4-byte length and a JPEG, for as long as the browser listens. A length of 0
// every second or so means "still the same".
static void DScreen(int fd, BOOL video, NSString *session, NSString *peer) {
    if (!gScreenAllowed) { DError(fd, 403, @"Screen viewing is off."); return; }
    if (atomic_fetch_add(&gViewers, 1) >= MAX_VIEWERS) { atomic_fetch_sub(&gViewers, 1); DError(fd, 503, @"The screen is already being viewed elsewhere."); return; }
    int small = 128 * 1024;   // little waits on a slow connection, so the picture stays current
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &small, sizeof small);
    BOOL (^begin)(void) = ^BOOL { DTellViewers(); DLog(@"%@ is viewing the screen", peer); return DHead(fd, 200, @"application/octet-stream", -1, nil); };
    BOOL (^allowed)(void) = ^BOOL { @synchronized (gLock) { return gScreenAllowed && gSessions[session].timeIntervalSinceNow > 0; } };
    NSString *problem = nil;
    if (video) problem = VStream(fd, begin, allowed) ? nil : @"This iPhone can't send its screen as video.";
    else {
        OKScreen *screen = [OKScreen new];
        if (!screen.works) problem = @"This iPhone's screen can't be read.";
        BOOL ok = !problem && begin(), force = YES;
        CFAbsoluteTime sent = 0;
        while (ok && allowed()) {
            CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
            @autoreleasepool {
                NSData *f = [screen frame:force];
                if (f || start - sent > 1) {
                    uint32_t n = htonl((uint32_t)f.length);
                    ok = DSend(fd, &n, 4) && DSend(fd, f.bytes, f.length);
                    sent = start;
                    force = NO;
                }
            }
            double left = 1 / 20.0 - (CFAbsoluteTimeGetCurrent() - start);
            OKPause(left);
        }
    }
    atomic_fetch_sub(&gViewers, 1);
    if (problem) { DError(fd, 501, problem); return; }
    DTellViewers();
    DLog(@"%@ stopped viewing the screen", peer);
}

#pragma mark - Remote Control

static void DUnused(void) {
    @synchronized (gLock) {
        if (!gInUse) return;
        gInUse = NO;
        dispatch_source_set_timer(gUse, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        DTellViewers();
    }
    CElementsDone();
    DLog(@"the iPhone isn't in use any more");
}

static void DUsed(NSString *peer) {
    @synchronized (gLock) {
        if (!gUse) {
            gUse = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
            dispatch_source_set_event_handler(gUse, ^{ @autoreleasepool { DUnused(); } });
            dispatch_source_set_timer(gUse, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
            dispatch_resume(gUse);
        }
        dispatch_source_set_timer(gUse, dispatch_time(DISPATCH_TIME_NOW, IN_USE * NSEC_PER_SEC), DISPATCH_TIME_FOREVER, NSEC_PER_SEC);
        if (gInUse) return;
        gInUse = YES;
        DTellViewers();
    }
    DLog(@"%@ is using the iPhone", peer);
}

static BOOL DPoint(NSDictionary *j, NSString *x, NSString *y, CGPoint *p) {
    if (![j[x] isKindOfClass:NSNumber.class] || ![j[y] isKindOfClass:NSNumber.class]) return NO;
    *p = CGPointMake([j[x] doubleValue], [j[y] doubleValue]);
    return p->x >= 0 && p->x <= 1 && p->y >= 0 && p->y <= 1;   // no for NaN too
}

// One thing at a time, answered when it's done. What was typed is never logged.
static void DAct(int fd, NSDictionary *j, NSString *peer) {
    NSString *what = DStr(j[@"do"]), *name = nil;
    CGPoint a, b;
    double seconds = [j[@"seconds"] isKindOfClass:NSNumber.class] ? MIN(5, MAX(0.05, [j[@"seconds"] doubleValue])) : 0;
    BOOL ok = YES;
    DUsed(peer);
    if ([what isEqual:@"tap"]) {
        if (j[@"n"]) {
            NSString *problem = CFind([DNum(j[@"n"]) intValue], &a, &name);
            if (problem) { DError(fd, 404, problem); return; }
        } else if (!DPoint(j, @"x", @"y", &a)) { DError(fd, 400, @"Positions are from 0 to 1."); return; }
        ok = CTap(a, seconds ?: 0.07);
    } else if ([what isEqual:@"swipe"]) {
        if (!DPoint(j, @"x", @"y", &a) || !DPoint(j, @"x2", @"y2", &b)) { DError(fd, 400, @"Positions are from 0 to 1."); return; }
        ok = CSwipe(a, b, seconds ?: 0.3);
    } else if ([what isEqual:@"type"]) {
        NSString *text = DStr(j[@"text"]);
        if (!text.length || text.length > 4000) { DError(fd, 400, @"Up to 4000 characters at a time."); return; }
        CType(text);
    } else if ([what isEqual:@"key"]) {
        if (!CKey(DStr(j[@"key"]))) { DError(fd, 400, @"No such key."); return; }
    } else if ([what isEqual:@"button"]) {
        if (!CButton(DStr(j[@"button"]))) { DError(fd, 400, @"No such button."); return; }
    } else if ([what isEqual:@"open"]) {
        if (!COpen(DStr(j[@"app"]))) { DError(fd, 404, @"That app couldn't be opened. The iPhone may be locked."); return; }
    } else { DError(fd, 404, @"No such action."); return; }
    if (!ok) { DError(fd, 503, @"Someone else is touching the screen."); return; }
    DJSON(fd, 200, name.length ? @{ @"name": name } : @{});
}

static BOOL DRecv(int fd, void *p, size_t n, BOOL *late) {
    while (n) {
        ssize_t r = recv(fd, p, n, 0);
        if (r < 0 && errno == EINTR) continue;
        if (r < 0 && errno == EAGAIN && late) { *late = YES; return NO; }
        if (r <= 0) return NO;
        late = NULL;   // the rest belongs to it
        p = (char *)p + r; n -= (size_t)r;
    }
    return YES;
}

static BOOL DFrame(int fd, uint8_t kind, NSData *d) {
    uint8_t h[2] = { 0x80 | kind, (uint8_t)MIN(125, d.length) };
    return DSend(fd, h, 2) && DSend(fd, d.bytes, h[1]);
}

// Touches as they happen, keys and buttons, over a WebSocket (RFC 6455): one connection keeps them in order, and
// ends when the browser goes away, so no finger stays down.
static void DControl(int fd, DRequest *r, NSString *session) {
    if (r.socketKey.length < 16 || r.socketKey.length > 64) { DError(fd, 400, @"Not a WebSocket."); return; }
    int me = 0;   // only its address counts
    @synchronized (gLock) {
        if (gControls.count >= MAX_CONTROLS) { DError(fd, 503, @"The iPhone is already being used elsewhere."); return; }
        gControls[@(fd)] = session;
        DTellViewers();
    }
    NSData *k = [[r.socketKey stringByAppendingString:@"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t sha[CC_SHA1_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1(k.bytes, (CC_LONG)k.length, sha);   // what the protocol uses, not for secrecy
#pragma clang diagnostic pop
    NSString *head = [NSString stringWithFormat:@"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %@\r\n\r\n",
                      [[NSData dataWithBytes:sha length:sizeof sha] base64EncodedStringWithOptions:0]];
    struct timeval tv = { 15, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    BOOL ok = DSend(fd, head.UTF8String, strlen(head.UTF8String)), asked = NO;
    while (ok) @autoreleasepool {
        uint8_t h[2], mask[4], body[8192];
        BOOL late = NO;
        if (!DRecv(fd, h, 2, &late)) {
            // Quiet for a while: is it still there?
            if (!late || asked) break;
            asked = YES;
            ok = DFrame(fd, 9, [NSData data]);
            continue;
        }
        asked = NO;
        size_t n = h[1] & 0x7f;
        uint16_t longer;
        if (n == 126) { if (!DRecv(fd, &longer, 2, NULL)) break; n = ntohs(longer); }
        // Browsers mask what they send, and send messages this short in one piece.
        if (!(h[0] & 0x80) || !(h[1] & 0x80) || n == 127 || n > sizeof body || !DRecv(fd, mask, 4, NULL) || !DRecv(fd, body, n, NULL)) break;
        for (size_t i = 0; i < n; i++) body[i] ^= mask[i & 3];
        uint8_t kind = h[0] & 0x0f;
        if (kind == 8) break;
        if (kind == 9) { ok = DFrame(fd, 10, [NSData dataWithBytes:body length:n]); continue; }
        if (kind != 1) continue;
        @synchronized (gLock) { ok = gControlAllowed && gSessions[session].timeIntervalSinceNow > 0; }
        if (!ok) break;
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:body length:n] options:0 error:nil];
        if (![j isKindOfClass:NSDictionary.class]) continue;
        NSString *t = DStr(j[@"t"]);
        CGPoint p;
        if ([t isEqual:@"text"]) CType(DStr(j[@"text"]));
        else if ([t isEqual:@"key"]) CKey(DStr(j[@"key"]));
        else if ([t isEqual:@"button"]) CButton(DStr(j[@"button"]));
        else if ([t isEqual:@"up"]) { if (DPoint(j, @"x", @"y", &p)) CTouch(&me, CUp, p); else CLift(&me); }
        else if (([t isEqual:@"down"] || [t isEqual:@"move"]) && DPoint(j, @"x", @"y", &p)) CTouch(&me, [t isEqual:@"down"] ? CDown : CMove, p);
    }
    CLift(&me);
    @synchronized (gLock) { [gControls removeObjectForKey:@(fd)]; DTellViewers(); }
}

#pragma mark - Server

static void DFile(int fd, NSString *name, NSString *type) {
    NSData *d = [NSData dataWithContentsOfFile:[WEB_DIR stringByAppendingPathComponent:name]];
    if (d) DAnswer(fd, 200, type, d, nil); else DError(fd, 404, @"Not found.");
}

// By an address, or a name that only this phone has. Any other name could be a website's that now points here
// (DNS rebinding), whose pages the browser would count as ours.
static BOOL DHostOK(NSString *host) {
    if (!host.length) return NO;
    if ([host hasPrefix:@"["]) host = [[host componentsSeparatedByString:@"]"].firstObject substringFromIndex:1];
    else host = [host componentsSeparatedByString:@":"].firstObject;
    host = host.lowercaseString;
    if ([host hasSuffix:@"."]) host = [host substringToIndex:host.length - 1];
    struct in6_addr a;
    if (inet_pton(AF_INET, host.UTF8String, &a) == 1 || inet_pton(AF_INET6, host.UTF8String, &a) == 1) return YES;
    if (![host containsString:@"."] || [host hasSuffix:@".local"] || [host hasSuffix:@".ts.net"]) return host.length > 0;
    NSString *own = DStr(DPlist(OK_TAILSCALE_PATH)[@"dnsName"]);
    if ([own hasSuffix:@"."]) own = [own substringToIndex:own.length - 1];
    return [host isEqual:own.lowercaseString];
}

static void DServe(int fd, NSString *peer) {
    DRequest *r = DRead(fd);
    if (!r) { DError(fd, 400, @"Bad request."); return; }
    r.peer = peer;
    if (!DHostOK(r.host)) { DError(fd, 403, @"Open this page by the address shown in Settings."); return; }
    BOOL post = [r.method isEqual:@"POST"];
    if (!post && ![r.method isEqual:@"GET"]) { DError(fd, 405, @"Not allowed."); return; }
    // Another website open in the same browser mustn't change anything here, and a WebSocket is open to all of them.
    if ((post || r.socketKey) && ![r.origin isEqual:[@"http://" stringByAppendingString:r.host ?: @""]] && ![r.origin isEqual:[@"https://" stringByAppendingString:r.host ?: @""]]) { DError(fd, 403, @"Wrong origin."); return; }

    if (!post && [r.path isEqual:@"/"]) { DFile(fd, @"index.html", @"text/html; charset=utf-8"); return; }
    if (!post && [r.path isEqual:@"/app.js"]) { DFile(fd, @"app.js", @"text/javascript; charset=utf-8"); return; }
    if (!post && [r.path isEqual:@"/screen.js"]) { DFile(fd, @"screen.js", @"text/javascript; charset=utf-8"); return; }
    if (!post && [r.path isEqual:@"/control.js"]) { DFile(fd, @"control.js", @"text/javascript; charset=utf-8"); return; }
    if (!post && [r.path isEqual:@"/style.css"]) { DFile(fd, @"style.css", @"text/css; charset=utf-8"); return; }
    if (post && [r.path isEqual:@"/api/login"]) { DLogin(fd, r); return; }

    NSString *session = DSession(r);
    if (!session) { DError(fd, 401, @"Log in first."); return; }
    NSString *no = @"Remote Control is off. It can only be turned on on the iPhone.";
    if (post) {
        if ([r.path isEqual:@"/api/logout"]) { @synchronized (gLock) { [gSessions removeObjectForKey:session]; DDropControls(); } DJSON(fd, 200, @{}); }
        else if ([r.path isEqual:@"/api/set"]) DSet(fd, r.json, peer);
        else if ([r.path isEqual:@"/api/hotspot"]) DHotspot(fd, r.json, peer);
        else if ([r.path isEqual:@"/api/relay"]) DRelay(fd, r.json, peer);
        else if ([r.path isEqual:@"/api/do"]) DAction(fd, DStr(r.json[@"action"]), peer);
        else if ([r.path isEqual:@"/api/act"]) { if (gControlAllowed) DAct(fd, r.json, peer); else DError(fd, 403, no); }
        else DError(fd, 404, @"Not found.");
        return;
    }
    if ([r.path isEqual:@"/api/state"]) DJSON(fd, 200, DState());
    else if ([r.path isEqual:@"/api/history"]) DJSON(fd, 200, DHistory(r.query[@"hours"].doubleValue));
    else if ([r.path isEqual:@"/api/settings"]) DJSON(fd, 200, DSettings());
    else if ([r.path isEqual:@"/api/relay-guide"]) DJSON(fd, 200, OKRelayGuide());
    else if ([r.path isEqual:@"/api/logs"]) DJSON(fd, 200, @{ @"logs": DLogs(), @"crashes": DCrashes() });
    else if ([r.path isEqual:@"/api/log"]) DLogFile(fd, r.query[@"name"] ?: @"");
    else if ([r.path isEqual:@"/api/screen"]) DScreen(fd, [r.query[@"as"] isEqual:@"video"], session, peer);
    else if ([@[ @"/api/control", @"/api/apps", @"/api/elements" ] containsObject:r.path]) {
        if (!gControlAllowed) { DError(fd, 403, no); return; }
        if ([r.path isEqual:@"/api/control"]) { DControl(fd, r, session); return; }
        if ([r.path isEqual:@"/api/apps"]) { DJSON(fd, 200, CApps()); return; }
        DUsed(peer);
        NSDictionary *e = CElements();
        if (e) DJSON(fd, 200, e); else DError(fd, 500, @"This iPhone's screen can't be read as text.");
    }
    else DError(fd, 404, @"Not found.");
}

// Which interface a connection came in on. The cellular one never counts as local network.
static BOOL DLocalInterface(struct in_addr a) {
    struct ifaddrs *all, *i;
    BOOL ok = NO;
    if (getifaddrs(&all) != 0) return NO;
    for (i = all; i; i = i->ifa_next)
        if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == a.s_addr
            && (!strncmp(i->ifa_name, "lo", 2) || !strncmp(i->ifa_name, "en", 2) || !strncmp(i->ifa_name, "bridge", 6))) ok = YES;
    freeifaddrs(all);
    return ok;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        BOOL lan = argc > 1 && !strcmp(argv[1], "lan");
        int port = argc > 2 ? atoi(argv[2]) : OK_DASH_PORT;
        // Started by okctl as root; nothing below needs that.
        if (getuid() == 0 && (setgid(501) != 0 || setuid(501) != 0 || setuid(0) == 0)) { fprintf(stderr, "couldn't give up root\n"); return 1; }
        CElementsDone();   // after a crash
        if (argc > 1 && !strcmp(argv[1], "reset")) return 0;
        signal(SIGPIPE, SIG_IGN);
        signal(SIGTERM, SIG_IGN);
        static dispatch_source_t end;
        end = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0));
        dispatch_source_set_event_handler(end, ^{ CLift(NULL); CElementsDone(); exit(0); });
        dispatch_resume(end);
        gLock = [NSObject new];
        gSessions = [NSMutableDictionary dictionary];
        gControls = [NSMutableDictionary dictionary];
        gTries = [NSMutableDictionary dictionary];
        gOpen = [NSCountedSet set];
        DLoadPrefs();
        DTellViewers();   // 0, also after a crash
        int token;
        notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(int t) { @autoreleasepool { DLoadPrefs(); } });

        int s = socket(AF_INET, SOCK_STREAM, 0), yes = 1;
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
        struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port), .sin_addr.s_addr = htonl(lan ? INADDR_ANY : INADDR_LOOPBACK) };
        if (bind(s, (struct sockaddr *)&a, sizeof a) != 0 || listen(s, 32) != 0) { DLog(@"port %d: %s", port, strerror(errno)); sleep(5); return 1; }
        DLog(@"listening on port %d, %@", port, lan ? @"local network and Tailscale" : @"Tailscale only");
        static atomic_int open;
        dispatch_queue_t q = dispatch_queue_create("com.okasi.okasikit.dashboard", DISPATCH_QUEUE_CONCURRENT);
        for (;;) {
            struct sockaddr_in from, at;
            socklen_t l = sizeof from, m = sizeof at;
            int fd = accept(s, (struct sockaddr *)&from, &l);
            if (fd < 0) { usleep(100000); continue; }
            if (atomic_load(&open) >= MAX_CONNECTIONS || getsockname(fd, (struct sockaddr *)&at, &m) != 0 || !DLocalInterface(at.sin_addr)) { close(fd); continue; }
            NSString *peer = from.sin_addr.s_addr == htonl(INADDR_LOOPBACK) ? @"Tailscale" : @(inet_ntoa(from.sin_addr));
            BOOL many;
            @synchronized (gOpen) { many = [gOpen countForObject:peer] >= MAX_PER_PEER; if (!many) [gOpen addObject:peer]; }
            if (many) { close(fd); continue; }
            atomic_fetch_add(&open, 1);
            struct timeval tv = { HEAD_TIME, 0 };
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
            setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof yes);
            dispatch_async(q, ^{
                @autoreleasepool { DServe(fd, peer); }
                shutdown(fd, SHUT_WR);
                close(fd);
                @synchronized (gOpen) { [gOpen removeObject:peer]; }
                atomic_fetch_sub(&open, 1);
            });
        }
    }
}
