// iOS 6's keyboard: blue-grey, with raised keys, always in capitals.
//
// iOS still draws the whole keyboard itself. One method decides how each key
// looks (traitsForKey:), and one draws a key's background from that. So the
// first is given our look, written into the names of its colours, and the
// second draws iOS 6's key when it meets such a name. Layout, typing, popups
// and other languages stay iOS's own.
//
// iOS saves finished keyboards as images, on disk too. Their names get a
// suffix here, so ours and the usual ones never mix.

#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <os/log.h>
#include <notify.h>
#import "../../Shared/OKHook.h"
#import "../../Shared/OKPrefs.h"
#import "ClassicKeysArt.h"

// Change when anything about the drawing changes: saved images are found by it.
#define OK_KEYS_VERSION @"ok6-13"

static os_log_t gKLog;
static BOOL gKeys, gHooked, gShown;

@interface UIKBTree : NSObject
- (int)displayType;
- (int)displayRowHint;
- (int)state;
- (int)interactionType;
- (NSString *)displayString;
- (CGRect)frame;
- (CGRect)paddedFrame;
@end
@interface UIKBGradient : NSObject
+ (id)gradientWithStartColor:(NSString *)a endColor:(NSString *)b;
- (NSString *)flatColorName;
@end
@interface UIKBTextStyle : NSObject
@property (nonatomic, copy) NSString *textColor, *etchColor, *fontName;
@property (nonatomic) double fontSize, fontWeight, textOpacity;
@property (nonatomic) CGPoint textOffset;
@end
@interface UIKBRenderGeometry : NSObject
- (CGRect)paddedFrame;
- (CGRect)displayFrame;   // with the popup
@end
@interface UIKBRenderTraits : NSObject
@property (nonatomic, retain) UIKBGradient *backgroundGradient, *layeredBackgroundGradient, *layeredForegroundGradient;
@property (nonatomic, retain) UIKBTextStyle *symbolStyle, *fallbackSymbolStyle;
@property (nonatomic, retain) NSArray *secondarySymbolStyles;
@property (nonatomic, retain) UIKBRenderTraits *variantTraits;
@property (nonatomic, retain) NSString *hashString;
@property (nonatomic) BOOL controlOpacities, blurBlending;
@property (nonatomic) long long blendForm;
- (UIKBRenderGeometry *)geometry;
- (void)removeAllRenderEffects;
@end
@interface UIKBKeyDisplayContents : NSObject
@property (nonatomic, retain) NSString *displayString;
@end
@interface UIKBRenderFactory : NSObject
- (NSString *)controlKeyBackgroundColorName;
@end
@interface UIKBRenderConfig : NSObject
@end
@interface UIKBKeyplaneView : UIView
@end
@interface UIKBKeyView : UIView
- (NSString *)cachedTraitsHashString;
@end
@interface UIKBRenderer : NSObject
- (CGContextRef)context;
- (void)ensureContext;
- (long long)renderFlags;
- (BOOL)colorDetectMode;
- (void)detectColorsForGradient:(UIKBGradient *)g;
- (void)addPathForTraits:(UIKBRenderTraits *)t displayRect:(CGRect *)r;
@end

// A key's look, as the name of a colour. iOS copies and compares these for us.
typedef struct { OKKeyKind kind; int row; BOOL pressed, disabled, popup; int shift; } KLook;   // shift: 1 off, 2 on, 3 locked

static NSString *KName(KLook k) {
    return [NSString stringWithFormat:@"ok6:%d:%d:%d:%d:%d:%d", k.kind, k.row, k.pressed, k.disabled, k.popup, k.shift];
}

static BOOL KRead(NSString *name, KLook *k) {
    if (![name isKindOfClass:NSString.class] || ![name hasPrefix:@"ok6:"]) return NO;
    int kind, row, pressed, disabled, popup, shift;
    if (sscanf(name.UTF8String, "ok6:%d:%d:%d:%d:%d:%d", &kind, &row, &pressed, &disabled, &popup, &shift) != 6) return NO;
    *k = (KLook){ kind, row, pressed, disabled, popup, shift };
    return YES;
}

// The gradient that carries the look. It says it needs colour: iOS keeps
// black and white images otherwise.
@interface OKKeyGradient : UIKBGradient
@end
static const void *kLookKey = &kLookKey;
static NSString *KGradientName(UIKBGradient *g) { return g ? objc_getAssociatedObject(g, kLookKey) : nil; }

