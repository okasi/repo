#import <objc/message.h>
// Settings → OkasiKit: the hero header, one row per area of the kit (each
// with its own page), and AntiDarkSword's pane folded in as "Security".
#import "OKUI.h"
#import "OKHeroView.h"
#import "../Shared/OKContainersState.h"
#import "../Shared/OKThemes.h"
#include <notify.h>

#define ADS_BUNDLE @"/var/jb/Library/PreferenceBundles/AntiDarkSwordPrefs.bundle"

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSString *localizedName;
@end

static UITableView *OKTable(PSListController *c) {
    if ([c respondsToSelector:@selector(table)]) return [c table];
    @try { return [c valueForKey:@"_table"]; } @catch (id e) { return nil; }
}

static NSDictionary<NSString *, OKSection *> *OKSections(void) {
    static NSDictionary *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = @{
            @"security": [OKSection title:@"Security" subtitle:@"Exploit protection" symbol:@"shield.lefthalf.filled" color:0xFF6B6B color2:0xE5243B plist:nil blurb:nil],
            @"hotspot": [OKSection title:@"Personal Hotspot" subtitle:@"Keep awake · VPN sharing" symbol:@"personalhotspot" color:0x5EE584 color2:0x26B045 plist:@"Hotspot"
                                   blurb:@"Keep the hotspot alive, keep locked clients connected, and share your VPN with everything on it."],
            @"update": [OKSection title:@"Software Update" subtitle:@"Badge · OTA blocking" symbol:@"gearshape.2.fill" color:0xA9A9B3 color2:0x6E6E78 plist:@"Update"
                                  blurb:@"No red badge, no surprise downloads. Stay on the firmware your jailbreak needs."],
            @"appstore": [OKSection title:@"App Store" subtitle:@"Any version · newer-iOS apps" symbol:@"arrow.down.app.fill" color:0x52B6FF color2:0x1570F0 plist:@"AppStore"
                                    blurb:@"Download any version of any app, and install apps built for a newer iOS than this one."],
            @"containers": [OKSection title:@"Containers" subtitle:@"Separate app data" symbol:@"square.stack.3d.up.fill" color:0xFFBE4D color2:0xFF8500 plist:@"Containers"
                                      blurb:@"Several independent copies of an app's data, one long-press away."],
            @"performance": [OKSection title:@"Performance" subtitle:@"Trim background services" symbol:@"speedometer" color:0x8E83FF color2:0x5643E0 plist:@"Performance"
                                       blurb:@"Stop background diagnostics and indexing for a snappier, cooler phone."],
            @"keeprunning": [OKSection title:@"Keep Running" subtitle:@"Apps that never suspend" symbol:@"infinity" color:0x4FE3D0 color2:0x0FA3B1 plist:@"KeepRunning"
                                       blurb:@"Chosen apps stay alive in the background, even with the phone locked."],
            @"animations": [OKSection title:@"Animations" subtitle:@"Speed · TV lock · pop-outs" symbol:@"wand.and.stars" color:0xFF8AD8 color2:0xC23BD4 plist:@"Animations"
                                      blurb:@"Snappier SpringBoard, an old-TV lock, and iOS 26 button pop-outs."],
            @"lockscreen": [OKSection title:@"Lock Screen" subtitle:@"Wake to the Home Screen" symbol:@"lock.open.fill" color:0x9AA5FF color2:0x5865F2 plist:@"LockScreen"
                                      blurb:@"Skip the Lock Screen: wake straight to the Home Screen."],
            @"themes": [OKSection title:@"Themes" subtitle:@"Anemone-style icon themes" symbol:@"paintbrush.fill" color:0xFFB36B color2:0xE0457B plist:@"Themes"
                                  blurb:@"Anemone and SnowBoard icon themes, applied live — no respring."],
            @"notifications": [OKSection title:@"Notifications" subtitle:@"App-coloured banners" symbol:@"bell.badge.fill" color:0xFF8A65 color2:0xF0413A plist:@"Notifications"
                                         blurb:@"Banners and Lock Screen notifications wear their app's colours."],
            @"controlcenter": [OKSection title:@"Control Center" subtitle:@"Real Wi-Fi & Bluetooth off" symbol:@"switch.2" color:0x7FA8FF color2:0x3D5AFE plist:@"ControlCenter"
                                         blurb:@"Make the Wi-Fi and Bluetooth buttons actually switch the radios off."],
            @"battery": [OKSection title:@"Battery" subtitle:@"Charge limit · always charge · MagSafe ring" symbol:@"battery.75" color:0xB4F05A color2:0x34C759 plist:@"Battery"
                                   blurb:@"Stop charging at a level you choose, or never let iOS pause it, with the MagSafe charging ring and an optional silent plug-in."],
            @"cleanup": [OKSection title:@"Clean Up" subtitle:@"Caches · logs · leftovers" symbol:@"sparkles" color:0x6FD8FF color2:0x1E9BEF plist:@"CleanUp"
                                   blurb:@"Clear caches, crash logs and leftover downloads in one tap."],
            @"extras": [OKSection title:@"Recommended" subtitle:@"Solid Glass · SFSymbols" symbol:@"star.fill" color:0xFFD54F color2:0xFFA000 plist:@"Extras"
                                  blurb:@"Great companions OkasiKit can't include, one tap away in Sileo."],
        };
    });
    return d;
}

