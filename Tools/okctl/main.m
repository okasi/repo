// okctl: OkasiKit's root helper. Runs as a launch daemon (com.okasi.okasikit.okctl)
// and applies settings whenever the Settings pane or SpringBoard asks:
//   - hotspot keep-awake / VPN sharing launch daemons
//   - performance and OTA system services (non-persistent launchctl unload)
//   - per-app data containers (creates/destroys the backing MCM containers), with a VPN or proxy each (net.m)
//
//   - charge limit (pauses charging at a level) and Clean Up
//   - Remote Access: runs tailscaled and keeps its name and hotspot route in step;
//     runs the web dashboard (Tools/dashboard) and the Private Relay proxy (Tools/relay)
//
//   - Private DNS (dns.m) and battery history (history.m)
//
//   - newer-iOS apps: adds the iOS 17 features they need while they launch (compat.m)
//
// usage: okctl daemon | apply | containers | teardown | status | clean | battery | history | dns | hotspot [list|block|allow|speed|data|vpn|name] | tailscale | compat [-v] | set <key> <value>
//        okctl exec <MB> <program> [args...]   (raise the memory limit, then run program)

#import <Foundation/Foundation.h>
#import <os/log.h>
#include <notify.h>
#include <spawn.h>
#include <signal.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <dlfcn.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>          // from the XNU headers (.deps/xnu); the iOS SDK has none
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/un.h>
#import <objc/message.h>
#import <Security/Security.h>
#import "../../Shared/OKContainersState.h"
#import "compat.h"
#import "starts.h"
#import "dns.h"
#import "history.h"
#import "net.h"
#import "devices.h"
#import "../../Shared/OKDNS.h"
#import "../../Shared/OKChargeLimit.h"
#import "../../Shared/OKThemes.h"
#import "../../Shared/OKSounds.h"
#import "../../Shared/OKLook.h"
#import "../../Shared/OKEmoji.h"
#import "../../Shared/OKRelay.h"
#import "../hotspot/clients.h"
#import "../../Shared/OKHotspot.h"

extern char **environ;

#define JB(p) @"/var/jb" p
#define LAUNCHCTL "/var/jb/usr/bin/launchctl"
#define STATE_DIR JB("/var/lib/okasikit")
#define UNLOADED_PATH JB("/var/lib/okasikit/unloaded.plist")
#define SIRI_PATH JB("/var/lib/okasikit/siri.plist")   // which of iOS's Siri settings Turn Off Siri changed
#define LD_DIR JB("/Library/LaunchDaemons")

@interface MCMContainer : NSObject
+ (instancetype)containerWithIdentifier:(NSString *)identifier createIfNecessary:(BOOL)create existed:(BOOL *)existed error:(NSError **)error;
- (NSURL *)url;
- (void)destroyContainerWithCompletion:(void (^)(id))completion;
@end
@interface MCMAppDataContainer : MCMContainer @end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) BOOL isInstalled;
@end

static os_log_t gLog;
static BOOL gDaemon;
static dispatch_queue_t gQueue;

static void OKLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void OKLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    os_log(gLog, "%{public}@", msg);
    fprintf(stderr, "%s\n", msg.UTF8String);
}

static int OKRun(NSArray<NSString *> *argv) {
    char **args = calloc(argv.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argv.count; i++) args[i] = (char *)argv[i].UTF8String;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    pid_t pid;
    int st = -1;
    if (posix_spawn(&pid, args[0], &fa, NULL, args, environ) == 0) waitpid(pid, &st, 0);
    posix_spawn_file_actions_destroy(&fa);
    free(args);
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

int OKRunText(NSArray<NSString *> *argv, NSString **output) {
    int p[2];
    if (pipe(p) != 0) return -1;
    char **args = calloc(argv.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argv.count; i++) args[i] = (char *)argv[i].UTF8String;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, p[1], 1);
    posix_spawn_file_actions_addclose(&fa, p[0]);
    posix_spawn_file_actions_addclose(&fa, p[1]);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    pid_t pid;
    int st = -1, err = posix_spawn(&pid, args[0], &fa, NULL, args, environ);
    close(p[1]);
    NSMutableData *d = [NSMutableData data];
    char b[4096];
    ssize_t n;
    while (!err && (n = read(p[0], b, sizeof b)) > 0) if (d.length < 256 * 1024) [d appendBytes:b length:(size_t)n];
    close(p[0]);
    if (!err) waitpid(pid, &st, 0);
    posix_spawn_file_actions_destroy(&fa);
    free(args);
    if (output) *output = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return !err && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

static int OKLaunchctl(NSString *verb, NSString *plist) { return OKRun(@[ @LAUNCHCTL, verb, plist ]); }

// Like OKRun, without waiting (the child is reaped on a background queue).
static void OKRunDetached(NSArray<NSString *> *argv) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ OKRun(argv); });
}

// cfprefsd saves late. Killed outright it loses what apps just set, so ask first: it saves, then exits.
static void OKRestartPrefs(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0) return;
    struct kinfo_proc *procs = malloc(len);
    pid_t pids[8];
    int n = 0;
    if (sysctl(mib, 3, procs, &len, NULL, 0) == 0)
        for (size_t i = 0; i < len / sizeof(struct kinfo_proc) && n < 8; i++)
            if (strncmp(procs[i].kp_proc.p_comm, "cfprefsd", MAXCOMLEN) == 0) pids[n++] = procs[i].kp_proc.p_pid;
    free(procs);
    for (int i = 0; i < n; i++) kill(pids[i], SIGTERM);
    for (int t = 0; t < 200; t++) {   // 2 s
        BOOL left = NO;
        for (int i = 0; i < n; i++) if (kill(pids[i], 0) == 0) left = YES;
        if (!left) return;
        usleep(10000);
    }
    for (int i = 0; i < n; i++) if (kill(pids[i], SIGKILL) == 0) OKLog(@"cfprefsd %d had to be killed", pids[i]);
}

#pragma mark - Hotspot

static NSDictionary *OKDaemonPlist(NSString *label, NSArray *args, NSString *log, NSDictionary *env) {
    NSMutableDictionary *d = [@{ @"Label": label, @"ProgramArguments": args, @"RunAtLoad": @YES, @"KeepAlive": @YES,
                                 @"StandardOutPath": log, @"StandardErrorPath": log } mutableCopy];
    if (env.count) d[@"EnvironmentVariables"] = env;
    return d;
}

static void OKEnsureDaemon(NSString *label, NSDictionary *plist) {
    NSString *path = [LD_DIR stringByAppendingFormat:@"/%@.plist", label];
    NSDictionary *current = [NSDictionary dictionaryWithContentsOfFile:path];
    if (plist ? [current isEqual:plist] : !current) return;
    if (current) { OKLaunchctl(@"unload", path); [[NSFileManager defaultManager] removeItemAtPath:path error:nil]; }
    if (!plist) { OKLog(@"daemon %@ stopped", label); return; }
    [plist writeToFile:path atomically:YES];
    chmod(path.fileSystemRepresentation, 0644);
    chown(path.fileSystemRepresentation, 0, 0);
    OKLaunchctl(@"load", path);
    OKLog(@"daemon %@ started", label);
}

#pragma mark - PreferenceLoader

// PreferenceLoader is for Settings only, but asks for it by bundle identifier. ElleKit looks that up in every
// process, and an identifier that isn't there has CoreFoundation go through every framework: 93 ms of an app's
// start (135 to 42 ms of CPU for an empty UIKit program on an iPhone 8). The process name costs nothing. Only
// the filter it is known to ship with is exchanged; an update of PreferenceLoader brings it back until the
// daemon next starts.
#define OK_PL_FILTER JB("/usr/lib/TweakInject/PreferenceLoader.plist")
static void OKFastPreferenceLoader(BOOL teardown) {
    NSData *d = [NSData dataWithContentsOfFile:OK_PL_FILTER];
    id now = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    NSDictionary *slow = @{ @"Filter": @{ @"Bundles": @[ @"com.apple.Preferences" ] } }, *fast = @{ @"Filter": @{ @"Executables": @[ @"Preferences" ] } };
    if (![now isEqual:teardown ? fast : slow]) return;
    NSString *text = teardown ? @"Filter = {\n    Bundles = ( \"com.apple.Preferences\" );\n};" : @"Filter = {\n    Executables = ( \"Preferences\" );\n};\n";
    if (![text writeToFile:OK_PL_FILTER atomically:YES encoding:NSUTF8StringEncoding error:nil]) return;
    chmod(OK_PL_FILTER.fileSystemRepresentation, 0644);
    OKLog(@"PreferenceLoader's filter: %@", teardown ? @"put back" : @"by process name, for faster app starts");
}

#define HSDEVICES_BIN JB("/usr/local/bin/hsdevices")
#define HSDEVICES_LOG JB("/var/log/hsdevices.log")
static void OKTrimLog(NSString *log);

