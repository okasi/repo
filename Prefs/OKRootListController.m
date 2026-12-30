#import <objc/message.h>
// Settings → OkasiKit: the hero header, one row per area of the kit (each
// with its own page), and the exploit protection's own pane as "Security".
#import <Preferences/PSTableCell.h>
#import "OKUI.h"
#import "OKHeroView.h"
#import "OKHistoryController.h"
#import "OKContainerController.h"
#import "OKDeviceController.h"
#import "../Shared/OKHotspot.h"
#import "../Shared/OKContainersState.h"
#import "../Shared/OKThemes.h"
#import "../Shared/OKSounds.h"
#import "../Shared/OKLook.h"
#import "../Shared/OKEmoji.h"
#import "../Shared/OKDNS.h"
#import "../Shared/OKRelay.h"
#import "OKRelayGuideController.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <notify.h>

#define ADS_BUNDLE @"/var/jb/Library/PreferenceBundles/AntiDarkSwordPrefs.bundle"

@interface PSSpecifier (OKKeyboard)
- (void)setKeyboardType:(UIKeyboardType)type autoCaps:(UITextAutocapitalizationType)caps autoCorrection:(UITextAutocorrectionType)correction;
@end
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
            @"security": [OKSection title:@"Security" subtitle:@"Exploit protection · fixes" symbol:@"shield.lefthalf.filled" color:0xFF6B6B color2:0xE5243B plist:nil
                                    blurb:@"Harden Safari, Messages and other apps against exploits, and patch bugs Apple never fixed on this iOS."],
            @"hotspot": [OKSection title:@"Personal Hotspot" subtitle:@"Keep awake · VPN · devices" symbol:@"personalhotspot" color:0x5EE584 color2:0x26B045 plist:@"Hotspot"
                                   blurb:@"Keep the hotspot alive, keep locked clients connected, share your VPN, and decide what each device on it may use."],
            @"remote": [OKSection title:@"Remote Access" subtitle:@"Tailscale · hotspot devices" symbol:@"globe" color:0x7C9CFF color2:0x3F51E0 plist:@"RemoteAccess"
                                  blurb:@"Reach this iPhone, and every device on its hotspot, from anywhere through your Tailscale account."],
            @"dns": [OKSection title:@"Private DNS" subtitle:@"Block ads · encrypted lookups" symbol:@"hand.raised.fill" color:0x5AD1C8 color2:0x1487A8 plist:@"DNS"
                               blurb:@"Block ads and trackers in every app, and keep your network from seeing which sites you look up."],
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
            @"lockscreen": [OKSection title:@"Lock Screen" subtitle:@"iOS 6 slide to unlock · skip" symbol:@"lock.open.fill" color:0x9AA5FF color2:0x5865F2 plist:@"LockScreen"
                                      blurb:@"Bring back iOS 6 and slide to unlock, or skip the Lock Screen and wake straight to the Home Screen."],
            @"themes": [OKSection title:@"Themes" subtitle:@"Anemone-style icon themes" symbol:@"paintbrush.fill" color:0xFFB36B color2:0xE0457B plist:@"Themes"
                                  blurb:@"Anemone and SnowBoard icon themes, applied live — no respring."],
            @"notifications": [OKSection title:@"Notifications" subtitle:@"App-coloured banners" symbol:@"bell.badge.fill" color:0xFF8A65 color2:0xF0413A plist:@"Notifications"
                                         blurb:@"Banners and Lock Screen notifications wear their app's colours."],
            @"controlcenter": [OKSection title:@"Control Center" subtitle:@"Real Wi-Fi & Bluetooth off" symbol:@"switch.2" color:0x7FA8FF color2:0x3D5AFE plist:@"ControlCenter"
                                         blurb:@"Make the Wi-Fi and Bluetooth buttons actually switch the radios off."],
            @"battery": [OKSection title:@"Battery" subtitle:@"History · charge limit · MagSafe ring" symbol:@"battery.75" color:0xB4F05A color2:0x34C759 plist:@"Battery"
                                   blurb:@"See how the battery is doing over time, stop charging at a level you choose, or never let iOS pause it, with the MagSafe charging ring, an optional silent plug-in and Low Power Mode while idle."],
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
    return @[ @[ @"security", @"dns", @"hotspot", @"remote", @"update" ],
              @[ @"appstore", @"containers", @"keeprunning" ],
              @[ @"animations", @"themes", @"lockscreen", @"notifications", @"controlcenter" ],
              @[ @"battery", @"performance", @"cleanup" ],
              @[ @"extras" ] ];
}

// How a theme is shown in the pane. Solid Glass's "Light" variant is its
// standard iOS 27 look, so it's listed as "Default (iOS 27)" (the folder and
// the saved setting keep the real name).
static NSString *OKThemeDisplayName(NSString *name) {
    return [name isEqualToString:@"Light"] ? @"Default (iOS 27)" : [name isEqualToString:OK_IOS6_THEME] ? @"iOS 6" : name;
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

// Link cells don't draw a getter's value on every iOS, so put it in the cell's value label ourselves
// (adding one if the cell style has none).
static void OKSetRowValue(UITableViewCell *cell, NSString *text) {
    UILabel *l = cell.detailTextLabel;
    if (l) { l.text = text; return; }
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
    l.text = text;
}

#pragma mark - Root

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

    // Exploit protection keeps its own pane and code (vendor/); it is reached from here only.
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
    [about setProperty:[NSString stringWithFormat:@"OkasiKit %s by okasi · GPL-3.0\n\nios-hotspot-vpn-keepalive by maliv2 · version list and version spoof ideas from MuffinStore and appstoretroller (mineek) · service list from flylarb/iOS-Performance-Tweaks · Containers inspired by Crane (opa334) · Animations, Keep Running, Notifications, Control Center, Battery and Clean Up are OkasiKit's own takes on Speedster, TVLock, PopOutButtons, Immortalizer, Velvet, RealCC, ChargeLimiter, MagSafe Enabler and iCleaner.", OK_VERSION] forKey:@"footerText"];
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
    if ([sid isEqual:@"remote"]) {
        if (!OKBool(p, @"tailscaleEnabled")) return @"Off";
        NSString *st = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH][@"state"];
        return [st isEqual:@"Running"] ? @"Connected" : [st isEqual:@"NeedsLogin"] ? @"Log In" : @"On";
    }
    if ([sid isEqual:@"update"]) return OKBool(p, @"blockOTA") ? @"Blocked" : OKBool(p, @"hideOTABadge") ? @"Badge Hidden" : @"Off";
    if ([sid isEqual:@"appstore"]) {
        NSInteger m = OKInt(p, @"storeSpoofMode");
        return m == 0 ? (OKBool(p, @"allowNewerApps") ? @"Newer Apps" : @"Off") : [NSString stringWithFormat:@"iOS %@", p[@"storeSpoofVersion"] ?: @"27.2"];
    }
    if ([sid isEqual:@"containers"]) {
        if (!OKBool(p, @"containersEnabled")) return @"Off";
        NSUInteger n = OKContainersActiveMap(OKContainersLoad()).count;
        return n ? [NSString stringWithFormat:@"%lu Switched", (unsigned long)n] : @"On";
    }
    if ([sid isEqual:@"performance"]) {
        if (!OKBool(p, @"perfEnabled")) return OKBool(p, @"siriOff") ? @"Siri Off" : @"Off";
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
        NSUInteger fx = OKBool(p, @"tvLock") + OKBool(p, @"popOutButtons") + OKBool(p, @"animNoFlyIn") + OKBool(p, @"animNoJiggle") + OKBool(p, @"animNoTilt")
            + OKBool(p, @"classicAnimations") + OKBool(p, @"classicKeyboard") + OKBool(p, @"classicSounds") + OKBool(p, @"classicHome") + OKBool(p, @"classicStatusBar") + OKBool(p, @"classicPopups") + OKBool(p, @"keyHaptics") + OKBool(p, @"newEmoji");
        if (sp > 1.01) return [NSString stringWithFormat:@"%@×", @(sp)];
        return fx ? @"On" : @"Off";
    }
    if ([sid isEqual:@"themes"]) {
        NSArray *t = [p[@"themes"] isKindOfClass:NSArray.class] ? p[@"themes"] : @[];
        if (!OKBool(p, @"themingEnabled") || !t.count) return @"Off";
        return OKThemeDisplayName(t[0]);
    }
    if ([sid isEqual:@"lockscreen"]) return OKBool(p, @"skipLockScreen") ? @"Skipped" : OKBool(p, @"classicLock") ? @"iOS 6" : OKBool(p, @"homeTorch") || OKBool(p, @"classicBattery") ? @"On" : @"Off";
    if ([sid isEqual:@"notifications"]) return OKBool(p, @"bannerTint") ? @"Tinted" : @"Off";
    if ([sid isEqual:@"controlcenter"]) return OKBool(p, @"ccWifiOff") || OKBool(p, @"ccBluetoothOff") ? @"On" : @"Off";
    if ([sid isEqual:@"dns"]) {
        NSDictionary *d = OKDNSProvider(p[@"dnsProvider"]);
        return !d || [d[@"id"] isEqual:@"system"] ? @"Off" : d[@"name"];
    }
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

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [super tableView:tv cellForRowAtIndexPath:ip];
    PSSpecifier *s = [self specifierAtIndexPath:ip];
    if ([s propertyForKey:@"id"]) OKSetRowValue(cell, [self statusFor:s]);
    return cell;
}

