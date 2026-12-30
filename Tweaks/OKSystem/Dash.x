// The red dot at the top of the screen while the web dashboard shows it to someone, or someone uses the iPhone through it.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/message.h>
#import "../../Shared/OKDash.h"

static UIWindow *dWindow;

static void DShow(BOOL on) {
    if (!on) { dWindow.hidden = YES; dWindow = nil; return; }
    if (dWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen) { scene = (UIWindowScene *)s; break; }
    dWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] init];
    dWindow.windowLevel = UIWindowLevelAlert + 100;
    dWindow.userInteractionEnabled = NO;
    dWindow.backgroundColor = UIColor.clearColor;
    // Also over the Lock Screen.
    if ([dWindow respondsToSelector:@selector(_setSecure:)]) ((void (*)(id, SEL, BOOL))objc_msgSend)(dWindow, @selector(_setSecure:), YES);
    CGSize screen = UIScreen.mainScreen.bounds.size;
    dWindow.frame = CGRectMake(0, 0, screen.width, 80);
    dWindow.hidden = NO;
    // Right of the clock, or under the notch or island where the clock isn't in the middle.
    CGFloat top = dWindow.safeAreaInsets.top;
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 9, 9)];
    dot.center = top > 24 ? CGPointMake(screen.width / 2, top + 3) : CGPointMake(screen.width / 2 + 42, 10);
    dot.backgroundColor = [UIColor colorWithRed:1 green:0.23 blue:0.19 alpha:1];
    dot.layer.cornerRadius = 4.5;
    dot.layer.borderWidth = 1;   // visible on red, too
    dot.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
    [dWindow addSubview:dot];
}

static void DUpdate(int token) {
    uint64_t viewers = 0;
    DShow(notify_get_state(token, &viewers) == NOTIFY_STATUS_OK && viewers > 0);
}

void OKDashInit(void) {
    int token;
    if (notify_register_dispatch(OK_NOTIFY_VIEWERS, &token, dispatch_get_main_queue(), ^(int t) { DUpdate(t); }) != NOTIFY_STATUS_OK) return;
    // Someone may have kept watching through a respring; windows work a moment after launch.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DUpdate(token); });
}
