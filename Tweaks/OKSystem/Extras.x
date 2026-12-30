// OKSystem extras: SpringBoard look-and-feel features. All of these are
// OkasiKit's own implementations, each behind its own setting:
//   animSpeed / animNoFlyIn / animNoJiggle - faster SpringBoard animations
//   tvLock          - old-TV switch-off animation when the screen locks
//   popOutButtons   - iOS 26-style black bulge at the screen edge next to a pressed button
//   keepAliveApps   - chosen apps stay running (foreground) when left or locked
//   bannerTint      - notifications tinted with their app's icon colour
//   ccWifiOff / ccBluetoothOff - Control Center buttons turn the radio fully off
//   skipLockScreen  - waking goes straight to the Home Screen (when unlocked)
//   magsafeAnimation - MagSafe charging ring on any charger
//   autoLowPower    - Low Power Mode while idle or locked, off again when used

#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"

static os_log_t xLog;
static NSDictionary *xPrefs;
static double xSpeed = 1;
static NSSet<NSString *> *xKeep;
static NSSet<NSString *> *xKeepVPN;   // VPN apps, kept running while "Share VPN with Hotspot" is on

// The apps that own this phone's VPN configurations: each VPN configuration stores its app's bundle
// identifier as "PluginType" (NSKeyedArchiver plist, readable by mobile).
extern uint32_t _CFKeyedArchiverUIDGetValue(CFTypeRef uid);
extern CFTypeID _CFKeyedArchiverUIDGetTypeID(void);
static NSSet<NSString *> *XVPNApps(void) {
    NSData *d = [NSData dataWithContentsOfFile:@"/var/preferences/com.apple.networkextension.plist"];
    NSDictionary *root = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    NSArray *objs = [root isKindOfClass:NSDictionary.class] ? root[@"$objects"] : nil;
    if (![objs isKindOfClass:NSArray.class]) return [NSSet set];
    NSMutableSet *apps = [NSMutableSet set];
    CFTypeID uidType = _CFKeyedArchiverUIDGetTypeID();
    id (^deref)(id) = ^id(id v) {   // archive references (UIDs) point into $objects
        if (!v || CFGetTypeID((__bridge CFTypeRef)v) != uidType) return v;
        uint32_t idx = _CFKeyedArchiverUIDGetValue((__bridge CFTypeRef)v);
        return idx < objs.count ? objs[idx] : nil;
    };
    id (^lookup)(NSDictionary *, NSString *) = ^id(NSDictionary *o, NSString *key) {
        id v = o[key];   // a coded object's own key
        NSArray *keys = o[@"NS.keys"], *vals = o[@"NS.objects"];   // or an archived dictionary
        if (!v && [keys isKindOfClass:NSArray.class] && [vals isKindOfClass:NSArray.class] && keys.count == vals.count)
            for (NSUInteger i = 0; i < keys.count; i++)
                if ([deref(keys[i]) isEqual:key]) { v = vals[i]; break; }
        v = deref(v);
        return [v isKindOfClass:NSString.class] && [v length] && ![v hasPrefix:@"com.apple."] && ![v isEqual:@"$null"] ? v : nil;
    };
    for (id o in objs) {
        if (![o isKindOfClass:NSDictionary.class]) continue;
        NSString *app = lookup(o, @"PluginType");   // the VPN's app
        if (app) [apps addObject:app];
        NSString *ext = lookup(o, @"ProviderBundleIdentifier");   // its packet-tunnel extension
        if (ext) {
            id proxy = [NSClassFromString(@"LSPlugInKitProxy") respondsToSelector:@selector(pluginKitProxyForIdentifier:)]
                ? [NSClassFromString(@"LSPlugInKitProxy") performSelector:@selector(pluginKitProxyForIdentifier:) withObject:ext] : nil;
            id bundle = [proxy respondsToSelector:@selector(containingBundle)] ? [proxy performSelector:@selector(containingBundle)] : nil;
            NSString *bid = [bundle respondsToSelector:@selector(bundleIdentifier)] ? [bundle performSelector:@selector(bundleIdentifier)] : nil;
            if (bid.length) [apps addObject:bid];
        }
    }
    return apps;
}

static void XReapplySpeed(void);

static void XLoadPrefs(void) {
    NSDictionary *p = OKReadPrefs();
    double s = [p[@"animSpeed"] respondsToSelector:@selector(doubleValue)] ? [p[@"animSpeed"] doubleValue] : 1;
    id keep = p[@"keepAliveApps"];
    void (^apply)(void) = ^{
        double old = xSpeed;
        xPrefs = p;
        xSpeed = (s >= 0.25 && s <= 10) ? MIN(s, OK_MAX_SPEED) : 1;
        xKeep = [NSSet setWithArray:[keep isKindOfClass:NSArray.class] ? keep : @[]];
        xKeepVPN = OKBool(p, @"hotspotVPN") ? XVPNApps() : [NSSet set];
        if (xSpeed != old) XReapplySpeed();
    };
    // At launch this must be set before SpringBoard creates its settings objects.
    if ([NSThread isMainThread]) apply(); else dispatch_async(dispatch_get_main_queue(), apply);
}
#define XB(k) OKBool(xPrefs, k)

static UIWindowScene *XScene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState != UISceneActivationStateUnattached) return (UIWindowScene *)s;
    return nil;
}

// A window above everything SpringBoard shows (including the Lock Screen),
// in fixed portrait coordinates, that never takes touches.
static UIWindow *XOverlayWindow(CGFloat levelOffset) {
    UIWindowScene *scene = XScene();
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.frame = UIScreen.mainScreen.bounds;
    w.windowLevel = UIWindowLevelAlert + levelOffset;
    w.userInteractionEnabled = NO;
    w.backgroundColor = UIColor.clearColor;
    if ([w respondsToSelector:@selector(_setSecure:)]) ((void (*)(id, SEL, BOOL))objc_msgSend)(w, @selector(_setSecure:), YES);
    return w;
}

#pragma mark - Animation speed

// SpringBoard reads its animation settings objects' stored values directly
// (home-screen launches and closes are driven frame by frame from them), so
// the values themselves are scaled: each setter keeps the original value and
// stores the sped-up one. Changing the speed re-runs the setters on every
// settings object seen so far, so it applies without a respring.
static NSHashTable *xTuned;
static const void *kXBase = &kXBase;

