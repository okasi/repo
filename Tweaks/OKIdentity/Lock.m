// A locked container keeps a cover over the app until SpringBoard has asked for Touch ID, Face ID or the
// passcode, however the app was opened: icon, app switcher, notification or link. The cover goes up as the app
// leaves the screen, so its picture in the app switcher shows nothing either. SpringBoard does the asking
// because an app needs its developer's permission text for Face ID.
#import "Identity.h"
#import <UIKit/UIKit.h>
#include <notify.h>
#import "../../Shared/OKContainersState.h"

static NSString *lBid, *lName;
static int lToken = NOTIFY_TOKEN_INVALID;      // OKUnlockedName
static BOOL lLocked, lOpen, lRefused, lAsked;
static NSMutableArray<UIWindow *> *lCovers;

static uint64_t LState(void) { uint64_t v = 0; notify_get_state(lToken, &v); return v; }

static void LLoad(void) {
    NSDictionary *app = OKContainersLoad()[@"apps"][lBid], *c = OKContainer(app, app[@"active"]);
    lLocked = [c[@"lock"] boolValue] && OKBool(OKReadPrefs(), @"containersEnabled");
    lName = [app[@"active"] length] ? c[@"name"] : nil;
}

static void LAsk(void) {
    if (lAsked) return;
    lAsked = YES;
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID && notify_register_check(OK_NOTIFY_CONT_UNLOCK, &token) != NOTIFY_STATUS_OK) return;
    notify_set_state(token, OKReadyValue(lBid));
    notify_post(OK_NOTIFY_CONT_UNLOCK);
}

static UIViewController *LPage(void) {
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    vc.view.accessibilityViewIsModal = YES;
    UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:44 weight:UIImageSymbolWeightMedium]]];
    lock.tintColor = UIColor.secondaryLabelColor;
    UILabel *title = [UILabel new];
    title.text = lName.length ? [NSString stringWithFormat:@"“%@” is locked", lName] : @"Locked";
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    title.numberOfLines = 0;
    title.textAlignment = NSTextAlignmentCenter;
    UIButton *open = [UIButton buttonWithType:UIButtonTypeSystem];
    [open setTitle:@"Unlock" forState:UIControlStateNormal];
    open.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [open addAction:[UIAction actionWithHandler:^(UIAction *a) { lRefused = NO; lAsked = NO; LAsk(); }] forControlEvents:UIControlEventTouchUpInside];
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[ lock, title, open ]];
    s.axis = UILayoutConstraintAxisVertical;
    s.alignment = UIStackViewAlignmentCenter;
    s.spacing = 16;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:s];
    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[ [s.centerXAnchor constraintEqualToAnchor:g.centerXAnchor], [s.centerYAnchor constraintEqualToAnchor:g.centerYAnchor],
                                               [s.widthAnchor constraintLessThanOrEqualToAnchor:g.widthAnchor constant:-48] ]];
    return vc;
}

static void LUpdate(void) {
    if (!lLocked || lOpen) {
        for (UIWindow *w in lCovers) w.hidden = YES;
        [lCovers removeAllObjects];
        return;
    }
    if (!lCovers) lCovers = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        BOOL has = NO;
        for (UIWindow *w in lCovers) has = has || w.windowScene == scene;
        if (has) continue;
        [((UIWindowScene *)scene).windows makeObjectsPerformSelector:@selector(endEditing:) withObject:@YES];   // the keyboard would be on top
        UIWindow *w = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
        w.windowLevel = 1e7;
        w.rootViewController = LPage();
        w.hidden = NO;
        [lCovers addObject:w];
    }
}

static void LCheck(BOOL ask) {
    if (!lLocked) { LUpdate(); return; }
    uint64_t v = LState();
    if (v == 1) { lOpen = YES; notify_set_state(lToken, 0); }   // once
    LUpdate();
    if (ask && !lOpen && !lRefused) LAsk();
}

void OKLockInit(NSString *bid) {
    lBid = bid;
    LLoad();
    if (notify_register_dispatch(OKUnlockedName(bid).UTF8String, &lToken, dispatch_get_main_queue(), ^(int t) {
            uint64_t v = LState();
            lAsked = NO;
            if (v == 2) lRefused = YES;
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) LCheck(NO);
        }) != NOTIFY_STATUS_OK) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // Before anything is drawn, and for every further window of an app.
    for (NSNotificationName n in @[ UIApplicationDidFinishLaunchingNotification, UISceneWillConnectNotification, UISceneWillEnterForegroundNotification ])
        [nc addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { LCheck(NO); }];
    [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *x) { LLoad(); LCheck(NO); }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *x) { LCheck(YES); }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *x) {
        LLoad();
        lOpen = lRefused = lAsked = NO;
        if (lLocked) notify_set_state(lToken, 0);
        LUpdate();   // now, so it's in the picture iOS takes
    }];
}