%group ClassicKeysGradient
%subclass OKKeyGradient : UIKBGradient
- (BOOL)usesRGBColors { return YES; }
- (NSString *)flatColorName { return nil; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)other { return other == self || [KGradientName(self) isEqual:KGradientName(other)]; }
- (NSUInteger)hash { return KGradientName(self).hash; }
%end
%end

static UIKBGradient *KGradient(NSString *name) {
    UIKBGradient *g = [NSClassFromString(@"OKKeyGradient") gradientWithStartColor:@"UIKBColorWhite" endColor:@"UIKBColorBlack"];
    objc_setAssociatedObject(g, kLookKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return g;
}

// The passcode, CarPlay and watch keyboards keep their own look.
static BOOL KFactory(id factory) {
    NSString *c = NSStringFromClass([factory class]);
    return gKeys && ![c containsString:@"Passcode"] && ![c containsString:@"Car"] && ![c containsString:@"Watch"];
}

static void KStyle(UIKBTextStyle *s, NSString *name, BOOL bold) {
    if (!s) return;
    s.textColor = name;
    s.etchColor = nil;
    s.textOpacity = 1;
    if (bold && ![s.fontName containsString:@"Emoji"]) s.fontName = @"Helvetica-Bold";
}

static void KApply(UIKBRenderTraits *t, UIKBRenderFactory *factory, UIKBTree *key, UIKBTree *plane) {
    int state = [key state], type = [key displayType], row = [key displayRowHint], action = [key interactionType];
    CGRect box = [key frame];
    if (row < 1 || row > 4) {
        CGFloat h = CGRectGetHeight([plane frame]);
        row = h > 0 ? MIN(4, MAX(1, 1 + (int)(CGRectGetMidY(box) / h * 4))) : 1;
    }
    NSString *was = [t.backgroundGradient isKindOfClass:%c(UIKBGradient)] ? [t.backgroundGradient flatColorName] : nil;
    KLook k = { OKKeyLight, row, (state & 4) != 0, (state & 1) != 0, NO, 0 };
    // Delete, dictation, globe, 123, Return, shift: iOS 6's dark keys.
    BOOL control = action == 4 || action == 5 || action == 9 || action == 11 || action == 13 || action == 14
        || (was && [was isEqual:[factory controlKeyBackgroundColorName]]);
    if ([was containsString:@"Blue"]) k.kind = OKKeyBlue;
    else if (type == 25) k.kind = OKKeySpace;
    else if (control || type == 37) k.kind = OKKeyDark;   // 37: the emoji categories, straight on the dark end of the background
    if (type == 23) {
        k.kind = state & 8 ? OKKeyBlue : OKKeyDark;
        k.shift = state & 8 ? 3 : state & 0x60 ? 2 : 1;
    }
    UIKBRenderGeometry *g = [t geometry];
    k.popup = k.kind == OKKeyLight && (state & 0x14) && [g displayFrame].size.height > box.size.height * 1.25;
    // While the keyboard list is open its key draws the panel behind it: light, as in iOS 6.
    if (action == 9 && (state & 0x10) && [g displayFrame].size.height > box.size.height * 1.25) k = (KLook){ OKKeyLight, row, NO, NO, YES, 0 };
    // Number pads leave Delete and an empty key without a background.
    BOOL bare = !t.backgroundGradient || [was isEqual:@"UIKBColorClear"];
    if (bare && k.kind == OKKeySpace) k.kind = OKKeyDark;   // the emoji page in landscape

    NSString *name = KName(k);
    if (!bare) t.backgroundGradient = KGradient(name);
    t.layeredBackgroundGradient = nil;
    t.layeredForegroundGradient = nil;
    t.controlOpacities = NO;
    t.blurBlending = NO;
    t.blendForm = 0;
    [t removeAllRenderEffects];
    KStyle(t.symbolStyle, name, YES);
    KStyle(t.fallbackSymbolStyle, name, YES);
    // iOS sets small letters larger and higher than capitals.
    NSString *shown = type == 0 || type == 8 ? [key displayString] : nil;
    if (!k.popup && !(state & 0x14) && shown.length == 1 && ![shown.localizedUppercaseString isEqual:shown] && t.symbolStyle.fontSize > 20) {
        t.symbolStyle.fontSize -= 2;
        t.symbolStyle.textOffset = CGPointMake(t.symbolStyle.textOffset.x, t.symbolStyle.textOffset.y + 2);
    }
    for (UIKBTextStyle *s in t.secondarySymbolStyles) KStyle(s, name, NO);
    if (t.variantTraits) KStyle(t.variantTraits.symbolStyle, name, YES);   // on the light popup, also in Dark Mode
    t.hashString = [NSString stringWithFormat:@"%@%@;%@;", t.hashString ?: @"", OK_KEYS_VERSION, name];
}

// Emoji on a key, such as the skin tones, keep their own colours.
static BOOL KEmoji(NSString *s) {
    if (![s isKindOfClass:NSString.class] || !s.length || [s characterAtIndex:0] < 0x2000) return NO;
    CTFontRef base = CTFontCreateWithName(CFSTR("Helvetica-Bold"), 20, NULL);
    CTFontRef font = base ? CTFontCreateForString(base, (__bridge CFStringRef)s, CFRangeMake(0, s.length)) : NULL;
    BOOL emoji = font && (CTFontGetSymbolicTraits(font) & kCTFontTraitColorGlyphs);
    if (font) CFRelease(font);
    if (base) CFRelease(base);
    return emoji;
}

// Draws something in one colour, whatever colour it has.
static void KTinted(CGContextRef c, OKKeyRGB color, CGFloat dy, void (^draw)(void)) {
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, dy);
    CGContextSetAlpha(c, color.a);
    CGContextBeginTransparencyLayer(c, NULL);
    draw();
    CGContextSetBlendMode(c, kCGBlendModeSourceAtop);
    CGContextSetRGBFillColor(c, color.r / 255., color.g / 255., color.b / 255., 1);
    CGContextFillRect(c, CGRectInset(CGContextGetClipBoundingBox(c), -2, -2));
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
}

