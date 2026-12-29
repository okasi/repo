// Containers on the Home Screen. Each container of an app has its own icon: a web clip that belongs to the
// app (applicationBundleIdentifier, as Shortcuts' icons have), so SpringBoard itself opens the app from it.
// Before it does, the app is switched to that icon's container; the app's own icon opens Default.
// Deleting a container's icon deletes the container, as with any app.
//
// SpringBoard also asks for Touch ID, Face ID or the passcode for locked containers, gives temporary ones
// empty data when their app closes, and opens an app only once its container's VPN or proxy is in force.

#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <os/log.h>
#import <os/lock.h>
#include <notify.h>
#import "../../Shared/OKContainersState.h"
#import "../../Shared/OKHook.h"

typedef struct { CGSize size; double scale; double cornerRadius; } OKIconImageInfo;   // SBIconImageInfo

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
@interface UIWebClip : NSObject
@property (copy) NSString *identifier;
@property (retain, nonatomic) NSURL *pageURL;
@property (copy, nonatomic) NSString *title;
@property (copy, nonatomic) NSString *applicationBundleIdentifier;
+ (instancetype)webClipWithIdentifier:(NSString *)identifier;
+ (NSString *)webClipsDirectoryPath;
+ (NSString *)pathForWebClipWithIdentifier:(NSString *)identifier;
- (void)setIconImage:(UIImage *)image isPrecomposed:(BOOL)precomposed;
- (BOOL)createOnDisk;
- (BOOL)updateOnDisk;
- (BOOL)removeFromDisk;
@end
@interface SBIcon : NSObject
- (UIImage *)generateIconImageWithInfo:(OKIconImageInfo)info;
- (UIImage *)unmaskedIconImageWithInfo:(OKIconImageInfo)info;
- (void)reloadIconImage;
@end
@interface SBHBookmark : NSObject
- (UIWebClip *)webClip;
@end
@interface SBHBookmarkIcon : SBIcon
- (UIWebClip *)webClip;
@end
@interface SBIconView : UIView
- (SBIcon *)icon;
- (NSString *)applicationBundleIdentifierForShortcuts;
@end
@interface SBHIconModel : NSObject
- (void)installedWebClipsDidChange;
- (SBHBookmarkIcon *)bookmarkIconForWebClipIdentifier:(NSString *)identifier;
- (void)updateExistingBookmarkIcon:(SBHBookmarkIcon *)icon forUpdatedWebClip:(UIWebClip *)clip;
- (SBIcon *)applicationIconForBundleIdentifier:(NSString *)bid;
@end
@interface SBHIconManager : NSObject
- (void)addNewIconToDesignatedLocation:(SBIcon *)icon options:(NSUInteger)options;
@end
@interface SBIconController : UIViewController
- (SBHIconManager *)iconManager;
+ (instancetype)sharedInstance;
- (SBHIconModel *)model;
@end
@interface SBApplicationProcessState : NSObject
- (BOOL)isRunning;
@end
@interface SBApplication : NSObject
- (SBApplicationProcessState *)processState;
- (NSString *)bundleIdentifier;
- (void)flushSnapshotsForAllScenes;
- (void)_didExitWithContext:(id)context;
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openSensitiveURL:(NSURL *)url withOptions:(NSDictionary *)options;
@end
@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (SBApplication *)applicationWithBundleIdentifier:(NSString *)bid;
@end
@interface FBSSystemService : NSObject
+ (instancetype)sharedService;
- (void)terminateApplication:(NSString *)bid forReason:(long long)reason andReport:(BOOL)report withDescription:(NSString *)desc;
@end
@interface UIApplication (OKLaunch)
- (BOOL)launchApplicationWithIdentifier:(NSString *)bid suspended:(BOOL)suspended;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSString *applicationType;
@property (readonly) NSString *localizedName;
@end

#define OK_SHORTCUT_TYPE @"com.okasi.okasikit.containers"
#define OK_RENAME_TYPE   @"com.okasi.okasikit.container-rename"
#define OK_SETTINGS_TYPE @"com.okasi.okasikit.container-settings"
#define OK_CLIP_PREFIX   @"okasikit-"      // web clip identifier: this and the container's id
#define SWITCH_TIMEOUT   8.0
#define EXIT_TIMEOUT     7.0               // iOS gives an app 5 s to close
#define UNLOCK_TIMEOUT   20                // an app that hasn't opened by then asks again

static os_log_t cLog;
static BOOL cEnabled;
static NSString *cSwitching;                               // the app a switch is going on for
static BOOL cGone;                                         // OkasiKit is being uninstalled
static BOOL cSyncing;                                      // icons going away now aren't the user deleting them
static NSDictionary<NSString *, SBIcon *> *cAppIcons;      // the icons to copy; read off the main thread too, so only through these
static os_unfair_lock cIconLock = OS_UNFAIR_LOCK_INIT;
static SBIcon *CAppIcon(NSString *bid) {
    os_unfair_lock_lock(&cIconLock);
    SBIcon *i = bid ? cAppIcons[bid] : nil;
    os_unfair_lock_unlock(&cIconLock);
    return i;
}
static void CSetAppIcons(NSDictionary *icons) {
    os_unfair_lock_lock(&cIconLock);
    NSDictionary *old = cAppIcons;
    cAppIcons = icons;
    os_unfair_lock_unlock(&cIconLock);
    (void)old;   // let go of after the lock
}
static NSMutableDictionary<NSString *, NSNumber *> *cTokens;   // by the notification's name