- (NSArray<OKChip *> *)chips {
    NSDictionary *p = OKReadPrefs();
    NSDictionary *S = OKSections();
    NSMutableDictionary *on = [p mutableCopy];
    on[@"_fast"] = @([p[@"animSpeed"] doubleValue] > 1.01);
    on[@"_kept"] = @((!p[@"keepAliveEnabled"] || OKBool(p, @"keepAliveEnabled")) && [p[@"keepAliveApps"] isKindOfClass:NSArray.class] && [p[@"keepAliveApps"] count] > 0);
    on[@"_dns"] = @(![p[@"dnsProvider"] isEqual:@"system"]);
    NSArray *defs = @[
        @[ @"Private DNS", @"hand.raised.fill", @"_dns", @"dns" ],
        @[ @"Hotspot", @"personalhotspot", @"hotspotKeepAwake", @"hotspot" ],
        @[ @"VPN Share", @"lock.shield.fill", @"hotspotVPN", @"hotspot" ],
        @[ @"Remote", @"globe", @"tailscaleEnabled", @"remote" ],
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

// Hotspot devices: name on top, address and kind below, so a long name doesn't hide the address.
@interface OKDeviceCell : PSTableCell
@end
@implementation OKDeviceCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid specifier:(PSSpecifier *)spec {
    return [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:rid specifier:spec];
}
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)spec {
    [super refreshCellContentsWithSpecifier:spec];
    self.detailTextLabel.text = [spec propertyForKey:@"okSubtitle"];
    self.detailTextLabel.textColor = UIColor.secondaryLabelColor;
}
@end

@implementation OKSectionController {
    OKSectionHeader *_header;
    CGFloat _headerWidth;
    int _tsToken;   // Remote Access: okctl's state-changed notification
    int _dnsToken;  // Private DNS: the same
    int _hsToken;   // Personal Hotspot: hsdevices' fresh numbers
    int _soundsToken;   // Animations: the iOS 6 sounds have come, or couldn't be had
    BOOL _soundsBusy;
    int _lookToken;     // the same for the images of iOS 6's Home Screen and status bar
    BOOL _lookBusy;
    int _emojiToken;    // the same for the iOS 27 emoji
    BOOL _emojiBusy;
    int _themeToken;   // Themes: a theme was installed or removed, or the iOS 6 icons have come
    BOOL _themeBusy;   // the iOS 6 icons were chosen here and are on their way
    dispatch_source_t _hsWatch;
    NSArray *_hsShown;
    BOOL _dnsBusy, _unlocking;  // chosen, and okctl hasn't answered yet
    __weak UISlider *_limitSlider;   // Battery's Stop At slider
}

- (OKSection *)section { return [self.specifier propertyForKey:@"okSection"]; }

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    // Settings can ask before it has handed over this page's specifier (when
    // opening it from a link, for one). Don't keep an empty page: setSpecifier:
    // builds it once the section is known.
    if (!self.section) return @[];
    NSMutableArray *specs = [[self loadSpecifiersFromPlistName:self.section.plist target:self] mutableCopy] ?: [NSMutableArray array];
    self.title = self.section.title;   // loading the plist sets its file name ("KeepRunning") as the title
    NSString *plist = self.section.plist;
    if ([plist isEqual:@"Containers"]) [specs addObjectsFromArray:[self containerRows]];
    if ([plist isEqual:@"KeepRunning"]) [specs addObjectsFromArray:[self keepRows]];
    if ([plist isEqual:@"Themes"]) [specs addObjectsFromArray:[self themeRows]];
    if ([plist isEqual:@"Hotspot"]) {
        NSUInteger i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"hotspotAskNew"]; }];
        NSArray *rows = [self controlledRows];
        if (i != NSNotFound) [specs insertObjects:rows atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(i + 1, rows.count)]];
    }
    if ([plist isEqual:@"DNS"]) [specs addObjectsFromArray:[self dnsRows]];
    if ([plist isEqual:@"Animations"] && OKBool(OKReadPrefs(), @"newEmoji") && !OKEmojiReady()) {
        NSUInteger i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"newEmoji"]; }];
        if (i != NSNotFound && i) [(PSSpecifier *)specs[i - 1] setProperty:@"Downloading 140 MB from Apple and preparing the emoji. This takes about half a minute on a fast connection. You can leave this page meanwhile." forKey:@"footerText"];
    }
    if ([plist isEqual:@"Battery"]) {
        PSSpecifier *h = [PSSpecifier preferenceSpecifierNamed:@"Battery History" target:self set:nil get:nil detail:OKHistoryController.class cell:PSLinkCell edit:nil];
        h.identifier = @"history";
        [specs insertObjects:@[ [PSSpecifier groupSpecifierWithName:nil], h ] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)]];
        [specs addObjectsFromArray:[self batteryRows]];
    }
    if ([plist isEqual:@"CleanUp"]) [specs addObjectsFromArray:[self cleanRows]];
    if ([plist isEqual:@"RemoteAccess"]) {
        // Status and Log In right under the Tailscale switch.
        NSUInteger i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"tailscaleEnabled"]; }];
        NSArray *rows = [self tailscaleRows];
        if (i != NSNotFound) [specs insertObjects:rows atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(i + 1, rows.count)]];
        i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"dashEnabled"]; }];
        rows = [self dashRows];
        if (i != NSNotFound) [specs insertObjects:rows atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(i + 1, rows.count)]];
        i = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *s, NSUInteger idx, BOOL *stop) { return [[s propertyForKey:@"key"] isEqual:@"relayEnabled"]; }];
        rows = [self relayRows];
        if (i != NSNotFound) [specs insertObjects:rows atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(i + 1, rows.count)]];
        [specs addObjectsFromArray:[self hotspotDeviceRows]];
    }
    // Controls that only matter while their master switch is on.
    NSDictionary *deps = @{ @"hotspotAskNew": @"hotspotDevices", @"tailscaleShareHotspot": @"tailscaleEnabled", @"dashScreen": @"dashEnabled", @"dashControl": @"dashEnabled", @"dashLAN": @"dashEnabled", @"relayLAN": @"relayEnabled", @"chargeLimit": @"chargeLimitEnabled", @"bannerTintStrength": @"bannerTint", @"bannerBorder": @"bannerTint", @"classicWaves": @"classicPopups" };
    NSDictionary *prefs = OKReadPrefs();
    for (PSSpecifier *s in specs) {
        NSString *master = deps[[s propertyForKey:@"key"] ?: @""];
        if (master) [s setProperty:@(OKBool(prefs, master)) forKey:@"enabled"];
    }
    // Features SpringBoard couldn't hook on this iOS version (it records the ones it could).
    NSDictionary *feat = [NSDictionary dictionaryWithContentsOfFile:OK_FEATURES_PATH];
    if (feat) {
        NSDictionary *need = @{ @"animSpeed": @"speed", @"animNoFlyIn": @"flyIn", @"animNoJiggle": @"jiggle", @"animNoTilt": @"noTilt", @"tvLock": @"tvLock",
                                @"popOutButtons": @"popOut", @"keepAliveEnabled": @"keepAlive", @"bannerTint": @"banners",
                                @"bannerBorder": @"banners", @"bannerTintStrength": @"banners", @"ccWifiOff": @"ccWifi", @"ccBluetoothOff": @"ccBluetooth", @"themingEnabled": @"themes", @"chargeSound": @"chargeSound", @"magsafeAnimation": @"magsafe", @"skipLockScreen": @"skipLock", @"classicLock": @"classicLock", @"classicPopups": @"classicPopups", @"classicWaves": @"classicPopups", @"classicAnimations": @"classicMotion", @"classicHome": @"classicHome", @"classicStatusBar": @"classicStatusBar", @"keyHaptics": @"keyHaptics", @"newEmoji": @"newEmoji", @"classicBattery": @"classicBattery", @"homeTorch": @"homeTorch", @"closeAll": @"closeAll", @"fasterStarts": @"fasterStarts", @"clockTick": @"clockTick", @"containersEnabled": @"containers", @"autoLowPower": @"autoLowPower", @"compatMissingAPIs": @"compat" };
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

// Containers page: every app that has containers, and a page for each of them.
- (NSArray *)containerRows {
    NSDictionary *apps = OKContainersLoad()[@"apps"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *bid in [apps.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *app = apps[bid];
        NSMutableArray *all = [NSMutableArray arrayWithObject:@""];
        for (NSDictionary *c in app[@"containers"]) if (![c[@"deleted"] boolValue]) [all addObject:c[@"id"]];
        if (all.count == 1 && !app[@"def"]) continue;   // only something left to erase
        [rows addObject:[PSSpecifier groupSpecifierWithName:[(LSApplicationProxy *)[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] localizedName] ?: bid]];
        for (NSString *cid in all) {
            NSDictionary *c = OKContainer(app, cid);
            PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:cid.length ? c[@"name"] ?: @"Unnamed" : @"Default" target:self set:nil get:@selector(valueFor:) detail:OKContainerController.class cell:PSLinkCell edit:nil];
            NSString *sum = OKContainerSummary(c);
            BOOL open = all.count > 1 && [app[@"active"] isEqual:cid];
            [s setProperty:open ? (sum.length ? [@"In Use · " stringByAppendingString:sum] : @"In Use") : sum forKey:@"okValue"];
            [s setProperty:bid forKey:@"okApp"];
            [s setProperty:cid forKey:@"okContainer"];
            s.identifier = OKNetID(bid, cid);   // the Home Screen's menu opens containers/<this>
            [rows addObject:s];
        }
    }
    return rows;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [super tableView:tv cellForRowAtIndexPath:ip];
    PSSpecifier *s = [self specifierAtIndexPath:ip];
    if ([s propertyForKey:@"okContainer"]) OKSetRowValue(cell, [self valueFor:s]);
    return cell;
}

- (BOOL)anyLocked {
    NSDictionary *apps = OKContainersLoad()[@"apps"];
    for (NSString *bid in apps) {
        if ([apps[bid][@"def"][@"lock"] boolValue]) return YES;
        for (NSDictionary *c in apps[bid][@"containers"]) if ([c[@"lock"] boolValue]) return YES;
    }
    return NO;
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
    NSMutableArray *themes = [OKInstalledThemes() mutableCopy];
    if (![themes containsObject:OK_IOS6_THEME]) [themes addObject:OK_IOS6_THEME];   // downloaded when it's chosen
    [themes sortUsingComparator:^(NSString *a, NSString *b) { return [OKThemeDisplayName(a) localizedStandardCompare:OKThemeDisplayName(b)]; }];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Icon Theme"];
    [g setProperty:[@"Choose one. Only one theme can be used at a time; picking another replaces it. Original Icons are Apple's own. Icons change right away on the Home Screen, dock, folders, App Library, app switcher and in Settings. More themes for Anemone or SnowBoard are in Sileo."
        stringByAppendingString:OKIOS6Ready() ? @"" : @"\n\niOS 6 downloads its icons (1 MB) from Apple the first time you choose it."] forKey:@"footerText"];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:g];
    NSMutableArray *names = [NSMutableArray arrayWithObject:@""];
    [names addObjectsFromArray:themes];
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
    if ([name isEqual:OK_IOS6_THEME] && !OKIOS6Ready()) {
        // okctl gets the icons and then changes the theme; the one in use stays until then.
        _themeBusy = YES;
        [self save:@{ @"themeNext": name }];
        [self reloadSpecifiers];
        return;
    }
    _themeBusy = NO;
    OKWriteSetting(@"themeNext", @"");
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

- (void)themesChanged {
    BOOL was = _themeBusy;
    _themeBusy = NO;
    [self reloadSpecifiers];
    NSString *why = [NSDictionary dictionaryWithContentsOfFile:OK_IOS6_PATH][@"error"];
    if (!was || OKIOS6Ready() || !why || self.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't Get the iOS 6 Icons" message:why preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// okctl has the iOS 6 sounds downloaded, and turns the switch off again if that fails.
- (void)soundsChanged {
    BOOL failed = _soundsBusy && !OKSoundsReady();
    _soundsBusy = NO;
    if (!failed) return;
    [self save:@{ @"classicSounds": @NO }];   // the switch reads this app's own copy of the value
    [self reloadSpecifiers];
    if (self.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't Get the iOS 6 Sounds" message:OKSoundsMark()[@"error"] ?: @"Check the internet connection and try again." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// The same for the images of the Home Screen and status bar.
- (void)lookChanged {
    BOOL failed = _lookBusy && !OKLookReady();
    _lookBusy = NO;
    if (!failed) return;
    [self save:@{ @"classicHome": @NO, @"classicStatusBar": @NO }];
    [self reloadSpecifiers];
    if (self.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't Get the iOS 6 Images" message:OKLookMark()[@"error"] ?: @"Check the internet connection and try again." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// Rebuilds the page with one switch staying where it is: the table only guesses the height
// of what it hasn't shown yet, and would jump.
- (void)reloadAround:(NSString *)key {
    CGFloat (^top)(void) = ^CGFloat {
        for (PSSpecifier *s in self.specifiers) if ([[s propertyForKey:@"key"] isEqual:key]) {
            NSIndexPath *ip = [self indexPathForSpecifier:s];
            if (ip) return [self.table rectForRowAtIndexPath:ip].origin.y - self.table.contentOffset.y;
        }
        return NAN;
    };
    CGFloat was = top();
    [self reloadSpecifiers];
    for (int i = 0; i < 3; i++) {   // again once the rows there have their real heights
        [self.table layoutIfNeeded];
        CGFloat off = top() - was;
        if (isnan(off) || fabs(off) < 1) return;
        self.table.contentOffset = CGPointMake(self.table.contentOffset.x, self.table.contentOffset.y + off);
    }
}

// okctl has the iOS 27 emoji, or couldn't get them. What is open keeps the old ones, so offer a respring.
- (void)emojiChanged {
    BOOL was = _emojiBusy, ready = OKEmojiReady();
    _emojiBusy = NO;
    if (was && !ready) [self save:@{ @"newEmoji": @NO }];
    [self reloadAround:@"newEmoji"];
    if (!was || self.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:ready ? @"The iOS 27 Emoji Are Here" : @"Couldn't Get the iOS 27 Emoji"
                                                               message:ready ? @"Apps show them the next time you open them. The Home Screen and notifications need a respring." : OKEmojiMark()[@"error"] ?: @"Check the internet connection and try again."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:ready ? @"Later" : @"OK" style:UIAlertActionStyleCancel handler:nil]];
    if (ready) [a addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { OKRespring(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if ([PSListController instancesRespondToSelector:_cmd]) [super tableView:tv willDisplayCell:cell forRowAtIndexPath:ip];
    NSString *t = [[self specifierAtIndexPath:ip] propertyForKey:@"okTheme"];
    if (t) OKSetChecked(cell, [t isEqual:OKActiveTheme()]);
    if ([t isEqual:OK_IOS6_THEME] && [OKReadPrefs()[@"themeNext"] isEqual:t]) {   // on its way
        UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spin startAnimating];
        cell.accessoryView = spin;
    }
    NSString *dns = [[self specifierAtIndexPath:ip] propertyForKey:@"okDNS"];
    if (dns) {
        OKSetChecked(cell, [dns isEqual:OKDNSProvider(OKReadPrefs()[@"dnsProvider"])[@"id"] ?: @"system"]);
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
    if ([[self specifierAtIndexPath:ip] propertyForKey:@"okDevice"] || [[self specifierAtIndexPath:ip] propertyForKey:@"okShare"]) { cell.selectionStyle = UITableViewCellSelectionStyleDefault; cell.userInteractionEnabled = YES; }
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

// Hotspot device rows are value cells, which Settings doesn't make tappable.
- (BOOL)tableView:(UITableView *)tv shouldHighlightRowAtIndexPath:(NSIndexPath *)ip {
    if ([[self specifierAtIndexPath:ip] propertyForKey:@"okDevice"] || [[self specifierAtIndexPath:ip] propertyForKey:@"okShare"]) return YES;
    if ([PSListController instancesRespondToSelector:_cmd]) return [super tableView:tv shouldHighlightRowAtIndexPath:ip];
    return YES;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *dev = [[self specifierAtIndexPath:ip] propertyForKey:@"okDevice"];
    if (dev) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        [self showDevice:dev from:[tv cellForRowAtIndexPath:ip]];
        return;
    }
    NSString *share = [[self specifierAtIndexPath:ip] propertyForKey:@"okShare"];
    if (share) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        UIView *cell = [tv cellForRowAtIndexPath:ip] ?: self.view;
        UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL URLWithString:share] ] applicationActivities:nil];
        a.popoverPresentationController.sourceView = cell;
        a.popoverPresentationController.sourceRect = cell.bounds;
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSString *dns = [[self specifierAtIndexPath:ip] propertyForKey:@"okDNS"];
    if (dns) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        if (![dns isEqual:OKReadPrefs()[@"dnsProvider"]]) [self chooseDNS:dns];
        return;
    }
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

#pragma mark Private DNS

- (NSArray *)dnsRows {
    NSDictionary *p = OKReadPrefs();
    NSString *chosen = OKDNSProvider(p[@"dnsProvider"]) ? p[@"dnsProvider"] : @"system";
    BOOL on = ![chosen isEqual:@"system"], custom = [chosen isEqual:@"custom"];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:nil];
    [g setProperty:@"Works in every app, on Wi-Fi and cellular, through iOS's own encrypted DNS setting. Ads that come from the same address as the content, such as YouTube's, can't be blocked this way. A VPN that brings its own DNS is used instead while it's connected." forKey:@"footerText"];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:g];
    for (NSDictionary *d in OKDNSProviders()) {
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:d[@"name"] target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        [s setProperty:OKDeviceCell.class forKey:@"cellClass"];
        [s setProperty:@YES forKey:@"enabled"];
        [s setProperty:d[@"detail"] forKey:@"okSubtitle"];
        [s setProperty:d[@"id"] forKey:@"okDNS"];
        [rows addObject:s];
    }
    if (custom) {
        PSSpecifier *cg = [PSSpecifier groupSpecifierWithName:@"Custom Resolver"];
        [cg setProperty:@"The address your DNS service gives you: https://… (DNS over HTTPS), or a host name (DNS over TLS), as for Android's Private DNS." forKey:@"footerText"];
        PSSpecifier *f = [PSSpecifier preferenceSpecifierNamed:nil target:self set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:nil cell:PSEditTextCell edit:nil];
        [f setProperty:@"dnsCustom" forKey:@"key"];
        [f setProperty:OK_DOMAIN forKey:@"defaults"];
        [f setProperty:@"" forKey:@"default"];
        [f setProperty:@"https://dns.example.com/dns-query" forKey:@"placeholder"];
        [f setProperty:@YES forKey:@"noAutoCorrect"];
        if ([f respondsToSelector:@selector(setKeyboardType:autoCaps:autoCorrection:)]) [f setKeyboardType:UIKeyboardTypeURL autoCaps:UITextAutocapitalizationTypeNone autoCorrection:UITextAutocorrectionTypeNo];
        [rows addObjectsFromArray:@[ cg, f ]];
    }
    // What okctl found when it last looked names up.
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:OK_DNS_PATH];
    if (!on) {
        if (_dnsBusy || ![d[@"provider"] isEqual:@"system"] || !d[@"error"]) return rows;
        PSSpecifier *still = [PSSpecifier groupSpecifierWithName:@"Now"];
        [still setProperty:[NSString stringWithFormat:@"The resolver from before couldn't be removed: %@. You can turn it off in Settings → General → VPN & Device Management → DNS.", d[@"error"]] forKey:@"footerText"];
        [rows addObject:still];
        [rows addObject:[self valueRow:@"Status" value:@"Still On"]];
        return rows;
    }
    BOOL fresh = !_dnsBusy && [d[@"provider"] isEqual:chosen];
    BOOL empty = custom && ![p[@"dnsCustom"] length];
    NSString *status = empty ? @"Needs an Address" : !fresh ? @"Checking…" : d[@"error"] ? @"Not Set" : [d[@"online"] boolValue] ? @"Working" : @"No Answer";
    PSSpecifier *sg = [PSSpecifier groupSpecifierWithName:@"Now"];
    if (!empty && fresh && d[@"error"]) [sg setProperty:[d[@"error"] stringByAppendingString:@"."] forKey:@"footerText"];
    else if (fresh && !empty && ![d[@"online"] boolValue])
        [sg setProperty:@"Names can't be looked up now. Either the phone is offline, or this network blocks encrypted DNS. If other devices are online, choose Automatic while you're on this network." forKey:@"footerText"];
    [rows addObject:sg];
    [rows addObject:[self valueRow:@"Status" value:status]];
    if (fresh && !empty && !d[@"error"] && [d[@"online"] boolValue]) [rows addObject:[self valueRow:@"Ads" value:[d[@"adsBlocked"] boolValue] ? @"Blocked" : @"Not Blocked"]];
    return rows;
}

- (void)chooseDNS:(NSString *)pid {
    _dnsBusy = YES;
    [self save:@{ @"dnsProvider": pid }];
    [self reloadSpecifiers];
}

// For what isn't a plain switch or field.
- (void)save:(NSDictionary *)values {
    for (NSString *k in values) {
        OKWriteSetting(k, values[k]);
        CFPreferencesSetValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)values[k], (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    }
    CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
    notify_post(OK_NOTIFY_APPLY);
}

- (void)dnsCheck { notify_post(OK_NOTIFY_DNS_CHECK); }

#pragma mark Remote Access

static NSString *OKTSStateText(NSString *st) {
    NSDictionary *m = @{ @"Running": @"Connected", @"NeedsLogin": @"Not Logged In", @"NeedsMachineAuth": @"Waiting for Approval",
                         @"Starting": @"Connecting…", @"Stopped": @"Stopped", @"NoState": @"Starting…" };
    return m[st ?: @""] ?: @"Starting…";
}

- (PSSpecifier *)buttonRow:(NSString *)title action:(SEL)action {
    PSSpecifier *b = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    b.buttonAction = action;
    return b;
}

// Remote Access page: what okctl last read from tailscaled.
- (NSArray *)tailscaleRows {
    if (!OKBool(OKReadPrefs(), @"tailscaleEnabled")) return @[];
    NSDictionary *t = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH] ?: @{};
    NSMutableArray *rows = [NSMutableArray array];
    [rows addObject:[self valueRow:@"Status" value:OKTSStateText(t[@"state"])]];
    if ([t[@"loggedIn"] boolValue]) {
        [rows addObject:[self valueRow:@"Name" value:[t[@"name"] length] ? t[@"name"] : @"—"]];
        [rows addObject:[self valueRow:@"Address" value:[t[@"ip"] length] ? t[@"ip"] : @"—"]];
        [rows addObject:[self buttonRow:@"Log Out" action:@selector(tsLogout)]];
        if ([t[@"subnet"] length]) {
            // Its own group, so the approval steps can sit right under the button.
            BOOL shared = [t[@"subnetApproved"] boolValue];
            PSSpecifier *g = [PSSpecifier groupSpecifierWithName:nil];
            NSString *name = [t[@"name"] length] ? t[@"name"] : @"this iPhone";
            [g setProperty:shared ? [NSString stringWithFormat:@"Devices on the hotspot are reachable from your tailnet at their %@ address.", t[@"subnet"]]
                                  : [NSString stringWithFormat:@"Tap Approve in Admin Console. In Safari, tap ⋯ next to %@, then Edit route settings…. In “Edit subnet routes of %@”, turn on %@ and tap Save. This page shows Shared within half a minute.",
                                     name, name, t[@"subnet"]] forKey:@"footerText"];
            [rows addObject:g];
            [rows addObject:[self valueRow:@"Hotspot Network" value:shared ? @"Shared" : @"Needs Approval"]];
            if (!shared) [rows addObject:[self buttonRow:@"Approve in Admin Console" action:@selector(tsAdmin)]];
        }
    } else if ([t[@"state"] isEqual:@"NeedsLogin"] || [t[@"state"] isEqual:@"NoState"]) {
        [rows addObject:[self buttonRow:@"Log In…" action:@selector(tsLogin)]];
    }
    return rows;
}

#pragma mark Web dashboard

NSString *OKAddress(const char *interface) {
    struct ifaddrs *all, *i;
    NSString *ip = nil;
    if (getifaddrs(&all) != 0) return nil;
    for (i = all; i && !ip; i = i->ifa_next)
        if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && !strcmp(i->ifa_name, interface) && (i->ifa_flags & IFF_UP))
            ip = @(inet_ntoa(((struct sockaddr_in *)i->ifa_addr)->sin_addr));
    freeifaddrs(all);
    return ip;
}

- (BOOL)hasPassword:(NSString *)key {
    NSString *p = OKReadPrefs()[key];
    return [p isKindOfClass:NSString.class] && p.length;
}

// Where to reach a server of ours: a row to share per address. The one for the cable always works.
- (NSArray *)addressRows:(NSString *)scheme port:(int)port lan:(BOOL)lan {
    NSMutableArray *rows = [NSMutableArray array];
    void (^address)(NSString *, NSString *) = ^(NSString *host, NSString *where) {
        NSString *url = [NSString stringWithFormat:@"%@://%@:%d", scheme, host, port];
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:url target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        [s setProperty:OKDeviceCell.class forKey:@"cellClass"];
        [s setProperty:where forKey:@"okSubtitle"];
        [s setProperty:url forKey:@"okShare"];
        [rows addObject:s];
    };
    NSDictionary *t = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH];
    if (OKBool(OKReadPrefs(), @"tailscaleEnabled") && [t[@"state"] isEqual:@"Running"] && [t[@"ip"] length]) address(t[@"ip"], @"Through Tailscale");
    if (lan) {
        NSString *wifi = OKAddress("en0"), *hotspot = OKAddress("bridge100");
        if (wifi) address(wifi, @"On this Wi-Fi network");
        if (hotspot) address(hotspot, @"On this iPhone's hotspot");
    }
    if (lan && !OKAddress("en0") && !OKAddress("bridge100")) [rows addObject:[self valueRow:@"Local Network" value:@"Not Connected"]];
    address(@"127.0.0.1", @"On a computer connected with a USB cable");
    return rows;
}

