// OKSystem: the in-process parts of OkasiKit.
//   SpringBoard  - hide the Settings OTA badge
//   Preferences  - hide the Software Update badge / banner
//   appstored, itunesstored - report a newer iOS version on App Store purchases (Store.x: the App Store itself)
//   installd     - accept apps whose MinimumOSVersion is newer than this iOS

#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "Store.h"

static os_log_t gLog;
static NSDictionary *gPrefs;

// Settings changed quickly one after the other reload at the same time; and a hook on another thread may just
// be reading the old ones, so those stay for a moment.
static void OKLoadPrefs(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.okasi.okasikit.prefs", DISPATCH_QUEUE_SERIAL); });
    dispatch_sync(q, ^{
        NSDictionary *old = gPrefs;
        gPrefs = OKReadPrefs();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), q, ^{ (void)old; });
    });
}

#pragma mark - SpringBoard

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end
%group SBBadge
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

// iOS 15-17: UIKit Settings. PreferencesAppController lives in the app binary.
%group PrefsBadge
%hook PreferencesAppController
- (void)updateSoftwareUpdateBadgeOnSpecifier:(id)specifier {
    if (OKBool(gPrefs, @"hideOTABadge")) return;
    %orig;
}
%end
%end

%group PrefsRootList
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

// iOS 15-18: the General badge comes from SoftwareUpdateSettingsUI's
// SUSUISettingsIsBadgedForSoftwareUpdate(), which asks this method; the
// "Update Available" row is a CoreFollowUp item posted by SoftwareUpdateServices.
@interface FLFollowUpItem : NSObject
@property (copy) NSString *uniqueIdentifier;
@end

static BOOL OKIsOTAFollowUp(FLFollowUpItem *item) {
    NSString *uid = [item respondsToSelector:@selector(uniqueIdentifier)] ? item.uniqueIdentifier : nil;
    return [uid hasPrefix:@"com.apple.SoftwareUpdateServices.followup"];
}

static NSArray *OKFilterFollowUps(NSArray *items) {
    if (!OKBool(gPrefs, @"hideOTABadge") || ![items isKindOfClass:[NSArray class]]) return items;
    NSIndexSet *keep = [items indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger i, BOOL *stop) { return !OKIsOTAFollowUp(item); }];
    return keep.count == items.count ? items : [items objectsAtIndexes:keep];
}

%group PrefsSUBadge
%hook SUSFollowUpController
- (BOOL)isBadgeOnlyFollowUpCurrentlyBeingPresented {
    if (OKBool(gPrefs, @"hideOTABadge")) return NO;
    return %orig;
}
%end
%end

%group PrefsFollowUps
%hook FLFollowUpController
- (NSArray *)pendingFollowUpItems:(id *)error { return OKFilterFollowUps(%orig); }
- (void)pendingFollowUpItemsWithCompletion:(void (^)(NSArray *, NSError *))completion {
    if (!completion) { %orig; return; }
    %orig(^(NSArray *items, NSError *err) { completion(OKFilterFollowUps(items), err); });
}
%end
%end

#pragma mark - appstored

// The iOS version to report for this request, or nil to leave it alone. Downloads from the Versions list
// (Store.x) name theirs in a header; other purchases are only touched with "All Purchases".
static NSString *OKReportFor(NSURLRequest *req) {
    NSString *chosen = [req valueForHTTPHeaderField:OK_STORE_HEADER];
    if (chosen.length) return chosen;
    if (OKInt(gPrefs, @"storeSpoofMode") != 2 || ![req.URL.absoluteString containsString:@"buyProduct"]) return nil;
    return OKStoreVersion(gPrefs);
}

