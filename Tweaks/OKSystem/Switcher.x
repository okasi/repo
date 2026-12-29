// Close All: a button in the app switcher that closes every app at once, the way swiping each one away does.
// Apps that play sound or that are set to keep running stay.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <os/log.h>
#include <mach/mach.h>
#include <notify.h>
#include <dlfcn.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"

@interface SBDisplayItem : NSObject
@property (nonatomic, readonly) NSString *bundleIdentifier;
@end
@interface SBAppLayout : NSObject
- (id)allItems;
- (BOOL)containsItemWithBundleIdentifier:(NSString *)identifier;
@end
@interface SBMainDisplayLayoutState : NSObject
- (long long)unlockedEnvironmentMode;
@end
@interface SBLayoutStateTransitionContext : NSObject
- (SBMainDisplayLayoutState *)toLayoutState;
@end
@interface SBMainSwitcherControllerCoordinator : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)recentAppLayouts;
- (BOOL)isAnySwitcherVisible;
- (void)_removeAppLayout:(id)layout forReason:(long long)reason;
- (BOOL)dismissMainSwitcherNoninteractivelyAnimated:(BOOL)animated;
@end
@interface SBFluidSwitcherViewController : UIViewController
@end

static os_log_t wLog;
static BOOL wOn;
static NSSet *wKeep;   // the user's Keep Running apps
static const void *kWButton = &kWButton;

static void WLoadPrefs(void) {
    NSDictionary *p = OKReadPrefs();
    id apps = p[@"keepAliveApps"], keep = p[@"keepAliveEnabled"];
    NSSet *kept = (!keep || [keep boolValue]) && [apps isKindOfClass:NSArray.class] ? [NSSet setWithArray:apps] : [NSSet set];
    BOOL on = OKBool(p, @"closeAll");
    dispatch_async(dispatch_get_main_queue(), ^{ wOn = on; wKeep = kept; });
}

// What apps could get: free pages and those iOS can drop at once.
static int64_t WAvailable(void) {
    vm_statistics64_data_t s;
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&s, &n) != KERN_SUCCESS) return 0;
    return (int64_t)(s.free_count + s.external_page_count + s.purgeable_count) * (int64_t)vm_kernel_page_size;
}

// The app that's playing. From MediaRemote: SpringBoard's SBMediaController knows nothing until some time after it's
// first asked, and no app for a web page's sound, which comes from a WebKit process.
static void (*wGetPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*wGetClient)(dispatch_queue_t, void (^)(id));
static CFStringRef (*wClientApp)(id), (*wClientParent)(id);

static BOOL WMediaInit(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!h) return NO;
    *(void **)&wGetPlaying = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    *(void **)&wGetClient = dlsym(h, "MRMediaRemoteGetNowPlayingClient");
    *(void **)&wClientApp = dlsym(h, "MRNowPlayingClientGetBundleIdentifier");
    *(void **)&wClientParent = dlsym(h, "MRNowPlayingClientGetParentAppBundleIdentifier");
    return wGetPlaying && wGetClient && wClientApp && wClientParent;
}

static NSString *WPlaying(void) {
    __block NSString *app = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    wGetPlaying(q, ^(Boolean playing) {
        if (!playing) { dispatch_semaphore_signal(done); return; }
        wGetClient(q, ^(id client) {
            if (client) app = [(__bridge NSString *)(wClientParent(client) ?: wClientApp(client)) copy];
            dispatch_semaphore_signal(done);
        });
    });
    return dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC)) ? nil : app;
}

static NSArray *WClosable(void) {
    NSString *playing = WPlaying();
    NSMutableArray *a = [NSMutableArray array];
    for (SBAppLayout *l in [[%c(SBMainSwitcherControllerCoordinator) sharedInstance] recentAppLayouts]) {
        BOOL stays = playing && [l containsItemWithBundleIdentifier:playing];
        for (NSString *b in wKeep) stays = stays || [l containsItemWithBundleIdentifier:b];
        if (!stays) [a addObject:l];
    }
    return a;
}

// Shows for a moment what closing them gave back.
static void WToast(NSString *text) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen) { scene = (UIWindowScene *)s; break; }
    if (!scene) return;
    __block UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 50;
    w.userInteractionEnabled = NO;
    w.backgroundColor = UIColor.clearColor;
    UILabel *l = [UILabel new];
    l.text = text;
    l.textColor = UIColor.whiteColor;
    l.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    l.textAlignment = NSTextAlignmentCenter;
    l.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.88];
    CGRect screen = UIScreen.mainScreen.bounds;
    l.layer.cornerRadius = 18;
    l.layer.masksToBounds = YES;
    w.frame = screen;
    l.bounds = CGRectMake(0, 0, ceil([l sizeThatFits:CGSizeMake(300, 40)].width) + 32, 36);
    l.center = CGPointMake(CGRectGetMidX(screen), screen.size.height - 130 - w.safeAreaInsets.bottom);
    [w addSubview:l];
    w.hidden = NO;
    l.alpha = 0;
    [UIView animateWithDuration:0.15 animations:^{ l.alpha = 1; }];
    [UIView animateWithDuration:0.35 delay:2 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL done) { w.hidden = YES; w = nil; }];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
}

