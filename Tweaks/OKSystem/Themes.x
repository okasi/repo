// Themes: Anemone-compatible icon themes (SpringBoard).
//
// Reads Anemone/SnowBoard-format themes from /var/jb/Library/Themes:
//  - IconBundles/<bundle id>-large.png replaces that app's icon on the Home
//    Screen, dock, folders, App Library and app switcher;
//  - Bundles/com.apple.mobileicons.framework/AppIconMask gives every icon,
//    themed or not, the theme's shape (the system shape otherwise);
//  - the Calendar icon is drawn on the theme's background with its
//    CalendarIconDaySettings / CalendarIconDateSettings colours;
//  - the Clock icon gets the theme's ClockIconBackgroundSquare face and hands
//    coloured like the theme's ClockIcon*Hand images.
//  - a theme with OKClassic in its Info.plist (the iOS 6 one, see
//    Tools/ios6) gives other apps' icons iOS 6's shape, gloss and
//    shadow, and Calendar and Clock look as they did there (Clock's hands move).
// One theme is on at a time (the first listed, for older settings). Changes apply
// live: SpringBoard's icon caches are purged and every icon reloads.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <os/log.h>
#include <notify.h>
#include <sys/sysctl.h>
#import <objc/message.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKThemes.h"
#import "../../Shared/OKDarkIcon.h"
#import "../../Shared/OKClockFace.h"
#import "../../Shared/OKClassicClock.h"
#import "../../Shared/OKHook.h"

typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } OKIconImageInfo;

@interface SBIcon : NSObject
- (NSString *)applicationBundleID;
- (void)reloadIconImage;
- (UIImage *)unmaskedIconImageWithInfo:(OKIconImageInfo)info;
+ (UIImage *)iconImageFromUnmaskedImage:(UIImage *)image info:(OKIconImageInfo)info;
@end
@interface SBHIconImageCache : NSObject
- (void)purgeAllCachedImages;
@end
@interface SBIconImageView : UIView
- (void)clearCachedImages;
- (void)updateImageAnimated:(BOOL)animated;
@end

static os_log_t tLog;
static NSDictionary<NSString *, NSArray *> *tIndex;   // bundle id -> @[path, @(mask)]
static NSArray *tActive;                              // the enabled theme (a one-element array)
static NSCache *tImages;
static NSHashTable *tCaches;
static NSHashTable *tImageViews;
static NSHashTable *tFolderCaches;                    // folder mini-grid caches                      // icon image views, redrawn on a theme change
static NSDate *tStamp;                                // newest change among the enabled themes' folders
static UIImage *tMask;                                // the theme's icon shape, if it has one
static UIImage *tClockFace;                           // ClockIconBackgroundSquare
static UIColor *tHandColor, *tSecondsColor;           // from the theme's clock hand images
static NSDictionary *tCalDay, *tCalDate;              // Calendar text settings
static BOOL tDark;                                    // a dark theme: darken the icons it lacks
static BOOL tClassic;                                 // OKClassic
static UIImage *tClassicFace;                         // iOS 6's Clock without its hands, when ours can move
static BOOL tClockTimer;                              // iOS's Clock icon timer can be followed
static UIImage *tGloss, *tShadow;                     // what it lays over and under an icon
static BOOL tExtrasPending;                           // load them on first use (UIImage needs UIScreen)

#pragma mark - Theme files

// Installing, updating or removing a theme package changes its folder's date.
static NSDate *TStamp(NSArray *enabled) {
    NSDate *newest = [NSDate distantPast];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [enabled arrayByAddingObject:@""]) {
        for (NSString *sub in n.length ? @[ @"IconBundles", @"Bundles" ] : @[ @"" ]) {
            NSString *path = n.length ? [OKThemePath(n) stringByAppendingPathComponent:sub] : OK_THEMES_DIR;
            NSDate *d = [fm attributesOfItemAtPath:path error:nil].fileModificationDate;
            if (d && [d compare:newest] == NSOrderedDescending) newest = d;
        }
    }
    return newest;
}

static NSArray *TEnabled(void) { return OKEnabledThemes(OKReadPrefs()); }

static UIImage *TLoad(NSString *path) {
    if (!path) return nil;
    UIImage *img = [tImages objectForKey:path];
    if (!img) {
        img = [UIImage imageWithContentsOfFile:path];
        if (img) [tImages setObject:img forKey:path];
    }
    return img;
}

static UIImage *TThemed(SBIcon *icon, BOOL *mask) {
    if (!tIndex.count) return nil;
    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)] ? [icon applicationBundleID] : nil;
    NSArray *e = bid ? tIndex[bid] : nil;
    if (!e) return nil;
    if (mask) *mask = [e[1] boolValue];
    return TLoad(e[0]);
}