static void OKApplyHotspot(NSDictionary *prefs, BOOL teardown) {
    // A manual install of ios-hotspot-vpn-keepalive used these labels; OkasiKit owns the files now.
    for (NSString *old in @[ @"com.mali.keepawake", @"com.mali.pftun" ]) OKEnsureDaemon(old, nil);
    BOOL awake = !teardown && OKBool(prefs, @"hotspotKeepAwake");
    BOOL vpn = !teardown && OKBool(prefs, @"hotspotVPN");
    // "Keep Sharing On" (default on): hsguard restarts sharing that stops without the user turning it
    // off and keeps the hotspot discoverable; hshold then leaves discovery to it.
    id g = prefs[@"hotspotGuard"];
    BOOL guard = !teardown && (g ? [g boolValue] : YES);
    NSString *children = OKBool(prefs, @"hotspotProxy") ? @"socksd,hshold" : @"hshold";
    NSMutableDictionary *env = [@{ @"KEEPAWAKE_CHILDREN": children } mutableCopy];
    if (guard) env[@"HSHOLD_REARM"] = @"0";
    if (guard) env[@"KEEPAWAKE_AC_INTENT"] = @"1";   // it knows whether the hotspot is wanted: otherwise the phone may sleep on a charger
    OKEnsureDaemon(@"com.okasi.okasikit.keepawake", awake ? OKDaemonPlist(@"com.okasi.okasikit.keepawake",
        @[ @"/var/jb/usr/bin/python3", @"/var/jb/usr/local/bin/keepawake.py" ], @"/var/jb/var/log/keepawake.log", env) : nil);
    OKEnsureDaemon(@"com.okasi.okasikit.hsguard", guard ? OKDaemonPlist(@"com.okasi.okasikit.hsguard",
        @[ @"/var/jb/usr/local/bin/hsguard", @"run" ], @"/var/jb/var/log/hsguard.log", @{ @"HSGUARD_AWAKE": awake ? @"1" : @"0" }) : nil);
    // Device Controls: hsdevices counts, limits and blocks per device, and tells pftun who goes through the
    // VPN. One device may be set to use it while the others don't.
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL devices = !teardown && OKBool(prefs, @"hotspotDevices");
    BOOL hadDevices = [fm fileExistsAtPath:[LD_DIR stringByAppendingString:@"/com.okasi.okasikit.hsdevices.plist"]];
    if (devices) {
        NSString *mode = vpn ? @"except\n" : @"only\n";
        // Before pftun starts, so nothing goes the wrong way until hsdevices has looked.
        if (![[NSString stringWithContentsOfFile:OK_HSVPN_PATH encoding:NSUTF8StringEncoding error:nil] hasPrefix:mode]) {
            [fm createDirectoryAtPath:OK_HSVPN_PATH.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            [mode writeToFile:OK_HSVPN_PATH atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        if (!vpn) for (NSDictionary *rule in OKHSRules().allValues) if ([rule[@"vpn"] isEqual:@"on"]) vpn = YES;
    }
    OKTrimLog(HSDEVICES_LOG);
    OKEnsureDaemon(@"com.okasi.okasikit.hsdevices", devices ? OKDaemonPlist(@"com.okasi.okasikit.hsdevices",
        @[ JB("/usr/libexec/okctl"), @"exec", @"40", HSDEVICES_BIN, @"run" ], HSDEVICES_LOG, nil) : nil);
    if (hadDevices && !devices) OKRun(@[ HSDEVICES_BIN, @"clear" ]);
    if (!devices) [fm removeItemAtPath:OK_HSVPN_PATH error:nil];   // after hsdevices has gone: it would write it again
    BOOL hadVPN = [fm fileExistsAtPath:[LD_DIR stringByAppendingString:@"/com.okasi.okasikit.pftun.plist"]];
    OKEnsureDaemon(@"com.okasi.okasikit.pftun", vpn ? OKDaemonPlist(@"com.okasi.okasikit.pftun",
        @[ @"/var/jb/usr/local/bin/pftun", @"run" ], @"/var/jb/var/log/pftun.log", nil) : nil);
    if (hadVPN && !vpn) OKRun(@[ @"/var/jb/usr/local/bin/pftun", @"del" ]);   // remove pf rules right away
}

#pragma mark - Remote Access (Tailscale)

// tailscaled runs in userspace-networking mode: it reaches hotspot devices
// with ordinary sockets from the phone (source 172.20.10.1), so there's no
// utun, no kernel forwarding, and nothing for pftun's route-to rule to catch.
// launchd gives /var/jb daemons a 6 MB memory limit, so it's started through
// `okctl exec`, which raises the limit and then execs it.
#define TS_BIN       JB("/usr/local/bin/tailscaled")
#define TS_CLI       JB("/usr/local/bin/tailscale")
#define TS_LOG       JB("/var/log/tailscaled.log")
#define TS_LABEL     @"com.okasi.okasikit.tailscaled"
#define TS_SOCK      "/var/run/tailscaled.socket"
#define TS_SUBNET    @"172.20.10.0/28"     // iOS's hotspot network
#define TS_MEMORY_MB @"200"

int memorystatus_control(uint32_t cmd, int32_t pid, uint32_t flags, void *buf, size_t size);
CFStringRef SCDynamicStoreCopyComputerName(void *store, CFStringEncoding *encoding);

static dispatch_queue_t gTSQueue;
static NSString *gTSLastState;
static dispatch_source_t gTSTimer;

// Every 30 s while Remote Access is on, never while it's off.
static void OKTSPace(BOOL on) {
    static int was = -1;
    if (!gTSTimer || on == was) return;
    was = on;
    dispatch_source_set_timer(gTSTimer, on ? dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC) : DISPATCH_TIME_FOREVER, 30 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
}

// It needs a second or two to connect: look again soon, up to a minute, so that Settings doesn't say
// "Starting" until the next 30 s. Runs on gTSQueue.
static void OKTSSyncAsync(void);
static void OKTSSoon(BOOL starting) {
    static int tries;
    static BOOL waiting;
    if (!starting) { tries = 0; return; }
    if (!gTSTimer || waiting || tries >= 30) return;
    waiting = YES;
    tries++;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), gTSQueue, ^{ waiting = NO; OKTSSyncAsync(); });
}

// One call to tailscaled's LocalAPI over its unix socket (HTTP/1.0, so the
// answer is never chunked). nil if tailscaled isn't up.
static id OKTSLocalAPI(NSString *method, NSString *path) {
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return nil;
    struct timeval tv = { 5, 0 };
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    struct sockaddr_un a = { .sun_family = AF_UNIX };
    strlcpy(a.sun_path, TS_SOCK, sizeof a.sun_path);
    NSMutableData *d = [NSMutableData data];
    if (connect(s, (struct sockaddr *)&a, sizeof a) == 0) {
        NSString *req = [NSString stringWithFormat:@"%@ %@ HTTP/1.0\r\nHost: local-tailscaled.sock\r\n\r\n", method, path];
        if (write(s, req.UTF8String, strlen(req.UTF8String)) > 0) {
            char buf[16384];
            ssize_t n;
            while ((n = read(s, buf, sizeof buf)) > 0) [d appendBytes:buf length:(NSUInteger)n];
        }
    }
    close(s);
    NSRange sep = [d rangeOfData:[@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, d.length)];
    if (sep.location == NSNotFound) return nil;
    NSString *head = [[NSString alloc] initWithData:[d subdataWithRange:NSMakeRange(0, sep.location)] encoding:NSUTF8StringEncoding];
    if (![head hasPrefix:@"HTTP/1.0 200"] && ![head hasPrefix:@"HTTP/1.1 200"]) return nil;
    NSData *body = [d subdataWithRange:NSMakeRange(NSMaxRange(sep), d.length - NSMaxRange(sep))];
    return [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
}

// The name set in Settings → General → About → Name (follows renames),
// as a DNS label.
static NSString *OKDeviceName(void) {
    CFStringRef cn = SCDynamicStoreCopyComputerName(NULL, NULL);
    NSString *n = cn ? (__bridge_transfer NSString *)cn : nil;
    if (!n.length) { char h[256] = { 0 }; gethostname(h, sizeof h - 1); n = @(h); }
    // Tailscale takes a DNS label: "Okasi's iPhone 8" -> "okasis-iphone-8".
    n = [[n stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] lowercaseString];
    NSMutableString *label = [NSMutableString string];
    for (NSUInteger i = 0; i < n.length; i++) {
        unichar c = [n characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) [label appendFormat:@"%C", c];
        else if (c == '\'' || c == 0x2019) continue;
        else if (label.length && ![label hasSuffix:@"-"]) [label appendString:@"-"];
    }
    while ([label hasSuffix:@"-"]) [label deleteCharactersInRange:NSMakeRange(label.length - 1, 1)];
    if (label.length > 63) label = [[label substringToIndex:63] mutableCopy];
    while ([label hasSuffix:@"-"]) [label deleteCharactersInRange:NSMakeRange(label.length - 1, 1)];
    return label.length ? label : @"iphone";
}

// The hotspot's network while it's up (bridge100), else iOS's usual one.
static NSString *OKHotspotSubnet(void) {
    NSString *net = nil;
    struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) != 0) return TS_SUBNET;
    for (struct ifaddrs *i = ifs; i; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !i->ifa_netmask || strcmp(i->ifa_name, "bridge100") != 0) continue;
        uint32_t addr = ntohl(((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr);
        uint32_t mask = ntohl(((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr);
        struct in_addr n = { htonl(addr & mask) };
        net = [NSString stringWithFormat:@"%s/%d", inet_ntoa(n), __builtin_popcount(mask)];
        break;
    }
    freeifaddrs(ifs);
    return net ?: TS_SUBNET;
}

// What each hotspot device is (okasikit-identify's answer), by MAC, so it's
// worked out once per device rather than on every refresh.
#define IDENTIFY_BIN    JB("/usr/libexec/okasikit-identify")
static dispatch_queue_t gIdentifyQueue;
static NSMutableSet *gIdentifying;
static void OKTSSyncAsync(void);

// Like OKRun, returning what the program printed.
static NSData *OKRunOutput(NSArray<NSString *> *argv) {
    int fd[2];
    if (pipe(fd) != 0) return nil;
    char **args = calloc(argv.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argv.count; i++) args[i] = (char *)argv[i].UTF8String;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
    posix_spawn_file_actions_addclose(&fa, fd[0]);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    pid_t pid;
    NSMutableData *d = [NSMutableData data];
    int ok = posix_spawn(&pid, args[0], &fa, NULL, args, environ);
    close(fd[1]);
    if (ok == 0) {
        char buf[4096];
        ssize_t n;
        while ((n = read(fd[0], buf, sizeof buf)) > 0) [d appendBytes:buf length:(NSUInteger)n];
        waitpid(pid, NULL, 0);
    }
    close(fd[0]);
    posix_spawn_file_actions_destroy(&fa);
    free(args);
    return ok == 0 ? d : nil;
}

static void OKIdentify(NSString *ip, NSString *mac) {
    if (!gIdentifyQueue) {
        gIdentifyQueue = dispatch_queue_create("com.okasi.okasikit.identify", DISPATCH_QUEUE_SERIAL);
        gIdentifying = [NSMutableSet set];
    }
    @synchronized (gIdentifying) {
        if ([gIdentifying containsObject:mac]) return;
        [gIdentifying addObject:mac];
    }
    dispatch_async(gIdentifyQueue, ^{ @autoreleasepool {
        NSData *out = OKRunOutput(@[ JB("/usr/bin/python3"), IDENTIFY_BIN, ip, mac ]);
        NSDictionary *info = out.length ? [NSJSONSerialization JSONObjectWithData:out options:0 error:nil] : nil;
        NSMutableDictionary *all = [[NSDictionary dictionaryWithContentsOfFile:OK_DEVICES_PATH] mutableCopy] ?: [NSMutableDictionary dictionary];
        BOOL isNew = !all[mac];
        if ([info isKindOfClass:NSDictionary.class]) {
            all[mac] = @{ @"ip": ip, @"checked": [NSDate date], @"info": info };
            if (isNew) OKLog(@"hotspot device %@: %@ (%@)", ip, info[@"name"], [info[@"kind"] length] ? info[@"kind"] : @"unknown kind");
        } else {
            // Leave a stamp so a failing check isn't retried every 30 s.
            NSMutableDictionary *e = [all[mac] mutableCopy] ?: [NSMutableDictionary dictionary];
            e[@"ip"] = ip; e[@"checked"] = [NSDate date];
            all[mac] = e;
        }
        // Forget devices not seen for a month.
        for (NSString *m in all.allKeys)
            if (-[all[m][@"checked"] timeIntervalSinceNow] > 30 * 86400) [all removeObjectForKey:m];
        [all writeToFile:OK_DEVICES_PATH atomically:YES];
        lchown(OK_DEVICES_PATH.fileSystemRepresentation, 501, 501);
        @synchronized (gIdentifying) { [gIdentifying removeObject:mac]; }
        OKTSSyncAsync();
    } });
}

// Add names and details to the ARP list; check devices that are new, moved
// to another address, or last checked over 15 minutes ago.
static NSArray *OKDescribeClients(NSArray *clients) {
    NSDictionary *known = [NSDictionary dictionaryWithContentsOfFile:OK_DEVICES_PATH] ?: @{};
    NSMutableArray *out = [NSMutableArray array];
    BOOL can = [[NSFileManager defaultManager] isExecutableFileAtPath:IDENTIFY_BIN];
    for (NSDictionary *c in clients) {
        NSMutableDictionary *d = [c mutableCopy];
        NSDictionary *k = known[c[@"mac"]];
        NSDictionary *info = [k[@"info"] isKindOfClass:NSDictionary.class] ? k[@"info"] : nil;
        if (info) d[@"info"] = info;
        BOOL stale = !k || ![k[@"ip"] isEqual:c[@"ip"]] || -[k[@"checked"] timeIntervalSinceNow] > 15 * 60;
        if (can && stale) OKIdentify(c[@"ip"], c[@"mac"]);
        if (!info && can) d[@"identifying"] = @YES;
        [out addObject:d];
    }
    return out;
}

static void OKTSWriteState(NSDictionary *state) {
    NSMutableDictionary *old = [[NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH] mutableCopy];
    [old removeObjectForKey:@"updated"];
    if ([old isEqualToDictionary:state]) return;
    NSMutableDictionary *d = [state mutableCopy];
    d[@"updated"] = [NSDate date];
    [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    [d writeToFile:OK_TAILSCALE_PATH atomically:YES];
    lchown(OK_TAILSCALE_PATH.fileSystemRepresentation, 501, 501);
    notify_post(OK_NOTIFY_TS_CHANGED);
    NSString *st = state[@"state"];
    if (![st isEqual:gTSLastState]) OKLog(@"tailscale: %@%@", st, [st isEqual:@"Running"] ? [NSString stringWithFormat:@" as %@ (%@)", state[@"name"], state[@"ip"]] : @"");
    gTSLastState = st;
}

// Logs that aren't ours to quieten, or that grow with use; keep them from filling the disk.
static void OKTrimLog(NSString *log) {
    struct stat st;
    if (stat(log.fileSystemRepresentation, &st) != 0 || st.st_size < 2 * 1024 * 1024) return;
    NSString *old = [log stringByAppendingString:@".old"];
    [[NSFileManager defaultManager] removeItemAtPath:old error:nil];
    [[NSFileManager defaultManager] copyItemAtPath:log toPath:old error:nil];
    truncate(log.fileSystemRepresentation, 0);   // launchd appends, so writing carries on at the start
}

static NSArray *OKTSWantRoutes(NSDictionary *prefs) {
    return OKBool(prefs, @"tailscaleShareHotspot") ? @[ OKHotspotSubnet() ] : @[];
}

static NSArray *OKTSUpArgs(NSDictionary *prefs) {
    return @[ TS_CLI, @"up", @"--reset", [@"--hostname=" stringByAppendingString:OKDeviceName()],
              [@"--advertise-routes=" stringByAppendingString:[OKTSWantRoutes(prefs) componentsJoinedByString:@","]], @"--timeout=20s" ];
}

// Read tailscaled's state, put the device name and hotspot route right, and
// record what the Settings pane shows. Runs on gTSQueue.
static void OKTSSync(NSDictionary *prefs) {
    if (!OKBool(prefs, @"tailscaleEnabled")) { OKTSSoon(NO); OKTSWriteState(@{ @"enabled": @NO, @"state": @"Off" }); return; }
    NSString *hotspotIP = nil;
    NSArray *clients = OKHotspotClients(&hotspotIP);
    OKTrimLog(TS_LOG);
    NSDictionary *st = OKTSLocalAPI(@"GET", @"/localapi/v0/status");
    if (![st isKindOfClass:NSDictionary.class]) { OKTSSoon(YES); OKTSWriteState(@{ @"enabled": @YES, @"state": @"Starting" }); return; }
    NSString *backend = st[@"BackendState"] ?: @"NoState";
    NSDictionary *me = [st[@"Self"] isKindOfClass:NSDictionary.class] ? st[@"Self"] : @{};
    OKTSSoon([backend isEqual:@"Starting"] || [backend isEqual:@"NoState"]);
    BOOL loggedIn = [st[@"HaveNodeKey"] boolValue] && ![backend isEqual:@"NeedsLogin"];
    NSArray *want = OKTSWantRoutes(prefs);
    NSString *name = OKDeviceName();
    if (loggedIn) {
        NSDictionary *tp = OKTSLocalAPI(@"GET", @"/localapi/v0/prefs");
        NSArray *have = [tp[@"AdvertiseRoutes"] isKindOfClass:NSArray.class] ? tp[@"AdvertiseRoutes"] : @[];
        if ([backend isEqual:@"Stopped"]) {
            OKLog(@"tailscale: was stopped, starting it");
            OKRun(OKTSUpArgs(prefs));
        } else if (tp && (![tp[@"Hostname"] isEqual:name] || ![have isEqualToArray:want])) {
            OKLog(@"tailscale: name %@, sharing %@", name, want.count ? want[0] : @"nothing");
            OKRun(@[ TS_CLI, @"set", [@"--hostname=" stringByAppendingString:name],
                     [@"--advertise-routes=" stringByAppendingString:[want componentsJoinedByString:@","]] ]);
        }
    }
    NSString *ip = @"";
    for (NSString *a in [me[@"TailscaleIPs"] isKindOfClass:NSArray.class] ? me[@"TailscaleIPs"] : @[])
        if ([a rangeOfString:@":"].location == NSNotFound) { ip = a; break; }
    NSArray *primary = [me[@"PrimaryRoutes"] isKindOfClass:NSArray.class] ? me[@"PrimaryRoutes"] : @[];
    NSString *dns = [me[@"DNSName"] isKindOfClass:NSString.class] ? me[@"DNSName"] : @"";
    if ([dns hasSuffix:@"."]) dns = [dns substringToIndex:dns.length - 1];
    NSDictionary *tailnet = [st[@"CurrentTailnet"] isKindOfClass:NSDictionary.class] ? st[@"CurrentTailnet"] : @{};
    OKTSWriteState(@{
        @"enabled": @YES,
        @"state": backend,
        @"loggedIn": @(loggedIn),
        @"authURL": [st[@"AuthURL"] isKindOfClass:NSString.class] ? st[@"AuthURL"] : @"",
        @"name": dns.length ? [dns componentsSeparatedByString:@"."][0] : ([me[@"HostName"] isKindOfClass:NSString.class] ? me[@"HostName"] : name),
        @"dnsName": dns,
        @"ip": ip,
        @"tailnet": [tailnet[@"Name"] isKindOfClass:NSString.class] ? tailnet[@"Name"] : @"",
        @"subnet": want.count ? want[0] : @"",
        @"subnetApproved": @(want.count && [primary containsObject:want[0]]),
        @"hotspotOn": @(hotspotIP != nil),
        @"clients": OKDescribeClients(clients),
    });
}

static void OKTSSyncAsync(void) {
    dispatch_async(gTSQueue, ^{ @autoreleasepool { OKTSSync(OKReadPrefs()); } });
}

// Log In: start an interactive login (`tailscale up` returns after its
// timeout; the login stays open in tailscaled) and publish the link as soon
// as it appears, for the pane to open in Safari.
static void OKTSLogin(void) {
    dispatch_async(gTSQueue, ^{
        NSDictionary *prefs = OKReadPrefs();
        if (!OKBool(prefs, @"tailscaleEnabled")) return;
        OKLog(@"tailscale: login requested");
        OKRunDetached(OKTSUpArgs(prefs));
        for (int i = 0; i < 20; i++) {
            usleep(1000 * 1000);
            @autoreleasepool { OKTSSync(prefs); }
            NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH];
            if ([s[@"authURL"] length] || [s[@"loggedIn"] boolValue]) break;
        }
    });
}

static void OKTSLogout(void) {
    dispatch_async(gTSQueue, ^{
        OKLog(@"tailscale: logging out");
        OKRun(@[ TS_CLI, @"logout" ]);
        @autoreleasepool { OKTSSync(OKReadPrefs()); }
    });
}

static void OKApplyTailscale(NSDictionary *prefs, BOOL teardown) {
    // A hand-made install from before OkasiKit shipped Tailscale (same state
    // folder, so the login carries over): take it over and keep it on.
    NSString *legacy = [LD_DIR stringByAppendingString:@"/com.tailscale.tailscaled.plist"];
    if (!teardown && [[NSFileManager defaultManager] fileExistsAtPath:legacy]) {
        if (![NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH][@"tailscaleEnabled"]) {
            OKWriteSetting(@"tailscaleEnabled", @YES);
            prefs = OKReadPrefs();
        }
        OKEnsureDaemon(@"com.tailscale.tailscaled", nil);
        [[NSFileManager defaultManager] removeItemAtPath:JB("/usr/local/bin/tsjetsam") error:nil];
    }
    BOOL on = !teardown && OKBool(prefs, @"tailscaleEnabled") && [[NSFileManager defaultManager] isExecutableFileAtPath:TS_BIN];
    [[NSFileManager defaultManager] createDirectoryAtPath:JB("/var/lib/tailscale") withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
    OKEnsureDaemon(TS_LABEL, on ? OKDaemonPlist(TS_LABEL,
        @[ JB("/usr/libexec/okctl"), @"exec", TS_MEMORY_MB, TS_BIN, @"--tun=userspace-networking",
           @"--statedir=/var/jb/var/lib/tailscale", @"--port=41641", @"--no-logs-no-support" ],
        TS_LOG, @{ @"GOMEMLIMIT": @"120MiB" }) : nil);
    if (teardown) { OKTSWriteState(@{ @"enabled": @NO, @"state": @"Off" }); return; }
    if (gDaemon) { OKTSPace(on); OKTSSyncAsync(); }
}

#pragma mark - Web dashboard

// The server gives up root itself, before it listens (Tools/dashboard).
static void OKApplyDash(NSDictionary *prefs, BOOL teardown) {
    NSString *bin = JB("/usr/libexec/okasikit-dashboard"), *log = JB("/var/log/dashboard.log"), *label = @"com.okasi.okasikit.dashboard";
    NSString *pw = [prefs[@"dashPassword"] isKindOfClass:NSString.class] ? prefs[@"dashPassword"] : @"";
    BOOL on = !teardown && OKBool(prefs, @"dashEnabled") && pw.length && [[NSFileManager defaultManager] isExecutableFileAtPath:bin];
    OKTrimLog(log);
    OKEnsureDaemon(label, on ? OKDaemonPlist(label, @[ JB("/usr/libexec/okctl"), @"exec", @"150", bin, OKBool(prefs, @"dashLAN") ? @"lan" : @"local" ], log, nil) : nil);
    if (!on && access(OK_DASH_AX_PATH, F_OK) == 0) OKRun(@[ bin, @"reset" ]);   // it was killed before it could
    int token;
    if (on || notify_register_check(OK_NOTIFY_VIEWERS, &token) != NOTIFY_STATUS_OK) return;
    // Nobody is watching any more: SpringBoard's red dot goes by this.
    uint64_t n = 0;
    if (notify_get_state(token, &n) == NOTIFY_STATUS_OK && n) { notify_set_state(token, 0); notify_post(OK_NOTIFY_VIEWERS); }
    notify_cancel(token);
}

#pragma mark - Share Private Relay

static void OKApplyRelay(NSDictionary *prefs, BOOL teardown) {
    NSString *bin = JB("/usr/libexec/okasikit-relay"), *log = JB("/var/log/relay.log"), *label = @"com.okasi.okasikit.relay";
    NSString *pw = [prefs[@"relayPassword"] isKindOfClass:NSString.class] ? prefs[@"relayPassword"] : @"";
    BOOL on = !teardown && OKBool(prefs, @"relayEnabled") && pw.length && [[NSFileManager defaultManager] isExecutableFileAtPath:bin];
    OKTrimLog(log);
    OKEnsureDaemon(label, on ? OKDaemonPlist(label, @[ JB("/usr/libexec/okctl"), @"exec", @"150", bin, OKBool(prefs, @"relayLAN") ? @"lan" : @"local" ], log, nil) : nil);
    if (!on) unlink(OK_RELAY_PATH.fileSystemRepresentation);
}

#pragma mark - System services

static NSString *OKBootID(void) {
    struct timeval tv; size_t len = sizeof tv;
    return sysctlbyname("kern.boottime", &tv, &len, NULL, 0) == 0 ? [NSString stringWithFormat:@"%ld", (long)tv.tv_sec] : @"";
}

// iOS's own switches go off with the services: iOS would otherwise go on offering a Siri that can't answer, and a
// microphone on the keyboard that asks to turn Dictation on. Written directly: asking iOS to (AFPreferences) goes
// through assistantd, which would also change what Apple has stored.
static void OKApplySiri(BOOL off) {
    CFStringRef domain = CFSTR("com.apple.assistant.support"), user = CFSTR("mobile");
    NSDictionary *values = @{ @"Assistant Enabled": @NO, @"Dictation Enabled": @NO, @"Suppress Dictation Opt In": @YES };   // while Siri is off
    NSDictionary *was = [NSDictionary dictionaryWithContentsOfFile:SIRI_PATH];   // the ones that were different
    if (!off && !was) return;
    NSMutableDictionary *mine = [NSMutableDictionary dictionaryWithDictionary:was];
    NSMutableArray *change = [NSMutableArray array];
    CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost);
    for (NSString *key in values) {
        id v = CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)key, domain, user, kCFPreferencesAnyHost));
        BOOL isOff = ([v respondsToSelector:@selector(boolValue)] && [v boolValue]) == [values[key] boolValue];
        if (off ? isOff : (!isOff || !was[key])) continue;
        mine[key] = @YES;
        [change addObject:key];
    }
    if (off && change.count) {   // remembered before anything changes
        [[NSFileManager defaultManager] createDirectoryAtPath:STATE_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        if (![mine writeToFile:SIRI_PATH atomically:YES]) return;
    }
    for (NSString *key in change) {
        CFBooleanRef v = [values[key] boolValue] == off ? kCFBooleanTrue : kCFBooleanFalse;
        CFPreferencesSetValue((__bridge CFStringRef)key, v, domain, user, kCFPreferencesAnyHost);
        if (![key isEqual:@"Dictation Enabled"]) continue;
        CFPreferencesSetValue((__bridge CFStringRef)key, v, CFSTR("com.apple.UIKit"), user, kCFPreferencesAnyHost);   // the keyboard's copy
        CFPreferencesSynchronize(CFSTR("com.apple.UIKit"), user, kCFPreferencesAnyHost);
    }
    if (change.count) {
        CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost);
        notify_post("kAFPreferencesDidChangeDarwinNotification");
        notify_post("AFAssistantEnablementDidChangeDarwinNotification");
        notify_post("AFDictationEnablementDidChangeDarwinNotification");
        OKLog(@"Siri's settings %@", off ? @"turned off" : @"restored");
    }
    if (!off) [[NSFileManager defaultManager] removeItemAtPath:SIRI_PATH error:nil];
}

