#import "OKUI.h"
#include <notify.h>
#include <spawn.h>
#import "../Shared/OKPrefs.h"
#import "../Shared/OKLogo.h"

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleID;
@end

UIColor *OKHex(UInt32 rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
}

UIImage *OKTile(NSString *symbol, UIColor *top, UIColor *bottom, CGFloat size) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef ctx = rc.CGContext;
        UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:size * 0.2237];
        [tile addClip];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[ (id)top.CGColor, (id)bottom.CGColor ];
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(ctx, g, CGPointZero, CGPointMake(0, size), 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(cs);

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:size * 0.5 weight:UIImageSymbolWeightSemibold];
        UIImage *glyph = [[UIImage systemImageNamed:symbol withConfiguration:cfg] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (!glyph) return;
        CGSize gs = glyph.size;
        CGFloat scale = MIN(1, MIN(size * 0.66 / gs.width, size * 0.66 / gs.height));
        gs = CGSizeMake(gs.width * scale, gs.height * scale);
        [glyph drawInRect:CGRectMake((size - gs.width) / 2, (size - gs.height) / 2, gs.width, gs.height)];
    }];
}

UIImage *OKLogoImage(CGFloat size) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *rc) { OKLogoDraw(rc.CGContext, size, true); }];
}

@implementation OKSection
+ (instancetype)title:(NSString *)t subtitle:(NSString *)s symbol:(NSString *)sym color:(UInt32)c color2:(UInt32)c2 plist:(NSString *)p blurb:(NSString *)b {
    OKSection *x = [self new];
    x.title = t; x.subtitle = s; x.symbol = sym; x.color = OKHex(c); x.color2 = OKHex(c2); x.plist = p; x.blurb = b;
    return x;
}
@end

@implementation OKListController

// Every switch writes through cfprefsd (so this pane shows it) and into the
// settings mirror the tweaks and okctl read, then tells them to apply.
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
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Respring?" message:@"Restarts SpringBoard so tweak changes load." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        pid_t pid;
        const char *args[] = { "sbreload", NULL };
        posix_spawn(&pid, "/var/jb/usr/bin/sbreload", NULL, NULL, (char *const *)args, NULL);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
