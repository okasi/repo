// classicLock: the iOS 6 Lock Screen. OKClassicLockView draws the two bars;
// this puts them on the main page of the Lock Screen, hides the parts of iOS's
// own design they replace, and connects the slider to unlocking.
//
// The bars belong to the main page because iOS already fades that page out for
// the passcode and charging screens, and moves it when swiping to the camera
// or Today, so none of that has to be followed here.

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "ClassicLockView.h"

@interface CSCoverSheetView : UIView
@end
@interface CSMainPageView : UIView
- (void)ok_layoutClassicLock;
@end
@interface CSCombinedListViewController : UIViewController
- (UIScrollView *)notificationListScrollView;
- (void)_layoutListView;
@end
@interface CSCoverSheetViewController : UIViewController
- (BOOL)isPasscodeLockVisible;
- (void)activateCameraViewAnimated:(BOOL)animated sendingActions:(id)actions completion:(void (^)(void))completion;
@end
@interface SBFUserAuthenticationController : NSObject
- (BOOL)isAuthenticated;
@end
@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (CSCoverSheetViewController *)coverSheetViewController;
- (SBFUserAuthenticationController *)_userAuthController;
- (BOOL)unlockUIFromSource:(int)source withOptions:(id)options;
- (void)setPasscodeVisible:(BOOL)visible animated:(BOOL)animated;
@end

@protocol OKInvalidatable
- (void)invalidate;
@end
@interface SBIdleTimerGlobalCoordinator : NSObject
+ (instancetype)sharedInstance;
- (id<OKInvalidatable>)acquireIdleTimerDisableAssertionForReason:(NSString *)reason;
- (void)resetIdleTimerForReason:(NSString *)reason;
@end

static os_log_t cLog;
static BOOL cCanStayAwake;
static BOOL cOn;
static __weak CSCoverSheetView *cCover;
static __weak CSMainPageView *cPage;
static __weak CSCombinedListViewController *cList;
static OKClassicLockView *cView;

static id CValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (id e) { return nil; }
}

// Hide one of iOS's views, and later show again only what was hidden here.
static void CHide(UIView *v, BOOL hide) {
    static const void *kHidden = &kHidden;
    if (![v isKindOfClass:UIView.class]) return;
    BOOL ours = [objc_getAssociatedObject(v, kHidden) boolValue];
    if (hide && !v.hidden) {
        v.hidden = YES;
        objc_setAssociatedObject(v, kHidden, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!hide && ours) {
        v.hidden = NO;
        objc_setAssociatedObject(v, kHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v setNeedsLayout];
    }
}

static void CHideStockViews(CSCoverSheetView *cover) {
    // The clock, date and widgets; before iOS 16 there may be no clipping view around them.
    CHide(CValue(cover, @"_dateTimeClippingView") ?: CValue(cover, @"dateView"), cOn);
    // Torch and camera buttons, page dots, "Press home to open" and the Home indicator.
    for (NSString *key in @[ @"quickActionsView", @"fixedFooterView", @"teachableMomentsContainerView" ]) CHide(CValue(cover, key), cOn);
    // The padlock sits where the clock is now, but Face ID needs it on the passcode screen.
    BOOL passcode = [[[%c(SBLockScreenManager) sharedInstance] coverSheetViewController] isPasscodeLockVisible];
    CHide(CValue(cover, @"proudLockContainerView"), cOn && !passcode);
}

static void CResetSoon(double seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [cView resetAnimated:YES]; });
}

// iOS 6's unlock sound, which iOS no longer has. Being a UI sound it obeys the
// silent switch and ringer volume, but Lock Sound has to be checked here: iOS
// only does that for its own sounds.
static void CPlayUnlock(void) {
    static SystemSoundID sound;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *file = [NSURL fileURLWithPath:@"/var/jb/usr/share/okasikit/unlock.caf"];
        OSStatus err = AudioServicesCreateSystemSoundID((__bridge CFURLRef)file, &sound);
        if (err) { sound = 0; os_log_error(cLog, "unlock sound not loaded: %d", (int)err); }
    });
    if (!sound) { AudioServicesPlaySystemSound(1100); return; }   // iOS's lock click, which follows Lock Sound itself
    Boolean set = false, on = CFPreferencesGetAppBooleanValue(CFSTR("lock-unlock"), CFSTR("com.apple.preferences.sounds"), &set);
    if (on || !set) AudioServicesPlaySystemSound(sound);
}