#pragma mark - State

static NSDictionary *CApp(NSString *bid) { return bid.length ? OKContainersLoad()[@"apps"][bid] : nil; }

static NSArray<NSDictionary *> *CLive(NSDictionary *app) {
    return [app[@"containers"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *c, id b) { return ![c[@"deleted"] boolValue]; }]];
}

static NSDictionary *CContainer(NSString *bid, NSString *cid) {
    for (NSDictionary *c in CLive(CApp(bid))) if ([c[@"id"] isEqual:cid]) return c;
    return nil;
}

static NSString *CName(NSDictionary *c) { return [c[@"name"] length] ? c[@"name"] : @"Unnamed"; }

// The container a web clip opens, or nil for any other web clip.
static NSString *CClipID(UIWebClip *clip) {
    NSString *i = clip.identifier;
    return [i hasPrefix:OK_CLIP_PREFIX] ? [i substringFromIndex:OK_CLIP_PREFIX.length] : nil;
}

static UIWebClip *CIconClip(SBIcon *icon) {
    if (![icon isKindOfClass:%c(SBHBookmarkIcon)]) return nil;
    UIWebClip *clip = [(SBHBookmarkIcon *)icon webClip];
    return CClipID(clip) ? clip : nil;
}

static BOOL CSave(NSString *bid, void (^edit)(NSMutableDictionary *app)) {
    NSMutableDictionary *state = OKContainersLoad();
    NSMutableDictionary *app = state[@"apps"][bid] ?: [@{ @"active": @"", @"containers": [NSMutableArray array] } mutableCopy];
    edit(app);
    state[@"apps"][bid] = app;
    BOOL ok = OKContainersSave(state);
    if (!ok) os_log_error(cLog, "could not save container state");
    return ok;
}

// Is anything about this app ours to look after?
static BOOL CManaged(NSString *bid) {
    NSDictionary *app = CApp(bid);
    return CLive(app).count || [app[@"def"] count];
}

static int CToken(NSString *name) {
    int token = NOTIFY_TOKEN_INVALID;
    NSNumber *t = cTokens[name];
    if (t) return t.intValue;
    if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return NOTIFY_TOKEN_INVALID;
    cTokens[name] = @(token);
    return token;
}

static uint64_t CState(NSString *name) {
    uint64_t v = 0;
    int token = CToken(name);
    if (token != NOTIFY_TOKEN_INVALID) notify_get_state(token, &v);
    return v;
}

// What containermanagerd says it opens this app with (0: it hasn't said).
static uint64_t CInPlace(NSString *bid) { return CState(OKReadyName(bid)); }

// Is the app held to the connection its active container should have?
static BOOL CNetInPlace(NSString *bid) {
    NSDictionary *app = CApp(bid);
    if (!OKNetUsed(app)) return YES;
    NSString *cid = app[@"active"];
    NSDictionary *c = OKContainer(app, cid);
    return CState(OKNetReadyName(bid)) == OKNetReadyValue(OKNetID(bid, cid), cEnabled && OKNetHas(c) ? c[@"net"] : nil);
}

// Does opening it have to go through CUse? Also just after its last container was deleted, until it has Default back.
static BOOL CGated(NSString *bid) { return CManaged(bid) || CInPlace(bid) > 1; }

// Empty a temporary container that has been used. Its app must not be running.
static void CRenewUsed(NSMutableDictionary *app, NSString *cid) {
    for (NSMutableDictionary *c in app[@"containers"])
        if ([c[@"id"] isEqual:cid] && [c[@"temp"] boolValue] && ![c[@"fresh"] boolValue]) OKRenew(app, c);
}

#pragma mark - Alerts

static UIViewController *CTop(void) {
    UIWindow *win = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) { win = w; break; }
        if (win) break;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (!win) for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { win = w; break; }   // SpringBoard's own windows
#pragma clang diagnostic pop
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static void CPresent(UIAlertController *alert, UIView *source) {
    UIViewController *vc = CTop();
    if (!vc) return;
    if (alert.popoverPresentationController) {
        alert.popoverPresentationController.sourceView = source ?: vc.view;
        alert.popoverPresentationController.sourceRect = (source ?: vc.view).bounds;
    }
    [vc presentViewController:alert animated:YES completion:nil];
}

static void CTell(NSString *title, NSString *message) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    CPresent(a, nil);
}

#pragma mark - Switching

static BOOL CRunning(NSString *bid) {
    return [[[[%c(SBApplicationController) sharedInstance] applicationWithBundleIdentifier:bid] processState] isRunning];
}

static void CWaitExit(NSString *bid, CFAbsoluteTime start, void (^done)(BOOL ok)) {
    BOOL running = CRunning(bid);
    if (!running || CFAbsoluteTimeGetCurrent() - start > EXIT_TIMEOUT) { done(!running); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ CWaitExit(bid, start, done); });
}