// Root rows, grouped like Settings: protection & network, apps, look & feel, system, more.
static NSArray<NSArray<NSString *> *> *OKSectionGroups(void) {
    return @[ @[ @"security", @"hotspot", @"update" ],
              @[ @"appstore", @"containers", @"keeprunning" ],
              @[ @"animations", @"themes", @"lockscreen", @"notifications", @"controlcenter" ],
              @[ @"battery", @"performance", @"cleanup" ],
              @[ @"extras" ] ];
}

// How a theme is shown in the pane. Solid Glass's "Light" variant is its
// standard iOS 27 look, so it's listed as "Default (iOS 27)" (the folder and
// the saved setting keep the real name).
static NSString *OKThemeDisplayName(NSString *name) {
    return [name isEqualToString:@"Light"] ? @"Default (iOS 27)" : name;
}

// The theme in use, or @"" for Apple's icons.
static NSString *OKActiveTheme(void) {
    NSArray *t = OKEnabledThemes(OKReadPrefs());
    return t.count && [OKInstalledThemes() containsObject:t[0]] ? t[0] : @"";
}

// A blue checkmark on the chosen row, drawn as the accessory view so the
// cell's own refreshes can't clear it.
static void OKSetChecked(UITableViewCell *c, BOOL on) {
    if (!on) { c.accessoryView = nil; return; }
    UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]];
    v.tintColor = UIColor.systemBlueColor;
    c.accessoryView = v;
}

static NSString *OKBytes(unsigned long long b) {
    return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile];
}

#pragma mark - Root

// Private PSSpecifier API for list/segment values (present since iOS 5).
@interface PSSpecifier (OKValues)
@property (nonatomic, retain) NSArray *values;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
@end

@implementation OKRootListController {
    OKHeroView *_hero;
    CGFloat _heroWidth;
}

