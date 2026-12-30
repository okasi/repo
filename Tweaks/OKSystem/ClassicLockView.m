// Everything is drawn in code. Sizes are iOS 6's, in points on its 320 pt wide
// screen, and are scaled up with the width of the phone. Greys, opacities and
// positions were measured from an iOS 6 screen, with and without the bars.
#import "ClassicLockView.h"

#define SLIDE_TEXT @"slide to unlock"
#define CL_ONE_BEFORE 0.050   // space taken off around a 1 in the clock, of the font size
#define CL_ONE_AFTER 0.088

static CGFloat CLScale(CGRect b) { return MAX(1, MIN(MIN(b.size.width, b.size.height) / 320.0, 1.35)); }
static UIColor *CLWhite(CGFloat w, CGFloat a) { return [UIColor colorWithWhite:w alpha:a]; }

static void CLFillGradient(CGContextRef c, CGRect r, NSArray<UIColor *> *colors, const CGFloat *stops) {
    NSMutableArray *cg = [NSMutableArray array];
    for (UIColor *u in colors) [cg addObject:(id)u.CGColor];
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColors(rgb, (__bridge CFArrayRef)cg, stops);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
}

// True circular corners; UIBezierPath's own rounded rects have iOS 7's smoother ones.
static UIBezierPath *CLRound(CGRect r, CGFloat radius) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    UIBezierPath *b = [UIBezierPath bezierPathWithCGPath:p];
    CGPathRelease(p);
    return b;
}

#pragma mark - Bars

// Dark glass: the wallpaper shows through, and the upper half is glossy.
@interface OKClassicBar : UIView
@end
@implementation OKClassicBar {
    CAGradientLayer *_upper, *_lower;
    CALayer *_dark, *_light, *_shade;
    BOOL _bottom;
}
- (instancetype)initForBottom:(BOOL)bottom {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _bottom = bottom;
    _upper = [CAGradientLayer layer];
    _lower = [CAGradientLayer layer];
    _dark = [CALayer layer];
    _light = [CALayer layer];
    _shade = [CALayer layer];
    if (bottom) {
        _upper.colors = @[ (id)CLWhite(0.39, 0.65).CGColor, (id)CLWhite(0.20, 0.50).CGColor ];
        _lower.colors = @[ (id)CLWhite(0, 0.40).CGColor, (id)CLWhite(0, 0.35).CGColor ];
        _dark.backgroundColor = CLWhite(0, 0.62).CGColor;     // edge towards the wallpaper
        _light.backgroundColor = CLWhite(0.55, 0.69).CGColor;
    } else {
        _upper.colors = @[ (id)CLWhite(0.37, 0.66).CGColor, (id)CLWhite(0.125, 0.575).CGColor ];
        _lower.colors = @[ (id)CLWhite(0, 0.555).CGColor, (id)CLWhite(0, 0.55).CGColor ];
        _light.backgroundColor = CLWhite(0.52, 0.66).CGColor;
        _dark.backgroundColor = CLWhite(0, 0.63).CGColor;
        _shade.backgroundColor = CLWhite(0, 0.115).CGColor;   // falls on the wallpaper below
    }
    for (CALayer *l in @[ _upper, _lower, _dark, _light, _shade ]) [self.layer addSublayer:l];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height, s = CLScale(self.superview.bounds);
    CGFloat px = 1 / UIScreen.mainScreen.scale;
    CGFloat (^R)(CGFloat) = ^CGFloat(CGFloat v) { return round(v * s / px) * px; };   // iOS 6 points to whole pixels
    CGRect (^rows)(CGFloat, CGFloat) = ^CGRect(CGFloat a, CGFloat b) { return CGRectMake(0, a, W, b - a); };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat first = _bottom ? R(2) : R(1), last = _bottom ? H : H - R(1);
    CGFloat split = R(_bottom ? 48 : 47.5);
    _upper.frame = rows(first, split);
    _lower.frame = rows(split, last);
    if (_bottom) {
        _dark.frame = rows(R(0.3), R(1.35));
        _light.frame = rows(R(1.35), first);
    } else {
        _light.frame = rows(0, first);
        _dark.frame = rows(last, H + R(0.35));
        _shade.frame = rows(H + R(0.35), H + R(2));
    }
    [CATransaction commit];
}
@end

