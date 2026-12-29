// iOS 6's volume and ringer popup, Low Battery alert, and charging battery on the
// Lock Screen. The views are in ClassicHUDView.m; this decides when they show.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <os/log.h>
#import <objc/message.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "ClassicHUDView.h"

@interface SBVolumeControl : NSObject
- (void)_presentVolumeHUDWithVolume:(float)volume;
@end
@interface SBAVSystemControllerCache : NSObject
+ (instancetype)sharedInstance;
- (NSString *)activeAudioRoute;
@end
@interface SBRingerControl : NSObject
- (void)activateRingerHUD:(int)state withInitialVolume:(float)volume fromSource:(unsigned long long)source;
- (void)setVolume:(float)volume forKeyPress:(BOOL)press;
- (float)volume;
@end
@interface SBAlertItemsController : NSObject
- (void)activateAlertItem:(id)item;
- (BOOL)deactivateAlertItemsOfClass:(Class)cls;
@end
@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
@end
@interface SBUIController : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isOnAC;
- (BOOL)isConnectedToChargeIncapablePowerSource;
- (int)batteryCapacityAsPercentage;
- (void)updateBatteryState:(id)state;
@end
@interface CSMainPageView : UIView
@end
@interface _UILegibilitySettings : NSObject
+ (instancetype)sharedInstanceForStyle:(NSInteger)style;
@end
@interface CSCoverSheetViewController : UIViewController
- (void)coverSheetLegibilityProviderDidUpdate:(id)provider;
@end
@interface SBDashBoardLegibilityProvider : NSObject
- (CSCoverSheetViewController *)legibilityProviderDelegate;
- (_UILegibilitySettings *)currentLegibilitySettings;
@end
@interface CSCombinedListViewController : UIViewController
- (UIEdgeInsets)_listViewDefaultContentInsets;
- (BOOL)hasContent;
- (void)_setListHasContent:(BOOL)content;
@end
@interface UIApplication (OKClassicHUD)
- (UIInterfaceOrientation)activeInterfaceOrientation;
@end

static os_log_t hLog;
static BOOL hPopups, hWaves, hBattery, hClassicLock;
#define HHas(cls, sel, types) OKHasMethod(hLog, cls, @selector(sel), NO, types)

#pragma mark - Windows

static UIWindow *HWindow(CGFloat level) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen) { scene = (UIWindowScene *)s; break; }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.frame = UIScreen.mainScreen.bounds;
    w.windowLevel = UIWindowLevelAlert + level;
    w.backgroundColor = UIColor.clearColor;
    // Also over the Lock Screen.
    if ([w respondsToSelector:@selector(_setSecure:)]) ((void (*)(id, SEL, BOOL))objc_msgSend)(w, @selector(_setSecure:), YES);
    return w;
}

// SpringBoard's own windows stay upright, so turn with the app in front.
static UIInterfaceOrientation HOrientation(void) {
    UIApplication *app = UIApplication.sharedApplication;
    return [app respondsToSelector:@selector(activeInterfaceOrientation)] ? [app activeInterfaceOrientation] : UIInterfaceOrientationPortrait;
}
static CGFloat HAngle(UIInterfaceOrientation o) {
    if (o == UIInterfaceOrientationLandscapeLeft) return -M_PI_2;
    if (o == UIInterfaceOrientationLandscapeRight) return M_PI_2;
    return o == UIInterfaceOrientationPortraitUpsideDown ? M_PI : 0;
}

#pragma mark - Volume and ringer

static UIWindow *hHUDWindow;
static OKClassicHUDView *hHUD;
static int hShowing;    // counts, so that an old timer leaves a newer popup alone
static BOOL hIsRinger;  // the popup on screen was opened with the volume buttons, for the ringer

static BOOL HHUDVisible(void) { return hHUDWindow && !hHUDWindow.hidden; }