- (PSSpecifier *)linkFor:(NSString *)sid detail:(Class)detail {
    OKSection *sec = OKSections()[sid];
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:sec.title target:self set:nil get:@selector(statusFor:) detail:detail cell:PSLinkCell edit:nil];
    [s setProperty:sid forKey:@"id"];
    s.identifier = sid;   // prefs:root=OkasiKit&path=<id> deep links
    [s setProperty:sec forKey:@"okSection"];
    [s setProperty:OKTile(sec.symbol, sec.color, sec.color2, 29) forKey:@"iconImage"];
    return s;
}

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *specs = [NSMutableArray array];

    // AntiDarkSword keeps its own pane (and code); it is reached from here only.
    Class ads = nil;
    NSBundle *adsBundle = [NSBundle bundleWithPath:ADS_BUNDLE];
    if ([adsBundle load]) ads = adsBundle.principalClass ?: NSClassFromString(@"AntiDarkSwordPrefsRootListController");

    for (NSArray *group in OKSectionGroups()) {
        [specs addObject:[PSSpecifier groupSpecifierWithName:nil]];
        for (NSString *sid in group) {
            if ([sid isEqual:@"security"]) { if (ads) [specs addObject:[self linkFor:sid detail:ads]]; continue; }
            [specs addObject:[self linkFor:sid detail:[OKSectionController class]]];
        }
    }

    PSSpecifier *about = [PSSpecifier groupSpecifierWithName:nil];
    [about setProperty:[NSString stringWithFormat:@"OkasiKit %s by okasi · GPL-3.0\n\nAntiDarkSword by EolnMsuk · ios-hotspot-vpn-keepalive by maliv2 · MuffinStore by mineek · version spoof idea from appstoretroller · service list from flylarb/iOS-Performance-Tweaks · Containers inspired by Crane (opa334) · Animations, Keep Running, Notifications, Control Center, Battery and Clean Up are OkasiKit's own takes on Speedster, TVLock, PopOutButtons, Immortalizer, Velvet, RealCC, ChargeLimiter, MagSafe Enabler and iCleaner.", OK_VERSION] forKey:@"footerText"];
    [about setProperty:@1 forKey:@"footerAlignment"];
    [specs addObject:about];

    PSSpecifier *respring = [PSSpecifier preferenceSpecifierNamed:@"Respring" target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    respring.buttonAction = @selector(respring);
    [respring setProperty:OKTile(@"arrow.clockwise", OKHex(0xFF7AA8), OKHex(0xE0306E), 29) forKey:@"iconImage"];
    [specs addObject:respring];

    PSSpecifier *source = [PSSpecifier preferenceSpecifierNamed:@"Source Code" target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    source.buttonAction = @selector(openSource);
    [source setProperty:OKTile(@"chevron.left.forwardslash.chevron.right", OKHex(0x4A4A55), OKHex(0x1F1F26), 29) forKey:@"iconImage"];
    [specs addObject:source];

    _specifiers = specs;
    return _specifiers;
}

// The grey value on the right of each row.
- (id)statusFor:(PSSpecifier *)s {
    NSDictionary *p = OKReadPrefs();
    NSString *sid = [s propertyForKey:@"id"];
    if ([sid isEqual:@"hotspot"]) {
        BOOL a = OKBool(p, @"hotspotKeepAwake"), v = OKBool(p, @"hotspotVPN");
        return a && v ? @"On" : a ? @"Awake" : v ? @"VPN" : @"Off";
    }
    if ([sid isEqual:@"update"]) return OKBool(p, @"blockOTA") ? @"Blocked" : OKBool(p, @"hideOTABadge") ? @"Badge Hidden" : @"Off";
    if ([sid isEqual:@"appstore"]) {
        NSInteger m = OKInt(p, @"storeSpoofMode");
        return m == 0 ? (OKBool(p, @"allowNewerApps") ? @"Newer Apps" : @"Off") : [NSString stringWithFormat:@"iOS %@", p[@"storeSpoofVersion"] ?: @"18.7"];
    }
    if ([sid isEqual:@"containers"]) {
        if (!OKBool(p, @"containersEnabled")) return @"Off";
        NSUInteger n = OKContainersActiveMap(OKContainersLoad()).count;
        return n ? [NSString stringWithFormat:@"%lu Switched", (unsigned long)n] : @"On";
    }
    if ([sid isEqual:@"performance"]) {
        if (!OKBool(p, @"perfEnabled")) return @"Off";
        NSUInteger n = 0;
        for (NSString *l in OKPerfServices()) { id v = p[[@"perf." stringByAppendingString:l]]; if (!v || [v boolValue]) n++; }
        return [NSString stringWithFormat:@"%lu Trimmed", (unsigned long)n];
    }
    if ([sid isEqual:@"keeprunning"]) {
        NSUInteger n = [p[@"keepAliveApps"] isKindOfClass:NSArray.class] ? [p[@"keepAliveApps"] count] : 0;
        return (p[@"keepAliveEnabled"] && !OKBool(p, @"keepAliveEnabled")) ? @"Off" : n ? [NSString stringWithFormat:@"%lu App%@", (unsigned long)n, n == 1 ? @"" : @"s"] : @"None";
    }
    if ([sid isEqual:@"animations"]) {
        double sp = [p[@"animSpeed"] doubleValue];
        NSUInteger fx = OKBool(p, @"tvLock") + OKBool(p, @"popOutButtons") + OKBool(p, @"animNoFlyIn") + OKBool(p, @"animNoJiggle");
        if (sp > 1.01) return [NSString stringWithFormat:@"%@×", @(sp)];
        return fx ? @"On" : @"Off";
    }
    if ([sid isEqual:@"themes"]) {
        NSArray *t = [p[@"themes"] isKindOfClass:NSArray.class] ? p[@"themes"] : @[];
        if (!OKBool(p, @"themingEnabled") || !t.count) return @"Off";
        return OKThemeDisplayName(t[0]);
    }
    if ([sid isEqual:@"lockscreen"]) return OKBool(p, @"skipLockScreen") ? @"Skipped" : @"Off";
    if ([sid isEqual:@"notifications"]) return OKBool(p, @"bannerTint") ? @"Tinted" : @"Off";
    if ([sid isEqual:@"controlcenter"]) return OKBool(p, @"ccWifiOff") || OKBool(p, @"ccBluetoothOff") ? @"On" : @"Off";
    if ([sid isEqual:@"battery"]) {
        if (OKBool(p, @"chargeLimitEnabled")) return [NSString stringWithFormat:@"%ld%%", (long)(OKInt(p, @"chargeLimit") ?: 80)];
        return OKBool(p, @"chargeSound") ? @"Off" : @"Silent";
    }
    if ([sid isEqual:@"cleanup"]) {
        NSDictionary *c = [NSDictionary dictionaryWithContentsOfFile:OK_CLEAN_PATH];
        return c ? [NSString stringWithFormat:@"%@ Freed", OKBytes([c[@"bytes"] unsignedLongLongValue])] : nil;
    }
    return nil;
}

// Link cells don't draw a getter's value on every iOS, so put the status in
// the cell's value label ourselves (adding one if the cell style has none).
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [super tableView:tv cellForRowAtIndexPath:ip];
    PSSpecifier *s = [self specifierAtIndexPath:ip];
    if (![s propertyForKey:@"id"]) return cell;
    NSString *status = [self statusFor:s];
    UILabel *l = cell.detailTextLabel;
    if (l) { l.text = status; return cell; }
    l = [cell.contentView viewWithTag:0x0C];
    if (!l) {
        l = [UILabel new];
        l.tag = 0x0C;
        l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        l.textColor = UIColor.secondaryLabelColor;
        l.textAlignment = NSTextAlignmentRight;
        l.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:l];
        [NSLayoutConstraint activateConstraints:@[
            [l.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-4],
            [l.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        ]];
    }
    l.text = status;
    return cell;
}