- (NSArray *)dashRows {
    NSDictionary *p = OKReadPrefs();
    if (!OKBool(p, @"dashEnabled")) return @[];
    BOOL has = [self hasPassword:@"dashPassword"];
    NSArray *rows = has ? [self addressRows:@"http" port:OK_DASH_PORT lan:OKBool(p, @"dashLAN")] : @[];
    return [rows arrayByAddingObject:[self buttonRow:has ? @"Change Password…" : @"Set Password…" action:@selector(dashSetPassword)]];
}

- (NSArray *)relayRows {
    NSDictionary *p = OKReadPrefs();
    PSSpecifier *guide = [PSSpecifier preferenceSpecifierNamed:@"How to Connect" target:self set:nil get:nil detail:OKRelayGuideController.class cell:PSLinkCell edit:nil];
    guide.identifier = @"relayGuide";
    if (!OKBool(p, @"relayEnabled")) return @[ guide ];
    BOOL has = [self hasPassword:@"relayPassword"];
    NSMutableArray *rows = [NSMutableArray array];
    if (has) {
        NSNumber *is = [NSDictionary dictionaryWithContentsOfFile:OK_RELAY_PATH][@"available"];
        [rows addObject:[self valueRow:@"Private Relay" value:!is ? @"Starting…" : is.boolValue ? @"Available" : @"Not Available"]];
        [rows addObjectsFromArray:[self addressRows:@"socks5h" port:OK_RELAY_PORT lan:OKBool(p, @"relayLAN")]];
    }
    [rows addObject:[self buttonRow:has ? @"Change Password…" : @"Set Password…" action:@selector(relaySetPassword)]];
    [rows addObject:guide];
    return rows;
}