// Without the Watch app, nanotimekitcompaniond quits as soon as it starts and leaves the message that started it
// unread, so launchd starts it again, all day (95,000 times in 16 days here). It can't do anything without the app.
static BOOL gWatchGone;   // as last applied
static BOOL OKWatchAppGone(void) {
    Class P = NSClassFromString(@"LSApplicationProxy");
    if (![[P applicationProxyForIdentifier:@"com.apple.Preferences"] isInstalled]) return NO;   // can't tell now
    return ![[P applicationProxyForIdentifier:@"com.apple.Bridge"] isInstalled];
}

static void OKApplyServices(NSDictionary *prefs, BOOL teardown) {
    NSMutableSet *want = [NSMutableSet set];
    if (!teardown && OKBool(prefs, @"perfEnabled"))
        for (NSString *l in OKPerfServices()) {
            id v = prefs[[@"perf." stringByAppendingString:l]];
            if (!v || [v boolValue]) [want addObject:l];
        }
    if (!teardown && OKBool(prefs, @"blockOTA")) [want addObjectsFromArray:OKOTAServices()];
    if (!teardown) [OKFeatureServices() enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSArray *labels, BOOL *stop) {
        if (OKBool(prefs, key)) [want addObjectsFromArray:labels];
    }];
    gWatchGone = OKWatchAppGone();
    if (!teardown && gWatchGone) [want addObject:@"com.apple.nanotimekitcompaniond"];
    BOOL siriOff = !teardown && OKBool(prefs, @"siriOff");
    if (siriOff) [want addObjectsFromArray:OKSiriServices()];
    OKApplySiri(siriOff);   // first: assistantd reads them when it's back

    [[NSFileManager defaultManager] createDirectoryAtPath:STATE_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:UNLOADED_PATH];
    NSMutableSet *unloaded = [NSMutableSet set];
    if ([state[@"boot"] isEqual:OKBootID()]) [unloaded addObjectsFromArray:state[@"labels"] ?: @[]];   // a reboot restored everything

    for (NSString *l in want) {
        if ([unloaded containsObject:l]) continue;
        NSString *p = [NSString stringWithFormat:@"/System/Library/LaunchDaemons/%@.plist", l];
        if (![[NSFileManager defaultManager] fileExistsAtPath:p]) continue;
        OKLaunchctl(@"unload", p);
        [unloaded addObject:l];
        OKLog(@"service %@ stopped", l);
    }
    for (NSString *l in [unloaded copy]) {
        if ([want containsObject:l]) continue;
        OKLaunchctl(@"load", [NSString stringWithFormat:@"/System/Library/LaunchDaemons/%@.plist", l]);
        [unloaded removeObject:l];
        OKLog(@"service %@ restored", l);
    }
    [@{ @"boot": OKBootID(), @"labels": unloaded.allObjects } writeToFile:UNLOADED_PATH atomically:YES];
}

