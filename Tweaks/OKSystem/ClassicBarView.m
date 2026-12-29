// iOS 6.1.3's status bar. The order, spacing and removal of items, the text and the
// battery's level follow its UIStatusBarLayoutManager and UIStatusBarItemView classes.
#import "ClassicBarView.h"
#import "../../Shared/OKLook.h"

static NSMutableDictionary *sImages;
UIImage *OKLookImage(NSString *name) {
    if (!sImages) sImages = [NSMutableDictionary new];
    UIImage *i = sImages[name];
    if (!i) {
        i = [UIImage imageWithContentsOfFile:[NSString stringWithFormat:@"%@/%@@2x.png", OK_LOOK_DIR, name]];
        if (i) sImages[name] = i;   // a missing one may be there later
    }
    return i;
}
void OKLookForgetImages(void) { [sImages removeAllObjects]; }

@interface OKBarItem : NSObject
@property (nonatomic) CGFloat width, left, right;   // the last two: room it asks for beyond the usual 6 points
@property (nonatomic) CGFloat padding;
@property (nonatomic) int priority;                 // the lowest goes first when there isn't enough room
@property (nonatomic, copy) void (^draw)(CGFloat x);
@property (nonatomic, copy) NSString *name;         // only for those treated specially
@property (nonatomic) CGFloat x;
@end
@implementation OKBarItem
@end

@implementation OKClassicBarView {
    UIImageView *_base;
    id _backdrop;
    UIImageView *_glyphs;
    UIActivityIndicatorView *_spinner;
    CGFloat _drawnWidth;   // 0: draw again
}

- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;   // iOS's own items still speak for themselves
    _base = [UIImageView new];
    _glyphs = [UIImageView new];
    [self addSubview:_base];
    [self addSubview:_glyphs];
    return self;
}

- (void)changed { _drawnWidth = 0; [self setNeedsLayout]; }
- (void)setItems:(NSDictionary *)d {
    if ([_items isEqual:d]) return;
    _items = [d copy];
    [self changed];
}
- (void)setBase:(id)base {
    if (_backdrop == base || [_backdrop isEqual:base]) return;
    _backdrop = base;
    [self changed];
}
- (id)base { return _backdrop; }

#pragma mark - Items

- (UIImage *)glyph:(NSString *)name {
    return OKLookImage([@"WhiteOnBlackEtch_" stringByAppendingString:name]);
}

- (OKBarItem *)itemWithImage:(NSString *)name priority:(int)p {
    UIImage *i = [self glyph:name];
    if (!i) return nil;
    OKBarItem *t = [OKBarItem new];
    t.width = i.size.width; t.padding = 6; t.priority = p;
    t.draw = ^(CGFloat x) { [i drawAtPoint:CGPointMake(x, 0)]; };
    return t;
}

- (OKBarItem *)itemWithText:(NSString *)s size:(CGFloat)size priority:(int)p {
    if (!s.length) return nil;
    UIFont *font = [UIFont fontWithName:@"HelveticaNeue-Bold" size:size];
    CGSize z = [s sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat h = round(z.height);
    OKBarItem *t = [OKBarItem new];
    t.width = ceil(z.width); t.padding = 6; t.priority = p;
    t.draw = ^(CGFloat x) {
        // iOS 6 rounds the line's place, then moves it up by half a point.
        CGFloat y = floor((20 - h) / 2) - 0.5;
        void (^put)(CGFloat, UIColor *) = ^(CGFloat dy, UIColor *c) {
            [s drawAtPoint:CGPointMake(x, y + dy) withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: c}];
        };
        put(-1, [UIColor colorWithWhite:0 alpha:.25]);
        put(-.5, [UIColor colorWithWhite:0 alpha:.34]);
        put(0, UIColor.whiteColor);
    };
    return t;
}

// A level of 15 points inside a battery's outline.
- (void)drawLevel:(NSString *)insides at:(CGFloat)x capacity:(CGFloat)c {
    CGFloat cap = 1, w = round(c / 100 * 15) + (c < 80 ? 1 : 0);
    UIImage *i = [[self glyph:insides] stretchableImageWithLeftCapWidth:cap topCapHeight:0];
    [i drawInRect:CGRectMake(x + 2, 0, MAX(2, w) + 2 * cap, 20)];
}

- (OKBarItem *)battery {
    NSNumber *level = _items[@"battery"];
    if (!level) return nil;
    int state = [_items[@"batteryState"] intValue];
    OKBarItem *t = [self itemWithImage:state == 1 ? @"BatteryCharging" : state == 2 ? @"BatteryCharged" : @"BatteryDrainingBG" priority:18];
    t.right = -1;
    if (state == 1 || state == 2 || !t) return t;
    void (^outline)(CGFloat) = t.draw;
    __weak OKClassicBarView *me = self;
    t.draw = ^(CGFloat x) {
        outline(x);
        [me drawLevel:level.doubleValue <= 20 ? @"BatteryDrainingInsidesLow" : @"BatteryDrainingInsides" at:x capacity:level.doubleValue];
    };
    return t;
}

