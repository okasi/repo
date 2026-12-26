// The header at the top of Settings → OkasiKit: an aurora card with the logo,
// terminal-style name, version and a live row of what's switched on.
#import "OKHeroView.h"
#import "OKUI.h"

@implementation OKChip
@end

static UIFont *OKRounded(CGFloat size, UIFontWeight weight) {
    UIFont *f = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return d ? [UIFont fontWithDescriptor:d size:size] : f;
}

@implementation OKHeroView {
    UIView *_card;
    CAGradientLayer *_bg;
    NSArray<CAGradientLayer *> *_glows;
    UIImageView *_logo;
    UIView *_logoGlow;
    UIView *_wordmark;   // black terminal pill: ">okasi_kit" plus a blinking cursor
    UIView *_cursor;
    UILabel *_title, *_tagline, *_version;
    UIView *_chipBox;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;

    _card = [UIView new];
    _card.layer.cornerRadius = 28;
    if (@available(iOS 13.0, *)) _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.masksToBounds = YES;
    _card.layer.borderWidth = 1;
    _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    [self addSubview:_card];

    _bg = [CAGradientLayer layer];
    _bg.colors = @[ (id)OKHex(0x140F3A).CGColor, (id)OKHex(0x2C1A7A).CGColor, (id)OKHex(0x6A23A6).CGColor, (id)OKHex(0xB42F7A).CGColor ];
    _bg.locations = @[ @0, @0.38, @0.72, @1 ];
    _bg.startPoint = CGPointMake(0, 0);
    _bg.endPoint = CGPointMake(1, 1);
    [_card.layer addSublayer:_bg];

    // Soft drifting light blobs ("aurora").
    NSMutableArray *glows = [NSMutableArray array];
    for (NSNumber *c in @[ @0x7B5CFF, @0xFF5C8F, @0x3FD0FF ]) {
        CAGradientLayer *g = [CAGradientLayer layer];
        g.type = kCAGradientLayerRadial;
        UIColor *col = OKHex(c.unsignedIntValue);
        g.colors = @[ (id)[col colorWithAlphaComponent:0.55].CGColor, (id)[col colorWithAlphaComponent:0].CGColor ];
        g.startPoint = CGPointMake(0.5, 0.5);
        g.endPoint = CGPointMake(1, 1);
        g.compositingFilter = @"screenBlendMode";
        [_card.layer addSublayer:g];
        [glows addObject:g];
    }
    _glows = glows;

    _logoGlow = [UIView new];
    _logoGlow.layer.shadowColor = OKHex(0x4ADE80).CGColor;
    _logoGlow.layer.shadowOpacity = 0.75;
    _logoGlow.layer.shadowRadius = 22;
    _logoGlow.layer.shadowOffset = CGSizeMake(0, 6);
    [_card addSubview:_logoGlow];

    _logo = [[UIImageView alloc] initWithImage:OKLogoImage(84)];
    [_logoGlow addSubview:_logo];

    _wordmark = [UIView new];
    _wordmark.backgroundColor = UIColor.blackColor;
    _wordmark.layer.cornerRadius = 12;
    if (@available(iOS 13.0, *)) _wordmark.layer.cornerCurve = kCACornerCurveContinuous;
    _wordmark.layer.borderWidth = 1;
    _wordmark.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    [_card addSubview:_wordmark];

    _title = [UILabel new];
    _title.text = @">okasi_kit";
    _title.font = [UIFont monospacedSystemFontOfSize:24 weight:UIFontWeightBold];
    _title.textColor = OKHex(0x4ADE80);
    _title.textAlignment = NSTextAlignmentCenter;
    _title.accessibilityLabel = @"OkasiKit";
    [_wordmark addSubview:_title];

    _cursor = [UIView new];
    _cursor.backgroundColor = OKHex(0x4ADE80);
    _cursor.isAccessibilityElement = NO;
    [_wordmark addSubview:_cursor];

    _tagline = [UILabel new];
    _tagline.text = @"Your whole toolkit, one switch away.";
    _tagline.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _tagline.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    _tagline.textAlignment = NSTextAlignmentCenter;
    [_card addSubview:_tagline];

    _version = [UILabel new];
    _version.text = [NSString stringWithFormat:@"v%s", OK_VERSION];
    _version.font = OKRounded(12, UIFontWeightBold);
    _version.textColor = UIColor.whiteColor;
    _version.textAlignment = NSTextAlignmentCenter;
    _version.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    _version.layer.cornerRadius = 10;
    _version.layer.masksToBounds = YES;
    [_card addSubview:_version];

    _chipBox = [UIView new];
    [_card addSubview:_chipBox];

    self.accessibilityLabel = [NSString stringWithFormat:@"OkasiKit version %s", OK_VERSION];
    return self;
}

- (void)setChips:(NSArray<OKChip *> *)chips {
    _chips = [chips copy];
    for (UIView *v in _chipBox.subviews) [v removeFromSuperview];
    for (OKChip *c in _chips) {
        UIView *pill = [UIView new];
        pill.backgroundColor = [UIColor colorWithWhite:1 alpha:c.on ? 0.20 : 0.07];
        pill.layer.cornerRadius = 14;
        if (c.on) { pill.layer.borderWidth = 1; pill.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor; }

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold];
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:c.symbol withConfiguration:cfg]];
        icon.tintColor = c.on ? (c.tint ?: UIColor.whiteColor) : [UIColor colorWithWhite:1 alpha:0.40];
        [pill addSubview:icon];

        UILabel *l = [UILabel new];
        l.text = c.title;
        l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        l.textColor = [UIColor colorWithWhite:1 alpha:c.on ? 1 : 0.45];
        [l sizeToFit];
        [pill addSubview:l];

        CGFloat iw = icon.image.size.width;
        icon.frame = CGRectMake(11, (28 - icon.image.size.height) / 2, iw, icon.image.size.height);
        l.frame = CGRectMake(11 + iw + 5, (28 - l.bounds.size.height) / 2, l.bounds.size.width, l.bounds.size.height);
        pill.frame = CGRectMake(0, 0, CGRectGetMaxX(l.frame) + 11, 28);
        pill.isAccessibilityElement = YES;
        pill.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", c.title, c.on ? @"on" : @"off"];
        [_chipBox addSubview:pill];
    }
    [self setNeedsLayout];
}

