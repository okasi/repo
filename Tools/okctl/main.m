// okctl: OkasiKit's root helper. Runs as a launch daemon (com.okasi.okasikit.okctl)
// and applies settings whenever the Settings pane or SpringBoard asks:
//   - hotspot keep-awake / VPN sharing launch daemons
//   - performance and OTA system services (non-persistent launchctl unload)
//   - per-app data containers (creates/destroys the backing MCM containers)
//
//   - charge limit (pauses charging at a level) and Clean Up
//
// usage: okctl daemon | apply | containers | teardown | status | clean | battery | set <key> <value>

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
#import <objc/message.h>
#import "../../Shared/OKContainersState.h"

extern char **environ;

#define JB(p) @"/var/jb" p
#define LAUNCHCTL "/var/jb/usr/bin/launchctl"
#define STATE_DIR JB("/var/lib/okasikit")
#define UNLOADED_PATH JB("/var/lib/okasikit/unloaded.plist")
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

static int OKLaunchctl(NSString *verb, NSString *plist) { return OKRun(@[ @LAUNCHCTL, verb, plist ]); }

static void OKKillAll(const char *name) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0) return;
    struct kinfo_proc *procs = malloc(len);
    if (sysctl(mib, 3, procs, &len, NULL, 0) == 0) {
        for (size_t i = 0; i < len / sizeof(struct kinfo_proc); i++)
            if (strncmp(procs[i].kp_proc.p_comm, name, MAXCOMLEN) == 0) kill(procs[i].kp_proc.p_pid, SIGKILL);
    }
    free(procs);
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
    OKEnsureDaemon(@"com.okasi.okasikit.keepawake", awake ? OKDaemonPlist(@"com.okasi.okasikit.keepawake",
        @[ @"/var/jb/usr/bin/python3", @"/var/jb/usr/local/bin/keepawake.py" ], @"/var/jb/var/log/keepawake.log", env) : nil);
    OKEnsureDaemon(@"com.okasi.okasikit.hsguard", guard ? OKDaemonPlist(@"com.okasi.okasikit.hsguard",
        @[ @"/var/jb/usr/local/bin/hsguard", @"run" ], @"/var/jb/var/log/hsguard.log", @{ @"HSGUARD_AWAKE": awake ? @"1" : @"0" }) : nil);
    BOOL hadVPN = [[NSFileManager defaultManager] fileExistsAtPath:[LD_DIR stringByAppendingString:@"/com.okasi.okasikit.pftun.plist"]];
    OKEnsureDaemon(@"com.okasi.okasikit.pftun", vpn ? OKDaemonPlist(@"com.okasi.okasikit.pftun",
        @[ @"/var/jb/usr/local/bin/pftun", @"run" ], @"/var/jb/var/log/pftun.log", nil) : nil);
    if (hadVPN && !vpn) OKRun(@[ @"/var/jb/usr/local/bin/pftun", @"del" ]);   // remove pf rules right away
}

#pragma mark - System services

static NSString *OKBootID(void) {
    struct timeval tv; size_t len = sizeof tv;
    return sysctlbyname("kern.boottime", &tv, &len, NULL, 0) == 0 ? [NSString stringWithFormat:@"%ld", (long)tv.tv_sec] : @"";
}