static void XRemember(id obj, NSString *key, double value) {
    NSMutableDictionary *base = objc_getAssociatedObject(obj, kXBase);
    if (!base) { base = [NSMutableDictionary dictionary]; objc_setAssociatedObject(obj, kXBase, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    base[key] = @(value);
    if (!xTuned) xTuned = [NSHashTable weakObjectsHashTable];
    [xTuned addObject:obj];
}

static void XReapplySpeed(void) {
    for (id obj in xTuned.allObjects) {
        NSDictionary *base = [objc_getAssociatedObject(obj, kXBase) copy];
        for (NSString *key in base) {
            SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:", [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]]);
            if ([obj respondsToSelector:setter]) ((void (*)(id, SEL, double))objc_msgSend)(obj, setter, [base[key] doubleValue]);
        }
    }
}

BOOL OKClassicHUDOwns(CALayer *layer);   // ClassicHUD.x
BOOL OKClassicMotionActive(void);         // ClassicMotion.x
static BOOL xTVBusy;   // the TV lock animation is playing

// Lock Screen <-> Home Screen: the cover sheet slides on a display-link spring
// (tension = stiffness, friction = damping), scaled like the springs below.
%group SpeedCoverSheet
%hook CSCoverSheetTransitionsSettings
- (void)setTension:(double)k { XRemember(self, @"tension", k); %orig(k * xSpeed * xSpeed); }
- (void)setFriction:(double)c { XRemember(self, @"friction", c); %orig(c * xSpeed); }
- (void)setInPlaceTension:(double)k { XRemember(self, @"inPlaceTension", k); %orig(k * xSpeed * xSpeed); }
- (void)setInPlaceFriction:(double)c { XRemember(self, @"inPlaceFriction", c); %orig(c * xSpeed); }
%end
%end

// Icons, page dots and wallpaper that shift when the iPhone is tilted. iOS stops
// them this way itself in Low Power Mode; each reason counts once, however often
// it's given, and the motion sensor rests while there is any.
static BOOL xCanStill;
static void XRecenter(UIView *v) {
    // Taking an effect off undoes its shift; it comes back paused, for when the setting is turned off.
    for (UIMotionEffect *e in v.motionEffects.copy) { [v removeMotionEffect:e]; [v addMotionEffect:e]; }
    for (UIView *s in v.subviews) XRecenter(s);
}
static void XApplyStill(void) {
    static BOOL still;
    BOOL want = xCanStill && XB(@"animNoTilt");
    if (want == still) return;
    still = want;
    SEL sel = want ? @selector(_beginSuspendingMotionEffectsForReason:) : @selector(_endSuspendingMotionEffectsForReason:);
    ((void (*)(id, SEL, id))objc_msgSend)(UIView.class, sel, @"com.okasi.okasikit");
    if (!want) return;
    // The pause leaves everything where the last tilt put it.
    for (UIWindow *w in ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, @selector(allWindowsIncludingInternalWindows:onlyVisibleWindows:), YES, NO)) XRecenter(w);
}

// Unlocking: the Home Screen icons zoom in on the fly-in spring.
%group SpeedFlyIn
%hook CSCoverSheetFlyInSettings
- (void)setIconsFlyInTension:(double)k { XRemember(self, @"iconsFlyInTension", k); %orig(k * xSpeed * xSpeed); }
- (void)setIconsFlyInFriction:(double)c { XRemember(self, @"iconsFlyInFriction", c); %orig(c * xSpeed); }
- (void)setIconsFlyInInteractiveResponseMin:(double)r { XRemember(self, @"iconsFlyInInteractiveResponseMin", r); %orig(r / xSpeed); }
- (void)setIconsFlyInInteractiveResponseMax:(double)r { XRemember(self, @"iconsFlyInInteractiveResponseMax", r); %orig(r / xSpeed); }
%end
%end
%group Speed
%hook SBFFluidBehaviorSettings
// The spring's response is its period: shorter is faster.
- (void)setResponse:(double)r { XRemember(self, @"response", r); %orig(r / xSpeed); }
%end
%hook SBFAnimationSettings
// Springs: k·s² runs s times faster; c·s keeps the same bounce. Curves: duration / s.
- (void)setStiffness:(double)k { XRemember(self, @"stiffness", k); %orig(k * xSpeed * xSpeed); }
- (void)setDamping:(double)c { XRemember(self, @"damping", c); %orig(c * xSpeed); }
- (void)setDuration:(double)d { XRemember(self, @"duration", d); %orig(d / xSpeed); }
%end
// Fixed-length fades and transitions SpringBoard creates directly (springs are
// already covered above, and repeating animations such as spinners are left alone).
// The TV lock animation and the iOS 6 popups keep their own timing.
%hook CALayer
- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key {
    if (xSpeed != 1 && !xTVBusy && anim && ![anim isKindOfClass:CASpringAnimation.class]
        && ([anim isKindOfClass:CABasicAnimation.class] || [anim isKindOfClass:CAKeyframeAnimation.class] || [anim isKindOfClass:CATransition.class])
        && anim.duration > 0.05 && anim.duration < 1.5 && anim.repeatCount == 0 && anim.repeatDuration == 0 && !anim.autoreverses && !OKClassicHUDOwns(self)) {
        CAAnimation *fast = [anim copy];
        fast.speed = anim.speed * xSpeed;
        %orig(fast, key);
        return;
    }
    %orig;
}
%end
%end

%group FlyIn
%hook CSCoverSheetTransitionSettings
- (BOOL)iconsFlyIn { return XB(@"animNoFlyIn") || OKClassicMotionActive() ? NO : %orig; }   // the iOS 6 animations have their own
%end
%end

%group Jiggle
%hook SBIconView
- (void)setEditingAnimationStrength:(double)strength { %orig(XB(@"animNoJiggle") ? 0 : strength); }
%end
%end

#pragma mark - TV lock

@interface SBBacklightController : NSObject
+ (instancetype)sharedInstanceIfExists;
- (BOOL)screenIsOn;
@end

@interface SBSleepWakeHardwareButtonInteraction : NSObject
- (void)_playLockSound;
@end

extern UIImage *_UICreateScreenUIImage(void) NS_RETURNS_RETAINED;
static UIWindow *xTVWindow;
static BOOL xTVCanSound;

static BOOL XTVShouldPlay(void) {
    if (!XB(@"tvLock") || xTVBusy || UIAccessibilityIsReduceMotionEnabled()) return NO;
    SBBacklightController *bc = [%c(SBBacklightController) sharedInstanceIfExists];
    return bc ? [bc screenIsOn] : YES;
}

// Squash the current screen into a glowing line, then a dot, then darkness,
// and call `then` (which turns the screen off) at the end.
static void XTVPlay(void (^then)(void)) {
    xTVBusy = YES;
    UIImage *shot = _UICreateScreenUIImage();
    UIWindow *w = XOverlayWindow(60);
    w.backgroundColor = UIColor.blackColor;
    UIImageView *screen = [[UIImageView alloc] initWithFrame:w.bounds];
    screen.image = shot;
    screen.contentMode = UIViewContentModeScaleToFill;
    screen.layer.shadowColor = UIColor.whiteColor.CGColor;
    screen.layer.shadowRadius = 6;
    screen.layer.shadowOffset = CGSizeZero;
    screen.layer.shadowOpacity = 0;
    UIView *flash = [[UIView alloc] initWithFrame:screen.bounds];
    flash.backgroundColor = [UIColor colorWithWhite:1 alpha:1];
    flash.alpha = 0;
    flash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [screen addSubview:flash];
    [w addSubview:screen];
    w.hidden = NO;
    xTVWindow = w;

    CGFloat H = w.bounds.size.height, W = w.bounds.size.width;
    void (^finish)(void) = ^{
        if (then) then();
        // A preview (no `then`) fades back to the screen; a real lock just goes dark.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((then ? 0.7 : 0.35) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:then ? 0 : 0.35 animations:^{ xTVWindow.alpha = 0; } completion:^(BOOL f) {
                xTVWindow.hidden = YES;
                xTVWindow = nil;
                xTVBusy = NO;
            }];
        });
    };
    [UIView animateWithDuration:0.13 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        screen.transform = CGAffineTransformMakeScale(1.0, 3.0 / H);
        flash.alpha = 0.9;
        screen.layer.shadowOpacity = 1;
    } completion:^(BOOL a) {
        [UIView animateWithDuration:0.12 delay:0.03 options:UIViewAnimationOptionCurveEaseIn animations:^{
            screen.transform = CGAffineTransformMakeScale(4.0 / W, 4.0 / H);
        } completion:^(BOOL b) {
            [UIView animateWithDuration:0.24 delay:0.02 options:UIViewAnimationOptionCurveEaseOut animations:^{
                screen.alpha = 0;
            } completion:^(BOOL c) { finish(); }];
        }];
    }];
}

#pragma mark Clock icon

