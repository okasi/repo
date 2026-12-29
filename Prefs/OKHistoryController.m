// Battery → Battery History: the charts, what they add up to, and the last charges.
#import "OKHistoryController.h"
#import "OKHistoryView.h"
#import "../Shared/OKPrefs.h"
#import <Preferences/PSTableCell.h>

// Title above, details below, value on the right.
@interface OKChargeCell : PSTableCell
@end
@implementation OKChargeCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid specifier:(PSSpecifier *)spec {
    return [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:rid specifier:spec];
}
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)spec {
    [super refreshCellContentsWithSpecifier:spec];
    self.detailTextLabel.text = [spec propertyForKey:@"okSubtitle"];
    self.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    UILabel *l = [UILabel new];
    l.text = [spec propertyForKey:@"okValue"];
    l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    l.textColor = UIColor.secondaryLabelColor;
    [l sizeToFit];
    self.accessoryView = l;
}
@end

static NSString *OKDuration(double seconds) {
    NSDateComponentsFormatter *f = [NSDateComponentsFormatter new];
    f.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
    f.allowedUnits = seconds >= 86400 ? NSCalendarUnitDay | NSCalendarUnitHour : NSCalendarUnitHour | NSCalendarUnitMinute;
    return [f stringFromTimeInterval:MAX(60, seconds)];
}

@implementation OKHistoryController {
    OKHistoryView *_charts;
    CGFloat _width;
    NSData *_samples;
    NSTimer *_timer;
}

- (OKHistoryView *)charts {
    if (_charts) return _charts;
    _charts = [OKHistoryView new];
    __weak typeof(self) weakSelf = self;
    _charts.onRange = ^(OKHistoryRange r) { [weakSelf rangeChanged]; };
    return _charts;
}

- (void)load {
    _samples = OKHistoryLoad(OK_HISTORY_PATH);
    self.charts.designCapacity = [[NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH][@"design"] intValue];
    self.charts.samples = _samples;
}

- (id)valueFor:(PSSpecifier *)s { return [s propertyForKey:@"okValue"]; }

- (PSSpecifier *)row:(NSString *)title value:(NSString *)value {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:@selector(valueFor:) detail:nil cell:PSTitleValueCell edit:nil];
    [s setProperty:value forKey:@"okValue"];
    return s;
}

- (NSString *)dateText:(uint32_t)t {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterShortStyle;
    f.timeStyle = NSDateFormatterShortStyle;
    f.doesRelativeDateFormatting = YES;
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

// What the chosen period adds up to.
- (NSArray *)summaryRows {
    uint32_t from, to;
    OKHistorySpan(self.charts.range, _samples, &from, &to);
    NSUInteger n;
    const OKBatSample *s = OKSamples(_samples, &n), *hot = NULL;
    double away = 0, charger = 0;
    int used = 0, usedAway = 0, charged = 0;
    const OKBatSample *prev = NULL;
    for (NSUInteger i = 0; i < n; i++) {
        if (s[i].time < from || s[i].time > to) continue;
        if (!hot || s[i].temp > hot->temp) hot = &s[i];
        if (prev && s[i].time - prev->time <= OK_HISTORY_GAP) {
            double dt = s[i].time - prev->time;
            int d = s[i].level - prev->level;
            BOOL plugged = prev->flags & OKBatPlugged;
            if (plugged) charger += dt; else away += dt;
            if (d < 0) { used -= d; if (!plugged) usedAway -= d; }
            if (d > 0) charged += d;
        }
        prev = &s[i];
    }
    if (!prev) return @[];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:[PSSpecifier groupSpecifierWithName:@[ @"Last 24 Hours", @"Last 7 Days", @"Last 30 Days", @"Since the Start" ][self.charts.range]]];
    [rows addObject:[self row:@"Used" value:[NSString stringWithFormat:@"%d%%", used]]];
    [rows addObject:[self row:@"Charged" value:[NSString stringWithFormat:@"%d%%", charged]]];
    [rows addObject:[self row:@"On Battery" value:away > 0 ? OKDuration(away) : @"—"]];
    [rows addObject:[self row:@"On a Charger" value:charger > 0 ? OKDuration(charger) : @"—"]];
    if (away >= 1800) [rows addObject:[self row:@"Average Use on Battery" value:[NSString stringWithFormat:@"%.1f%% per hour", usedAway / (away / 3600)]]];
    if (hot->temp) [rows addObject:[self row:@"Hottest" value:[NSString stringWithFormat:@"%.1f °C · %@", hot->temp / 100.0, [self dateText:hot->time]]]];
    return rows;
}

- (NSArray *)healthRows {
    NSDictionary *b = [NSDictionary dictionaryWithContentsOfFile:OK_BATTERY_PATH];
    int cap = [b[@"capacity"] intValue], design = [b[@"design"] intValue], cycles = [b[@"cycles"] intValue];
    if (!cap || !design) return @[];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"Battery Health"];
    NSMutableArray *rows = [NSMutableArray arrayWithObjects:g,
        [self row:@"Maximum Capacity" value:[NSString stringWithFormat:@"%.0f%% · %d of %d mAh", 100.0 * cap / design, cap, design]],
        [self row:@"Charge Cycles" value:[NSString stringWithFormat:@"%d", cycles]], nil];
    // Since the first record that knows them.
    NSUInteger n;
    const OKBatSample *s = OKSamples(_samples, &n);
    for (NSUInteger i = 0; i < n; i++) {
        if (!s[i].capacity || !s[i].cycles) continue;
        if (time(NULL) - s[i].time < 86400) break;
        NSString *since = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:s[i].time] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];
        int dc = cap - s[i].capacity, dn = cycles - s[i].cycles;
        [g setProperty:[NSString stringWithFormat:@"Since %@: %@ and %d charge cycle%@. The gauge in the battery corrects its capacity now and then, so it can also go up.", since,
                        dc ? [NSString stringWithFormat:@"%+d mAh", dc] : @"the same capacity", dn, dn == 1 ? @"" : @"s"] forKey:@"footerText"];
        break;
    }
    return rows;
}