static void OKApplyServices(NSDictionary *prefs, BOOL teardown) {
    NSMutableSet *want = [NSMutableSet set];
    if (!teardown && OKBool(prefs, @"perfEnabled"))
        for (NSString *l in OKPerfServices()) {
            id v = prefs[[@"perf." stringByAppendingString:l]];
            if (!v || [v boolValue]) [want addObject:l];
        }
    if (!teardown && OKBool(prefs, @"blockOTA")) [want addObjectsFromArray:OKOTAServices()];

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

static NSDictionary *gLastMap;

static BOOL OKDestroyContainer(NSString *cid) {
    NSError *err = nil;
    MCMAppDataContainer *c = [NSClassFromString(@"MCMAppDataContainer") containerWithIdentifier:OKAltIdentifier(cid) createIfNecessary:NO existed:NULL error:&err];
    if (!c) return YES;   // already gone
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [c destroyContainerWithCompletion:^(id e) { dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    OKLog(@"container %@ destroyed", cid);
    return YES;
}

static void OKProcessContainers(BOOL flushPrefs) {
    NSMutableDictionary *state = OKContainersLoad();
    NSMutableDictionary *apps = state[@"apps"];
    for (NSString *bid in [apps.allKeys copy]) {
        NSMutableDictionary *app = apps[bid];
        BOOL installed = [[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] isInstalled];
        NSMutableArray *containers = app[@"containers"];
        for (NSMutableDictionary *c in [containers copy]) {
            NSString *cid = c[@"id"];
            if ([c[@"deleted"] boolValue] || !installed) {
                if ([c[@"created"] boolValue]) OKDestroyContainer(cid);
                [containers removeObject:c];
                if ([app[@"active"] isEqual:cid]) app[@"active"] = @"";
                continue;
            }
            if (![c[@"created"] boolValue] || ![c[@"path"] length]) {
                // runningboardd sets HOME from "path", so it's kept for every created container.
                NSError *err = nil;
                MCMAppDataContainer *mc = [NSClassFromString(@"MCMAppDataContainer") containerWithIdentifier:OKAltIdentifier(cid) createIfNecessary:YES existed:NULL error:&err];
                if (mc.url.path.length) {
                    if (![c[@"created"] boolValue]) OKLog(@"container %@ (%@) for %@ created at %@", cid, c[@"name"], bid, mc.url.path);
                    c[@"created"] = @YES;
                    c[@"path"] = mc.url.path;
                } else OKLog(@"container %@ for %@ could not be created: %@", cid, bid, err);
            }
        }
        if (!containers.count && ![app[@"active"] length]) [apps removeObjectForKey:bid];
    }
    OKContainersSave(state);
    NSDictionary *map = OKContainersActiveMap(state);
    if (flushPrefs && gLastMap && ![gLastMap isEqual:map]) {
        // cfprefsd caches each app's preferences path; restart it so the switched app reads the new container.
        OKKillAll("cfprefsd");
        OKLog(@"active containers changed: %@", map);
    }
    gLastMap = map;
    notify_post(OK_NOTIFY_CONT_CHANGED);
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
    if (gInhibited == inhibit && now - gInhibitSetAt < 60) return;
    NSDictionary *d = @{ @"IsCharging": @YES, @"PredictiveChargingInhibit": @(inhibit) };
    kern_return_t kr = OKBattery() ? IORegistryEntrySetCFProperties(OKBattery(), (__bridge CFTypeRef)d) : KERN_FAILURE;
    if (gInhibited != inhibit) OKLog(@"charging %@ (kr=%d)", inhibit ? @"paused at limit" : @"allowed", kr);
    gInhibited = inhibit;
    gInhibitSetAt = now;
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

static BOOL gDaemon;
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
    if (!enabled || limit >= 100 || level <= 5) {
        if (gInhibited != 0) OKBatteryInhibit(NO);
    } else if (level >= limit) {
        OKBatteryInhibit(YES);
    } else if (level <= limit - 5 || gInhibited != 1) {
        OKBatteryInhibit(NO);   // charge back up to the limit
    }
    BOOL plugged = [b[@"ExternalConnected"] boolValue];
    NSDictionary *adapter = [b[@"AdapterDetails"] isKindOfClass:NSDictionary.class] ? b[@"AdapterDetails"] : nil;
    BOOL wireless = plugged && [adapter[@"IsWireless"] boolValue];
    BOOL noPause = !teardown && OKBool(prefs, @"chargeNoPause");
    // Plugged in (wired or on a Qi pad): make sure iOS hasn't switched its own
    // charging holds back on since, e.g. from Settings.
    if (gDaemon && noPause && plugged && gWasPlugged == 0) OKApplyNoPauseAsync(prefs);
    if (plugged != gWasPlugged) gKicks = 0;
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
        @"updated": [NSDate date],
    };
    if (![status isEqualToDictionary:[NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH]]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        [status writeToFile:OK_BATTERY_PATH atomically:YES];
        chown(OK_BATTERY_PATH.fileSystemRepresentation, 501, 501);
    }
}

static void OKBatteryChanged(void *refcon, io_service_t service, uint32_t type, void *arg) {
    @autoreleasepool { OKApplyBattery(OKReadPrefs(), NO); }
}

// Re-check whenever the battery reports a change (level, plug, charging), and
// once a minute in case a change goes unreported.
static void OKWatchBattery(dispatch_queue_t q) {
    if (!OKBattery()) { OKLog(@"no battery service; charge limit unavailable"); return; }
    IONotificationPortRef port = IONotificationPortCreate(kIOMasterPortDefault);
    IONotificationPortSetDispatchQueue(port, q);
    io_object_t note;
    IOServiceAddInterestNotification(port, OKBattery(), "IOGeneralInterest", OKBatteryChanged, NULL, &note);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), 20 * NSEC_PER_SEC, 2 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{ @autoreleasepool { OKApplyBattery(OKReadPrefs(), NO); } });
    dispatch_resume(t);
    gBatteryTimer = t;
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
    chown(OK_CLEAN_PATH.fileSystemRepresentation, 501, 501);
    notify_post(OK_NOTIFY_CLEAN_DONE);
}