// iOS moves the Clock icon's seconds hand ten times a second, and each time backboardd draws the whole screen
// again: 12.5% of a core on that page, 7% with one move a second.
static void XAfter(double s, dispatch_block_t b);
@interface SBHClockApplicationIconImageView : UIView
+ (NSDate *)effectiveDate;
@end
// The display link behind it runs ten times a second too, for as long as the icon shows. After each move it rests
// until the next whole second.
%group ClockTick
%hook SBHClockApplicationIconImageView
+ (void)_timerFired:(CADisplayLink *)link {
    %orig;
    if (!XB(@"clockTick") || ![link isKindOfClass:CADisplayLink.class] || link.paused) return;
    double now = [[self effectiveDate] timeIntervalSinceReferenceDate];
    link.paused = YES;
    __weak CADisplayLink *weak = link;   // iOS lets go of it when the icon is no longer to be seen
    XAfter(1.01 - (now - floor(now)), ^{ weak.paused = NO; });
}
- (void)_timerFiredWithComponents:(NSDateComponents *)c flags:(NSUInteger)flags {
    static const void *kLast = &kLast;
    if (XB(@"clockTick")) {
        NSNumber *last = objc_getAssociatedObject(self, kLast), *now = @(c.second);
        if (!(flags & (NSCalendarUnitMinute | NSCalendarUnitHour)) && [last isEqual:now]) return;
        objc_setAssociatedObject(self, kLast, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
}
%end
%end

// Charging chime: SpringBoard plays it from here when a power source connects.
%group ChargeSound
%hook SBUIController
- (void)playChargingChimeIfAppropriate {
    if (XB(@"chargeSound")) %orig;
}
%end
%end

// MagSafe charging animation: the iPhone 12-style ring (bolt, battery ring
// and splash) instead of the classic big battery when power connects. iOS
// draws the ring when it believes a MagSafe charger is attached and the
// Lock Screen's wireless charging animation is set to the ring (type 1), so
// both are reported that way for the chargers the setting covers.
@interface CSBatteryChargingRingView : UIView
- (void)ok_sizeBolt;
@end
@interface CSPowerChangeObserver : NSObject
- (BOOL)isConnectedToPower;
- (BOOL)isConnectedToQiPower;
- (void)setIsConnectedToWirelessInternalCharger:(BOOL)connected;
@end
static double XRingScale(void) { return MIN(1.0, MIN(UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height) / 375.0); }
static long XMagSafeMode(void) { return OKInt(xPrefs, @"magsafeAnimation"); }   // 0 off, 1 Qi only, 2 every charger

%group MagSafe
%hook CSPowerChangeObserver
- (void)update {
    %orig;
    long m = XMagSafeMode();
    if ([self isConnectedToPower] && (m == 2 || (m == 1 && [self isConnectedToQiPower])))
        [self setIsConnectedToWirelessInternalCharger:YES];
}
%end
%hook CSLockScreenChargingSettings
- (long long)wirelessChargingAnimationType {
    return XMagSafeMode() ? 1 : %orig;
}
%end
// Apple only sizes the ring for MagSafe iPhones' screens; elsewhere it comes
// out as 0 and nothing is drawn. Fall back to iPhone 12 mini-like proportions.
%hook CSMagSafeRingConfiguration
- (double)ringDiameter { double v = %orig; return v > 0 ? v : XRingScale() * 300; }
- (double)lineWidth { double v = %orig; return v > 0 ? v : XRingScale() * 24; }
- (double)splashRingDiameter { double v = %orig; return v > 0 ? v : XRingScale() * 700; }
%end
%hook CSMagSafeAccessoryConfiguration
- (double)staticViewRingDiameter { double v = %orig; return v > 0 ? v : XRingScale() * 700; }
%end
// The bolt in the middle of the ring is sized the same way.
%hook CSBatteryChargingRingView
%new
- (void)ok_sizeBolt {
    CALayer *bolt = nil;
    @try { bolt = [self valueForKey:@"_chargingBoltGlyph"]; } @catch (id e) {}
    if (![bolt isKindOfClass:CALayer.class] || bolt.bounds.size.width > 0) return;
    CGPoint center = bolt.position;
    bolt.bounds = CGRectMake(0, 0, XRingScale() * 84, XRingScale() * 124);
    bolt.position = center;
}
- (void)_createBoltViewsIfNeeded { %orig; [self ok_sizeBolt]; }
- (void)layoutSubviews { %orig; [self ok_sizeBolt]; }
%end
%end

// Skip Lock Screen: when the screen turns on with the Lock Screen up, unlock
// straight away, but only while the phone counts as unlocked: no passcode,
// or still inside the "Require Passcode" grace period. Otherwise the passcode
// or Touch ID is still needed, as usual.
@interface SBFUserAuthenticationController : NSObject
- (BOOL)isAuthenticated;
@end
@interface SBLockScreenManager : NSObject
- (BOOL)isUILocked;
- (BOOL)unlockUIFromSource:(int)source withOptions:(id)options;
@end

%group SkipLock
%hook SBLockScreenManager
- (void)backlightController:(id)controller didTransitionToBacklightState:(long long)state source:(long long)source {
    %orig;
    if (state != 1 || !XB(@"skipLockScreen") || !self.isUILocked) return;   // 1 = screen fully on
    SBFUserAuthenticationController *auth = nil;
    @try { auth = [self valueForKey:@"_userAuthController"]; } @catch (id e) {}
    if (![auth respondsToSelector:@selector(isAuthenticated)] || !auth.isAuthenticated) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isUILocked) [self unlockUIFromSource:17 withOptions:nil];   // 17: the Home button
    });
}
%end
%end

%group TVLock
%hook SBSleepWakeHardwareButtonInteraction
- (void)_performSleep {
    if (!XTVShouldPlay()) { %orig; return; }
    // iOS plays the lock sound from here, so it would come after the animation, half a second
    // late. It plays once per press: %orig finds it done.
    if (xTVCanSound) [self _playLockSound];
    XTVPlay(^{ %orig; });
}
%end
%hook SBIdleTimerPolicyAggregator
- (void)idleTimerDidExpire:(id)timer {
    if (!XTVShouldPlay()) { %orig; return; }
    XTVPlay(^{ %orig; });
}
%end
%end

#pragma mark - Button pop-outs

typedef NS_ENUM(NSInteger, XButton) { XButtonVolumeUp, XButtonVolumeDown, XButtonSide, XButtonRinger };

@interface UIPressesEvent (OK)
- (UIPress *)_triggeringPhysicalButton;
- (UIPress *)_lastPreparedPress;
@end

static UIWindow *xPopWindow;
static NSMutableDictionary<NSNumber *, CAShapeLayer *> *xBulges;

// Where each button sits along the edge, in points from the top of the
// display in portrait (centre, length).
//
// 4.7" phones (iPhone 6/6s/7/8/SE 2/SE 3) come from Apple's dimensional
// drawing (iPhone SE 2nd/3rd generation, same body as iPhone 8): button
// centres in mm from the top of the phone, the active area starting 17.19 mm
// down and 104.05 mm tall (= 667 pt).
static CGFloat XMM(CGFloat mmFromTop) { return (mmFromTop - 17.19) * 667.0 / 104.05; }

static BOOL XButtonGeometry(XButton b, CGFloat *center, CGFloat *length, BOOL *rightEdge) {
    CGSize s = UIScreen.mainScreen.bounds.size;
    CGFloat H = MAX(s.width, s.height);
    *rightEdge = b == XButtonSide;
    if (fabs(H - 667) < 1) {
        //                              vol +             vol -             side              ring/silent
        static const CGFloat c[4]   = { 34.56,            47.17,            34.64,            20.37 };
        static const CGFloat len[4] = { 10.62,            10.62,            10.62,            5.61 };
        *center = XMM(c[b]);
        *length = len[b] * 667.0 / 104.05;
    } else {
        // Other sizes: estimated as fractions of the screen height.
        BOOL homeButton = H <= 736;   // 5.5" phones; X-style phones are taller
        static const CGFloat home[4][2]    = { {0.210, 0.088}, {0.335, 0.088}, {0.210, 0.100}, {0.070, 0.050} };
        static const CGFloat notched[4][2] = { {0.290, 0.075}, {0.392, 0.075}, {0.318, 0.125}, {0.180, 0.045} };
        const CGFloat (*t)[2] = homeButton ? home : notched;
        *center = t[b][0] * H;
        *length = t[b][1] * H;
    }
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

// The iOS 26 look: a black bulge grows out of the screen edge where the
// button is, as if the button pushed the edge in. Its sides are S-curves that
// leave the edge tangentially, so it reads as part of the bezel rather than a
// separate pill. Depth 0 lies flat on the edge, so the same path shape
// animates smoothly between rest and pressed.
static CGPathRef XBulgePath(CGFloat c, CGFloat len, CGFloat depth, BOOL right, CGFloat W) {
    CGFloat f = depth * 2.2;                  // how far the fillets run along the edge
    CGFloat k = f * 0.55;                     // control-point reach for vertical tangents
    CGFloat top = c - len / 2, bot = c + len / 2;
    CGPoint (^P)(CGFloat, CGFloat) = ^CGPoint(CGFloat x, CGFloat y) { return CGPointMake(right ? W - x : x, y); };
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:P(-4, top - f)];
    [p addLineToPoint:P(0, top - f)];
    [p addCurveToPoint:P(depth, top) controlPoint1:P(0, top - f + k) controlPoint2:P(depth, top - k)];
    [p addLineToPoint:P(depth, bot)];
    [p addCurveToPoint:P(0, bot + f) controlPoint1:P(depth, bot + k) controlPoint2:P(0, bot + f - k)];
    [p addLineToPoint:P(-4, bot + f)];
    [p closePath];
    return p.CGPath;
}