#pragma mark - Slider

// The dark groove the knob runs in.
@interface OKClassicWell : UIView
@end
@implementation OKClassicWell
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) { self.opaque = NO; self.contentMode = UIViewContentModeRedraw; }
    return self;
}
- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat s = self.bounds.size.height / 52, r = 13 * s;
    CGRect b = CGRectMake(0, 0.5 * s, self.bounds.size.width, 51.5 * s);
    UIBezierPath *outer = CLRound(b, r);
    UIBezierPath *inner = CLRound(CGRectInset(b, s, s), r - s);
    CGContextSaveGState(c);
    [inner addClip];
    const CGFloat fill[] = { 0, 0.25, 0.5, 1 };
    CLFillGradient(c, b, @[ CLWhite(0.02, 0.81), CLWhite(0.07, 0.81), CLWhite(0.13, 0.81), CLWhite(0.23, 0.81) ], fill);
    CGContextRestoreGState(c);
    // Lit from above: the rim melts into the bar at the top and is light at the bottom.
    [outer appendPath:inner];
    outer.usesEvenOddFillRule = YES;
    [outer addClip];
    const CGFloat rim[] = { 0, 0.15, 0.5, 0.85, 1 };
    CLFillGradient(c, b, @[ CLWhite(0.08, 0.8), CLWhite(0.25, 0.8), CLWhite(0.34, 0.8), CLWhite(0.48, 0.8), CLWhite(0.6, 0.8) ], rim);
}
@end

@interface OKClassicKnob : UIView
@property (nonatomic, copy) void (^onActivate)(void);   // VoiceOver's double tap
@end
@implementation OKClassicKnob
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) { self.opaque = NO; self.contentMode = UIViewContentModeRedraw; }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat s = self.bounds.size.height / 44;
    self.layer.shadowOpacity = 0.7;
    self.layer.shadowRadius = 0.9 * s;
    self.layer.shadowOffset = CGSizeMake(0, s);
    self.layer.shadowPath = CLRound(self.bounds, 9.5 * s).CGPath;
}
// Grown or shrunk by d on every side.
- (UIBezierPath *)arrowInset:(CGFloat)d {
    CGFloat s = self.bounds.size.height / 44, x = CGRectGetMidX(self.bounds) - 14.5 * s;
    CGFloat k = d * 1.23;   // the slanted sides move further along x than the straight ones
    CGPoint (^P)(CGFloat, CGFloat) = ^CGPoint(CGFloat px, CGFloat py) { return CGPointMake(x + px * s, py * s); };
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:P(d, 16.5 + d)];
    [p addLineToPoint:P(17 + d, 16.5 + d)];
    [p addLineToPoint:P(17 + d, 10.5 + 2 * d)];
    [p addLineToPoint:P(32 - k - 0.5 * d, 22)];
    [p addLineToPoint:P(17 + d, 33.5 - 2 * d)];
    [p addLineToPoint:P(17 + d, 27.5 - d)];
    [p addLineToPoint:P(d, 27.5 - d)];
    [p closePath];
    return p;
}
- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect b = self.bounds;
    CGFloat s = b.size.height / 44;
    [CLRound(b, 9.5 * s) addClip];
    const CGFloat half[] = { 0, 0.5, 0.5, 1 };
    CLFillGradient(c, b, @[ CLWhite(1, 1), CLWhite(0.867, 1), CLWhite(0.82, 1), CLWhite(0.638, 1) ], half);

    // Engraved: a light edge just below, a dark line all around, then the fill.
    UIBezierPath *arrow = [self arrowInset:0];
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, 0.75 * s);
    [CLWhite(1, 0.72) setFill];
    [arrow fill];
    CGContextRestoreGState(c);
    CGRect a = CGRectMake(0, 10.5 * s, b.size.width, 23 * s);
    CGContextSaveGState(c);
    [arrow addClip];
    CLFillGradient(c, a, @[ CLWhite(0.44, 1), CLWhite(0.40, 1), CLWhite(0.44, 1), CLWhite(0.36, 1) ], half);
    CGContextRestoreGState(c);
    [[self arrowInset:0.5] addClip];
    CLFillGradient(c, a, @[ CLWhite(0.825, 1), CLWhite(0.64, 1), CLWhite(0.553, 1), CLWhite(0.40, 1) ], half);
}
- (BOOL)accessibilityActivate { if (_onActivate) _onActivate(); return YES; }
// A little more than the drawing, for thumbs.
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -8, -12), p); }
@end