// Close the app and wait until it's gone. The system service answers sooner than that, while the app may
// still be saving, and a launch then only finds the process that's on its way out.
static void CTerminate(NSString *bid, void (^done)(BOOL ok)) {
    if (!CRunning(bid)) { done(YES); return; }
    [[%c(FBSSystemService) sharedService] terminateApplication:bid forReason:1 andReport:NO withDescription:@"OkasiKit container switch"];
    CWaitExit(bid, CFAbsoluteTimeGetCurrent(), done);
}

// `store` is where the container's data is, "" for Default.
static void CWait(NSString *bid, NSString *store, CFAbsoluteTime start, void (^then)(BOOL data, BOOL net)) {
    uint64_t v = CInPlace(bid);
    BOOL late = CFAbsoluteTimeGetCurrent() - start > SWITCH_TIMEOUT;
    // Never said anything: its hook isn't loaded, and then every app has its Default data.
    BOOL data = v == OKReadyValue(store) || (late && !store.length && v == 0), net = data && CNetInPlace(bid);
    if (late || (data && net)) { then(data, net); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ CWait(bid, store, start, then); });
}

#pragma mark - Locked containers

typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef a);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef t, CFStringRef name, CFErrorRef *e);
@interface LAContext (OKPrivate)
- (void)setOptionPasscodeTitle:(NSString *)title;
- (void)setOptionAuthenticationTitle:(NSString *)title;
@end

static NSString *CAppName(NSString *bid) {
    return [(LSApplicationProxy *)[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] localizedName] ?: @"this app";
}

// Titles of our own need an entitlement; without it iOS refuses the whole question.
static BOOL CMayTitle(void) {
    static BOOL may;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SecTaskRef t = SecTaskCreateFromSelf(NULL);
        id v = t ? CFBridgingRelease(SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.private.CoreAuthentication.SPI"), NULL)) : nil;
        if (t) CFRelease(t);
        may = [v isEqual:@YES] && OKHasMethod(cLog, @"LAContext", @selector(setOptionPasscodeTitle:), NO, "v@")
                               && OKHasMethod(cLog, @"LAContext", @selector(setOptionAuthenticationTitle:), NO, "v@");
    });
    return may;
}

static void CAuth(NSString *bid, NSString *reason, void (^done)(BOOL ok)) {
    static LAContext *asking;
    [asking invalidate];
    LAContext *x = asking = [LAContext new];
    if (CMayTitle()) {
        [x setOptionPasscodeTitle:@"Enter iPhone passcode"];   // both would name SpringBoard
        [x setOptionAuthenticationTitle:CAppName(bid)];        // Touch ID's
    }
    NSError *e = nil;
    if (![x canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&e]) {
        os_log(cLog, "can't ask for the passcode: %{public}@", e);
        done(e.code == LAErrorPasscodeNotSet);   // removing it took the passcode
        return;
    }
    [x evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:reason reply:^(BOOL ok, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (!ok) os_log(cLog, "not unlocked: %{public}@", error); done(ok); });
    }];
}

static NSString *CReason(NSString *bid, NSDictionary *c) {
    NSString *name = [c[@"id"] length] ? CName(c) : CAppName(bid);
    return [NSString stringWithFormat:@"Open “%@”", name];
}

// 1 lets the app show itself, 2 doesn't (Tweaks/OKIdentity/Lock.m).
static void CGrant(NSString *bid, uint64_t v) {
    int token = CToken(OKUnlockedName(bid));
    if (token == NOTIFY_TOKEN_INVALID) return;
    notify_set_state(token, v);
    notify_post(OKUnlockedName(bid).UTF8String);
    if (v == 1) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, UNLOCK_TIMEOUT * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ notify_set_state(token, 0); });
}

// An app that came to the screen locked asks.
static void CUnlockAsked(uint64_t app) {
    if (!app) return;
    NSDictionary *apps = OKContainersLoad()[@"apps"];
    for (NSString *bid in apps) {
        if (OKReadyValue(bid) != app) continue;
        NSDictionary *c = OKContainer(apps[bid], apps[bid][@"active"]);
        if (![c[@"lock"] boolValue]) { CGrant(bid, 1); return; }
        CAuth(bid, CReason(bid, c), ^(BOOL ok) { CGrant(bid, ok ? 1 : 2); });
        return;
    }
}

#pragma mark - Opening

