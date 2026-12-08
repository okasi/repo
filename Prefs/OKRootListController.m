// Settings → OkasiKit: the hero header, one row per area of the kit (each
// with its own page), and AntiDarkSword's pane folded in as "Security".
#import "OKUI.h"
#import "OKHeroView.h"
#import "../Shared/OKContainersState.h"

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
        };
    });
    return d;
}

static NSArray<NSString *> *OKSectionOrder(void) { return @[ @"security", @"hotspot", @"update", @"appstore", @"containers", @"performance" ]; }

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
    [specs addObject:[PSSpecifier groupSpecifierWithName:nil]];

    // AntiDarkSword keeps its own pane (and code); it is reached from here only.
    Class ads = nil;
    NSBundle *adsBundle = [NSBundle bundleWithPath:ADS_BUNDLE];
    if ([adsBundle load]) ads = adsBundle.principalClass ?: NSClassFromString(@"AntiDarkSwordPrefsRootListController");
    if (ads) [specs addObject:[self linkFor:@"security" detail:ads]];

    for (NSString *sid in OKSectionOrder()) {
        if ([sid isEqual:@"security"]) continue;
        [specs addObject:[self linkFor:sid detail:[OKSectionController class]]];
    }

    PSSpecifier *about = [PSSpecifier groupSpecifierWithName:nil];
    [about setProperty:[NSString stringWithFormat:@"OkasiKit %s by okasi · GPL-3.0\n\nAntiDarkSword by EolnMsuk · ios-hotspot-vpn-keepalive by maliv2 · MuffinStore by mineek · version spoof idea from appstoretroller · service list from flylarb/iOS-Performance-Tweaks · Containers inspired by Crane (opa334).", OK_VERSION] forKey:@"footerText"];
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
    NSArray *defs = @[
        @[ @"Hotspot", @"personalhotspot", @"hotspotKeepAwake", @"hotspot" ],
        @[ @"VPN Share", @"lock.shield.fill", @"hotspotVPN", @"hotspot" ],
        @[ @"OTA Blocked", @"nosign", @"blockOTA", @"update" ],
        @[ @"Newer Apps", @"arrow.down.app.fill", @"allowNewerApps", @"appstore" ],
        @[ @"Containers", @"square.stack.3d.up.fill", @"containersEnabled", @"containers" ],
        @[ @"Trimmed", @"bolt.fill", @"perfEnabled", @"performance" ],
    ];
    NSMutableArray *chips = [NSMutableArray array];
    for (NSArray *d in defs) {
        OKChip *c = [OKChip new];
        c.title = d[0]; c.symbol = d[1]; c.on = OKBool(p, d[2]);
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

@implementation OKSectionController {
    OKSectionHeader *_header;
    CGFloat _headerWidth;
}

- (OKSection *)section { return [self.specifier propertyForKey:@"okSection"]; }

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *specs = [[self loadSpecifiersFromPlistName:self.section.plist target:self] mutableCopy] ?: [NSMutableArray array];
    if ([self.section.plist isEqual:@"Containers"]) [specs addObjectsFromArray:[self containerRows]];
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

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    if ([[specifier propertyForKey:@"key"] isEqual:@"perfEnabled"]) [self reloadSpecifiers];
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
