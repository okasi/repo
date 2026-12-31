// OKApp: loaded into every UIKit app.
//
// 1. Containers (safety net). An app's HOME / CFFIXED_USER_HOME / TMPDIR are
//    set by libsystem's secinit at startup from a containermanagerd lookup,
//    which OKContainers already redirects (verified on iOS 16). If a future
//    iOS resolves them some other way, point them at the active container
//    here before anything reads them; otherwise this does nothing.
//
// 2. Version reporting. For App Store apps whose MinimumOSVersion is newer
//    than this iOS (installed through OkasiKit's installd bypass), report the
//    last iOS 18 to the app's own version checks, so it neither refuses to
//    start nor asks for an update; an app for a later iOS gets its minimum. Only UIDevice / NSProcessInfo are spoofed; Swift #available and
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
#import "../../Shared/OKThemes.h"
#import "../../Shared/OKDarkIcon.h"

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
    gSpeed = (OKBool(p, @"animInApps") && s >= 0.25 && s <= 10) ? MIN(s, OK_MAX_SPEED) : 1;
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

// Themes inside apps (Anemone's Bundles/ folder and app icons): Settings'
// page icons, and app icons that apps draw themselves (Settings' app list,
// share sheets). Read on launch; open apps pick up a change when relaunched.
static NSArray *gThemes;
static NSSet *gThemeBundles;
static NSCache *gThemeCache;
static UIImage *gThemeMask;

// Both only once an app draws an app icon: going through a theme's files takes 2 ms, and most apps never do.
static NSDictionary *OKThemeAppIcons(void) {
    static NSDictionary *icons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ icons = OKThemeIndex(gThemes); });
    return icons;
}
static BOOL OKThemeDark(void) {   // a dark theme: its white icons are darkened
    static BOOL dark;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dark = gThemes.count && OKThemeIsDark(gThemes[0], OKThemeInfo(gThemes[0])); });
    return dark;
}

static void OKLoadThemes(void) {
    gThemes = OKEnabledThemes(OKReadPrefs());
    if (!gThemes.count) return;
    gThemeBundles = OKThemeBundleIDs(gThemes);
    gThemeCache = [NSCache new];
}

// A dark theme's white icon (Gmail, …) in the theme's dark style (cached);
// any other icon is returned as it is.
static UIImage *OKDarkAppIcon(NSString *bid, UIImage *img) {
    if (!img || !bid || !OKThemeDark()) return img;
    NSString *key = [NSString stringWithFormat:@"dark/%@/%p/%.0fx%.0f@%.0f", bid, img.CGImage, img.size.width, img.size.height, img.scale];
    id hit = [gThemeCache objectForKey:key];
    if (hit) return hit == NSNull.null ? img : hit;
    UIImage *d = OKDarkIcon(img, OK_DARK_MIN_BACKGROUND);
    [gThemeCache setObject:d ?: (id)NSNull.null forKey:key];
    return d ?: img;
}

static UIImage *OKThemeBundleImage(NSBundle *bundle, NSString *name) {
    NSString *bid = bundle.bundleIdentifier;
    if (!bid || !name.length || ![gThemeBundles containsObject:bid]) return nil;
    NSString *key = [NSString stringWithFormat:@"%@/%@", bid, name];
    id hit = [gThemeCache objectForKey:key];
    if (hit) return hit == NSNull.null ? nil : hit;
    BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    NSString *base = [name.stringByDeletingPathExtension stringByReplacingOccurrencesOfString:@"@2x" withString:@""];
    base = [base stringByReplacingOccurrencesOfString:@"@3x" withString:@""];
    NSString *path = OKThemeBundleFile(gThemes, bid, base, UIScreen.mainScreen.scale, pad);
    UIImage *img = path ? [UIImage imageWithContentsOfFile:path] : nil;
    [gThemeCache setObject:img ?: (id)NSNull.null forKey:key];
    return img;
}