// "slide to unlock" in dark grey with a light running through it. iOS 6's never stops, but
// every frame costs iOS the same 6 ms however little moves (measured: twice the work of a
// still Lock Screen). So: 30 frames a second, two passes, then one now and then. The rests
// are a timer's, because iOS keeps drawing for as long as an animation lasts, moving or not.
#define CL_PASS 1.8   // seconds
#define CL_REST 3.6
@interface OKClassicShimmer : UIView
@property (nonatomic) CGFloat size;   // of the font, in iOS 6 points
@property (nonatomic) BOOL awake;     // it can be seen
@end
@implementation OKClassicShimmer {
    CAGradientLayer *_light;
    UILabel *_label;
    NSTimer *_next;
    CGSize _laidOut;
    CGFloat _laidOutSize;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.userInteractionEnabled = NO;
    _light = [CAGradientLayer layer];
    _light.startPoint = CGPointMake(0, 0.5);
    _light.endPoint = CGPointMake(1, 0.5);
    NSMutableArray *colors = [NSMutableArray array];
    for (int i = 0; i <= 16; i++) [colors addObject:(id)CLWhite(1, 0.5 - 0.5 * cos(2 * M_PI * i / 16)).CGColor];
    _light.colors = colors;
    [self.layer addSublayer:_light];
    _label = [UILabel new];
    _label.text = SLIDE_TEXT;
    _label.textAlignment = NSTextAlignmentCenter;
    _label.adjustsFontSizeToFitWidth = YES;
    self.maskView = _label;
    return self;
}
- (void)setSize:(CGFloat)size { if (size != _size) { _size = size; [self setNeedsLayout]; } }
- (CGFloat)scale { return self.bounds.size.height / 28; }
- (void)setAwake:(BOOL)awake { if (awake != _awake) { _awake = awake; [self run]; } }
- (void)layoutSubviews {
    [super layoutSubviews];
    // The Lock Screen lays itself out often: that mustn't start the light over.
    if (CGSizeEqualToSize(self.bounds.size, _laidOut) && _size == _laidOutSize) return;
    _laidOut = self.bounds.size;
    _laidOutSize = _size;
    CGFloat s = [self scale];
    _label.frame = self.bounds;
    _label.font = [UIFont fontWithName:@"HelveticaNeue" size:_size * s];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _light.bounds = CGRectMake(0, 0, 80 * s, self.bounds.size.height);
    _light.position = CGPointMake(-80 * s, self.bounds.size.height / 2);   // out of sight between passes
    [CATransaction commit];
    [self run];
}
- (void)run {
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    self.backgroundColor = CLWhite(still ? 0.7 : 0.33, 1);
    [_next invalidate];
    _next = nil;
    [_light removeAnimationForKey:@"run"];
    if (!still) [self pass:2];
}
- (void)pass:(int)times {
    CGFloat s = [self scale], W = self.bounds.size.width, text = MIN(W, [_label intrinsicContentSize].width);
    if (!_awake || !self.window || !W) return;
    CGFloat from = (W - text) / 2 - 41 * s;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
    a.fromValue = @(from);
    a.toValue = @(from + text + 162 * s);
    a.duration = CL_PASS;
    a.repeatCount = times;
    a.preferredFrameRateRange = CAFrameRateRangeMake(30, 30, 30);
    [_light addAnimation:a forKey:@"run"];
    __weak typeof(self) weak = self;
    _next = [NSTimer scheduledTimerWithTimeInterval:times * CL_PASS + CL_REST repeats:NO block:^(NSTimer *t) { [weak pass:1]; }];
    _next.tolerance = 0.5;
}
- (void)dealloc { [_next invalidate]; }
- (void)didMoveToWindow { [super didMoveToWindow]; [self run]; }
@end