// The last times on a charger, newest first.
- (NSArray *)chargeRows {
    NSUInteger n;
    const OKBatSample *s = OKSamples(_samples, &n);
    NSMutableArray *rows = [NSMutableArray array];
    for (NSInteger i = (NSInteger)n - 1; i >= 0 && rows.count < 15; i--) {
        if (!(s[i].flags & OKBatPlugged)) continue;
        NSInteger end = i, start = i;
        while (start > 0 && (s[start - 1].flags & OKBatPlugged) && s[start].time - s[start - 1].time <= OK_HISTORY_GAP) start--;
        i = start;
        BOOL now = end == (NSInteger)n - 1;
        // The level when it was plugged in is in the last record before.
        int fromLevel = start > 0 && s[start].time - s[start - 1].time <= OK_HISTORY_GAP ? s[start - 1].level : s[start].level;
        uint32_t until = end + 1 < (NSInteger)n && s[end + 1].time - s[end].time <= OK_HISTORY_GAP ? s[end + 1].time : s[end].time;
        int top = 0, watts = 0, temp = 0;
        uint32_t topAt = s[start].time;
        BOOL wireless = NO, known = NO;
        for (NSInteger k = start; k <= end; k++) {
            if (s[k].level > top) { top = s[k].level; topAt = s[k].time; }
            watts = MAX(watts, s[k].watts);
            temp = MAX(temp, s[k].temp);
            if (s[k].flags & OKBatWireless) wireless = YES;
            if (!(s[k].flags & OKBatImported)) known = YES;
        }
        if (!now && until - s[start].time < 120) continue;   // only touched the cable
        PSSpecifier *r = [PSSpecifier preferenceSpecifierNamed:[self dateText:s[start].time] target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        NSMutableArray *parts = [NSMutableArray array];
        if (known) [parts addObject:[NSString stringWithFormat:@"%@%@", wireless ? @"Wireless" : @"Cable", watts ? [NSString stringWithFormat:@" %d W", watts] : @""]];
        [parts addObject:now ? [NSString stringWithFormat:@"%@ so far", OKDuration(until - s[start].time)] : OKDuration(until - s[start].time)];
        if (top > fromLevel && topAt > s[start].time && until - topAt > 1800) [parts addObject:[NSString stringWithFormat:@"%d%% after %@", top, OKDuration(topAt - s[start].time)]];
        if (temp) [parts addObject:[NSString stringWithFormat:@"%.0f °C", temp / 100.0]];
        [r setProperty:OKChargeCell.class forKey:@"cellClass"];
        [r setProperty:@YES forKey:@"enabled"];
        [r setProperty:[parts componentsJoinedByString:@" · "] forKey:@"okSubtitle"];
        [r setProperty:[NSString stringWithFormat:@"%d → %d%%", fromLevel, top] forKey:@"okValue"];
        [rows addObject:r];
    }
    if (rows.count) [rows insertObject:[PSSpecifier groupSpecifierWithName:@"Charges"] atIndex:0];
    return rows;
}

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    self.title = @"Battery History";
    if (!_samples) [self load];
    NSMutableArray *specs = [NSMutableArray array];
    [specs addObjectsFromArray:[self summaryRows]];
    [specs addObjectsFromArray:[self healthRows]];
    [specs addObjectsFromArray:[self chargeRows]];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:nil];
    [g setProperty:@"OkasiKit notes level, temperature, power and capacity when they change, and at least every five minutes while the phone is awake. It starts with the week iOS already kept, and keeps over a year. Everything stays on this iPhone. Turning this off deletes the history." forKey:@"footerText"];
    PSSpecifier *sw = [PSSpecifier preferenceSpecifierNamed:@"Record Battery History" target:self set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:nil cell:PSSwitchCell edit:nil];
    [sw setProperty:@"batteryHistory" forKey:@"key"];
    [sw setProperty:OK_DOMAIN forKey:@"defaults"];
    [sw setProperty:@YES forKey:@"default"];
    [specs addObjectsFromArray:@[ g, sw ]];
    return _specifiers = specs;
}

- (UITableView *)okTable { return [self respondsToSelector:@selector(table)] ? [self table] : [self valueForKey:@"_table"]; }

- (void)layoutCharts {
    UITableView *t = [self okTable];
    CGFloat w = t.bounds.size.width;
    if (!t || w < 1) return;
    _width = w;
    self.charts.frame = CGRectMake(0, 0, w, [self.charts heightForWidth:w]);
    t.tableHeaderView = self.charts;
}

- (void)rangeChanged { [self layoutCharts]; [self reloadSpecifiers]; }

- (void)refresh { [self load]; [self layoutCharts]; [self reloadSpecifiers]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) { [weakSelf refresh]; }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (fabs([self okTable].bounds.size.width - _width) > 0.5) [self layoutCharts];
}

- (void)save:(BOOL)on specifier:(PSSpecifier *)s {
    [super setPreferenceValue:@(on) specifier:s];
    // okctl deletes the history, or reads iOS's again.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (on ? 4 : 1) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)s {
    if ([value boolValue]) { [self save:YES specifier:s]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Delete Battery History?" message:@"Turning this off deletes everything recorded so far. Turning it on again only brings back about the last week."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [self reloadSpecifier:s]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self save:NO specifier:s]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