- (OKBarItem *)headset {
    NSNumber *level = _items[@"headset"];
    OKBarItem *t = level ? [self itemWithImage:@"HeadsetBatteryBG" priority:2] : nil;
    if (!t) return nil;
    void (^outline)(CGFloat) = t.draw;
    __weak OKClassicBarView *me = self;
    t.draw = ^(CGFloat x) {
        outline(x);
        CGContextRef c = UIGraphicsGetCurrentContext();
        CGContextSaveGState(c);   // it is shorter than the phone's battery
        CGContextTranslateCTM(c, x + 2, 0);
        CGContextScaleCTM(c, 13.0 / 15, 1);
        [me drawLevel:@"BatteryDrainingInsides" at:-2 capacity:level.doubleValue];
        CGContextRestoreGState(c);
    };
    return t;
}

- (OKBarItem *)empty:(NSString *)name width:(CGFloat)w priority:(int)p {
    OKBarItem *t = [OKBarItem new];
    t.width = w; t.padding = 6; t.priority = p; t.name = name;
    return t;
}

- (NSMutableArray<OKBarItem *> *)leftItems {
    NSMutableArray *a = [NSMutableArray new];
    void (^add)(OKBarItem *) = ^(OKBarItem *t) { if (t) [a addObject:t]; };
    if ([_items[@"nav"] length]) {   // iOS 6 had no way back to the last app; it takes the place iOS gives it
        OKBarItem *t = [self itemWithText:_items[@"nav"] size:14 priority:19];
        t.name = @"nav";
        add(t);
        return a;
    }
    if (_items[@"airplane"]) add([self itemWithImage:@"Airplane" priority:18]);
    if (_items[@"signal"]) {
        OKBarItem *t = [self itemWithImage:[NSString stringWithFormat:@"%d_Bars", MAX(0, MIN(5, [_items[@"signal"] intValue]))] priority:18];
        t.right = -3;
        add(t);
    }
    OKBarItem *service = [self itemWithText:_items[@"service"] size:14 priority:18];
    service.padding = 5; service.name = @"service";
    add(service);
    NSString *net = _items[@"network"];
    if (net) {
        OKBarItem *t = [self itemWithImage:net priority:12] ?: [self itemWithText:net size:13 priority:12];
        t.left = [net hasSuffix:@"WifiBars"] ? 0 : [net isEqual:@"DataTypeiOSHotspot"] ? 1 : 4;
        add(t);
    }
    if (_items[@"forward"]) add([self itemWithImage:@"CallForward" priority:4]);
    if (_items[@"vpn"]) add([self itemWithImage:@"VPN" priority:3]);
    if (_items[@"activity"]) add([self empty:@"activity" width:14 priority:9]);
    return a;
}

- (NSMutableArray<OKBarItem *> *)rightItems {
    NSMutableArray *a = [NSMutableArray new];
    void (^add)(OKBarItem *) = ^(OKBarItem *t) { if (t) [a addObject:t]; };
    add([self battery]);
    OKBarItem *percent = [self itemWithText:_items[@"percent"] size:14 priority:1];
    percent.right = -3;
    add(percent);
    add([self headset]);
    if (_items[@"bluetooth"]) add([self itemWithImage:@"BluetoothConnected" priority:10]);
    if (_items[@"airplay"]) add([self itemWithImage:@"AirPlay" priority:15]);
    if (_items[@"tty"]) add([self itemWithImage:@"TTY" priority:13]);
    if (_items[@"alarm"]) add([self itemWithImage:@"Alarm" priority:8]);
    if (_items[@"location"]) add([self itemWithImage:@"Location" priority:7]);
    if (_items[@"rotation"]) add([self itemWithImage:@"RotationLock" priority:11]);
    if (_items[@"siri"]) add([self itemWithImage:@"Siri" priority:19]);
    // iOS's camera and microphone dot: never the one to go.
    if (_items[@"dot"]) add([self empty:@"dot" width:[_items[@"dot"] doubleValue] priority:20]);
    return a;
}

- (NSMutableArray<OKBarItem *> *)centerItems {
    NSMutableArray *a = [NSMutableArray new];
    OKBarItem *time = [self itemWithText:_items[@"time"] size:14 priority:18];
    OKBarItem *quiet = _items[@"quiet"] ? [self itemWithImage:@"QuietMode" priority:18] : nil;
    if (time) [a addObject:time];
    if (quiet) [a addObject:quiet];
    return a;
}