static void XPop(XButton b, BOOL down) {
    CGFloat c, len; BOOL right;
    if (!XButtonGeometry(b, &c, &len, &right)) return;
    if (!xPopWindow) {
        xPopWindow = XOverlayWindow(40);
        // Above everything SpringBoard shows (banners, Control Center, the
        // volume HUD, alerts), so a bulge is never drawn underneath.
        xPopWindow.windowLevel = 10000000;
        xBulges = [NSMutableDictionary dictionary];
    }
    xPopWindow.hidden = NO;
    CGFloat W = xPopWindow.bounds.size.width;
    CAShapeLayer *shape = xBulges[@(b)];
    if (!shape) {
        shape = [CAShapeLayer layer];
        shape.frame = xPopWindow.bounds;
        shape.fillColor = UIColor.blackColor.CGColor;
        shape.path = XBulgePath(c, len, 0, right, W);
        [xPopWindow.layer addSublayer:shape];
        xBulges[@(b)] = shape;
    }
    // Pressed: pushes in and stretches a little; released: springs back flat.
    CGPathRef to = down ? XBulgePath(c, len * 1.06, 7.5, right, W) : XBulgePath(c, len, 0, right, W);
    CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"path"];
    a.fromValue = (__bridge id)(((CAShapeLayer *)shape.presentationLayer).path ?: shape.path);
    a.toValue = (__bridge id)to;
    a.mass = 1;
    a.stiffness = down ? 520 : 340;
    a.damping = down ? 19 : 22;
    a.duration = a.settlingDuration;
    shape.path = to;
    [shape addAnimation:a forKey:@"bulge"];
}

// Every source SpringBoard offers reports into one state machine per button.
// The sources overlap on purpose (which ones fire depends on iOS version and
// on what's on screen), so a duplicate down or up is simply ignored:
//   volume: SBVolumeHardwareButton's per-press logging calls (down and up),
//           its press recognisers, and SpringBoard's physical-button events
//   side:   SBLockHardwareButton's per-press logging call (down and up), its
//           button-down recogniser, and its isButtonDown state
// A bulge stays out while its button is held and at least briefly for a quick
// click. A watchdog lets the side bulge go once the button reports it's up,
// even if no release event arrived, and caps a volume hold that never
// reported its release.
static BOOL xDown[4];
static CFAbsoluteTime xDownAt[4];
static NSTimer *xWatch[4];
static __weak id xLockButton;
static const CFTimeInterval kXMinOut = 0.15;

static void XRelease(XButton b) {
    [xWatch[b] invalidate];
    xWatch[b] = nil;
    XPop(b, NO);
}

static BOOL XLockReallyDown(void) {
    id lb = xLockButton;
    return lb && [lb respondsToSelector:@selector(isButtonDown)] && ((BOOL (*)(id, SEL))objc_msgSend)(lb, @selector(isButtonDown));
}

static void XButtonState(XButton b, BOOL down) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ XButtonState(b, down); }); return; }
    if (!XB(@"popOutButtons")) {
        if (xDown[b]) { xDown[b] = NO; XRelease(b); }
        return;
    }
    if (down == xDown[b]) return;
    xDown[b] = down;
    if (down) {
        xDownAt[b] = CFAbsoluteTimeGetCurrent();
        XPop(b, YES);
        [xWatch[b] invalidate];
        CFAbsoluteTime t0 = xDownAt[b];
        __block BOOL sawDown = b == XButtonSide && XLockReallyDown();
        __block int upTicks = 0;
        xWatch[b] = [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) {
            CFAbsoluteTime age = CFAbsoluteTimeGetCurrent() - t0;
            BOOL stale = NO;
            if (b == XButtonSide) {
                // Trust the button's own state only once it has shown "down"
                // for this press; then 3 "up" readings in a row (150 ms) end it.
                BOOL now = XLockReallyDown();
                if (now) { sawDown = YES; upTicks = 0; }
                else if (sawDown) upTicks++;
                stale = (sawDown && upTicks >= 3) || (!sawDown && age > 10);
            } else {
                stale = age > 30;   // a volume release that never arrived
            }
            if (age > 120 || stale) { xDown[b] = NO; XRelease(b); }
        }];
        return;
    }
    // Up: let a quick click still show the bulge briefly.
    CFTimeInterval held = CFAbsoluteTimeGetCurrent() - xDownAt[b];
    [xWatch[b] invalidate];
    xWatch[b] = nil;
    if (held >= kXMinOut) { XPop(b, NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kXMinOut - held) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!xDown[b]) XPop(b, NO);
    });
}

static void XReleaseAll(void) {
    for (XButton b = XButtonVolumeUp; b <= XButtonRinger; b++) if (xDown[b]) { xDown[b] = NO; XRelease(b); }
}

static void XPopTap(XButton b) {
    if (!XB(@"popOutButtons")) return;
    XPop(b, YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ XPop(b, NO); });
}

// A recogniser's state as down (began/changed) or up (ended/cancelled/failed).
static int XRecognizerDown(id g) {
    if (![g respondsToSelector:@selector(state)]) return -1;
    long st = ((long (*)(id, SEL))objc_msgSend)(g, @selector(state));
    if (st == 1 || st == 2) return 1;
    if (st >= 3) return 0;
    return -1;
}

%group PopOut
%hook SpringBoard
- (BOOL)_handlePhysicalButtonEvent:(UIPressesEvent *)event {
    UIPress *p = nil;
    if ([event respondsToSelector:@selector(_lastPreparedPress)]) p = [event _lastPreparedPress];            // iOS 17+
    if (!p && [event respondsToSelector:@selector(_triggeringPhysicalButton)]) p = [event _triggeringPhysicalButton];
    if (p.type == 102 || p.type == 103) {
        XButton b = p.type == 102 ? XButtonVolumeUp : XButtonVolumeDown;
        if (p.phase == UIPressPhaseBegan) XButtonState(b, YES);
        else if (p.phase == UIPressPhaseEnded || p.phase == UIPressPhaseCancelled) XButtonState(b, NO);
    }
    return %orig;
}
%end
%hook SBLockHardwareButton
- (void)buttonDown:(id)g {
    xLockButton = self;
    %orig;
    int d = XRecognizerDown(g);
    if (d >= 0) XButtonState(XButtonSide, d);
}
%end
%end

%group PopOutLockLog
%hook SBLockHardwareButton
- (void)_reportAggdLoggingForButtonEventIsDownEvent:(BOOL)down {
    xLockButton = self;
    %orig;
    XButtonState(XButtonSide, down);
}
%end
%end

%group PopOutVolumeLog
%hook SBVolumeHardwareButton
- (void)_aggdLogVolumeIncreaseButtonDown:(BOOL)down { %orig; XButtonState(XButtonVolumeUp, down); }
- (void)_aggdLogVolumeDecreaseButtonDown:(BOOL)down { %orig; XButtonState(XButtonVolumeDown, down); }
%end
%end

%group PopOutVolumePress
%hook SBVolumeHardwareButton
- (void)volumeIncreasePress:(id)g { %orig; int d = XRecognizerDown(g); if (d >= 0) XButtonState(XButtonVolumeUp, d); }
- (void)volumeDecreasePress:(id)g { %orig; int d = XRecognizerDown(g); if (d >= 0) XButtonState(XButtonVolumeDown, d); }
%end
%end

%group PopOutRinger16
%hook SpringBoard
- (void)_ringerChanged:(void *)event {
    %orig;
    XPopTap(XButtonRinger);
}
%end
%end

%group PopOutRinger18
%hook SpringBoard
- (void)_handleRingerSwitchEvent:(void *)event {
    %orig;
    XPopTap(XButtonRinger);
}
%end
%end

#pragma mark - Keep Running