static void HPresent(OKGlyph glyph, NSString *title, NSString *subtitle, float level, double delay) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat s = OKClassicScale(screen);
    if (!hHUDWindow) {
        hHUDWindow = HWindow(40);
        hHUDWindow.userInteractionEnabled = NO;
        hHUD = [[OKClassicHUDView alloc] initWithScale:s];
        [hHUDWindow addSubview:hHUD];
    }
    [hHUD showGlyph:glyph title:title subtitle:subtitle level:level];
    UIInterfaceOrientation o = HOrientation();
    CGFloat k = UIScreen.mainScreen.scale, half = hHUD.bounds.size.width / 2, down = UIInterfaceOrientationIsPortrait(o) ? 18 * s : 0;
    if (o == UIInterfaceOrientationPortraitUpsideDown) down = -down;
    hHUD.transform = CGAffineTransformMakeRotation(HAngle(o));
    hHUD.center = CGPointMake(round((screen.width / 2 - half) * k) / k + half, round((screen.height / 2 - half + down) * k) / k + half);
    [hHUD.layer removeAllAnimations];
    hHUD.alpha = 1;
    hHUDWindow.hidden = NO;
    int me = ++hShowing;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (me != hShowing) return;
        [UIView animateWithDuration:1 animations:^{ hHUD.alpha = 0; } completion:^(BOOL done) {
            if (me == hShowing) hHUDWindow.hidden = YES;
        }];
    });
}

// iOS 6 has two pictures: all waves lit, or none below one block. With Gradual
// Waves a third of the 16 blocks lights each one.
static OKGlyph HSpeaker(float level) {
    if (level < 0.0625f) return OKGlyphMute;
    if (!hWaves) return OKGlyphSpeaker;
    int blocks = (int)(level * 16 + 0.01f);
    return blocks <= 5 ? OKGlyphSpeaker1 : blocks <= 10 ? OKGlyphSpeaker2 : OKGlyphSpeaker;
}

static BOOL HHeadphones(void) {
    static BOOL can;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        can = OKHasMethod(hLog, @"SBAVSystemControllerCache", @selector(sharedInstance), YES, "@") && HHas(@"SBAVSystemControllerCache", activeAudioRoute, "@");
    });
    if (!can) return NO;
    NSString *route = [[%c(SBAVSystemControllerCache) sharedInstance] activeAudioRoute];
    return [route isKindOfClass:NSString.class] && ([route isEqualToString:@"Headphone"] || [route isEqualToString:@"Headset"]);
}

// iOS 6 names no popup for plain media volume.
static void HShowVolume(float level, BOOL callHeadset) {
    hIsRinger = NO;
    NSString *title = callHeadset ? OKClassicString(@"bluetooth") : HHeadphones() ? OKClassicString(@"headphones") : nil;
    HPresent(HSpeaker(level), title, nil, level, callHeadset ? 3 : 1.5);
}

static void HShowRinger(float level) {
    hIsRinger = YES;
    NSString *sub = HHeadphones() ? [NSString stringWithFormat:@"(%@)", OKClassicString(@"headphones")] : nil;
    HPresent(HSpeaker(level), OKClassicString(@"ringer"), sub, level, 1.5);
}

%group ClassicVolume
%hook SBVolumeControl
- (void)_presentVolumeHUDWithVolume:(float)volume {
    if (!hPopups) { %orig; return; }
    NSInteger mode = 0;
    @try { mode = [[self valueForKey:@"_mode"] integerValue]; } @catch (id e) {}
    if (mode == 1) { %orig; return; }   // the ringer's, which shows its own
    HShowVolume(volume, mode == 4);
}
%end
%end

// iOS works out whether to show the popup, and plays the sound or vibration. Only
// what it then puts on screen is replaced.
static int hRingerState = 1;
static float hRingerVolume;
static BOOL hFromButtons;

static void HRingerPopup(BOOL fromSwitch) {
    if (hFromButtons && !fromSwitch) { HShowRinger(hRingerVolume); return; }
    hIsRinger = NO;
    if (hRingerState == 0) HPresent(OKGlyphSilent, nil, nil, -1, 1.5);
    else HPresent(OKGlyphRing, nil, nil, hRingerVolume, 1.5);
}