#pragma mark - Camera

@interface OKClassicCamera : UIButton
@property (nonatomic) BOOL bodyOnly;   // without the grip lines
@end
@implementation OKClassicCamera
// The view spans the bar's full 96 pt, so y below is the position in the bar.
- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat s = self.bounds.size.height / 96, cx = CGRectGetMidX(self.bounds), x = cx - 14 * s;
    // Two grip lines above and below, cut into the bar.
    const CGFloat lines[] = { 23.5, 27.5, 67.5, 71.5 };
    for (int i = 0; i < (_bodyOnly ? 0 : 4); i++) {
        CGRect cutout = CGRectMake(x, lines[i] * s, 28 * s, 1.5 * s);
        UIBezierPath *line = CLRound(cutout, 0.75 * s);
        CGContextSaveGState(c);   // lit edge: the same shape, 1 pt lower, without the line itself
        UIBezierPath *outside = [UIBezierPath bezierPathWithRect:CGRectInset(cutout, -2 * s, -3 * s)];
        [outside appendPath:line];
        outside.usesEvenOddFillRule = YES;
        [outside addClip];
        CGContextTranslateCTM(c, 0, s);
        [CLWhite(1, i < 2 ? 0.13 : 0.18) setFill];
        [line fill];
        CGContextRestoreGState(c);
        [CLWhite(0, i < 2 ? 0.48 : 0.25) setFill];
        [line fill];
    }
    // Body with the hump on top and the lens ring cut out.
    UIBezierPath *p = CLRound(CGRectMake(x, 39.2 * s, 28 * s, 20 * s), 3.6 * s);
    UIBezierPath *hump = [UIBezierPath bezierPath];
    [hump moveToPoint:CGPointMake(cx - 8 * s, 39.7 * s)];
    [hump addCurveToPoint:CGPointMake(cx - 4.8 * s, 36.8 * s) controlPoint1:CGPointMake(cx - 7 * s, 38.2 * s) controlPoint2:CGPointMake(cx - 6.2 * s, 36.8 * s)];
    [hump addLineToPoint:CGPointMake(cx + 4.8 * s, 36.8 * s)];
    [hump addCurveToPoint:CGPointMake(cx + 8 * s, 39.7 * s) controlPoint1:CGPointMake(cx + 6.2 * s, 36.8 * s) controlPoint2:CGPointMake(cx + 7 * s, 38.2 * s)];
    [hump closePath];
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeMake(0, -0.5 * s), 1.2 * s, CLWhite(0, 0.8).CGColor);
    CGContextBeginTransparencyLayer(c, NULL);
    [p appendPath:hump];
    CGContextSaveGState(c);
    [p addClip];
    CGRect body = CGRectMake(x, 36.8 * s, 28 * s, 22.4 * s);
    const CGFloat stops[] = { 0, 0.12, 0.5, 0.5, 1 };   // the same break as the bar and the knob
    CLFillGradient(c, body, @[ CLWhite(1, 1), CLWhite(0.985, 1), CLWhite(0.87, 1), CLWhite(0.83, 1), CLWhite(0.655, 1) ], stops);
    CGContextRestoreGState(c);
    UIBezierPath *ring = [UIBezierPath bezierPathWithArcCenter:CGPointMake(cx, 48.8 * s) radius:5.6 * s startAngle:0 endAngle:2 * M_PI clockwise:YES];
    ring.lineWidth = 2.8 * s;
    [ring strokeWithBlendMode:kCGBlendModeClear alpha:1];
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
}
@end

#pragma mark - Lock view

