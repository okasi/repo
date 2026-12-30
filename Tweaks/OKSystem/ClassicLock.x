// classicLock: the iOS 6 Lock Screen. OKClassicLockView draws the two bars;
// this puts them on the main page of the Lock Screen, hides the parts of iOS's
// own design they replace, and connects the slider to unlocking.
//
// The bars belong to the main page because iOS already fades that page out for
// the passcode and charging screens, and moves it when swiping to the camera
// or Today, so none of that has to be followed here.
//
// Notification Centre is the same screen, pulled down while the phone is unlocked:
// there everything stays iOS's own.

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKSounds.h"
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
- (BOOL)isMainPageVisible;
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
- (BOOL)isUILocked;
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)hasBeenDismissedSinceKeybagLock;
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
static BOOL cLocked = YES;    // this screen is the Lock Screen, not Notification Centre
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

static BOOL cAppeared = YES;  // iOS shows this screen, lit or dark
static int cBlanked;          // hasBlankedScreen: its state is 1 while the screen is dark
void OKClassicHUDCoverChanged(void);
void OKClassicBarCoverChanged(void);

static BOOL CShown(void) { return cOn && cLocked; }
static void CWake(void) {
    uint64_t dark = 0;
    notify_get_state(cBlanked, &dark);
    cView.awake = cAppeared && !dark;
}

// The blur iOS puts behind the status bar once notifications are scrolled. It's taller
// than the bar, so it would smear the edge of the glass.
static void CHideStrip(void) {
    CHide(CValue([[%c(SBLockScreenManager) sharedInstance] coverSheetViewController], @"statusBarBackgroundView"), CShown());
}

static void CHideStockViews(CSCoverSheetView *cover) {
    // The clock, date and widgets; before iOS 16 there may be no clipping view around them.
    CHide(CValue(cover, @"_dateTimeClippingView") ?: CValue(cover, @"dateView"), CShown());
    // Torch and camera buttons, page dots, "Press home to open" and the Home indicator.
    for (NSString *key in @[ @"quickActionsView", @"fixedFooterView", @"teachableMomentsContainerView" ]) CHide(CValue(cover, key), CShown());
    // The padlock sits where the clock is now, but Face ID needs it on the passcode screen.
    BOOL passcode = [[[%c(SBLockScreenManager) sharedInstance] coverSheetViewController] isPasscodeLockVisible];
    CHide(CValue(cover, @"proudLockContainerView"), CShown() && !passcode);
    CHideStrip();
}

static void CResetSoon(double seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [cView resetAnimated:YES]; });
}

// iOS 6's unlock sound, which iOS no longer has: the original once classicSounds
// has had it downloaded, until then one of our own. Being a UI sound it obeys the
// silent switch and ringer volume, but Lock Sound has to be checked here: iOS
// only does that for its own sounds.
static BOOL cSounds;          // classicSounds is on and its files are there
static SystemSoundID cSound;
static NSString *cSoundFile;
static double cPlayed;
static void CLoadUnlock(void) {
    @synchronized (cLog) {
        NSString *file = cSounds ? OK_CLASSIC_UNLOCK : @"/var/jb/usr/share/okasikit/unlock.caf";
        if ([file isEqual:cSoundFile]) return;
        if (cSound) AudioServicesDisposeSystemSoundID(cSound);
        cSound = 0;
        cSoundFile = file;
        OSStatus err = AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:file], &cSound);
        if (err) { cSound = 0; os_log_error(cLog, "unlock sound not loaded: %d", (int)err); }
    }
}

// Loaded ahead of time: the first unlock would otherwise wait for it.
static void CLoadUnlockSoon(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ CLoadUnlock(); });
}

static void CPlayUnlock(void) {
    CLoadUnlock();
    cPlayed = CACurrentMediaTime();
    if (!cSound) { AudioServicesPlaySystemSound(1100); return; }   // iOS's lock click, which follows Lock Sound itself
    Boolean set = false, on = CFPreferencesGetAppBooleanValue(CFSTR("lock-unlock"), CFSTR("com.apple.preferences.sounds"), &set);
    if (on || !set) AudioServicesPlaySystemSound(cSound);
}