// The knob was slid all the way. Never a way around the passcode: without
// authentication this only asks for it, as swiping up or pressing Home does.
static void CUnlock(void) {
    SBLockScreenManager *m = [%c(SBLockScreenManager) sharedInstance];
    if ([[m _userAuthController] isAuthenticated]) {
        if ([m unlockUIFromSource:17 withOptions:nil]) {   // 17: the Home button
            CPlayUnlock();
            [cView slideAway];
            CResetSoon(1.2);
        } else {
            [cView resetAnimated:YES];
        }
    } else {
        [m setPasscodeVisible:YES animated:YES];
        CResetSoon(0.6);   // back at the start by the time the passcode is cancelled
    }
}

// Always with iOS's own transition: without it the camera page stays black. After
// a drag the black behind the lifted screen covers it, until done.
static void CCamera(void (^done)(void)) {
    [[[%c(SBLockScreenManager) sharedInstance] coverSheetViewController] activateCameraViewAnimated:YES sendingActions:nil completion:^{ dispatch_async(dispatch_get_main_queue(), done); }];
}

// iOS only restarts the sleep timer when a finger lands, so a slow drag would
// have the screen go dark under it.
static void CHold(BOOL held) {
    static id<OKInvalidatable> awake;
    if (!cCanStayAwake) return;
    SBIdleTimerGlobalCoordinator *timer = [%c(SBIdleTimerGlobalCoordinator) sharedInstance];
    if (held && !awake) awake = [timer acquireIdleTimerDisableAssertionForReason:@"OkasiKit slide to unlock"];
    if (!held && awake) {
        if ([(id)awake respondsToSelector:@selector(invalidate)]) [awake invalidate];
        awake = nil;
        [timer resetIdleTimerForReason:@"OkasiKit slide to unlock"];   // the full time again from here
    }
}

static UIEdgeInsets CSafeArea(UIView *v) { return v.window ? v.window.safeAreaInsets : v.safeAreaInsets; }

// Solid bars while a notification or the player is scrolled underneath them.
static void CUpdateCovered(void) {
    UIScrollView *list = [cList notificationListScrollView];
    if (!cOn || !cView.superview || !list) return;
    CGRect b = cView.bounds;
    CGFloat top = [OKClassicLockView topHeightForBounds:b safeArea:CSafeArea(cView)];
    CGFloat bottom = b.size.height - [OKClassicLockView bottomHeightForBounds:b safeArea:CSafeArea(cView)];
    BOOL underTop = NO, underBottom = NO;
    for (UIView *v in list.subviews) {
        if (v.hidden || v.alpha < 0.01 || v.bounds.size.height < 2) continue;
        CGRect r = [cView convertRect:v.bounds fromView:v];
        if (CGRectGetMaxX(r) <= 0 || CGRectGetMinX(r) >= b.size.width) continue;
        if (CGRectGetMinY(r) < top - 2 && CGRectGetMaxY(r) > 0) underTop = YES;
        if (CGRectGetMaxY(r) > bottom + 2 && CGRectGetMinY(r) < b.size.height) underBottom = YES;
    }
    [cView setTopCovered:underTop bottomCovered:underBottom];
}

%group ClassicLock

%hook CSCoverSheetView
- (void)layoutSubviews {
    %orig;
    cCover = self;
    CHideStockViews(self);
}
%end

%hook CSCoverSheetViewController
- (void)_updateProudLockView {
    %orig;
    if (cCover) CHideStockViews(cCover);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [cView resetAnimated:NO];
    [cView updateClock];
}
%end