@interface FBProcess : NSObject
@property (readonly) NSString *bundleIdentifier;
@end
@interface FBScene : NSObject
- (FBProcess *)clientProcess;
- (id)settings;
@end
@interface SBSApplicationShortcutIcon : NSObject @end
@interface SBSApplicationShortcutSystemIcon : SBSApplicationShortcutIcon
- (instancetype)initWithSystemImageName:(NSString *)name;
@end
@interface SBSApplicationShortcutItem : NSObject
@property (copy) NSString *type;
@property (copy) NSString *localizedTitle;
@property (copy) NSString *localizedSubtitle;
@property (copy) SBSApplicationShortcutIcon *icon;
@property (copy) NSString *bundleIdentifierToLaunch;
@end
@interface SBIconView : UIView
- (NSString *)applicationBundleIdentifierForShortcuts;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSString *applicationType;
@end

#define XKEEP_SHORTCUT @"com.okasi.okasikit.keeprunning"

// "Keep Apps Running" defaults to on (as in its Settings page) until the user turns it off.
static BOOL XKeepOn(void) { id v = xPrefs[@"keepAliveEnabled"]; return v ? [v boolValue] : YES; }

static BOOL XIsForeground(id settings) {
    return [settings respondsToSelector:@selector(isForeground)] && ((BOOL (*)(id, SEL))objc_msgSend)(settings, @selector(isForeground));
}

// FrontBoard backgrounds a scene by sending it new settings with no transition
// context. For kept apps, drop that one update: the scene stays foreground,
// so RunningBoard keeps the app running instead of suspending it.
static BOOL XKeepBlocks(FBScene *scene, id settings, id ctx) {
    if (ctx || (!xKeep.count && !xKeepVPN.count)) return NO;
    NSString *bid = scene.clientProcess.bundleIdentifier;
    if (!bid) return NO;
    BOOL kept = (XKeepOn() && [xKeep containsObject:bid]) || [xKeepVPN containsObject:bid];
    if (!kept) return NO;
    return !XIsForeground(settings) && XIsForeground(scene.settings);
}

static void XSetKept(NSString *bid, BOOL keep) {
    NSMutableArray *apps = [([xPrefs[@"keepAliveApps"] isKindOfClass:NSArray.class] ? xPrefs[@"keepAliveApps"] : @[]) mutableCopy];
    [apps removeObject:bid];
    if (keep) [apps addObject:bid];
    OKWriteSetting(@"keepAliveApps", apps);
    if (keep && !XKeepOn()) OKWriteSetting(@"keepAliveEnabled", @YES);
    notify_post(OK_NOTIFY_APPLY);
}

%group KeepAlive
%hook FBScene
- (void)updateSettings:(id)settings withTransitionContext:(id)ctx completion:(id)completion {
    if (XKeepBlocks(self, settings, ctx)) return;
    %orig;
}
- (void)updateSettings:(id)settings withTransitionContext:(id)ctx {
    if (XKeepBlocks(self, settings, ctx)) return;
    %orig;
}
%end
%end

%group KeepAliveMenu
%hook SBIconView
- (NSArray *)applicationShortcutItems {
    NSArray *items = %orig;
    NSString *bid = [self applicationBundleIdentifierForShortcuts];
    if (!XKeepOn() || !bid.length) return items;
    LSApplicationProxy *p = [%c(LSApplicationProxy) applicationProxyForIdentifier:bid];
    if (![p.applicationType isEqualToString:@"User"]) return items;
    BOOL kept = [xKeep containsObject:bid];
    SBSApplicationShortcutItem *item = [[%c(SBSApplicationShortcutItem) alloc] init];
    item.type = XKEEP_SHORTCUT;
    item.localizedTitle = kept ? @"Stop Keeping Running" : @"Keep Running";
    item.localizedSubtitle = kept ? @"Runs while closed or locked" : nil;
    item.bundleIdentifierToLaunch = bid;
    if ([%c(SBSApplicationShortcutSystemIcon) instancesRespondToSelector:@selector(initWithSystemImageName:)])
        item.icon = [[%c(SBSApplicationShortcutSystemIcon) alloc] initWithSystemImageName:kept ? @"infinity.circle.fill" : @"infinity"];
    return [(items ?: @[]) arrayByAddingObject:item];
}
+ (void)activateShortcut:(SBSApplicationShortcutItem *)item withBundleIdentifier:(NSString *)bid forIconView:(SBIconView *)iconView {
    if ([item.type isEqualToString:XKEEP_SHORTCUT]) {
        XSetKept(bid, ![xKeep containsObject:bid]);
        return;
    }
    %orig;
}
%end
%end

#pragma mark - Notification tint

@interface NCNotificationShortLookView : UIView
- (UIView *)backgroundMaterialView;
- (UIImage *)prominentIcon;          // iOS 15-17
- (UIImage *)subordinateIcon;
- (id)badgedIconDescription;         // iOS 18: describes the icon instead of holding it
@end
@interface UIImage (OKIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format scale:(CGFloat)scale;
@end

static const void *kXIconColor = &kXIconColor;
#define XTINT_TAG 0x0C0105

// The icon's most prominent colour: the heaviest hue among saturated,
// reasonably bright pixels, or its average colour for monochrome icons.
static UIColor *XIconColor(UIImage *icon) {
    if (!icon.CGImage) return nil;
    UIColor *cached = objc_getAssociatedObject(icon, kXIconColor);
    if (cached) return cached;
    enum { N = 20 };
    uint8_t px[N * N * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), icon.CGImage);
    CGContextRelease(ctx);
    double bins[12][4] = {{0}};   // weight, r, g, b
    double avg[4] = {0};
    for (int i = 0; i < N * N; i++) {
        double a = px[i * 4 + 3] / 255.0;
        if (a < 0.5) continue;
        double r = px[i * 4] / 255.0 / a, g = px[i * 4 + 1] / 255.0 / a, b = px[i * 4 + 2] / 255.0 / a;
        avg[0] += 1; avg[1] += r; avg[2] += g; avg[3] += b;
        double mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b)), d = mx - mn;
        double sat = mx > 0 ? d / mx : 0;
        if (sat < 0.25 || mx < 0.25) continue;
        double h = d == 0 ? 0 : mx == r ? fmod((g - b) / d, 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
        if (h < 0) h += 6;
        int bin = (int)(h * 2) % 12;
        double w = sat * mx;
        bins[bin][0] += w; bins[bin][1] += r * w; bins[bin][2] += g * w; bins[bin][3] += b * w;
    }
    int best = 0;
    for (int i = 1; i < 12; i++) if (bins[i][0] > bins[best][0]) best = i;
    UIColor *c;
    if (bins[best][0] > 6) {
        double w = bins[best][0];
        c = [UIColor colorWithRed:bins[best][1] / w green:bins[best][2] / w blue:bins[best][3] / w alpha:1];
    } else if (avg[0] > 0) {
        c = [UIColor colorWithRed:avg[1] / avg[0] green:avg[2] / avg[0] blue:avg[3] / avg[0] alpha:1];
    } else {
        return nil;
    }
    objc_setAssociatedObject(icon, kXIconColor, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return c;
}

static NSCache *xColorByApp;