%group ClassicRinger
%hook SBRingerControl
- (void)activateRingerHUD:(int)state withInitialVolume:(float)volume fromSource:(unsigned long long)source {
    hRingerState = state;
    hRingerVolume = volume >= 0 ? volume : [self volume];   // the switch comes without one
    hFromButtons = source == 1;
    %orig;
}
- (void)setVolume:(float)volume forKeyPress:(BOOL)press {
    %orig;
    if (hPopups && press && hIsRinger && HHUDVisible()) HShowRinger([self volume]);
}
%end
%hook SBRingerHUDViewController
- (void)presentForMuteSwitch:(BOOL)fromSwitch {
    if (hPopups) HRingerPopup(fromSwitch); else %orig;
}
%end
%end

// Phones with a Dynamic Island show the ringer there instead.
%group ClassicRingerIsland
%hook SBRingerAlertElement
- (void)presentForMuteSwitch:(BOOL)fromSwitch {
    if (hPopups) HRingerPopup(fromSwitch); else %orig;
}
%end
%end

#pragma mark - Low Battery

static UIWindow *hAlertWindow;
static OKClassicAlertView *hAlert;
static NSNumber *hPending;   // came while locked: iOS 6 shows it after unlocking

static NSString *HPercent(NSInteger n) { return [NSNumberFormatter localizedStringFromNumber:@(n / 100.0) numberStyle:NSNumberFormatterPercentStyle]; }

static void HCloseAlert(BOOL animated) {
    hPending = nil;
    if (animated) { [hAlert dismiss]; return; }
    hAlertWindow.hidden = YES;
    hAlertWindow = nil;
    hAlert = nil;
}

static void HShowLowBattery(NSInteger level) {
    HCloseAlert(NO);
    UIInterfaceOrientation o = HOrientation();
    CGRect b = UIScreen.mainScreen.bounds;
    CGSize z = UIInterfaceOrientationIsLandscape(o) ? CGSizeMake(b.size.height, b.size.width) : b.size;
    UIWindow *w = HWindow(20);
    OKClassicAlertView *a = [[OKClassicAlertView alloc] initWithFrame:(CGRect){ CGPointZero, z } title:OKClassicString(@"title")
        message:[NSString stringWithFormat:OKClassicString(@"left"), HPercent(level)] button:OKClassicString(@"dismiss")];
    a.transform = CGAffineTransformMakeRotation(HAngle(o));
    a.center = CGPointMake(b.size.width / 2, b.size.height / 2);
    a.statusHeight = UIInterfaceOrientationIsPortrait(o) ? MAX(20, w.safeAreaInsets.top) : 0;
    __weak OKClassicAlertView *mine = a;
    a.onDismiss = ^{ if (mine == hAlert) HCloseAlert(NO); };
    [w addSubview:a];
    hAlertWindow = w;
    hAlert = a;
    w.hidden = NO;
    [a appear];
}

static BOOL HLocked(void) { return [[%c(SBLockScreenManager) sharedInstance] isUILocked]; }

static void HLockChanged(void) {
    if (HLocked()) {
        if (hAlert) HCloseAlert(NO);
    } else if (hPending) {
        NSInteger level = hPending.integerValue;
        HShowLowBattery(level);
    }
}

%group ClassicLowBattery
%hook SBAlertItemsController
- (void)activateAlertItem:(id)item {
    if (!hPopups || ![item isKindOfClass:%c(SBLowPowerAlertItem)]) { %orig; return; }
    NSInteger level = 0;
    @try { level = [[item valueForKey:@"_talkLevel"] integerValue]; } @catch (id e) {}
    if (level < 1 || level > 100) level = [[%c(SBUIController) sharedInstance] batteryCapacityAsPercentage];
    if (HLocked()) { HCloseAlert(NO); hPending = @(level); }
    else HShowLowBattery(level);
}
// iOS takes its alert back when a charger is connected, and before the 10% one.
- (BOOL)deactivateAlertItemsOfClass:(Class)cls {
    if (cls && cls == %c(SBLowPowerAlertItem)) HCloseAlert(YES);
    return %orig;
}
%end
%end

