// Themes: Anemone-compatible icon themes (SpringBoard).
//
// Reads Anemone/SnowBoard-format themes from /var/jb/Library/Themes and swaps
// app icons on the Home Screen, dock, folders, App Library and app switcher
// for the theme's IconBundles/<bundle id>-large.png. Several themes can be on
// at once; the first one listed that has an icon for an app wins. Changes
// apply live: SpringBoard's icon caches are purged and every icon reloads.
#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKThemes.h"
#import "../../Shared/OKHook.h"

typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } OKIconImageInfo;

@interface SBIcon : NSObject
- (NSString *)applicationBundleID;
- (void)reloadIconImage;
+ (UIImage *)iconImageFromUnmaskedImage:(UIImage *)image info:(OKIconImageInfo)info;
@end
@interface SBHIconImageCache : NSObject
- (void)purgeAllCachedImages;
@end

static os_log_t tLog;
static NSDictionary<NSString *, NSArray *> *tIndex;   // bundle id -> @[path, @(mask)]
static NSArray *tActive;                              // enabled theme names, in priority order
static NSCache *tImages;
static NSHashTable *tCaches;
static NSDate *tStamp;                                // newest change among the enabled themes' icon folders

// Installing, updating or removing a theme package changes its folder's date.
static NSDate *TStamp(NSArray *enabled) {
    NSDate *newest = [NSDate distantPast];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [enabled arrayByAddingObject:@""]) {
        NSString *path = n.length ? [OKThemePath(n) stringByAppendingPathComponent:@"IconBundles"] : OK_THEMES_DIR;
        NSDate *d = [fm attributesOfItemAtPath:path error:nil].fileModificationDate;
        if (d && [d compare:newest] == NSOrderedDescending) newest = d;
    }
    return newest;
}

static NSArray *TEnabled(void) {
    NSDictionary *p = OKReadPrefs();
    if (!OKBool(p, @"themingEnabled")) return @[];
    return [p[@"themes"] isKindOfClass:NSArray.class] ? p[@"themes"] : @[];
}

static UIImage *TThemed(SBIcon *icon, BOOL *mask) {
    if (!tIndex.count) return nil;
    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)] ? [icon applicationBundleID] : nil;
    NSArray *e = bid ? tIndex[bid] : nil;
    if (!e) return nil;
    if (mask) *mask = [e[1] boolValue];
    UIImage *img = [tImages objectForKey:e[0]];
    if (!img) {
        img = [UIImage imageWithContentsOfFile:e[0]];
        if (img) [tImages setObject:img forKey:e[0]];
    }
    return img;
}

// Draw the theme's icon at the size SpringBoard asked for.
static UIImage *TRender(UIImage *src, OKIconImageInfo info) {
    CGSize size = info.size.width > 0 ? info.size : CGSizeMake(60, 60);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = info.scale > 0 ? info.scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [src drawInRect:(CGRect){ CGPointZero, size }];
    }];
}

static UIImage *TMasked(SBIcon *icon, UIImage *src, BOOL mask, OKIconImageInfo info) {
    UIImage *img = TRender(src, info);
    if (!mask) return img;
    Class cls = [icon class];
    if ([cls respondsToSelector:@selector(iconImageFromUnmaskedImage:info:)])
        return [cls iconImageFromUnmaskedImage:img info:info] ?: img;
    return img;
}

%group Themes
%hook SBLeafIcon
- (UIImage *)generateIconImageWithInfo:(OKIconImageInfo)info {
    BOOL mask = YES;
    UIImage *t = TThemed((SBIcon *)self, &mask);
    return t ? TMasked((SBIcon *)self, t, mask, info) : %orig;
}
- (UIImage *)unmaskedIconImageWithInfo:(OKIconImageInfo)info {
    UIImage *t = TThemed((SBIcon *)self, NULL);
    return t ? TRender(t, info) : %orig;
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

// Rebuild the index and redraw every icon if the enabled themes changed.
static void TApply(BOOL force) {
    NSArray *enabled = TEnabled();
    NSDate *stamp = TStamp(enabled);
    if (!force && [enabled isEqualToArray:tActive ?: @[]] && [stamp isEqualToDate:tStamp]) return;
    tActive = [enabled copy];
    tStamp = stamp;
    tIndex = OKThemeIndex(enabled);
    [tImages removeAllObjects];
    os_log(tLog, "themes %{public}@: %lu icons", enabled, (unsigned long)tIndex.count);

    for (SBHIconImageCache *c in tCaches.allObjects)
        if ([c respondsToSelector:@selector(purgeAllCachedImages)]) [c purgeAllCachedImages];
    Class ctl = NSClassFromString(@"SBIconController");
    id mgr = [ctl respondsToSelector:@selector(sharedInstance)] ? [[(id)ctl valueForKey:@"sharedInstance"] valueForKey:@"iconManager"] : nil;
    id model = [mgr respondsToSelector:@selector(iconModel)] ? [mgr valueForKey:@"iconModel"] : nil;
    NSSet *leaves = [model respondsToSelector:@selector(leafIcons)] ? [model valueForKey:@"leafIcons"] : nil;
    for (SBIcon *icon in leaves)
        if ([icon respondsToSelector:@selector(reloadIconImage)]) [icon reloadIconImage];
}

void OKThemesInit(NSMutableDictionary *features) {
    tLog = os_log_create("com.okasi.okasikit", "themes");
    if (!OKHasMethod(tLog, @"SBLeafIcon", @selector(generateIconImageWithInfo:), NO, NULL)
        || !OKHasMethod(tLog, @"SBLeafIcon", @selector(unmaskedIconImageWithInfo:), NO, NULL)
        || !OKHasMethod(tLog, @"SBIcon", @selector(applicationBundleID), NO, "@")) return;
    tImages = [NSCache new];
    tImages.countLimit = 400;
    tCaches = [NSHashTable weakObjectsHashTable];
    %init(Themes);
    features[@"themes"] = @YES;
    tActive = TEnabled();
    tStamp = TStamp(tActive);
    tIndex = OKThemeIndex(tActive);
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { TApply(NO); });
    // A theme package was installed or removed: re-read the files.
    notify_register_dispatch("com.okasi.okasikit/themes-changed", &token, dispatch_get_main_queue(), ^(int t) { TApply(YES); });
}