static UIColor *XNotificationColor(NCNotificationShortLookView *v) {
    if ([v respondsToSelector:@selector(prominentIcon)]) {
        UIColor *c = XIconColor([v prominentIcon] ?: [v subordinateIcon]);
        if (c) return c;
    }
    // iOS 18: take the app's Home Screen icon by bundle identifier.
    id desc = [v respondsToSelector:@selector(badgedIconDescription)] ? [v badgedIconDescription] : nil;
    NSString *bid = [desc respondsToSelector:@selector(bundleIdentifier)] ? [desc performSelector:@selector(bundleIdentifier)] : nil;
    if (![bid isKindOfClass:NSString.class] || !bid.length) return nil;
    if (!xColorByApp) xColorByApp = [NSCache new];
    UIColor *c = [xColorByApp objectForKey:bid];
    if (!c && [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        c = XIconColor([UIImage _applicationIconImageForBundleIdentifier:bid format:2 scale:UIScreen.mainScreen.scale]);
        if (c) [xColorByApp setObject:c forKey:bid];
    }
    return c;
}

static void XTintNotification(NCNotificationShortLookView *v) {
    UIView *mat = [v backgroundMaterialView];
    UIView *host = mat.superview;
    UIView *tint = [host viewWithTag:XTINT_TAG];
    UIColor *c = XB(@"bannerTint") ? XNotificationColor(v) : nil;
    if (!c || !host) { [tint removeFromSuperview]; return; }
    if (!tint) {
        tint = [UIView new];
        tint.tag = XTINT_TAG;
        tint.userInteractionEnabled = NO;
        tint.layer.cornerCurve = kCACornerCurveContinuous;
        [host insertSubview:tint aboveSubview:mat];
    }
    double strength = [xPrefs[@"bannerTintStrength"] respondsToSelector:@selector(doubleValue)] ? [xPrefs[@"bannerTintStrength"] doubleValue] : 0.35;
    tint.frame = mat.frame;
    tint.layer.cornerRadius = mat.layer.cornerRadius > 0 ? mat.layer.cornerRadius : 23.5;
    tint.backgroundColor = [c colorWithAlphaComponent:fmin(fmax(strength, 0.05), 0.9)];
    tint.layer.borderWidth = XB(@"bannerBorder") ? 1.5 : 0;
    tint.layer.borderColor = [c colorWithAlphaComponent:0.9].CGColor;
}

%group Banners
%hook NCNotificationShortLookView
- (void)layoutSubviews {
    %orig;
    XTintNotification(self);
}
%end
%end

#pragma mark - Control Center Wi-Fi / Bluetooth

@interface SBWiFiManager : NSObject
+ (instancetype)sharedInstance;
- (void)setWiFiEnabled:(BOOL)enabled;
@end
@interface NSObject (OKDefaults)
+ (id)standardDefaults;
- (void)setDidPresentDisconnectBehaviorAlert:(BOOL)b;
@end
@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)setEnabled:(BOOL)enabled;
- (BOOL)setPowered:(BOOL)powered;
@end

// Was the button lit (on) before the tap? Then the user wants it off.
static BOOL XCCButtonWasOn(id vc, BOOL intState) {
    if (intState) {
        int st = ((int (*)(id, SEL))objc_msgSend)(vc, @selector(_currentState));
        return ((BOOL (*)(id, SEL, int))objc_msgSend)(vc, @selector(_enabledForState:), st);
    }
    long long st = ((long long (*)(id, SEL))objc_msgSend)(vc, @selector(_currentState));
    return ((BOOL (*)(id, SEL, long long))objc_msgSend)(vc, @selector(_enabledForState:), st);
}

// iOS explains "Disconnecting Until Tomorrow" the first time; with this option
// that isn't what happens, so mark the explanation as already shown.
static void XSkipDisconnectAlert(NSString *defaultsClass) {
    id d = [NSClassFromString(defaultsClass) respondsToSelector:@selector(standardDefaults)] ? [NSClassFromString(defaultsClass) performSelector:@selector(standardDefaults)] : nil;
    if ([d respondsToSelector:@selector(setDidPresentDisconnectBehaviorAlert:)])
        ((void (*)(id, SEL, BOOL))objc_msgSend)(d, @selector(setDidPresentDisconnectBehaviorAlert:), YES);
}

static void XAfter(double s, dispatch_block_t b) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), b); }

%group CCWifi
%hook CCUIConnectivityWifiViewController
- (void)buttonTapped:(id)sender {
    BOOL off = XB(@"ccWifiOff") && XCCButtonWasOn(self, NO);
    if (off) XSkipDisconnectAlert(@"CCUIConnectivityWiFiDefaults");
    %orig;
    if (off) XAfter(0.15, ^{ [[%c(SBWiFiManager) sharedInstance] setWiFiEnabled:NO]; });
}
%end
%end

%group CCBluetooth
%hook CCUIConnectivityBluetoothViewController
- (void)buttonTapped:(id)sender {
    BOOL off = XB(@"ccBluetoothOff") && XCCButtonWasOn(self, YES);
    if (off) XSkipDisconnectAlert(@"CCUIConnectivityBluetoothDefaults");
    %orig;
    if (off) XAfter(0.15, ^{
        BluetoothManager *bt = [%c(BluetoothManager) sharedInstance];
        [bt setEnabled:NO];
        [bt setPowered:NO];
    });
}
%end
%end

#pragma mark - Auto Low Power Mode

// Low Power Mode turns on after 5 minutes without input while the phone is in
// use, or 30 s after it locks, and off again on the next input / unlock. Only
// ever undoes what it did itself: if Low Power Mode is already on (by hand, or
// iOS's 20% prompt) it's left alone, and turning it off by hand wins until the
// next idle period. No hooks: SpringBoard has the entitlements for powerd's
// Low Power Mode service and for AttentionAwareness, which is what its own
// auto-lock timer uses for "no touches, buttons or keyboard for N seconds".
@interface _PMLowPowerMode : NSObject
+ (instancetype)sharedInstance;
- (BOOL)setPowerMode:(long long)mode fromSource:(NSString *)source;
@end
@interface AWAttentionAwarenessConfiguration : NSObject
- (void)setIdentifier:(NSString *)identifier;
- (void)setEventMask:(unsigned long long)mask;
- (void)setAttentionLostTimeout:(double)timeout;
@end
@interface AWAttentionAwarenessClient : NSObject
- (void)setConfiguration:(AWAttentionAwarenessConfiguration *)config;
- (void)setEventHandlerWithQueue:(dispatch_queue_t)queue block:(void (^)(id event))block;
- (BOOL)resumeWithError:(NSError **)error;
- (BOOL)resetAttentionLostTimeoutWithError:(NSError **)error;
@end
@interface SBLockScreenManager (OKLowPower)
+ (instancetype)sharedInstance;
@end

#define XLP_IDLE 300.0
#define XLP_LOCKED 30.0
// AWAttentionEventMask bits (from AWAttentionEvent's descriptions on iOS 16):
// Button 1<<1, Keyboard 1<<2, Digitizer 1<<3, Pointer 1<<4, GameController 1<<6, Touch ID 1<<9.
#define XLP_EVENTS ((1ull << 1) | (1ull << 2) | (1ull << 3) | (1ull << 4) | (1ull << 6) | (1ull << 9))
#define XLP_STATE_PATH OK_CONTAINERS_DIR @"/lowpower.plist"

static AWAttentionAwarenessClient *xLPClient;
static BOOL xLPOurs;          // Low Power Mode is on because we turned it on
static NSUInteger xLPLockGen; // cancels a pending "30 s after lock"

static BOOL XLPLocked(void) { return [[%c(SBLockScreenManager) sharedInstance] isUILocked]; }
static BOOL XLPScreenOn(void) { SBBacklightController *bc = [%c(SBBacklightController) sharedInstanceIfExists]; return bc ? bc.screenIsOn : YES; }

// Survives a respring, so an unlock afterwards still turns it back off.
static void XLPSaveOurs(BOOL ours) {
    xLPOurs = ours;
    if (ours) [@{ @"ours": @YES } writeToFile:XLP_STATE_PATH atomically:YES];
    else [[NSFileManager defaultManager] removeItemAtPath:XLP_STATE_PATH error:nil];
}

static void XLPSet(BOOL on, NSString *why) {
    BOOL lpm = NSProcessInfo.processInfo.isLowPowerModeEnabled;
    if (on) {
        if (lpm || xLPOurs) return;   // already on: someone else's, leave it
        XLPSaveOurs(YES);
    } else {
        if (!xLPOurs) return;
        XLPSaveOurs(NO);
        if (!lpm) return;
    }
    BOOL ok = [[%c(_PMLowPowerMode) sharedInstance] setPowerMode:on fromSource:@"OkasiKit"];
    os_log(xLog, "auto low power %{public}s (%{public}@)%{public}s", on ? "on" : "off", why, ok ? "" : ": refused");
    if (!ok && on) XLPSaveOurs(NO);
}

