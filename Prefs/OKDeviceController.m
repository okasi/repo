#import "OKDeviceController.h"
#import "../Shared/OKHotspot.h"
#import <Preferences/PSListItemsController.h>
#include <notify.h>

@interface PSSpecifier (OKValues)
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
@end

static NSDictionary *OKPlist(NSString *path) { return [NSDictionary dictionaryWithContentsOfFile:path] ?: @{}; }
static NSDictionary *OKUsage(void) {
    NSDictionary *d = OKPlist(OK_HSUSAGE_PATH)[@"devices"];
    return [d isKindOfClass:NSDictionary.class] ? d : @{};
}
static NSString *OKSize(double n) { return n < 1 ? @"None" : [NSByteCountFormatter stringFromByteCount:(long long)n countStyle:NSByteCountFormatterCountStyleFile]; }
static NSString *OKRate(double n) { return n < 1000 ? @"0 KB/s" : [OKSize(n) stringByAppendingString:@"/s"]; }

NSArray<NSString *> *OKDeviceMacs(void) {
    NSDictionary *use = OKUsage(), *rules = OKHSRules(), *known = OKPlist(OK_DEVICES_PATH);
    NSMutableSet *all = [NSMutableSet setWithArray:use.allKeys];
    [all addObjectsFromArray:rules.allKeys];
    return [all.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        BOOL x = [use[a][@"here"] boolValue], y = [use[b][@"here"] boolValue];
        if (x != y) return x ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult r = [OKHSName(rules[a], use[a], known[a]) localizedStandardCompare:OKHSName(rules[b], use[b], known[b])];
        return r ?: [a compare:b];
    }];
}

NSDictionary *OKDeviceSummary(NSString *mac) {
    NSDictionary *u = OKUsage()[mac] ?: @{}, *r = OKHSRules()[mac], *k = OKPlist(OK_DEVICES_PATH)[mac];
    BOOL here = [u[@"here"] boolValue];
    NSMutableArray *w = [NSMutableArray array];
    [w addObject:here ? u[@"ip"] ?: @"" : @"Not connected"];
    if ([r[@"block"] boolValue]) [w addObject:@"Blocked"];
    else if (u[@"waiting"]) [w addObject:@"Waiting for You"];
    else if ([u[@"why"] isEqual:@"limit"]) [w addObject:@"Data Limit Reached"];
    else if (here && OKHSNumber(u[@"up"]) + OKHSNumber(u[@"down"]) >= 1000) [w setArray:@[ [NSString stringWithFormat:@"↓ %@  ↑ %@", OKRate(OKHSNumber(u[@"down"])), OKRate(OKHSNumber(u[@"up"]))] ]];   // no room for the address too
    else if (OKHSUsed(u, @"day") >= 1) [w addObject:[OKSize(OKHSUsed(u, @"day")) stringByAppendingString:@" today"]];
    NSDictionary *info = [k[@"info"] isKindOfClass:NSDictionary.class] ? k[@"info"] : @{};
    return @{ @"name": OKHSName(r, u, k), @"line": [w componentsJoinedByString:@" · "], @"here": @(here), @"symbol": [info[@"symbol"] length] ? info[@"symbol"] : @"questionmark.circle" };
}

BOOL OKTyping(UIView *v) {
    if ([v isKindOfClass:UITextField.class] && v.isFirstResponder) return YES;
    for (UIView *x in v.subviews) if (OKTyping(x)) return YES;
    return NO;
}

@implementation OKDeviceController {
    int _token;
    dispatch_source_t _watch;
    NSString *_shape;   // what decides which rows there are
}

- (NSString *)mac { return [self.specifier propertyForKey:@"okMac"]; }
- (NSDictionary *)use { return self.mac ? OKUsage()[self.mac] ?: @{} : @{}; }
- (NSDictionary *)rule { return self.mac ? OKHSRules()[self.mac] ?: @{} : @{}; }
- (NSString *)period { return [self.rule[@"period"] isEqual:@"month"] ? @"month" : @"day"; }

