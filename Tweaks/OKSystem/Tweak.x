// OKSystem: the in-process parts of OkasiKit.
//   SpringBoard  - "Containers" long-press menu, hide the Settings OTA badge
//   Preferences  - hide the Software Update badge / banner
//   appstored    - report a newer iOS version on App Store purchases
//   installd     - accept apps whose MinimumOSVersion is newer than this iOS

#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#include <dlfcn.h>
#import "../../Shared/OKContainersState.h"

static os_log_t gLog;
static NSDictionary *gPrefs;

static void OKLoadPrefs(void) { gPrefs = OKReadPrefs(); }

#pragma mark - SpringBoard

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
- (NSArray<SBSApplicationShortcutItem *> *)applicationShortcutItems;
@end
@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end
@interface FBSSystemService : NSObject
+ (instancetype)sharedService;
- (void)terminateApplication:(NSString *)bundleID forReason:(long long)reason andReport:(BOOL)report withDescription:(NSString *)desc;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSString *applicationType;
@end

#define OK_SHORTCUT_TYPE @"com.okasi.okasikit.containers"

static NSString *OKActiveContainerName(NSString *bid) {
    NSDictionary *app = OKContainersLoad()[@"apps"][bid];
    NSString *active = app[@"active"];
    if (!active.length) return @"Default";
    for (NSDictionary *c in app[@"containers"]) if ([c[@"id"] isEqual:active]) return c[@"name"] ?: @"Unnamed";
    return @"Default";
}

static UIViewController *OKTopViewController(void) {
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

static void OKPresent(UIAlertController *alert, UIView *source) {
    UIViewController *vc = OKTopViewController();
    if (!vc) return;
    if (alert.popoverPresentationController) {
        alert.popoverPresentationController.sourceView = source ?: vc.view;
        alert.popoverPresentationController.sourceRect = (source ?: vc.view).bounds;
    }
    [vc presentViewController:alert animated:YES completion:nil];
}

static void OKTerminate(NSString *bid) {
    Class svc = NSClassFromString(@"FBSSystemService");
    if ([svc respondsToSelector:@selector(sharedService)])
        [[svc sharedService] terminateApplication:bid forReason:1 andReport:NO withDescription:@"OkasiKit container switch"];
}

// Update the state for one app and hand it to okctl, which creates/destroys
// containers, flushes cfprefsd and tells containermanagerd to switch.
static void OKCommit(NSString *bid, void (^edit)(NSMutableDictionary *app)) {
    NSMutableDictionary *state = OKContainersLoad();
    NSMutableDictionary *app = state[@"apps"][bid] ?: [@{ @"active": @"", @"containers": [NSMutableArray array] } mutableCopy];
    edit(app);
    state[@"apps"][bid] = app;
    OKTerminate(bid);
    if (!OKContainersSave(state)) os_log_error(gLog, "could not save container state");
    notify_post(OK_NOTIFY_CONT_REQUEST);
}

static void OKShowContainers(NSString *bid, UIView *source);

static void OKPromptNew(NSString *bid, UIView *source) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Container" message:@"The app starts with empty data in the new container. Your current data stays in its own container." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = @"Name"; t.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Create & Switch" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *name = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!name.length) name = @"Container";
        NSString *cid = [NSUUID UUID].UUIDString;
        OKCommit(bid, ^(NSMutableDictionary *app) {
            [app[@"containers"] addObject:[@{ @"id": cid, @"name": name, @"created": @NO } mutableCopy]];
            app[@"active"] = cid;
        });
    }]];
    OKPresent(a, source);
}

static void OKPromptDelete(NSString *bid, UIView *source) {
    NSDictionary *app = OKContainersLoad()[@"apps"][bid];
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Delete Container" message:@"Deleting a container permanently erases the app data inside it. The Default container can't be deleted here." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *c in app[@"containers"]) {
        if ([c[@"deleted"] boolValue]) continue;
        NSString *cid = c[@"id"];
        [s addAction:[UIAlertAction actionWithTitle:c[@"name"] style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            UIAlertController *confirm = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete “%@”?", c[@"name"]] message:@"This can't be undone." preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *y) {
                OKCommit(bid, ^(NSMutableDictionary *a) {
                    for (NSMutableDictionary *cc in a[@"containers"]) if ([cc[@"id"] isEqual:cid]) cc[@"deleted"] = @YES;
                    if ([a[@"active"] isEqual:cid]) a[@"active"] = @"";
                });
            }]];
            OKPresent(confirm, source);
        }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    OKPresent(s, source);
}

