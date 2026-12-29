// Sizes, fonts and timing are the ones in iOS 6.1.3's SpringBoard and UIKit, in
// points on its 320 pt wide screen, scaled up with the width of the phone.
#import "ClassicHUDView.h"

CGFloat OKClassicScale(CGSize s) { return MAX(1, MIN(MIN(s.width, s.height) / 320.0, 1.35)); }

NSString *OKClassicString(NSString *key) {
    static NSDictionary *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *english = @{ @"title": @"Low Battery", @"left": @"%@ of battery remaining", @"dismiss": @"Dismiss", @"charged": @"%@ Charged",
            @"ringer": @"ringer", @"headphones": @"headphones", @"headset": @"headset", @"bluetooth": @"bluetooth" };
        NSDictionary *all = [NSDictionary dictionaryWithContentsOfFile:@"/var/jb/usr/share/okasikit/classic.plist"];
        NSString *lang = all ? [NSBundle preferredLocalizationsFromArray:all.allKeys forPreferences:NSLocale.preferredLanguages].firstObject : nil;
        NSMutableDictionary *d = [english mutableCopy];
        if ([all[lang] isKindOfClass:NSDictionary.class]) [d addEntriesFromDictionary:all[lang]];
        words = d;
    });
    return words[key];
}

static UIImage *OKImage(CGSize size, void (^draw)(CGContextRef c)) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = NO;
    f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *r) { draw(r.CGContext); }];
}

static CGFloat OKSnap(CGFloat v) { CGFloat k = UIScreen.mainScreen.scale; return round(v * k) / k; }
static CGRect OKSnapRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat s) {
    CGFloat l = OKSnap(x * s), t = OKSnap(y * s);
    return CGRectMake(l, t, OKSnap((x + w) * s) - l, OKSnap((y + h) * s) - t);
}
// The system font of the time.
static UIFont *OKFont(CGFloat size, BOOL bold) { return [UIFont fontWithName:bold ? @"HelveticaNeue-Bold" : @"HelveticaNeue" size:size] ?: [UIFont systemFontOfSize:size]; }

static UILabel *OKLabel(CGRect r, UIFont *font, UIColor *shadow, CGSize offset) {
    UILabel *l = [[UILabel alloc] initWithFrame:r];
    l.font = font;
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    l.shadowColor = shadow;
    l.shadowOffset = offset;
    l.backgroundColor = UIColor.clearColor;
    return l;
}

#pragma mark - Volume and ringer

@implementation OKClassicHUDView {
    CGFloat _s;
    OKGlyph _glyph;
    int _lit;   // blocks, -1 for none at all
    UILabel *_title, *_subtitle;
    UIImage *_glyphs[OKGlyphCount], *_on, *_off;
    CGFloat _step, _side;
}

- (instancetype)initWithScale:(CGFloat)scale {
    CGFloat side = OKSnap(160 * scale);
    if ((self = [super initWithFrame:CGRectMake(0, 0, side, side)])) {
        _s = scale;
        _lit = -1;
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        UIColor *shade = [UIColor colorWithWhite:0 alpha:0.5];
        _title = OKLabel(CGRectZero, OKFont(16 * scale, YES), shade, CGSizeMake(scale, scale));
        _subtitle = OKLabel(CGRectZero, OKFont(13 * scale, YES), shade, CGSizeMake(scale, scale));
        [self addSubview:_title];
        [self addSubview:_subtitle];
        // Whole pixels, so that all blocks and gaps are the same.
        _step = OKSnap(9 * scale);
        _side = OKSnap(7 * scale);
        __weak OKClassicHUDView *me = self;
        CGFloat b = _side;
        _on = OKImage(CGSizeMake(b + 8, b + 8), ^(CGContextRef c) { OKDrawBlock(c, CGRectMake(4, 4, b, b), YES, me.half); });
        _off = OKImage(CGSizeMake(b, b), ^(CGContextRef c) { OKDrawBlock(c, CGRectMake(0, 0, b, b), NO, me.half); });
    }
    return self;
}

- (CGFloat)half { return _s / 2; }

- (UIImage *)imageFor:(OKGlyph)g {
    if (!_glyphs[g]) {
        CGFloat h = _s / 2;
        CGSize z = OKGlyphSize(g);
        _glyphs[g] = OKImage(CGSizeMake(z.width * h, z.height * h), ^(CGContextRef c) {
            CGContextScaleCTM(c, h, h);
            OKDrawGlyph(c, g, h);
        });
    }
    return _glyphs[g];
}