#pragma mark - Containers


static BOOL OKAppEmpty(NSDictionary *app) {
    return ![app[@"containers"] count] && ![app[@"active"] length] && ![app[@"def"] count] && ![app[@"trash"] count];
}

// `none` when there certainly isn't one: the lookup gave the same error as for one that never was. Any other
// means containermanagerd couldn't say.
static MCMAppDataContainer *OKFindContainer(NSString *identifier, BOOL *none) {
    NSError *err = nil, *never = nil;
    Class M = NSClassFromString(@"MCMAppDataContainer");
    MCMAppDataContainer *c = [M containerWithIdentifier:identifier createIfNecessary:NO existed:NULL error:&err];
    if (c) return c;
    if ([M containerWithIdentifier:OKAltIdentifier(NSUUID.UUID.UUIDString) createIfNecessary:NO existed:NULL error:&never]) return nil;
    *none = err && never && err.code == never.code && [err.domain isEqual:never.domain];
    return nil;
}

// Everything a container left: its data, its folders in app groups and its keychain items (Tweaks/OKIdentity).
// NO: something is still there (containermanagerd was restarting, the phone hasn't been unlocked yet); it stays on the list.
static BOOL OKEraseStore(NSString *store) {
    if (!OKIsStore(store)) return YES;
    BOOL none = NO;
    MCMAppDataContainer *c = OKFindContainer(OKAltIdentifier(store), &none);
    BOOL ok = c || none;
    if (c) {
        __block BOOL destroyed = NO;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [c destroyContainerWithCompletion:^(id e) { destroyed = !e; dispatch_semaphore_signal(sem); }];
        ok = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0 && destroyed;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *groups = @"/private/var/mobile/Containers/Shared/AppGroup";
    for (NSString *g in [fm contentsOfDirectoryAtPath:groups error:nil]) {
        NSString *p = [NSString stringWithFormat:@"%@/%@/" OK_GROUP_DIR "/%@", groups, g, store];
        if ([fm fileExistsAtPath:p] && ![fm removeItemAtPath:p error:nil]) ok = NO;
    }
    if (OKRun(@[ JB("/usr/libexec/okctl"), @"exec", @"60", JB("/usr/libexec/okctl"), @"keychain-erase", store ]) != 0) ok = NO;
    OKLog(ok ? @"container %@ erased" : @"container %@ couldn't be erased yet", store);
    return ok;
}

// In the background: opening another container shouldn't wait for it. The list survives a restart.
static void OKEmptyTrash(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.okasi.okctl.trash", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(q, ^{
        @autoreleasepool {
            NSMutableArray *done = [NSMutableArray array];
            NSDictionary *apps = OKContainersLoad()[@"apps"];
            for (NSString *bid in apps) for (NSString *store in apps[bid][@"trash"]) if (OKEraseStore(store)) [done addObject:store];
            if (!done.count) return;
            dispatch_async(gQueue ?: dispatch_get_main_queue(), ^{
                NSMutableDictionary *state = OKContainersLoad();
                for (NSString *bid in [state[@"apps"] allKeys]) {
                    NSMutableDictionary *app = state[@"apps"][bid];
                    NSMutableArray *left = [app[@"trash"] mutableCopy];
                    [left removeObjectsInArray:done];
                    if (left.count) app[@"trash"] = left; else [app removeObjectForKey:@"trash"];
                    if (OKAppEmpty(app)) [state[@"apps"] removeObjectForKey:bid];
                }
                OKContainersSave(state);
            });
        }
    });
}

// Really uninstalled: an offloaded or updating app can look it too, but still has its data container.
static BOOL OKAppGone(NSString *bid) {
    if ([[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] isInstalled]) return NO;
    BOOL none = NO;
    OKFindContainer(bid, &none);
    return none;
}

// The process that holds the containers' network rules (net.m) runs once a container has a connection of its own.
static void OKApplyNet(NSDictionary *state, BOOL teardown) {
    NSString *label = @"com.okasi.okasikit.net", *me = JB("/usr/libexec/okctl"), *log = JB("/var/log/okasikit-net.log");
    OKTrimLog(log);
    BOOL on = !teardown && OKNetWanted(state);
    OKEnsureDaemon(label, on ? OKDaemonPlist(label, @[ me, @"exec", @"60", me, @"net" ], log, nil) : nil);
}

// Compared with last time: apps that now have other data are closed, and so are those with a new lock.
// SpringBoard closes an app itself before it opens another container of it. okctl's own commands, a deletion and
// turning Containers off or on don't: an app left open would go on in the data it had, under the other's name.
// The lock's cover is only in apps that were started with something to look after.
static BOOL OKSwitched(NSDictionary *state) {
    static NSDictionary *last;
    static NSSet *locked;
    BOOL on = OKBool(OKReadPrefs(), @"containersEnabled"), moved = NO;
    NSDictionary *now = on ? OKContainersActiveMap(state) : @{};
    NSMutableSet *lock = [NSMutableSet set];
    if (on) for (NSString *bid in state[@"apps"]) if ([OKContainer(state[@"apps"][bid], state[@"apps"][bid][@"active"])[@"lock"] boolValue]) [lock addObject:bid];
    if (last) {
        NSMutableSet *apps = [NSMutableSet setWithArray:now.allKeys];
        [apps addObjectsFromArray:last.allKeys];
        for (NSString *bid in apps) if (![last[bid] isEqual:now[bid]] && last[bid] != now[bid]) { OKCloseApp(bid); moved = YES; }
        for (NSString *bid in lock) if (![locked containsObject:bid]) OKCloseApp(bid);
    }
    last = now;
    locked = lock;
    if (!moved) return NO;
    // cfprefsd remembers where each app's settings are; a new one asks again.
    OKRestartPrefs();
    OKLog(@"active containers changed: %@", now);
    return YES;
}

static void OKProcessContainers(void) {
    NSData *before = [NSData dataWithContentsOfFile:OK_CONTAINERS_PATH];
    NSMutableDictionary *state = OKContainersLoad();
    NSMutableDictionary *apps = state[@"apps"];
    OKNetIngest(state, ^(NSString *m) { OKLog(@"%@", m); });
    for (NSString *bid in [apps.allKeys copy]) {
        NSMutableDictionary *app = apps[bid];
        BOOL gone = OKAppGone(bid);
        NSMutableArray *containers = app[@"containers"];
        for (NSMutableDictionary *c in [containers copy]) {
            NSString *cid = c[@"id"];
            if ([c[@"deleted"] boolValue] || gone) {
                if ([c[@"created"] boolValue]) app[@"trash"] = [(app[@"trash"] ?: @[]) arrayByAddingObject:OKStore(c)];
                OKNetForget(cid);
                [containers removeObject:c];
                if ([app[@"active"] isEqual:cid]) app[@"active"] = @"";
                continue;
            }
            if (![c[@"created"] boolValue] || ![c[@"path"] length]) {
                // runningboardd sets HOME from "path", so it's kept for every created container.
                NSError *err = nil;
                MCMAppDataContainer *mc = [NSClassFromString(@"MCMAppDataContainer") containerWithIdentifier:OKAltIdentifier(OKStore(c)) createIfNecessary:YES existed:NULL error:&err];
                if (mc.url.path.length) {
                    if (![c[@"created"] boolValue]) OKLog(@"container %@ (%@) for %@ created at %@", cid, c[@"name"], bid, mc.url.path);
                    c[@"created"] = @YES;
                    c[@"path"] = mc.url.path;
                } else OKLog(@"container %@ for %@ could not be created: %@", cid, bid, err);
            }
        }
        if (gone && app[@"def"]) { OKNetForget(OKNetID(bid, @"")); [app removeObjectForKey:@"def"]; }
        if (OKAppEmpty(app)) [apps removeObjectForKey:bid];
    }
    // SpringBoard changed something meanwhile: start over from its version instead of undoing it.
    NSData *now = [NSData dataWithContentsOfFile:OK_CONTAINERS_PATH];
    if (before != now && ![before isEqual:now]) { OKProcessContainers(); return; }
    if (OKContainersSave(state)) OKNetIngested();
    OKSwitched(state);
    OKApplyNet(state, NO);
    notify_post(OK_NOTIFY_CONT_CHANGED);
    OKEmptyTrash();
    // containermanagerd may not be running; a lookup starts it, and it reads the new state then.
    for (NSString *bid in apps) [NSClassFromString(@"MCMAppDataContainer") containerWithIdentifier:bid createIfNecessary:NO existed:NULL error:NULL];
}

#pragma mark - Battery (charge limit)

// IOKit, declared here because the SDK ships no IOKit headers for iOS.
typedef mach_port_t io_object_t;
typedef io_object_t io_service_t;
typedef struct IONotificationPort *IONotificationPortRef;
typedef void (*IOServiceInterestCallback)(void *refcon, io_service_t service, uint32_t messageType, void *messageArgument);
extern const mach_port_t kIOMasterPortDefault;
CFMutableDictionaryRef IOServiceMatching(const char *name);
io_service_t IOServiceGetMatchingService(mach_port_t master, CFDictionaryRef matching);
kern_return_t IORegistryEntrySetCFProperties(io_object_t entry, CFTypeRef properties);
kern_return_t IORegistryEntrySetCFProperty(io_object_t entry, CFStringRef name, CFTypeRef value);
kern_return_t IORegistryEntryCreateCFProperties(io_object_t entry, CFMutableDictionaryRef *properties, CFAllocatorRef allocator, uint32_t options);
IONotificationPortRef IONotificationPortCreate(mach_port_t master);
void IONotificationPortSetDispatchQueue(IONotificationPortRef notify, dispatch_queue_t queue);
kern_return_t IOServiceAddInterestNotification(IONotificationPortRef port, io_service_t service, const char *interestType,
                                               IOServiceInterestCallback callback, void *refCon, io_object_t *notification);

static io_service_t gBattery;
static int gInhibited = -1;          // what we last told the battery: -1 unknown
static CFAbsoluteTime gInhibitSetAt;
static dispatch_source_t gBatteryTimer;
static void OKBatteryPace(BOOL plugged);

static io_service_t OKBattery(void) {
    if (!gBattery) gBattery = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (!gBattery) gBattery = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("IOPMPowerSource"));
    return gBattery;
}

static NSDictionary *OKBatteryProps(void) {
    CFMutableDictionaryRef d = NULL;
    if (!OKBattery() || IORegistryEntryCreateCFProperties(OKBattery(), &d, kCFAllocatorDefault, 0) != KERN_SUCCESS || !d) return nil;
    return (__bridge_transfer NSDictionary *)d;
}

// PredictiveChargingInhibit is the switch iOS's own Optimised Charging uses to
// hold at 80%; it pauses charging while the phone keeps running on the charger.
static void OKBatteryInhibit(BOOL inhibit) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // Re-assert now and then: some batteries forget it after a replug.
    if (gInhibited == inhibit && now >= gInhibitSetAt && now - gInhibitSetAt < 60) return;
    NSDictionary *d = @{ @"IsCharging": @YES, @"PredictiveChargingInhibit": @(inhibit) };
    kern_return_t kr = OKBattery() ? IORegistryEntrySetCFProperties(OKBattery(), (__bridge CFTypeRef)d) : KERN_FAILURE;
    if (gInhibited != inhibit) OKLog(@"charging %@ (kr=%d)", inhibit ? @"paused at limit" : @"allowed", kr);
    gInhibited = inhibit;
    gInhibitSetAt = now;
}

#pragma mark - Limit Charging

// Kept on disk: a new process that didn't know charging is paused would top the battery up again.
#define OK_LIMIT_PATH @"/var/jb/var/mobile/Library/OkasiKit/limit.plist"

