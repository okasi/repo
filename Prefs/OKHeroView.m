// The header at the top of Settings → OkasiKit: a plain black card with the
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
    UIView *_wordmark;   // ">okasi_kit" plus a blinking cursor
    UIView *_cursor;
    NSTimer *_blink;     // runs only while the header is in a window
    UILabel *_title, *_tagline, *_version;
    UIView *_chipBox;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;

    _card = [UIView new];
    _card.backgroundColor = OKHex(0x0B0B0D);
    _card.layer.cornerRadius = 28;
    if (@available(iOS 13.0, *)) _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.masksToBounds = YES;
    _card.layer.borderWidth = 1;
    _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    [self addSubview:_card];

    _wordmark = [UIView new];
    [_card addSubview:_wordmark];

    _title = [UILabel new];
    _title.text = @">okasi_kit";
    _title.font = [UIFont monospacedSystemFontOfSize:32 weight:UIFontWeightBold];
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
    return 8 + 40 + 44 + 6 + 20 + (chips ? 18 + chips : 0) + 24 + 12;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    CGRect card = CGRectMake(16, 8, W - 32, self.bounds.size.height - 8 - 12);
    _card.frame = card;
    CGFloat cw = card.size.width;

    CGFloat y = 40;
    // The text plus a block cursor; the cursor is a view so it can blink.
    [_title sizeToFit];
    CGFloat tw = _title.bounds.size.width, th = _title.bounds.size.height, cur = ceil(th * 0.50);
    CGFloat pw = tw + 5 + cur;
    _wordmark.frame = CGRectMake((cw - pw) / 2, y, pw, 44);
    _title.frame = CGRectMake(0, (44 - th) / 2, tw, th);
    _cursor.frame = CGRectMake(tw + 5, (44 - th) / 2 + th * 0.12, cur, th * 0.76);
    y += 44 + 6;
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

// A timer and not an animation: while one of those runs, iOS draws the screen 60 times a
// second, also when it only goes on and off (7% CPU instead of 3% with this page open).
- (void)startAnimating {
    if (UIAccessibilityIsReduceMotionEnabled() || _blink || !self.window) return;
    __weak UIView *cursor = _cursor;
    _blink = [NSTimer scheduledTimerWithTimeInterval:0.55 repeats:YES block:^(NSTimer *t) { cursor.hidden = !cursor.hidden; }];
    _blink.tolerance = 0.05;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) { [self setNeedsLayout]; return; }
    [_blink invalidate];
    _blink = nil;
    _cursor.hidden = NO;
}

@end
