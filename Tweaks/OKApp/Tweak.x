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
//
// 3. Animation speed inside apps (every app, including Settings): short,
//    one-off Core Animation animations (page pushes, sheets, fades, springs)
//    run animSpeed times faster when "Speed Up Apps Too" is on. Animations on
//    a paused layer (interactive gestures such as swipe-back) and long or
//    repeating ones (spinners, ambient effects) keep their own timing.

#import <UIKit/UIKit.h>
#import <os/log.h>
#import <QuartzCore/QuartzCore.h>
#include <notify.h>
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

static double gSpeed = 1;

static void OKLoadSpeed(void) {
    NSDictionary *p = OKReadPrefs();
    double s = [p[@"animSpeed"] respondsToSelector:@selector(doubleValue)] ? [p[@"animSpeed"] doubleValue] : 1;
    gSpeed = (OKBool(p, @"animInApps") && s >= 0.25 && s <= 10) ? s : 1;
}

static BOOL OKLayerPaused(CALayer *l) {
    for (; l; l = l.superlayer) if (l.speed == 0) return YES;
    return NO;
}

%group AppSpeed
%hook CALayer
- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key {
    double s = gSpeed;
    if (s != 1 && anim && anim.speed != 0 && anim.duration > 0.05 && anim.duration < 1.2
        && anim.repeatCount == 0 && anim.repeatDuration == 0 && !anim.autoreverses && !OKLayerPaused(self)) {
        CAAnimation *fast = [anim copy];
        fast.speed = anim.speed * s;
        %orig(fast, key);
        return;
    }
    %orig;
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
    gLog = os_log_create("com.okasi.okasikit", "app");
    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    // Apps only (not daemons or extensions); SpringBoard has its own speed handling.
    if ([bundlePath hasSuffix:@".app"] && ![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        OKLoadSpeed();
        int token;
        notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { OKLoadSpeed(); });
        %init(AppSpeed);
    }

    NSString *exe = [NSBundle mainBundle].executablePath;
    if (![exe hasPrefix:@"/private/var/containers/Bundle/Application/"] && ![exe hasPrefix:@"/var/containers/Bundle/Application/"]) return;
    NSDictionary *prefs = OKReadPrefs();
    OKContainerHome(prefs);
    OKVersion(prefs);
}