// Whether charging has to be paused.
static BOOL OKLimitHolds(BOOL enabled, int limit, int level, BOOL plugged, BOOL charging) {
    static OKLimitState s;
    static BOOL loaded;
    if (!loaded) {
        loaded = YES;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:OK_LIMIT_PATH];
        s = (OKLimitState){ .held = [d[@"held"] boolValue], .limit = [d[@"limit"] intValue], .from = 100,
                            .rise = d[@"rise"] ? MIN(OK_LIMIT_RISE_MAX, MAX(0, [d[@"rise"] doubleValue])) : OK_LIMIT_RISE };
        if (s.held && enabled) gInhibited = 1;   // set by the process before this one; sent again below
    }
    OKLimitState was = s;
    BOOL hold = NO;
    if (enabled) hold = OKLimitDecide(&s, limit, level, plugged, charging, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9);
    else { s.held = false; s.from = 100; s.since = 0; }
    if (!gDaemon) return hold;
    if (was.since > 0 && s.since == 0 && s.rise != was.rise)
        OKLog(@"the level rose %d%% after charging stopped; from now on it stops at %d%% for a limit of %d%%", s.peak - s.base, OKLimitStop(&s, limit), limit);
    if (s.held != was.held || s.limit != was.limit || s.rise != was.rise) {
        [@{ @"held": @(s.held), @"limit": @(s.limit), @"rise": @(s.rise) } writeToFile:OK_LIMIT_PATH atomically:YES];
        lchown(OK_LIMIT_PATH.fileSystemRepresentation, 501, 501);
    }
    return hold;
}

#pragma mark - Never Pause Charging

// iOS pauses charging on its own: Optimised Battery Charging holds at 80%
// until it predicts you'll unplug, and Clean Energy Charging waits for
// greener grid power. Both are PowerUI features with the same switches the
// Settings app uses. "Never Pause Charging" turns them off, remembers which
// ones it turned off, and turns those back on when it's switched off again
// (or OkasiKit is removed). The MagSafe Battery Pack limit and the battery's
// own heat protection are left alone.
#define OK_NOPAUSE_PATH @"/var/jb/var/mobile/Library/OkasiKit/nopause.plist"
static id OKSmartCharge(void) {
    static id client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY);
        Class k = NSClassFromString(@"PowerUISmartChargeClient");
        if ([k instancesRespondToSelector:@selector(initWithClientName:)])
            client = ((id (*)(id, SEL, id))objc_msgSend)([k alloc], @selector(initWithClientName:), @"com.okasi.okasikit");
    });
    return client;
}

// For the state queries, which return an NSUInteger (0 off, 1 on, 2 off for now).
static BOOL OKSmartCall(id c, NSString *sel, unsigned long *result, BOOL quiet) {
    SEL s = NSSelectorFromString(sel);
    if (![c respondsToSelector:s]) return NO;
    NSError *e = nil;
    unsigned long r = ((unsigned long (*)(id, SEL, NSError **))objc_msgSend)(c, s, &e);
    if (result) *result = r;
    if (e && !quiet) OKLog(@"%@ failed: %@", sel, e);
    return !e;
}

// For the enable/disable calls, which return BOOL (only the low byte is set).
static BOOL OKSmartDo(id c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (![c respondsToSelector:s]) return NO;
    NSError *e = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(c, s, &e);
    if (!ok || e) OKLog(@"%@ failed: %@", sel, e);
    return ok && !e;
}

static void OKApplyNoPause(NSDictionary *prefs, BOOL teardown) {
    id c = OKSmartCharge();
    if (!c) return;
    BOOL want = !teardown && OKBool(prefs, @"chargeNoPause");
    NSDictionary *was = [NSDictionary dictionaryWithContentsOfFile:OK_NOPAUSE_PATH] ?: @{};
    NSMutableDictionary *ours = [was mutableCopy];
    // name, read state, turn off, turn on
    NSArray *features = @[ @[ @"OptimizedCharging", @"isSmartChargingCurrentlyEnabled:", @"disableSmartCharging:", @"enableSmartCharging:" ],
                           @[ @"CleanEnergyCharging", @"isCECCurrentlyEnabled:", @"disableCEC:", @"enableCEC:" ] ];
    for (NSArray *f in features) {
        unsigned long state = 0;
        if (!OKSmartCall(c, f[1], &state, YES)) continue;   // unsupported here
        if (want && state != 0) {   // on, or only paused for today
            if (OKSmartDo(c, f[2])) { ours[f[0]] = @YES; OKLog(@"turned off %@", f[0]); }
        } else if (!want && [ours[f[0]] boolValue]) {
            if (state == 0 && OKSmartDo(c, f[3])) OKLog(@"turned %@ back on", f[0]);
            [ours removeObjectForKey:f[0]];
        }
    }
    if (![ours isEqualToDictionary:was]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        if (ours.count) [ours writeToFile:OK_NOPAUSE_PATH atomically:YES];
        else [[NSFileManager defaultManager] removeItemAtPath:OK_NOPAUSE_PATH error:nil];
    }
}

// PowerUI answers over XPC; keep those calls off the daemon's main queue.
static void OKApplyNoPauseAsync(NSDictionary *prefs) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.okasi.okasikit.nopause", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(q, ^{ @autoreleasepool { OKApplyNoPause(prefs, NO); } });
}

static int gWasPlugged = -1;
static CFAbsoluteTime gKickAt;
static int gKicks;

#pragma mark - Wireless Charging Speed

// The only charge-rate control iOS has is AppleChargeRateLimitIndex on the
// battery service, which thermalmonitord raises as the phone warms up
// (0 full speed .. 7 slowest). Each step caps the battery's charge current at
// another 10% of its design capacity (iPhone 8, 1810 mAh: 7 = 181 mA,
// 6 = 362, 5 = 543), so a chosen current like 460 mA usually lies between two
// steps. okctl holds the chosen current on average: every 20 s it compares
// the battery's measured current with the target and moves one step slower
// or faster, so it settles alternating between the two neighbouring steps.
// It never goes faster than thermalmonitord last asked for: a value on the
// battery that differs from the one we wrote is taken as thermalmonitord's,
// and is the fastest we allow until the phone is unplugged. Less current
// means less heat, so the battery's own heat cut-off is reached later or not
// at all; that cut-off itself is left alone.
#define OK_RATE_PATH @"/var/jb/var/mobile/Library/OkasiKit/rate.plist"
static int gRateOurs = -1;     // index we last wrote (-1 not loaded yet)
static BOOL gRateActive;       // we're holding a wireless current
static int gRateThermal;       // thermalmonitord's last value we saw
static int gRateStep;          // where our controller is (0..7)
static CFAbsoluteTime gRateMovedAt, gRateTickAt;
static double gRateErr;        // mA·s above (+) or below (-) the target so far

static void OKRateSave(void) {
    NSDictionary *d = @{ @"active": @(gRateActive), @"ours": @(gRateOurs), @"thermal": @(gRateThermal), @"step": @(gRateStep) };
    if (![d isEqualToDictionary:[NSDictionary dictionaryWithContentsOfFile:OK_RATE_PATH]]) [d writeToFile:OK_RATE_PATH atomically:YES];
}

static void OKRateWrite(int idx) {
    IORegistryEntrySetCFProperty(OKBattery(), CFSTR("AppleChargeRateLimitIndex"), (__bridge CFTypeRef)@(idx));
    gRateOurs = idx;
}

static void OKApplyWirelessSpeed(NSDictionary *prefs, NSDictionary *b, BOOL teardown, BOOL wireless, BOOL plugged) {
    int rateNow = [b[@"AppleChargeRateLimitIndex"] intValue];
    if (gRateOurs < 0) {   // first run of this process (daemon restart, or `okctl teardown`)
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:OK_RATE_PATH];
        gRateActive = [saved[@"active"] boolValue];
        gRateOurs = [saved[@"ours"] intValue];
        gRateThermal = [saved[@"thermal"] intValue];
        gRateStep = [saved[@"step"] intValue];
    }
    // While we hold the index, a different value means thermalmonitord wrote it.
    if (!gRateActive || rateNow != gRateOurs) gRateThermal = rateNow;
    int target = (!teardown && wireless) ? (int)MAX(0, OKInt(prefs, @"wirelessCurrent")) : 0;
    if (target <= 0) {
        // Not wanted (cable, unplugged, Full, or removal): give back what
        // thermalmonitord last asked for, if the value is still ours.
        if (gRateActive) {
            if (rateNow == gRateOurs && rateNow != gRateThermal) OKRateWrite(gRateThermal);
            OKLog(@"wireless charge speed released (index back to %d)", gRateThermal);
        }
        gRateActive = NO;
        gRateOurs = 0;
        gRateStep = 0;
        if (!plugged) gRateThermal = 0;
        OKRateSave();
        return;
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    int measured = [b[@"InstantAmperage"] intValue];   // mA into the battery
    // The steps either side of the target: the slower one caps below it, the
    // faster one above. Stay between them, so a pause in charging (full, limit,
    // pad) can't walk the cap all the way to full speed.
    double perStep = [b[@"DesignCapacity"] doubleValue] / 10.0;
    if (perStep < 50) perStep = 181;
    int slow = (int)MIN(7, MAX(0, 8 - floor(target / perStep)));      // cap <= target
    int fast = (int)MIN(7, MAX(0, 8 - ceil(target / perStep)));       // cap >= target
    // Sigma-delta: add up (measured - target) over time and sit on the slower
    // step while ahead, on the faster one while behind, so the average comes
    // out at the target. At least 20 s on a step (the battery takes ~15 s to
    // follow), and the sum is bounded so a pause can't build up a debt.
    int step = gRateStep;
    if (!gRateActive) {   // just started: begin on the slower side
        step = slow;
        gRateErr = 0;
        gRateMovedAt = gRateTickAt = now;
    } else {
        double dt = MIN(60, MAX(0, now - gRateTickAt));
        gRateErr += (measured - target) * dt;
        double bound = target * 30.0;
        gRateErr = MIN(bound, MAX(-bound, gRateErr));
        gRateTickAt = now;
        int want = gRateErr > 0 ? slow : fast;
        if (want != step && now - gRateMovedAt >= 20) { step = want; gRateMovedAt = now; }
    }
    step = MIN(slow, MAX(fast, step));
    gRateStep = step;
    int apply = MAX(step, gRateThermal);   // never faster than thermalmonitord wants
    if (!gRateActive) OKLog(@"wireless charge speed: holding %d mA (steps %d-%d, now %d)", target, fast, slow, apply);
    if (rateNow != apply) OKRateWrite(apply);
    gRateOurs = apply;
    gRateActive = YES;
    OKRateSave();
}

static void OKApplyBattery(NSDictionary *prefs, BOOL teardown) {
    NSDictionary *b = OKBatteryProps();
    if (!b) return;
    int level = [b[@"CurrentCapacity"] intValue];
    BOOL enabled = !teardown && OKBool(prefs, @"chargeLimitEnabled");
    int limit = (int)MIN(100, MAX(50, OKInt(prefs, @"chargeLimit") ?: 80));
    BOOL plugged = [b[@"ExternalConnected"] boolValue], charging = [b[@"IsCharging"] boolValue];
    if (OKLimitHolds(enabled && limit < 100 && level > 5, limit, level, plugged, charging)) {
        // Just plugged in, or still charging: tell it again now, not in a minute.
        if (plugged && (gWasPlugged == 0 || (charging && CFAbsoluteTimeGetCurrent() - gInhibitSetAt > 15))) gInhibitSetAt = 0;
        OKBatteryInhibit(YES);
    } else if (gInhibited != 0 || (enabled && limit < 100)) {
        OKBatteryInhibit(NO);
    }
    NSDictionary *adapter = [b[@"AdapterDetails"] isKindOfClass:NSDictionary.class] ? b[@"AdapterDetails"] : nil;
    BOOL wireless = plugged && [adapter[@"IsWireless"] boolValue];
    BOOL noPause = !teardown && OKBool(prefs, @"chargeNoPause");
    // Plugged in (wired or on a Qi pad): make sure iOS hasn't switched its own
    // charging holds back on since, e.g. from Settings.
    if (gDaemon && noPause && plugged && gWasPlugged == 0) OKApplyNoPauseAsync(prefs);
    if (plugged != gWasPlugged) { gKicks = 0; OKBatteryPace(plugged); }
    gWasPlugged = plugged;
    // Never Pause Charging: on power, below full, not held by the charge
    // limit, yet not charging. Clear any leftover hold (ours or iOS's) and ask
    // PowerUI to charge now, at most every two minutes. The battery's own heat
    // protection still decides; this only undoes holds that software set.
    BOOL held = enabled && gInhibited == 1;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (gDaemon && noPause && plugged && !held && level < 100 && ![b[@"IsCharging"] boolValue] && ![b[@"FullyCharged"] boolValue]
        && now - gKickAt > 120) {
        gKickAt = now;
        gInhibitSetAt = 0;   // re-send "allowed" even if we think it's set
        OKBatteryInhibit(NO);
        id c = OKSmartCharge();
        if (c) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ OKSmartCall(c, @"temporarilyEnableCharging:", NULL, YES); });
        if (gKicks++ < 3)
            OKLog(@"on %@ power at %d%% but not charging (reason 0x%x): asked to resume", wireless ? @"wireless" : @"wired", level,
                  [b[@"ChargerData"] isKindOfClass:NSDictionary.class] ? [b[@"ChargerData"][@"NotChargingReason"] unsignedIntValue] : 0);
    }
    OKApplyWirelessSpeed(prefs, b, teardown, wireless, plugged);
    // Power actually going into the battery (V x A), for the Battery page.
    double intoBattery = [b[@"Voltage"] doubleValue] * [b[@"InstantAmperage"] doubleValue] / 1e6;
    // What the Battery page shows.
    NSDictionary *status = @{
        @"batteryWatts": @(round(MAX(0, intoBattery) * 10) / 10),
        @"level": @(level),
        @"plugged": @(plugged),
        @"wireless": @(wireless),
        @"watts": adapter[@"Watts"] ?: @0,
        @"charging": @([b[@"IsCharging"] boolValue] && plugged && gInhibited != 1),
        @"paused": @(held && plugged),
        @"temperature": @([b[@"Temperature"] doubleValue] / 100.0),
        @"cycles": b[@"CycleCount"] ?: @0,
        @"capacity": b[@"NominalChargeCapacity"] ?: @0,
        @"design": b[@"DesignCapacity"] ?: @0,
        @"updated": [NSDate date],
    };
    // On battery, watts and temperature always differ a little: they alone are saved once a minute, not at every
    // report, so the storage can rest.
    static NSDictionary *saved;
    static CFAbsoluteTime savedAt;
    NSMutableDictionary *steady = [status mutableCopy];
    [steady removeObjectsForKeys:@[ @"updated", @"batteryWatts", @"temperature" ]];
    if (plugged || ![steady isEqual:saved] || now - savedAt >= 55 || now < savedAt || access(OK_BATTERY_PATH.fileSystemRepresentation, F_OK) != 0) {
        saved = steady;
        savedAt = now;
        [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        [status writeToFile:OK_BATTERY_PATH atomically:YES];
        lchown(OK_BATTERY_PATH.fileSystemRepresentation, 501, 501);
    }
    if (gDaemon) OKHistoryRecord(b, status);
    if (teardown) [[NSFileManager defaultManager] removeItemAtPath:OK_LIMIT_PATH error:nil];
}