#pragma mark - Charging

static __weak CSMainPageView *hPage;
static __weak CSCombinedListViewController *hList;
static OKClassicBatteryView *hBatteryView;
static UIView *hBlack;
static __weak UIView *hDepth;               // hidden by us
static __weak SBDashBoardLegibilityProvider *hTextColour;

static BOOL HCharging(void) {
    SBUIController *c = [%c(SBUIController) sharedInstance];
    return [c isOnAC] && ![c isConnectedToChargeIncapablePowerSource];
}

static void HUpdateTextColour(void) {
    CSCoverSheetViewController *c = [hTextColour legibilityProviderDelegate];
    if ([c respondsToSelector:@selector(coverSheetLegibilityProviderDidUpdate:)]) [c coverSheetLegibilityProviderDidUpdate:hTextColour];
}

// iOS 6 hides the wallpaper while the battery shows, which leaves black. The wallpaper is
// in a window of its own now, so cover it from the back of the Lock Screen's own views.
static void HUpdateBlack(void) {
    UIView *cover = hBatteryView.superview;
    while (cover && ![cover isKindOfClass:%c(CSCoverSheetView)]) cover = cover.superview;
    // iOS 16 draws the front of a wallpaper with depth again, over the clock.
    UIView *depth = nil;
    @try { depth = [cover valueForKey:@"_wallpaperFloatingLayerContainerView"]; } @catch (id e) {}
    if (depth != hDepth) { hDepth.hidden = NO; hDepth = nil; }
    if ([depth isKindOfClass:UIView.class] && !depth.hidden) { depth.hidden = YES; hDepth = depth; }

    BOOL was = hBlack.superview != nil;
    if (!cover) {
        [hBlack removeFromSuperview];
        if (was) HUpdateTextColour();
        return;
    }
    if (!hBlack) {
        hBlack = [UIView new];
        hBlack.backgroundColor = UIColor.blackColor;
        hBlack.userInteractionEnabled = NO;
        hBlack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    if (!CGRectEqualToRect(hBlack.frame, cover.bounds)) hBlack.frame = cover.bounds;
    // Only once: iOS moves its own background behind it on every layout, and moving this
    // back again would lay out forever.
    if (hBlack.superview != cover) [cover insertSubview:hBlack atIndex:0];
    if (!was) HUpdateTextColour();
}

// Shown as long as the phone charges, but never together with notifications, nor in
// Notification Centre, which is the same screen.
BOOL OKClassicOnLockScreen(void);
static void HPlaceBattery(void) {
    CSMainPageView *page = hPage;
    CGRect b = page.bounds;
    if (!hBattery || !OKClassicOnLockScreen() || !page || b.size.width < 1 || !HCharging() || (hList && [hList hasContent])) { [hBatteryView removeFromSuperview]; return; }
    CGFloat s = OKClassicScale(b.size), k = UIScreen.mainScreen.scale;
    CGSize z = [OKClassicBatteryView sizeForScale:s];
    if (!hBatteryView) hBatteryView = [[OKClassicBatteryView alloc] initWithFrame:(CGRect){ CGPointZero, z }];

    int percent = [[%c(SBUIController) sharedInstance] batteryCapacityAsPercentage];
    // As in iOS 6, the number shows when Battery Percentage is on.
    Boolean set = false, number = CFPreferencesGetAppBooleanValue(CFSTR("SBShowBatteryPercentage"), CFSTR("com.apple.springboard"), &set);
    [hBatteryView setLevel:percent / 100.0f low:percent <= 20 percent:number ? [NSString stringWithFormat:OKClassicString(@"charged"), HPercent(percent)] : nil];

    // Between the clock and whatever is at the bottom: 227 pt, the battery 29 from its top.
    UIEdgeInsets in = hList ? [hList _listViewDefaultContentInsets] : UIEdgeInsetsZero;
    CGFloat gap = hClassicLock ? 8 : 0, top = in.top - gap, bottom = MAX(in.bottom - gap, 96 * s);
    CGFloat y = top + floor((b.size.height - top - bottom - 227 * s) / 2) + 29 * s;
    y = MAX(y, top - 20 * s);   // short screens: its first 32 pt are only glow
    CGRect f = { { floor((b.size.width - z.width) / 2 * k) / k, round(y * k) / k }, z };
    if (!CGRectEqualToRect(hBatteryView.frame, f)) hBatteryView.frame = f;
    if (hBatteryView.superview == page) return;
    // Under the list, so that nothing of iOS's is covered.
    UIView *list = hList.isViewLoaded ? hList.view : nil;
    while (list && list.superview != page) list = list.superview;
    if (list) [page insertSubview:hBatteryView belowSubview:list]; else [page addSubview:hBatteryView];
}
static void HUpdateBattery(void) {
    HPlaceBattery();
    HUpdateBlack();
}
void OKClassicHUDCoverChanged(void) { HUpdateBattery(); }

%group ClassicBattery
%hook CSMainPageView
- (void)layoutSubviews {
    %orig;
    hPage = self;
    HUpdateBattery();
}
%end
// The page can be laid out before it is part of this.
%hook CSCoverSheetView
- (void)layoutSubviews {
    %orig;
    HUpdateBlack();
}
%end
%hook CSCombinedListViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    hList = self;
    HUpdateBattery();
}
- (void)_setListHasContent:(BOOL)content {
    %orig;
    hList = self;
    HUpdateBattery();
}
%end
%hook SBUIController
- (void)updateBatteryState:(id)state {
    %orig;
    HUpdateBattery();
}
%end
// iOS's own charging screen would cover it.
%hook CSCoverSheetViewController
- (void)_transitionChargingViewToVisible:(BOOL)visible showBattery:(BOOL)battery animated:(BOOL)animated {
    if (hBattery && OKClassicOnLockScreen() && visible) return;
    %orig;
}
%end
%end