@implementation OKClassicLockView {
    OKClassicBar *_top, *_bottom;
    UIView *_status;
    UILabel *_time, *_date;
    OKClassicWell *_well;
    OKClassicShimmer *_text;
    OKClassicKnob *_knob;
    OKClassicCamera *_camera;
    NSDateFormatter *_timeFormat, *_dateFormat;
    NSTimer *_tick;
    CGFloat _x, _grab;      // knob travel, and where the finger holds it
    BOOL _away;
    // Dragging the camera up: a picture of the screen moves, with black behind it.
    UIView *_behind, *_picture;
    CGFloat _liftStart, _lastY, _speed;   // speed upwards, in points per second
    CFTimeInterval _lastTime;
    BOOL _opening, _held;
}

+ (CGFloat)statusHeightFor:(UIEdgeInsets)s { return MAX(s.top, 20); }
+ (CGFloat)topHeightForBounds:(CGRect)b safeArea:(UIEdgeInsets)s { return round([self statusHeightFor:s] + 96 * CLScale(b)); }
+ (CGFloat)bottomHeightForBounds:(CGRect)b safeArea:(UIEdgeInsets)s { return round(96 * CLScale(b) + s.bottom * 0.6); }

- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _showsCamera = YES;
    _status = [UIView new];
    _status.backgroundColor = CLWhite(0, 0.58);
    _status.userInteractionEnabled = NO;
    _top = [[OKClassicBar alloc] initForBottom:NO];
    _top.userInteractionEnabled = NO;
    _bottom = [[OKClassicBar alloc] initForBottom:YES];
    [self addSubview:_status];
    [self addSubview:_top];
    [self addSubview:_bottom];

    _time = [UILabel new];
    _date = [UILabel new];
    for (UILabel *l in @[ _time, _date ]) {
        l.textColor = UIColor.whiteColor;
        l.textAlignment = NSTextAlignmentCenter;
        l.adjustsFontSizeToFitWidth = YES;
        l.shadowColor = CLWhite(0, 0.5);
        l.shadowOffset = CGSizeMake(0, -0.5);
        [_top addSubview:l];
    }

    _well = [OKClassicWell new];
    _text = [OKClassicShimmer new];
    _knob = [OKClassicKnob new];
    _camera = [OKClassicCamera new];
    _camera.contentMode = UIViewContentModeRedraw;
    [_bottom addSubview:_well];
    [_well addSubview:_text];
    [_well addSubview:_knob];
    [_bottom addSubview:_camera];

    // Begins on touch-down, which stops the Lock Screen's own swipes (camera,
    // Today, notifications) from taking the finger over halfway.
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)];
    drag.minimumPressDuration = 0;
    drag.allowableMovement = CGFLOAT_MAX;
    [_knob addGestureRecognizer:drag];
    [_camera addTarget:self action:@selector(camera) forControlEvents:UIControlEventTouchUpInside];   // VoiceOver
    UILongPressGestureRecognizer *lift = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(lift:)];
    lift.minimumPressDuration = 0;
    lift.allowableMovement = CGFLOAT_MAX;
    [_camera addGestureRecognizer:lift];

    _knob.isAccessibilityElement = YES;
    _knob.accessibilityLabel = SLIDE_TEXT;
    __weak typeof(self) weak = self;
    _knob.onActivate = ^{ if (weak.onUnlock) weak.onUnlock(); };
    _knob.accessibilityTraits = UIAccessibilityTraitButton;
    _camera.accessibilityLabel = @"Camera";

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSNotificationName n in @[ NSCurrentLocaleDidChangeNotification, NSSystemTimeZoneDidChangeNotification ])
        [nc addObserver:self selector:@selector(localeChanged) name:n object:nil];
    for (NSNotificationName n in @[ NSSystemClockDidChangeNotification, UIApplicationSignificantTimeChangeNotification ])
        [nc addObserver:self selector:@selector(clockChanged) name:n object:nil];
    [nc addObserver:_text selector:@selector(run) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    [self localeChanged];
    return self;
}

- (void)dealloc {
    [_tick invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:_text];
}

#pragma mark Clock