- (NSArray<OKChip *> *)chips {
    NSDictionary *p = OKReadPrefs();
    NSDictionary *S = OKSections();
    NSMutableDictionary *on = [p mutableCopy];
    on[@"_fast"] = @([p[@"animSpeed"] doubleValue] > 1.01);
    on[@"_kept"] = @((!p[@"keepAliveEnabled"] || OKBool(p, @"keepAliveEnabled")) && [p[@"keepAliveApps"] isKindOfClass:NSArray.class] && [p[@"keepAliveApps"] count] > 0);
    NSArray *defs = @[
        @[ @"Hotspot", @"personalhotspot", @"hotspotKeepAwake", @"hotspot" ],
        @[ @"VPN Share", @"lock.shield.fill", @"hotspotVPN", @"hotspot" ],
        @[ @"OTA Blocked", @"nosign", @"blockOTA", @"update" ],
        @[ @"Newer Apps", @"arrow.down.app.fill", @"allowNewerApps", @"appstore" ],
        @[ @"Containers", @"square.stack.3d.up.fill", @"containersEnabled", @"containers" ],
        @[ @"Kept Alive", @"infinity", @"_kept", @"keeprunning" ],
        @[ @"Fast Motion", @"hare.fill", @"_fast", @"animations" ],
        @[ @"Charge Limit", @"battery.75", @"chargeLimitEnabled", @"battery" ],
        @[ @"Trimmed", @"bolt.fill", @"perfEnabled", @"performance" ],
    ];
    NSMutableArray *chips = [NSMutableArray array];
    for (NSArray *d in defs) {
        OKChip *c = [OKChip new];
        c.title = d[0]; c.symbol = d[1]; c.on = OKBool(on, d[2]);
        c.tint = [((OKSection *)S[d[3]]).color colorWithAlphaComponent:1];
        [chips addObject:c];
    }
    return chips;
}

- (void)refreshHero {
    UITableView *t = OKTable(self);
    if (!t) return;
    if (!_hero) _hero = [OKHeroView new];
    _hero.chips = [self chips];
    CGFloat w = t.bounds.size.width;
    _heroWidth = w;
    _hero.frame = CGRectMake(0, 0, w, [_hero heightForWidth:w]);
    t.tableHeaderView = _hero;   // re-assigning makes the table pick up the new height
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"OkasiKit";
    self.navigationItem.title = @"";
    if (@available(iOS 14.0, *)) self.navigationItem.backButtonTitle = @"OkasiKit";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];   // statuses may have changed on a sub-page
    [self refreshHero];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (fabs(OKTable(self).bounds.size.width - _heroWidth) > 0.5) [self refreshHero];
}

// Show the title in the navigation bar only once the hero has scrolled away.
- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if ([PSListController instancesRespondToSelector:@selector(scrollViewDidScroll:)]) [super scrollViewDidScroll:sv];
    BOOL past = sv.contentOffset.y + sv.adjustedContentInset.top > _hero.bounds.size.height * 0.55;
    NSString *want = past ? @"OkasiKit" : @"";
    if (![self.navigationItem.title isEqual:want]) self.navigationItem.title = want;
}

@end

#pragma mark - Section pages

@interface OKSectionHeader : UIView
@end
@implementation OKSectionHeader {
    UIImageView *_icon;
    UILabel *_title, *_blurb;
}
- (instancetype)initWithSection:(OKSection *)sec {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _icon = [[UIImageView alloc] initWithImage:OKTile(sec.symbol, sec.color, sec.color2, 64)];
    _icon.layer.shadowColor = sec.color2.CGColor;
    _icon.layer.shadowOpacity = 0.45;
    _icon.layer.shadowRadius = 14;
    _icon.layer.shadowOffset = CGSizeMake(0, 6);
    [self addSubview:_icon];
    _title = [UILabel new];
    _title.text = sec.title;
    _title.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
    _title.textAlignment = NSTextAlignmentCenter;
    _title.textColor = UIColor.labelColor;
    [self addSubview:_title];
    _blurb = [UILabel new];
    _blurb.text = sec.blurb;
    _blurb.font = [UIFont systemFontOfSize:15];
    _blurb.textColor = UIColor.secondaryLabelColor;
    _blurb.textAlignment = NSTextAlignmentCenter;
    _blurb.numberOfLines = 0;
    [self addSubview:_blurb];
    return self;
}
- (CGFloat)heightForWidth:(CGFloat)w {
    CGFloat bh = [_blurb sizeThatFits:CGSizeMake(w - 64, CGFLOAT_MAX)].height;
    return 20 + 64 + 14 + 30 + 6 + bh + 10;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    _icon.frame = CGRectMake((w - 64) / 2, 20, 64, 64);
    _title.frame = CGRectMake(16, 98, w - 32, 30);
    CGFloat bh = [_blurb sizeThatFits:CGSizeMake(w - 64, CGFLOAT_MAX)].height;
    _blurb.frame = CGRectMake(32, 134, w - 64, bh);
}
@end