// An app's themed icon, drawn at the requested size in the theme's shape.
static UIImage *OKThemeAppIcon(NSString *bid, CGFloat side, CGFloat scale) {
    NSArray *e = bid ? OKThemeAppIcons()[bid] : nil;
    if (!e || side <= 0) return nil;
    NSString *key = [NSString stringWithFormat:@"icon/%@/%.0f/%.0f", bid, side, scale];
    UIImage *hit = [gThemeCache objectForKey:key];
    if (hit) return hit;
    UIImage *src = OKDarkAppIcon(bid, [UIImage imageWithContentsOfFile:e[0]]);
    if (!src) return nil;
    if (!gThemeMask) {
        BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
        NSString *m = OKThemeBundleFile(gThemes, @"com.apple.mobileicons.framework", @"AppIconMask", 3, pad);
        gThemeMask = m ? [UIImage imageWithContentsOfFile:m] : nil;
    }
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = scale > 0 ? scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    BOOL mask = [e[1] boolValue];
    UIImage *themeMask = gThemeMask;
    UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGRect r = CGRectMake(0, 0, side, side);
        if (mask && !themeMask) [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:side * 0.225] addClip];
        [src drawInRect:r];
        if (mask && themeMask) [themeMask drawInRect:r blendMode:kCGBlendModeDestinationIn alpha:1];
    }];
    [gThemeCache setObject:out forKey:key];
    return out;
}

// Point size of UIKit's private icon formats.
static CGFloat OKIconFormatSide(int format) {
    switch (format) {
        case 0: return 29;    // small (Settings)
        case 1: return 40;    // Spotlight
        case 2: return 60;    // Home Screen
        case 5: return 40;
        case 10: return 20;
        case 12: return 60;
        case 15: return 32;
        default: return 29;
    }
}

%group ThemeBundles
%hook UIImage
+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle compatibleWithTraitCollection:(UITraitCollection *)tc {
    return OKThemeBundleImage(bundle ?: NSBundle.mainBundle, name) ?: %orig;
}
+ (UIImage *)imageNamed:(NSString *)name {
    return OKThemeBundleImage(NSBundle.mainBundle, name) ?: %orig;
}
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format scale:(CGFloat)scale {
    return OKThemeAppIcon(bid, OKIconFormatSide(format), scale) ?: %orig;
}
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format {
    return OKThemeAppIcon(bid, OKIconFormatSide(format), 0) ?: %orig;
}
%end
%end

// Settings' own rows: the theme's Bundles/com.apple.preferences-ui-framework
// icon for each (named after the row, as in older iOS), or the app's themed
// icon for app rows.
@interface PSSpecifier : NSObject
@property (nonatomic, copy) NSString *identifier;
@end
@interface PSTableCell : UITableViewCell
- (PSSpecifier *)specifier;
@end

static NSString *OKSettingsIconName(NSString *ident, NSString *title) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{ @"AIRPLANE_MODE": @"AirplaneMode", @"WIFI": @"WiFi", @"MOBILE_DATA_SETTINGS_ID": @"CellularData",
                 @"NOTIFICATIONS_ID": @"NotificationCenter", @"DO_NOT_DISTURB": @"DND", @"SCREEN_TIME": @"ScreenTime",
                 @"DISPLAY": @"Display", @"HOME_SCREEN": @"HomeScreen", @"ACCESSIBILITY": @"Accessibility", @"SIRI": @"Siri",
                 @"EMERGENCY_SOS": @"SOS", @"EXPOSURE_NOTIFICATION": @"ExposureNotification", @"BATTERY_USAGE": @"BatteryUsage",
                 @"STORE": @"AppStore", @"PASSWORDS": @"Passwords", @"CONTACTS": @"Contacts", @"CALENDAR": @"Calendar",
                 @"NOTES": @"Notes", @"REMINDERS": @"Reminders", @"VOICE_MEMOS": @"VoiceMemos", @"MESSAGES": @"Messages",
                 @"FACETIME": @"FaceTime", @"SAFARI": @"Safari", @"WEATHER": @"Weather", @"TRANSLATE": @"Translate",
                 @"MAPS": @"Maps", @"COMPASS": @"Compass", @"MEASURE": @"Measure", @"HEALTH": @"Health", @"CAMERA": @"Camera",
                 @"GAMECENTER": @"GameCenter", @"MUSIC": @"Music", @"TV": @"TVApp", @"TVAPP": @"TVApp", @"BOOKS": @"Books", @"IBOOKS": @"Books", @"PODCASTS": @"Podcasts",
                 @"STOCKS": @"Stocks", @"SHORTCUTS": @"Shortcuts", @"MAIL": @"Mail", @"PASSBOOK": @"Wallet", @"WALLET": @"Wallet",
                 @"FILES": @"Files", @"PERSONAL_HOTSPOT": @"PersonalHotspot", @"INTERNET_TETHERING": @"PersonalHotspot",
                 @"NEWS": @"News", @"FITNESS": @"com.apple.Fitness", @"HOME": @"com.apple.Home", @"CALCULATOR": @"com.apple.calculator",
                 @"CARRIER": @"Carrier", @"CARRIER_SETTINGS": @"CarrierSettings", @"LOCATION_SERVICES": @"Privacy" };
    });
    if ([ident isEqualToString:@"PASSCODE"]) return [title containsString:@"Face"] ? @"FaceID" : @"TouchID";
    return map[ident] ?: ident;
}