// Average colour of an image's visible pixels (for clock hands).
static UIColor *TAverageColor(UIImage *img) {
    if (!img.CGImage) return nil;
    enum { N = 24 };
    uint8_t px[N * N * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), img.CGImage);
    CGContextRelease(ctx);
    double r = 0, g = 0, b = 0, a = 0;
    for (int i = 0; i < N * N; i++) { r += px[i * 4]; g += px[i * 4 + 1]; b += px[i * 4 + 2]; a += px[i * 4 + 3]; }
    if (a < 1) return nil;
    return [UIColor colorWithRed:MIN(1, r / a) green:MIN(1, g / a) blue:MIN(1, b / a) alpha:1];
}

static UIColor *THex(id v, UIColor *fallback) {
    if (![v isKindOfClass:NSString.class]) return fallback;
    NSString *s = [v stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]];
    if (s.length != 6 && s.length != 8) return fallback;
    unsigned long long x = 0;
    if (![[NSScanner scannerWithString:s] scanHexLongLong:&x]) return fallback;
    if (s.length == 8) return [UIColor colorWithRed:((x >> 24) & 255) / 255.0 green:((x >> 16) & 255) / 255.0 blue:((x >> 8) & 255) / 255.0 alpha:(x & 255) / 255.0];
    return [UIColor colorWithRed:((x >> 16) & 255) / 255.0 green:((x >> 8) & 255) / 255.0 blue:(x & 255) / 255.0 alpha:1];
}

// The iOS 27 face from OKClockFace.h, rendered large enough to scale down
// sharply to any icon size. Core Graphics only: this runs before UIKit is up.
static UIImage *TCodeClockFace(void) {
    const size_t W = 540;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, W, W, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextTranslateCTM(ctx, 0, W);
    CGContextScaleCTM(ctx, 1, -1);
    OKDrawClockFace(ctx, CGSizeMake(W, W));
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!img) return nil;
    UIImage *u = [UIImage imageWithCGImage:img scale:3 orientation:UIImageOrientationUp];
    CGImageRelease(img);
    return u;
}

// Everything besides app icons, from the first enabled theme that has it.
static void TLoadExtras(NSArray *enabled) {
    // Runs while SpringBoard loads, before UIScreen exists: ask the kernel instead.
    char model[64] = {0};
    size_t len = sizeof(model) - 1;
    sysctlbyname("hw.machine", model, &len, NULL, 0);
    BOOL pad = strncmp(model, "iPad", 4) == 0;
    CGFloat scale = 3;   // masks are drawn scaled, so the sharpest one is fine
    tMask = TLoad(OKThemeBundleFile(enabled, @"com.apple.mobileicons.framework", @"AppIconMask", scale, pad));
    tClassic = tMask && enabled.count && OKThemeIsClassic(enabled[0]);
    tGloss = tClassic ? TLoad(OKThemeBundleFile(enabled, @"com.apple.mobileicons.framework", @"AppIconOverlay", scale, pad)) : nil;
    tShadow = tClassic ? TLoad(OKThemeBundleFile(enabled, @"com.apple.mobileicons.framework", @"AppIconShadow", scale, pad)) : nil;
    NSArray *clock = tClassic && tClockTimer ? tIndex[@"com.apple.mobiletimer"] : nil;
    CGImageRef bare = clock ? OKClassicClockFace(TLoad(clock[0]).CGImage) : NULL;
    tClassicFace = bare ? [UIImage imageWithCGImage:bare scale:2 orientation:UIImageOrientationUp] : nil;
    CGImageRelease(bare);
    NSString *face = nil;
    for (NSString *t in enabled) {
        NSString *p = [OKThemePath(t) stringByAppendingPathComponent:@"IconBundles/ClockIconBackgroundSquare-large.png"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) { face = p; break; }
    }
    tClockFace = TLoad(face ?: OKThemeBundleFile(enabled, @"com.apple.springboard", @"ClockIconBackgroundSquare-large", 1, pad));
    // Solid Glass's face artwork has a stray highlight over the 1–2 o'clock
    // ticks and blurs when scaled; draw the same face in code instead.
    for (NSString *t in enabled) {
        if (![OKThemeInfo(t)[@"PackageName"] hasPrefix:@"Solid Glass"]) continue;
        if (tClockFace) tClockFace = TCodeClockFace();
        break;
    }
    tHandColor = TAverageColor(TLoad(OKThemeBundleFile(enabled, @"com.apple.mobiletimer", @"ClockIconMinuteHand", 3, pad)))
              ?: TAverageColor(TLoad(OKThemeBundleFile(enabled, @"com.apple.mobiletimer", @"ClockIconHourHand", 3, pad)));
    tSecondsColor = TAverageColor(TLoad(OKThemeBundleFile(enabled, @"com.apple.mobiletimer", @"ClockIconSecondHand", 3, pad)));
    tCalDay = tCalDate = nil;
    for (NSString *t in enabled) {
        NSDictionary *info = OKThemeInfo(t);
        if (!tCalDay && [info[@"CalendarIconDaySettings"] isKindOfClass:NSDictionary.class]) tCalDay = info[@"CalendarIconDaySettings"];
        if (!tCalDate && [info[@"CalendarIconDateSettings"] isKindOfClass:NSDictionary.class]) tCalDate = info[@"CalendarIconDateSettings"];
    }
}