// The middle of a name that is too long becomes an ellipsis.
- (NSString *)text:(NSString *)s within:(CGFloat)width {
    NSDictionary *a = @{NSFontAttributeName: [UIFont fontWithName:@"HelveticaNeue-Bold" size:14]};
    for (NSInteger keep = (NSInteger)s.length - 1; keep > 0; keep--) {
        NSString *t = [NSString stringWithFormat:@"%@\u2026%@", [s substringToIndex:keep - keep / 2], [s substringFromIndex:s.length - keep / 2]];
        if (ceil([t sizeWithAttributes:a].width) <= width) return t;
    }
    return nil;
}

#pragma mark - Layout

- (CGFloat)needed:(OKBarItem *)t { return ceil(t.width + t.padding + t.left + t.right); }

- (void)drawItems {
    CGFloat W = self.bounds.size.width;
    NSMutableArray<OKBarItem *> *left = [self leftItems], *right = [self rightItems], *center = [self centerItems];
    for (int tries = 0; ; tries++) {
        CGFloat at = 4, leftEnd = 0, rightStart = W, centerStart = W, centerEnd = 0;
        for (OKBarItem *t in left) { t.x = at + t.left; leftEnd = t.x + t.width; at = floor(at + [self needed:t]); }
        at = W - 4;
        for (OKBarItem *t in right) { t.x = at - (t.right + t.width); rightStart = t.x; at = floor(at - [self needed:t]); }
        at = floor(W / 2);
        for (OKBarItem *t in center) {
            if (t == center.firstObject) {
                t.x = at - round(t.width / 2);
                centerEnd = t.x + t.width;
                at = floor(at - round(t.width / 2 + t.padding + t.left));
            } else { t.x = at - (t.right + t.width); at = floor(at - [self needed:t]); }
            centerStart = t.x;
        }
        // Too much on one side: the least important goes, and a long carrier name is cut last.
        BOOL leftOver = leftEnd > (center.count ? centerStart : rightStart), rightOver = center.count && rightStart < centerEnd;
        if ((!leftOver && !rightOver) || tries > 20) break;
        NSMutableArray<OKBarItem *> *side = leftOver ? left : right;
        OKBarItem *least = nil;
        for (OKBarItem *t in side) if (t.priority < 18 && (!least || t.priority < least.priority)) least = t;
        if (least) { [side removeObject:least]; continue; }
        OKBarItem *text = nil;
        for (OKBarItem *t in side) if (t.name.length && ([t.name isEqual:@"service"] || [t.name isEqual:@"nav"])) text = t;
        if (!text) break;
        CGFloat over = leftEnd - (center.count ? centerStart : rightStart);
        OKBarItem *cut = [self itemWithText:[self text:_items[text.name] within:text.width - over] size:14 priority:text.priority];
        if (!cut) { [side removeObject:text]; continue; }
        cut.padding = text.padding;
        [side replaceObjectAtIndex:[side indexOfObject:text] withObject:cut];   // without its name: cut only once
    }

    _dotFrame = CGRectZero;
    OKBarItem *activity = nil;
    for (OKBarItem *t in [left arrayByAddingObjectsFromArray:right]) {
        CGRect r = CGRectMake(t.x, 0, t.width, 20);
        if ([t.name isEqual:@"dot"]) _dotFrame = r;
        if ([t.name isEqual:@"activity"]) activity = t;
    }
    if (activity) {
        if (!_spinner) {
            _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            _spinner.color = UIColor.whiteColor;
            _spinner.transform = CGAffineTransformMakeScale(.7, .7);
            [self addSubview:_spinner];
        }
        _spinner.center = CGPointMake(activity.x + activity.width / 2, 10);
        [_spinner startAnimating];
    } else {
        [_spinner removeFromSuperview];
        _spinner = nil;
    }

    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = NO;
    f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    _glyphs.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(W, 20) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        for (NSArray *side in @[left, center, right]) for (OKBarItem *t in side) if (t.draw) t.draw(t.x);
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    _base.frame = self.bounds;
    _glyphs.frame = CGRectMake(0, 0, W, 20);
    if (!W || _drawnWidth == W) return;
    _drawnWidth = W;
    BOOL picture = [_backdrop isKindOfClass:NSString.class];
    // The coloured bars are 40 points tall there, for a second line of text; iOS has room for one.
    _base.image = picture ? OKLookImage(_backdrop) : nil;
    _base.backgroundColor = [_backdrop isKindOfClass:UIColor.class] ? _backdrop : nil;
    _glyphs.alpha = _spinner.alpha = picture ? 1 : .75;
    [self drawItems];
}
@end