static UIImage *OKThemeSettingsIcon(PSSpecifier *spec, UIImage *orig) {
    NSString *ident = spec.identifier;
    if (!ident.length) return nil;
    CGSize size = orig.size.width > 0 ? orig.size : CGSizeMake(29, 29);
    if ([ident containsString:@"."] && OKThemeAppIcons()[ident])   // an app's row
        return OKThemeAppIcon(ident, size.width, orig.scale);
    NSString *title = [spec respondsToSelector:@selector(name)] ? [spec valueForKey:@"name"] : nil;
    NSBundle *pui = [NSBundle bundleWithIdentifier:@"com.apple.preferences-ui-framework"];
    UIImage *img = pui ? OKThemeBundleImage(pui, OKSettingsIconName(ident, title)) : nil;
    if (!img) return nil;
    if (CGSizeEqualToSize(img.size, size)) return img;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [img drawInRect:(CGRect){ CGPointZero, size }];
    }];
}

%group ThemeSettings
%hook PSTableCell
- (void)setIcon:(UIImage *)icon {
    UIImage *t = icon ? OKThemeSettingsIcon([self specifier], icon) : nil;
    %orig(t ?: icon);
}
%end
%end

// Rows with room for two lines (Privacy & Security, Home Screen) don't show the icon
// they're given: they take the row's own again each time they're drawn.
@interface PSMultilineTableCell : PSTableCell
@end
%group ThemeSettingsMultiline
%hook PSMultilineTableCell
- (void)updateConfigurationUsingState:(UICellConfigurationState *)state {
    %orig;
    UIListContentConfiguration *c = (id)self.contentConfiguration;
    if (![c isKindOfClass:UIListContentConfiguration.class] || !c.image) return;
    UIImage *t = OKThemeSettingsIcon([self specifier], c.image);
    if (!t) return;
    c = [c copy];
    c.image = t;
    self.contentConfiguration = c;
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
    if ([minimum compare:OK_IOS18 options:NSNumericSearch] == NSOrderedAscending) minimum = OK_IOS18;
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
        OKLoadThemes();
        if (gThemes.count) {
            %init(ThemeBundles);
            if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.Preferences"]
                && [NSClassFromString(@"PSTableCell") instancesRespondToSelector:@selector(setIcon:)]
                && [NSClassFromString(@"PSTableCell") instancesRespondToSelector:@selector(specifier)])
            {
                %init(ThemeSettings);
                if ([NSClassFromString(@"PSMultilineTableCell") isSubclassOfClass:NSClassFromString(@"PSTableCell")]
                    && [NSClassFromString(@"PSMultilineTableCell") instancesRespondToSelector:@selector(updateConfigurationUsingState:)])
                    %init(ThemeSettingsMultiline);
            }
        }
    }

    NSString *exe = [NSBundle mainBundle].executablePath;
    if (![exe hasPrefix:@"/private/var/containers/Bundle/Application/"] && ![exe hasPrefix:@"/var/containers/Bundle/Application/"]) return;
    NSDictionary *prefs = OKReadPrefs();
    OKContainerHome(prefs);
    OKVersion(prefs);
}