static void KInk(UIKBRenderer *r, KLook k, void (^draw)(void)) {
    CGContextRef c = [r context];
    if (!c || [r colorDetectMode]) { draw(); return; }
    OKKeyInk ink = k.popup ? OKKeyInkFor(OKKeyLight, 1, NO, NO) : OKKeyInkFor(k.kind, k.row, k.pressed, k.disabled);
    KTinted(c, ink.etch, ink.etchY, draw);
    KTinted(c, ink.text, 0, draw);
}

// The look of the key whose variants this thread is drawing.
static __thread __unsafe_unretained NSString *gVariants;

%group ClassicKeys
%hook UIKBRenderFactory
- (id)traitsForKey:(UIKBTree *)key onKeyplane:(UIKBTree *)plane {
    UIKBRenderTraits *t = %orig;
    if (t && key && KFactory(self)) KApply(t, self, key, plane);
    return t;
}

- (id)displayContentsForKey:(UIKBTree *)key {
    UIKBKeyDisplayContents *d = %orig;
    if (!KFactory(self) || ([key displayType] != 0 && [key displayType] != 8)) return d;
    NSString *s = d.displayString, *up = s.length == 1 ? s.localizedUppercaseString : nil;
    if (up.length == 1 && ![up isEqual:s]) d.displayString = up;
    return d;
}

+ (id)cacheKeyForString:(NSString *)s withRenderFlags:(long long)flags renderingContext:(id)context {
    if (gKeys && [s isKindOfClass:NSString.class]) s = [s stringByAppendingString:OK_KEYS_VERSION @";"];
    return %orig(s, flags, context);
}
%end

// A key's symbol is saved under a name that says nothing about its look.
%hook UIKBKeyView
- (NSDictionary *)cacheKeysForRenderFlags:(id)flags {
    NSDictionary *names = %orig;
    NSString *look = gKeys ? [self cachedTraitsHashString] : nil;
    NSRange at = look ? [look rangeOfString:OK_KEYS_VERSION] : NSMakeRange(NSNotFound, 0);
    if (at.location == NSNotFound || ![names isKindOfClass:NSDictionary.class]) return names;
    look = [look substringFromIndex:at.location];
    NSMutableDictionary *out = [names mutableCopy];
    for (id k in names)
        if ([names[k] isKindOfClass:NSString.class] && ![names[k] containsString:OK_KEYS_VERSION]) out[k] = [names[k] stringByAppendingString:look];
    return out;
}
%end

%hook UIKBRenderConfig
- (double)keycapOpacity { return gKeys ? 1 : %orig; }
- (double)lightKeycapOpacity { return gKeys ? 1 : %orig; }
%end

