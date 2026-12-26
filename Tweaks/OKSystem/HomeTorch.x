// homeTorch: on the Lock Screen, the flashlight is on for as long as Home is held.
//
// Holding Home normally opens Siri, and letting go normally unlocks or asks for
// the passcode, so both are left out of a press that lit the flashlight. With
// Touch ID iOS unlocks while the button is still going down, before anyone can
// know it will be held; that unlock waits until the button is let go.

#import <UIKit/UIKit.h>
#import <os/log.h>
#include <dlfcn.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"

@interface SBDashBoardMesaUnlockBehavior : NSObject
- (void)mesaUnlockTriggerFired:(id)trigger;
@end
@interface SBUIFlashlightController : NSObject
+ (instancetype)sharedInstance;
- (NSUInteger)level;
- (void)turnFlashlightOnForReason:(NSString *)reason;
- (void)turnFlashlightOffForReason:(NSString *)reason;
@end
@interface CSCoverSheetViewController : UIViewController
- (BOOL)isMainPageVisible;
@end
@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
- (CSCoverSheetViewController *)coverSheetViewController;
- (BOOL)coverSheetViewControllerIsShowingSecureApp:(id)cover;
@end
@interface SBBacklightController : NSObject
+ (instancetype)sharedInstanceIfExists;
- (BOOL)screenIsOn;
@end
@protocol OKHomeInvalidatable
- (void)invalidate;
@end
@interface SBIdleTimerGlobalCoordinator : NSObject
+ (instancetype)sharedInstance;
- (id<OKHomeInvalidatable>)acquireIdleTimerDisableAssertionForReason:(NSString *)reason;
- (void)resetIdleTimerForReason:(NSString *)reason;
@end

#define H_REASON @"OkasiKit hold Home"
#define H_DELAY 0.3   // seconds; an ordinary press is over by then, and Siri hasn't started

static os_log_t hLog;
static BOOL hOn, hCanStayAwake, hCanSeeApp;
static BOOL hDown;       // Home is down
static BOOL hLit;        // and lit the flashlight
static BOOL hWasLit;     // the same, until the next press
static BOOL hUnlocked;   // Touch ID's unlock ran on this press
static NSUInteger hPress;
static void (^hUnlock)(void);   // Touch ID's unlock, waiting for the button to come up
static id<OKHomeInvalidatable> hAwake;

static BOOL HOnLockScreen(void) {
    SBLockScreenManager *m = [%c(SBLockScreenManager) sharedInstance];
    if (![m isUILocked] || ![[%c(SBBacklightController) sharedInstanceIfExists] screenIsOn]) return NO;
    if (!hCanSeeApp) return YES;
    CSCoverSheetViewController *cover = [m coverSheetViewController];
    return [cover isMainPageVisible] && ![m coverSheetViewControllerIsShowingSecureApp:cover];   // Camera uses the light itself
}

static BOOL HLight(void) {
    if (hLit) return YES;
    if (!hOn || !hDown || !HOnLockScreen()) return NO;
    SBUIFlashlightController *torch = [%c(SBUIFlashlightController) sharedInstance];
    if ([torch level]) return NO;   // already on from Control Center: leave it alone
    hLit = hWasLit = YES;
    hUnlock = nil;
    [torch turnFlashlightOnForReason:H_REASON];
    if (hCanStayAwake) hAwake = [[%c(SBIdleTimerGlobalCoordinator) sharedInstance] acquireIdleTimerDisableAssertionForReason:H_REASON];
    os_log(hLog, "on");
    return YES;
}

static void HOff(void) {
    if (!hLit) return;
    hLit = NO;
    os_log(hLog, "off");
    [[%c(SBUIFlashlightController) sharedInstance] turnFlashlightOffForReason:H_REASON];
    if (hAwake) {
        if ([(id)hAwake respondsToSelector:@selector(invalidate)]) [hAwake invalidate];
        hAwake = nil;
        [[%c(SBIdleTimerGlobalCoordinator) sharedInstance] resetIdleTimerForReason:H_REASON];
    }
}

static void HBegin(void) {
    HOff();   // in case the last way up was missed
    hDown = YES;
    hWasLit = hUnlocked = NO;
    hUnlock = nil;
    NSUInteger press = ++hPress;
    if (!hOn) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(H_DELAY * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Waking the screen keeps SpringBoard busy. Look again a moment later, so
        // that a button already let go by now is noticed first.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{
            if (press == hPress && hDown) HLight();
        });
    });
}

static void HUnlockNow(void) {
    void (^unlock)(void) = hUnlock;
    hUnlock = nil;
    if (!unlock) return;
    hUnlocked = YES;
    unlock();
}