static UISlider *OKFindSlider(UIView *v) {
    if ([v isKindOfClass:UISlider.class]) return (UISlider *)v;
    for (UIView *c in v.subviews) { UISlider *s = OKFindSlider(c); if (s) return s; }
    return nil;
}

// The limit moves in steps of 5 (the slider's 10 segments over 50–100%).
static long OKLimitStep(float v) { return MIN(100, MAX(50, lroundf(v / 5) * 5)); }

@implementation OKSectionController {
    OKSectionHeader *_header;
    CGFloat _headerWidth;
    __weak UISlider *_limitSlider;   // Battery's Stop At slider
}

- (OKSection *)section { return [self.specifier propertyForKey:@"okSection"]; }

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *specs = [[self loadSpecifiersFromPlistName:self.section.plist target:self] mutableCopy] ?: [NSMutableArray array];
    NSString *plist = self.section.plist;
    if ([plist isEqual:@"Containers"]) [specs addObjectsFromArray:[self containerRows]];
    if ([plist isEqual:@"KeepRunning"]) [specs addObjectsFromArray:[self keepRows]];
    if ([plist isEqual:@"Themes"]) [specs addObjectsFromArray:[self themeRows]];
    if ([plist isEqual:@"Battery"]) [specs addObjectsFromArray:[self batteryRows]];
    if ([plist isEqual:@"CleanUp"]) [specs addObjectsFromArray:[self cleanRows]];
    // Controls that only matter while their master switch is on.
    NSDictionary *deps = @{ @"chargeLimit": @"chargeLimitEnabled", @"bannerTintStrength": @"bannerTint", @"bannerBorder": @"bannerTint" };
    NSDictionary *prefs = OKReadPrefs();
    for (PSSpecifier *s in specs) {
        NSString *master = deps[[s propertyForKey:@"key"] ?: @""];
        if (master) [s setProperty:@(OKBool(prefs, master)) forKey:@"enabled"];
    }
    // Features SpringBoard couldn't hook on this iOS version (it records the ones it could).
    NSDictionary *feat = [NSDictionary dictionaryWithContentsOfFile:OK_FEATURES_PATH];
    if (feat) {
        NSDictionary *need = @{ @"animSpeed": @"speed", @"animNoFlyIn": @"flyIn", @"animNoJiggle": @"jiggle", @"tvLock": @"tvLock",
                                @"popOutButtons": @"popOut", @"keepAliveEnabled": @"keepAlive", @"bannerTint": @"banners",
                                @"bannerBorder": @"banners", @"bannerTintStrength": @"banners", @"ccWifiOff": @"ccWifi", @"ccBluetoothOff": @"ccBluetooth", @"themingEnabled": @"themes", @"chargeSound": @"chargeSound", @"magsafeAnimation": @"magsafe", @"skipLockScreen": @"skipLock" };
        NSMutableArray *missing = [NSMutableArray array];
        for (PSSpecifier *s in specs) {
            NSString *f = need[[s propertyForKey:@"key"] ?: @""];
            if (!f || [feat[f] boolValue]) continue;
            [s setProperty:@NO forKey:@"enabled"];
            if (s.name.length) [missing addObject:s.name];
        }
        if (missing.count) {
            PSSpecifier *g = [PSSpecifier groupSpecifierWithName:nil];
            [g setProperty:[NSString stringWithFormat:@"Not available on iOS %@ yet: %@.", feat[@"ios"] ?: UIDevice.currentDevice.systemVersion,
                            [missing componentsJoinedByString:@", "]] forKey:@"footerText"];
            [specs addObject:g];
        }
    }
    if ([plist isEqual:@"Battery"]) {
        // The slider has no room for its value; show it as its own row above.
        NSUInteger i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"chargeLimit"]; }];
        if (i != NSNotFound)
            [specs insertObject:[self valueRow:@"Stop At" value:[NSString stringWithFormat:@"%ld%%", (long)(OKInt(prefs, @"chargeLimit") ?: 80)]] atIndex:i];
        // Wireless Charging Speed in watts. Each step of the charge-rate index
        // caps the battery's charge current at another 10% of its design
        // capacity (index 7: 0.1 C, 6: 0.2 C, 5: 0.3 C; measured on an iPhone 8),
        // so show that current at a nominal 3.85 V for this phone's battery.
        double cap = [[NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH][@"designCapacity"] doubleValue];
        for (PSSpecifier *sp in specs) {
            if (![[sp propertyForKey:@"key"] isEqual:@"wirelessRate"] || cap < 500) continue;
            NSMutableArray *titles = [NSMutableArray array];
            for (NSNumber *v in sp.values) {
                int idx = v.intValue;
                if (idx <= 0) { [titles addObject:@"Full"]; continue; }
                double w = (8 - idx) * 0.1 * cap / 1000.0 * 3.85;
                [titles addObject:[NSString stringWithFormat:@"%.1f W", w]];
            }
            [sp setValues:sp.values titles:titles];
        }
    }
    if ([self.section.plist isEqual:@"Performance"]) {
        // The per-service switches only matter while trimming is on.
        BOOL on = OKBool(OKReadPrefs(), @"perfEnabled");
        for (PSSpecifier *s in specs)
            if ([[s propertyForKey:@"key"] hasPrefix:@"perf."]) [s setProperty:@(on) forKey:@"enabled"];
    }
    _specifiers = specs;
    return _specifiers;
}