%hook UIKBKeyplaneView
- (void)drawContentsOfRenderers:(NSArray *)renderers {
    id factory = gKeys && [self respondsToSelector:@selector(factory)] ? [self performSelector:@selector(factory)] : nil;
    if (factory && KFactory(factory)) {
        for (UIKBRenderer *r in renderers) {
            if (![r isKindOfClass:%c(UIKBRenderer)] || !([r renderFlags] & 1)) continue;
            if ([r colorDetectMode]) { [r detectColorsForGradient:KGradient(@"back")]; continue; }
            [r ensureContext];
            if ([r context]) OKKeyboardDrawBackground([r context], self.bounds);
        }
    }
    %orig;
}
%end

%hook UIKBRenderer
- (void)renderBackgroundTraits:(UIKBRenderTraits *)t allowCaching:(BOOL)caching {
    KLook k;
    if (!KRead(KGradientName(t.backgroundGradient), &k)) { %orig; return; }
    if (!([self renderFlags] & 1)) return;
    if ([self colorDetectMode]) { [self detectColorsForGradient:t.backgroundGradient]; return; }
    CGContextRef c = [self context];
    if (!c) return;
    if (!k.popup) { OKKeyDraw(c, [[t geometry] paddedFrame], k.kind, k.row, k.pressed); return; }
    CGRect r = [[t geometry] paddedFrame];
    CGContextSaveGState(c);
    CGContextBeginPath(c);
    [self addPathForTraits:t displayRect:&r];
    CGPathRef p = CGContextCopyPath(c);
    CGContextBeginPath(c);
    if (p) { OKKeyDrawPopup(c, p); CGPathRelease(p); }
    CGContextRestoreGState(c);
}

- (void)detectColorsForNamedColor:(NSString *)name {
    KLook k;
    if (KRead(name, &k)) [self detectColorsForGradient:KGradient(name)];
    else %orig;
}

// The chosen emoji category is drawn as a variant, in a style made on the spot.
- (void)_renderVariantsFromKeyContents:(id)contents withTraits:(UIKBRenderTraits *)t {
    KLook k;
    __attribute__((objc_precise_lifetime)) NSString *name = t.symbolStyle.textColor;
    __unsafe_unretained NSString *was = gVariants;
    gVariants = KRead(name, &k) && k.kind == OKKeyDark ? name : nil;
    %orig;
    gVariants = was;
}

- (BOOL)_drawKeyString:(NSString *)s inRect:(CGRect)r withStyle:(UIKBTextStyle *)style {
    KLook k;
    if (!KRead(style.textColor, &k)) return %orig;
    if (KEmoji(s)) {
        style = [style copy];
        style.textColor = @"UIKBColorBlack";
        return %orig;
    }
    __block BOOL drew = NO;
    KInk(self, k, ^{ drew = %orig; });
    return drew;
}

- (void)_drawKeyImage:(id)image inRect:(CGRect)r withStyle:(UIKBTextStyle *)style force1xImages:(BOOL)x1 flipHorizontally:(BOOL)flip {
    KLook k;
    if (gVariants && !KRead(style.textColor, &k)) {
        style = [style copy];
        KStyle(style, gVariants, NO);
    }
    if (!KRead(style.textColor, &k)) { %orig; return; }
    CGContextRef c = [self context];
    if (k.shift && c && ![self colorDetectMode]) {
        OKKeyInk ink = OKKeyInkFor(k.kind, k.row, k.pressed, k.disabled);
        OKKeyDrawShift(c, r, ink, k.shift > 1);
        // The light is as large as the key; the arrow's own box is 6 points smaller on each side.
        if (k.shift > 1) OKKeyDrawHalo(c, CGRectInset(r, -6, -6));
        return;
    }
    // In Dark Mode iOS fills some symbols, such as the smiley on the emoji key.
    if ([image isKindOfClass:UIImage.class] && ((UIImage *)image).isSymbolImage) {
        UIImage *i = image;
        UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
        light = i.traitCollection ? [UITraitCollection traitCollectionWithTraitsFromCollections:@[ i.traitCollection, light ]] : light;
        image = [i imageWithConfiguration:[i.configuration configurationWithTraitCollection:light]] ?: i;
    }
    KInk(self, k, ^{ %orig; });
}
%end
%end