// How often the timer looks. On power every 20 s, for the charge limit and the wireless speed; on battery there
// is nothing to steer, so once a minute, whenever the phone is awake anyway.
static void OKBatteryPace(BOOL plugged) {
    if (!gBatteryTimer) return;
    uint64_t every = plugged ? 20 : 60;
    dispatch_source_set_timer(gBatteryTimer, dispatch_time(DISPATCH_TIME_NOW, every * NSEC_PER_SEC), every * NSEC_PER_SEC, (plugged ? 2 : 20) * NSEC_PER_SEC);
}

static void OKBatteryChanged(void *refcon, io_service_t service, uint32_t type, void *arg) {
    @autoreleasepool { OKApplyBattery(OKReadPrefs(), NO); }
}

// Re-check whenever the battery reports a change (level, plug, charging), and
// now and then in case a change goes unreported.
static void OKWatchBattery(dispatch_queue_t q) {
    if (!OKBattery()) { OKLog(@"no battery service; charge limit unavailable"); return; }
    IONotificationPortRef port = IONotificationPortCreate(kIOMasterPortDefault);
    IONotificationPortSetDispatchQueue(port, q);
    io_object_t note;
    IOServiceAddInterestNotification(port, OKBattery(), "IOGeneralInterest", OKBatteryChanged, NULL, &note);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_event_handler(t, ^{ @autoreleasepool { OKApplyBattery(OKReadPrefs(), NO); } });
    gBatteryTimer = t;
    OKBatteryPace(YES);   // until the first look has said
    dispatch_resume(t);
}

#pragma mark - Clean Up

static unsigned long long OKSizeOf(NSString *path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return 0;
    if (!S_ISDIR(st.st_mode)) return (unsigned long long)st.st_blocks * 512;
    unsigned long long total = 0;
    NSDirectoryEnumerator *e = [[NSFileManager defaultManager] enumeratorAtURL:[NSURL fileURLWithPath:path]
        includingPropertiesForKeys:@[ NSURLTotalFileAllocatedSizeKey ] options:0 errorHandler:nil];
    for (NSURL *u in e) {
        NSNumber *n = nil;
        [u getResourceValue:&n forKey:NSURLTotalFileAllocatedSizeKey error:nil];
        total += n.unsignedLongLongValue;
    }
    return total;
}

// Remove what's inside `dir` (not `dir` itself) that nobody touched within
// `age` seconds, so files an app is using right now stay put.
static unsigned long long OKEmpty(NSString *dir, NSTimeInterval age, NSString *onlyExt, NSUInteger *count) {
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long freed = 0;
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-age];
    for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:nil]) {
        if (onlyExt && ![name.pathExtension isEqualToString:onlyExt]) continue;
        NSString *p = [dir stringByAppendingPathComponent:name];
        NSDate *m = [fm attributesOfItemAtPath:p error:nil].fileModificationDate;
        if (!m || [m compare:cutoff] == NSOrderedDescending) continue;
        unsigned long long size = OKSizeOf(p);
        if ([fm removeItemAtPath:p error:nil]) { freed += size; (*count)++; }
    }
    return freed;
}

static void OKClean(void) {
    NSDictionary *prefs = OKReadPrefs();
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long freed = 0;
    NSUInteger items = 0;
    const NSTimeInterval recent = 10 * 60;
    if (OKBool(prefs, @"cleanAppCaches")) {
        for (NSString *base in @[ @"/var/mobile/Containers/Data/Application", @"/var/mobile/Containers/Data/PluginKitPlugin" ])
            for (NSString *uuid in [fm contentsOfDirectoryAtPath:base error:nil]) {
                NSString *c = [base stringByAppendingPathComponent:uuid];
                freed += OKEmpty([c stringByAppendingPathComponent:@"Library/Caches"], recent, nil, &items);
                freed += OKEmpty([c stringByAppendingPathComponent:@"tmp"], recent, nil, &items);
            }
    }
    if (OKBool(prefs, @"cleanLogs")) {
        freed += OKEmpty(@"/var/mobile/Library/Logs/CrashReporter", 0, nil, &items);
        freed += OKEmpty(@"/var/root/Library/Logs/CrashReporter", 0, nil, &items);
    }
    if (OKBool(prefs, @"cleanAptCache")) {
        freed += OKEmpty(@"/var/jb/var/cache/apt/archives", 0, @"deb", &items);
        freed += OKEmpty(@"/var/jb/var/cache/apt/archives/partial", 0, nil, &items);
    }
    if (OKBool(prefs, @"cleanTmp")) {
        for (NSString *d in @[ @"/var/tmp", @"/var/mobile/tmp", @"/var/jb/tmp" ]) freed += OKEmpty(d, 60 * 60, nil, &items);
    }
    OKLog(@"clean: freed %llu bytes in %lu items", freed, (unsigned long)items);
    [@{ @"bytes": @(freed), @"items": @(items), @"date": [NSDate date] } writeToFile:OK_CLEAN_PATH atomically:YES];
    lchown(OK_CLEAN_PATH.fileSystemRepresentation, 501, 501);
    notify_post(OK_NOTIFY_CLEAN_DONE);
}

#pragma mark - Main


// Run in a process of its own: NetworkExtension is large, and a lookup can take half a minute.
static void OKDNSRun(NSString *verb, void (^failed)(void)) {
    static dispatch_queue_t dq;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dq = dispatch_queue_create("com.okasi.okasikit.dns", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(dq, ^{
        NSString *me = JB("/usr/libexec/okctl");
        int st = OKRun(@[ me, @"exec", @"100", me, @"dns", verb ]);
        if (![verb isEqual:@"check"]) {
            if (st && failed) dispatch_async(gQueue, failed);
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:OK_DNS_PATH];
            OKLog(@"private DNS: %@%@", d[@"provider"] ?: @"off", st ? [NSString stringWithFormat:@", failed (%@)", d[@"error"] ?: @(st)] : @"");
        }
    });
}

static void OKApplyDNS(NSDictionary *prefs, BOOL teardown) {
    BOOL used = OKDNSUsed() || [[NSFileManager defaultManager] fileExistsAtPath:OK_DNS_PATH];
    if (teardown) {
        NSString *err = nil;
        if (used) { OKDNSSet(@"system", nil, &err); unlink(OK_DNS_PATH.fileSystemRepresentation); }
        return;
    }
    static NSString *applied;
    NSString *want = [NSString stringWithFormat:@"%@ %@", prefs[@"dnsProvider"], [prefs[@"dnsProvider"] isEqual:@"custom"] ? prefs[@"dnsCustom"] : @""];
    if ([want isEqual:applied]) return;
    BOOL first = !applied, off = [prefs[@"dnsProvider"] isEqual:@"system"];
    applied = want;
    // Off after a change always runs: the one before may still be setting iOS up.
    if (used || !off || !first) OKDNSRun(first ? @"start" : @"apply", ^{ if (off) applied = nil; });   // not removed: try again at the next change
}

// The iOS 6 icons are downloaded when they're first chosen. The pane leaves that in
// "themeNext", so the theme before stays in use until they're there.
static void OKApplyIOS6(NSDictionary *prefs, BOOL teardown) {
    if (teardown) {
        [[NSFileManager defaultManager] removeItemAtPath:OKThemePath(OK_IOS6_THEME) error:nil];
        unlink(OK_IOS6_PATH.fileSystemRepresentation);
        return;
    }
    static BOOL busy;   // on gQueue
    BOOL chosen = [prefs[@"themeNext"] isEqual:OK_IOS6_THEME];
    if (busy || !(chosen || [OKEnabledThemes(prefs) containsObject:OK_IOS6_THEME]) || (OKIOS6Ready() && !chosen)) return;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
        BOOL ok = OKIOS6Ready() || OKRun(@[ JB("/usr/libexec/okctl"), @"exec", @"100", JB("/usr/libexec/okasikit-ios6") ]) == 0;
        dispatch_async(gQueue, ^{ @autoreleasepool {
            busy = NO;
            OKLog(@"iOS 6 icons: %@", ok ? @"ready" : [NSDictionary dictionaryWithContentsOfFile:OK_IOS6_PATH][@"error"] ?: @"failed");
            if ([OKReadPrefs()[@"themeNext"] isEqual:OK_IOS6_THEME]) {   // still wanted
                if (ok) { OKWriteSetting(@"themes", @[ OK_IOS6_THEME ]); OKWriteSetting(@"themingEnabled", @YES); }
                OKWriteSetting(@"themeNext", @"");
            }
            notify_post(OK_NOTIFY_THEMES);
        } });
    } });
}

// iOS 6's sounds (classicSounds) are downloaded when they're first switched on.
static void OKApplySounds(NSDictionary *prefs, BOOL teardown) {
    if (teardown) {
        if ([[NSFileManager defaultManager] removeItemAtPath:OK_SOUNDS_DIR error:nil]) notify_post(OK_NOTIFY_SOUNDS);
        return;
    }
    static BOOL busy;   // on gQueue
    if (busy || !OKBool(prefs, @"classicSounds") || OKSoundsReady()) return;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
        BOOL ok = OKRun(@[ JB("/usr/libexec/okctl"), @"exec", @"100", JB("/usr/libexec/okasikit-ios6"), @"sounds" ]) == 0;
        dispatch_async(gQueue, ^{ @autoreleasepool {
            busy = NO;
            OKLog(@"iOS 6 sounds: %@", ok ? @"ready" : OKSoundsMark()[@"error"] ?: @"failed");
            if (!ok) OKWriteSetting(@"classicSounds", @NO);   // the pane says why
            notify_post(OK_NOTIFY_SOUNDS);
        } });
    } });
}

// The images of iOS 6's Home Screen and status bar (classicHome, classicStatusBar), likewise.
static void OKApplyLook(NSDictionary *prefs, BOOL teardown) {
    if (teardown) {
        if ([[NSFileManager defaultManager] removeItemAtPath:OK_LOOK_DIR error:nil]) notify_post(OK_NOTIFY_LOOK);
        return;
    }
    static BOOL busy;   // on gQueue
    if (busy || !(OKBool(prefs, @"classicHome") || OKBool(prefs, @"classicStatusBar")) || OKLookReady()) return;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
        BOOL ok = OKRun(@[ JB("/usr/libexec/okctl"), @"exec", @"100", JB("/usr/libexec/okasikit-ios6"), @"look" ]) == 0;
        dispatch_async(gQueue, ^{ @autoreleasepool {
            busy = NO;
            OKLog(@"iOS 6 look: %@", ok ? @"ready" : OKLookMark()[@"error"] ?: @"failed");
            if (!ok) for (NSString *k in @[ @"classicHome", @"classicStatusBar" ]) OKWriteSetting(k, @NO);   // the pane says why
            notify_post(OK_NOTIFY_LOOK);
        } });
    } });
}