// Lays the chips out in centred rows; returns the height they need.
- (CGFloat)layoutChipsInWidth:(CGFloat)width {
    NSMutableArray<NSMutableArray<UIView *> *> *rows = [NSMutableArray arrayWithObject:[NSMutableArray array]];
    CGFloat x = 0;
    for (UIView *p in _chipBox.subviews) {
        CGFloat w = p.bounds.size.width;
        if (x > 0 && x + w > width) { [rows addObject:[NSMutableArray array]]; x = 0; }
        [rows.lastObject addObject:p];
        x += w + 8;
    }
    CGFloat y = 0;
    for (NSArray<UIView *> *row in rows) {
        CGFloat rw = -8;
        for (UIView *p in row) rw += p.bounds.size.width + 8;
        CGFloat px = (width - rw) / 2;
        for (UIView *p in row) {
            p.frame = CGRectMake(px, y, p.bounds.size.width, 28);
            px += p.bounds.size.width + 8;
        }
        y += 28 + 8;
    }
    return _chipBox.subviews.count ? y - 8 : 0;
}

- (CGFloat)heightForWidth:(CGFloat)width {
    CGFloat inner = width - 2 * 16 - 2 * 18;
    CGFloat chips = [self layoutChipsInWidth:inner];
    return 8 + 26 + 84 + 16 + 40 + 2 + 20 + (chips ? 18 + chips : 0) + 24 + 12;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    CGRect card = CGRectMake(16, 8, W - 32, self.bounds.size.height - 8 - 12);
    _card.frame = card;
    CGFloat cw = card.size.width, ch = card.size.height;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bg.frame = _card.bounds;
    CGFloat d = MAX(cw, ch) * 0.95;
    CGPoint centres[] = { CGPointMake(cw * 0.12, ch * 0.10), CGPointMake(cw * 0.92, ch * 0.85), CGPointMake(cw * 0.85, ch * 0.05) };
    for (NSUInteger i = 0; i < _glows.count; i++) {
        _glows[i].bounds = CGRectMake(0, 0, d * (i == 2 ? 0.6 : 1), d * (i == 2 ? 0.6 : 1));
        _glows[i].position = centres[i];
    }
    [CATransaction commit];

    CGFloat y = 26;
    _logoGlow.frame = CGRectMake((cw - 84) / 2, y, 84, 84);
    _logo.frame = _logoGlow.bounds;
    y += 84 + 16;
    // Pill sized to the text plus a block cursor; the cursor is a view so it can blink.
    [_title sizeToFit];
    CGFloat tw = _title.bounds.size.width, th = _title.bounds.size.height, cur = ceil(th * 0.50);
    CGFloat pw = 16 + tw + 4 + cur + 16;
    _wordmark.frame = CGRectMake((cw - pw) / 2, y, pw, 40);
    _title.frame = CGRectMake(16, (40 - th) / 2, tw, th);
    _cursor.frame = CGRectMake(16 + tw + 4, (40 - th) / 2 + th * 0.12, cur, th * 0.76);
    y += 40 + 2;
    _tagline.frame = CGRectMake(12, y, cw - 24, 20);
    y += 20;

    [_version sizeToFit];
    CGSize vs = _version.bounds.size;
    _version.frame = CGRectMake(cw - vs.width - 20 - 14, 14, vs.width + 20, 20);

    CGFloat inner = cw - 2 * 18;
    CGFloat chips = [self layoutChipsInWidth:inner];
    _chipBox.frame = CGRectMake(18, y + 18, inner, chips);

    [self startAnimating];
}

- (void)startAnimating {
    if (UIAccessibilityIsReduceMotionEnabled() || [_glows.firstObject animationForKey:@"drift"]) return;
    CGFloat cw = _card.bounds.size.width, ch = _card.bounds.size.height;
    if (cw < 1) return;
    CGPoint to[] = { CGPointMake(cw * 0.45, ch * 0.35), CGPointMake(cw * 0.55, ch * 0.70), CGPointMake(cw * 0.30, ch * 0.20) };
    double dur[] = { 9, 11, 13 };
    for (NSUInteger i = 0; i < _glows.count; i++) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position"];
        a.toValue = [NSValue valueWithCGPoint:to[i]];
        a.duration = dur[i];
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_glows[i] addAnimation:a forKey:@"drift"];
    }
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    pulse.fromValue = @0.45;
    pulse.toValue = @0.85;
    pulse.duration = 2.6;
    pulse.autoreverses = YES;
    pulse.repeatCount = HUGE_VALF;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_logoGlow.layer addAnimation:pulse forKey:@"pulse"];

    CAKeyframeAnimation *blink = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    blink.values = @[ @1, @0 ];
    blink.keyTimes = @[ @0, @0.5 ];
    blink.calculationMode = kCAAnimationDiscrete;
    blink.duration = 1.1;
    blink.repeatCount = HUGE_VALF;
    [_cursor.layer addAnimation:blink forKey:@"blink"];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) { for (CALayer *g in _glows) [g removeAllAnimations]; [_logoGlow.layer removeAllAnimations]; [_cursor.layer removeAllAnimations]; }
    else [self setNeedsLayout];
}

@end