// The knob was slid all the way. Never a way around the passcode: without
// authentication this only asks for it, as swiping up or pressing Home does.
static void CUnlock(void) {
    SBLockScreenManager *m = [%c(SBLockScreenManager) sharedInstance];
    if ([[m _userAuthController] isAuthenticated]) {
        CPlayUnlock();   // first: unlocking keeps the main thread busy, and the sound would come late
        if ([m unlockUIFromSource:17 withOptions:nil]) {   // 17: the Home button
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

static void CRefresh(void) {
    [cPage ok_layoutClassicLock];
    if (cCover) CHideStockViews(cCover);
    [cList _layoutListView];
}

BOOL OKClassicOnLockScreen(void) { return cLocked; }

// iOS calls the phone "UI locked" with Notification Centre open too. What differs is that
// it only locks the phone (lockUIFromSource:) for the Lock Screen, or whether this screen was
// dismissed since the phone was locked. Neither the dark screen nor the keybag is enough:
// woken right after the lock button, the screen appears while it's still lit and before
// the keybag has locked. Unlocking changes nothing here: the bars have to stay while the
// screen slides away.
static BOOL cLockedByIOS;     // locked, and not unlocked since
static void CSetLocked(BOOL locked) {
    if (locked == cLocked) return;
    cLocked = locked;
    if (cOn) CRefresh();
    OKClassicHUDCoverChanged();
    OKClassicBarCoverChanged();
}
%group ClassicCover
%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    uint64_t dark = 0;   // with a passcode asked for only later, a dark screen isn't locked yet
    notify_get_state(cBlanked, &dark);
    CSetLocked(cLockedByIOS || dark || ![[%c(SBCoverSheetPresentationManager) sharedInstance] hasBeenDismissedSinceKeybagLock]);
    %orig;
}
%end
%end

%group ClassicLocking
%hook SBLockScreenManager
- (void)lockUIFromSource:(int)source withOptions:(id)options completion:(id)completion {
    cLockedByIOS = YES;
    CSetLocked(YES);
    %orig;
    if ([self isUILocked]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (![self isUILocked]) cLockedByIOS = NO;   // iOS didn't lock after all
    });
}
- (BOOL)_finishUIUnlockFromSource:(int)source withOptions:(id)options {
    BOOL done = %orig;
    if (done) cLockedByIOS = NO;
    return done;
}
%end
%end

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
    cAppeared = YES;
    [cView resetAnimated:NO];
    [cView updateClock];
    CWake();
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    cAppeared = NO;
    CWake();
}
%end

%hook CSMainPageView
%new
- (void)ok_layoutClassicLock {
    if (!CShown()) { if (cView.superview == self) [cView removeFromSuperview]; return; }
    if (self.bounds.size.width < 1) return;
    if (!cView) {
        cView = [[OKClassicLockView alloc] initWithFrame:self.bounds];
        cView.onUnlock = ^{ CUnlock(); };
        cView.onCamera = ^(BOOL dragged, void (^done)(void)) { CCamera(done); };
        cView.onHold = ^(BOOL held) { CHold(held); };
        // The whole screen, because the wallpaper isn't part of the Lock Screen's own views.
        cView.screenPicture = ^UIView *{ return [UIScreen.mainScreen snapshotViewAfterScreenUpdates:NO]; };
        cView.liftHost = ^UIView *{ return cView.window; };
        CWake();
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
}
- (void)layoutSubviews {
    %orig;
    cPage = self;
    [self ok_layoutClassicLock];
}
%end

// Notifications and the player rest between the bars, and are seen through the glass when scrolled.
%hook CSCombinedListViewController
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets i = %orig;
    cList = self;
    if (!CShown() || !self.isViewLoaded) return i;
    CGRect b = self.view.bounds;
    if (b.size.height < 1) return i;
    i.top = [OKClassicLockView topHeightForBounds:b safeArea:CSafeArea(self.view)] + 8;
    i.bottom = [OKClassicLockView bottomHeightForBounds:b safeArea:CSafeArea(self.view)] + 8;
    return i;
}
%end

%end

// Once its own clock is scrolled away, iOS shows the time in the status bar. Ours never leaves.
%group ClassicLockTop
%hook CSCoverSheetViewController
- (BOOL)shouldShowLockStatusBarTime {
    BOOL show = %orig;
    return show && !(CShown() && [self isMainPageVisible] && ![self isPasscodeLockVisible]);
}
- (void)_createStatusBarBackgroundViewIfNeeded {
    %orig;
    CHideStrip();
}
%end
%end