- (void)showGlyph:(OKGlyph)glyph title:(NSString *)title subtitle:(NSString *)subtitle level:(float)level {
    _glyph = glyph;
    int lit = -1;
    if (level >= 0) for (lit = 0; lit < 16 && (lit + 1) / 16.0 <= level + 1e-4; ) lit++;
    _lit = lit;
    _title.hidden = !title.length;
    _subtitle.hidden = !title.length || !subtitle.length;
    _title.text = title;
    _subtitle.text = subtitle;
    _title.frame = OKSnapRect(10, _subtitle.hidden ? 12 : 6, 140, 18, _s);
    _subtitle.frame = OKSnapRect(10, 24, 140, 18, _s);
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGPathRef p = CGPathCreateWithRoundedRect(self.bounds, 9 * _s, 9 * _s, NULL);   // circular corners, not iOS 7's
    CGContextSetGrayFillColor(c, 0, 0.5);
    CGContextAddPath(c, p);
    CGContextFillPath(c);
    CGPathRelease(p);
    CGSize z = OKGlyphSize(_glyph);
    CGFloat w = z.width / 2, h = z.height / 2;
    [[self imageFor:_glyph] drawAtPoint:CGPointMake(OKSnap(round((160 - w) / 2) * _s), OKSnap((round((160 - h) / 2) + 2) * _s))];
    if (_lit < 0) return;
    CGFloat x = OKSnap((self.bounds.size.width - 15 * _step - _side) / 2), y = OKSnap(138 * _s);
    for (int i = 0; i < 16; i++, x += _step) {
        if (i < _lit) [_on drawAtPoint:CGPointMake(x - 4, y - 4)];
        else [_off drawAtPoint:CGPointMake(x, y)];
    }
}
@end

#pragma mark - Alert

@implementation OKClassicAlertView {
    UIImageView *_dim;
    UIView *_panel;
    BOOL _leaving;
}

- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title message:(NSString *)message button:(NSString *)button {
    if ((self = [super initWithFrame:frame])) {
        CGFloat s = OKClassicScale(frame.size), h = s / 2;
        CGRect panel = OKSnapRect(0, 0, 284, 139, s);
        // A quarter of the size: it's one soft gradient.
        CGSize small = CGSizeMake(ceil(frame.size.width / 4), ceil(frame.size.height / 4));
        _dim = [[UIImageView alloc] initWithImage:OKImage(small, ^(CGContextRef c) { OKDrawSpotlight(c, (CGRect){ CGPointZero, small }); })];
        _dim.frame = self.bounds;
        _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_dim];

        _panel = [[UIView alloc] initWithFrame:panel];
        UIImageView *glass = [[UIImageView alloc] initWithImage:OKImage(panel.size, ^(CGContextRef c) {
            CGContextScaleCTM(c, h, h);
            OKDrawAlertBackground(c, panel.size.width / h, panel.size.height / h, h);
        })];
        glass.frame = _panel.bounds;
        [_panel addSubview:glass];
        CGSize up = CGSizeMake(0, -1 * s);
        UIColor *shade = [UIColor colorWithWhite:0 alpha:0.5];
        UILabel *t = OKLabel(OKSnapRect(12, 15, 260, 22, s), OKFont(18 * s, YES), shade, up);
        t.text = title;
        t.adjustsFontSizeToFitWidth = YES;
        t.minimumScaleFactor = 0.7;
        [_panel addSubview:t];
        UILabel *m = OKLabel(OKSnapRect(12, 44, 260, 20, s), OKFont(16 * s, NO), shade, up);
        m.text = message;
        m.adjustsFontSizeToFitWidth = YES;
        m.minimumScaleFactor = 0.7;
        [_panel addSubview:m];

        CGRect r = OKSnapRect(11, 80, 262, 43, s);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = r;
        for (int down = 0; down < 2; down++) {
            UIImage *i = OKImage(r.size, ^(CGContextRef c) {
                CGContextScaleCTM(c, h, h);
                OKDrawAlertButton(c, r.size.width / h, r.size.height / h, down);
            });
            [b setBackgroundImage:i forState:down ? UIControlStateHighlighted : UIControlStateNormal];
        }
        b.titleLabel.font = OKFont(18 * s, YES);
        b.titleLabel.shadowOffset = up;
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 12.0 / 18;
        [b setTitle:button forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [b setTitleShadowColor:shade forState:UIControlStateNormal];
        [b addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
        [_panel addSubview:b];
        [self addSubview:_panel];
        _statusHeight = 20;
        self.accessibilityViewIsModal = YES;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize b = self.bounds.size, p = _panel.bounds.size;
    // In the middle of what's below the status bar.
    _panel.center = CGPointMake(OKSnap((b.width - p.width) / 2) + p.width / 2, OKSnap(_statusHeight + (b.height - _statusHeight - p.height) / 2) + p.height / 2);
}

- (void)appear {
    [self layoutIfNeeded];
    _dim.alpha = 0;
    [UIView animateWithDuration:0.5 animations:^{ self->_dim.alpha = 1; }];
    // Pops up past its size, back below it, then settles.
    _panel.transform = CGAffineTransformMakeScale(0.01, 0.01);
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_panel.transform = CGAffineTransformMakeScale(1.1, 1.1); } completion:^(BOOL a) {
        [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_panel.transform = CGAffineTransformMakeScale(0.9, 0.9); } completion:^(BOOL d) {
            [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_panel.transform = CGAffineTransformIdentity; } completion:nil];
        }];
    }];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _panel);
}