#pragma mark - Main

static void OKApply(BOOL teardown) {
    NSDictionary *prefs = OKReadPrefs();
    OKApplyHotspot(prefs, teardown);
    OKApplyServices(prefs, teardown);
    OKApplyBattery(prefs, teardown);
    if (gDaemon && !teardown) OKApplyNoPauseAsync(prefs);
    else OKApplyNoPause(prefs, teardown);
}

// okctl containers list|new|switch|delete: the same edits SpringBoard's menu
// makes, for use over SSH. The daemon does the actual work.
static int OKContainersCLI(int argc, char *argv[]) {
    NSString *sub = argc > 2 ? @(argv[2]) : @"list";
    NSString *bid = argc > 3 ? @(argv[3]) : nil;
    NSMutableDictionary *state = OKContainersLoad();
    if ([sub isEqual:@"list"]) {
        NSDictionary *apps = state[@"apps"];
        for (NSString *b in apps) {
            printf("%s\n  %s default\n", b.UTF8String, [apps[b][@"active"] length] ? " " : "*");
            for (NSDictionary *c in apps[b][@"containers"])
                printf("  %s %s  %s%s\n", [apps[b][@"active"] isEqual:c[@"id"]] ? "*" : " ", [c[@"id"] UTF8String], [c[@"name"] UTF8String],
                       [c[@"created"] boolValue] ? "" : "  (pending)");
        }
        return 0;
    }
    if (!bid.length) { fprintf(stderr, "usage: okctl containers new <bundle id> <name> | switch <bundle id> <id|default> | delete <bundle id> <id>\n"); return 1; }
    NSMutableDictionary *app = state[@"apps"][bid] ?: [@{ @"active": @"", @"containers": [NSMutableArray array] } mutableCopy];
    NSString *arg = argc > 4 ? @(argv[4]) : @"";
    if ([sub isEqual:@"new"]) {
        NSString *cid = [NSUUID UUID].UUIDString;
        [app[@"containers"] addObject:[@{ @"id": cid, @"name": arg.length ? arg : @"Container", @"created": @NO } mutableCopy]];
        app[@"active"] = cid;
        printf("%s\n", cid.UTF8String);
    } else if ([sub isEqual:@"switch"]) {
        app[@"active"] = [arg isEqual:@"default"] ? @"" : arg;
    } else if ([sub isEqual:@"delete"]) {
        for (NSMutableDictionary *c in app[@"containers"]) if ([c[@"id"] isEqual:arg]) c[@"deleted"] = @YES;
        if ([app[@"active"] isEqual:arg]) app[@"active"] = @"";
    } else { fprintf(stderr, "unknown containers command %s\n", sub.UTF8String); return 1; }
    state[@"apps"][bid] = app;
    OKContainersSave(state);
    notify_post(OK_NOTIFY_CONT_REQUEST);
    return 0;
}