- (void)dashSetPassword { [self askPassword:@"dash" turnOn:NO]; }
- (void)relaySetPassword { [self askPassword:@"relay" turnOn:NO]; }

- (void)askPassword:(NSString *)what turnOn:(BOOL)turnOn {   // "dash" or "relay"
    BOOL relay = [what isEqual:@"relay"];
    NSString *key = [what stringByAppendingString:@"Password"], *enabled = [what stringByAppendingString:@"Enabled"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:relay ? @"Private Relay Password" : @"Dashboard Password"
        message:[NSString stringWithFormat:relay ? @"At least %d characters. Devices that use the old one are disconnected." : @"At least %d characters. Browsers that are logged in now have to log in again.", OK_DASH_MIN_PASSWORD] preferredStyle:UIAlertControllerStyleAlert];
    if (turnOn) a.message = [NSString stringWithFormat:relay ? @"Choose what other devices log in with, at least %d characters. They can use any user name." : @"Choose what to log in with, at least %d characters.", OK_DASH_MIN_PASSWORD];
    __weak UIAlertController *wa = a;
    __weak typeof(self) weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [weakSelf reloadSpecifiers]; }]];
    UIAlertAction *ok = [UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *hash = OKDashHash(wa.textFields.firstObject.text ?: @"", nil);
        NSString *is = hash ? OKPasswordStore(relay ? OK_RELAY_PASSWORD_PATH : OK_DASH_PASSWORD_PATH, hash) : nil;
        if (is) [weakSelf save:turnOn ? @{ key: is, enabled: @YES } : @{ key: is }];
        [weakSelf reloadSpecifiers];
        if (is) return;
        UIAlertController *no = [UIAlertController alertControllerWithTitle:@"Couldn't Save" message:@"The password wasn't changed." preferredStyle:UIAlertControllerStyleAlert];
        [no addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [weakSelf presentViewController:no animated:YES completion:nil];
    }];
    ok.enabled = NO;
    [a addAction:ok];
    a.preferredAction = ok;
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.secureTextEntry = YES;
        f.textContentType = UITextContentTypeNewPassword;
        f.placeholder = @"Password";
        [f addAction:[UIAction actionWithHandler:^(UIAction *x) { ok.enabled = [((UITextField *)x.sender).text length] >= OK_DASH_MIN_PASSWORD; }] forControlEvents:UIControlEventEditingChanged];
    }];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Hotspot devices