// Called from the hooks: icons are drawn only once UIKit is up.
static void TEnsureExtras(void) {
    if (!tExtrasPending) return;
    tExtrasPending = NO;
    TLoadExtras(tActive);
}

#pragma mark - Drawing

static UIGraphicsImageRenderer *TRenderer(OKIconImageInfo info, CGSize *outSize) {
    CGSize size = info.size.width > 0 ? info.size : CGSizeMake(60, 60);
    if (outSize) *outSize = size;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = info.scale > 0 ? info.scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    return [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
}

// Draw an image at the size SpringBoard asked for.
static UIImage *TRender(UIImage *src, OKIconImageInfo info) {
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) { [src drawInRect:(CGRect){ CGPointZero, size }]; }];
}

// Cut an unmasked icon to the theme's shape, or the system's if it has none.
static UIImage *TShape(Class iconClass, UIImage *unmasked, OKIconImageInfo info) {
    if (tMask) {
        CGSize size;
        UIGraphicsImageRenderer *r = TRenderer(info, &size);
        UIImage *mask = tMask;
        return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGRect rect = { CGPointZero, size };
            [unmasked drawInRect:rect];
            [mask drawInRect:rect blendMode:kCGBlendModeDestinationIn alpha:1];
        }];
    }
    if ([iconClass respondsToSelector:@selector(iconImageFromUnmaskedImage:info:)])
        return [iconClass iconImageFromUnmaskedImage:unmasked info:info] ?: unmasked;
    return unmasked;
}

#pragma mark iOS 6

// iOS 6's icons: 57 points of a 60 point square, above their shadow.
static CGRect TClassicBody(CGSize size) { CGFloat k = size.width / 60; return CGRectMake(1.5 * k, 0.5 * k, 57 * k, 57 * k); }

// iOS 6 put its gloss on every icon whose app didn't say it had its own.
static BOOL TWantsGloss(SBIcon *icon) {
    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)] ? [icon applicationBundleID] : nil;
    if (!bid.length) return YES;
    NSString *key = [@"gloss/" stringByAppendingString:bid];
    NSNumber *hit = [tImages objectForKey:key];
    if (hit) return hit.boolValue;
    Class proxy = NSClassFromString(@"LSApplicationProxy");
    id app = [proxy respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxy performSelector:@selector(applicationProxyForIdentifier:) withObject:bid] : nil;
    NSURL *url = [app respondsToSelector:@selector(bundleURL)] ? [app performSelector:@selector(bundleURL)] : nil;
    NSDictionary *info = [url isKindOfClass:NSURL.class] ? [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"] error:nil] : nil;
    NSDictionary *icons = info[@"CFBundleIcons"];
    NSDictionary *main = [icons isKindOfClass:NSDictionary.class] ? icons[@"CFBundlePrimaryIcon"] : nil;
    id own = info[@"UIPrerenderedIcon"] ?: [main isKindOfClass:NSDictionary.class] ? main[@"UIPrerenderedIcon"] : nil;
    BOOL gloss = !([own respondsToSelector:@selector(boolValue)] && [own boolValue]);
    [tImages setObject:@(gloss) forKey:key];
    return gloss;
}

// Another app's icon the way iOS 6 showed it.
static UIImage *TClassicIcon(UIImage *square, BOOL gloss, OKIconImageInfo info) {
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    UIImage *mask = tMask, *over = gloss ? tGloss : nil, *shadow = tShadow;
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGRect all = { CGPointZero, size };
        [square drawInRect:TClassicBody(size)];
        [over drawInRect:all];
        [mask drawInRect:all blendMode:kCGBlendModeDestinationIn alpha:1];
        [shadow drawInRect:all blendMode:kCGBlendModeDestinationOver alpha:1];
    }];
}

// The same without shape and shadow, for where iOS cuts the icon itself (an app opening).
static UIImage *TClassicSquare(UIImage *square, OKIconImageInfo info) {
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    UIImage *over = tGloss;
    CGRect b = TClassicBody(size);
    CGFloat k = size.width / b.size.width;
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [square drawInRect:(CGRect){ CGPointZero, size }];
        [over drawInRect:CGRectMake(-b.origin.x * k, -b.origin.y * k, size.width * k, size.height * k)];
    }];
}

