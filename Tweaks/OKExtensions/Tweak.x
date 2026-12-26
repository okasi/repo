// OKExtensions: widgets and other extensions of newer-iOS apps.
//
// SpringBoard doesn't start these. extensionkitservice and pkd ask runningboardd
// to, sending a dictionary that is laid over the extension's Info.plist for
// launchd. For extensions that need a newer iOS, add our compatibility library
// there and have okctl watch for the process (see Shared/OKCompat.h).
//
// dasd starts the apps themselves, for background refresh. Those get the same.

#import <Foundation/Foundation.h>
#import <os/log.h>
#include <dlfcn.h>
#include <errno.h>
#include <notify.h>
#include <signal.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKCompat.h"

@interface RBSProcessIdentity : NSObject
- (NSString *)embeddedApplicationIdentifier;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (NSURL *)bundleURL;
@end
@interface RBSLaunchContext : NSObject
- (RBSProcessIdentity *)identity;
@property (copy, nonatomic) NSDictionary *environment;
@property (retain, nonatomic) NSDictionary *extensionOverlay;
@end

static os_log_t gLog;
static BOOL gApps;   // in dasd
static int gReady = NOTIFY_TOKEN_INVALID, gWatch = NOTIFY_TOKEN_INVALID;

static BOOL OKctlAlive(void) {
    uint64_t pid = 0;
    if (gReady == NOTIFY_TOKEN_INVALID || notify_get_state(gReady, &pid) != NOTIFY_STATUS_OK || !pid) return NO;
    return kill((pid_t)pid, 0) == 0 || errno == EPERM;
}

static NSMutableDictionary *OKMutable(id d) {
    return [d isKindOfClass:NSDictionary.class] ? [d mutableCopy] : [NSMutableDictionary dictionary];
}

static BOOL OKCanAdd(void) {
    return OKBool(OKReadPrefs(), @"compatMissingAPIs") && OKctlAlive() && !access(OK_COMPAT_LIB.fileSystemRepresentation, R_OK);
}

// okctl must be watching before the process exists; this takes a millisecond or two.
static void OKAnnounce(NSString *name) {
    notify_post(OK_NOTIFY_COMPAT_EXT);
    uint64_t from = OKUptime(), until = 0;
    while (OKUptime() - from < 150 * NSEC_PER_MSEC) {
        if (notify_get_state(gWatch, &until) == NOTIFY_STATUS_OK && until > from + NSEC_PER_SEC) break;
        usleep(300);
    }
    os_log(gLog, "starting %{public}@ with added features (%{public}s, %llu us)", name, until > from ? "watched" : "not watched", (OKUptime() - from) / 1000);
}

static void OKPrepareApp(RBSLaunchContext *context) {
    NSString *bid = [[context identity] embeddedApplicationIdentifier];
    NSString *app = bid.length ? [[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] bundleURL].path : nil;
    if (!app || !OKNewerAppMinimum([app stringByAppendingPathComponent:@"-"]) || !OKCanAdd()) return;
    NSMutableDictionary *env = OKMutable(context.environment);
    OKCompatEnvironment(env, OKCompatLibraries(app));
    context.environment = env;
    OKAnnounce(bid);
}

static void OKPrepareExtension(RBSLaunchContext *context) {
    NSDictionary *overlay = context.extensionOverlay;
    if (![overlay isKindOfClass:NSDictionary.class]) return;
    NSMutableDictionary *svc = OKMutable(overlay[@"XPCService"]);
    NSArray *args = svc[@"ProgramArguments"];
    NSString *exe = [args isKindOfClass:NSArray.class] ? args.firstObject : nil;
    if (![exe isKindOfClass:NSString.class] || !OKNewerAppMinimum(exe)) return;
    if (!OKCanAdd()) return;
    NSMutableDictionary *env = OKMutable(svc[@"EnvironmentVariables"]), *top = [overlay mutableCopy];
    OKCompatEnvironment(env, OKCompatLibraries(exe.stringByDeletingLastPathComponent));
    svc[@"EnvironmentVariables"] = env;
    top[@"XPCService"] = svc;
    context.extensionOverlay = top;
    OKAnnounce(exe.lastPathComponent);
}

%group Launch
%hook RBSLaunchRequest
- (id)initWithContext:(RBSLaunchContext *)context {
    @try { if (gApps) OKPrepareApp(context); else OKPrepareExtension(context); } @catch (NSException *e) { os_log(gLog, "failed: %{public}@", e.reason); }
    return %orig;
}
%end
%end

%ctor {
    gLog = os_log_create("com.okasi.okasikit", "extensions");
    if (!OKCompatSupported()) return;
    // extensionkitservice only loads this when it first needs it.
    dlopen("/System/Library/PrivateFrameworks/RunningBoardServices.framework/RunningBoardServices", RTLD_LAZY);
    if (!OKHasMethod(gLog, @"RBSLaunchRequest", @selector(initWithContext:), NO, "@@")) return;
    gApps = [NSProcessInfo.processInfo.processName isEqual:@"dasd"];
    if (gApps ? !OKHasMethod(gLog, @"RBSLaunchContext", @selector(identity), NO, "@")
        || !OKHasMethod(gLog, @"RBSLaunchContext", @selector(environment), NO, "@")
        || !OKHasMethod(gLog, @"RBSLaunchContext", @selector(setEnvironment:), NO, "v@")
        || !OKHasMethod(gLog, @"RBSProcessIdentity", @selector(embeddedApplicationIdentifier), NO, "@")
        || !OKHasMethod(gLog, @"LSApplicationProxy", @selector(applicationProxyForIdentifier:), YES, "@@")
        || !OKHasMethod(gLog, @"LSApplicationProxy", @selector(bundleURL), NO, "@")
        : !OKHasMethod(gLog, @"RBSLaunchContext", @selector(extensionOverlay), NO, "@")
        || !OKHasMethod(gLog, @"RBSLaunchContext", @selector(setExtensionOverlay:), NO, "v@")) return;
    notify_register_check(OK_NOTIFY_COMPAT_READY, &gReady);
    notify_register_check(OK_NOTIFY_COMPAT_WATCH, &gWatch);
    %init(Launch);
    os_log(gLog, "ready");
}