// A bright wallpaper gives a dark clock and status bar, unreadable on black.
%group ClassicBatteryText
%hook SBDashBoardLegibilityProvider
- (_UILegibilitySettings *)currentLegibilitySettings {
    hTextColour = self;
    if (hBlack.superview) return [%c(_UILegibilitySettings) sharedInstanceForStyle:1];
    return %orig;
}
%end
%end

#pragma mark - Setup

static void HLoadPrefs(void) {
    NSDictionary *p = OKReadPrefs();
    hPopups = OKBool(p, @"classicPopups");
    hWaves = OKBool(p, @"classicWaves");
    hBattery = OKBool(p, @"classicBattery");
    hClassicLock = OKBool(p, @"classicLock");
    if (!hPopups) HCloseAlert(NO);
    HUpdateBattery();
}

// Whether a layer is in one of the popups, for Animation Speed to leave alone.
BOOL OKClassicHUDOwns(CALayer *layer) {
    if ((!hHUDWindow && !hAlertWindow) || !NSThread.isMainThread) return NO;
    UIView *view = (UIView *)layer.delegate;
    if (![view isKindOfClass:UIView.class]) return NO;
    UIWindow *w = view.window;
    return w && (w == hHUDWindow || w == hAlertWindow);
}

static void HPreviewVolume(void) {
    hIsRinger = NO;
    if (!hWaves) { HPresent(OKGlyphSpeaker, nil, nil, 0.5, 1.5); return; }
    static const float levels[] = { 0, 0.25, 0.5, 0.875 };
    HPresent(HSpeaker(0), nil, nil, 0, 1.5);
    for (int i = 1; i < 4; i++) {
        float l = levels[i];
        int next = hShowing + i;   // unless a real popup came in between
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (hShowing + 1 == next) HPresent(HSpeaker(l), nil, nil, l, 1.5);
        });
    }
}