// Run `then` once the app is certain to open with this container ("" is Default). If that can't be had it
// doesn't run: opening the wrong account, or without its VPN, is worse than not opening.
static void CSwitch(NSString *bid, NSString *cid, void (^then)(void)) {
    if (cSwitching) return;
    NSDictionary *app = CApp(bid), *c = OKContainer(app, cid);
    BOOL same = [app[@"active"] ?: @"" isEqual:cid];
    if (same && [c[@"temp"] boolValue] && !CRunning(bid)) same = NO;   // its data is from an earlier time
    uint64_t now = CInPlace(bid);
    same = same && (now == OKReadyValue(cid.length ? OKStore(c) : @"") || (!cid.length && now == 0));
    if (same && CNetInPlace(bid)) { then(); return; }

    cSwitching = bid;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    void (^failed)(NSString *, BOOL) = ^(NSString *why, BOOL net) {
        cSwitching = nil;
        os_log_error(cLog, "%{public}@ did not switch to %{public}@: %{public}@", bid, cid, why);
        CTell(@"Couldn't Open Container", net ? @"The app wasn't opened, because its VPN or proxy couldn't be put in place. Try again."
                                              : @"The app wasn't opened, because it could have shown another container's data. Try again.");
    };
    if (same) {   // only its connection isn't there yet
        notify_post(OK_NOTIFY_CONT_REQUEST);
        CWait(bid, cid.length ? OKStore(c) : @"", start, ^(BOOL data, BOOL net) {
            if (!data || !net) { failed(@"no connection rules", YES); return; }
            cSwitching = nil;
            then();
        });
        return;
    }
    CTerminate(bid, ^(BOOL closed) {
        if (!closed) { failed(@"still running", NO); return; }
        // The last picture of the app is the other container's.
        [[[%c(SBApplicationController) sharedInstance] applicationWithBundleIdentifier:bid] flushSnapshotsForAllScenes];
        __block NSString *store = @"";
        CSave(bid, ^(NSMutableDictionary *a) {
            CRenewUsed(a, a[@"active"]);
            CRenewUsed(a, cid);
            a[@"active"] = cid;
            for (NSMutableDictionary *cc in a[@"containers"]) {
                if (![cc[@"id"] isEqual:cid]) continue;
                store = OKStore(cc);
                if ([cc[@"temp"] boolValue]) cc[@"fresh"] = @NO;
            }
        });
        notify_post(OK_NOTIFY_CONT_REQUEST);
        CWait(bid, store, CFAbsoluteTimeGetCurrent(), ^(BOOL data, BOOL net) {
            if (!data || !net) { failed(data ? @"no connection rules" : @"not confirmed", data); return; }
            // iOS may have started the app ahead of time during the switch, with the old data.
            CTerminate(bid, ^(BOOL gone) {
                if (!gone) { failed(@"started again", NO); return; }
                os_log(cLog, "%{public}@ switched to %{public}@ in %.2f s", bid, cid.length ? cid : @"Default", CFAbsoluteTimeGetCurrent() - start);
                // The exit of the app that was just closed arrives now; it mustn't empty the container again.
                dispatch_async(dispatch_get_main_queue(), ^{ cSwitching = nil; });
                then();
            });
        });
    });
}

// An app with no containers any more, or with Containers off, can still be on the data of the one it had.
static void CDefault(NSString *bid, void (^then)(void)) {
    if (cGone || CInPlace(bid) <= 1) { then(); return; }
    cSwitching = bid;
    CWait(bid, @"", CFAbsoluteTimeGetCurrent(), ^(BOOL data, BOOL net) {
        if (data) { cSwitching = nil; then(); return; }
        // A containermanagerd that has started since says nothing about apps it finds no containers for, and
        // opens them with Default. One that hasn't looks again now.
        os_log(cLog, "%{public}@: not confirmed, opening Default", bid);
        notify_post(OK_NOTIFY_CONT_CHANGED);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            cSwitching = nil;
            int token = CToken(OKReadyName(bid));
            if (token != NOTIFY_TOKEN_INVALID) notify_set_state(token, 0);
            then();
        });
    });
}

static void CUse(NSString *bid, NSString *cid, void (^then)(void)) {
    if (cSwitching) return;
    NSDictionary *app = CApp(bid);
    if (cid.length && !cEnabled) { CTell(@"Containers Are Off", @"Turn them on in Settings → OkasiKit → Containers to open this one."); return; }
    if (cid.length && !CContainer(bid, cid)) { CTell(@"Container Not Found", @"This container no longer exists."); return; }
    if (!app || !cEnabled || cGone) { CDefault(bid, then); return; }
    NSDictionary *c = OKContainer(app, cid);
    if (![c[@"lock"] boolValue]) { CSwitch(bid, cid, then); return; }
    CAuth(bid, CReason(bid, c), ^(BOOL ok) {
        if (ok) CSwitch(bid, cid, ^{ CGrant(bid, 1); then(); });
    });
}

// The app has closed: a temporary container's data goes, and the app is back to Default.
static void CExited(NSString *bid) {
    if ([bid isEqual:cSwitching] || !cEnabled) return;   // the switch does it
    NSDictionary *app = CApp(bid), *c = [app[@"active"] length] ? OKContainer(app, app[@"active"]) : nil;
    if ([OKContainer(app, app[@"active"])[@"lock"] boolValue] && !CRunning(bid)) {
        int token = CToken(OKUnlockedName(bid));
        if (token != NOTIFY_TOKEN_INVALID) notify_set_state(token, 0);
    }
    if (![c[@"temp"] boolValue] || CRunning(bid)) return;
    CSave(bid, ^(NSMutableDictionary *a) { CRenewUsed(a, a[@"active"]); a[@"active"] = @""; });
    [[[%c(SBApplicationController) sharedInstance] applicationWithBundleIdentifier:bid] flushSnapshotsForAllScenes];
    os_log(cLog, "%{public}@ closed: temporary container %{public}@ emptied", bid, c[@"id"]);
    notify_post(OK_NOTIFY_CONT_REQUEST);
}

static void COpen(NSString *bid, NSString *cid) {
    CUse(bid, cid, ^{ [[UIApplication sharedApplication] launchApplicationWithIdentifier:bid suspended:NO]; });
}

#pragma mark - Icons

static SBHIconModel *CModel(void) { return [(SBIconController *)[%c(SBIconController) sharedInstance] model]; }

