#import "OKContainerController.h"
#import "OKDeviceController.h"
#import "../Shared/OKContainersState.h"
#import "../Shared/OKIdentity.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <notify.h>
#include <sys/sysctl.h>

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSURL *bundleURL;
@end

static NSString *OKNetTitle(NSDictionary *net) {
    NSString *k = net[@"kind"];
    return !k ? @"Direct" : [k isEqual:@"WireGuard"] ? k : [k stringByAppendingString:@" Proxy"];
}

NSString *OKContainerSummary(NSDictionary *c) {
    NSMutableArray *w = [NSMutableArray array];
    if ([c[@"lock"] boolValue]) [w addObject:@"Locked"];
    if ([c[@"temp"] boolValue]) [w addObject:@"Temporary"];
    if (OKNetHas(c)) [w addObject:[c[@"net"][@"kind"] isEqual:@"WireGuard"] ? @"VPN" : @"Proxy"];
    return [w componentsJoinedByString:@" · "];
}

void OKAuthenticate(NSString *reason, void (^done)(BOOL ok)) {
    static LAContext *x;
    x = [LAContext new];
    NSError *e = nil;
    if (![x canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&e]) { done(e.code == LAErrorPasscodeNotSet); return; }
    [x evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:reason reply:^(BOOL ok, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok); });
    }];
}

@interface OKContainerController () <UIDocumentPickerDelegate>
@end

@implementation OKContainerController {
    int _changed, _checked;
    NSString *_status;   // of Check Connection
    BOOL _checking;
}

- (NSString *)bid { return [self.specifier propertyForKey:@"okApp"]; }
- (NSString *)cid { return [self.specifier propertyForKey:@"okContainer"] ?: @""; }
- (NSDictionary *)container { return self.bid ? OKContainer(OKContainersLoad()[@"apps"][self.bid], self.cid) : nil; }
- (NSString *)netID { return OKNetID(self.bid, self.cid); }

- (void)edit:(void (^)(NSMutableDictionary *c))change {
    NSMutableDictionary *state = OKContainersLoad(), *app = state[@"apps"][self.bid];
    if (!app) return;
    if (!self.cid.length) {
        NSMutableDictionary *c = app[@"def"] ?: [NSMutableDictionary dictionary];
        change(c);
        c[@"shown"] = @YES;   // keeps the app in the list while it has nothing else
        app[@"def"] = c;
    } else for (NSMutableDictionary *c in app[@"containers"]) if ([c[@"id"] isEqual:self.cid]) change(c);
    OKContainersSave(state);
    notify_post(OK_NOTIFY_CONT_REQUEST);
}

#pragma mark - Rows

- (id)valueFor:(PSSpecifier *)s { return [s propertyForKey:@"okValue"]; }
- (id)flag:(PSSpecifier *)s { return @([self.container[[s propertyForKey:@"okKey"]] boolValue]); }