static void OKPromptRename(NSString *bid, UIView *source) {
    NSDictionary *app = OKContainersLoad()[@"apps"][bid];
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Rename Container" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *c in app[@"containers"]) {
        if ([c[@"deleted"] boolValue]) continue;
        NSString *cid = c[@"id"];
        [s addAction:[UIAlertAction actionWithTitle:c[@"name"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            UIAlertController *r = [UIAlertController alertControllerWithTitle:@"Rename" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [r addTextFieldWithConfigurationHandler:^(UITextField *t) { t.text = c[@"name"]; }];
            [r addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [r addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *y) {
                NSString *name = r.textFields.firstObject.text;
                if (!name.length) return;
                NSMutableDictionary *state = OKContainersLoad();
                for (NSMutableDictionary *cc in state[@"apps"][bid][@"containers"]) if ([cc[@"id"] isEqual:cid]) cc[@"name"] = name;
                OKContainersSave(state);   // a rename doesn't need okctl or a relaunch
            }]];
            OKPresent(r, source);
        }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    OKPresent(s, source);
}

static void OKShowContainers(NSString *bid, UIView *source) {
    NSDictionary *app = OKContainersLoad()[@"apps"][bid];
    NSString *active = app[@"active"] ?: @"";
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Containers"
        message:@"Each container keeps its own copy of this app's data. Switching closes the app." preferredStyle:UIAlertControllerStyleActionSheet];
    void (^add)(NSString *, NSString *) = ^(NSString *title, NSString *cid) {
        BOOL isActive = [active isEqual:cid];
        UIAlertAction *act = [UIAlertAction actionWithTitle:isActive ? [@"✓ " stringByAppendingString:title] : title style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            if (isActive) return;
            OKCommit(bid, ^(NSMutableDictionary *a) { a[@"active"] = cid; });
        }];
        [s addAction:act];
    };
    add(@"Default", @"");
    NSUInteger count = 0;
    for (NSDictionary *c in app[@"containers"]) if (![c[@"deleted"] boolValue]) { add(c[@"name"] ?: @"Unnamed", c[@"id"]); count++; }
    [s addAction:[UIAlertAction actionWithTitle:@"New Container…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { OKPromptNew(bid, source); }]];
    if (count) {
        [s addAction:[UIAlertAction actionWithTitle:@"Rename…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { OKPromptRename(bid, source); }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Delete…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { OKPromptDelete(bid, source); }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    OKPresent(s, source);
}

static BOOL OKIsUserApp(NSString *bid) {
    if (!bid.length) return NO;
    LSApplicationProxy *p = [NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid];
    return [p.applicationType isEqualToString:@"User"];
}

%group SpringBoard

%hook SBIconView
- (NSArray *)applicationShortcutItems {
    NSArray *items = %orig;
    NSString *bid = [self applicationBundleIdentifierForShortcuts];
    if (!OKBool(gPrefs, @"containersEnabled") || !OKIsUserApp(bid)) return items;
    SBSApplicationShortcutItem *item = [[%c(SBSApplicationShortcutItem) alloc] init];
    item.type = OK_SHORTCUT_TYPE;
    item.localizedTitle = @"Containers";
    item.localizedSubtitle = OKActiveContainerName(bid);
    item.bundleIdentifierToLaunch = bid;
    if ([%c(SBSApplicationShortcutSystemIcon) instancesRespondToSelector:@selector(initWithSystemImageName:)])
        item.icon = [[%c(SBSApplicationShortcutSystemIcon) alloc] initWithSystemImageName:@"square.stack.3d.up"];
    return [(items ?: @[]) arrayByAddingObject:item];
}

+ (void)activateShortcut:(SBSApplicationShortcutItem *)item withBundleIdentifier:(NSString *)bid forIconView:(SBIconView *)iconView {
    if ([item.type isEqualToString:OK_SHORTCUT_TYPE]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ OKShowContainers(bid, iconView); });
        return;
    }
    %orig;
}
%end

%hook SBApplication
- (id)badgeValue {
    if (OKBool(gPrefs, @"hideOTABadge") && [[self bundleIdentifier] isEqualToString:@"com.apple.Preferences"]) return nil;
    return %orig;
}
- (id)badgeNumberOrStringForIcon:(id)icon {
    if (OKBool(gPrefs, @"hideOTABadge") && [[self bundleIdentifier] isEqualToString:@"com.apple.Preferences"]) return nil;
    return %orig;
}
%end

%end

#pragma mark - Settings app

@interface PSSpecifier : NSObject
@property (copy) NSString *identifier;
@end

%group Preferences

%hook PreferencesAppController
- (void)updateSoftwareUpdateBadgeOnSpecifier:(id)specifier {
    if (OKBool(gPrefs, @"hideOTABadge")) return;
    %orig;
}
%end

%hook PSUIPrefsListController
- (NSMutableArray *)specifiers {
    NSMutableArray *specs = %orig;
    if (!OKBool(gPrefs, @"hideOTABadge") || ![specs isKindOfClass:[NSMutableArray class]]) return specs;
    NSIndexSet *drop = [specs indexesOfObjectsPassingTest:^BOOL(PSSpecifier *s, NSUInteger i, BOOL *stop) {
        NSString *ident = [s respondsToSelector:@selector(identifier)] ? s.identifier : nil;
        return [ident rangeOfString:@"SOFTWARE_UPDATE" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [ident rangeOfString:@"SoftwareUpdate" options:NSCaseInsensitiveSearch].location != NSNotFound;
    }];
    if (drop.count) [specs removeObjectsAtIndexes:drop];
    return specs;
}
%end

%end

#pragma mark - appstored

// Purchases made by MuffinStore carry "trolled=1" in their buy parameters.
static BOOL OKShouldSpoof(NSURLRequest *req) {
    NSInteger mode = OKInt(gPrefs, @"storeSpoofMode");
    if (mode == 0 || ![req.URL.absoluteString containsString:@"buyProduct"]) return NO;
    if (mode == 2) return YES;
    NSData *body = req.HTTPBody;
    return body && [body rangeOfData:[@"trolled=1" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, body.length)].location != NSNotFound;
}

static NSString *OKSpoofUA(NSString *ua) {
    NSString *v = gPrefs[@"storeSpoofVersion"];
    if (![v isKindOfClass:[NSString class]] || !v.length) v = @"18.7";
    return [ua stringByReplacingOccurrencesOfString:@"iOS/[0-9.]+ " withString:[NSString stringWithFormat:@"iOS/%@ ", v] options:NSRegularExpressionSearch range:NSMakeRange(0, ua.length)];
}

static NSURLRequest *OKRewrite(NSURLRequest *req) {
    if (!OKShouldSpoof(req)) return req;
    NSMutableURLRequest *m = [req mutableCopy];
    NSString *ua = [m valueForHTTPHeaderField:@"User-Agent"];
    if (ua) {
        NSString *spoofed = OKSpoofUA(ua);
        [m setValue:spoofed forHTTPHeaderField:@"User-Agent"];
        os_log(gLog, "buyProduct UA %{public}@ -> %{public}@", ua, spoofed);
    }
    return m;
}

%group appstored
%hook NSURLSession
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request { return %orig(OKRewrite(request)); }
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(id)handler { return %orig(OKRewrite(request), handler); }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data { return %orig(OKRewrite(request), data); }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data completionHandler:(id)handler { return %orig(OKRewrite(request), data, handler); }
%end
%end

#pragma mark - installd

%group installd
%hook MIBundle
- (BOOL)isApplicableToOSVersion:(id)version error:(id *)error {
    if (OKBool(gPrefs, @"allowNewerApps")) return YES;
    return %orig;
}
- (BOOL)isApplicableToCurrentOSVersionWithError:(id *)error {
    if (OKBool(gPrefs, @"allowNewerApps")) return YES;
    return %orig;
}
- (BOOL)isMinimumOSVersion:(id)minimum applicableToOSVersion:(id)version error:(id *)error {
    if (OKBool(gPrefs, @"allowNewerApps")) return YES;
    return %orig;
}
%end
%end

%ctor {
    gLog = os_log_create("com.okasi.okasikit", "system");
    OKLoadPrefs();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { OKLoadPrefs(); });

    NSString *proc = [NSProcessInfo processInfo].processName;
    if ([proc isEqualToString:@"SpringBoard"]) %init(SpringBoard);
    else if ([proc isEqualToString:@"Preferences"]) %init(Preferences);
    else if ([proc isEqualToString:@"appstored"]) %init(appstored);
    else if ([proc isEqualToString:@"installd"]) %init(installd);
    os_log(gLog, "OKSystem loaded in %{public}@", proc);
}