static NSURLRequest *OKRewrite(NSURLRequest *req) {
    NSString *version = OKReportFor(req);
    if (!version) return req;
    NSMutableURLRequest *m = [req mutableCopy];
    [m setValue:nil forHTTPHeaderField:OK_STORE_HEADER];
    NSString *ua = [m valueForHTTPHeaderField:@"User-Agent"];
    if (ua) {
        NSString *spoofed = [ua stringByReplacingOccurrencesOfString:@"iOS/[0-9.]+ " withString:[NSString stringWithFormat:@"iOS/%@ ", version] options:NSRegularExpressionSearch range:NSMakeRange(0, ua.length)];
        [m setValue:spoofed forHTTPHeaderField:@"User-Agent"];
        os_log(gLog, "%{public}@ UA %{public}@ -> %{public}@", req.URL.lastPathComponent, ua, spoofed);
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

// installd also asks these about watchOS ("does it run on something before 3.0?") to tell what kind of
// Watch app it has, and that answer must stay true. Only questions about this iOS are ours.
static BOOL OKAllowNewer(id version) {
    if (!OKBool(gPrefs, @"allowNewerApps")) return NO;
    return ![version isKindOfClass:[NSString class]] || [version integerValue] >= 15;
}

%group installd
%hook MIBundle
- (BOOL)isApplicableToOSVersion:(id)version error:(id *)error {
    if (OKAllowNewer(version)) return YES;
    return %orig;
}
- (BOOL)isApplicableToCurrentOSVersionWithError:(id *)error {
    if (OKBool(gPrefs, @"allowNewerApps")) return YES;
    return %orig;
}
- (BOOL)isMinimumOSVersion:(id)minimum applicableToOSVersion:(id)version error:(id *)error {
    if (OKAllowNewer(version)) return YES;
    return %orig;
}
%end
%end

// A newer app can bring an extension for a feature this iOS doesn't have (YouTube's App Migration), which
// fails the whole install. Let it through; nothing here will ever ask for that extension.
%group installdExtensions
%hook MIExtensionKitBundle
- (BOOL)validateBundleMetadataWithError:(NSError **)error {
    NSError *e = nil;
    if (%orig(&e)) return YES;
    if (OKBool(gPrefs, @"allowNewerApps") && [e.domain isEqualToString:@"MIInstallerErrorDomain"] && e.code == 59) {   // unknown extension point
        os_log(gLog, "allowing an extension this iOS doesn't know: %{public}@", e.localizedDescription);
        return YES;
    }
    if (error) *error = e;
    return NO;
}
%end
%end

%group installd18
%hook MIBundle
- (BOOL)_isMinimumOSVersion:(id)minimum applicableToOSVersion:(id)version requiredOS:(unsigned long long)required error:(id *)error {
    if (OKAllowNewer(version)) return YES;
    return %orig;
}
%end
%end

#define OKHas(cls, sel, meta, types) OKHasMethod(gLog, cls, sel, meta, types)

%ctor {
    gLog = os_log_create("com.okasi.okasikit", "system");
    OKLoadPrefs();
    int token;
    // Settings posts this right after writing; give cfprefsd time to flush the plist.
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
        OKLoadPrefs();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ OKLoadPrefs(); });
    });

    NSString *proc = [NSProcessInfo processInfo].processName;
    if ([proc isEqualToString:@"SpringBoard"]) {
        if (OKHas(@"SBApplication", @selector(badgeValue), NO, "@")
            && OKHas(@"SBApplication", @selector(badgeNumberOrStringForIcon:), NO, "@@"))
            %init(SBBadge);
    } else if ([proc isEqualToString:@"Preferences"]) {
        dlopen("/System/Library/PrivateFrameworks/SoftwareUpdateServices.framework/SoftwareUpdateServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/CoreFollowUp.framework/CoreFollowUp", RTLD_LAZY);
        if (OKHas(@"PreferencesAppController", @selector(updateSoftwareUpdateBadgeOnSpecifier:), NO, "v@")) %init(PrefsBadge);
        if (OKHas(@"PSUIPrefsListController", @selector(specifiers), NO, "@")) %init(PrefsRootList);
        if (OKHas(@"SUSFollowUpController", @selector(isBadgeOnlyFollowUpCurrentlyBeingPresented), NO, "B")) %init(PrefsSUBadge);
        if (OKHas(@"FLFollowUpController", @selector(pendingFollowUpItems:), NO, "@^")
            && OKHas(@"FLFollowUpController", @selector(pendingFollowUpItemsWithCompletion:), NO, "v@"))
            %init(PrefsFollowUps);
    } else if ([proc isEqualToString:@"appstored"] || [proc isEqualToString:@"itunesstored"]) {
        %init(appstored);
    } else if ([proc isEqualToString:@"installd"]) {
        if (OKHas(@"MIBundle", @selector(isApplicableToOSVersion:error:), NO, "B@^")
            && OKHas(@"MIBundle", @selector(isApplicableToCurrentOSVersionWithError:), NO, "B^")
            && OKHas(@"MIBundle", @selector(isMinimumOSVersion:applicableToOSVersion:error:), NO, "B@@^"))
            %init(installd);
        if (OKHas(@"MIBundle", @selector(_isMinimumOSVersion:applicableToOSVersion:requiredOS:error:), NO, "B@@Q^"))
            %init(installd18);
        if (OKHas(@"MIExtensionKitBundle", @selector(validateBundleMetadataWithError:), NO, "B^")) %init(installdExtensions);
    }
    os_log(gLog, "OKSystem loaded in %{public}@ (iOS %{public}@)", proc, [UIDevice currentDevice].systemVersion);
}