- (PSSpecifier *)group:(NSString *)title footer:(NSString *)footer {
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:title];
    if (footer) [g setProperty:footer forKey:@"footerText"];
    return g;
}
- (PSSpecifier *)switchRow:(NSString *)title key:(NSString *)key set:(SEL)set {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:set get:@selector(flag:) detail:nil cell:PSSwitchCell edit:nil];
    [s setProperty:key forKey:@"okKey"];
    return s;
}
- (PSSpecifier *)valueRow:(NSString *)title value:(NSString *)value {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:@selector(valueFor:) detail:nil cell:PSTitleValueCell edit:nil];
    [s setProperty:value ?: @"—" forKey:@"okValue"];
    return s;
}
- (PSSpecifier *)button:(NSString *)title action:(SEL)action {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    s.buttonAction = action;
    return s;
}

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSDictionary *c = self.container;
    if (!c) return @[];   // not handed its row yet, or deleted meanwhile
    BOOL extra = self.cid.length > 0;
    self.title = extra ? (c[@"name"] ?: @"Container") : @"Default";
    NSMutableArray *r = [NSMutableArray array];
    if (extra) {
        [r addObject:[self group:@"Name" footer:nil]];
        PSSpecifier *n = [PSSpecifier preferenceSpecifierNamed:nil target:self set:@selector(setName:specifier:) get:@selector(name:) detail:nil cell:PSEditTextCell edit:nil];
        [n setProperty:@"Name" forKey:@"placeholder"];
        [r addObject:n];
    }
    [r addObject:[self group:nil footer:@"Asks for Touch ID, Face ID or your passcode every time you open the app or come back to it. Notifications still show what the app puts in them."]];
    [r addObject:[self switchRow:@"Lock" key:@"lock" set:@selector(setLock:specifier:)]];
    if (extra) {
        [r addObject:[self group:nil footer:@"Everything in this container is erased when the app closes: when you swipe it away, open another container, or iOS ends it to make room. Each time you open it, you start as a new user."]];
        [r addObject:[self switchRow:@"Temporary" key:@"temp" set:@selector(setTemp:specifier:)]];
        BOOL own = [c[@"own"] boolValue];
        [r addObject:[self group:nil footer:[NSString stringWithFormat:@"The app sees another iPhone: its own vendor and advertising identifiers, device model, saved passwords and shared files, so it can't tell this container from what it knows of the others that way.%@\n\nAccounts, your IP address and Apple's own device checks (DeviceCheck and App Attest) can still give it away. Changes apply the next time the app starts.",
                                              own ? @"" : @" Turning this on signs you out in this container."]]];
        [r addObject:[self switchRow:@"Own Identity" key:@"own" set:@selector(setOwn:specifier:)]];
        if (own) {
            char real[64] = "";
            size_t n = sizeof real;
            sysctlbyname("hw.machine", real, &n, NULL, 0);
            const OKModel *m = OKIdentityModel(OKStore(c), real, OKIdentityIOS([(LSApplicationProxy *)[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:self.bid] bundleURL].path));
            [r addObject:[self valueRow:@"Shown As" value:m ? @(m->name) : @"This Model"]];
        }
    }
    NSDictionary *net = OKNetHas(c) ? c[@"net"] : nil;
    NSString *error = c[@"net"][@"error"];
    PSSpecifier *g = [self group:@"Connection" footer:nil];
    [r addObject:g];
    [r addObject:[self valueRow:@"Uses" value:OKNetTitle(net)]];
    if ([net[@"server"] length]) [r addObject:[self valueRow:@"Server" value:net[@"server"]]];
    if (_status) [r addObject:[self valueRow:@"Seen As" value:_status]];
    if (net) {
        PSSpecifier *check = [self button:_checking ? @"Checking…" : @"Check Connection" action:@selector(check)];
        [check setProperty:@(!_checking) forKey:@"enabled"];
        [r addObject:check];
    }
    [r addObject:[self button:@"Use a Proxy…" action:@selector(proxy)]];
    [r addObject:[self button:@"Use WireGuard from Clipboard" action:@selector(paste)]];
    [r addObject:[self button:@"Use WireGuard from a File…" action:@selector(pick)]];
    if (net) [r addObject:[self button:@"Connect Directly" action:@selector(direct)]];
    NSString *about = @"Everything the app sends in this container goes through this proxy or VPN, and nothing else on the phone does. If it stops working, the app has no internet rather than using yours. Notifications come from Apple either way.";
    [g setProperty:error ? [NSString stringWithFormat:@"That connection wasn't saved: %@.\n\n%@", error, about] : about forKey:@"footerText"];
    _specifiers = r;
    return _specifiers;
}