- (void)localeChanged {
    dispatch_async(dispatch_get_main_queue(), ^{   // can arrive on any thread
        [NSTimeZone resetSystemTimeZone];
        self->_timeFormat = [NSDateFormatter new];
        [self->_timeFormat setLocalizedDateFormatFromTemplate:@"Jmm"];   // the user's 12/24 h, without AM/PM
        self->_dateFormat = [NSDateFormatter new];
        [self->_dateFormat setLocalizedDateFormatFromTemplate:@"EEEEMMMMd"];
        [self updateClock];
    });
}
- (void)clockChanged { dispatch_async(dispatch_get_main_queue(), ^{ [self updateClock]; }); }

// iOS 6's clock has a narrow 1; today's Helvetica Neue gives every digit the same width.
- (void)showTime:(NSString *)t date:(NSString *)d {
    if (![d isEqual:_date.text]) _date.text = d;
    CGFloat size = _time.font.pointSize;
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: _time.font }];
    for (NSUInteger i = 0; i + 1 < t.length; i++) {
        CGFloat k = ([t characterAtIndex:i] == '1' ? CL_ONE_AFTER : 0) + ([t characterAtIndex:i + 1] == '1' ? CL_ONE_BEFORE : 0);
        if (k) [a addAttribute:NSKernAttributeName value:@(-k * size) range:NSMakeRange(i, 1)];
    }
    if ([a isEqual:_time.attributedText]) return;
    _time.attributedText = a;
    [self setNeedsLayout];
}

- (void)updateClock {
    [_tick invalidate];
    _tick = nil;
    if (!_timeFormat) return;
    NSDate *now = [NSDate date];
    NSString *t = [_timeFormat stringFromDate:now], *d = [_dateFormat stringFromDate:now];
    [self showTime:t date:d];
    if (!self.window) return;
    __weak typeof(self) weak = self;
    _tick = [NSTimer scheduledTimerWithTimeInterval:60.05 - fmod(now.timeIntervalSince1970, 60) repeats:NO block:^(NSTimer *x) { [weak updateClock]; }];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self setHeld:NO];
    [self updateClock];
}

#pragma mark Layout

- (void)setAwake:(BOOL)awake { _text.awake = awake; }
- (BOOL)awake { return _text.awake; }

- (void)setShowsCamera:(BOOL)on {
    if (on == _showsCamera) return;
    _showsCamera = on;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    UIEdgeInsets safe = self.window ? self.window.safeAreaInsets : self.safeAreaInsets;
    CGFloat s = CLScale(b), W = b.size.width, H = b.size.height;
    CGFloat st = [OKClassicLockView statusHeightFor:safe];
    CGFloat th = [OKClassicLockView topHeightForBounds:b safeArea:safe], bh = [OKClassicLockView bottomHeightForBounds:b safeArea:safe];

    // bounds/center, because slideAway moves these with a transform.
    void (^place)(UIView *, CGRect) = ^(UIView *v, CGRect r) {
        v.bounds = CGRectMake(0, 0, r.size.width, r.size.height);
        v.center = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    };
    place(_status, CGRectMake(0, 0, W, st));
    place(_top, CGRectMake(0, st, W, th - st));
    place(_bottom, CGRectMake(0, H - bh, W, bh));

    _time.font = [UIFont fontWithName:@"HelveticaNeue-Light" size:64.5 * s];
    _date.font = [UIFont fontWithName:@"HelveticaNeue" size:17 * s];
    if (_time.text) [self showTime:_time.text date:_date.text];
    // A narrow 1 at either end counts for the centring as well.
    CGFloat ends = ([_time.text hasSuffix:@"1"] ? 1.4 : 0) - ([_time.text hasPrefix:@"1"] ? 2.4 : 0);
    _time.frame = CGRectMake(20 + ends * s, -7.3 * s, W - 40, 86 * s);
    _date.frame = CGRectMake(20, 66 * s, W - 40, 22 * s);

    CGFloat area = MIN(W, 320 * s), left = (W - area) / 2 + 20 * s, cam = _showsCamera ? 48 * s : 0;
    _camera.hidden = !_showsCamera;
    _well.frame = CGRectMake(left, 22 * s, area - 40 * s - cam, 52 * s);
    _camera.frame = CGRectMake(left + 244 * s, 0, 44 * s, 96 * s);   // 286 pt from the left at its centre
    CGFloat kw = [self knobWidth];
    _text.size = _showsCamera ? 21.5 : 22.5;
    _text.frame = CGRectMake((_showsCamera ? 4 : 5) * s + kw, 12 * s, _well.bounds.size.width - kw - 8 * s, 28 * s);
    [self placeKnob];
}