// With the iOS 6 sounds every unlock is heard: with Touch ID, a passcode, or on
// iOS's own Lock Screen. Sliding has already played it by the time it gets here.
%group ClassicUnlockSound
%hook SBLockScreenManager
- (BOOL)_finishUIUnlockFromSource:(int)source withOptions:(id)options {
    if (cSounds && [self isUILocked] && CACurrentMediaTime() - cPlayed > 2) CPlayUnlock();   // first, as in CUnlock
    return %orig;
}
%end
%end

static void CLoadSounds(void) {
    BOOL on = OKBool(OKReadPrefs(), @"classicSounds") && OKSoundsReady();
    if (on == cSounds) return;
    cSounds = on;
    if (on || cOn) CLoadUnlockSoon();
}

static void CLoadPrefs(void) {
    BOOL on = OKBool(OKReadPrefs(), @"classicLock");
    if (on == cOn) return;
    cOn = on;
    if (on) CLoadUnlockSoon();
    CRefresh();
}

#define CHas(cls, sel, types) OKHasMethod(cLog, cls, @selector(sel), NO, types)

void OKClassicLockInit(NSMutableDictionary *features) {
    cLog = os_log_create("com.okasi.okasikit", "classiclock");
    if (CHas(@"SBLockScreenManager", isUILocked, "B") && CHas(@"SBLockScreenManager", _finishUIUnlockFromSource:withOptions:, "Bi@")) {
        %init(ClassicUnlockSound);
        CLoadSounds();
        int t;
        for (NSString *n in @[ @OK_NOTIFY_APPLY, @OK_NOTIFY_SOUNDS ]) notify_register_dispatch(n.UTF8String, &t, dispatch_get_main_queue(), ^(int _) { CLoadSounds(); });
    }
    if (CHas(@"CSCoverSheetViewController", viewWillAppear:, "vB")
        && OKHasMethod(cLog, @"SBCoverSheetPresentationManager", @selector(sharedInstance), YES, "@")
        && CHas(@"SBCoverSheetPresentationManager", hasBeenDismissedSinceKeybagLock, "B")) {
        %init(ClassicCover);
        if (CHas(@"SBLockScreenManager", isUILocked, "B")
            && CHas(@"SBLockScreenManager", lockUIFromSource:withOptions:completion:, "vi@@")
            && CHas(@"SBLockScreenManager", _finishUIUnlockFromSource:withOptions:, "Bi@")) %init(ClassicLocking);
        // Going dark with Notification Centre open: it's the Lock Screen when it wakes.
        notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &cBlanked, dispatch_get_main_queue(), ^(int t) {
            uint64_t dark = 0;
            notify_get_state(t, &dark);
            if (dark) CSetLocked(YES);
        });
    }
    if (!(CHas(@"CSCoverSheetView", layoutSubviews, "v")
        && CHas(@"CSMainPageView", layoutSubviews, "v")
        && CHas(@"CSCoverSheetViewController", _updateProudLockView, "v")
        && CHas(@"CSCoverSheetViewController", viewWillAppear:, "vB")
        && CHas(@"CSCoverSheetViewController", viewDidDisappear:, "vB")
        && CHas(@"CSCoverSheetViewController", isPasscodeLockVisible, "B")
        && CHas(@"CSCoverSheetViewController", activateCameraViewAnimated:sendingActions:completion:, "vB@@")
        && CHas(@"CSCombinedListViewController", _listViewDefaultContentInsets, "{")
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
    if (cOn) CLoadUnlockSoon();
    %init(ClassicLock);
    if (CHas(@"CSCoverSheetViewController", shouldShowLockStatusBarTime, "B")
        && CHas(@"CSCoverSheetViewController", isMainPageVisible, "B")
        && CHas(@"CSCoverSheetViewController", _createStatusBarBackgroundViewIfNeeded, "v")) %init(ClassicLockTop);
    features[@"classicLock"] = @YES;
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { CLoadPrefs(); });
    // Screen on or off: timers stand still while the phone sleeps, so catch up.
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token, dispatch_get_main_queue(), ^(int t) {
        [cView resetAnimated:NO];
        [cView updateClock];
        CWake();
    });
}