// Calendar, with the sizes and places from iOS 6.1.3's SpringBoard. It drew on 59 points,
// which lie in the middle of our 60, and rounded widths up.
static UIImage *TClassicCalendar(UIImage *bg, OKIconImageInfo info) {
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    CGFloat k = size.width / 60;
    UIFont *(^bold)(CGFloat) = ^(CGFloat pt) { return [UIFont fontWithName:@"HelveticaNeue-Bold" size:pt] ?: [UIFont boldSystemFontOfSize:pt]; };
    CGFloat (^width)(NSString *, CGFloat) = ^(NSString *s, CGFloat pt) { return (CGFloat)ceil([s sizeWithAttributes:@{ NSFontAttributeName: bold(pt) }].width); };
    NSDate *now = [NSDate date];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"d";
    NSString *date = [f stringFromDate:now];
    CGFloat dw = width(date, 39);
    if ([date hasPrefix:@"1"]) dw += 2;
    if ([date hasSuffix:@"1"]) dw -= 5;
    CGFloat widest = 0;
    for (NSString *d in f.standaloneWeekdaySymbols) widest = MAX(widest, width(d, 9));
    f.dateFormat = widest + 4 > 59 ? @"ccc" : @"cccc";
    NSString *day = [f stringFromDate:now];
    CGFloat dayX = ceil((59 - width(day, 9)) / 2) + 0.5, dateX = ceil((59 - dw) / 2) + 0.5;
    NSShadow *shadow = [NSShadow new];
    shadow.shadowOffset = CGSizeMake(0, k);
    shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.2];
    UIFont *dayFont = bold(9 * k), *dateFont = bold(39 * k);
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [bg drawInRect:(CGRect){ CGPointZero, size }];
        [date drawAtPoint:CGPointMake(dateX * k, 50 * k - dateFont.ascender) withAttributes:@{ NSFontAttributeName: dateFont, NSForegroundColorAttributeName: [UIColor colorWithWhite:0.2 alpha:1] }];
        [day drawAtPoint:CGPointMake(dayX * k, 12 * k - dayFont.ascender) withAttributes:@{ NSFontAttributeName: dayFont, NSForegroundColorAttributeName: UIColor.whiteColor, NSShadowAttributeName: shadow }];
    }];
}

// iOS 6's Clock icon was a picture. Here its hands move, once a second: iOS's own are
// hidden, and ours are turned by the same timer (which only runs while the icon shows).
static const void *const kClassicHands = &kClassicHands;

static void TTurnHands(UIView *view) {
    NSArray<CALayer *> *hands = objc_getAssociatedObject(view, kClassicHands);
    if (!hands) return;
    time_t now = time(NULL);
    struct tm t;
    localtime_r(&now, &t);
    NSNumber *shown = @(now);
    if ([[hands[0] valueForKey:@"okShown"] isEqual:shown]) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [hands[0] setValue:shown forKey:@"okShown"];
    for (OKClassicClockPart p = OKClassicHour; p <= OKClassicSecond; p++)
        if (p != OKClassicHub) hands[p].affineTransform = CGAffineTransformMakeRotation(OKClassicClockAngle(p, t.tm_hour, t.tm_min, t.tm_sec));
    [CATransaction commit];
}

static NSArray<CALayer *> *TMakeHands(void) {
    NSMutableArray *hands = [NSMutableArray array];
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    for (OKClassicClockPart p = OKClassicHour; p <= OKClassicSecond; p++) {
        CGRect r = CGRectApplyAffineTransform(OKClassicClockBounds(p), CGAffineTransformMakeScale(.5, .5));   // 120 pixels are 60 points
        UIImage *i = [[[UIGraphicsImageRenderer alloc] initWithSize:r.size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGContextTranslateCTM(c.CGContext, -r.origin.x, -r.origin.y);
            CGContextScaleCTM(c.CGContext, .5, .5);
            OKClassicClockDraw(c.CGContext, p);
        }];
        CALayer *l = [CALayer layer];
        l.contents = (__bridge id)i.CGImage;
        l.contentsScale = i.scale;
        l.bounds = (CGRect){ CGPointZero, r.size };
        l.anchorPoint = CGPointMake(-r.origin.x / r.size.width, -r.origin.y / r.size.height);
        [hands addObject:l];
    }
    return hands;
}