- (CGFloat)knobWidth { CGFloat s = CLScale(self.bounds); return (_showsCamera ? 58 : 68) * s; }
- (CGFloat)travel { return MAX(1, _well.bounds.size.width - [self knobWidth] - 8 * CLScale(self.bounds)); }
- (void)placeKnob {
    CGFloat s = CLScale(self.bounds);
    _knob.frame = CGRectMake(4 * s + _x, 4.4 * s, [self knobWidth], 44 * s);
    _text.alpha = MAX(0, 1 - _x / ([self travel] * 0.3));   // gone after the first third
}

// Only the bottom bar's controls take touches.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    return v == _knob || v == _camera ? v : nil;
}

#pragma mark Sliding

- (void)setHeld:(BOOL)held {
    if (held == _held) return;
    _held = held;
    if (_onHold) _onHold(held);
}
// Every way a touch can end leaves the first two states.
- (void)followHold:(UIGestureRecognizer *)g {
    [self setHeld:g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged];
}

- (void)drag:(UIGestureRecognizer *)g {
    [self followHold:g];
    CGFloat x = [g locationInView:_well].x;
    switch (g.state) {
        case UIGestureRecognizerStateBegan: {
            // Caught on its way back: carry on from where it is on screen.
            CALayer *shown = _knob.layer.presentationLayer ?: _knob.layer;
            _x = MAX(0, MIN(shown.frame.origin.x - 4 * CLScale(self.bounds), [self travel]));
            [_knob.layer removeAllAnimations];
            [_text.layer removeAnimationForKey:@"opacity"];
            _grab = x - _x;
            [self placeKnob];
            break;
        }
        case UIGestureRecognizerStateChanged:
            _x = MAX(0, MIN(x - _grab, [self travel]));
            [self placeKnob];
            break;
        case UIGestureRecognizerStateEnded:
            if (_x >= [self travel] - 1) { if (_onUnlock) _onUnlock(); else [self resetAnimated:YES]; break; }
            // fall through
        default:
            [self resetAnimated:YES];
    }
}

- (void)camera { if (_onCamera) _onCamera(NO, ^{}); }

- (void)lift:(UIGestureRecognizer *)g {
    [self followHold:g];
    CGFloat y = [g locationInView:nil].y, up = _liftStart - y;
    CFTimeInterval now = CACurrentMediaTime();
    switch (g.state) {
        case UIGestureRecognizerStateBegan:
            _liftStart = _lastY = y;
            _lastTime = now;
            _speed = 0;
            break;
        case UIGestureRecognizerStateChanged:
            if (now > _lastTime) _speed = _speed * 0.4 + (_lastY - y) / (now - _lastTime) * 0.6;
            _lastY = y;
            _lastTime = now;
            if (!_behind && up > 3) [self beginLift];
            if (!_opening) _picture.transform = CGAffineTransformMakeTranslation(0, -MAX(0, up));
            break;
        case UIGestureRecognizerStateEnded: {
            if (_opening) break;
            if (now - _lastTime > 0.1) _speed = 0;   // held still before letting go
            BOOL open = _speed > 300 || (up > self.bounds.size.height * 0.35 && _speed > -100);
            if (_behind) { if (open) [self finishLift]; else [self dropLift]; }
            else if (open || fabs(up) < 10) [self camera];
            break;
        }
        default:
            if (!_opening) [self dropLift];
    }
}