- (void)dismiss {
    if (_leaving) return;
    self.window.userInteractionEnabled = NO;   // the view alone would leave the window taking the touches
    _leaving = YES;
    self.userInteractionEnabled = NO;   // what's behind works again while the dimming fades
    [UIView animateWithDuration:0.2 animations:^{ self->_panel.alpha = 0; }];
    [UIView animateWithDuration:1 animations:^{ self->_dim.alpha = 0; } completion:^(BOOL done) { if (self->_onDismiss) self->_onDismiss(); }];
}
@end

#pragma mark - Charging battery

@implementation OKClassicBatteryView {
    int _shown;
    UIImageView *_battery, *_mirror;
    UILabel *_percent;
}

+ (CGSize)sizeForScale:(CGFloat)s { return CGSizeMake(OKSnap(264 * s), OKSnap(258 * s)); }

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = NO;
        _mirror = [UIImageView new];
        _battery = [UIImageView new];
        [self addSubview:_mirror];
        [self addSubview:_battery];
        CGFloat s = f.size.width / 264;
        _percent = OKLabel(CGRectZero, OKFont(16 * s, NO), nil, CGSizeZero);
        [self addSubview:_percent];
    }
    return self;
}

- (void)setLevel:(float)level low:(BOOL)low percent:(NSString *)percent {
    // Rounded up, but only full when it really is. Red up to iOS's low level.
    int i = level >= 1 ? 16 : MIN(15, (int)ceilf(MAX(0, level) * 16));
    if (low) i = MIN(i, 3);
    i++;
    CGFloat s = self.bounds.size.width / 264, h = s / 2, half = OKSnap(129 * s);
    CGSize size = CGSizeMake(self.bounds.size.width, half);
    if (i != _shown) {
        _shown = i;
        UIImage *battery = OKImage(size, ^(CGContextRef c) {
            CGContextScaleCTM(c, h, h);
            OKDrawBattery(c, i, h);
        });
        // Upside down at half strength, gone 60 pt below.
        _mirror.image = OKImage(size, ^(CGContextRef c) {
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 0, size.height);
            CGContextScaleCTM(c, 1, -1);
            [battery drawInRect:(CGRect){ CGPointZero, size } blendMode:kCGBlendModeNormal alpha:0.5];
            CGContextRestoreGState(c);
            static const CGFloat covered[] = { 65, 74, 85, 97, 110, 124, 138, 153, 168, 183, 198, 212, 226, 238, 249, 255 };   // every 4 pt
            CGFloat comps[16 * 2], at[16];
            for (int k = 0; k < 16; k++) { comps[k * 2] = 0; comps[k * 2 + 1] = 1 - covered[k] / 255; at[k] = k / 15.0; }
            CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
            CGGradientRef g = CGGradientCreateWithColorComponents(gray, comps, at, 16);
            CGContextSetBlendMode(c, kCGBlendModeDestinationIn);
            CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, 60 * s), kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(g);
            CGColorSpaceRelease(gray);
        });
        _battery.image = battery;
        _battery.frame = (CGRect){ CGPointZero, size };
        _mirror.frame = (CGRect){ { 0, half }, size };
    }
    _percent.text = percent;
    _percent.hidden = !percent.length;
    _percent.frame = OKSnapRect(10, 176, 244, 20, s);
}
@end
