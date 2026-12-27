// The App Store: any version of an app, from a button on its page, and pages that don't turn away an app
// because it needs a newer iOS. (appstored, in Tweak.x, reports the newer iOS to Apple.)

#import <UIKit/UIKit.h>
#import <os/log.h>
#import <notify.h>
#include <dlfcn.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKCompat.h"
#import "Store.h"

static os_log_t gLog;
static NSDictionary *gPrefs;

// Builds that need iOS 26 lack the copy protection data iOS 16 reads, so none of them can open there.
#define OK_FIRST_UNREADABLE 26
#define OK_LAST_READABLE    @"18.7"
static BOOL OKCannotReadNewest(void) { return OKRealIOS().integerValue < 17; }

@interface ASDPurchase : NSObject
- (void)setBuyParameters:(NSString *)parameters;
- (void)setItemID:(NSNumber *)item;
- (void)setItemName:(NSString *)name;
- (void)setBundleID:(NSString *)bundleID;
- (void)setIsRedownload:(BOOL)again;
- (void)setCreatesJobs:(BOOL)creates;
- (void)setAdditionalHeaders:(NSDictionary *)headers;
@end
@interface ASDPurchaseResponseItem : NSObject
- (BOOL)success;
- (NSError *)error;
@end
@interface ASDPurchaseResponse : NSObject
- (NSArray<ASDPurchaseResponseItem *> *)items;
- (NSError *)error;
@end
@interface ASDPurchaseManager : NSObject
+ (instancetype)sharedManager;
- (void)processPurchase:(ASDPurchase *)purchase withResponseHandler:(void (^)(ASDPurchaseResponse *))handler;
@end
@interface LSApplicationProxy : NSObject
- (NSNumber *)itemID;
- (NSString *)bundleIdentifier;
- (NSString *)localizedName;
- (NSString *)shortVersionString;
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray<LSApplicationProxy *> *)allInstalledApplications;
@end

#pragma mark - Version list

@interface OKVersion : NSObject
@property (copy) NSString *name, *detail;
@property long long identifier;      // 0: the newest Apple offers
@property (copy) NSString *reportIOS;   // the iOS to report for this download; nil reports the real one
@end
@implementation OKVersion
@end

@interface OKVersionsController : UITableViewController <UISearchResultsUpdating>
@end

@implementation OKVersionsController {
    long long _app;
    LSApplicationProxy *_installed;
    NSArray<OKVersion *> *_newest, *_all, *_shown;
    NSString *_status;
    UISearchController *_search;
    BOOL _buying;
}

- (instancetype)initWithApp:(long long)app {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    _app = app;
    for (LSApplicationProxy *p in [[NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace] allInstalledApplications])
        if (p.itemID.longLongValue == app) { _installed = p; break; }

    NSString *report = OKStoreVersion(gPrefs);
    OKVersion *n = [OKVersion new];
    n.name = @"Newest Version";
    n.reportIOS = report;
    n.detail = report ? [NSString stringWithFormat:@"What Apple offers for iOS %@", report] : @"What Apple offers for this iPhone";
    NSMutableArray *newest = [NSMutableArray arrayWithObject:n];
    if (OKCannotReadNewest() && report.integerValue >= OK_FIRST_UNREADABLE) {
        OKVersion *s = [OKVersion new];
        s.name = @"Newest That Can Open Here";
        s.reportIOS = OK_LAST_READABLE;
        s.detail = @"For apps whose newest version needs iOS 26";
        [newest addObject:s];
    }
    _newest = newest;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Versions";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Enter ID" style:UIBarButtonItemStylePlain target:self action:@selector(enterID)];
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = @"Version";
    _search.searchBar.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    [self load];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)load {
    _status = @"Loading…";
    [self.tableView reloadData];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://apis.bilin.eu.org/history/%lld", _app]];
    // A session of its own: nothing of the App Store's (cookies, account) goes to this server.
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSArray *list = [json isKindOfClass:NSDictionary.class] ? json[@"data"] : nil;
        NSMutableArray *all = [NSMutableArray array];
        NSString *report = OKStoreVersion(gPrefs);
        for (NSDictionary *d in [list isKindOfClass:NSArray.class] ? list : @[]) {
            if (![d isKindOfClass:NSDictionary.class] || ![d[@"external_identifier"] respondsToSelector:@selector(longLongValue)]) continue;
            OKVersion *v = [OKVersion new];
            v.identifier = [d[@"external_identifier"] longLongValue];
            v.name = [[d[@"bundle_version"] description] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            v.reportIOS = report;
            NSMutableArray *detail = [NSMutableArray array];
            if ([d[@"created_at"] isKindOfClass:NSString.class] && [d[@"created_at"] length] >= 10) [detail addObject:OKDay([d[@"created_at"] substringToIndex:10])];
            if ([d[@"size"] isKindOfClass:NSNumber.class] && [d[@"size"] longLongValue] > 0)
                [detail addObject:[NSByteCountFormatter stringFromByteCount:[d[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]];
            v.detail = [detail componentsJoinedByString:@" · "];
            if (v.identifier > 0) [all addObject:v];
        }
        [all sortUsingComparator:^(OKVersion *a, OKVersion *b) { return [@(b.identifier) compare:@(a.identifier)]; }];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_all = all;
            self->_status = all.count ? nil : error ? error.localizedDescription : @"No older versions are listed for this app.";
            [self updateSearchResultsForSearchController:self->_search];
        });
    }] resume];
    [session finishTasksAndInvalidate];
}

