// classicStatusBar: iOS 6's status bar, on iPhones with a Home button. SpringBoard draws
// the bar of every app as well as its own, so this is the only process it runs in.
//
// OKClassicBarView does the drawing. iOS's own items stay where they are, only masked
// out: taps on them (back to the last app, back to a call) and VoiceOver keep working.
#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#include <sys/sysctl.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKLook.h"
#import "ClassicBarView.h"

@interface _UIStatusBar : UIView
- (id)currentAggregatedData;
- (UIView *)foregroundView;
- (NSArray *)disabledPartIdentifiers;
- (double)alphaForPartWithIdentifier:(NSString *)part;
- (NSString *)_visualProviderClassName;
@end

static os_log_t bLog;
static BOOL bOn, bLock;   // classicStatusBar with its images there; classicLock
static NSHashTable *bBars;

static id BValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (id e) { return nil; }
}
// One of the bar's data entries, nil unless it is shown.
static id BEntry(id data, NSString *key) {
    id e = BValue(data, key);
    return [BValue(e, @"isEnabled") boolValue] ? e : nil;
}
static NSString *BText(id entry, NSString *key) {
    NSString *s = BValue(entry, key);
    return [s isKindOfClass:NSString.class] && s.length ? s : nil;
}

// The 5G kinds are later than iOS 6, which then shows the name as text.
static NSString *BNetwork(long type) {
    switch (type) {
        case 2: return @"DataTypeGPRS";
        case 3: return @"DataTypeEDGE";
        case 4: return @"DataTypeUMTS";
        case 5: return @"DataType4G";
        case 6: return @"DataTypeLTE";
    }
    return type > 6 ? @"5G" : nil;
}

static NSDictionary *BItems(_UIStatusBar *bar, UIView *dot) {
    id data = [bar currentAggregatedData], e;
    NSMutableDictionary *d = [NSMutableDictionary new];
    static NSString *const kTime = @"dateAndTimePartIdentifier";
    if (![[bar disabledPartIdentifiers] containsObject:kTime] && [bar alphaForPartWithIdentifier:kTime] > .01)
        d[@"time"] = BText(BEntry(data, @"timeEntry"), @"stringValue");
    if ([BValue(BEntry(data, @"quietModeEntry"), @"boolValue") boolValue]) d[@"quiet"] = @YES;

    NSString *back = BText(BEntry(data, @"backNavigationEntry"), @"stringValue");
    if (back) d[@"nav"] = [back hasPrefix:@"\u25C0"] ? back : [@"\u25C0\uFE0E " stringByAppendingString:back];
    BOOL airplane = BEntry(data, @"airplaneModeEntry") != nil;
    if (airplane) d[@"airplane"] = @YES;
    // An entry's status is 5 when connected, 4 when it is without internet or service of its own.
    if ((e = BEntry(data, @"cellularEntry"))) {
        BOOL service = [BValue(e, @"status") longValue] >= 4;
        if (service) {
            d[@"signal"] = BValue(e, @"displayValue");
            d[@"network"] = BNetwork([BValue(e, @"type") longValue]);
        }
        if (service || !airplane) d[@"service"] = BText(e, @"string");
        if ([BValue(e, @"callForwardingEnabled") boolValue]) d[@"forward"] = @YES;
    }
    if ((e = BEntry(data, @"wifiEntry")) && [BValue(e, @"status") longValue] >= 4)
        d[@"network"] = [BValue(e, @"type") longValue] == 1 ? @"DataTypeiOSHotspot"
            : [NSString stringWithFormat:@"%ld_WifiBars", MAX(0L, MIN(3L, [BValue(e, @"displayValue") longValue]))];
    for (NSArray *k in @[ @[ @"vpnEntry", @"vpn" ], @[ @"activityEntry", @"activity" ], @[ @"bluetoothEntry", @"bluetooth" ], @[ @"airPlayEntry", @"airplay" ],
                          @[ @"ttyEntry", @"tty" ], @[ @"alarmEntry", @"alarm" ], @[ @"locationEntry", @"location" ],
                          @[ @"rotationLockEntry", @"rotation" ], @[ @"assistantEntry", @"siri" ] ])
        if (BEntry(data, k[0])) d[k[1]] = @YES;
    if ((e = BEntry(BEntry(data, @"bluetoothEntry"), @"batteryEntry"))) d[@"headset"] = BValue(e, @"capacity");

    if ((e = BEntry(data, @"mainBatteryEntry"))) {
        d[@"battery"] = BValue(e, @"capacity");
        d[@"batteryState"] = BValue(e, @"state");
        if ([BValue(e, @"prominentlyShowsDetailString") boolValue]) d[@"percent"] = BText(e, @"detailString");
    }
    if (dot) d[@"dot"] = @(ceil(dot.bounds.size.width));
    return d;
}