// Containers page: which apps have extra containers, and which one is active.
- (NSArray *)containerRows {
    NSDictionary *apps = OKContainersLoad()[@"apps"];
    if (!apps.count) return @[];
    NSMutableArray *rows = [NSMutableArray array];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Apps"];
    [g setProperty:@"Switch containers from each app's icon menu." forKey:@"footerText"];
    [rows addObject:g];
    for (NSString *bid in [apps.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *app = apps[bid];
        NSString *active = @"Default";
        NSUInteger n = 0;
        for (NSDictionary *c in app[@"containers"]) {
            if ([c[@"deleted"] boolValue]) continue;
            n++;
            if ([c[@"id"] isEqual:app[@"active"]]) active = c[@"name"] ?: @"Unnamed";
        }
        NSString *name = [(LSApplicationProxy *)[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] localizedName] ?: bid;
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:name target:self set:nil get:@selector(valueFor:) detail:nil cell:PSTitleValueCell edit:nil];
        [s setProperty:[NSString stringWithFormat:@"%@ · %lu more", active, (unsigned long)n] forKey:@"okValue"];
        [rows addObject:s];
    }
    return rows;
}

- (id)valueFor:(PSSpecifier *)s { return [s propertyForKey:@"okValue"]; }

- (PSSpecifier *)valueRow:(NSString *)title value:(NSString *)value {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:@selector(valueFor:) detail:nil cell:PSTitleValueCell edit:nil];
    [s setProperty:value ?: @"—" forKey:@"okValue"];
    return s;
}

// Keep Running page: one switch per kept app (they're added from the icon menu).
- (NSArray *)keepRows {
    NSDictionary *p = OKReadPrefs();
    NSArray *apps = [p[@"keepAliveApps"] isKindOfClass:NSArray.class] ? p[@"keepAliveApps"] : @[];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Apps"];
    if (!apps.count) [g setProperty:@"No apps yet. Long-press an app's icon and choose Keep Running." forKey:@"footerText"];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:g];
    for (NSString *bid in apps) {
        NSString *name = [(LSApplicationProxy *)[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] localizedName] ?: bid;
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:name target:self set:@selector(setKept:specifier:) get:@selector(kept:) detail:nil cell:PSSwitchCell edit:nil];
        [s setProperty:bid forKey:@"okApp"];
        [rows addObject:s];
    }
    return rows;
}

- (id)kept:(PSSpecifier *)s {
    NSArray *apps = OKReadPrefs()[@"keepAliveApps"];
    return @([apps isKindOfClass:NSArray.class] && [apps containsObject:[s propertyForKey:@"okApp"]]);
}

- (void)setKept:(id)value specifier:(PSSpecifier *)s {
    NSArray *cur = OKReadPrefs()[@"keepAliveApps"];
    NSMutableArray *apps = [([cur isKindOfClass:NSArray.class] ? cur : @[]) mutableCopy];
    NSString *bid = [s propertyForKey:@"okApp"];
    [apps removeObject:bid];
    if ([value boolValue]) [apps addObject:bid];
    OKWriteSetting(@"keepAliveApps", apps);
    notify_post(OK_NOTIFY_APPLY);
}

// Themes page: every installed theme, the chosen one first.
// Themes page: a pick-one list, like Settings' own choice lists. "Default
// Icons" means no theme; tapping a theme makes it the only one in use.
static UIImage *OKRowIcon(UIImage *src, UIColor *fill, NSString *symbol) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6.5] addClip];
        if (src) { [src drawInRect:CGRectMake(0, 0, 29, 29)]; return; }
        [fill setFill]; UIRectFill(CGRectMake(0, 0, 29, 29));
        UIImage *g = [[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
                      imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [g drawInRect:CGRectMake((29 - g.size.width) / 2, (29 - g.size.height) / 2, g.size.width, g.size.height)];
    }];
}