// On the emoji page iOS blends the section titles and the circle around the chosen
// category into its own background, which leaves them faint or solid black on ours.
@interface UIKeyboardEmojiSectionHeader : UIView
@end
@interface UIKeyboardEmojiCategoryBar : UIView
- (UIView *)scrubView;
@end

static void KCircle(UIKeyboardEmojiCategoryBar *bar) {
    if (!gKeys) return;
    UIView *circle = [bar scrubView];
    circle.layer.compositingFilter = nil;
    circle.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45];
}

%group ClassicKeysEmoji
%hook UIKeyboardEmojiSectionHeader
- (void)layoutSubviews {
    %orig;
    if (!gKeys) return;
    for (UILabel *l in self.subviews) {
        if (![l isKindOfClass:UILabel.class]) continue;
        l.layer.compositingFilter = nil;
        l.alpha = 1;
        l.textColor = UIColor.whiteColor;
        l.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
        l.shadowOffset = CGSizeMake(0, -1);
    }
}
%end

%hook UIKeyboardEmojiCategoryBar
- (void)didMoveToWindow { %orig; KCircle(self); }
- (void)prepareForDisplay { %orig; KCircle(self); }
- (void)updateCategoryOnBar:(NSUInteger)i { %orig; KCircle(self); }
%end
%end

// The keyboard list on its light panel: dark text, also in Dark Mode.
%group ClassicKeysMenu
%hook UIKeyboardMenuView
- (void)setUsesDarkTheme:(BOOL)dark {
    ((UIView *)self).overrideUserInterfaceStyle = gKeys ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;   // the blue of the chosen row
    %orig(dark && !gKeys);
}
%end
%end

static BOOL KCan(void) {
    NSString *F = @"UIKBRenderFactory", *R = @"UIKBRenderer", *T = @"UIKBRenderTraits", *S = @"UIKBTextStyle", *K = @"UIKBTree";
    #define HAS(c, s, m, t) OKHasMethod(gKLog, c, @selector(s), m, t)
    for (NSString *s in @[@"displayType", @"displayRowHint", @"state", @"interactionType"])
        if (!OKHasMethod(gKLog, K, NSSelectorFromString(s), NO, "i")) return NO;
    for (NSString *s in @[@"removeAllRenderEffects"]) if (!OKHasMethod(gKLog, T, NSSelectorFromString(s), NO, "v")) return NO;
    for (NSString *s in @[@"setBackgroundGradient:", @"setLayeredBackgroundGradient:", @"setLayeredForegroundGradient:", @"setHashString:"])
        if (!OKHasMethod(gKLog, T, NSSelectorFromString(s), NO, "v@")) return NO;
    for (NSString *s in @[@"backgroundGradient", @"symbolStyle", @"fallbackSymbolStyle", @"secondarySymbolStyles", @"variantTraits", @"hashString", @"geometry"])
        if (!OKHasMethod(gKLog, T, NSSelectorFromString(s), NO, "@")) return NO;
    for (NSString *s in @[@"setTextColor:", @"setEtchColor:", @"setFontName:"])
        if (!OKHasMethod(gKLog, S, NSSelectorFromString(s), NO, "v@")) return NO;
    return HAS(K, frame, NO, "{") && HAS(T, setControlOpacities:, NO, "vB") && HAS(T, setBlurBlending:, NO, "vB") && HAS(T, setBlendForm:, NO, "vq")
        && HAS(S, textColor, NO, "@") && HAS(S, fontName, NO, "@") && HAS(S, setTextOpacity:, NO, "vd")
        && HAS(K, displayString, NO, "@") && HAS(S, fontSize, NO, "d") && HAS(S, setFontSize:, NO, "vd") && HAS(S, textOffset, NO, "{") && HAS(S, setTextOffset:, NO, "v{")
        && HAS(@"UIKBRenderGeometry", paddedFrame, NO, "{") && HAS(@"UIKBRenderGeometry", displayFrame, NO, "{")
        && HAS(@"UIKBGradient", gradientWithStartColor:endColor:, YES, "@@@") && HAS(@"UIKBGradient", flatColorName, NO, "@") && HAS(@"UIKBGradient", usesRGBColors, NO, "B")
        && HAS(@"UIKBKeyDisplayContents", displayString, NO, "@") && HAS(@"UIKBKeyDisplayContents", setDisplayString:, NO, "v@")
        && HAS(F, traitsForKey:onKeyplane:, NO, "@@@") && HAS(F, displayContentsForKey:, NO, "@@") && HAS(F, controlKeyBackgroundColorName, NO, "@")
        && HAS(F, cacheKeyForString:withRenderFlags:renderingContext:, YES, "@@q@")
        && HAS(@"UIKBRenderConfig", keycapOpacity, NO, "d") && HAS(@"UIKBRenderConfig", lightKeycapOpacity, NO, "d")
        && HAS(@"UIKBKeyView", cacheKeysForRenderFlags:, NO, "@@") && HAS(@"UIKBKeyView", cachedTraitsHashString, NO, "@")
        && HAS(@"UIKBKeyplaneView", drawContentsOfRenderers:, NO, "v@")
        && HAS(R, context, NO, "^") && HAS(R, ensureContext, NO, "v") && HAS(R, renderFlags, NO, "q") && HAS(R, colorDetectMode, NO, "B")
        && HAS(R, detectColorsForGradient:, NO, "v@") && HAS(R, detectColorsForNamedColor:, NO, "v@") && HAS(R, addPathForTraits:displayRect:, NO, "v@^")
        && HAS(R, renderBackgroundTraits:allowCaching:, NO, "v@B") && HAS(R, _drawKeyString:inRect:withStyle:, NO, "B@{@")
        && HAS(R, _renderVariantsFromKeyContents:withTraits:, NO, "v@@")
        && HAS(R, _drawKeyImage:inRect:withStyle:force1xImages:flipHorizontally:, NO, "v@{@BB");
}

