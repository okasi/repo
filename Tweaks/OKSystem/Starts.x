// Faster App Starts (Shared/OKStarts.h): tells okctl which app is about to start, before its process exists.

#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKStarts.h"

#define FOREGROUND 4   // FBProcessLaunchIntent of an app somebody opens. iOS also starts apps in the background, which has time.

@interface RBSProcessIdentity : NSObject
- (NSString *)embeddedApplicationIdentifier;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (NSURL *)bundleURL;
@end
@interface FBProcessExecutionContext : NSObject
- (RBSProcessIdentity *)identity;
- (long long)launchIntent;
@end
@interface FBProcess : NSObject
- (FBProcessExecutionContext *)executionContext;
- (void)_bootstrapAndExec;
@end

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end

static os_log_t sLog;
static int sToken = NOTIFY_TOKEN_INVALID;

static void SAnnounce(NSString *bid) {
    if (!bid.length || !OKBool(OKReadPrefs(), @"fasterStarts")) return;
    NSString *app = [[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] bundleURL].path;
    if (app.length && notify_set_state(sToken, OKStartID(app.fileSystemRepresentation)) == NOTIFY_STATUS_OK) notify_post(OK_NOTIFY_START);
}

// Tapped on the Home Screen: some 0.1 s before iOS gets to the process. okctl leaves it when the app is running.
%group Tap
%hook SBApplication
- (BOOL)icon:(id)icon launchFromLocation:(id)location context:(id)context {
    SAnnounce([self bundleIdentifier]);
    return %orig;
}
%end
%end

// Opened from anywhere else (a link, a notification, Spotlight).
%group Starts
%hook FBProcess
- (void)_bootstrapAndExec {
    FBProcessExecutionContext *c = [self executionContext];
    if ([c launchIntent] >= FOREGROUND) SAnnounce([[c identity] embeddedApplicationIdentifier]);
    %orig;
}
%end
%end

void OKStartsInit(NSMutableDictionary *features) {
    sLog = os_log_create("com.okasi.okasikit", "starts");
    if (!OKHasMethod(sLog, @"FBProcess", @selector(_bootstrapAndExec), NO, "v")
        || !OKHasMethod(sLog, @"FBProcess", @selector(executionContext), NO, "@")
        || !OKHasMethod(sLog, @"FBProcessExecutionContext", @selector(identity), NO, "@")
        || !OKHasMethod(sLog, @"FBProcessExecutionContext", @selector(launchIntent), NO, "q")
        || !OKHasMethod(sLog, @"RBSProcessIdentity", @selector(embeddedApplicationIdentifier), NO, "@")
        || !OKHasMethod(sLog, @"LSApplicationProxy", @selector(applicationProxyForIdentifier:), YES, "@@")
        || !OKHasMethod(sLog, @"LSApplicationProxy", @selector(bundleURL), NO, "@")
        || notify_register_check(OK_NOTIFY_START, &sToken) != NOTIFY_STATUS_OK) return;
    %init(Starts);
    if (OKHasMethod(sLog, @"SBApplication", @selector(icon:launchFromLocation:context:), NO, "B@@@")
        && OKHasMethod(sLog, @"SBApplication", @selector(bundleIdentifier), NO, "@")) { %init(Tap); }
    features[@"fasterStarts"] = @YES;
}