- (NSArray *)themeRows {
    NSArray *installed = OKInstalledThemes();
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Icon Theme"];
    [g setProperty:installed.count
        ? @"Choose one. Only one theme can be used at a time; picking another replaces it. Original Icons are Apple's own. Icons change right away on the Home Screen, dock, folders, App Library, app switcher and in Settings."
        : @"No themes installed yet. Install an Anemone or SnowBoard theme from Sileo (Recommended → Solid Glass, for example), then choose it here." forKey:@"footerText"];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:g];
    NSMutableArray *names = [NSMutableArray arrayWithObject:@""];
    [names addObjectsFromArray:installed];
    for (NSString *name in names) {
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:name.length ? OKThemeDisplayName(name) : @"Original Icons" target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        [s setProperty:@YES forKey:@"enabled"];
        [s setProperty:name forKey:@"okTheme"];
        UIImage *icon = nil;
        if (name.length) {
            icon = [UIImage imageWithContentsOfFile:[OKThemePath(name) stringByAppendingPathComponent:@"icon.png"]];
            if (!icon) {
                NSDictionary *icons = OKThemeIcons(name);
                NSString *any = icons[@"com.apple.Preferences"] ?: icons.allValues.firstObject;
                if (any) icon = [UIImage imageWithContentsOfFile:any];
            }
        }
        [s setProperty:OKRowIcon(icon, UIColor.systemGrayColor, name.length ? @"paintbrush.fill" : @"app") forKey:@"iconImage"];
        [rows addObject:s];
    }
    return rows;
}