static NSString *OKDay(NSString *iso) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd";
    NSDate *d = [f dateFromString:iso];
    return d ? [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle] : iso;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *q = [search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    _shown = q.length ? [_all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[c] %@", q]] : _all;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? _newest.count : _status ? 1 : _shown.count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? nil : @"All Versions"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return _installed ? [NSString stringWithFormat:@"Version %@ is installed.", _installed.shortVersionString] : nil;
    return @"The list comes from apis.bilin.eu.org, not from Apple. With automatic updates on, the App Store can replace an older version.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"v"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"v"];
    OKVersion *v = ip.section == 0 ? _newest[ip.row] : _status ? nil : _shown[ip.row];
    c.textLabel.text = v ? v.name : _status;
    c.textLabel.numberOfLines = 0;
    c.textLabel.textColor = v ? UIColor.labelColor : UIColor.secondaryLabelColor;
    c.detailTextLabel.text = v.detail;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.selectionStyle = v ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    c.accessoryType = v.identifier && [v.name isEqualToString:_installed.shortVersionString] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && _status) return;
    [self confirm:ip.section == 0 ? _newest[ip.row] : _shown[ip.row]];
}

- (UIViewController *)front { return self.presentedViewController ?: self; }   // the search field, while it's in use

- (void)confirm:(OKVersion *)v {
    NSString *title = v.identifier ? [NSString stringWithFormat:@"Download %@?", v.name] : [NSString stringWithFormat:@"Download the %@?", v.name.lowercaseString];
    if ([v.reportIOS isEqual:OK_LAST_READABLE]) title = @"Download the newest version that can open here?";
    NSString *message = _installed ? [NSString stringWithFormat:@"It replaces version %@. The app's data stays, but an older version may not be able to read it.", _installed.shortVersionString] : nil;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self download:v]; }]];
    [self.front presentViewController:a animated:YES completion:nil];
}

- (void)enterID {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Version ID" message:@"The number Apple gives each version of an app, for a version that isn't in the list." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.keyboardType = UIKeyboardTypeNumberPad; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        OKVersion *v = [OKVersion new];
        v.identifier = weak.textFields.firstObject.text.longLongValue;
        v.reportIOS = OKStoreVersion(gPrefs);
        if (v.identifier > 0) [self download:v];
    }]];
    [self.front presentViewController:a animated:YES completion:nil];
}

