// okctl: OkasiKit's root helper. Runs as a launch daemon (com.okasi.okasikit.okctl)
// and applies settings whenever the Settings pane or SpringBoard asks:
//   - hotspot keep-awake / VPN sharing launch daemons
//   - performance and OTA system services (non-persistent launchctl unload)
//   - per-app data containers (creates/destroys the backing MCM containers)
//
// usage: okctl daemon | apply | containers | teardown | status | set <key> <value>

#import <Foundation/Foundation.h>
#import <os/log.h>
#include <notify.h>
#include <spawn.h>
#include <signal.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <fcntl.h>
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
    NSString *children = OKBool(prefs, @"hotspotProxy") ? @"socksd,hshold" : @"hshold";
    OKEnsureDaemon(@"com.okasi.okasikit.keepawake", awake ? OKDaemonPlist(@"com.okasi.okasikit.keepawake",
        @[ @"/var/jb/usr/bin/python3", @"/var/jb/usr/local/bin/keepawake.py" ], @"/var/jb/var/log/keepawake.log",
        @{ @"KEEPAWAKE_CHILDREN": children }) : nil);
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

#pragma mark - Main

static void OKApply(BOOL teardown) {
    NSDictionary *prefs = OKReadPrefs();
    OKApplyHotspot(prefs, teardown);
    OKApplyServices(prefs, teardown);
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
        if ([cmd isEqual:@"status"]) {
            printf("prefs: %s\ncontainers: %s\nunloaded: %s\n", OKReadPrefs().description.UTF8String,
                   OKContainersLoad().description.UTF8String, [NSDictionary dictionaryWithContentsOfFile:UNLOADED_PATH].description.UTF8String);
            return 0;
        }
        if (![cmd isEqual:@"daemon"]) { fprintf(stderr, "usage: okctl daemon | apply | teardown | status | set <key> <value> | containers [list|new|switch|delete]\n"); return 1; }

        OKLog(@"okctl daemon starting");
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
        dispatch_sync(q, ^{ @autoreleasepool { OKApply(NO); OKProcessContainers(NO); } });
        dispatch_main();
    }
}