// okctl set <key> <value>: same path as the Settings pane (cfprefsd as mobile, then apply).
static int OKSetCLI(int argc, char *argv[]) {
    if (argc < 4) { fprintf(stderr, "usage: okctl set <key> <true|false|number|string>\n"); return 1; }
    NSString *key = @(argv[2]), *raw = @(argv[3]);
    id val;
    if ([raw isEqual:@"true"] || [raw isEqual:@"yes"]) val = @YES;
    else if ([raw isEqual:@"false"] || [raw isEqual:@"no"]) val = @NO;
    else if ([raw rangeOfString:@"^-?[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound) val = @(raw.integerValue);
    else if ([raw rangeOfString:@"^-?[0-9]*\\.[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound) val = @(raw.doubleValue);
    else val = raw;
    if (!OKDefaults()[key]) fprintf(stderr, "warning: %s is not a known setting\n", argv[2]);
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)val, (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    if (!OKWriteSetting(key, val)) { fprintf(stderr, "could not write %s\n", OK_SETTINGS_PATH.UTF8String); return 1; }
    notify_post(OK_NOTIFY_APPLY);
    printf("%s = %s\n", argv[2], [val description].UTF8String);
    return 0;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        gLog = os_log_create("com.okasi.okasikit", "okctl");
        NSString *cmd = argc > 1 ? @(argv[1]) : @"status";
        if (getuid() != 0) { fprintf(stderr, "okctl must run as root\n"); return 1; }
        if ([cmd isEqual:@"apply"]) { OKApply(NO); return 0; }
        if ([cmd isEqual:@"teardown"]) { OKApply(YES); return 0; }
        if ([cmd isEqual:@"containers"]) return OKContainersCLI(argc, argv);
        if ([cmd isEqual:@"set"]) return OKSetCLI(argc, argv);
        if ([cmd isEqual:@"clean"]) { OKClean(); return 0; }
        if ([cmd isEqual:@"battery"]) { OKApplyBattery(OKReadPrefs(), NO); printf("%s\n%s\n", OKBatteryProps().description.UTF8String, [NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH].description.UTF8String); return 0; }
        if ([cmd isEqual:@"status"]) {
            printf("prefs: %s\ncontainers: %s\nunloaded: %s\n", OKReadPrefs().description.UTF8String,
                   OKContainersLoad().description.UTF8String, [NSDictionary dictionaryWithContentsOfFile:UNLOADED_PATH].description.UTF8String);
            return 0;
        }
        if (![cmd isEqual:@"daemon"]) { fprintf(stderr, "usage: okctl daemon | apply | teardown | status | clean | battery | set <key> <value> | containers [list|new|switch|delete]\n"); return 1; }
        gDaemon = YES;

        OKLog(@"okctl daemon starting");
        // Animation Speed's fastest option went from 3x to 2.5x: move old settings to it.
        id sp = OKReadPrefs()[@"animSpeed"];
        if ([sp respondsToSelector:@selector(doubleValue)] && [sp doubleValue] > OK_MAX_SPEED) {
            CFPreferencesSetValue(CFSTR("animSpeed"), (__bridge CFPropertyListRef)@(OK_MAX_SPEED), (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
            CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
            OKWriteSetting(@"animSpeed", @(OK_MAX_SPEED));
        }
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
                if (stat(d.fileSystemRepresentation, &st) == 0 && st.st_uid != 501) chown(d.fileSystemRepresentation, 501, 501);
            }
            for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:OK_CONTAINERS_DIR error:nil])
                chown([OK_CONTAINERS_DIR stringByAppendingPathComponent:f].fileSystemRepresentation, 501, 501);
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
        dispatch_queue_t q = dispatch_queue_create("com.okasi.okctl", DISPATCH_QUEUE_SERIAL);
        int token;
        // Registered first so a change made while the initial apply runs isn't lost;
        // the handlers queue behind it on q.
        notify_register_dispatch(OK_NOTIFY_APPLY, &token, q, ^(int t) { @autoreleasepool { OKApply(NO); } });
        notify_register_dispatch(OK_NOTIFY_CONT_REQUEST, &token, q, ^(int t) { @autoreleasepool { OKProcessContainers(YES); } });
        notify_register_dispatch(OK_NOTIFY_CLEAN, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { @autoreleasepool { OKClean(); } });
        OKWatchBattery(q);
        dispatch_sync(q, ^{ @autoreleasepool { OKApply(NO); OKProcessContainers(NO); } });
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
