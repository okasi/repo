// OKIdentity: loaded by OKPatches into App Store apps that have containers, and their extensions.
//
// 1. Own identity. In a container that has one, the app gets another vendor and advertising identifier, device
//    name and iPhone model (Shared/OKIdentity.h), a keychain of its own (Keychain.m) and its own files in app
//    groups. Without the last two an app would find what it saved in another container and know the phone by it.
//    Apple's own checks (DeviceCheck, App Attest) are made by its servers and still see one phone.
// 2. Lock (Lock.m).
#import "Identity.h"
#import <UIKit/UIKit.h>
#import <substrate.h>
#include <dlfcn.h>
#include <errno.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#import "../../Shared/OKContainersState.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKIdentity.h"

os_log_t iLog;
static NSString *iStore;
static const OKModel *iModel;

#pragma mark - Identifiers

%group Device
%hook UIDevice
- (NSUUID *)identifierForVendor { return %orig ? OKIdentityUUID(iStore, @"vendor") : nil; }   // nil before the first unlock
- (NSString *)name { return [self model]; }   // what iOS 16 tells most apps anyway
%end
%end

%group Advertising
%hook ASIdentifierManager
- (NSUUID *)advertisingIdentifier {
    NSUUID *real = %orig;   // all zeros unless the user allowed tracking
    uuid_t b, zero = { 0 };
    [real getUUIDBytes:b];
    return real && memcmp(b, zero, sizeof b) ? OKIdentityUUID(iStore, @"advertising") : real;
}
%end
%end

#pragma mark - Model

static int IString(const char *s, void *old, size_t *len) {
    size_t n = strlen(s) + 1;
    if (!len) return 0;
    if (old) {
        if (*len < n) { errno = ENOMEM; return -1; }
        memcpy(old, s, n);
    }
    *len = n;
    return 0;
}

static int (*oByName)(const char *, void *, size_t *, void *, size_t);
static int IByName(const char *name, void *old, size_t *len, void *new, size_t newlen) {
    if (name && !new && name[0] == 'h' && name[1] == 'w') {
        if (!strcmp(name, "hw.machine") || !strcmp(name, "hw.product")) return IString(iModel->machine, old, len);
        if (!strcmp(name, "hw.model")) return IString(iModel->board, old, len);
    }
    return oByName(name, old, len, new, newlen);
}

static int (*oSysctl)(int *, u_int, void *, size_t *, void *, size_t);
static int ISysctl(int *mib, u_int n, void *old, size_t *len, void *new, size_t newlen) {
    if (n == 2 && mib && mib[0] == CTL_HW && !new) {
        if (mib[1] == HW_MACHINE) return IString(iModel->machine, old, len);
        if (mib[1] == HW_MODEL) return IString(iModel->board, old, len);
    }
    return oSysctl(mib, n, old, len, new, newlen);
}

static int (*oUname)(struct utsname *);
static int IUname(struct utsname *u) {
    int r = oUname(u);
    if (r == 0) strlcpy(u->machine, iModel->machine, sizeof u->machine);
    return r;
}

#pragma mark - App groups

static NSURL *IGroup(NSURL *group) {
    if (!group) return nil;
    NSURL *u = [group URLByAppendingPathComponent:[@OK_GROUP_DIR "/" stringByAppendingString:iStore] isDirectory:YES];
    // What iOS puts in a new one.
    [NSFileManager.defaultManager createDirectoryAtURL:[u URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager createDirectoryAtURL:[u URLByAppendingPathComponent:@"Library/Caches"] withIntermediateDirectories:YES attributes:nil error:nil];
    return u;
}

@interface NSUserDefaults (OKIdentity)
- (instancetype)_initWithSuiteName:(NSString *)name container:(NSURL *)container;
@end

%group Groups
%hook NSFileManager
- (NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)group { return IGroup(%orig); }
%end
%hook NSUserDefaults
- (instancetype)initWithSuiteName:(NSString *)name {
    static __thread BOOL inside;   // _initWithSuiteName:container: may come back here
    if (inside || !name.length) return %orig;
    NSURL *own = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:name];   // ours already
    if (!own) return %orig;
    inside = YES;
    // Under the group's own name iOS goes to the group's own folder whatever the container says.
    id r = [self _initWithSuiteName:[@"okasikit." stringByAppendingString:name] container:own];
    inside = NO;
    return r;
}
%end
%end

#pragma mark -

// The app this process belongs to: extensions sit in the app's PlugIns or Extensions folder.
static NSString *IApp(BOOL *extension, NSString **folder) {
    NSString *path = NSBundle.mainBundle.bundlePath;
    NSRange r = [path rangeOfString:@".app/"];
    *extension = r.length > 0;
    NSString *app = *folder = r.length ? [path substringToIndex:NSMaxRange(r) - 1] : path;
    if (!r.length) return NSBundle.mainBundle.bundleIdentifier;
    return [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleIdentifier"];
}

%ctor {
    @autoreleasepool {
        NSString *exe = NSBundle.mainBundle.executablePath;
        if (![exe hasPrefix:@"/private/var/containers/Bundle/Application/"] && ![exe hasPrefix:@"/var/containers/Bundle/Application/"]) return;
        BOOL extension = NO;
        NSString *folder = nil, *bid = IApp(&extension, &folder);
        if (!bid.length || !OKBool(OKReadPrefs(), @"containersEnabled")) return;
        NSDictionary *app = OKContainersLoad()[@"apps"][bid];
        if (!app) return;
        iLog = os_log_create("com.okasi.okasikit", "identity");
        BOOL anyOwn = NO;
        for (NSDictionary *c in app[@"containers"]) anyOwn = anyOwn || [c[@"own"] boolValue];
        NSDictionary *c = OKContainer(app, app[@"active"]);
        if (!extension) OKLockInit(bid);
        if ([app[@"active"] length] && [c[@"own"] boolValue]) {
            iStore = [OKStore(c) copy];
            OKKeychainInit(iStore);
            if (OKHasMethod(iLog, @"UIDevice", @selector(identifierForVendor), NO, "@") && OKHasMethod(iLog, @"UIDevice", @selector(name), NO, "@")) %init(Device);
            dlopen("/System/Library/Frameworks/AdSupport.framework/AdSupport", RTLD_LAZY);
            if (OKHasMethod(iLog, @"ASIdentifierManager", @selector(advertisingIdentifier), NO, "@")) %init(Advertising);
            if (OKHasMethod(iLog, @"NSUserDefaults", @selector(_initWithSuiteName:container:), NO, "@@@") && OKHasMethod(iLog, @"NSUserDefaults", @selector(initWithSuiteName:), NO, "@@")
                && OKHasMethod(iLog, @"NSFileManager", @selector(containerURLForSecurityApplicationGroupIdentifier:), NO, "@@")) %init(Groups);
            char real[64] = "";
            size_t n = sizeof real;
            sysctlbyname("hw.machine", real, &n, NULL, 0);
            iModel = OKIdentityModel(iStore, real, OKIdentityIOS(folder));
            if (iModel) {
                MSHookFunction((void *)sysctlbyname, (void *)IByName, (void **)&oByName);
                MSHookFunction((void *)sysctl, (void *)ISysctl, (void **)&oSysctl);
                MSHookFunction((void *)uname, (void *)IUname, (void **)&oUname);
            }
            os_log(iLog, "%{public}@: own identity, as %{public}s", NSBundle.mainBundle.bundleIdentifier, iModel ? iModel->name : "this model");
        } else if (anyOwn) OKKeychainInit(nil);   // leave the other containers' items alone
    }
}