static void XLPLockChanged(void) {
    NSUInteger gen = ++xLPLockGen;
    if (!XLPLocked()) {
        XLPSet(NO, @"unlocked");
        [xLPClient resetAttentionLostTimeoutWithError:NULL];
        return;
    }
    if (!XB(@"autoLowPower")) return;
    XAfter(XLP_LOCKED, ^{
        if (gen == xLPLockGen && XB(@"autoLowPower") && XLPLocked()) XLPSet(YES, @"locked");
    });
}

static void XLPPrefsChanged(void) {
    if (!xLPClient) return;
    if (!XB(@"autoLowPower")) { xLPLockGen++; XLPSet(NO, @"setting off"); }
    else if (XLPLocked()) XLPLockChanged();
}

static BOOL XLPInit(void) {
    dlopen("/System/Library/PrivateFrameworks/LowPowerMode.framework/LowPowerMode", RTLD_LAZY);
    dlopen("/System/Library/PrivateFrameworks/AttentionAwareness.framework/AttentionAwareness", RTLD_LAZY);
    if (!OKHasMethod(xLog, @"_PMLowPowerMode", @selector(sharedInstance), YES, "@")
        || !OKHasMethod(xLog, @"_PMLowPowerMode", @selector(setPowerMode:fromSource:), NO, "Bq@")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessConfiguration", @selector(setIdentifier:), NO, "v@")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessConfiguration", @selector(setEventMask:), NO, "vQ")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessConfiguration", @selector(setAttentionLostTimeout:), NO, "vd")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessClient", @selector(setConfiguration:), NO, "v@")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessClient", @selector(setEventHandlerWithQueue:block:), NO, "v@@")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessClient", @selector(resumeWithError:), NO, "B^")
        || !OKHasMethod(xLog, @"AWAttentionAwarenessClient", @selector(resetAttentionLostTimeoutWithError:), NO, "B^")
        || !OKHasMethod(xLog, @"SBLockScreenManager", @selector(sharedInstance), YES, "@")
        || !OKHasMethod(xLog, @"SBLockScreenManager", @selector(isUILocked), NO, "B")
        || !OKHasMethod(xLog, @"SBBacklightController", @selector(sharedInstanceIfExists), YES, "@")
        || !OKHasMethod(xLog, @"SBBacklightController", @selector(screenIsOn), NO, "B"))
        return NO;
    Class lost = NSClassFromString(@"AWAttentionLostEvent");
    if (!lost) return NO;

    xLPOurs = [[NSDictionary dictionaryWithContentsOfFile:XLP_STATE_PATH][@"ours"] boolValue];
    if (xLPOurs && !NSProcessInfo.processInfo.isLowPowerModeEnabled) XLPSaveOurs(NO);

    AWAttentionAwarenessConfiguration *cfg = [NSClassFromString(@"AWAttentionAwarenessConfiguration") new];
    cfg.identifier = @"com.okasi.okasikit.lowpower";
    cfg.eventMask = XLP_EVENTS;
    cfg.attentionLostTimeout = XLP_IDLE;
    xLPClient = [NSClassFromString(@"AWAttentionAwarenessClient") new];
    xLPClient.configuration = cfg;
    [xLPClient setEventHandlerWithQueue:dispatch_get_main_queue() block:^(id event) {
        if (XLPLocked()) return;   // the lock-screen side is handled by lock / unlock
        if ([event isKindOfClass:lost]) {
            if (XB(@"autoLowPower") && XLPScreenOn()) XLPSet(YES, @"idle");
        } else {
            XLPSet(NO, @"active");
        }
    }];
    NSError *err = nil;
    if (![xLPClient resumeWithError:&err]) {
        os_log(xLog, "auto low power: attention client failed: %{public}@", err);
        xLPClient = nil;
        return NO;
    }

    int token;
    notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int t) { XLPLockChanged(); });
    // Turned off by hand (or by iOS at 80% on the charger): it's no longer ours to undo.
    [[NSNotificationCenter defaultCenter] addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *n) {
        if (xLPOurs && !NSProcessInfo.processInfo.isLowPowerModeEnabled) { XLPSaveOurs(NO); os_log(xLog, "auto low power: turned off elsewhere"); }
    }];
    // okctl teardown (uninstall): put it back.
    notify_register_dispatch("com.okasi.okasikit/lowpower-restore", &token, dispatch_get_main_queue(), ^(int t) { xLPLockGen++; XLPSet(NO, @"removed"); });
    // SpringBoard starts locked after a respring.
    dispatch_async(dispatch_get_main_queue(), ^{ XLPLockChanged(); });
    return YES;
}

#pragma mark -

#define XHas(cls, sel, meta, types) OKHasMethod(xLog, cls, sel, meta, types)

