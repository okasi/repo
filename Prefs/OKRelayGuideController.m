#import "OKRelayGuideController.h"
#import "OKUI.h"
#import "../Shared/OKPrefs.h"
#import "../Shared/OKRelay.h"

@interface OKRelayGuideController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation OKRelayGuideController {
    UITableView *_table;
    NSArray<NSDictionary *> *_guide;
    NSString *_host;
}

// The first address another device can use now. Without one there's still the cable.
- (NSString *)host {
    NSDictionary *p = OKReadPrefs(), *t = [NSDictionary dictionaryWithContentsOfFile:OK_TAILSCALE_PATH];
    NSString *a = OKBool(p, @"relayLAN") ? OKAddress("en0") ?: OKAddress("bridge100") : nil;
    if (!a && OKBool(p, @"tailscaleEnabled") && [t[@"state"] isEqual:@"Running"] && [t[@"ip"] length]) a = t[@"ip"];
    return a ?: @"127.0.0.1";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"How to Connect";
    _guide = OKRelayGuide();
    _host = self.host;
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = _table.sectionFooterHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 44;
    [self.view addSubview:_table];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _host = self.host;
    [_table reloadData];
}

- (NSString *)fill:(NSString *)s { return [s stringByReplacingOccurrencesOfString:@"{host}" withString:_host]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _guide.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [_guide[s][@"rows"] count] + [_guide[s][@"code"] count]; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return _guide[s][@"title"]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s || ![_host isEqual:@"127.0.0.1"] ? _guide[s][@"text"]
        : [@"127.0.0.1 is for a USB cable. For Wi-Fi, turn on Also on Local Network; this iPhone’s address then appears here.\n\n" stringByAppendingString:_guide[s][@"text"]];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *rows = _guide[ip.section][@"rows"];
    UITableViewCell *c;
    if (rows) {
        c = [tv dequeueReusableCellWithIdentifier:@"row"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"row"];
        c.textLabel.text = rows[ip.row][0];
        c.detailTextLabel.text = [self fill:rows[ip.row][1]];
    } else {
        c = [tv dequeueReusableCellWithIdentifier:@"code"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"code"];
        c.textLabel.text = [self fill:_guide[ip.section][@"code"][ip.row]];
        c.textLabel.numberOfLines = 0;
        c.textLabel.lineBreakMode = NSLineBreakByCharWrapping;
        c.textLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleFootnote] scaledFontForFont:[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular]];
    }
    c.selectionStyle = [self copies:ip] ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    c.accessoryView = [self copies:ip] ? [self mark:@"doc.on.doc"] : nil;
    c.accessibilityHint = [self copies:ip] ? @"Copies it." : nil;
    return c;
}

- (UIImageView *)mark:(NSString *)symbol {
    UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14]]];
    v.tintColor = UIColor.tertiaryLabelColor;
    return v;
}

- (BOOL)copies:(NSIndexPath *)ip { return !_guide[ip.section][@"rows"] || ip.row < 2; }   // the user name and password are up to you
- (NSIndexPath *)tableView:(UITableView *)tv willSelectRowAtIndexPath:(NSIndexPath *)ip { return [self copies:ip] ? ip : nil; }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *g = _guide[ip.section];
    UIPasteboard.generalPasteboard.string = [self fill:g[@"rows"] ? g[@"rows"][ip.row][1] : g[@"code"][ip.row]];
    UITableViewCell *c = [tv cellForRowAtIndexPath:ip];
    c.accessoryView = [self mark:@"checkmark"];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, @"Copied");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [tv reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone]; });
}
@end