static void TClockHands(UIView *view) {
    static const char *const names[] = { "_seconds", "_minutes", "_hours", "_hourMinuteDot", "_secondDot" };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CALayer *under = nil;
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        Ivar v = class_getInstanceVariable(object_getClass(view), names[i]);
        if (!v || ivar_getTypeEncoding(v)[0] != '@') continue;
        CALayer *l = object_getIvar(view, v);
        if (![l isKindOfClass:CALayer.class]) continue;
        if (l.hidden != tClassic) l.hidden = tClassic;
        under = l.superlayer ?: under;
    }
    NSArray<CALayer *> *hands = objc_getAssociatedObject(view, kClassicHands);
    CGFloat k = view.bounds.size.width / 60;
    if (tClassicFace && under && k > 0) {
        if (!hands) {
            hands = TMakeHands();
            objc_setAssociatedObject(view, kClassicHands, hands, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (CALayer *l in hands) {
            if (l.superlayer != under) [under addSublayer:l];
            l.position = [under convertPoint:CGPointMake(OK_CC_X / 2 * k, OK_CC_Y / 2 * k) fromLayer:view.layer];
        }
        TTurnHands(view);
    } else if (hands) {
        for (CALayer *l in hands) [l removeFromSuperlayer];
        objc_setAssociatedObject(view, kClassicHands, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction commit];
}

#pragma mark Calendar and Clock

// The Calendar icon: the theme's background with today's weekday and date.
static UIImage *TCalendar(UIImage *bg, OKIconImageInfo info) {
    if (tClassic) return TClassicCalendar(bg, info);
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    CGFloat k = size.height / 60.0;
    NSDate *now = [NSDate date];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"EEE";
    NSString *day = [f stringFromDate:now].uppercaseString;
    f.dateFormat = @"d";
    NSString *date = [f stringFromDate:now];
    CGFloat daySize = ([tCalDay[@"FontSize"] respondsToSelector:@selector(doubleValue)] ? [tCalDay[@"FontSize"] doubleValue] + 2 : 10) * k;
    CGFloat dateSize = ([tCalDate[@"FontSize"] respondsToSelector:@selector(doubleValue)] ? [tCalDate[@"FontSize"] doubleValue] : 34) * k;
    NSDictionary *dayAttrs = @{ NSFontAttributeName: [UIFont systemFontOfSize:daySize weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: THex(tCalDay[@"TextColor"], UIColor.systemRedColor) };
    NSDictionary *dateAttrs = @{ NSFontAttributeName: [UIFont systemFontOfSize:dateSize weight:UIFontWeightLight],
                                 NSForegroundColorAttributeName: THex(tCalDate[@"TextColor"], UIColor.blackColor) };
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [bg drawInRect:(CGRect){ CGPointZero, size }];
        CGSize ds = [day sizeWithAttributes:dayAttrs];
        [day drawAtPoint:CGPointMake((size.width - ds.width) / 2, 11.5 * k - ds.height / 2) withAttributes:dayAttrs];
        CGSize ns = [date sizeWithAttributes:dateAttrs];
        [date drawAtPoint:CGPointMake((size.width - ns.width) / 2, 35.5 * k - ns.height / 2) withAttributes:dateAttrs];
    }];
}

// Recolour an image, keeping its shape (clock hands go on layers as CGImages,
// so UIKit's tint metadata wouldn't survive).
static UIImage *TTint(UIImage *img, UIColor *color) {
    if (!img || !color || img.size.width <= 0) return img;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = img.scale;
    fmt.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:img.size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGRect r = { CGPointZero, img.size };
        [img drawInRect:r];
        [color setFill];
        UIRectFillUsingBlendMode(r, kCGBlendModeSourceIn);
    }];
}

// The Clock icon's still image (App Library, folders, app switcher, opening
// and closing apps): the theme's face with hands at the current time, drawn
// like the live icon's.
static UIImage *TClockStill(OKIconImageInfo info) {
    CGSize size;
    UIGraphicsImageRenderer *r = TRenderer(info, &size);
    UIColor *avg = TAverageColor(tClockFace);
    CGFloat lum = 1;
    if (avg) { CGFloat rr, gg, bb, aa; [avg getRed:&rr green:&gg blue:&bb alpha:&aa]; lum = 0.299 * rr + 0.587 * gg + 0.114 * bb; }
    UIColor *hands = tHandColor ?: (lum > 0.5 ? UIColor.blackColor : UIColor.whiteColor);
    UIColor *secs = tSecondsColor ?: [UIColor colorWithRed:1 green:0.58 blue:0 alpha:1];
    NSDateComponents *c = [[NSCalendar currentCalendar] components:NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:[NSDate date]];
    double minute = c.minute + c.second / 60.0, hour = (c.hour % 12) + minute / 60.0;
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGFloat w = size.width, k = w / 60.0;
        CGPoint m = CGPointMake(w / 2, size.height / 2);
        [tClockFace drawInRect:(CGRect){ CGPointZero, size }];
        void (^hand)(double, CGFloat, CGFloat, CGFloat, UIColor *) = ^(double turns, CGFloat len, CGFloat tail, CGFloat width, UIColor *col) {
            double a = turns * 2 * M_PI;
            UIBezierPath *p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(m.x - sin(a) * tail, m.y + cos(a) * tail)];
            [p addLineToPoint:CGPointMake(m.x + sin(a) * len, m.y - cos(a) * len)];
            p.lineWidth = width;
            p.lineCapStyle = kCGLineCapRound;
            [col setStroke];
            [p stroke];
        };
        hand(hour / 12, 13.5 * k, 0, 2.6 * k, hands);
        hand(minute / 60, 21 * k, 0, 2.6 * k, hands);
        [hands setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(m.x - 2 * k, m.y - 2 * k, 4 * k, 4 * k)] fill];
        hand(c.second / 60.0, 23 * k, 5 * k, 0.9 * k, secs);
        [secs setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(m.x - 1.3 * k, m.y - 1.3 * k, 2.6 * k, 2.6 * k)] fill];
    }];
}