// Make the Home Screen's container icons match the containers there are. `removeAll` when OkasiKit is
// uninstalled; the containers keep their data then, and the icons come back with OkasiKit.
static void CSync(BOOL removeAll) {
    SBHIconModel *model = CModel();
    if (!model) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    Class WebClip = %c(UIWebClip);
    NSDictionary *apps = removeAll ? @{} : OKContainersLoad()[@"apps"];
    NSMutableDictionary<NSString *, SBIcon *> *icons = [NSMutableDictionary dictionary];
    NSMutableSet *want = [NSMutableSet set];
    NSMutableArray *added = [NSMutableArray array];
    BOOL changed = NO;
    for (NSString *bid in apps) {
        SBIcon *icon = [model applicationIconForBundleIdentifier:bid];
        if (!icon) {   // not installed, or not known yet: okctl decides, leave what's there
            for (NSDictionary *c in CLive(apps[bid])) [want addObject:[OK_CLIP_PREFIX stringByAppendingString:c[@"id"]]];
            continue;
        }
        icons[bid] = icon;
        for (NSDictionary *c in CLive(apps[bid])) {
            NSString *ident = [OK_CLIP_PREFIX stringByAppendingString:c[@"id"]];
            [want addObject:ident];
            if ([fm fileExistsAtPath:[WebClip pathForWebClipWithIdentifier:ident]]) {
                SBHBookmarkIcon *bi = [model bookmarkIconForWebClipIdentifier:ident];
                if (!bi || [bi.webClip.title isEqual:CName(c)]) continue;
                UIWebClip *clip = [WebClip webClipWithIdentifier:ident];
                clip.title = CName(c);
                if ([clip updateOnDisk]) [model updateExistingBookmarkIcon:bi forUpdatedWebClip:clip];
                continue;
            }
            UIWebClip *clip = [[WebClip alloc] init];
            clip.identifier = ident;
            clip.pageURL = [NSURL URLWithString:[@"okasikit-container:" stringByAppendingString:c[@"id"]]];
            clip.title = CName(c);
            clip.applicationBundleIdentifier = bid;
            // Shown only when the hook below isn't there (safe mode).
            CGFloat scale = UIScreen.mainScreen.scale;
            [clip setIconImage:[icon unmaskedIconImageWithInfo:(OKIconImageInfo){ CGSizeMake(60, 60), scale, 13.5 }] isPrecomposed:YES];
            if ([clip createOnDisk]) { changed = YES; [added addObject:ident]; }
            else os_log_error(cLog, "could not make the icon for %{public}@", c[@"id"]);
        }
    }
    CSetAppIcons(icons);
    for (NSString *f in [fm contentsOfDirectoryAtPath:[WebClip webClipsDirectoryPath] error:nil]) {
        NSString *ident = f.stringByDeletingPathExtension;
        if (![ident hasPrefix:OK_CLIP_PREFIX] || [want containsObject:ident]) continue;
        [[WebClip webClipWithIdentifier:ident] removeFromDisk];
        changed = YES;
    }
    if (!changed) return;
    cSyncing = YES;
    [model installedWebClipsDidChange];
    cSyncing = NO;
    // The model knows them now, but they only get a place by themselves at the next respring.
    for (NSString *ident in added) {
        SBHBookmarkIcon *icon = [model bookmarkIconForWebClipIdentifier:ident];
        if (icon) [[(SBIconController *)[%c(SBIconController) sharedInstance] iconManager] addNewIconToDesignatedLocation:icon options:0];
    }
}

#pragma mark - The Containers menu