- (void)beginLift {
    UIView *host = _liftHost ? _liftHost() : nil, *picture = host && _screenPicture ? _screenPicture() : nil;
    if (!picture) return;
    _behind = [[UIView alloc] initWithFrame:host.bounds];
    _behind.backgroundColor = UIColor.blackColor;
    _behind.clipsToBounds = YES;
    CGFloat s = CLScale(host.bounds);
    OKClassicCamera *icon = [[OKClassicCamera alloc] initWithFrame:CGRectMake(0, 0, 88 * s, 192 * s)];
    icon.bodyOnly = YES;
    icon.opaque = NO;
    icon.backgroundColor = UIColor.clearColor;
    icon.alpha = 0.35;
    icon.center = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
    [_behind addSubview:icon];
    _picture = picture;
    _picture.frame = _behind.bounds;
    [_behind addSubview:_picture];
    [host addSubview:_behind];
}

- (void)finishLift {
    _opening = YES;
    UIView *behind = _behind;
    CGFloat H = _behind.bounds.size.height, left = H + _picture.transform.ty;
    [UIView animateWithDuration:MAX(0.12, MIN(0.3, left / MAX(_speed, 1))) delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self->_picture.transform = CGAffineTransformMakeTranslation(0, -H);
    } completion:^(BOOL finished) {
        if (self->_behind != behind) return;   // the screen went off meanwhile
        void (^done)(void) = ^{
            if (self->_behind != behind) return;
            self->_behind = self->_picture = nil;
            self->_opening = NO;
            [UIView animateWithDuration:0.15 animations:^{ behind.alpha = 0; } completion:^(BOOL f) { [behind removeFromSuperview]; }];
        };
        if (self->_onCamera) self->_onCamera(YES, done); else done();
        // Never leave the Lock Screen covered, even if Camera doesn't answer.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), done);
    }];
}

// Falls back down and bounces once.
- (void)dropLift {
    if (!_behind) return;
    _opening = YES;
    UIView *behind = _behind;
    CGFloat from = _picture.transform.ty, bounce = MAX(from * 0.12, -24);
    double fall = 0.12 + 0.2 * MIN(1, -from / MAX(1, behind.bounds.size.height));
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.y"];
    a.values = @[ @(from), @0, @(bounce), @0 ];
    a.duration = fall + 0.24;
    a.keyTimes = @[ @0, @(fall / a.duration), @((fall + 0.12) / a.duration), @1 ];
    CAMediaTimingFunction *in = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn], *out = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    a.timingFunctions = @[ in, out, in ];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ if (self->_behind == behind) [self endLift]; }];
    _picture.transform = CGAffineTransformIdentity;
    [_picture.layer addAnimation:a forKey:@"drop"];
    [CATransaction commit];
}

- (void)endLift {
    [_behind removeFromSuperview];
    _behind = _picture = nil;
    _opening = NO;
}

- (void)slideAway {
    _away = YES;
    CGFloat up = CGRectGetMaxY(_top.frame), down = _bottom.bounds.size.height + 4;
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self->_top.transform = CGAffineTransformMakeTranslation(0, -up);
        self->_bottom.transform = CGAffineTransformMakeTranslation(0, down);
        self->_bottom.alpha = self->_status.alpha = 0;   // the clock keeps its strength on the way out
    } completion:nil];
}

- (void)resetAnimated:(BOOL)animated {
    if (!animated) {
        for (UIGestureRecognizer *g in _camera.gestureRecognizers) { g.enabled = NO; g.enabled = YES; }   // lets go of a drag
        [_picture.layer removeAllAnimations];
        [self endLift];
        [self setHeld:NO];
    }
    if (!_away && _x == 0) return;
    _away = NO;
    _x = 0;
    void (^back)(void) = ^{
        self->_top.transform = self->_bottom.transform = CGAffineTransformIdentity;
        self->_status.alpha = self->_bottom.alpha = 1;
        [self placeKnob];
    };
    if (animated) [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:back completion:nil];
    else { for (UIView *v in @[ _status, _top, _bottom, _knob, _text ]) [v.layer removeAllAnimations]; back(); }
}
@end
