// The iOS 6 animations, on while classicAnimations is: icons fly in from outside
// the screen when the Home Screen appears and out again when an app opens, and
// apps grow from and shrink to the middle of the screen. Distances, times and
// curves are the ones in iOS 6.1.3's SpringBoard.
//
// iOS's own transition is asked to run without animation, which puts everything
// where it belongs at once; what moves afterwards is Core Animation on top of
// that. No view's own position, size or alpha is ever changed, so nothing can be
// left in the wrong place when an animation is interrupted.
#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"

@interface SBMainDisplayLayoutState : NSObject
- (long long)unlockedEnvironmentMode;   // 1 Home Screen, 2 app switcher, 3 app
@end
@interface SBMainWorkspaceTransitionRequest : NSObject
- (long long)source;
@end
@interface SBWorkspaceApplicationSceneTransitionContext : NSObject
- (SBMainDisplayLayoutState *)layoutState;
- (SBMainDisplayLayoutState *)previousLayoutState;
- (SBMainWorkspaceTransitionRequest *)request;
@end
@interface SBFluidSwitcherViewController : UIViewController
- (NSDictionary *)visibleItemContainers;
@end
@interface SBFolderController : UIViewController
- (UIView *)currentIconListView;
- (SBFolderController *)innerFolderController;
@end
@interface SBRootFolderController : SBFolderController
- (UIView *)dockListView;
@end
@interface SBHIconManager : NSObject
- (SBRootFolderController *)rootFolderController;
@end
@interface SBIconController : UIViewController
+ (instancetype)sharedInstance;
- (SBHIconManager *)iconManager;
@end
@interface SBLockScreenManager : NSObject
- (BOOL)isUILocked;
@end

static os_log_t mLog;
static BOOL mOn, mHooked;

// "Animation speed" needs nothing here: it speeds up every animation SpringBoard adds.
static double MSeconds(void) { return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 0.5 : 0.4; }
// How far icons fly, in proportion to the screens of the time.
static CGFloat MDistance(void) {
    CGSize s = UIScreen.mainScreen.bounds.size;
    CGFloat width = MIN(s.width, s.height);
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 380 * width / 768 : 212 * width / 320;
}

BOOL OKClassicMotionActive(void) { return mOn && mHooked && !UIAccessibilityIsReduceMotionEnabled(); }

static CAMediaTimingFunction *MEase(void) { return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; }

static void MAnimate(CALayer *layer, NSString *path, id from, id to, double seconds, BOOL additive) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:path];
    a.fromValue = from;
    a.toValue = to;
    a.duration = seconds;
    a.timingFunction = MEase();
    a.additive = additive;
    [layer addAnimation:a forKey:[@"okasikit.motion." stringByAppendingString:path]];
}

static SBRootFolderController *MRoot(void) { return [[(SBIconController *)[%c(SBIconController) sharedInstance] iconManager] rootFolderController]; }

// Every icon moves straight away from the middle of its page, all equally far.
static void MIcons(BOOL in) {
    SBRootFolderController *root = MRoot();
    SBFolderController *top = root;
    while ([top innerFolderController]) top = [top innerFolderController];   // an open folder
    UIView *list = [top currentIconListView];
    CGFloat far = MDistance();
    CGPoint middle = CGPointMake(CGRectGetMidX(list.bounds), CGRectGetMidY(list.bounds));
    for (UIView *icon in list.subviews) {
        CGPoint c = icon.center;
        CGFloat dx = c.x - middle.x, dy = c.y - middle.y, d = hypot(dx, dy);
        if (d < 0.5) { dx = 0; dy = -1; d = 1; }
        NSValue *out = [NSValue valueWithCGPoint:CGPointMake(dx / d * far, dy / d * far)], *home = [NSValue valueWithCGPoint:CGPointZero];
        MAnimate(icon.layer, @"position", in ? out : home, in ? home : out, MSeconds(), YES);
        MAnimate(icon.layer, @"opacity", in ? @0 : @1, in ? @1 : @0, MSeconds(), NO);
    }
    if (top != root) return;
    // The dock slides in from below, with its background.
    UIView *dock = root.dockListView;
    while (dock.superview && ![NSStringFromClass(dock.class) isEqual:@"SBDockView"]) dock = dock.superview;
    if (!dock.superview) return;
    NSNumber *below = @(dock.bounds.size.height);
    MAnimate(dock.layer, @"position.y", in ? below : @0, in ? @0 : below, MSeconds(), YES);
}