// iOS 27's emoji (newEmoji) are downloaded when they're first switched on, and the names and
// search words of a language when it comes into use. Switched off, the files stay until
// okctl next starts: apps that are open still use them.
static void OKApplyEmoji(NSDictionary *prefs, BOOL teardown) {
    static BOOL busy, before;   // on gQueue
    BOOL first = !before;
    before = YES;
    if (teardown || (first && !OKBool(prefs, @"newEmoji"))) {
        if ([[NSFileManager defaultManager] removeItemAtPath:OK_EMOJI_DIR error:nil]) notify_post(OK_NOTIFY_EMOJI);
        return;
    }
    if (busy || !OKBool(prefs, @"newEmoji")) return;
    BOOL ready = OKEmojiReady();
    if (ready && [[NSSet setWithArray:OKEmojiLanguages()] isSubsetOfSet:[NSSet setWithArray:OKEmojiMark()[@"languages"] ?: @[]]]) return;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
        BOOL ok = OKRun(@[ JB("/usr/libexec/okctl"), @"exec", @"200", JB("/usr/libexec/okasikit-emoji") ]) == 0;
        dispatch_async(gQueue, ^{ @autoreleasepool {
            busy = NO;
            OKLog(@"iOS 27 emoji: %@", ok ? @"ready" : ready ? @"couldn't get a language" : OKEmojiMark()[@"error"] ?: @"failed");
            if (!ok && !ready) OKWriteSetting(@"newEmoji", @NO);   // the pane says why
            notify_post(OK_NOTIFY_EMOJI);
        } });
    } });
}

static void OKApply(BOOL teardown) {
    NSDictionary *prefs = OKReadPrefs();
    if (gDaemon && !teardown && OKSwitched(OKContainersLoad())) notify_post(OK_NOTIFY_CONT_CHANGED);   // Containers turned off or on
    if (gDaemon || teardown) OKApplyDNS(prefs, teardown);
    if (gDaemon && !teardown) OKHistoryApply(OKBool(prefs, @"batteryHistory"), gQueue, ^(NSString *m) { OKLog(@"%@", m); });
    OKFastPreferenceLoader(teardown);
    OKApplyHotspot(prefs, teardown);
    OKApplyTailscale(prefs, teardown);
    OKApplyDash(prefs, teardown);
    OKApplyRelay(prefs, teardown);
    if (gDaemon || teardown) { OKApplyIOS6(prefs, teardown); OKApplySounds(prefs, teardown); OKApplyLook(prefs, teardown); OKApplyEmoji(prefs, teardown); }
    if (teardown || (gDaemon && !OKBool(prefs, @"fasterStarts"))) OKStartsForget();
    if (teardown) {
        // Every app back to its own data; the containers keep theirs for when OkasiKit is installed again.
        NSMutableDictionary *state = OKContainersLoad();
        BOOL moved = OKContainersActiveMap(state).count > 0;
        for (NSString *bid in state[@"apps"]) {
            NSMutableDictionary *app = state[@"apps"][bid];
            if (![app[@"active"] length] && !OKNetUsed(app)) continue;
            OKCloseApp(bid);
            app[@"active"] = @"";
        }
        OKContainersSave(state);
        if (moved) OKRestartPrefs();
        notify_post(OK_NOTIFY_CONT_CHANGED);
        OKApplyNet(nil, YES);
    }
    OKApplyServices(prefs, teardown);
    OKApplyBattery(prefs, teardown);
    if (gDaemon && !teardown) OKApplyNoPauseAsync(prefs);
    else OKApplyNoPause(prefs, teardown);
}

// okctl containers …: the same edits SpringBoard's menu and Settings make, for use over SSH. The daemon does the actual work.
static int OKContainersCLI(int argc, char *argv[]) {
    NSString *sub = argc > 2 ? @(argv[2]) : @"list";
    NSString *bid = argc > 3 ? @(argv[3]) : nil;
    NSMutableDictionary *state = OKContainersLoad();
    NSString *(^options)(NSDictionary *) = ^(NSDictionary *c) {
        NSMutableArray *o = [NSMutableArray array];
        if ([c[@"lock"] boolValue]) [o addObject:@"locked"];
        if ([c[@"temp"] boolValue]) [o addObject:@"temporary"];
        if ([c[@"own"] boolValue]) [o addObject:@"own identity"];
        if (OKNetHas(c)) [o addObject:[NSString stringWithFormat:@"%@ %@", c[@"net"][@"kind"], c[@"net"][@"server"]]];
        if (c[@"net"][@"error"]) [o addObject:[@"refused: " stringByAppendingString:c[@"net"][@"error"]]];
        return o.count ? [NSString stringWithFormat:@"  [%@]", [o componentsJoinedByString:@", "]] : @"";
    };
    if ([sub isEqual:@"list"]) {
        NSDictionary *apps = state[@"apps"];
        for (NSString *b in apps) {
            printf("%s\n  %s default%s\n", b.UTF8String, [apps[b][@"active"] length] ? " " : "*", options(apps[b][@"def"]).UTF8String);
            for (NSDictionary *c in apps[b][@"containers"])
                printf("  %s %s  %s%s%s\n", [apps[b][@"active"] isEqual:c[@"id"]] ? "*" : " ", [c[@"id"] UTF8String], [c[@"name"] UTF8String],
                       [c[@"created"] boolValue] ? "" : "  (pending)", options(c).UTF8String);
        }
        return 0;
    }
    NSString *usage = @"usage: okctl containers new <bundle id> <name> | switch|delete|check <bundle id> <id|default>\n"
                       "       okctl containers lock|temporary|identity <bundle id> <id|default> on|off\n"
                       "       okctl containers net <bundle id> <id|default> <file|off>   (a proxy's address or a WireGuard configuration)\n";
    if (!bid.length) { fprintf(stderr, "%s", usage.UTF8String); return 1; }
    NSMutableDictionary *app = state[@"apps"][bid] ?: [@{ @"active": @"", @"containers": [NSMutableArray array] } mutableCopy];
    NSString *arg = argc > 4 ? @(argv[4]) : @"", *cid = [arg isEqual:@"default"] ? @"" : arg, *value = argc > 5 ? @(argv[5]) : @"";
    NSString *key = @{ @"lock": @"lock", @"temporary": @"temp", @"identity": @"own" }[sub];
    if ([sub isEqual:@"new"]) {
        NSString *new = [NSUUID UUID].UUIDString;
        [app[@"containers"] addObject:[@{ @"id": new, @"name": arg.length ? arg : @"Container", @"created": @NO, @"own": @YES } mutableCopy]];
        printf("%s\n", new.UTF8String);
    } else if (!arg.length || (cid.length && !OKContainer(app, cid))) { fprintf(stderr, "no such container\n%s", usage.UTF8String); return 1; }
    else if ([sub isEqual:@"switch"]) {
        if ([app[@"active"] isEqual:cid]) return 0;
        // Closed first: SpringBoard puts an app whose temporary container was just closed back on Default, and
        // would take the one switched to for that.
        OKCloseApp(bid);
        usleep(500000);
        state = OKContainersLoad();
        app = state[@"apps"][bid];
        if (!app || (cid.length && !OKContainer(app, cid))) { fprintf(stderr, "no such container\n"); return 1; }
        for (NSMutableDictionary *c in app[@"containers"]) {   // temporary: the one left is emptied, the other starts empty
            if (![c[@"temp"] boolValue] || (![c[@"id"] isEqual:cid] && ![c[@"id"] isEqual:app[@"active"]])) continue;
            if (![c[@"fresh"] boolValue]) OKRenew(app, c);
            if ([c[@"id"] isEqual:cid]) [c removeObjectForKey:@"fresh"];
        }
        app[@"active"] = cid;
    }
    else if ([sub isEqual:@"delete"] && cid.length) {
        for (NSMutableDictionary *c in app[@"containers"]) if ([c[@"id"] isEqual:cid]) c[@"deleted"] = @YES;
        if ([app[@"active"] isEqual:cid]) app[@"active"] = @"";
    } else if (key && (cid.length || [key isEqual:@"lock"]) && [@[ @"on", @"off" ] containsObject:value]) {
        if (!cid.length && !app[@"def"]) app[@"def"] = [NSMutableDictionary dictionary];
        NSMutableDictionary *c = cid.length ? nil : app[@"def"];
        for (NSMutableDictionary *x in app[@"containers"]) if ([x[@"id"] isEqual:cid]) c = x;
        c[key] = [value isEqual:@"on"] ? @YES : nil;
    } else if ([sub isEqual:@"net"] && value.length) {
        NSData *d = [value isEqual:@"off"] ? NSData.data : [NSData dataWithContentsOfFile:value];
        if (!d) { fprintf(stderr, "can't read %s\n", value.UTF8String); return 1; }
        OKNetDrop(OKNetID(bid, cid), d);
    } else if ([sub isEqual:@"check"]) {
        NSString *netID = OKNetID(bid, cid), *result = [OK_NET_DROP_DIR stringByAppendingFormat:@"/%@.result", netID];
        [NSFileManager.defaultManager createFileAtPath:[OK_NET_DROP_DIR stringByAppendingFormat:@"/%@.check", netID] contents:nil attributes:nil];
        OKNetCheck();
        NSDictionary *r = [NSDictionary dictionaryWithContentsOfFile:result];
        for (NSString *k in r) printf("%s: %s\n", k.UTF8String, [r[k] description].UTF8String);
        return r[@"error"] ? 1 : 0;
    } else { fprintf(stderr, "%s", usage.UTF8String); return 1; }
    state[@"apps"][bid] = app;
    OKContainersSave(state);
    notify_post(OK_NOTIFY_CONT_REQUEST);
    return 0;
}

// Keychain items of a container with its own identity carry its mark (Tweaks/OKIdentity/Keychain.m).
static int OKKeychainErase(NSString *store) {
    int left = 0;
    for (id cls in @[ (__bridge id)kSecClassGenericPassword, (__bridge id)kSecClassInternetPassword, (__bridge id)kSecClassKey ]) {
        OSStatus r = SecItemDelete((__bridge CFDictionaryRef)@{ (__bridge id)kSecClass: cls, (__bridge id)kSecAttrCreator: @(OKKeychainMark(store)), (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny });
        if (r != errSecSuccess && r != errSecItemNotFound) { fprintf(stderr, "%s: %d\n", [cls UTF8String], (int)r); left = 1; }
    }
    return left;
}

// okctl set <key> <value>: same path as the Settings pane (cfprefsd as mobile, then apply).
static int OKSetCLI(int argc, char *argv[]) {
    if (argc < 4) { fprintf(stderr, "usage: okctl set <key> <true|false|number|string>\n"); return 1; }
    NSString *key = @(argv[2]), *raw = @(argv[3]);
    id val;
    if ([OKDefaults()[key] isKindOfClass:NSString.class]) val = raw;   // "27.2" is a version, not a number
    else if ([raw isEqual:@"true"] || [raw isEqual:@"yes"]) val = @YES;
    else if ([raw isEqual:@"false"] || [raw isEqual:@"no"]) val = @NO;
    else if ([raw rangeOfString:@"^-?[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound) val = @(raw.integerValue);
    else if ([raw rangeOfString:@"^-?[0-9]*\\.[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound) val = @(raw.doubleValue);
    else val = raw;
    if (!OKDefaults()[key]) fprintf(stderr, "warning: %s is not a known setting\n", argv[2]);
    BOOL password = [key isEqual:@"dashPassword"] || [key isEqual:@"relayPassword"];
    if (password) {
        if ([val description].length && [val description].length < OK_DASH_MIN_PASSWORD) { fprintf(stderr, "the password needs at least %d characters\n", OK_DASH_MIN_PASSWORD); return 1; }
        val = OKPasswordStore([key isEqual:@"relayPassword"] ? OK_RELAY_PASSWORD_PATH : OK_DASH_PASSWORD_PATH, [val description].length ? OKDashHash([val description], nil) : nil);   // only a hash is kept
        if (!val) { fprintf(stderr, "couldn't save the password\n"); return 1; }
    }
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)val, (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    if (!OKWriteSetting(key, val)) { fprintf(stderr, "could not write %s\n", OK_SETTINGS_PATH.UTF8String); return 1; }
    notify_post(OK_NOTIFY_APPLY);
    printf("%s = %s\n", argv[2], password ? "(saved)" : [val description].UTF8String);
    return 0;
}

// The Security page's "JIT off" rules for Safari, Mail and Messages were saved as on at both levels,
// but did nothing. Now they work, and only at Level 2 (web pages run several times slower
// without the JIT). Once, clear the old rules of installs that are on Level 1, so the update
// doesn't switch the JIT off for someone who never chose it.
static void OKMigrateJITRules(void) {
    CFStringRef dom = CFSTR("com.eolnmsuk.antidarkswordprefs"), user = CFSTR("mobile");
    CFPreferencesSynchronize(dom, user, kCFPreferencesAnyHost);
    id done = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("ADSJITLevel_v1"), dom, user, kCFPreferencesAnyHost));
    if ([done respondsToSelector:@selector(boolValue)] && [done boolValue]) return;
    id lvl = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("autoProtectLevel"), dom, user, kCFPreferencesAnyHost));
    NSInteger level = [lvl respondsToSelector:@selector(integerValue)] ? MAX(2, [lvl integerValue]) : 2;
    NSUInteger cleared = 0;
    if (level < 3) {
        NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(dom, user, kCFPreferencesAnyHost));
        for (NSString *k in keys) {
            if (![k hasPrefix:@"TargetRules_"]) continue;
            NSDictionary *r = CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)k, dom, user, kCFPreferencesAnyHost));
            if (![r isKindOfClass:NSDictionary.class] || OKBool(r, @"disableJS")) continue;   // blocking scripts keeps the JIT off with it
            if (!OKBool(r, @"disableJIT") && !OKBool(r, @"disableJIT15")) continue;
            NSMutableDictionary *m = [r mutableCopy];
            m[@"disableJIT"] = @NO; m[@"disableJIT15"] = @NO;
            [m removeObjectForKey:@"disableJIT_savedBeforeJS"]; [m removeObjectForKey:@"disableJIT15_savedBeforeJS"];
            CFPreferencesSetValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)m, dom, user, kCFPreferencesAnyHost);
            cleared++;
        }
    }
    CFPreferencesSetValue(CFSTR("ADSJITLevel_v1"), kCFBooleanTrue, dom, user, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(dom, user, kCFPreferencesAnyHost);
    if (cleared) {
        OKLog(@"Security: JIT is now an option of Level 2; cleared it for %lu apps on Level 1", (unsigned long)cleared);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.eolnmsuk.antidarkswordprefs/saved"), NULL, NULL, YES);
    }
}