// The bar's colour while something runs in the background: a call, a hotspot, a recording.
static NSString *BBase(_UIStatusBar *bar) {
    id e = BEntry([bar currentAggregatedData], @"backgroundActivityEntry");
    if (!e) return nil;
    long t = [BValue(e, @"type") longValue];
    if (t == 6 || t == 19) return @"InCall_Base";
    if (t == 7) return @"InVideoConference_Base";
    if ((t >= 10 && t <= 13) || t == 17 || t == 18 || t == 26 || t == 36) return @"Recording_Base";
    if (t == 8 || t == 9 || (t >= 14 && t <= 16) || t == 23 || t == 24 || (t >= 27 && t <= 32) || t == 34 || t == 35) return @"Tethering_Base";
    return nil;
}

// An app's bar sits in its card, which is also the app switcher's.
static BOOL BInApp(UIView *v) {
    for (; v; v = v.superview) {
        const char *n = object_getClassName(v);
        if (!strncmp(n, "SBAppSwitcher", 13) || !strncmp(n, "SBFluidSwitcher", 15)) return YES;
    }
    return NO;
}

BOOL OKClassicOnLockScreen(void);   // ClassicLock.x

static BOOL BIsDot(UIView *v) { return [NSStringFromClass(v.class) isEqual:@"_UIStatusBarSensorActivityView"]; }