- (void)edit:(void (^)(NSMutableDictionary *r))change {
    if (OKHSEdit(self.mac, change)) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't Save" message:@"OkasiKit's folder can't be written to." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Rows

- (PSSpecifier *)group:(NSString *)title footer:(NSString *)footer {
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:title];
    if (footer) [g setProperty:footer forKey:@"footerText"];
    return g;
}
- (id)liveValue:(PSSpecifier *)s {
    NSDictionary *u = self.use;
    NSString *k = [s propertyForKey:@"okLive"];
    if ([k isEqual:@"now"]) return [u[@"here"] boolValue] ? [NSString stringWithFormat:@"↓ %@  ↑ %@", OKRate(OKHSNumber(u[@"down"])), OKRate(OKHSNumber(u[@"up"]))] : @"Not Connected";
    if (k) return OKSize(OKHSUsed(u, k));
    return [s propertyForKey:@"okValue"];
}
- (PSSpecifier *)row:(NSString *)title live:(NSString *)live value:(NSString *)value {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:@selector(liveValue:) detail:nil cell:PSTitleValueCell edit:nil];
    if (live) [s setProperty:live forKey:@"okLive"];
    if (value) [s setProperty:value forKey:@"okValue"];
    return s;
}
- (PSSpecifier *)button:(NSString *)title action:(SEL)action {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    s.buttonAction = action;
    return s;
}
// A choice between fixed values. `now` is offered too if it isn't one of them (it was set with okctl).
- (PSSpecifier *)choice:(NSString *)title set:(SEL)set get:(SEL)get values:(NSArray *)values titles:(NSArray *)titles now:(NSNumber *)now unit:(NSString *(^)(double))unit {
    if (now && ![values containsObject:now]) {
        NSUInteger i = 0;
        while (i < values.count && [values[i] doubleValue] < now.doubleValue) i++;
        NSMutableArray *v = [values mutableCopy], *t = [titles mutableCopy];
        [v insertObject:now atIndex:i];
        [t insertObject:unit(now.doubleValue) atIndex:i];
        values = v;
        titles = t;
    }
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:set get:get detail:PSListItemsController.class cell:PSLinkListCell edit:nil];
    [s setValues:values titles:titles];
    return s;
}

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    if (!self.mac) return @[];
    NSDictionary *u = self.use, *rule = self.rule, *known = OKPlist(OK_DEVICES_PATH)[self.mac];
    NSDictionary *info = [known[@"info"] isKindOfClass:NSDictionary.class] ? known[@"info"] : @{};
    self.title = OKHSName(rule, u, known);
    _shape = self.shape;
    NSMutableArray *r = [NSMutableArray array];

    [r addObject:[self group:@"Name" footer:nil]];
    PSSpecifier *n = [PSSpecifier preferenceSpecifierNamed:nil target:self set:@selector(setName:specifier:) get:@selector(name:) detail:nil cell:PSEditTextCell edit:nil];
    [n setProperty:OKHSName(nil, u, known) forKey:@"placeholder"];
    [r addObject:n];

    if (u[@"waiting"] && ![rule[@"block"] boolValue]) {
        [r addObject:[self group:nil footer:@"This device is new. It has no internet until you decide."]];
        [r addObject:[self button:@"Allow" action:@selector(allow)]];
        [r addObject:[self button:@"Don't Allow" action:@selector(block)]];
    } else {
        BOOL limit = [u[@"why"] isEqual:@"limit"] && ![rule[@"block"] boolValue];
        [r addObject:[self group:nil footer:limit ? [NSString stringWithFormat:@"It reached its data limit and has no internet until %@.", [self.period isEqual:@"month"] ? @"next month" : @"tomorrow"]
                                                  : @"Off cuts the device off from the internet. It stays connected to the hotspot's Wi-Fi, so it doesn't keep trying to join."]];
        [r addObject:[PSSpecifier preferenceSpecifierNamed:@"Internet" target:self set:@selector(setInternet:specifier:) get:@selector(internet:) detail:nil cell:PSSwitchCell edit:nil]];
        if (limit) [r addObject:[self button:[self.period isEqual:@"month"] ? @"Allow This Month" : @"Allow Today" action:@selector(allowOver)]];
    }

    [r addObject:[self group:@"Data Use" footer:@"Counted while Device Controls is on. Traffic between the devices on the hotspot isn't."]];
    [r addObject:[self row:@"Now" live:@"now" value:nil]];
    [r addObject:[self row:@"Today" live:@"day" value:nil]];
    [r addObject:[self row:@"This Month" live:@"month" value:nil]];

    NSString *(^mbit)(double) = ^(double k) { return [NSString stringWithFormat:@"%g Mbit/s", k / 1000]; };
    NSArray *speeds = @[ @0, @500, @1000, @2000, @5000, @10000, @20000, @50000 ];
    NSMutableArray *names = [NSMutableArray arrayWithObject:@"No Limit"];
    for (NSNumber *k in speeds) if (k.intValue) [names addObject:mbit(k.doubleValue)];
    [r addObject:[self group:@"Speed Limit" footer:@"1 Mbit/s is enough for music and chat, 5 Mbit/s for HD video."]];
    [r addObject:[self choice:@"Download" set:@selector(setSpeed:specifier:) get:@selector(speed:) values:speeds titles:names now:[self speedFor:@"down"] unit:mbit]];
    [(PSSpecifier *)r.lastObject setProperty:@"down" forKey:@"okKey"];
    [r addObject:[self choice:@"Upload" set:@selector(setSpeed:specifier:) get:@selector(speed:) values:speeds titles:names now:[self speedFor:@"up"] unit:mbit]];
    [(PSSpecifier *)r.lastObject setProperty:@"up" forKey:@"okKey"];

    NSString *(^size)(double) = ^(double mb) { return OKSize(mb * 1e6); };
    NSArray *limits = @[ @0, @100, @500, @1000, @2000, @5000, @10000, @20000, @50000, @100000 ];
    names = [NSMutableArray arrayWithObject:@"No Limit"];
    for (NSNumber *k in limits) if (k.intValue) [names addObject:size(k.doubleValue)];
    [r addObject:[self group:@"Data Limit" footer:@"When it's used up, the device has no internet for the rest of the day or month, and you're asked if you want to allow more."]];
    [r addObject:[self choice:@"Limit" set:@selector(setLimit:specifier:) get:@selector(limit:) values:limits titles:names now:[self limit:nil] unit:size]];
    if ([[self limit:nil] intValue]) [r addObject:[self choice:@"Per" set:@selector(setPeriod:specifier:) get:@selector(periodOf:) values:@[ @"day", @"month" ] titles:@[ @"Day", @"Month" ] now:nil unit:nil]];

    BOOL shared = OKBool(OKReadPrefs(), @"hotspotVPN");
    [r addObject:[self group:@"VPN" footer:@"Whether this device's traffic goes through the VPN app on this iPhone while one is connected. Like the Others follows Share VPN with Hotspot."]];
    [r addObject:[self choice:@"Use This iPhone's VPN" set:@selector(setVPN:specifier:) get:@selector(vpn:) values:@[ @"auto", @"on", @"off" ] titles:@[ shared ? @"Like the Others (On)" : @"Like the Others (Off)", @"Always", @"Never" ] now:nil unit:nil]];
    [(PSSpecifier *)r.lastObject setShortTitleDictionary:@{ @"auto": shared ? @"On" : @"Off", @"on": @"Always", @"off": @"Never" }];

    BOOL private = strtoul([self.mac substringToIndex:2].UTF8String, NULL, 16) & 2;
    [r addObject:[self group:@"About" footer:private ? @"This device uses a private Wi-Fi address. If it changes that address, it shows up as a new device and what you set here no longer applies to it." : nil]];
    if ([info[@"kind"] length]) [r addObject:[self row:@"Kind" live:nil value:info[@"kind"]]];
    if ([u[@"ip"] length]) [r addObject:[self row:[u[@"here"] boolValue] ? @"Address" : @"Last Address" live:nil value:u[@"ip"]]];
    [r addObject:[self row:@"Wi-Fi Address" live:nil value:self.mac.uppercaseString]];
    if (![u[@"here"] boolValue] && u[@"seen"]) [r addObject:[self row:@"Last Seen" live:nil value:[NSDateFormatter localizedStringFromDate:u[@"seen"] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]]];
    if ([u[@"here"] boolValue] && [info[@"url"] length]) [r addObject:[self button:@"Open Web Page" action:@selector(openPage)]];
    _specifiers = r;
    return _specifiers;
}

