// classicHome: iOS 6's Home Screen around the icons: the glass dock and its
// reflections, folders, badges, labels, page dots, and the shading over the wallpaper.
// The icons themselves are the iOS 6 theme's (Themes.x); either works without the other,
// but folders and badges only change beside those icons.
//
// Sizes and places are iOS 6.1.3's SpringBoard's. An icon there is 59 points wide with
// its image one point above its view, here it is 60 wide: the same 57 point body.
//
// iOS's own views stay in place, hidden where one of ours is shown instead, so that
// everything comes back when this is turned off and touches and VoiceOver don't change.
#import <UIKit/UIKit.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#import "../../Shared/OKLook.h"
#import "../../Shared/OKThemes.h"
#import "ClassicBarView.h"

@interface SBIconImageView : UIView
- (UIImage *)contentsImage;
@end
@interface SBFolderIconImageView : SBIconImageView
- (UIView *)backgroundView;
@end
@interface SBIconLabelImageParameters : NSObject
- (NSString *)text;
@end
@interface SBIconLegibilityLabelView : UIView
- (SBIconLabelImageParameters *)imageParameters;
@end
@interface SBIcon : NSObject
- (NSString *)displayName;
@end
@interface SBIconView : UIView
- (NSString *)location;
- (SBIcon *)icon;
- (SBIconImageView *)_iconImageView;
@end
@interface SBIconBadgeView : UIView
- (NSString *)text;
@end
@interface SBDockView : UIView
- (UIView *)backgroundView;
- (UIView *)dockListView;
- (CGRect)dockListViewFrame;
@end
@interface SBIconListPageControl : UIPageControl
@end
@interface SBHomeScreenView : UIView
@end
@interface SBHomeScreenButton : UIButton
@end

static os_log_t hLog;
static BOOL hOn;
static BOOL hIcons;            // iOS 6's icons are in use: only then its folder trays and badges
static NSHashTable *hViews;   // every view that has, or could have, something of ours
static NSCache *hLabels;

static id HValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (id e) { return nil; }
}