%hook CSMainPageView
%new
- (void)ok_layoutClassicLock {
    if (!cOn) { if (cView.superview == self) [cView removeFromSuperview]; return; }
    if (self.bounds.size.width < 1) return;
    if (!cView) {
        cView = [[OKClassicLockView alloc] initWithFrame:self.bounds];
        cView.onUnlock = ^{ CUnlock(); };
        cView.onCamera = ^(BOOL dragged, void (^done)(void)) { CCamera(done); };
        cView.onHold = ^(BOOL held) { CHold(held); };
        // The whole screen, because the wallpaper isn't part of the Lock Screen's own views.
        cView.screenPicture = ^UIView *{ return [UIScreen.mainScreen snapshotViewAfterScreenUpdates:NO]; };
        cView.liftHost = ^UIView *{ return cView.window; };
    }
    // Right above the notification list, so whatever iOS opens on top of the
    // page (an expanded notification) stays on top.
    UIView *list = cList.isViewLoaded ? cList.view : nil;
    while (list && list.superview != self) list = list.superview;
    if (cView.superview != self) {
        if (list) [self insertSubview:cView aboveSubview:list]; else [self addSubview:cView];
    } else if (list && [self.subviews indexOfObjectIdenticalTo:cView] < [self.subviews indexOfObjectIdenticalTo:list]) {
        [self insertSubview:cView aboveSubview:list];
    }
    if (!CGRectEqualToRect(cView.frame, self.bounds)) cView.frame = self.bounds;
    [cView setNeedsLayout];
    CUpdateCovered();
}
- (void)layoutSubviews {
    %orig;
    cPage = self;
    [self ok_layoutClassicLock];
}
%end

// Notifications and the player sit between the bars.
%hook CSCombinedListViewController
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets i = %orig;
    cList = self;
    if (!cOn || !self.isViewLoaded) return i;
    CGRect b = self.view.bounds;
    if (b.size.height < 1) return i;
    i.top = [OKClassicLockView topHeightForBounds:b safeArea:CSafeArea(self.view)] + 8;
    i.bottom = [OKClassicLockView bottomHeightForBounds:b safeArea:CSafeArea(self.view)] + 8;
    return i;
}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    CUpdateCovered();
}
%end

%end

static void CLoadPrefs(void) {
    BOOL on = OKBool(OKReadPrefs(), @"classicLock");
    if (on == cOn) return;
    cOn = on;
    [cPage ok_layoutClassicLock];
    if (cCover) CHideStockViews(cCover);
    [cList _layoutListView];
}

#define CHas(cls, sel, types) OKHasMethod(cLog, cls, @selector(sel), NO, types)

void OKClassicLockInit(NSMutableDictionary *features) {
    cLog = os_log_create("com.okasi.okasikit", "classiclock");
    if (!(CHas(@"CSCoverSheetView", layoutSubviews, "v")
        && CHas(@"CSMainPageView", layoutSubviews, "v")
        && CHas(@"CSCoverSheetViewController", _updateProudLockView, "v")
        && CHas(@"CSCoverSheetViewController", viewWillAppear:, "vB")
        && CHas(@"CSCoverSheetViewController", isPasscodeLockVisible, "B")
        && CHas(@"CSCoverSheetViewController", activateCameraViewAnimated:sendingActions:completion:, "vB@@")
        && CHas(@"CSCombinedListViewController", _listViewDefaultContentInsets, "{")
        && CHas(@"CSCombinedListViewController", scrollViewDidScroll:, "v@")
        && CHas(@"CSCombinedListViewController", notificationListScrollView, "@")
        && CHas(@"CSCombinedListViewController", _layoutListView, "v")
        && OKHasMethod(cLog, @"SBLockScreenManager", @selector(sharedInstance), YES, "@")
        && CHas(@"SBLockScreenManager", coverSheetViewController, "@")
        && CHas(@"SBLockScreenManager", _userAuthController, "@")
        && CHas(@"SBLockScreenManager", unlockUIFromSource:withOptions:, "Bi@")
        && CHas(@"SBLockScreenManager", setPasscodeVisible:animated:, "vBB")
        && CHas(@"SBFUserAuthenticationController", isAuthenticated, "B"))) return;
    // Nice to have: without it the rest still works.
    cCanStayAwake = OKHasMethod(cLog, @"SBIdleTimerGlobalCoordinator", @selector(sharedInstance), YES, "@")
        && CHas(@"SBIdleTimerGlobalCoordinator", acquireIdleTimerDisableAssertionForReason:, "@@")
        && CHas(@"SBIdleTimerGlobalCoordinator", resetIdleTimerForReason:, "v@");
    cOn = OKBool(OKReadPrefs(), @"classicLock");
    %init(ClassicLock);
    features[@"classicLock"] = @YES;
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { CLoadPrefs(); });
    // Screen on or off: timers stand still while the phone sleeps, so catch up.
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token, dispatch_get_main_queue(), ^(int t) {
        [cView resetAnimated:NO];
        [cView updateClock];
    });
}