// Personal Hotspot: every device Device Controls has seen, each with its own page.
- (NSArray *)controlledRows {
    _hsShown = nil;
    if (!OKBool(OKReadPrefs(), @"hotspotDevices")) return @[];
    NSMutableArray *rows = [NSMutableArray array], *shown = [NSMutableArray array];
    BOOL on = [[NSDictionary dictionaryWithContentsOfFile:OK_HSUSAGE_PATH][@"on"] boolValue];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Devices"];
    [rows addObject:g];
    for (NSString *mac in OKDeviceMacs()) {
        NSDictionary *d = OKDeviceSummary(mac);
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:d[@"name"] target:self set:nil get:nil detail:OKDeviceController.class cell:PSLinkCell edit:nil];
        [s setProperty:OKDeviceCell.class forKey:@"cellClass"];
        [s setProperty:d[@"line"] forKey:@"okSubtitle"];
        [s setProperty:mac forKey:@"okMac"];
        [s setProperty:OKRowIcon(nil, [d[@"here"] boolValue] ? UIColor.systemBlueColor : UIColor.systemGrayColor, d[@"symbol"]) forKey:@"iconImage"];
        s.identifier = mac;
        [rows addObject:s];
        [shown addObject:@[ mac, d[@"name"], d[@"here"], d[@"symbol"] ]];
    }
    [g setProperty:!on ? @"Personal Hotspot is off." : !shown.count ? @"No devices connected." : @"Tap a device for its data use and limits. A device that just left stays listed as connected for up to 20 minutes." forKey:@"footerText"];
    _hsShown = @[ @(on), shown ];
    return rows;
}