- (void)chooseTheme:(NSString *)name {
    BOOL on = name.length > 0;
    OKWriteSetting(@"themes", on ? @[ name ] : @[]);
    OKWriteSetting(@"themingEnabled", @(on));
    CFPreferencesSetValue(CFSTR("themingEnabled"), (__bridge CFPropertyListRef)@(on), (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    CFPreferencesSetValue(CFSTR("themes"), (__bridge CFPropertyListRef)(on ? @[ name ] : @[]), (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    notify_post(OK_NOTIFY_APPLY);
    UITableView *tv = OKTable(self);
    for (UITableViewCell *c in tv.visibleCells) {
        PSSpecifier *sp = [c respondsToSelector:@selector(specifier)] ? [(id)c specifier] : nil;
        NSString *t = [sp propertyForKey:@"okTheme"];
        if (t) OKSetChecked(c, [t isEqual:name]);
    }
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if ([PSListController instancesRespondToSelector:_cmd]) [super tableView:tv willDisplayCell:cell forRowAtIndexPath:ip];
    NSString *t = [[self specifierAtIndexPath:ip] propertyForKey:@"okTheme"];
    if (t) OKSetChecked(cell, [t isEqual:OKActiveTheme()]);
    // Stop At slider: report every move so its value row follows the finger.
    if ([[[self specifierAtIndexPath:ip] propertyForKey:@"key"] isEqual:@"chargeLimit"]) {
        UISlider *sl = OKFindSlider(cell);
        _limitSlider = sl;
        if (sl && ![sl.allTargets containsObject:self]) {
            sl.continuous = YES;
            [sl addTarget:self action:@selector(okLimitMoved:) forControlEvents:UIControlEventValueChanged];
            [sl addTarget:self action:@selector(okLimitReleased:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        }
    }
}

- (void)okShowLimit:(long)v {
    for (PSSpecifier *s in _specifiers) {
        if (![s.name isEqual:@"Stop At"]) continue;
        NSString *text = [NSString stringWithFormat:@"%ld%%", v];
        [s setProperty:text forKey:@"okValue"];
        // Change the label in place: reloading a row mid-drag can disturb the slider.
        NSIndexPath *ip = [self indexPathForSpecifier:s];
        UITableViewCell *c = ip ? [OKTable(self) cellForRowAtIndexPath:ip] : nil;
        if (c) { c.detailTextLabel.text = text; [c setNeedsLayout]; }
        break;
    }
}

- (void)okLimitMoved:(UISlider *)sl { [self okShowLimit:OKLimitStep(sl.value)]; }

// Save once the finger lifts (okctl re-applies the limit on every save).
- (void)okLimitReleased:(UISlider *)sl {
    for (PSSpecifier *s in _specifiers) {
        if (![[s propertyForKey:@"key"] isEqual:@"chargeLimit"]) continue;
        _limitSlider = nil;   // the slider may still say it's tracking here
        [self setPreferenceValue:@(OKLimitStep(sl.value)) specifier:s];
        _limitSlider = sl;
        break;
    }
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSString *t = [[self specifierAtIndexPath:ip] propertyForKey:@"okTheme"];
    if (!t) { [super tableView:tv didSelectRowAtIndexPath:ip]; return; }
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (![t isEqual:OKActiveTheme()]) [self chooseTheme:t];
}

// Battery page: live numbers from okctl.
- (NSArray *)batteryRows {
    NSDictionary *b = [NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH];
    if (!b) return @[];
    NSString *state = [b[@"paused"] boolValue] ? @"Paused at Limit" : [b[@"charging"] boolValue] ? @"Charging" : [b[@"plugged"] boolValue] ? @"Not Charging" : @"On Battery";
    if ([b[@"plugged"] boolValue]) {   // which charger: "Charging · Wireless 5 W"
        NSString *kind = [b[@"wireless"] boolValue] ? @"Wireless" : @"Cable";
        state = [b[@"watts"] intValue] > 0 ? [NSString stringWithFormat:@"%@ · %@ %d W", state, kind, [b[@"watts"] intValue]] : [NSString stringWithFormat:@"%@ · %@", state, kind];
    }
    return @[ [PSSpecifier groupSpecifierWithName:@"Now"],
              [self valueRow:@"Level" value:[NSString stringWithFormat:@"%@%%", b[@"level"]]],
              [self valueRow:@"Status" value:state],
              [self valueRow:@"Charging Power" value:[b[@"charging"] boolValue] ? [NSString stringWithFormat:@"%.1f W into battery", [b[@"batteryWatts"] doubleValue]] : @"—"],
              [self valueRow:@"Temperature" value:[NSString stringWithFormat:@"%.1f °C", [b[@"temperature"] doubleValue]]],
              [self valueRow:@"Charge Cycles" value:[b[@"cycles"] description]] ];
}

- (NSArray *)cleanRows {
    NSDictionary *c = [NSDictionary dictionaryWithContentsOfFile:OK_CLEAN_PATH];
    if (!c) return @[];
    NSString *when = [NSDateFormatter localizedStringFromDate:c[@"date"] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
    return @[ [PSSpecifier groupSpecifierWithName:@"Last Clean"],
              [self valueRow:@"Freed" value:OKBytes([c[@"bytes"] unsignedLongLongValue])],
              [self valueRow:@"When" value:when] ];
}

- (void)cleanNow {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Cleaning…" message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spin.translatesAutoresizingMaskIntoConstraints = NO;
    [spin startAnimating];
    [a.view addSubview:spin];
    [NSLayoutConstraint activateConstraints:@[ [spin.centerXAnchor constraintEqualToAnchor:a.view.centerXAnchor],
                                               [spin.bottomAnchor constraintEqualToAnchor:a.view.bottomAnchor constant:-20] ]];
    __block int token = 0;
    __block BOOL done = NO;
    __weak typeof(self) weakSelf = self;
    void (^finish)(BOOL) = ^(BOOL ok) {
        if (done) return;
        done = YES;
        notify_cancel(token);
        [a dismissViewControllerAnimated:YES completion:^{
            NSDictionary *c = [NSDictionary dictionaryWithContentsOfFile:OK_CLEAN_PATH];
            NSString *msg = ok ? [NSString stringWithFormat:@"Freed %@ from %@ items.", OKBytes([c[@"bytes"] unsignedLongLongValue]), c[@"items"]]
                               : @"OkasiKit's helper didn't answer. Try again after a respring.";
            UIAlertController *r = [UIAlertController alertControllerWithTitle:ok ? @"All Clean" : @"Clean Up Failed" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [r addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:r animated:YES completion:nil];
            [weakSelf reloadSpecifiers];
        }];
    };
    [self presentViewController:a animated:YES completion:^{
        notify_register_dispatch(OK_NOTIFY_CLEAN_DONE, &token, dispatch_get_main_queue(), ^(int t) { finish(YES); });
        notify_post(OK_NOTIFY_CLEAN);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finish(NO); });
    }];
}

- (void)openSileo:(NSString *)url {
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
}
- (void)previewTV { notify_post("com.okasi.okasikit/preview-tv"); }
- (void)previewPopOut { notify_post("com.okasi.okasikit/preview-popout"); }
- (void)getSolidGlass { [self openSileo:@"sileo://source/https://ivintagelover.github.io/repo/"]; }
- (void)getSFSymbols { [self openSileo:@"sileo://source/https://poomsmart.github.io/repo/"]; }

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    // While the finger is on the Stop At slider, only show the value; it's
    // saved once, on release (okLimitReleased:).
    if ([key isEqual:@"chargeLimit"] && _limitSlider.isTracking) { [self okShowLimit:OKLimitStep([value floatValue])]; return; }
    [super setPreferenceValue:value specifier:specifier];
    if ([key isEqual:@"perfEnabled"] || [key isEqual:@"chargeLimitEnabled"] || [key isEqual:@"bannerTint"] || [key isEqual:@"themingEnabled"]) [self reloadSpecifiers];
    if ([key isEqual:@"chargeLimit"]) {
        // Sliders report every step while dragging: keep whole numbers and
        // update only the "Stop At" row. Reloading the page here would swap
        // the slider out from under the finger and end the drag.
        long v = OKLimitStep([value floatValue]);
        OKWriteSetting(key, @(v));
        [self okShowLimit:v];
        return;
    }
    if ([key isEqual:@"chargeLimitEnabled"])   // okctl rewrites battery.plist; show the new state
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self reloadSpecifiers]; });
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.section.title;
}

- (void)refreshHeader {
    UITableView *t = OKTable(self);
    if (!t || !self.section) return;
    if (!_header) _header = [[OKSectionHeader alloc] initWithSection:self.section];
    CGFloat w = t.bounds.size.width;
    _headerWidth = w;
    _header.frame = CGRectMake(0, 0, w, [_header heightForWidth:w]);
    t.tableHeaderView = _header;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshHeader];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (fabs(OKTable(self).bounds.size.width - _headerWidth) > 0.5) [self refreshHeader];
}

@end