// Whether letting go must not count as a press: it lit the flashlight, or it has
// unlocked already and would now also close the app behind the Lock Screen.
static BOOL HSwallow(void) { return hWasLit || (hUnlocked && ![[%c(SBLockScreenManager) sharedInstance] isUILocked]); }

static void HEnd(void) {
    hDown = NO;
    HOff();
    HUnlockNow();
}

%group HomeTorch

%hook SBHomeHardwareButtonActions
- (void)performInitialButtonDownActions {
    HBegin();
    %orig;
}
- (void)performInitialButtonUpActions {
    %orig;
    HEnd();
}
- (void)performFinalButtonUpActions {
    %orig;
    HEnd();
}
- (void)performLongPressActions {   // Siri
    if (HLight()) return;
    HUnlockNow();   // iOS would have unlocked by now, and then opened Siri
    %orig;
}
- (void)performSinglePressUpActionsWithSourceType:(unsigned long long)type {
    if (HSwallow()) return;
    %orig;
}
- (void)performSinglePressUpActions {
    if (HSwallow()) return;
    %orig;
}
%end

%hook SBDashBoardMesaUnlockBehavior
- (void)mesaUnlockTriggerFired:(id)trigger {
    if (hLit) return;   // a finger recognised while it holds the light on
    if (!hOn || !hDown) { %orig; return; }
    hUnlock = ^{ %orig(trigger); };
}
%end

%end

// Phones with a Home button have 16:9 screens. UIScreen throws this early in
// SpringBoard's start, before the app object exists.
static BOOL HHasHomeButton(void) {
    int (*answer)(CFStringRef, int) = (int (*)(CFStringRef, int))dlsym(dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY), "MGGetSInt32Answer");
    if (!answer) return NO;
    int w = answer(CFSTR("main-screen-width"), 0), h = answer(CFSTR("main-screen-height"), 0);
    return w > 0 && h > 0 && h < w * 1.9;
}

#define HHas(cls, sel, types) OKHasMethod(hLog, cls, @selector(sel), NO, types)
#define HHasClass(cls, sel, types) OKHasMethod(hLog, cls, @selector(sel), YES, types)

void OKHomeTorchInit(NSMutableDictionary *features) {
    hLog = os_log_create("com.okasi.okasikit", "hometorch");
    if (!HHasHomeButton()) return;
    if (!(HHas(@"SBHomeHardwareButtonActions", performInitialButtonDownActions, "v")
        && HHas(@"SBHomeHardwareButtonActions", performInitialButtonUpActions, "v")
        && HHas(@"SBHomeHardwareButtonActions", performFinalButtonUpActions, "v")
        && HHas(@"SBHomeHardwareButtonActions", performLongPressActions, "v")
        && HHas(@"SBHomeHardwareButtonActions", performSinglePressUpActions, "v")
        && HHas(@"SBHomeHardwareButtonActions", performSinglePressUpActionsWithSourceType:, "vQ")
        && HHas(@"SBDashBoardMesaUnlockBehavior", mesaUnlockTriggerFired:, "v@")
        && HHasClass(@"SBUIFlashlightController", sharedInstance, "@")
        && HHas(@"SBUIFlashlightController", level, "Q")
        && HHas(@"SBUIFlashlightController", turnFlashlightOnForReason:, "v@")
        && HHas(@"SBUIFlashlightController", turnFlashlightOffForReason:, "v@")
        && HHasClass(@"SBLockScreenManager", sharedInstance, "@")
        && HHas(@"SBLockScreenManager", isUILocked, "B")
        && HHasClass(@"SBBacklightController", sharedInstanceIfExists, "@")
        && HHas(@"SBBacklightController", screenIsOn, "B"))) return;
    // Nice to have: without them the rest still works.
    hCanStayAwake = HHasClass(@"SBIdleTimerGlobalCoordinator", sharedInstance, "@")
        && HHas(@"SBIdleTimerGlobalCoordinator", acquireIdleTimerDisableAssertionForReason:, "@@")
        && HHas(@"SBIdleTimerGlobalCoordinator", resetIdleTimerForReason:, "v@");
    hCanSeeApp = HHas(@"SBLockScreenManager", coverSheetViewController, "@")
        && HHas(@"SBLockScreenManager", coverSheetViewControllerIsShowingSecureApp:, "B@")
        && HHas(@"CSCoverSheetViewController", isMainPageVisible, "B");
    hOn = OKBool(OKReadPrefs(), @"homeTorch");
    %init(HomeTorch);
    features[@"homeTorch"] = @YES;
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { hOn = OKBool(OKReadPrefs(), @"homeTorch"); });
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token, dispatch_get_main_queue(), ^(int t) { HOff(); });
}