- (NSString *)shape {
    NSDictionary *u = self.use, *rule = self.rule;
    return [NSString stringWithFormat:@"%@ %@ %@ %@ %@ %@", u[@"here"], u[@"ip"], u[@"why"], u[@"waiting"], rule, OKHSName(rule, u, OKPlist(OK_DEVICES_PATH)[self.mac])];
}

- (void)changed {
    if (OKTyping(self.view) || self.navigationController.topViewController != self) return;
    if (![_shape isEqual:self.shape]) { [self reloadSpecifiers]; return; }
    for (PSSpecifier *s in [_specifiers copy]) if ([s propertyForKey:@"okLive"]) [self reloadSpecifier:s];
}

- (void)setSpecifier:(PSSpecifier *)specifier {
    [super setSpecifier:specifier];
    if (!_specifiers.count) [self reloadSpecifiers];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];   // a choice made on the page before, or new numbers
    if (_watch) return;
    __weak typeof(self) me = self;
    notify_register_dispatch(OK_NOTIFY_HSUSAGE, &_token, dispatch_get_main_queue(), ^(int t) { [me changed]; });
    _watch = OKWatchHotspot();
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!_watch) return;
    notify_cancel(_token);
    dispatch_source_cancel(_watch);
    _watch = nil;
}

#pragma mark - Settings