static BOOL TIsClock(SBIcon *icon) {
    return tClockFace && [icon respondsToSelector:@selector(applicationBundleID)] && [[icon applicationBundleID] isEqualToString:@"com.apple.mobiletimer"];
}

// Light-background icons a dark theme ships (Gmail and the other Google apps,
// Office, …) get a dark version in the theme's style. Other theme icons, and
// apps the theme doesn't cover, are left as they are. Cached; nil to keep.
static UIImage *TDarkened(SBIcon *icon, UIImage *orig) {
    if (!tDark || !orig) return nil;
    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)] ? [icon applicationBundleID] : nil;
    if (!bid.length && [icon respondsToSelector:@selector(leafIdentifier)]) bid = [(id)icon valueForKey:@"leafIdentifier"];   // web clips
    if (!bid.length) return nil;
    NSString *key = [NSString stringWithFormat:@"dark/%@/%p/%.0fx%.0f@%.0f", bid, orig.CGImage, orig.size.width, orig.size.height, orig.scale];
    id hit = [tImages objectForKey:key];
    if (hit) return hit == NSNull.null ? nil : hit;
    UIImage *d = OKDarkIcon(orig, OK_DARK_MIN_BACKGROUND);
    [tImages setObject:d ?: (id)NSNull.null forKey:key];
    return d;
}

static UIImage *TCalendarBackground(void) {
    NSArray *e = tIndex[@"com.apple.mobilecal"];
    return e ? TLoad(e[0]) : nil;
}

static __thread BOOL tPlain;   // our own call for an app's icon: without the gloss

// An app the theme has no icon for, in the theme's shape.
static UIImage *TOther(SBIcon *icon, OKIconImageInfo info) {
    BOOL was = tPlain;
    tPlain = YES;
    UIImage *u = [icon unmaskedIconImageWithInfo:info];
    tPlain = was;
    if (!u) return nil;
    return tClassic ? TClassicIcon(u, TWantsGloss(icon), info) : TShape(object_getClass(icon), u, info);
}

#pragma mark - Hooks

%group Themes
%hook SBLeafIcon
- (UIImage *)generateIconImageWithInfo:(OKIconImageInfo)info {
    TEnsureExtras();
    if (TIsClock((SBIcon *)self)) return TShape(object_getClass(self), TClockStill(info), info);
    BOOL mask = YES;
    UIImage *t = TThemed((SBIcon *)self, &mask);
    if (t) t = TDarkened((SBIcon *)self, t) ?: t;
    if (t) return mask ? TShape(object_getClass(self), TRender(t, info), info) : TRender(t, info);
    return (tMask ? TOther((SBIcon *)self, info) : nil) ?: %orig;
}
- (UIImage *)unmaskedIconImageWithInfo:(OKIconImageInfo)info {
    TEnsureExtras();
    if (TIsClock((SBIcon *)self)) return TClockStill(info);
    UIImage *t = TThemed((SBIcon *)self, NULL);
    if (t) return TRender(TDarkened((SBIcon *)self, t) ?: t, info);
    UIImage *o = %orig;
    return o && tClassic && !tPlain && TWantsGloss((SBIcon *)self) ? TClassicSquare(o, info) : o;
}
%end

%hook SBIconImageView
- (void)setIcon:(id)icon location:(id)location animated:(BOOL)animated {
    %orig;
    [tImageViews addObject:self];
}
%end

%hook SBFolderIconImageCache
- (id)initWithListLayout:(id)layout {
    id r = %orig;
    if (r) [tFolderCaches addObject:r];
    return r;
}
%end

%hook SBHIconImageCache
- (id)initWithName:(NSString *)name iconImageInfo:(OKIconImageInfo)info {
    id r = %orig;
    if (r) [tCaches addObject:r];
    return r;
}
%end
%end

