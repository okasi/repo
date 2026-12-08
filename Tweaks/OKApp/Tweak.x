// OKApp: loaded into every UIKit app.
//
// 1. Containers (safety net). An app's HOME / CFFIXED_USER_HOME / TMPDIR are
//    set by libsystem's secinit at startup from a containermanagerd lookup,
//    which OKContainers already redirects (verified on iOS 16). If a future
//    iOS resolves them some other way, point them at the active container
//    here before anything reads them; otherwise this does nothing.
//
// 2. Version reporting. For App Store apps whose MinimumOSVersion is newer
//    than this iOS (installed through OkasiKit's installd bypass), report that
//    minimum version to the app's own version checks so it doesn't refuse to
//    start. Only UIDevice / NSProcessInfo are spoofed; Swift #available and
//    @available keep the real version so the app doesn't call missing APIs.

#import <UIKit/UIKit.h>
#import <os/log.h>
#import "../../Shared/OKContainersState.h"

static os_log_t gLog;
static NSString *gFake;
static NSOperatingSystemVersion gFakeV;

%group VersionSpoof
%hook UIDevice
- (NSString *)systemVersion { return gFake; }
%end

%hook NSProcessInfo
- (NSOperatingSystemVersion)operatingSystemVersion { return gFakeV; }
- (NSString *)operatingSystemVersionString {
    return [NSString stringWithFormat:@"Version %@ (Build %@)", gFake, [[%orig componentsSeparatedByString:@"(Build "].lastObject stringByReplacingOccurrencesOfString:@")" withString:@""]];
}
%end
%end

static void OKContainerHome(NSDictionary *prefs) {
    if (!OKBool(prefs, @"containersEnabled")) return;
    NSString *bid = [NSBundle mainBundle].bundleIdentifier;
    NSString *alt = bid ? OKContainersActivePaths(OKContainersLoad())[bid] : nil;
    if (!alt.length) return;
    const char *cur = getenv("CFFIXED_USER_HOME");
    if (cur && [alt isEqualToString:@(cur)]) return;
    setenv("HOME", alt.fileSystemRepresentation, 1);
    setenv("CFFIXED_USER_HOME", alt.fileSystemRepresentation, 1);
    setenv("TMPDIR", [alt stringByAppendingString:@"/tmp/"].fileSystemRepresentation, 1);
    os_log(gLog, "%{public}@: HOME %{public}s -> %{public}@ (NSHomeDirectory %{public}@)", bid, cur ?: "?", alt, NSHomeDirectory());
}

static void OKVersion(NSDictionary *prefs) {
    if (!OKBool(prefs, @"spoofVersionInApps")) return;
    NSString *minimum = [NSBundle mainBundle].infoDictionary[@"MinimumOSVersion"];
    if (![minimum isKindOfClass:[NSString class]]) return;
    NSOperatingSystemVersion real = [NSProcessInfo processInfo].operatingSystemVersion;
    NSString *realS = [NSString stringWithFormat:@"%ld.%ld.%ld", (long)real.majorVersion, (long)real.minorVersion, (long)real.patchVersion];
    if ([minimum compare:realS options:NSNumericSearch] != NSOrderedDescending) return;
    NSArray *p = [minimum componentsSeparatedByString:@"."];
    gFakeV = (NSOperatingSystemVersion){ [p[0] integerValue], p.count > 1 ? [p[1] integerValue] : 0, p.count > 2 ? [p[2] integerValue] : 0 };
    gFake = minimum;
    %init(VersionSpoof);
    os_log(gLog, "reporting iOS %{public}@ to %{public}@", minimum, [NSBundle mainBundle].bundleIdentifier);
}

%ctor {
    NSString *exe = [NSBundle mainBundle].executablePath;
    if (![exe hasPrefix:@"/private/var/containers/Bundle/Application/"] && ![exe hasPrefix:@"/var/containers/Bundle/Application/"]) return;
    gLog = os_log_create("com.okasi.okasikit", "app");
    NSDictionary *prefs = OKReadPrefs();
    OKContainerHome(prefs);
    OKVersion(prefs);
}