static void BUpdate(_UIStatusBar *bar) {
    static const void *kView = &kView;
    OKClassicBarView *v = objc_getAssociatedObject(bar, kView);
    UIView *own = [bar foregroundView];
    if (!bOn || ![[bar _visualProviderClassName] hasSuffix:@"LegacyPhone"]) {
        if (!v) return;
        [v removeFromSuperview];
        own.layer.mask = nil;
        for (UIView *s in own.subviews) if (BIsDot(s)) s.transform = CGAffineTransformIdentity;
        objc_setAssociatedObject(bar, kView, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    [UIView performWithoutAnimation:^{
        OKClassicBarView *view = v;
        if (!view) {
            view = [[OKClassicBarView alloc] initWithFrame:bar.bounds];
            objc_setAssociatedObject(bar, kView, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (view.superview != bar) [bar addSubview:view];
        view.frame = bar.bounds;
        UIView *dot = nil;
        for (UIView *s in own.subviews) if (BIsDot(s)) dot = s;
        CALayer *mask = own.layer.mask;
        if (!mask) {   // hides everything but its one part, a hole for the dot
            own.layer.mask = mask = [CALayer layer];
            CALayer *hole = [CALayer layer];
            hole.backgroundColor = UIColor.blackColor.CGColor;
            [mask addSublayer:hole];
        }
        BOOL app = BInApp(bar);
        id base = BBase(bar);
        // Over the wallpaper it's black glass, as dark as in a screenshot of iOS 6. The one
        // on the Lock Screen classicLock draws.
        BOOL lock = !app && bLock && OKClassicOnLockScreen() && [[bar disabledPartIdentifiers] containsObject:@"dateAndTimePartIdentifier"];
        view.base = base ?: app ? UIColor.blackColor : lock ? nil : [UIColor colorWithWhite:0 alpha:.6];
        view.items = BItems(bar, dot);
        [view layoutIfNeeded];
        // iOS's camera and microphone dot is the real one, moved to the place kept for it.
        mask.sublayers.firstObject.frame = dot ? view.dotFrame : CGRectZero;
        if (dot) dot.transform = CGAffineTransformMakeTranslation(CGRectGetMidX(view.dotFrame) - dot.center.x, 0);
    }];
}

%group ClassicBar
%hook _UIStatusBar
- (void)layoutSubviews {
    %orig;
    if (bOn) [bBars addObject:self];
    BUpdate(self);
}
- (void)_updateWithAggregatedData:(id)data {
    %orig;
    BUpdate(self);
}
- (void)setDisabledPartIdentifiers:(NSArray *)parts {
    %orig;
    BUpdate(self);
}
- (void)didMoveToWindow {
    %orig;
    [bBars addObject:self];
    BUpdate(self);
}
%end
%end

void OKClassicBarCoverChanged(void) {
    if (bOn) for (_UIStatusBar *b in bBars.allObjects) BUpdate(b);
}

static void BLoad(void) {
    NSDictionary *p = OKReadPrefs();
    BOOL on = OKBool(p, @"classicStatusBar") && OKLookReady();
    bLock = OKBool(p, @"classicLock");
    if (!on && !bOn) return;
    bOn = on;
    for (_UIStatusBar *b in bBars.allObjects) BUpdate(b);
}

// Beside a notch iOS has two short bars, where iOS 6's doesn't fit. By model, because
// UIScreen can't be asked yet when SpringBoard loads this.
static BOOL BHomeButton(void) {
    char m[32] = {0};
    size_t n = sizeof(m) - 1;
    sysctlbyname("hw.machine", m, &n, NULL, 0);
    int a = 0, b = 0;
    if (sscanf(m, "iPhone%d,%d", &a, &b) != 2) return NO;
    return a < 10 || (a == 10 && b != 3 && b != 6) || (a == 12 && b == 8) || (a == 14 && b == 6);
}

#define BHas(cls, sel, types) OKHasMethod(bLog, cls, @selector(sel), NO, types)

void OKClassicBarInit(NSMutableDictionary *features) {
    bLog = os_log_create("com.okasi.okasikit", "classicbar");
    if (!BHomeButton()) return;
    if (!(BHas(@"_UIStatusBar", layoutSubviews, "v")
        && BHas(@"_UIStatusBar", didMoveToWindow, "v")
        && BHas(@"_UIStatusBar", _updateWithAggregatedData:, "v@")
        && BHas(@"_UIStatusBar", setDisabledPartIdentifiers:, "v@")
        && BHas(@"_UIStatusBar", disabledPartIdentifiers, "@")
        && BHas(@"_UIStatusBar", alphaForPartWithIdentifier:, "d@")
        && BHas(@"_UIStatusBar", currentAggregatedData, "@")
        && BHas(@"_UIStatusBar", foregroundView, "@")
        && BHas(@"_UIStatusBar", _visualProviderClassName, "@")
        && BHas(@"_UIStatusBarData", timeEntry, "@")
        && BHas(@"_UIStatusBarData", mainBatteryEntry, "@"))) return;
    bBars = [NSHashTable weakObjectsHashTable];
    BLoad();
    %init(ClassicBar);
    features[@"classicStatusBar"] = @YES;
    int t;
    notify_register_dispatch(OK_NOTIFY_APPLY, &t, dispatch_get_main_queue(), ^(int _) { BLoad(); });
    notify_register_dispatch(OK_NOTIFY_LOOK, &t, dispatch_get_main_queue(), ^(int _) { OKLookForgetImages(); BLoad(); });
}