%group ThemeCalendar
%hook SBHCalendarApplicationIcon
- (UIImage *)generateIconImageWithInfo:(OKIconImageInfo)info {
    TEnsureExtras();
    UIImage *bg = TCalendarBackground();
    if (bg) return tClassic ? TCalendar(bg, info) : TShape(object_getClass(self), TCalendar(bg, info), info);
    return (tMask ? TOther((SBIcon *)self, info) : nil) ?: %orig;
}
- (UIImage *)unmaskedIconImageWithInfo:(OKIconImageInfo)info {
    TEnsureExtras();
    UIImage *bg = TCalendarBackground();
    return bg ? TCalendar(bg, info) : %orig;
}
%end
%end

// The picture a classic theme has for Clock, without its hands when ours are there.
static UIImage *TClassicClock(UIImage *o) {
    NSArray *e = tClassic && o ? tIndex[@"com.apple.mobiletimer"] : nil;
    UIImage *t = e ? tClassicFace ?: TLoad(e[0]) : nil;
    return t ? TRender(t, (OKIconImageInfo){ o.size, o.scale, 0 }) : nil;
}

%group ThemeClockHands
%hook SBHClockApplicationIconImageView
- (void)layoutSubviews {
    %orig;
    TEnsureExtras();
    TClockHands((UIView *)self);
}
%end
%end

%group ThemeClockTimer
%hook SBHClockApplicationIconImageView
- (void)_timerFiredWithComponents:(NSDateComponents *)c flags:(NSUInteger)flags {
    %orig;
    if (tClassicFace) TTurnHands((UIView *)self);
}
%end
%end

%group ThemeClock
%hook SBHClockApplicationIconImageView
- (UIImage *)contentsImage {
    TEnsureExtras();
    UIImage *o = %orig, *c = TClassicClock(o);
    if (c) return c;
    if (!tClockFace || !o) return o;
    OKIconImageInfo info = { o.size, o.scale, o.size.width * 0.225 };
    return TShape(NSClassFromString(@"SBHClockApplicationIcon"), TRender(tClockFace, info), info);
}
- (UIImage *)squareContentsImage {
    TEnsureExtras();
    UIImage *o = %orig, *c = TClassicClock(o);
    if (c) return c;
    if (!tClockFace || !o) return o;
    return TRender(tClockFace, (OKIconImageInfo){ o.size, o.scale, 0 });
}
+ (UIImage *)makeHoursHandImageWithMetrics:(const void *)m {
    TEnsureExtras();
    UIImage *o = %orig;
    return tClockFace && tHandColor ? TTint(o, tHandColor) : o;
}
+ (UIImage *)makeMinutesHandImageWithMetrics:(const void *)m {
    TEnsureExtras();
    UIImage *o = %orig;
    return tClockFace && tHandColor ? TTint(o, tHandColor) : o;
}
+ (UIImage *)makeSecondsHandImageWithMetrics:(const void *)m {
    TEnsureExtras();
    UIImage *o = %orig;
    return tClockFace && tSecondsColor ? TTint(o, tSecondsColor) : o;
}
+ (UIImage *)makeDotImageWithOuterDiameter:(double)outer innerDiameter:(double)inner color:(UIColor *)color isSeconds:(BOOL)secs metrics:(const void *)m {
    TEnsureExtras();
    UIColor *c = tClockFace ? (secs ? tSecondsColor : tHandColor) : nil;
    return %orig(outer, inner, c ?: color, secs, m);
}
%end
%end