@interface UIKeyboardImpl : UIView
+ (UIKeyboardImpl *)activeInstance;
@end
@interface UIKeyboardLayout : UIView
- (void)clearUnusedObjects:(BOOL)all;
@end

// UIKit keeps the drawn keys for the next time the keyboard opens. Without this
// some would still look as they did before the switch.
static void KRedraw(void) {
    if (!OKHasMethod(gKLog, @"UIKeyboardImpl", @selector(activeInstance), YES, "@")
        || !OKHasMethod(gKLog, @"UIKeyboardLayoutStar", @selector(clearUnusedObjects:), NO, "vB")) return;
    UIKeyboardLayout *layout = nil;
    @try { layout = [[%c(UIKeyboardImpl) activeInstance] valueForKey:@"_layout"]; } @catch (id e) {}
    if ([layout isKindOfClass:%c(UIKeyboardLayoutStar)]) [layout clearUnusedObjects:YES];
}

static void KLoad(void) {
    BOOL on = OKBool(OKReadPrefs(), @"classicKeyboard");
    if (on == gKeys || gShown) return;   // a keyboard on the screen changes once it's gone
    if (on && !gHooked) {
        if (!KCan()) { os_log(gKLog, "iOS 6 keyboard: not on this iOS"); return; }
        gHooked = YES;
        %init(ClassicKeysGradient);
        %init(ClassicKeys);
        NSString *B = @"UIKeyboardEmojiCategoryBar";
        if (OKHasMethod(gKLog, @"UIKeyboardEmojiSectionHeader", @selector(layoutSubviews), NO, "v")
            && OKHasMethod(gKLog, B, @selector(scrubView), NO, "@") && OKHasMethod(gKLog, B, @selector(didMoveToWindow), NO, "v")
            && OKHasMethod(gKLog, B, @selector(prepareForDisplay), NO, "v") && OKHasMethod(gKLog, B, @selector(updateCategoryOnBar:), NO, "vQ"))
            %init(ClassicKeysEmoji);
        if (OKHasMethod(gKLog, @"UIKeyboardMenuView", @selector(setUsesDarkTheme:), NO, "vB")) %init(ClassicKeysMenu);
    }
    gKeys = on;
}

static void KUpdate(void) {
    BOOL was = gKeys;
    KLoad();
    if (gKeys != was) KRedraw();
}

%ctor {
    NSString *path = NSBundle.mainBundle.bundlePath;
    if (![path hasSuffix:@".app"] && ![path hasSuffix:@".appex"]) return;
    gKLog = os_log_create("com.okasi.okasikit", "keyboard");
    KLoad();
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIKeyboardWillShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { gShown = YES; }];
    [nc addObserverForName:UIKeyboardDidHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { gShown = NO; KUpdate(); }];
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { KUpdate(); });
}
