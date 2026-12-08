#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#include <notify.h>
#include <spawn.h>
#import "../Shared/OKPrefs.h"

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleID;
@end

@interface OKRootListController : PSListController
@end

@implementation OKRootListController

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    CFPreferencesAppSynchronize((__bridge CFStringRef)OK_DOMAIN);
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length) OKWriteSetting(key, value);
    notify_post(OK_NOTIFY_APPLY);
}

- (void)openMuffinStore {
    [[NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace] openApplicationWithBundleID:@"com.okasi.okasikit.muffinstore"];
}

- (void)openSource {
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://github.com/okasi/repo"] options:@{} completionHandler:nil];
}

- (void)respring {
    pid_t pid;
    const char *args[] = { "sbreload", NULL };
    posix_spawn(&pid, "/var/jb/usr/bin/sbreload", NULL, NULL, (char *const *)args, NULL);
}

@end