- (void)setSpecifier:(PSSpecifier *)specifier {
    [super setSpecifier:specifier];
    if (!_specifiers.count) [self reloadSpecifiers];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak typeof(self) me = self;
    notify_register_dispatch(OK_NOTIFY_CONT_CHANGED, &_changed, dispatch_get_main_queue(), ^(int t) { if (!OKTyping(me.view)) [me reloadSpecifiers]; });
    notify_register_dispatch(OK_NOTIFY_NET_CHECKED, &_checked, dispatch_get_main_queue(), ^(int t) { [me showCheck]; });
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    notify_cancel(_changed);
    notify_cancel(_checked);
}
- (void)tell:(NSString *)title message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)ask:(NSString *)title message:(NSString *)message button:(NSString *)button then:(void (^)(void))then {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [self reloadSpecifiers]; }]];
    [a addAction:[UIAlertAction actionWithTitle:button style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { then(); [self reloadSpecifiers]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Settings

- (id)name:(PSSpecifier *)s { return self.container[@"name"]; }
- (void)setName:(id)value specifier:(PSSpecifier *)s {
    NSString *name = [[value description] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!name.length || [name isEqual:self.container[@"name"]]) return;
    [self edit:^(NSMutableDictionary *c) { c[@"name"] = name; }];
    self.title = name;
}

- (void)setLock:(id)value specifier:(PSSpecifier *)s {
    BOOL on = [value boolValue];
    if (on && ![[LAContext new] canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]) {
        [self tell:@"No Passcode" message:@"Set a passcode for this iPhone first, in Settings → Touch ID & Passcode or Face ID & Passcode."];
        [self reloadSpecifiers];
        return;
    }
    if (on) { [self edit:^(NSMutableDictionary *c) { c[@"lock"] = @YES; }]; return; }
    OKAuthenticate(@"Turn off the lock", ^(BOOL ok) {
        if (ok) [self edit:^(NSMutableDictionary *c) { [c removeObjectForKey:@"lock"]; }];
        [self reloadSpecifiers];
    });
}

- (void)setTemp:(id)value specifier:(PSSpecifier *)s {
    if (![value boolValue]) {
        [self edit:^(NSMutableDictionary *c) { [c removeObjectsForKeys:@[ @"temp", @"fresh" ]]; }];
        return;
    }
    [self ask:@"Make This Temporary?" message:@"What's in this container now is erased the next time the app closes or is opened." button:@"Make Temporary" then:^{
        [self edit:^(NSMutableDictionary *c) { c[@"temp"] = @YES; [c removeObjectForKey:@"fresh"]; }];
    }];
}

- (void)setOwn:(id)value specifier:(PSSpecifier *)s {
    BOOL on = [value boolValue];
    [self ask:on ? @"Give It Its Own Identity?" : @"Share This iPhone's Identity?"
        message:on ? @"The app will probably ask you to log in again in this container." : @"The app will see this iPhone and the passwords it saved in Default, and probably ask you to log in again in this container."
         button:on ? @"Turn On" : @"Turn Off" then:^{ [self edit:^(NSMutableDictionary *c) { if (on) c[@"own"] = @YES; else [c removeObjectForKey:@"own"]; }]; }];
}

#pragma mark - Connection

- (void)use:(NSString *)config {
    _status = nil;
    if (!OKNetDrop(self.netID, [config dataUsingEncoding:NSUTF8StringEncoding])) { [self tell:@"Couldn't Save" message:@"OkasiKit's folder can't be written to."]; return; }
    [self edit:^(NSMutableDictionary *c) {   // the last error, if there was one
        if (!OKNetHas(c)) [c removeObjectForKey:@"net"];
        else if (c[@"net"][@"error"]) { NSMutableDictionary *n = [c[@"net"] mutableCopy]; [n removeObjectForKey:@"error"]; c[@"net"] = n; }
    }];
}

- (void)direct { [self use:@""]; }

- (void)proxy {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Use a Proxy" message:@"Leave the user name and password empty if it needs none." preferredStyle:UIAlertControllerStyleAlert];
    NSString *now = self.container[@"net"][@"server"];
    BOOL wg = [self.container[@"net"][@"kind"] isEqual:@"WireGuard"];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.placeholder = @"host:port";
        t.text = wg ? nil : now;
        t.keyboardType = UIKeyboardTypeURL;
        t.autocapitalizationType = UITextAutocapitalizationTypeNone;
        t.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = @"User Name"; t.autocapitalizationType = UITextAutocapitalizationTypeNone; t.autocorrectionType = UITextAutocorrectionTypeNo; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = @"Password"; t.secureTextEntry = YES; }];
    for (NSArray *k in @[ @[ @"SOCKS5", @"socks5" ], @[ @"HTTP", @"http" ] ])
        [a addAction:[UIAlertAction actionWithTitle:k[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSString *host = [a.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!host.length) return;
            if ([host containsString:@"://"]) { [self use:host]; return; }   // a whole address, which says it all
            NSCharacterSet *plain = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
            NSString *user = [a.textFields[1].text stringByAddingPercentEncodingWithAllowedCharacters:plain], *pass = [a.textFields[2].text stringByAddingPercentEncodingWithAllowedCharacters:plain];
            NSString *login = user.length ? [NSString stringWithFormat:@"%@:%@@", user, pass ?: @""] : @"";
            [self use:[NSString stringWithFormat:@"%@://%@%@", k[1], login, host]];
        }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)paste {
    NSString *s = UIPasteboard.generalPasteboard.string;
    if ([s rangeOfString:@"[Interface]" options:NSCaseInsensitiveSearch].length) { [self use:s]; return; }
    [self tell:@"No WireGuard Configuration" message:@"Copy the whole text of a WireGuard configuration first. It begins with [Interface]."];
}

- (void)pick {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeItem ] asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSNumber *size = nil;
    [urls.firstObject getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSString *s = size.unsignedLongLongValue <= 64 * 1024 ? [NSString stringWithContentsOfURL:urls.firstObject encoding:NSUTF8StringEncoding error:nil] : nil;
    if ([s rangeOfString:@"[Interface]" options:NSCaseInsensitiveSearch].length) [self use:s];
    else [self tell:@"No WireGuard Configuration" message:@"This file doesn't have one. It would contain a line that says [Interface]."];
}

- (NSString *)dropFile:(NSString *)ext { return [OK_NET_DROP_DIR stringByAppendingPathComponent:[self.netID stringByAppendingPathExtension:ext]]; }

- (void)check {
    if (_checking) return;
    _checking = YES;
    _status = nil;
    [NSFileManager.defaultManager removeItemAtPath:[self dropFile:@"result"] error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:OK_NET_DROP_DIR withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
    [NSData.data writeToFile:[self dropFile:@"check"] atomically:YES];
    notify_post(OK_NOTIFY_NET_CHECK);
    [self reloadSpecifiers];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self->_checking) return;
        self->_checking = NO;
        self->_status = @"No Answer";
        [self reloadSpecifiers];
    });
}

- (void)showCheck {
    NSDictionary *r = [NSDictionary dictionaryWithContentsOfFile:[self dropFile:@"result"]];
    if (!_checking || !r) return;
    _checking = NO;
    [NSFileManager.defaultManager removeItemAtPath:[self dropFile:@"result"] error:nil];
    NSString *country = [r[@"country"] length] ? [NSLocale.currentLocale localizedStringForCountryCode:r[@"country"]] ?: r[@"country"] : nil;
    _status = r[@"ip"] ? (country ? [NSString stringWithFormat:@"%@ · %@", r[@"ip"], country] : r[@"ip"]) : @"Not Working";
    [self reloadSpecifiers];
    if (r[@"error"]) [self tell:@"Connection Not Working" message:[NSString stringWithFormat:@"The app has no internet in this container until this works: %@.", r[@"error"]]];
}

@end
