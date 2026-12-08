#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#include <notify.h>
#include <spawn.h>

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
    // cfprefsd writes the plist asynchronously; root daemons read the file, so make sure it lands.
    CFPreferencesAppSynchronize(CFSTR("com.okasi.okasikit"));
    notify_post("com.okasi.okasikit/apply");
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