static void CRename(NSString *bid, NSString *cid) {
    NSDictionary *c = CContainer(bid, cid);
    if (!c) return;
    UIAlertController *r = [UIAlertController alertControllerWithTitle:@"Rename" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [r addTextFieldWithConfigurationHandler:^(UITextField *t) { t.text = c[@"name"]; t.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [r addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [r addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *y) {
        NSString *name = [r.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!name.length) return;
        CSave(bid, ^(NSMutableDictionary *a) { for (NSMutableDictionary *cc in a[@"containers"]) if ([cc[@"id"] isEqual:cid]) cc[@"name"] = name; });
        CSync(NO);
    }]];
    CPresent(r, nil);
}

static void CDelete(NSString *bid, NSString *cid) {
    void (^edit)(void) = ^{
        CSave(bid, ^(NSMutableDictionary *a) {
            for (NSMutableDictionary *cc in a[@"containers"]) if ([cc[@"id"] isEqual:cid]) cc[@"deleted"] = @YES;
            if ([a[@"active"] isEqual:cid]) a[@"active"] = @"";
        });
        notify_post(OK_NOTIFY_CONT_REQUEST);
        CSync(NO);
    };
    if ([CApp(bid)[@"active"] isEqual:cid]) CTerminate(bid, ^(BOOL ok) {   // it's using that data
        if (ok) { edit(); return; }
        CSync(NO);   // the icon back, if that's what was deleted
        CTell(@"Couldn't Delete Container", @"The app didn't close. Close it in the app switcher and try again.");
    });
    else edit();
}

// The container's page in Settings: lock, temporary, identity, VPN or proxy.
static void CSettings(NSString *bid, NSString *cid) {
    // Settings lists the apps we have something for.
    if (!CManaged(bid)) CSave(bid, ^(NSMutableDictionary *a) { a[@"def"] = [@{ @"shown": @YES } mutableCopy]; });
    NSString *url = [@"prefs:root=OkasiKit&path=containers" stringByAppendingFormat:@"/%@", OKNetID(bid, cid)];
    [[%c(LSApplicationWorkspace) defaultWorkspace] openSensitiveURL:[NSURL URLWithString:url] withOptions:nil];
}

static void CNew(NSString *bid) {
    NSString *app = [(LSApplicationProxy *)[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] localizedName];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Container" message:@"Adds another icon for this app to the Home Screen, with its own empty data. The app you have stays as it is.\n\nA temporary one is erased every time the app closes." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.placeholder = @"Name";
        t.autocapitalizationType = UITextAutocapitalizationTypeWords;
        t.clearButtonMode = UITextFieldViewModeWhileEditing;
        if (app.length) t.text = [NSString stringWithFormat:@"%@ %lu", app, (unsigned long)CLive(CApp(bid)).count + 2];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    void (^add)(BOOL) = ^(BOOL temporary) {
        NSString *name = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        CSave(bid, ^(NSMutableDictionary *s) {
            NSMutableDictionary *c = [@{ @"id": NSUUID.UUID.UUIDString, @"name": name.length ? name : @"Container", @"created": @NO, @"own": @YES } mutableCopy];
            if (temporary) c[@"temp"] = c[@"fresh"] = @YES;
            [s[@"containers"] addObject:c];
        });
        notify_post(OK_NOTIFY_CONT_REQUEST);
        CSync(NO);
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { add(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Add Temporary" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { add(YES); }]];
    CPresent(a, nil);
}

static void CPick(NSString *bid, UIView *source, NSString *title, NSString *message, UIAlertActionStyle style, void (^picked)(NSDictionary *c)) {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *c in CLive(CApp(bid))) [s addAction:[UIAlertAction actionWithTitle:CName(c) style:style handler:^(UIAlertAction *x) { picked(c); }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    CPresent(s, source);
}

static void CShow(NSString *bid, UIView *source) {
    NSArray *live = CLive(CApp(bid));
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Containers" message:live.count ? @"Each container has its own icon and its own copy of this app's data. One is open at a time." : @"Another copy of this app with its own data and icon, or a lock, VPN or proxy for the one you have." preferredStyle:UIAlertControllerStyleActionSheet];
    if (live.count) [s addAction:[UIAlertAction actionWithTitle:@"Open Default" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { COpen(bid, @""); }]];
    for (NSDictionary *c in live)
        [s addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Open “%@”", CName(c)] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { COpen(bid, c[@"id"]); }]];
    [s addAction:[UIAlertAction actionWithTitle:@"New Container…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { CNew(bid); }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Lock, VPN and More…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { CSettings(bid, @""); }]];
    if (live.count) [s addAction:[UIAlertAction actionWithTitle:@"Rename…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CPick(bid, source, @"Rename Container", nil, UIAlertActionStyleDefault, ^(NSDictionary *c) { CRename(bid, c[@"id"]); });
    }]];
    if (live.count) [s addAction:[UIAlertAction actionWithTitle:@"Delete…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        CPick(bid, source, @"Delete Container", @"Deletes the container's icon and permanently erases the app data inside it.", UIAlertActionStyleDestructive, ^(NSDictionary *c) {
            UIAlertController *confirm = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete “%@”?", CName(c)] message:@"This can't be undone." preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *y) { CDelete(bid, c[@"id"]); }]];
            CPresent(confirm, source);
        });
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    CPresent(s, source);
}

static BOOL CIsUserApp(NSString *bid) {
    if (!bid.length) return NO;
    return [[(LSApplicationProxy *)[%c(LSApplicationProxy) applicationProxyForIdentifier:bid] applicationType] isEqualToString:@"User"];
}

#pragma mark - Hooks

%group Containers

%hook SBIconView
- (NSArray *)applicationShortcutItems {
    NSArray *items = %orig;
    if (!cEnabled) return items;
    UIWebClip *clip = CIconClip([self icon]);
    NSString *bid = clip ? clip.applicationBundleIdentifier : [self applicationBundleIdentifierForShortcuts];
    if (!CIsUserApp(bid)) return items;
    SBSApplicationShortcutItem *(^make)(NSString *, NSString *, NSString *) = ^(NSString *type, NSString *title, NSString *symbol) {
        SBSApplicationShortcutItem *item = [[%c(SBSApplicationShortcutItem) alloc] init];
        item.type = type;
        item.localizedTitle = title;
        item.bundleIdentifierToLaunch = bid;
        if ([%c(SBSApplicationShortcutSystemIcon) instancesRespondToSelector:@selector(initWithSystemImageName:)])
            item.icon = [[%c(SBSApplicationShortcutSystemIcon) alloc] initWithSystemImageName:symbol];
        return item;
    };
    if (clip) return [(items ?: @[]) arrayByAddingObjectsFromArray:@[ make(OK_RENAME_TYPE, @"Rename", @"pencil"), make(OK_SETTINGS_TYPE, @"Lock, VPN and More", @"slider.horizontal.3") ]];
    SBSApplicationShortcutItem *item = make(OK_SHORTCUT_TYPE, @"Containers", @"square.stack.3d.up");
    NSUInteger n = CLive(CApp(bid)).count;
    if (n) item.localizedSubtitle = [NSString stringWithFormat:@"%lu more", (unsigned long)n];
    return [(items ?: @[]) arrayByAddingObject:item];
}

+ (void)activateShortcut:(SBSApplicationShortcutItem *)item withBundleIdentifier:(NSString *)bid forIconView:(SBIconView *)iconView {
    UIWebClip *clip = CIconClip([iconView icon]);
    BOOL menu = [item.type isEqualToString:OK_SHORTCUT_TYPE], rename = [item.type isEqualToString:OK_RENAME_TYPE], settings = [item.type isEqualToString:OK_SETTINGS_TYPE];
    if (menu || ((rename || settings) && clip)) {
        NSString *app = clip.applicationBundleIdentifier ?: bid;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (rename) CRename(app, CClipID(clip));
            else if (settings) CSettings(app, CClipID(clip));
            else CShow(app, iconView);
        });
        return;
    }
    // One of the app's own shortcuts: it opens the app, so it needs Default like the icon it's on.
    if (!clip && ![item.type hasPrefix:@"com.okasi."] && ![item.type hasPrefix:@"com.apple.springboardhome."] && CGated(bid)) {
        CUse(bid, @"", ^{ %orig; });
        return;
    }
    %orig;
}
%end

%hook SBBookmark
- (BOOL)icon:(id)icon launchFromLocation:(id)location context:(id)context {
    UIWebClip *clip = [(SBHBookmark *)self webClip];
    NSString *cid = CClipID(clip);
    if (!cid) return %orig;
    CUse(clip.applicationBundleIdentifier, cid, ^{ %orig; });
    return YES;
}
%end

%hook SBApplication
- (BOOL)icon:(id)icon launchFromLocation:(id)location context:(id)context {
    NSString *bid = [self bundleIdentifier];
    if (!CGated(bid)) return %orig;
    CUse(bid, @"", ^{ %orig; });
    return YES;
}
- (void)_didExitWithContext:(id)context {
    %orig;
    NSString *bid = [self bundleIdentifier];
    if (bid) dispatch_async(dispatch_get_main_queue(), ^{ CExited(bid); });
}
%end

%hook SBHBookmark
// Always the app's own icon as it looks now, theme and updates included.
- (UIImage *)icon:(id)icon imageWithInfo:(OKIconImageInfo)info {
    UIWebClip *clip = [self webClip];
    SBIcon *app = CClipID(clip) ? CAppIcon(clip.applicationBundleIdentifier) : nil;
    return [app generateIconImageWithInfo:info] ?: %orig;
}
- (UIImage *)icon:(id)icon unmaskedImageWithInfo:(OKIconImageInfo)info {
    UIWebClip *clip = [self webClip];
    SBIcon *app = CClipID(clip) ? CAppIcon(clip.applicationBundleIdentifier) : nil;
    return [app unmaskedIconImageWithInfo:info] ?: %orig;
}
// The user deleted the icon (CSync's removals don't come through here).
- (BOOL)iconCompleteUninstall:(id)icon {
    UIWebClip *clip = [self webClip];
    NSString *cid = CClipID(clip), *bid = clip.applicationBundleIdentifier;
    BOOL r = %orig;
    if (cid && !cSyncing && !cGone) {
        os_log(cLog, "%{public}@: icon of %{public}@ deleted", bid, cid);
        CDelete(bid, cid);
    }
    return r;
}
%end

%hook SBHBookmarkIcon
- (NSString *)uninstallAlertTitle {
    UIWebClip *clip = [self webClip];
    return CClipID(clip) ? [NSString stringWithFormat:@"Delete “%@”?", clip.title] : %orig;
}
- (NSString *)uninstallAlertBody {
    if (!CClipID([self webClip])) return %orig;
    return @"Deleting this container also permanently erases the app data inside it.";
}
%end

%end

void OKContainersInit(NSMutableDictionary *features) {
    cLog = os_log_create("com.okasi.okasikit", "containers");
#define CHas(cls, sel, types) OKHasMethod(cLog, cls, @selector(sel), NO, types)
#define CHasClass(cls, sel, types) OKHasMethod(cLog, cls, @selector(sel), YES, types)
    if (!(CHas(@"SBIconView", applicationShortcutItems, "@")
        && CHasClass(@"SBIconView", activateShortcut:withBundleIdentifier:forIconView:, "v@@@")
        && CHas(@"SBIconView", applicationBundleIdentifierForShortcuts, "@")
        && CHas(@"SBIconView", icon, "@")
        && CHas(@"SBSApplicationShortcutItem", setBundleIdentifierToLaunch:, "v@")
        && CHas(@"SBBookmark", icon:launchFromLocation:context:, "B@@@")
        && CHas(@"SBApplication", icon:launchFromLocation:context:, "B@@@")
        && CHas(@"SBApplication", bundleIdentifier, "@")
        && CHas(@"SBApplication", processState, "@")
        && CHas(@"SBApplicationProcessState", isRunning, "B")
        && CHas(@"SBApplication", _didExitWithContext:, "v@")
        && CHasClass(@"LSApplicationWorkspace", defaultWorkspace, "@")
        && CHas(@"LSApplicationWorkspace", openSensitiveURL:withOptions:, "B@@")
        && CHas(@"SBApplication", flushSnapshotsForAllScenes, "v")
        && CHasClass(@"SBApplicationController", sharedInstance, "@")
        && CHas(@"SBApplicationController", applicationWithBundleIdentifier:, "@@")
        && CHas(@"SBHBookmark", webClip, "@")
        && CHas(@"SBHBookmark", icon:imageWithInfo:, "@@{")
        && CHas(@"SBHBookmark", icon:unmaskedImageWithInfo:, "@@{")
        && CHas(@"SBHBookmark", iconCompleteUninstall:, "B@")
        && CHas(@"SBHBookmarkIcon", webClip, "@")
        && CHas(@"SBHBookmarkIcon", uninstallAlertTitle, "@")
        && CHas(@"SBHBookmarkIcon", uninstallAlertBody, "@")
        && CHas(@"SBIcon", generateIconImageWithInfo:, "@{")
        && CHas(@"SBIcon", unmaskedIconImageWithInfo:, "@{")
        && CHasClass(@"SBIconController", sharedInstance, "@")
        && CHas(@"SBIconController", model, "@")
        && CHas(@"SBIconController", iconManager, "@")
        && CHas(@"SBHIconManager", addNewIconToDesignatedLocation:options:, "v@Q")
        && CHas(@"SBHIconModel", installedWebClipsDidChange, "v")
        && CHas(@"SBHIconModel", bookmarkIconForWebClipIdentifier:, "@@")
        && CHas(@"SBHIconModel", updateExistingBookmarkIcon:forUpdatedWebClip:, "v@@")
        && CHas(@"SBHIconModel", applicationIconForBundleIdentifier:, "@@")
        && CHas(@"UIWebClip", setPageURL:, "v@")
        && CHasClass(@"UIWebClip", webClipWithIdentifier:, "@@")
        && CHasClass(@"UIWebClip", webClipsDirectoryPath, "@")
        && CHasClass(@"UIWebClip", pathForWebClipWithIdentifier:, "@@")
        && CHas(@"UIWebClip", identifier, "@")
        && CHas(@"UIWebClip", setIdentifier:, "v@")
        && CHas(@"UIWebClip", title, "@")
        && CHas(@"UIWebClip", setTitle:, "v@")
        && CHas(@"UIWebClip", applicationBundleIdentifier, "@")
        && CHas(@"UIWebClip", setApplicationBundleIdentifier:, "v@")
        && CHas(@"UIWebClip", setIconImage:isPrecomposed:, "v@B")
        && CHas(@"UIWebClip", createOnDisk, "B")
        && CHas(@"UIWebClip", updateOnDisk, "B")
        && CHas(@"UIWebClip", removeFromDisk, "B")
        && CHasClass(@"FBSSystemService", sharedService, "@")
        && CHas(@"FBSSystemService", terminateApplication:forReason:andReport:withDescription:, "v@qB@")
        && CHas(@"UIApplication", launchApplicationWithIdentifier:suspended:, "B@B"))) return;
    cTokens = [NSMutableDictionary dictionary];
    cEnabled = OKBool(OKReadPrefs(), @"containersEnabled");
    %init(Containers);
    features[@"containers"] = @YES;

    int token;
    dispatch_queue_t mq = dispatch_get_main_queue();
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, mq, ^(int t) { cEnabled = OKBool(OKReadPrefs(), @"containersEnabled"); });
    notify_register_dispatch(OK_NOTIFY_CONT_CHANGED, &token, mq, ^(int t) { if (!cGone) CSync(NO); });
    notify_register_dispatch(OK_NOTIFY_CONT_UNLOCK, &token, mq, ^(int t) {
        uint64_t app = 0;
        notify_get_state(t, &app);
        CUnlockAsked(app);
    });
    notify_register_dispatch(OK_NOTIFY_CONT_TEARDOWN, &token, mq, ^(int t) { cGone = YES; CSync(YES); });
    // An uninstalled app's containers go with it: okctl checks.
    [NSNotificationCenter.defaultCenter addObserverForName:@"SBInstalledApplicationsDidChangeNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
        // Later: SBApplicationController posts this holding the lock that asking it for an app takes.
        dispatch_async(mq, ^{
            for (NSString *bid in OKContainersLoad()[@"apps"])
                if (![[%c(SBApplicationController) sharedInstance] applicationWithBundleIdentifier:bid]) { notify_post(OK_NOTIFY_CONT_REQUEST); break; }
        });
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), mq, ^{
            CSync(NO);
            NSDictionary *apps = OKContainersLoad()[@"apps"];
            for (NSString *bid in apps) CExited(bid);   // temporary ones that were open when SpringBoard last ended
            // Icons drawn before this had only the picture saved with them.
            for (NSString *bid in apps) for (NSDictionary *c in CLive(apps[bid]))
            {
                SBHBookmarkIcon *i = [CModel() bookmarkIconForWebClipIdentifier:[OK_CLIP_PREFIX stringByAppendingString:c[@"id"]]];
                if ([i respondsToSelector:@selector(reloadIconImage)]) [i reloadIconImage];
            }
        });
    }];
}