void OKClassicHUDInit(NSMutableDictionary *features) {
    hLog = os_log_create("com.okasi.okasikit", "classichud");
    BOOL volume = HHas(@"SBVolumeControl", _presentVolumeHUDWithVolume:, "vf");
    BOOL ringer = HHas(@"SBRingerControl", activateRingerHUD:withInitialVolume:fromSource:, "vifQ")
        && HHas(@"SBRingerControl", setVolume:forKeyPress:, "vfB")
        && HHas(@"SBRingerControl", volume, "f")
        && HHas(@"SBRingerHUDViewController", presentForMuteSwitch:, "vB");
    BOOL ui = OKHasMethod(hLog, @"SBUIController", @selector(sharedInstance), YES, "@")
        && HHas(@"SBUIController", batteryCapacityAsPercentage, "i");
    BOOL low = ui && HHas(@"SBAlertItemsController", activateAlertItem:, "v@")
        && HHas(@"SBAlertItemsController", deactivateAlertItemsOfClass:, "B#")
        && OKHasMethod(hLog, @"SBLowPowerAlertItem", @selector(setBatteryLevel:), YES, NULL)
        && OKHasMethod(hLog, @"SBLockScreenManager", @selector(sharedInstance), YES, "@")
        && HHas(@"SBLockScreenManager", isUILocked, "B");
    if (volume) %init(ClassicVolume);
    if (ringer) %init(ClassicRinger);
    if (ringer && HHas(@"SBRingerAlertElement", presentForMuteSwitch:, "vB")) %init(ClassicRingerIsland);
    if (low) %init(ClassicLowBattery);
    if (volume) features[@"classicPopups"] = @YES;
    BOOL battery = ui && HHas(@"SBUIController", isOnAC, "B")
        && HHas(@"SBUIController", isConnectedToChargeIncapablePowerSource, "B")
        && HHas(@"SBUIController", updateBatteryState:, "v@")
        && HHas(@"CSMainPageView", layoutSubviews, "v")
        && HHas(@"CSCoverSheetView", layoutSubviews, "v")
        && HHas(@"CSCombinedListViewController", viewWillAppear:, "vB")
        && HHas(@"CSCombinedListViewController", _setListHasContent:, "vB")
        && HHas(@"CSCombinedListViewController", hasContent, "B")
        && HHas(@"CSCombinedListViewController", _listViewDefaultContentInsets, "{")
        && HHas(@"CSCoverSheetViewController", _transitionChargingViewToVisible:showBattery:animated:, "vBBB");
    if (battery) { %init(ClassicBattery); features[@"classicBattery"] = @YES; }
    if (battery && HHas(@"SBDashBoardLegibilityProvider", currentLegibilitySettings, "@")
        && HHas(@"SBDashBoardLegibilityProvider", legibilityProviderDelegate, "@")
        && OKHasMethod(hLog, @"_UILegibilitySettings", @selector(sharedInstanceForStyle:), YES, "@q")) %init(ClassicBatteryText);

    HLoadPrefs();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { HLoadPrefs(); });
    if (low) notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int t) { HLockChanged(); });
    // Preview buttons on the Animations page.
    notify_register_dispatch("com.okasi.okasikit/preview-volume", &token, dispatch_get_main_queue(), ^(int t) { HPreviewVolume(); });
    notify_register_dispatch("com.okasi.okasikit/preview-ringer", &token, dispatch_get_main_queue(), ^(int t) { hIsRinger = NO; HPresent(OKGlyphSilent, nil, nil, -1, 1.5); });
    notify_register_dispatch("com.okasi.okasikit/preview-lowbattery", &token, dispatch_get_main_queue(), ^(int t) { if (!HLocked()) HShowLowBattery(20); });
}