static void MOpenApp(UIView *app) {
    MAnimate(app.layer, @"transform.scale", @0.001, @1, MSeconds(), NO);
    MAnimate(app.layer, @"opacity", @0, @1, MSeconds() * 0.6, NO);
}

// iOS dims, shrinks and hides the Home Screen and enlarges the wallpaper as soon as
// an app opens. MRemember notes how the views around them look before, MHold keeps
// those that changed looking like that while the icons fly out.
static void MRemember(UIView *v, int depth, NSMapTable *was) {
    if (depth) [was setObject:@[ @(v.layer.opacity), [NSValue valueWithCATransform3D:v.layer.transform] ] forKey:v];
    if (depth < 2) for (UIView *s in v.subviews) MRemember(s, depth + 1, was);
}

static NSMapTable *MHomeViews(void) {
    NSMapTable *was = [NSMapTable strongToStrongObjectsMapTable];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen)
            for (UIWindow *w in ((UIWindowScene *)s).windows) MRemember(w, 0, was);
    return was;
}

static void MHold(NSMapTable *was) {
    for (UIView *v in was) {
        CALayer *l = v.layer;
        NSArray *old = [was objectForKey:v];
        if (l.opacity == [old[0] floatValue] && CATransform3DEqualToTransform(l.transform, [old[1] CATransform3DValue])) continue;
        MAnimate(l, @"opacity", old[0], old[0], MSeconds(), NO);
        MAnimate(l, @"transform", old[1], old[1], MSeconds(), NO);
        MAnimate(l, @"hidden", @(l.hidden), @(l.hidden), MSeconds(), NO);   // the icons are hidden a moment later
    }
}

// iOS also empties the widgets a moment after an app opens, long before they have
// left the screen. A picture of each goes along in its place.
static void MWidgets(UIView *v, NSMutableArray<UIView *> *pictures) {
    if (v.hidden) return;
    if (![v isKindOfClass:NSClassFromString(@"SBHWidgetContainerView")]) {
        for (UIView *s in v.subviews) MWidgets(s, pictures);
        return;
    }
    if (!v.window || !CGRectIntersectsRect([v convertRect:v.bounds toView:nil], v.window.bounds)) return;
    // The view around it has the round corners, and in a stack shows only this one.
    while (v.superview.superview && CGSizeEqualToSize(v.superview.bounds.size, v.bounds.size)) v = v.superview;
    UIView *picture = [v snapshotViewAfterScreenUpdates:NO];
    if (!picture) return;
    picture.frame = v.frame;
    picture.userInteractionEnabled = NO;
    [v.superview insertSubview:picture aboveSubview:v];
    [pictures addObject:picture];
}

static UIWindow *mCover;

// A picture of the app, over everything.
static UIView *MCover(void) {
    UIView *shot = [UIScreen.mainScreen snapshotViewAfterScreenUpdates:NO];
    if (!shot) return nil;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen) { scene = (UIWindowScene *)s; break; }
    if (!scene) return nil;
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.frame = UIScreen.mainScreen.bounds;
    w.windowLevel = UIWindowLevelStatusBar + 1;
    w.userInteractionEnabled = NO;
    shot.frame = w.bounds;
    [w addSubview:shot];
    w.hidden = NO;
    mCover = w;
    return shot;
}

static void MCloseApp(UIView *shot) {
    UIWindow *w = mCover;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ w.hidden = YES; if (mCover == w) mCover = nil; }];
    MAnimate(shot.layer, @"transform.scale", @1, @0.001, MSeconds(), NO);
    // Fades only once it is on its way: from 40 % of the time on.
    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = @[ @1, @1, @0 ];
    fade.keyTimes = @[ @0, @0.4, @1 ];
    fade.timingFunctions = @[ MEase(), MEase() ];
    fade.duration = MSeconds();
    [shot.layer addAnimation:fade forKey:@"okasikit.motion.opacity"];
    // The animations end a frame or two before the window is gone; without this the
    // app would flash up in full size.
    shot.layer.opacity = 0;
    [CATransaction commit];
}