// Says it once, as soon as the memory they held is back: when the amount stops growing, 0.7 s at most.
static void WReport(NSUInteger count, int64_t before) {
    __block int64_t last = 0;
    __block int ticks = 0;
    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t) {
        int64_t freed = WAvailable() - before;
        BOOL settled = freed > 20 << 20 && freed - last < 4 << 20;   // less than 20 MB is noise
        last = freed;
        if (++ticks < 7 && !(settled && ticks >= 3)) return;
        [t invalidate];
        NSString *apps = [NSString stringWithFormat:@"%lu app%s closed", (unsigned long)count, count == 1 ? "" : "s"];
        WToast(freed > 20 << 20 ? [NSString stringWithFormat:@"%@ · %@ freed", apps, [NSByteCountFormatter stringFromByteCount:freed countStyle:NSByteCountFormatterCountStyleMemory]] : apps);
    }];
}

static void WCloseAll(void) {
    SBMainSwitcherControllerCoordinator *c = [%c(SBMainSwitcherControllerCoordinator) sharedInstance];
    NSArray *layouts = WClosable();
    int64_t before = WAvailable();
    os_log(wLog, "closing %lu apps", (unsigned long)layouts.count);
    for (id l in layouts) [c _removeAppLayout:l forReason:1];   // 1: as when swiped away
    // The cards leave first; iOS goes home by itself only after the last one was swiped.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (![c recentAppLayouts].count && [c isAnySwitcherVisible]) [c dismissMainSwitcherNoninteractivelyAnimated:YES];
    });
    if (layouts.count) WReport(layouts.count, before);
}

static void WShow(SBFluidSwitcherViewController *vc, BOOL show) {
    UIButton *b = objc_getAssociatedObject(vc, kWButton);
    show = show && wOn && WClosable().count;
    if (!b) {
        if (!show) return;
        UIButtonConfiguration *cfg = [UIButtonConfiguration filledButtonConfiguration];
        cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        cfg.baseBackgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
        cfg.baseForegroundColor = UIColor.whiteColor;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(8, 18, 8, 18);
        cfg.attributedTitle = [[NSAttributedString alloc] initWithString:@"Close All" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] }];
        b = [UIButton buttonWithConfiguration:cfg primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            [(UIView *)a.sender setUserInteractionEnabled:NO];   // once
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
            [UIView animateWithDuration:0.2 animations:^{ [(UIView *)a.sender setAlpha:0]; }];
            WCloseAll();
        }]];
        b.translatesAutoresizingMaskIntoConstraints = NO;
        b.alpha = 0;
        b.layer.zPosition = 10000;   // the cards are moved in depth
        [vc.view addSubview:b];
        [NSLayoutConstraint activateConstraints:@[
            [b.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
            [b.bottomAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.bottomAnchor constant:-14],
        ]];
        objc_setAssociatedObject(vc, kWButton, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (show) [vc.view bringSubviewToFront:b];
    b.userInteractionEnabled = show;
    b.accessibilityElementsHidden = !show;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ b.alpha = show; } completion:nil];
}

static BOOL WIsSwitcher(SBLayoutStateTransitionContext *ctx) {
    id to = [ctx respondsToSelector:@selector(toLayoutState)] ? ctx.toLayoutState : nil;
    return [to respondsToSelector:@selector(unlockedEnvironmentMode)] && [to unlockedEnvironmentMode] == 2;   // 1 home, 2 switcher, 3 an app
}

%group CloseAll
%hook SBFluidSwitcherViewController
- (void)layoutStateTransitionCoordinator:(id)coordinator transitionDidBeginWithTransitionContext:(id)context {
    %orig;
    if (!WIsSwitcher(context)) WShow(self, NO);
}
- (void)layoutStateTransitionCoordinator:(id)coordinator transitionDidEndWithTransitionContext:(id)context {
    %orig;
    WShow(self, WIsSwitcher(context));
}
%end
%end

#define WHas(cls, sel, meta, types) OKHasMethod(wLog, cls, @selector(sel), meta, types)
void OKSwitcherInit(NSMutableDictionary *features) {
    wLog = os_log_create("com.okasi.okasikit", "switcher");
    NSString *C = @"SBMainSwitcherControllerCoordinator", *V = @"SBFluidSwitcherViewController";
    if (!WHas(V, layoutStateTransitionCoordinator:transitionDidBeginWithTransitionContext:, NO, "v@@")
        || !WHas(V, layoutStateTransitionCoordinator:transitionDidEndWithTransitionContext:, NO, "v@@")
        || !WHas(@"SBLayoutStateTransitionContext", toLayoutState, NO, "@")
        || !WHas(@"SBMainDisplayLayoutState", unlockedEnvironmentMode, NO, "q")
        || !WHas(@"SBAppLayout", containsItemWithBundleIdentifier:, NO, "B@")
        || !WHas(C, sharedInstance, YES, "@") || !WHas(C, recentAppLayouts, NO, "@") || !WHas(C, isAnySwitcherVisible, NO, "B")
        || !WHas(C, _removeAppLayout:forReason:, NO, "v@q") || !WHas(C, dismissMainSwitcherNoninteractivelyAnimated:, NO, "BB")
        || !WMediaInit()) return;
    %init(CloseAll);
    features[@"closeAll"] = @YES;
    WLoadPrefs();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { WLoadPrefs(); });
}