// The Security page's Honeypot is a process that only has to exist. Settings isn't root, so it can't
// start or stop it, and launchd starts it with the phone: we follow the switch for it.
static void OKApplyDecoy(void) {
    static int now = -1;
    NSString *file = @"/var/mobile/Library/Preferences/com.eolnmsuk.antidarkswordprefs.plist";
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:file] ?: [NSDictionary dictionaryWithContentsOfFile:JB("/var/mobile/Library/Preferences/com.eolnmsuk.antidarkswordprefs.plist")];
    int on = OKBool(d, @"enabled") && OKBool(d, @"corelliumDecoyEnabled");
    if (on == now) return;
    OKLaunchctl(on ? @"load" : @"unload", [LD_DIR stringByAppendingPathComponent:@"c.eolnmsuk.corelliumdecoy.plist"]);
    if (now >= 0 || on) OKLog(@"Security: Honeypot %@", on ? @"on" : @"off");
    now = on;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        gLog = os_log_create("com.okasi.okasikit", "okctl");
        NSString *cmd = argc > 1 ? @(argv[1]) : @"status";
        if (getuid() != 0) { fprintf(stderr, "okctl must run as root\n"); return 1; }
        gTSQueue = dispatch_queue_create("com.okasi.okasikit.tailscale", DISPATCH_QUEUE_SERIAL);
        if ([cmd isEqual:@"exec"]) {
            // The limit belongs to the process, so it carries over the exec.
            if (argc < 4) { fprintf(stderr, "usage: okctl exec <MB> <program> [args...]\n"); return 1; }
            int32_t mb = atoi(argv[2]);
            int32_t lim[4] = { mb, 1, mb, 1 };   // active / inactive limit, fatal
            if (memorystatus_control(7 /* SET_MEMLIMIT_PROPERTIES */, getpid(), 0, lim, sizeof lim) != 0) perror("memorystatus_control");
            execv(argv[3], argv + 3);
            perror(argv[3]);
            return 1;
        }
        if ([cmd isEqual:@"tailscale"]) {
            OKTSSync(OKReadPrefs());
            printf("%s\n", [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH].description.UTF8String);
            return 0;
        }
        if ([cmd isEqual:@"apply"]) { OKApply(NO); return 0; }
        if ([cmd isEqual:@"teardown"]) { OKApply(YES); notify_post("com.okasi.okasikit/lowpower-restore"); notify_post(OK_NOTIFY_CONT_TEARDOWN); [NSFileManager.defaultManager removeItemAtPath:OK_PREPARED_DIR error:nil]; return 0; }
        if ([cmd isEqual:@"containers"]) return OKContainersCLI(argc, argv);
        if ([cmd isEqual:@"net"]) return OKNetRun();
        if ([cmd isEqual:@"hotspot"]) return OKDevicesCLI(argc, argv);
        if ([cmd isEqual:@"keychain-erase"] && argc == 3) return OKKeychainErase(@(argv[2]));
        if ([cmd isEqual:@"set"]) return OKSetCLI(argc, argv);
        if ([cmd isEqual:@"compat"] && argc > 2 && !strcmp(argv[2], "prepare")) return OKCompatPrepareCLI();
        if ([cmd isEqual:@"compat"]) return OKCompatCLI(argc > 2 ? !strcmp(argv[2], "-vv") ? 2 : !strcmp(argv[2], "-v") : 0);
        if ([cmd isEqual:@"clean"]) { OKClean(); return 0; }
        if ([cmd isEqual:@"history"]) return OKHistoryCLI(argc > 2 ? @(argv[2]) : @"show");
        if ([cmd isEqual:@"dns"]) return OKDNSCLI(argc > 2 ? @(argv[2]) : @"check");
        if ([cmd isEqual:@"battery"]) { OKApplyBattery(OKReadPrefs(), NO); printf("%s\n%s\n", OKBatteryProps().description.UTF8String, [NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH].description.UTF8String); return 0; }
        if ([cmd isEqual:@"status"]) {
            // People send this along with bug reports.
            NSMutableDictionary *p = [OKReadPrefs() mutableCopy];
            for (NSString *k in @[ @"dashPassword", @"relayPassword" ]) if ([p[k] length]) p[k] = @"(set)";
            printf("prefs: %s\ncontainers: %s\nunloaded: %s\n", p.description.UTF8String,
                   OKContainersLoad().description.UTF8String, [NSDictionary dictionaryWithContentsOfFile:UNLOADED_PATH].description.UTF8String);
            return 0;
        }
        if (![cmd isEqual:@"daemon"]) { fprintf(stderr, "usage: okctl daemon | apply | teardown | status | clean | battery | history | dns | hotspot [list|block|allow|speed|data|vpn|name] | tailscale | compat [-v] | set <key> <value> | containers [list|new|switch|delete|lock|temporary|identity|net|check] | exec <MB> <program> [args...]\n"); return 1; }
        gDaemon = YES;

        OKLog(@"okctl daemon starting");
        // Animation Speed's fastest option went from 3x to 2.5x: move old settings to it.
        id sp = OKReadPrefs()[@"animSpeed"];
        if ([sp respondsToSelector:@selector(doubleValue)] && [sp doubleValue] > OK_MAX_SPEED) {
            CFPreferencesSetValue(CFSTR("animSpeed"), (__bridge CFPropertyListRef)@(OK_MAX_SPEED), (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
            CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
            OKWriteSetting(@"animSpeed", @(OK_MAX_SPEED));
        }
        OKMigrateJITRules();
        // The settings folder must be mobile's so Settings can save into it.
        // Older versions let this daemon create it first, as root, on a fresh
        // install; Settings' changes then only reached cfprefsd. Fix the
        // owner and take those changes over.
        {
            struct stat st;
            NSString *marker = [OK_CONTAINERS_DIR stringByAppendingPathComponent:@".repair-settings"];   // left by postinst
            BOOL rootOwned = (stat(OK_CONTAINERS_DIR.fileSystemRepresentation, &st) == 0 && st.st_uid != 501)
                          || [[NSFileManager defaultManager] fileExistsAtPath:marker];
            for (NSString *d in @[ @"/var/jb/var/mobile", @"/var/jb/var/mobile/Library", OK_CONTAINERS_DIR ]) {
                if (stat(d.fileSystemRepresentation, &st) == 0 && st.st_uid != 501) lchown(d.fileSystemRepresentation, 501, 501);
            }
            for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:OK_CONTAINERS_DIR error:nil])
                lchown([OK_CONTAINERS_DIR stringByAppendingPathComponent:f].fileSystemRepresentation, 501, 501);
            if (rootOwned) {
                [[NSFileManager defaultManager] removeItemAtPath:marker error:nil];
                NSDictionary *legacy = OKReadLegacyPrefs();
                for (NSString *k in legacy) OKWriteSetting(k, legacy[k]);
                OKLog(@"settings folder was root's: fixed, took over %lu settings", (unsigned long)legacy.count);
            }
        }
        // Settings from before the mirror existed.
        if (![[NSFileManager defaultManager] fileExistsAtPath:OK_SETTINGS_PATH]) {
            NSDictionary *legacy = OKReadLegacyPrefs();
            for (NSString *k in legacy) OKWriteSetting(k, legacy[k]);
            if (!legacy.count) OKWriteSetting(@"version", @1);
        }
        dispatch_queue_t q = gQueue = dispatch_queue_create("com.okasi.okctl", DISPATCH_QUEUE_SERIAL);
        int token;
        // Registered first so a change made while the initial apply runs isn't lost;
        // the handlers queue behind it on q.
        notify_register_dispatch(OK_NOTIFY_APPLY, &token, q, ^(int t) { @autoreleasepool { OKApply(NO); } });
        notify_register_dispatch("com.eolnmsuk.antidarkswordprefs/saved", &token, q, ^(int t) { @autoreleasepool { OKApplyDecoy(); } });
        dispatch_async(q, ^{ @autoreleasepool { OKApplyDecoy(); } });
        for (NSString *n in @[ @"AppleKeyboardsPreferencesChangedNotification", @"com.apple.language.changed" ])
            notify_register_dispatch(n.UTF8String, &token, q, ^(int t) { @autoreleasepool { OKApplyEmoji(OKReadPrefs(), NO); } });
        // The Watch app came or went.
        notify_register_dispatch("com.apple.LaunchServices.ApplicationsChanged", &token, q, ^(int t) { @autoreleasepool {
            if (OKWatchAppGone() != gWatchGone) OKApplyServices(OKReadPrefs(), NO);
        } });
        notify_register_dispatch(OK_NOTIFY_CONT_REQUEST, &token, q, ^(int t) { @autoreleasepool { OKProcessContainers(); } });
        notify_register_dispatch(OK_NOTIFY_CLEAN, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { @autoreleasepool { OKClean(); } });
        notify_register_dispatch(OK_NOTIFY_NET_CHECK, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { @autoreleasepool { OKNetCheck(); } });
        notify_register_dispatch(OK_NOTIFY_DNS_CHECK, &token, q, ^(int t) { OKDNSRun(@"check", nil); });
        notify_register_dispatch(OK_NOTIFY_HSRULES, &token, q, ^(int t) { @autoreleasepool { OKApplyHotspot(OKReadPrefs(), NO); } });
        notify_register_dispatch(OK_NOTIFY_HSJOINED, &token, gTSQueue, ^(int t) { @autoreleasepool { OKDescribeClients(OKHotspotClients(NULL)); } });
        notify_register_dispatch(OK_NOTIFY_TS_REFRESH, &token, q, ^(int t) { OKTSSyncAsync(); });
        notify_register_dispatch(OK_NOTIFY_TS_LOGIN, &token, q, ^(int t) { OKTSLogin(); });
        notify_register_dispatch(OK_NOTIFY_TS_LOGOUT, &token, q, ^(int t) { OKTSLogout(); });
        OKCompatWatch(^(NSString *m) { OKLog(@"%@", m); });
        OKStartsWatch(^(NSString *m) { OKLog(@"%@", m); });
        OKWatchBattery(q);
        // Remote Access: follow login, approval and device-name changes.
        dispatch_source_t tst = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gTSQueue);
        dispatch_source_set_event_handler(tst, ^{ @autoreleasepool { OKTSSync(OKReadPrefs()); } });
        gTSTimer = tst;
        OKTSPace(NO);
        dispatch_resume(tst);
        dispatch_sync(q, ^{ @autoreleasepool { OKApply(NO); OKProcessContainers(); } });
        // Solid Glass 27 (the "Default (iOS 27)" icon theme): installed once per
        // phone, after the package manager that installed OkasiKit finishes.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            pid_t pid;
            char *args[] = { "/var/jb/bin/sh", "/var/jb/usr/libexec/okasikit-themes", NULL };
            if (posix_spawn(&pid, "/var/jb/bin/sh", NULL, NULL, args, environ) == 0) waitpid(pid, NULL, 0);
            notify_post(OK_NOTIFY_APPLY);
        });
        dispatch_main();
    }
}
