// Shared pieces of the OkasiKit Settings pane.
#pragma once
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

#ifndef OK_VERSION
#define OK_VERSION "1.0"
#endif

// One area of the kit: its row on the root page and the header of its page.
@interface OKSection : NSObject
@property (copy) NSString *title, *subtitle, *symbol, *plist, *blurb;
@property (strong) UIColor *color, *color2;
+ (instancetype)title:(NSString *)t subtitle:(NSString *)s symbol:(NSString *)sym color:(UInt32)c color2:(UInt32)c2 plist:(NSString *)p blurb:(NSString *)b;
@end

UIColor *OKHex(UInt32 rgb);
// Settings-style icon tile: a rounded gradient square with a white SF Symbol.
UIImage *OKTile(NSString *symbol, UIColor *top, UIColor *bottom, CGFloat size);

void OKRespring(void);
// This iPhone's IPv4 address on an interface ("en0" is Wi-Fi, "bridge100" the hotspot), nil without one.
NSString *OKAddress(const char *interface);

// Base for every page: writes settings so the rest of the kit sees them.
@interface OKListController : PSListController
- (void)openSource;
- (void)respring;
@end

@interface OKSectionController : OKListController
@end

@interface OKRootListController : OKListController
@end