- (void)controlledChanged {
    if (self.navigationController.topViewController != self || !_hsShown) return;
    NSArray *before = _hsShown;
    NSArray *rows = [self controlledRows];
    if (![_hsShown isEqual:before]) { [self reloadSpecifiers]; return; }
    NSMutableDictionary *lines = [NSMutableDictionary dictionary];
    for (PSSpecifier *s in rows) if ([s propertyForKey:@"okMac"]) lines[[s propertyForKey:@"okMac"]] = [s propertyForKey:@"okSubtitle"];
    for (PSSpecifier *s in [_specifiers copy]) {
        NSString *line = lines[[s propertyForKey:@"okMac"] ?: @""];
        if (!line || [line isEqual:[s propertyForKey:@"okSubtitle"]]) continue;
        [s setProperty:line forKey:@"okSubtitle"];
        // In place: reloading a row would take it from under the finger.
        NSIndexPath *ip = [self indexPathForSpecifier:s];
        UITableViewCell *c = ip ? [OKTable(self) cellForRowAtIndexPath:ip] : nil;
        c.detailTextLabel.text = line;
        [c setNeedsLayout];
    }
}

- (void)controlledStart {
    if (![self.section.plist isEqual:@"Hotspot"] || _hsWatch) return;
    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(OK_NOTIFY_HSUSAGE, &_hsToken, dispatch_get_main_queue(), ^(int t) { [weakSelf controlledChanged]; });
    _hsWatch = OKWatchHotspot();
}