- (void)download:(OKVersion *)v {
    if (_buying) return;
    _buying = YES;
    // Free, or already bought: at price 0 Apple refuses an app that still has to be paid for.
    NSString *params = [NSString stringWithFormat:@"productType=C&price=0&salableAdamId=%lld&pricingParameters=%@&pg=default", _app, _installed ? @"STDRDL" : @"STDQ"];
    if (v.identifier) params = [params stringByAppendingFormat:@"&appExtVrsId=%lld", v.identifier];
    ASDPurchase *p = [NSClassFromString(@"ASDPurchase") new];
    p.buyParameters = params;
    p.itemID = @(_app);
    p.createsJobs = YES;
    if (_installed) { p.bundleID = _installed.bundleIdentifier; p.itemName = _installed.localizedName; p.isRedownload = YES; }
    if (v.reportIOS) p.additionalHeaders = @{ OK_STORE_HEADER: v.reportIOS };
    os_log(gLog, "buying %{public}@ as iOS %{public}@", params, v.reportIOS);
    [[NSClassFromString(@"ASDPurchaseManager") sharedManager] processPurchase:p withResponseHandler:^(ASDPurchaseResponse *r) {
        ASDPurchaseResponseItem *item = r.items.firstObject;
        os_log(gLog, "bought: %d %{public}@", item.success, item.error ?: r.error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_buying = NO;
            if (item.success) { [self.view.window.rootViewController dismissViewControllerAnimated:YES completion:nil]; return; }
            NSError *e = item.error ?: r.error;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't Download" message:e.localizedFailureReason ?: e.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            if (self.view.window) [self.front presentViewController:a animated:YES completion:nil];
        });
    }];
}
@end

#pragma mark - The button on an app's page

// The page keeps the app's number as a Swift string, which has several forms in memory. Swift's own conversion to
// NSString knows them all; it takes the string's two words as ordinary arguments and returns the object retained.
static NSString *(*OKFromSwift)(uint64_t, uint64_t) __attribute__((ns_returns_retained));

static long long OKPageApp(UIViewController *page) {
    Ivar pi = class_getInstanceVariable(page.class, "presenter");
    id presenter = pi ? object_getIvar(page, pi) : nil;
    Ivar ai = presenter ? class_getInstanceVariable(object_getClass(presenter), "adamId") : NULL;
    if (!ai) return 0;
    uint64_t s[2];
    memcpy(s, (uint8_t *)(__bridge void *)presenter + ivar_getOffset(ai), sizeof s);
    if (!s[1]) return 0;   // none
    return OKFromSwift(s[0], s[1]).longLongValue;
}

static char kVersionsItem;

static NSArray *OKWithVersions(UINavigationItem *nav, NSArray *items) {
    UIBarButtonItem *ours = objc_getAssociatedObject(nav, &kVersionsItem);
    if (!ours || [items containsObject:ours]) return items;
    return [items ?: @[] arrayByAddingObject:ours];
}

static void OKShowVersions(UIViewController *page) {
    long long app = OKPageApp(page);
    os_log(gLog, "versions of %lld", app);
    if (!app || page.presentedViewController) return;
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:[[OKVersionsController alloc] initWithApp:app]];
    n.modalPresentationStyle = UIModalPresentationFormSheet;
    [page presentViewController:n animated:YES completion:nil];
}