// Hides one of iOS's views, and later shows only what was hidden here.
static void HHide(UIView *v, BOOL hide) {
    static const void *kHidden = &kHidden;
    if (![v isKindOfClass:UIView.class]) return;
    BOOL ours = [objc_getAssociatedObject(v, kHidden) boolValue];
    if (hide && !v.hidden) {
        v.hidden = YES;
        objc_setAssociatedObject(v, kHidden, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!hide && ours) {
        v.hidden = NO;
        objc_setAssociatedObject(v, kHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// The image view of ours that a view has under a name; made when wanted, removed when not.
static UIImageView *HPart(UIView *owner, const void *key, BOOL want) {
    UIImageView *v = objc_getAssociatedObject(owner, key);
    if (want && !v) {
        v = [UIImageView new];
        objc_setAssociatedObject(owner, key, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!want && v) {
        [v removeFromSuperview];
        objc_setAssociatedObject(owner, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }
    return v;
}
static void HPlace(UIView *v, UIView *parent, NSInteger index, CGRect frame) {
    if (v.superview != parent || (index >= 0 && [parent.subviews indexOfObjectIdenticalTo:v] != (NSUInteger)index)) {
        if (index >= 0) [parent insertSubview:v atIndex:index]; else [parent addSubview:v];
    }
    if (!CGRectEqualToRect(v.frame, frame)) v.frame = frame;
}

static UIImage *HDraw(CGSize size, void (^draw)(CGContextRef c)) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = NO;
    f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { draw(c.CGContext); }];
}

#pragma mark - Labels

// Up to 86 points under an icon: letters closer together first, then an ellipsis in the middle.
static UIImage *HLabel(NSString *text, BOOL dock, CGFloat max) {
    if (!text.length) return nil;
    NSString *key = [NSString stringWithFormat:@"%d %.0f %@", dock, max, text];
    UIImage *made = [hLabels objectForKey:key];
    if (made) return made;
    NSMutableDictionary *a = [@{ NSFontAttributeName: [UIFont fontWithName:@"HelveticaNeue-Bold" size:11], NSForegroundColorAttributeName: UIColor.whiteColor } mutableCopy];
    NSString *s = text;
    CGFloat w = 0;
    for (int i = 0; i <= 4; i++) {
        a[NSKernAttributeName] = @(-.1 * i);
        if ((w = ceil([s sizeWithAttributes:a].width)) <= max) break;
    }
    for (NSInteger keep = (NSInteger)text.length - 1; w > max && keep > 1; keep--) {
        NSRange head = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, keep - keep / 2)];
        NSRange tail = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(text.length - keep / 2, keep / 2)];
        s = [NSString stringWithFormat:@"%@\u2026%@", [text substringWithRange:head], [text substringWithRange:tail]];
        w = ceil([s sizeWithAttributes:a].width);
    }
    made = HDraw(CGSizeMake(w + 4, 18), ^(CGContextRef c) {
        CGContextSetShadowWithColor(c, CGSizeMake(0, 1), .75, [UIColor colorWithWhite:0 alpha:dock ? .5 : .75].CGColor);
        [s drawAtPoint:CGPointMake(2, 0) withAttributes:a];
    });
    [hLabels setObject:made forKey:key];
    return made;
}

static void HUpdateLabel(SBIconLegibilityLabelView *v) {
    static const void *kText = &kText;
    NSString *text = [[v imageParameters] text];
    BOOL want = hOn && text.length;
    UIImageView *own = HPart(v, kText, want);
    for (UIView *s in v.subviews) if (s != own) HHide(s, want);
    if (!want) return;
    own.image = HLabel(text, NO, v.bounds.size.width > 90 ? v.bounds.size.width : 86);   // the App Library's are wider
    CGSize z = own.image.size;
    // iOS moves a name of two lines up; here every name has one.
    CGFloat y = v.frame.origin.y > 56 && v.frame.origin.y < 61 ? 61 - v.frame.origin.y : 0;
    HPlace(own, v, -1, CGRectMake(round(v.bounds.size.width - z.width) / 2, y, z.width, z.height));
}

#pragma mark - Icons

// The icon upside down, fading: iOS 6 shows about a third of it.
static UIImage *HReflection(UIImage *icon) {
    UIImage *mask = OKLookImage(@"SBDockMask");
    if (!icon || !mask) return nil;
    CGRect r = CGRectMake(0, 0, 60, 60);
    return HDraw(r.size, ^(CGContextRef c) {
        CGContextTranslateCTM(c, 0, 60);
        CGContextScaleCTM(c, 1, -1);
        [icon drawInRect:r];
        [mask drawInRect:r blendMode:kCGBlendModeDestinationIn alpha:1];
    });
}

// A folder has no image of its own to turn over.
static UIImage *HPicture(SBIconImageView *v) {
    if (![v isKindOfClass:%c(SBFolderIconImageView)]) return [v contentsImage];
    UIView *grid = HValue(v, @"_pageGridContainer");
    return HDraw(CGSizeMake(60, 60), ^(CGContextRef c) {
        if (hIcons) [OKLookImage(@"FolderIconBG") drawAtPoint:CGPointMake(.5, -1)];
        else {   // iOS's is a live blur, which can't be drawn: about its color
            [[UIColor colorWithWhite:.75 alpha:.5] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 60, 60) cornerRadius:13.5] fill];
        }
        [grid.layer renderInContext:c];
    });
}

// Under an icon in the dock is only a thin dark edge. iOS 6's image of it has iOS 6's
// corners, which show behind today's rounder icons, so it's made from the icon's shape.
static UIImage *HEdge(UIImage *icon) {
    if (!icon) return nil;
    CGRect r = CGRectMake(0, 0, 60, 60);
    return HDraw(r.size, ^(CGContextRef c) {
        [icon drawInRect:r];
        CGContextSetBlendMode(c, kCGBlendModeSourceIn);
        CGContextSetGrayFillColor(c, 0, .4);
        CGContextFillRect(c, r);
    });
}
// How many points at the bottom of an icon's image are empty: iOS 6's icons are 57 high.
static CGFloat HGap(UIImage *icon) {
    uint8_t a[120] = { 0 };   // the middle column, two pixels a point, top row first
    CGContextRef c = CGBitmapContextCreate(a, 1, 120, 8, 1, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!c) return 0;
    if (icon.CGImage) CGContextDrawImage(c, CGRectMake(-60, 0, 120, 120), icon.CGImage);
    CGContextRelease(c);
    int n = 0;
    while (n < 20 && a[119 - n] < 250) n++;   // not the soft edge some have
    return n < 20 ? n / 2. : 0;
}