// The devices on this iPhone's hotspot, with the address to use from the tailnet.
- (NSArray *)hotspotDeviceRows {
    if (!OKBool(OKReadPrefs(), @"tailscaleEnabled")) return @[];
    NSDictionary *t = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH] ?: @{};
    NSArray *clients = [t[@"clients"] isKindOfClass:NSArray.class] ? t[@"clients"] : @[];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Devices on Hotspot"];
    NSString *foot = ![t[@"hotspotOn"] boolValue] ? @"Personal Hotspot is off."
                   : !clients.count ? @"No devices connected."
                   : [t[@"subnetApproved"] boolValue] ? @"Reach these from your other Tailscale devices at the address shown. Tap one for details. Names are worked out from what each device tells the network, so some are guesses. A device that just left stays listed for up to 20 minutes."
                   : @"Tap one for details. They're reachable from your other Tailscale devices once the hotspot network is shared.";
    [g setProperty:foot forKey:@"footerText"];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:g];
    for (NSDictionary *c in clients) {
        NSDictionary *info = [c[@"info"] isKindOfClass:NSDictionary.class] ? c[@"info"] : @{};
        // The name the device asked for its address with comes first, then what okctl worked out.
        NSString *name = [c[@"name"] length] ? c[@"name"] : [info[@"name"] length] ? info[@"name"]
                       : [c[@"identifying"] boolValue] ? @"Identifying…" : @"Unknown Device";
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:name target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        [s setProperty:OKDeviceCell.class forKey:@"cellClass"];
        [s setProperty:[info[@"kind"] length] ? [NSString stringWithFormat:@"%@ · %@", c[@"ip"], info[@"kind"]] : c[@"ip"] forKey:@"okSubtitle"];
        [s setProperty:c forKey:@"okDevice"];
        [s setProperty:OKRowIcon(nil, UIColor.systemBlueColor, [info[@"symbol"] length] ? info[@"symbol"] : @"questionmark.circle") forKey:@"iconImage"];
        [rows addObject:s];
    }
    return rows;
}

// What's known about one hotspot device, with its address to copy and its web page to open.
- (void)showDevice:(NSDictionary *)c from:(UIView *)cell {
    NSDictionary *info = [c[@"info"] isKindOfClass:NSDictionary.class] ? c[@"info"] : @{};
    NSString *title = [c[@"name"] length] ? c[@"name"] : [info[@"name"] length] ? info[@"name"] : @"Unknown Device";
    NSMutableArray *lines = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"Address: %@", c[@"ip"]]];
    for (NSArray *d in [info[@"details"] isKindOfClass:NSArray.class] ? info[@"details"] : @[])
        if (d.count == 2) [lines addObject:[NSString stringWithFormat:@"%@: %@", d[0], d[1]]];
    [lines addObject:[NSString stringWithFormat:@"MAC: %@", c[@"mac"]]];
    if ([c[@"name"] length]) [lines addObject:@"Name: the one it gave when joining the hotspot"];
    else if ([info[@"nameFrom"] length]) [lines addObject:[info[@"nameFrom"] isEqual:@"guess"] ? @"Name: a guess from the details above"
                                                          : [NSString stringWithFormat:@"Name: from %@%@", [@[@"certificate", @"web page"] containsObject:info[@"nameFrom"]] ? @"its " : @"", info[@"nameFrom"]]];
    if (!info.count) [lines addObject:[c[@"identifying"] boolValue] ? @"Still finding out what this is…" : @"It didn't answer any of the questions OkasiKit asks."];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:[lines componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleActionSheet];
    if ([info[@"url"] length]) {
        NSString *url = info[@"url"];
        [a addAction:[UIAlertAction actionWithTitle:@"Open Web Page" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Copy Address" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = c[@"ip"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = cell ?: self.view;
    a.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectZero;
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tsAdmin {
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://login.tailscale.com/admin/machines"] options:@{} completionHandler:nil];
}

// Ask okctl for a login link and open it in Safari; the page updates once
// the login completes.
- (void)tsLogin {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Getting Login Link…" message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spin.translatesAutoresizingMaskIntoConstraints = NO;
    [spin startAnimating];
    [a.view addSubview:spin];
    [NSLayoutConstraint activateConstraints:@[ [spin.centerXAnchor constraintEqualToAnchor:a.view.centerXAnchor],
                                               [spin.bottomAnchor constraintEqualToAnchor:a.view.bottomAnchor constant:-20] ]];
    __weak typeof(self) weakSelf = self;
    __block int tries = 0;
    __block void (^poll)(void);
    void (^check)(void) = ^{
        NSDictionary *t = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH];
        NSString *url = t[@"authURL"];
        if (url.length || [t[@"loggedIn"] boolValue] || ++tries > 25) {
            poll = nil;
            [a dismissViewControllerAnimated:YES completion:^{
                if (url.length) { [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil]; return; }
                if ([t[@"loggedIn"] boolValue]) { [weakSelf reloadSpecifiers]; return; }
                UIAlertController *r = [UIAlertController alertControllerWithTitle:@"No Login Link" message:@"Tailscale didn't answer. Check that the iPhone is online, then try again." preferredStyle:UIAlertControllerStyleAlert];
                [r addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [weakSelf presentViewController:r animated:YES completion:nil];
            }];
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), poll);
    };
    poll = check;
    [self presentViewController:a animated:YES completion:^{
        notify_post(OK_NOTIFY_TS_LOGIN);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), poll);
    }];
}