- (id)name:(PSSpecifier *)s { return self.rule[@"name"]; }
- (void)setName:(id)value specifier:(PSSpecifier *)s {
    NSString *name = [[value description] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([name isEqual:self.rule[@"name"] ?: @""]) return;
    [self edit:^(NSMutableDictionary *r) { r[@"name"] = name.length ? name : nil; }];
    self.title = OKDeviceSummary(self.mac)[@"name"];
}

- (id)internet:(PSSpecifier *)s { return @(![self.rule[@"block"] boolValue]); }
- (void)setInternet:(id)value specifier:(PSSpecifier *)s { [self edit:^(NSMutableDictionary *r) { r[@"block"] = @(![value boolValue]); }]; }
- (void)allow { [self edit:^(NSMutableDictionary *r) { r[@"block"] = @NO; }]; }
- (void)block { [self edit:^(NSMutableDictionary *r) { r[@"block"] = @YES; }]; }
- (void)allowOver { NSString *p = self.period; [self edit:^(NSMutableDictionary *r) { r[@"over"] = OKHSPeriod(p); }]; }

- (NSNumber *)speedFor:(NSString *)key { return @(lround(OKHSNumber(self.rule[key]))); }
- (id)speed:(PSSpecifier *)s { return [self speedFor:[s propertyForKey:@"okKey"]]; }
- (void)setSpeed:(id)value specifier:(PSSpecifier *)s {
    NSString *k = [s propertyForKey:@"okKey"];
    [self edit:^(NSMutableDictionary *r) { r[k] = [value intValue] ? value : nil; }];
}

- (id)limit:(PSSpecifier *)s { return @(lround(OKHSNumber(self.rule[@"limit"]))); }
- (void)setLimit:(id)value specifier:(PSSpecifier *)s {
    [self edit:^(NSMutableDictionary *r) {
        [r removeObjectForKey:@"over"];
        r[@"limit"] = [value intValue] ? value : nil;
        if (![value intValue]) [r removeObjectForKey:@"period"]; else if (!r[@"period"]) r[@"period"] = @"day";
    }];
}
- (id)periodOf:(PSSpecifier *)s { return self.period; }
- (void)setPeriod:(id)value specifier:(PSSpecifier *)s { [self edit:^(NSMutableDictionary *r) { r[@"period"] = value; [r removeObjectForKey:@"over"]; }]; }

- (id)vpn:(PSSpecifier *)s { return self.rule[@"vpn"] ?: @"auto"; }
- (void)setVPN:(id)value specifier:(PSSpecifier *)s { [self edit:^(NSMutableDictionary *r) { r[@"vpn"] = [value isEqual:@"auto"] ? nil : value; }]; }

- (void)openPage {
    NSURL *url = [NSURL URLWithString:OKPlist(OK_DEVICES_PATH)[self.mac][@"info"][@"url"]];
    if ([@[ @"http", @"https" ] containsObject:url.scheme.lowercaseString ?: @""]) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

@end

dispatch_source_t OKWatchHotspot(void) {
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t, DISPATCH_TIME_NOW, (OK_HSWATCH / 2) * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{ notify_post(OK_NOTIFY_HSWATCH); });
    dispatch_resume(t);
    return t;
}