static void HUpdateIcon(SBIconView *v) {
    static const void *kShadow = &kShadow, *kReflection = &kReflection, *kName = &kName, *kOf = &kOf;
    SBIconImageView *image = [v _iconImageView];
    UIView *parent = image.superview;
    NSString *at = [v location];
    BOOL dock = [at isEqual:@"SBIconLocationDock"], home = dock || [at hasPrefix:@"SBIconLocationRoot"];
    id label = HValue(v, @"labelView");
    if ([label isKindOfClass:%c(SBIconLegibilityLabelView)]) HUpdateLabel(label);   // its width is only right now
    CGSize size = image.bounds.size;   // widgets are larger, the App Library's small icons smaller
    BOOL want = hOn && home && parent && size.width == 60 && size.height == 60;

    UIImageView *shadow = HPart(v, kShadow, want);
    if (want && !dock) {
        shadow.image = OKLookImage(@"WallpaperIconShadow");
        CGSize z = shadow.image.size;
        HPlace(shadow, parent, 0, CGRectMake(-21.5, -7, z.width, z.height));
    }

    UIImageView *reflection = HPart(v, kReflection, want && dock), *name = HPart(v, kName, want && dock);
    if (!want || !dock) return;
    UIImage *icon = HPicture(image);
    if ([image isKindOfClass:%c(SBFolderIconImageView)] || objc_getAssociatedObject(reflection, kOf) != icon || !reflection.image) {
        objc_setAssociatedObject(reflection, kOf, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        reflection.image = HReflection(icon);
        reflection.tag = lround(HGap(icon) * 2);
        shadow.image = nil;
    }
    if (!shadow.image || shadow.image.size.width != 60) shadow.image = HEdge(icon);   // moved here from a page
    HPlace(shadow, parent, 0, CGRectMake(0, 1, 60, 60));
    HPlace(reflection, parent, 1, CGRectMake(0, 61 - reflection.tag, 60, 60));   // right below the icon
    name.image = HLabel([[v icon] displayName], YES, 86);
    CGSize z = name.image.size;
    HPlace(name, parent, 2, CGRectMake(round(60 - z.width) / 2, 61, z.width, z.height));
}

static void HUpdateFolder(SBFolderIconImageView *v) {
    static const void *kTray = &kTray;
    BOOL want = hOn && hIcons && v.bounds.size.width == 60;
    HHide([v backgroundView], want);
    HHide(HValue(v, @"_solidColorBackgroundView"), want);
    UIImageView *tray = HPart(v, kTray, want);
    if (!want) return;
    tray.image = OKLookImage(@"FolderIconBG");
    HPlace(tray, v, 0, (CGRect){{.5, -1}, tray.image.size});
}

#pragma mark - Badges

static void HUpdateBadge(SBIconBadgeView *v) {
    static const void *kBadge = &kBadge, *kFor = &kFor;
    NSString *text = [v text];
    UIView *own = HValue(v, @"_backgroundView");
    BOOL want = hOn && hIcons && text.length && own;
    HHide(own, want);
    HHide(HValue(v, @"_textView"), want);
    HHide(HValue(v, @"_incomingTextView"), want);
    UIImageView *badge = HPart(v, kBadge, want);
    if (!want) return;
    if (![objc_getAssociatedObject(badge, kFor) isEqual:text]) {
        objc_setAssociatedObject(badge, kFor, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
        UIImage *back = OKLookImage(@"SBBadgeBG");
        if ([text isEqual:@"!"]) badge.image = OKLookImage(@"SBBadgeExclamation");
        else {
            NSDictionary *a = @{ NSFontAttributeName: [UIFont fontWithName:@"HelveticaNeue-Bold" size:17], NSForegroundColorAttributeName: UIColor.whiteColor };
            NSString *s = text;
            for (NSInteger keep = (NSInteger)text.length - 1; keep > 1 && [s sizeWithAttributes:a].width > 46; keep--)
                s = [NSString stringWithFormat:@"%@\u2026%@", [text substringToIndex:keep - keep / 2], [text substringFromIndex:text.length - keep / 2]];
            CGSize t = [s sizeWithAttributes:a];
            CGFloat w = MAX(29, ceil(t.width) + 19), h = back.size.height;
            badge.image = HDraw(CGSizeMake(w, h), ^(CGContextRef c) {
                [[back stretchableImageWithLeftCapWidth:14 topCapHeight:0] drawInRect:CGRectMake(0, 0, w, h)];
                [s drawAtPoint:CGPointMake((w - t.width) / 2, ceil((h - round(t.height)) / 2) - 3.5) withAttributes:a];
            });
        }
    }
    // By the icon's corner, wherever iOS keeps the badge itself.
    CGSize z = badge.image.size;
    CGPoint o = v.superview ? [v convertPoint:CGPointMake(70.5 - z.width, -7) fromView:v.superview] : CGPointZero;
    HPlace(badge, v, -1, (CGRect){{round(o.x * 2) / 2, round(o.y * 2) / 2}, z});
}

#pragma mark - Dock, dots and wallpaper

static void HUpdateDock(SBDockView *v) {
    static const void *kShelf = &kShelf, *kMoved = &kMoved;
    UIView *back = [v backgroundView], *list = [v dockListView];
    CGSize s = v.bounds.size;
    // On an iPhone with a Home button only: on others the dock floats, and the icons are lower.
    BOOL want = hOn && s.width < 500 && s.width > s.height && s.height == 96;
    for (UIView *u in v.subviews) if (u != list && !objc_getAssociatedObject(u, kShelf)) HHide(u, want);
    HHide(back, want);
    UIImageView *shelf = HPart(v, kShelf, want);
    if (want) {
        objc_setAssociatedObject(shelf, kShelf, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImage *i = OKLookImage(@"SBDockBG");
        shelf.image = i;
        HPlace(shelf, v, 0, CGRectMake(0, s.height - i.size.height, s.width, i.size.height));
        shelf.alpha = back.alpha;
    }
    // Room for the names: iOS puts the icons 3 points lower than they were.
    BOOL moved = [objc_getAssociatedObject(list, kMoved) boolValue];
    if (!want && !moved) return;
    CGRect r = [v dockListViewFrame];
    if (want) r.origin.y -= 3;
    if (!CGRectEqualToRect(list.frame, r)) list.frame = r;
    objc_setAssociatedObject(list, kMoved, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void HUpdateDots(SBIconListPageControl *v) {
    static const void *kDots = &kDots, *kFor = &kFor;
    UIView *own = HValue(v, @"_contentView");
    if (!own) for (UIView *s in v.subviews) if ([NSStringFromClass(s.class) isEqual:@"_UIPageControlContentView"]) own = s;
    BOOL want = hOn && own;
    HHide(own, want);
    UIImageView *dots = HPart(v, kDots, want);
    if (!want) return;
    // The first dot was a magnifying glass: the search page. Today and search are still there.
    BOOL root = NO;
    for (UIView *s = v.superview; s && !root; s = s.superview) root = [NSStringFromClass(s.class) isEqual:@"SBRootFolderView"];
    NSInteger n = v.numberOfPages, now = v.currentPage;
    if (n < 2 && !root) n = 0;
    NSString *what = [NSString stringWithFormat:@"%d %ld %ld", root, (long)n, (long)now];
    if (![objc_getAssociatedObject(dots, kFor) isEqual:what]) {
        objc_setAssociatedObject(dots, kFor, what, OBJC_ASSOCIATION_COPY_NONATOMIC);
        NSInteger all = n + root;
        CGSize z = CGSizeMake(all * 16 - 10 + 8, 12);
        dots.image = all < 1 ? nil : HDraw(z, ^(CGContextRef c) {
            CGFloat x = 4;
            for (NSInteger i = 0; i < all; i++, x += 16) {
                if (root && !i) { [OKLookImage(@"SBSearchPageIndicator") drawAtPoint:CGPointMake(x - 3, 1)]; continue; }
                [OKLookImage(i - root == now ? @"UIPageIndicatorCurrent" : @"UIPageIndicator") drawAtPoint:CGPointMake(x, 3)];
            }
        });
    }
    CGSize z = dots.image.size, b = v.bounds.size;
    HPlace(dots, v, -1, CGRectMake(round(b.width - z.width) / 2, (b.height - z.height) / 2 + (root ? 7.5 : 0), z.width, z.height));
}

static void HUpdateHome(SBHomeScreenView *v) {
    static const void *kTop = &kTop, *kBottom = &kBottom;
    HHide(HValue(v, @"_statusBarLegibilityView"), hOn);   // its own shading of the top
    UIImageView *top = HPart(v, kTop, hOn), *bottom = HPart(v, kBottom, hOn);
    if (!hOn) return;
    CGSize s = v.bounds.size;
    top.image = OKLookImage(@"WallpaperGradientTop");
    bottom.image = OKLookImage(@"WallpaperGradientBottom");
    HPlace(top, v, 0, CGRectMake(0, 0, s.width, top.image.size.height));
    bottom.alpha = .55;   // as strong as iOS 6's, it's a black band above the dock on this taller screen
    HPlace(bottom, v, 1, CGRectMake(0, s.height - bottom.image.size.height, s.width, bottom.image.size.height));
}

// The round X of edit mode.
static void HUpdateCloseBox(SBHomeScreenButton *v) {
    static const void *kBox = &kBox;
    UIImageView *box = HPart(v, kBox, hOn);
    for (UIView *s in v.subviews) if (s != box) HHide(s, hOn);
    if (!hOn) return;
    box.image = OKLookImage(@"closebox");
    CGPoint o = CGPointMake(v.bounds.size.width / 2 - v.center.x - 12, v.bounds.size.height / 2 - v.center.y - 12);
    HPlace(box, v, -1, (CGRect){o, box.image.size});
}

#pragma mark -

static void HUpdate(UIView *v) {
    [UIView performWithoutAnimation:^{
        if ([v isKindOfClass:%c(SBIconView)]) HUpdateIcon((SBIconView *)v);
        else if ([v isKindOfClass:%c(SBIconLegibilityLabelView)]) HUpdateLabel((SBIconLegibilityLabelView *)v);
        else if ([v isKindOfClass:%c(SBFolderIconImageView)]) HUpdateFolder((SBFolderIconImageView *)v);
        else if ([v isKindOfClass:%c(SBIconBadgeView)]) HUpdateBadge((SBIconBadgeView *)v);
        else if ([v isKindOfClass:%c(SBDockView)]) HUpdateDock((SBDockView *)v);
        else if ([v isKindOfClass:%c(SBIconListPageControl)]) HUpdateDots((SBIconListPageControl *)v);
        else if ([v isKindOfClass:%c(SBHomeScreenView)]) HUpdateHome((SBHomeScreenView *)v);
        else if ([v isKindOfClass:%c(SBCloseBoxView)]) HUpdateCloseBox((SBHomeScreenButton *)v);
    }];
}
// Views are remembered while this is off too, to have them when it's turned on.
static void HSeen(UIView *v) {
    [hViews addObject:v];
    if (hOn) HUpdate(v);
}

%group ClassicHome
%hook SBIconView
- (void)layoutSubviews { %orig; HSeen(self); }
%end
%hook SBIconImageView
- (void)updateImageAnimated:(BOOL)animated {
    %orig;
    if (!hOn) return;
    UIView *v = self.superview;
    while (v && ![v isKindOfClass:%c(SBIconView)]) v = v.superview;
    if (v) HUpdate(v);
}
%end
%hook SBFolderIconImageView
- (void)layoutSubviews { %orig; HSeen(self); }
%end
%hook SBIconLegibilityLabelView
- (void)updateIconLabelWithSettings:(id)settings imageParameters:(id)parameters { %orig; HSeen(self); }
%end
%hook SBIconBadgeView
- (void)layoutSubviews { %orig; HSeen(self); }
- (void)configureForIcon:(id)icon infoProvider:(id)provider { %orig; HSeen(self); }
- (void)configureAnimatedForIcon:(id)icon infoProvider:(id)provider animator:(id)animator { %orig; HSeen(self); }
%end
%hook SBDockView
- (void)layoutSubviews { %orig; HSeen(self); }
- (void)setBackgroundAlpha:(double)alpha { %orig; HSeen(self); }
%end
%hook SBIconListPageControl
- (void)pageControlCurrentPageDidChange:(id)control { %orig; HSeen(self); }
- (void)setLegibilitySettings:(id)settings { %orig; HSeen(self); }
%end
%hook UIPageControl
- (void)layoutSubviews {
    %orig;
    if ([self isKindOfClass:%c(SBIconListPageControl)]) HSeen(self);
}
- (void)setCurrentPage:(NSInteger)page {
    %orig;
    if (hOn && [self isKindOfClass:%c(SBIconListPageControl)]) HUpdate(self);
}
- (void)setNumberOfPages:(NSInteger)pages {
    %orig;
    if (hOn && [self isKindOfClass:%c(SBIconListPageControl)]) HUpdate(self);
}
%end
%hook SBHomeScreenView
- (void)layoutSubviews { %orig; HSeen(self); }
%end
%hook SBHomeScreenButton
- (void)layoutSubviews {
    %orig;
    if ([self isKindOfClass:%c(SBCloseBoxView)]) HSeen(self);
}
%end
%end

static void HLoad(void) {
    NSDictionary *prefs = OKReadPrefs();
    BOOL on = OKBool(prefs, @"classicHome") && OKLookReady();
    NSString *theme = OKEnabledThemes(prefs).firstObject;
    BOOL icons = theme && OKThemeIsClassic(theme);
    if (on == hOn && icons == hIcons) return;
    hOn = on;
    hIcons = icons;
    for (UIView *v in hViews.allObjects) HUpdate(v);
}

#define HHas(cls, sel, types) OKHasMethod(hLog, cls, @selector(sel), NO, types)

void OKClassicHomeInit(NSMutableDictionary *features) {
    hLog = os_log_create("com.okasi.okasikit", "classichome");
    if (!(HHas(@"SBIconView", layoutSubviews, "v")
        && HHas(@"SBIconView", location, "@")
        && HHas(@"SBIconView", icon, "@")
        && HHas(@"SBIconView", _iconImageView, "@")
        && HHas(@"SBIcon", displayName, "@")
        && HHas(@"SBIconImageView", updateImageAnimated:, "vB")
        && HHas(@"SBIconImageView", contentsImage, "@")
        && HHas(@"SBFolderIconImageView", layoutSubviews, "v")
        && HHas(@"SBFolderIconImageView", backgroundView, "@")
        && HHas(@"SBIconLegibilityLabelView", updateIconLabelWithSettings:imageParameters:, "v@@")
        && HHas(@"SBIconLegibilityLabelView", imageParameters, "@")
        && HHas(@"SBIconLabelImageParameters", text, "@")
        && HHas(@"SBIconBadgeView", layoutSubviews, "v")
        && HHas(@"SBIconBadgeView", text, "@")
        && HHas(@"SBIconBadgeView", configureForIcon:infoProvider:, "v@@")
        && HHas(@"SBIconBadgeView", configureAnimatedForIcon:infoProvider:animator:, "v@@@")
        && HHas(@"SBDockView", layoutSubviews, "v")
        && HHas(@"SBDockView", setBackgroundAlpha:, "vd")
        && HHas(@"SBDockView", backgroundView, "@")
        && HHas(@"SBDockView", dockListView, "@")
        && HHas(@"SBDockView", dockListViewFrame, "{")
        && HHas(@"SBIconListPageControl", pageControlCurrentPageDidChange:, "v@")
        && HHas(@"SBIconListPageControl", setLegibilitySettings:, "v@")
        && HHas(@"UIPageControl", layoutSubviews, "v")
        && HHas(@"UIPageControl", setCurrentPage:, "vq")
        && HHas(@"UIPageControl", setNumberOfPages:, "vq")
        && HHas(@"SBHomeScreenView", layoutSubviews, "v")
        && HHas(@"SBHomeScreenButton", layoutSubviews, "v"))) return;
    hViews = [NSHashTable weakObjectsHashTable];
    hLabels = [NSCache new];
    HLoad();
    %init(ClassicHome);
    features[@"classicHome"] = @YES;
    int t;
    notify_register_dispatch(OK_NOTIFY_APPLY, &t, dispatch_get_main_queue(), ^(int _) { HLoad(); });
    notify_register_dispatch(OK_NOTIFY_THEMES, &t, dispatch_get_main_queue(), ^(int _) { HLoad(); });
    notify_register_dispatch(OK_NOTIFY_LOOK, &t, dispatch_get_main_queue(), ^(int _) { OKLookForgetImages(); HLoad(); });
}