- (void)tsLogout {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Log Out of Tailscale?" message:@"This iPhone and its hotspot devices won't be reachable until you log in again."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Log Out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { notify_post(OK_NOTIFY_TS_LOGOUT); }]];
    [self presentViewController:a animated:YES completion:nil];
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
- (void)previewVolume { notify_post("com.okasi.okasikit/preview-volume"); }
- (void)previewRinger { notify_post("com.okasi.okasikit/preview-ringer"); }
- (void)previewLowBattery { notify_post("com.okasi.okasikit/preview-lowbattery"); }
- (void)getSolidGlass { [self openSileo:@"sileo://source/https://ivintagelover.github.io/repo/"]; }
- (void)getSFSymbols { [self openSileo:@"sileo://source/https://poomsmart.github.io/repo/"]; }

// What is in effect. cfprefsd has a copy of the settings, which PSListController would show,
// but nothing of ours reads that one, and the two can differ.
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    id value = key && [[specifier propertyForKey:@"defaults"] isEqual:OK_DOMAIN] ? OKReadPrefs()[key] : nil;
    return value ?: [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    // While the finger is on the Stop At slider, only show the value; it's
    // saved once, on release (okLimitReleased:).
    if ([key isEqual:@"chargeLimit"] && _limitSlider.isTracking) { [self okShowLimit:OKLimitStep([value floatValue])]; return; }
    if ([key isEqual:@"dashEnabled"] && [value boolValue] && ![self hasPassword:@"dashPassword"]) { [self askPassword:@"dash" turnOn:YES]; return; }   // on once there is one
    if ([key isEqual:@"relayEnabled"] && [value boolValue] && ![self hasPassword:@"relayPassword"]) { [self askPassword:@"relay" turnOn:YES]; return; }
    if ([key isEqual:@"containersEnabled"] && ![value boolValue] && !_unlocking && [self anyLocked]) {   // it would open them
        OKAuthenticate(@"Turn off Containers, and the locks with them", ^(BOOL ok) {
            self->_unlocking = YES;
            if (ok) [self setPreferenceValue:value specifier:specifier];
            self->_unlocking = NO;
            [self reloadSpecifiers];
        });
        return;
    }
    if ([key isEqual:@"classicSounds"]) _soundsBusy = [value boolValue] && !OKSoundsReady();
    if ([key isEqual:@"classicHome"] || [key isEqual:@"classicStatusBar"]) _lookBusy = [value boolValue] && !OKLookReady();
    if ([key isEqual:@"newEmoji"]) _emojiBusy = [value boolValue] && !OKEmojiReady();
    [super setPreferenceValue:value specifier:specifier];
    if ([key isEqual:@"newEmoji"]) [self reloadAround:key];
    if ([@[ @"tailscaleEnabled", @"dashEnabled", @"dashLAN", @"relayEnabled", @"relayLAN", @"hotspotDevices" ] containsObject:key]) [self reloadSpecifiers];
    if ([key isEqual:@"relayEnabled"])   // the proxy says whether the relay is there
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self reloadSpecifiers]; });
    if ([key isEqual:@"dnsCustom"]) { _dnsBusy = YES; [self dnsCheck]; [self reloadSpecifiers]; }   // the check also answers when nothing changed
    if ([key isEqual:@"perfEnabled"] || [key isEqual:@"chargeLimitEnabled"] || [key isEqual:@"bannerTint"] || [key isEqual:@"classicPopups"] || [key isEqual:@"themingEnabled"]) [self reloadSpecifiers];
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

- (void)setSpecifier:(PSSpecifier *)specifier {
    [super setSpecifier:specifier];
    if (!self.isViewLoaded || !self.section) return;
    self.title = self.section.title;
    _header = nil;
    [self refreshHeader];
    [self reloadSpecifiers];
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
    if (self.section && !_specifiers.count) [self reloadSpecifiers];
    [self dnsStart];
    if ([self.section.plist isEqual:@"Hotspot"] && _hsShown) [self reloadSpecifiers];   // back from a device's page
    [self controlledStart];
    if ([self.section.plist isEqual:@"RemoteAccess"] && !_tsToken) {
        // Coming back from Safari after logging in, or approving the route: follow okctl's updates.
        __weak typeof(self) weakSelf = self;
        notify_register_dispatch(OK_NOTIFY_TS_CHANGED, &_tsToken, dispatch_get_main_queue(), ^(int t) { [weakSelf reloadSpecifiers]; });
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(tsRefresh) name:UIApplicationWillEnterForegroundNotification object:nil];
        [self tsRefresh];
        [self reloadSpecifiers];
    }
}

// A lookup without an answer can take half a minute; the page then updates itself.
- (void)dnsStart {
    if ([self.section.plist isEqual:@"Themes"] && !_themeToken) {
        __weak typeof(self) weakSelf = self;
        notify_register_dispatch(OK_NOTIFY_THEMES, &_themeToken, dispatch_get_main_queue(), ^(int t) { [weakSelf themesChanged]; });
        [self reloadSpecifiers];   // it may have come while this page was away
    }
    if ([self.section.plist isEqual:@"Animations"] && !_soundsToken) {
        __weak typeof(self) weakSelf = self;
        notify_register_dispatch(OK_NOTIFY_SOUNDS, &_soundsToken, dispatch_get_main_queue(), ^(int t) { [weakSelf soundsChanged]; });
        notify_register_dispatch(OK_NOTIFY_LOOK, &_lookToken, dispatch_get_main_queue(), ^(int t) { [weakSelf lookChanged]; });
        _emojiBusy = OKBool(OKReadPrefs(), @"newEmoji") && !OKEmojiReady();   // turned on earlier, and still on their way
        notify_register_dispatch(OK_NOTIFY_EMOJI, &_emojiToken, dispatch_get_main_queue(), ^(int t) { [weakSelf emojiChanged]; });
    }
    if (![self.section.plist isEqual:@"DNS"] || _dnsToken) return;
    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(OK_NOTIFY_DNS_CHANGED, &_dnsToken, dispatch_get_main_queue(), ^(int t) { [weakSelf dnsChanged]; });
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dnsCheck) name:UIApplicationWillEnterForegroundNotification object:nil];
    if (![OKReadPrefs()[@"dnsProvider"] isEqual:@"system"]) [self dnsCheck];
}
- (void)dnsChanged {
    _dnsBusy = NO;
    if (OKTyping(self.view)) return;   // it reloads once the address is entered
    [self reloadSpecifiers];
}

- (void)tsRefresh { notify_post(OK_NOTIFY_TS_REFRESH); }

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (_hsWatch) {
        notify_cancel(_hsToken);
        dispatch_source_cancel(_hsWatch);
        _hsWatch = nil;
    }
    if (_themeToken) { notify_cancel(_themeToken); _themeToken = 0; }
    if (_soundsToken) { notify_cancel(_soundsToken); _soundsToken = 0; notify_cancel(_emojiToken); notify_cancel(_lookToken); }
    if (_dnsToken) {
        notify_cancel(_dnsToken);
        _dnsToken = 0;
        [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationWillEnterForegroundNotification object:nil];
    }
    if (_tsToken) {
        notify_cancel(_tsToken);
        _tsToken = 0;
        [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationWillEnterForegroundNotification object:nil];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (fabs(OKTable(self).bounds.size.width - _headerWidth) > 0.5) [self refreshHeader];
}

@end
