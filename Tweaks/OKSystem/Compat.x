// Newer-iOS apps: start them suspended with our compatibility library, and let
// okctl finish the launch (see Shared/OKCompat.h).

#import <os/log.h>
#include <notify.h>
#include <signal.h>
#include <errno.h>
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
@interface FBProcessExecutionContext : NSObject
- (RBSProcessIdentity *)identity;
- (NSDictionary *)environment;
- (void)setEnvironment:(NSDictionary *)env;
- (BOOL)waitForDebugger;
- (void)setWaitForDebugger:(BOOL)wait;
@end
@interface FBProcess : NSObject
- (FBProcessExecutionContext *)executionContext;
- (void)_bootstrapAndExec;
@end

static os_log_t cLog;
static int cReady = NOTIFY_TOKEN_INVALID;

// A suspended app that nobody resumes would hang, so only use this while okctl is alive.
static BOOL COkctlAlive(void) {
    uint64_t pid = 0;
    if (cReady == NOTIFY_TOKEN_INVALID || notify_get_state(cReady, &pid) != NOTIFY_STATUS_OK || !pid) return NO;
    return kill((pid_t)pid, 0) == 0 || errno == EPERM;
}

// FBProcess doesn't know its executable until it runs, so go by the launch identity.
static NSString *CNewerApp(FBProcessExecutionContext *c, NSString **path) {
    NSString *bid = [[c identity] embeddedApplicationIdentifier];
    NSString *app = bid.length ? [[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] bundleURL].path : nil;
    *path = app;
    return app && OKNewerAppMinimum([app stringByAppendingPathComponent:@"-"]) ? bid : nil;
}

%group Compat
%hook FBProcess
- (void)_bootstrapAndExec {
    BOOL ours = NO;
    NSString *bid = nil, *app = nil;
    FBProcessExecutionContext *c = [self executionContext];
    if (c && ![c waitForDebugger] && (bid = CNewerApp(c, &app)) && OKBool(OKReadPrefs(), @"compatMissingAPIs")
        && COkctlAlive() && access(OK_COMPAT_LIB.fileSystemRepresentation, R_OK) == 0) {
        NSMutableDictionary *env = [[c environment] mutableCopy] ?: [NSMutableDictionary dictionary];
        OKCompatEnvironment(env, OKCompatLibraries(app));
        [c setEnvironment:env];
        [c setWaitForDebugger:YES];
        ours = YES;
        os_log(cLog, "starting %{public}@ with the compatibility library", bid);
    }
    %orig;
    if (ours) notify_post(OK_NOTIFY_COMPAT);
}
%end
%end

void OKCompatInit(NSMutableDictionary *features) {
    cLog = os_log_create("com.okasi.okasikit", "compat");
    if (!OKCompatSupported()) return;
    if (OKHasMethod(cLog, @"FBProcess", @selector(_bootstrapAndExec), NO, "v")
        && OKHasMethod(cLog, @"FBProcessExecutionContext", @selector(identity), NO, "@")
        && OKHasMethod(cLog, @"RBSProcessIdentity", @selector(embeddedApplicationIdentifier), NO, "@")
        && OKHasMethod(cLog, @"LSApplicationProxy", @selector(applicationProxyForIdentifier:), YES, "@@")
        && OKHasMethod(cLog, @"LSApplicationProxy", @selector(bundleURL), NO, "@")
        && OKHasMethod(cLog, @"FBProcess", @selector(executionContext), NO, "@")
        && OKHasMethod(cLog, @"FBProcessExecutionContext", @selector(environment), NO, "@")
        && OKHasMethod(cLog, @"FBProcessExecutionContext", @selector(setEnvironment:), NO, "v@")
        && OKHasMethod(cLog, @"FBProcessExecutionContext", @selector(waitForDebugger), NO, "B")
        && OKHasMethod(cLog, @"FBProcessExecutionContext", @selector(setWaitForDebugger:), NO, "vB")) {
        notify_register_check(OK_NOTIFY_COMPAT_READY, &cReady);
        %init(Compat);
        features[@"compat"] = @YES;
    }
}