// Which features hooked in on this iOS version, for the Settings pane.
static NSMutableDictionary *xFeatures;
static void XFeature(NSString *name) { xFeatures[name] = @YES; }
static void XSaveFeatures(void) {
    xFeatures[@"ios"] = UIDevice.currentDevice.systemVersion;
    [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    [xFeatures writeToFile:OK_FEATURES_PATH atomically:YES];
}

void OKThemesInit(NSMutableDictionary *features);
void OKCompatInit(NSMutableDictionary *features);
void OKStartsInit(NSMutableDictionary *features);
void OKClassicLockInit(NSMutableDictionary *features);
void OKClassicHUDInit(NSMutableDictionary *features);
void OKClassicMotionInit(NSMutableDictionary *features);
void OKClassicBarInit(NSMutableDictionary *features);
void OKClassicHomeInit(NSMutableDictionary *features);
void OKHomeTorchInit(NSMutableDictionary *features);
void OKDashInit(void);
void OKSwitcherInit(NSMutableDictionary *features);
void OKContainersInit(NSMutableDictionary *features);

%ctor {
    if (![[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) return;
    xLog = os_log_create("com.okasi.okasikit", "extras");
    xFeatures = [NSMutableDictionary dictionary];
    XLoadPrefs();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { XLoadPrefs(); XLPPrefsChanged(); XApplyStill(); });
    // "Preview" buttons on the Animations page.
    notify_register_dispatch("com.okasi.okasikit/preview-tv", &token, dispatch_get_main_queue(), ^(int t) {
        if (!xTVBusy && dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage")) XTVPlay(nil);
    });
    // Screen off: no bulge may be left out.
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token, dispatch_get_main_queue(), ^(int t) { XReleaseAll(); });
    notify_register_dispatch("com.okasi.okasikit/preview-popout", &token, dispatch_get_main_queue(), ^(int t) {
        for (XButton b = XButtonVolumeUp; b <= XButtonRinger; b++) XPop(b, YES);
        XAfter(1.4, ^{ for (XButton b = XButtonVolumeUp; b <= XButtonRinger; b++) XPop(b, NO); });
    });

    if (XHas(@"SBFFluidBehaviorSettings", @selector(setResponse:), NO, "vd")
        && XHas(@"SBFAnimationSettings", @selector(setStiffness:), NO, "vd")
        && XHas(@"SBFAnimationSettings", @selector(setDamping:), NO, "vd")
        && XHas(@"SBFAnimationSettings", @selector(setDuration:), NO, "vd"))
        { %init(Speed); XFeature(@"speed"); }
    if (XHas(@"CSCoverSheetTransitionsSettings", @selector(setTension:), NO, "vd")
        && XHas(@"CSCoverSheetTransitionsSettings", @selector(setFriction:), NO, "vd")
        && XHas(@"CSCoverSheetTransitionsSettings", @selector(setInPlaceTension:), NO, "vd")
        && XHas(@"CSCoverSheetTransitionsSettings", @selector(setInPlaceFriction:), NO, "vd"))
        %init(SpeedCoverSheet);
    if (XHas(@"CSCoverSheetFlyInSettings", @selector(setIconsFlyInTension:), NO, "vd")
        && XHas(@"CSCoverSheetFlyInSettings", @selector(setIconsFlyInFriction:), NO, "vd")
        && XHas(@"CSCoverSheetFlyInSettings", @selector(setIconsFlyInInteractiveResponseMin:), NO, "vd")
        && XHas(@"CSCoverSheetFlyInSettings", @selector(setIconsFlyInInteractiveResponseMax:), NO, "vd"))
        %init(SpeedFlyIn);
    // Tweaks/OKApp/KeyHaptics.x does it, in each app; SpringBoard has the same UIKit.
    if (XHas(@"UIKeyboardPreferencesController", @selector(visceral), NO, "q")) XFeature(@"keyHaptics");
    // Tweaks/OKEmoji does it, in each process.
    if (dlsym(RTLD_DEFAULT, "GSFontCopyFontFilePath") && dlsym(RTLD_DEFAULT, "GSFontCacheGetData") && XHas(@"EMFEmojiCategory", NSSelectorFromString(@"PeopleEmoji"), YES, "@")) XFeature(@"newEmoji");
    xCanStill = XHas(@"UIView", @selector(_beginSuspendingMotionEffectsForReason:), YES, "v@")
        && XHas(@"UIView", @selector(_endSuspendingMotionEffectsForReason:), YES, "v@")
        && XHas(@"UIWindow", @selector(allWindowsIncludingInternalWindows:onlyVisibleWindows:), YES, "@BB");
    if (xCanStill) {
        XFeature(@"noTilt");
        dispatch_async(dispatch_get_main_queue(), ^{ XApplyStill(); });
    }
    if (XHas(@"CSCoverSheetTransitionSettings", @selector(iconsFlyIn), NO, "B")) { %init(FlyIn); XFeature(@"flyIn"); }
    if (XHas(@"SBIconView", @selector(setEditingAnimationStrength:), NO, "vd")) { %init(Jiggle); XFeature(@"jiggle"); }
    if (XHas(@"SBSleepWakeHardwareButtonInteraction", @selector(_performSleep), NO, "v")
        && XHas(@"SBIdleTimerPolicyAggregator", @selector(idleTimerDidExpire:), NO, "v@")
        && XHas(@"SBBacklightController", @selector(sharedInstanceIfExists), YES, "@")
        && XHas(@"SBBacklightController", @selector(screenIsOn), NO, "B")
        && dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage"))
    {
        xTVCanSound = XHas(@"SBSleepWakeHardwareButtonInteraction", @selector(_playLockSound), NO, "v");
        %init(TVLock); XFeature(@"tvLock");
    }
    if (XHas(@"SpringBoard", @selector(_handlePhysicalButtonEvent:), NO, "B@")
        && XHas(@"SBLockHardwareButton", @selector(buttonDown:), NO, "v@")
) {
        %init(PopOut);
        if (XHas(@"SBLockHardwareButton", @selector(_reportAggdLoggingForButtonEventIsDownEvent:), NO, "vB")) %init(PopOutLockLog);
        if (XHas(@"SBVolumeHardwareButton", @selector(_aggdLogVolumeIncreaseButtonDown:), NO, "vB")
            && XHas(@"SBVolumeHardwareButton", @selector(_aggdLogVolumeDecreaseButtonDown:), NO, "vB")) %init(PopOutVolumeLog);
        if (XHas(@"SBVolumeHardwareButton", @selector(volumeIncreasePress:), NO, "v@")
            && XHas(@"SBVolumeHardwareButton", @selector(volumeDecreasePress:), NO, "v@")) %init(PopOutVolumePress);
        if (XHas(@"SpringBoard", @selector(_ringerChanged:), NO, "v^")) %init(PopOutRinger16);
        else if (XHas(@"SpringBoard", @selector(_handleRingerSwitchEvent:), NO, NULL)) %init(PopOutRinger18);
        XFeature(@"popOut");
    }
    if (XHas(@"FBScene", @selector(updateSettings:withTransitionContext:completion:), NO, "v@@@")
        && XHas(@"FBScene", @selector(updateSettings:withTransitionContext:), NO, "v@@")
        && XHas(@"FBScene", @selector(clientProcess), NO, "@")
        && XHas(@"FBScene", @selector(settings), NO, "@"))
        { %init(KeepAlive); XFeature(@"keepAlive"); }
    if (XHas(@"SBIconView", @selector(applicationShortcutItems), NO, "@")
        && XHas(@"SBIconView", @selector(activateShortcut:withBundleIdentifier:forIconView:), YES, "v@@@")
        && XHas(@"SBIconView", @selector(applicationBundleIdentifierForShortcuts), NO, "@"))
        %init(KeepAliveMenu);
    if (XHas(@"NCNotificationShortLookView", @selector(backgroundMaterialView), NO, "@")
        && ((XHas(@"NCNotificationShortLookView", @selector(prominentIcon), NO, "@") && XHas(@"NCNotificationShortLookView", @selector(subordinateIcon), NO, "@"))
            || XHas(@"NCNotificationShortLookView", @selector(badgedIconDescription), NO, "@"))) {
        %init(Banners);
        XFeature(@"banners");
    }

    // The Control Center connectivity buttons live in a module bundle.
    dlopen("/System/Library/ControlCenter/Bundles/ConnectivityModule.bundle/ConnectivityModule", RTLD_LAZY);
    if (XHas(@"CCUIConnectivityWifiViewController", @selector(buttonTapped:), NO, "v@")
        && XHas(@"CCUIConnectivityWifiViewController", @selector(_currentState), NO, "q")
        && XHas(@"CCUIConnectivityWifiViewController", @selector(_enabledForState:), NO, "Bq")
        && XHas(@"SBWiFiManager", @selector(setWiFiEnabled:), NO, "vB"))
        { %init(CCWifi); XFeature(@"ccWifi"); }
    if (XHas(@"CCUIConnectivityBluetoothViewController", @selector(buttonTapped:), NO, "v@")
        && XHas(@"CCUIConnectivityBluetoothViewController", @selector(_currentState), NO, "i")
        && XHas(@"CCUIConnectivityBluetoothViewController", @selector(_enabledForState:), NO, "Bi")
        && XHas(@"BluetoothManager", @selector(setEnabled:), NO, "BB")
        && XHas(@"BluetoothManager", @selector(setPowered:), NO, "BB"))
        { %init(CCBluetooth); XFeature(@"ccBluetooth"); }
    OKThemesInit(xFeatures);
    OKCompatInit(xFeatures);
    OKStartsInit(xFeatures);
    OKClassicLockInit(xFeatures);
    OKClassicHUDInit(xFeatures);
    OKClassicMotionInit(xFeatures);
    OKClassicBarInit(xFeatures);
    OKClassicHomeInit(xFeatures);
    OKHomeTorchInit(xFeatures);
    OKDashInit();
    OKSwitcherInit(xFeatures);
    if (XHas(@"SBHClockApplicationIconImageView", @selector(_timerFiredWithComponents:flags:), NO, "v@Q")
        && XHas(@"SBHClockApplicationIconImageView", @selector(_timerFired:), YES, "v@")
        && XHas(@"SBHClockApplicationIconImageView", @selector(effectiveDate), YES, "@")) { %init(ClockTick); XFeature(@"clockTick"); }
    OKContainersInit(xFeatures);
    if (XHas(@"SBUIController", @selector(playChargingChimeIfAppropriate), NO, "v")) { %init(ChargeSound); XFeature(@"chargeSound"); }
    if (XHas(@"CSPowerChangeObserver", @selector(update), NO, "v")
        && XHas(@"CSPowerChangeObserver", @selector(isConnectedToPower), NO, "B")
        && XHas(@"CSPowerChangeObserver", @selector(isConnectedToQiPower), NO, "B")
        && XHas(@"CSPowerChangeObserver", @selector(setIsConnectedToWirelessInternalCharger:), NO, "vB")
        && XHas(@"CSLockScreenChargingSettings", @selector(wirelessChargingAnimationType), NO, "q")
        && XHas(@"CSBatteryChargingRingView", @selector(initWithFrame:configuration:), NO, NULL))
        { %init(MagSafe); XFeature(@"magsafe"); }
    if (XHas(@"SBLockScreenManager", @selector(backlightController:didTransitionToBacklightState:source:), NO, "v@qq")
        && XHas(@"SBLockScreenManager", @selector(unlockUIFromSource:withOptions:), NO, "Bi@")
        && XHas(@"SBLockScreenManager", @selector(isUILocked), NO, "B")
        && XHas(@"SBFUserAuthenticationController", @selector(isAuthenticated), NO, "B"))
        { %init(SkipLock); XFeature(@"skipLock"); }
    if (XLPInit()) XFeature(@"autoLowPower");
    XSaveFeatures();
}