// Rebuild the index and redraw every icon if the enabled themes changed.
static void TApply(BOOL force) {
    NSArray *enabled = TEnabled();
    NSDate *stamp = TStamp(enabled);
    if (!force && [enabled isEqualToArray:tActive ?: @[]] && [stamp isEqualToDate:tStamp]) return;
    tActive = [enabled copy];
    tStamp = stamp;
    [tImages removeAllObjects];
    tIndex = OKThemeIndex(enabled);
    tDark = enabled.count && OKThemeIsDark(enabled[0], OKThemeInfo(enabled[0]));
    tExtrasPending = NO;
    TLoadExtras(enabled);
    os_log(tLog, "themes %{public}@: %lu icons, mask %d", enabled, (unsigned long)tIndex.count, tMask != nil);

    for (SBHIconImageCache *c in tCaches.allObjects)
        if ([c respondsToSelector:@selector(purgeAllCachedImages)]) [c purgeAllCachedImages];
    Class ctl = NSClassFromString(@"SBIconController");
    id mgr = [ctl respondsToSelector:@selector(sharedInstance)] ? [[(id)ctl valueForKey:@"sharedInstance"] valueForKey:@"iconManager"] : nil;
    id model = [mgr respondsToSelector:@selector(iconModel)] ? [mgr valueForKey:@"iconModel"] : nil;
    NSSet *leaves = [model respondsToSelector:@selector(leafIcons)] ? [model valueForKey:@"leafIcons"] : nil;
    for (SBIcon *icon in leaves)
        if ([icon respondsToSelector:@selector(reloadIconImage)]) [icon reloadIconImage];
    // Folder icons draw their mini grids from a cache of their own.
    id root = [model respondsToSelector:@selector(rootFolder)] ? [model valueForKey:@"rootFolder"] : nil;
    NSArray *all = [root respondsToSelector:@selector(allIcons)] ? [[root valueForKey:@"allIcons"] allObjects] : nil;
    SEL upd = @selector(folderIcon:containedIconImageDidUpdate:);
    for (id fi in all) {
        if (![fi isKindOfClass:NSClassFromString(@"SBFolderIcon")]) continue;
        id folder = [fi respondsToSelector:@selector(folder)] ? [fi valueForKey:@"folder"] : nil;
        id inner = [folder respondsToSelector:@selector(icons)] ? [folder valueForKey:@"icons"] : nil;
        for (id fc in tFolderCaches.allObjects) {
            if (![fc respondsToSelector:upd]) continue;
            for (id icon in inner) ((void (*)(id, SEL, id, id))objc_msgSend)(fc, upd, fi, icon);
        }
    }
    SEL didUpdate = @selector(iconImageCache:didUpdateImageForIcon:);
    for (id fc in tFolderCaches.allObjects) {
        if (![fc respondsToSelector:didUpdate]) continue;
        for (id icon in leaves) ((void (*)(id, SEL, id, id))objc_msgSend)(fc, didUpdate, nil, icon);
    }
    // Icon views keep the image they were given; have each fetch the new one.
    Class clock = NSClassFromString(@"SBHClockApplicationIconImageView");
    for (SBIconImageView *v in tImageViews.allObjects) {
        if (clock && [v isKindOfClass:clock]) TClockHands(v);
        if ([v respondsToSelector:@selector(clearCachedImages)]) [v clearCachedImages];
        if ([v respondsToSelector:@selector(iconViewFolderIconImageCacheDidChange)]) [v performSelector:@selector(iconViewFolderIconImageCacheDidChange)];
        if ([v respondsToSelector:@selector(updateImageAnimated:)]) [v updateImageAnimated:NO];
    }
}

void OKThemesInit(NSMutableDictionary *features) {
    tLog = os_log_create("com.okasi.okasikit", "themes");
    if (!OKHasMethod(tLog, @"SBLeafIcon", @selector(generateIconImageWithInfo:), NO, NULL)
        || !OKHasMethod(tLog, @"SBLeafIcon", @selector(unmaskedIconImageWithInfo:), NO, NULL)
        || !OKHasMethod(tLog, @"SBIcon", @selector(applicationBundleID), NO, "@")) return;
    tImages = [NSCache new];
    tImages.countLimit = 400;
    tCaches = [NSHashTable weakObjectsHashTable];
    tImageViews = [NSHashTable weakObjectsHashTable];
    tFolderCaches = [NSHashTable weakObjectsHashTable];
    tActive = TEnabled();
    tStamp = TStamp(tActive);
    tIndex = OKThemeIndex(tActive);
    tDark = tActive.count && OKThemeIsDark(tActive[0], OKThemeInfo(tActive[0]));
    tExtrasPending = YES;
    %init(Themes);
    if (OKHasMethod(tLog, @"SBHCalendarApplicationIcon", @selector(generateIconImageWithInfo:), NO, NULL)
        && OKHasMethod(tLog, @"SBHCalendarApplicationIcon", @selector(unmaskedIconImageWithInfo:), NO, NULL))
        %init(ThemeCalendar);
    if (OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(contentsImage), NO, "@")
        && OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(squareContentsImage), NO, "@")
        && OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(makeHoursHandImageWithMetrics:), YES, NULL)
        && OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(makeMinutesHandImageWithMetrics:), YES, NULL)
        && OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(makeSecondsHandImageWithMetrics:), YES, NULL)
        && OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(makeDotImageWithOuterDiameter:innerDiameter:color:isSeconds:metrics:), YES, NULL))
        %init(ThemeClock);
    if (OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(layoutSubviews), NO, "v")) {
        %init(ThemeClockHands);
        if (OKHasMethod(tLog, @"SBHClockApplicationIconImageView", @selector(_timerFiredWithComponents:flags:), NO, "v@Q")) {
            %init(ThemeClockTimer);
            tClockTimer = YES;
        }
    }
    features[@"themes"] = @YES;
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { TApply(NO); });
    // A theme package was installed or removed: re-read the files.
    notify_register_dispatch(OK_NOTIFY_THEMES, &token, dispatch_get_main_queue(), ^(int t) { TApply(YES); });
}