%group StorePage
%hook OKProductPage
- (void)viewDidLoad {
    %orig;
    UIViewController *page = (UIViewController *)self;
    __weak UIViewController *weak = page;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:@"clock.arrow.circlepath" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    b.backgroundColor = UIColor.secondarySystemBackgroundColor;   // readable over the picture some pages start with
    b.layer.cornerRadius = 15;
    b.accessibilityLabel = @"Versions";
    b.frame = CGRectMake(8, 0, 30, 30);
    UIView *box = [UIView new];   // keeps it clear of the Get button
    [box addSubview:b];
    [box.widthAnchor constraintEqualToConstant:38].active = YES;
    [box.heightAnchor constraintEqualToConstant:30].active = YES;
    [b addAction:[UIAction actionWithHandler:^(UIAction *a) { if (weak) OKShowVersions(weak); }] forControlEvents:UIControlEventTouchUpInside];
    UINavigationItem *nav = page.navigationItem;
    objc_setAssociatedObject(nav, &kVersionsItem, [[UIBarButtonItem alloc] initWithCustomView:box], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    nav.rightBarButtonItems = nav.rightBarButtonItems;   // adds ours, below
}
%end

// The page puts its own Get button here once you scroll, and takes it away again.
%hook UINavigationItem
- (void)setRightBarButtonItems:(NSArray *)items { %orig(OKWithVersions(self, items)); }
- (void)setRightBarButtonItems:(NSArray *)items animated:(BOOL)animated { %orig(OKWithVersions(self, items), animated); }
- (void)setRightBarButtonItem:(UIBarButtonItem *)item {
    if (objc_getAssociatedObject(self, &kVersionsItem)) self.rightBarButtonItems = item ? @[item] : @[]; else %orig;
}
- (void)setRightBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    if (objc_getAssociatedObject(self, &kVersionsItem)) [self setRightBarButtonItems:item ? @[item] : @[] animated:animated]; else %orig;
}
%end
%end

#pragma mark - "Requires iOS …"

// The store's own page code asks JetEngine whether this iOS is new enough for each app. Everything else in the
// App Store that asks gets the real answer.
static BOOL OKFromJet(void *caller) {
    Dl_info i;
    return dladdr((void *)((uintptr_t)caller & 0xFFFFFFFFFULL), &i) && i.dli_fname && strstr(i.dli_fname, "/JetEngine");
}

%group StoreNotice
%hook NSProcessInfo
- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)v {
    void *caller = __builtin_return_address(0);
    if (%orig) return YES;
    if (OKInt(gPrefs, @"storeSpoofMode") != 2 || !OKFromJet(caller)) return NO;   // only when Get reports the newer iOS too
    if (v.majorVersion >= OK_FIRST_UNREADABLE && OKCannotReadNewest()) return NO;   // it could download, but never open
    NSString *asked = [NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion];
    NSString *report = [OKStoreVersion(gPrefs) stringByAppendingString:@".0.0"];
    return [asked compare:report options:NSNumericSearch] != NSOrderedDescending;
}
%end
%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.AppStore"]) return;
    gLog = os_log_create("com.okasi.okasikit", "store");
    gPrefs = OKReadPrefs();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { gPrefs = OKReadPrefs(); });

    %init(StoreNotice);
    NSString *page = @"AppStore.ProductDiffablePageViewController";
    if (OKHasMethod(gLog, page, @selector(viewDidLoad), NO, "v")
        && class_getInstanceVariable(NSClassFromString(page), "presenter")
        && (OKFromSwift = (__typeof__(OKFromSwift))dlsym(RTLD_DEFAULT, "$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF"))
        && OKHasMethod(gLog, @"ASDPurchaseManager", @selector(sharedManager), YES, "@")
        && OKHasMethod(gLog, @"ASDPurchaseManager", @selector(processPurchase:withResponseHandler:), NO, "v@@")
        && OKHasMethod(gLog, @"ASDPurchaseResponse", @selector(items), NO, "@")
        && OKHasMethod(gLog, @"ASDPurchaseResponse", @selector(error), NO, "@")
        && OKHasMethod(gLog, @"ASDPurchaseResponseItem", @selector(success), NO, "B")
        && OKHasMethod(gLog, @"ASDPurchaseResponseItem", @selector(error), NO, "@")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setBuyParameters:), NO, "v@")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setItemID:), NO, "v@")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setItemName:), NO, "v@")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setBundleID:), NO, "v@")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setIsRedownload:), NO, "vB")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setCreatesJobs:), NO, "vB")
        && OKHasMethod(gLog, @"ASDPurchase", @selector(setAdditionalHeaders:), NO, "v@")
        && OKHasMethod(gLog, @"LSApplicationWorkspace", @selector(allInstalledApplications), NO, "@")
        && OKHasMethod(gLog, @"LSApplicationProxy", @selector(itemID), NO, "@"))
        %init(StorePage, OKProductPage = NSClassFromString(page));
}