static long long MPlace(SBMainDisplayLayoutState *s) {
    return [s isKindOfClass:%c(SBMainDisplayLayoutState)] ? [s unlockedEnvironmentMode] : 0;   // other screens have states of their own
}

%group ClassicMotion
%hook SBFluidSwitcherViewController
- (void)performTransitionWithContext:(SBWorkspaceApplicationSceneTransitionContext *)c animated:(BOOL)animated completion:(id)done {
    long long from = MPlace([c previousLayoutState]), to = MPlace([c layoutState]), source = [[c request] source];
    // 1: an icon, 19: a widget, 20: the Home button. A swipe up on phones without
    // a Home button moves the app with the finger; that stays iOS's.
    BOOL open = animated && from == 1 && to == 3 && (source == 1 || source == 19);
    BOOL close = animated && from == 3 && to == 1 && source == 20;
    if (!OKClassicMotionActive() || (!open && !close)) { %orig; return; }
    UIView *shot = close ? MCover() : nil;
    if (close && !shot) { %orig; return; }
    NSMapTable *was = open ? MHomeViews() : nil;
    NSMutableArray<UIView *> *widgets = [NSMutableArray array];
    if (open) MWidgets(MRoot().view, widgets);
    %orig(c, NO, done);
    if (close) { MCloseApp(shot); MIcons(YES); return; }
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ for (UIView *v in widgets) [v removeFromSuperview]; }];
    for (UIView *v in [self visibleItemContainers].allValues) if (!v.hidden && v.window && CGRectIntersectsRect([v convertRect:v.bounds toView:nil], v.window.bounds)) MOpenApp(v);
    MHold(was);
    MIcons(NO);
    [CATransaction commit];
}
%end

// The last step of every unlock, however it was asked for. The lock screen slides
// away at the same time.
%hook SBLockScreenManager
- (BOOL)_finishUIUnlockFromSource:(int)source withOptions:(id)options {
    BOOL was = [self isUILocked], ok = %orig;
    if (OKClassicMotionActive() && was) MIcons(YES);
    return ok;
}
%end
%end

void OKClassicMotionInit(NSMutableDictionary *features) {
    mLog = os_log_create("com.okasi.okasikit", "motion");
    #define MHas(c, s, t) OKHasMethod(mLog, c, @selector(s), NO, t)
    if (!MHas(@"SBFluidSwitcherViewController", performTransitionWithContext:animated:completion:, "v@B@")
        || !MHas(@"SBFluidSwitcherViewController", visibleItemContainers, "@")
        || !MHas(@"SBWorkspaceApplicationSceneTransitionContext", layoutState, "@")
        || !MHas(@"SBWorkspaceApplicationSceneTransitionContext", previousLayoutState, "@")
        || !MHas(@"SBWorkspaceApplicationSceneTransitionContext", request, "@")
        || !MHas(@"SBMainDisplayLayoutState", unlockedEnvironmentMode, "q")
        || !MHas(@"SBMainWorkspaceTransitionRequest", source, "q")
        || !OKHasMethod(mLog, @"SBIconController", @selector(sharedInstance), YES, "@")
        || !MHas(@"SBIconController", iconManager, "@")
        || !MHas(@"SBHIconManager", rootFolderController, "@")
        || !MHas(@"SBRootFolderController", dockListView, "@")
        || !MHas(@"SBFolderController", currentIconListView, "@")
        || !MHas(@"SBFolderController", innerFolderController, "@")
        || !MHas(@"SBLockScreenManager", isUILocked, "B")
        || !MHas(@"SBLockScreenManager", _finishUIUnlockFromSource:withOptions:, "Bi@")) return;
    %init(ClassicMotion);
    mHooked = YES;
    features[@"classicMotion"] = @YES;
    mOn = OKBool(OKReadPrefs(), @"classicAnimations");
    int t;
    notify_register_dispatch(OK_NOTIFY_APPLY, &t, dispatch_get_main_queue(), ^(int _) { mOn = OKBool(OKReadPrefs(), @"classicAnimations"); });
}
