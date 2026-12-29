// Charts of the Battery History page.
#import "OKHistoryView.h"

static const CGFloat kPad = 14, kTitle = 44, kPlot = 112, kTimes = 24, kAxis = 40;

void OKHistorySpan(OKHistoryRange range, NSData *samples, uint32_t *from, uint32_t *to) {
    NSUInteger n;
    const OKBatSample *s = OKSamples(samples, &n);
    *to = (uint32_t)time(NULL);
    uint32_t days = range == OKHistoryDay ? 1 : range == OKHistoryWeek ? 7 : 30;
    *from = *to - days * 86400;
    if (range == OKHistoryAll && n) *from = MIN(s[0].time, *to - 86400);
}

typedef double (^OKValue)(const OKBatSample *s);   // NAN: not known

// UIRectFill replaces what is there; the system's fill colours are translucent.
static void OKFill(CGRect r) { UIRectFillUsingBlendMode(r, kCGBlendModeNormal); }

#pragma mark - One chart

@interface OKHistoryChart : UIView
@property (copy) NSString *title;
@property (strong) UIColor *color;
@property (copy) OKValue value;
@property (copy) NSString *(^format)(double v);
@property (copy) NSString *(^axis)(double v);
@property (copy) NSString *summary;       // on the right while nothing is touched
@property (copy) NSString *spoken;
@property double low, high, step;         // of the scale
@property BOOL fill;                      // from the zero line (level, power)
@property (copy) void (^onTouch)(NSNumber *time);
@property (strong, nonatomic) NSNumber *mark;
- (void)setSamples:(NSData *)samples from:(uint32_t)from to:(uint32_t)to range:(OKHistoryRange)range;
@end

@interface OKHistoryChart () <UIGestureRecognizerDelegate>
@end

@implementation OKHistoryChart {
    NSData *_samples;
    uint32_t _from, _to;
    OKHistoryRange _range;
    UILabel *_titleLabel, *_valueLabel;
}

- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    self.layer.cornerRadius = 10;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.contentMode = UIViewContentModeRedraw;
    _titleLabel = [UILabel new];
    _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _valueLabel = [UILabel new];
    _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    _valueLabel.textColor = UIColor.secondaryLabelColor;
    _valueLabel.textAlignment = NSTextAlignmentRight;
    _valueLabel.adjustsFontSizeToFitWidth = YES;
    _valueLabel.minimumScaleFactor = 0.7;
    [self addSubview:_titleLabel];
    [self addSubview:_valueLabel];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(touched:)];
    pan.delegate = self;
    [self addGestureRecognizer:pan];
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(touched:)]];
    self.isAccessibilityElement = YES;
    return self;
}

// Only sideways drags: up and down scrolls the page.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:self];
    return fabs(v.x) > fabs(v.y);
}

- (CGRect)plot { return CGRectMake(kPad, kTitle, self.bounds.size.width - kPad - kAxis, kPlot); }

- (void)touched:(UIGestureRecognizer *)g {
    BOOL tap = [g isKindOfClass:UITapGestureRecognizer.class];
    if (!tap && (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled)) return;   // stays, to be read
    CGRect p = self.plot;
    double x = MIN(1, MAX(0, ([g locationInView:self].x - p.origin.x) / p.size.width));
    if (self.onTouch) self.onTouch(@(_from + x * (_to - _from)));
}

- (void)setSamples:(NSData *)samples from:(uint32_t)from to:(uint32_t)to range:(OKHistoryRange)range {
    _samples = samples; _from = from; _to = to; _range = range;
    [self showValue];
    [self setNeedsDisplay];
}

- (void)setMark:(NSNumber *)mark { _mark = mark; [self showValue]; [self setNeedsDisplay]; }

// The record nearest to the touched time, if there is one close by.
- (const OKBatSample *)marked {
    if (!_mark) return NULL;
    NSUInteger n, best = NSNotFound;
    const OKBatSample *s = OKSamples(_samples, &n);
    double t = _mark.doubleValue, d = OK_HISTORY_GAP;
    for (NSUInteger i = 0; i < n; i++) {
        double e = fabs(s[i].time - t);
        if (e < d && !isnan(self.value(&s[i]))) { d = e; best = i; }
    }
    return best == NSNotFound ? NULL : &s[best];
}

- (void)showValue {
    _titleLabel.text = self.title;
    const OKBatSample *m = [self marked];
    if (m) {
        static NSDateFormatter *f;
        if (!f) f = [NSDateFormatter new];
        [f setLocalizedDateFormatFromTemplate:_range == OKHistoryDay ? @"jmm" : _range == OKHistoryWeek ? @"Ejmm" : @"dMMMjmm"];
        _valueLabel.text = [NSString stringWithFormat:@"%@ · %@", [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:m->time]], self.format(self.value(m))];
        _valueLabel.textColor = UIColor.labelColor;
    } else {
        _valueLabel.text = _mark ? @"No record" : self.summary;
        _valueLabel.textColor = UIColor.secondaryLabelColor;
    }
    self.accessibilityLabel = self.title;
    self.accessibilityValue = self.spoken ?: self.summary;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width - 2 * kPad, t = MIN(w * 0.6, ceil([_titleLabel sizeThatFits:CGSizeMake(w, 30)].width));
    _titleLabel.frame = CGRectMake(kPad, 10, t, 22);
    _valueLabel.frame = CGRectMake(kPad + t + 8, 10, w - t - 8, 22);
}

// Where the time labels go: on whole hours or midnights.
- (NSArray<NSDate *> *)ticksWithFormat:(NSString **)format {
    NSCalendar *cal = NSCalendar.currentCalendar;
    double days = (_to - _from) / 86400.0;
    NSCalendarUnit unit = _range == OKHistoryDay ? NSCalendarUnitHour : NSCalendarUnitDay;
    NSInteger every = _range == OKHistoryDay ? 6 : days <= 8 ? 1 : (NSInteger)ceil(days / 5);
    *format = _range == OKHistoryDay ? @"j" : days <= 8 ? @"ccc" : @"dMMM";
    NSDate *from = [NSDate dateWithTimeIntervalSince1970:_from], *to = [NSDate dateWithTimeIntervalSince1970:_to];
    NSDate *d = [cal startOfDayForDate:from];
    NSMutableArray *ticks = [NSMutableArray array];
    for (int i = 0; i < 400 && [d compare:to] == NSOrderedAscending; i++) {
        if ([d compare:from] != NSOrderedAscending) [ticks addObject:d];
        d = [cal dateByAddingUnit:unit value:every toDate:d options:0];
    }
    return ticks;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect p = self.plot;
    CGFloat px = 1 / UIScreen.mainScreen.scale;
    NSUInteger n;
    const OKBatSample *s = OKSamples(_samples, &n);
    double span = MAX(1, (double)_to - _from), low = self.low, high = self.high;
    CGFloat (^X)(double) = ^CGFloat(double t) { return p.origin.x + (t - self->_from) / span * p.size.width; };
    CGFloat (^Y)(double) = ^CGFloat(double v) { return CGRectGetMaxY(p) - (MIN(high, MAX(low, v)) - low) / (high - low) * p.size.height; };
    NSDictionary *ink = @{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: UIColor.secondaryLabelColor };

    // While on a charger.
    [UIColor.tertiarySystemFillColor setFill];
    for (NSUInteger i = 0; i + 1 < n; i++) {
        if (!(s[i].flags & OKBatPlugged)) continue;
        NSUInteger j = i;
        while (j + 1 < n && s[j + 1].time - s[j].time < OK_HISTORY_GAP && (s[j].flags & OKBatPlugged)) j++;
        double a = MAX(s[i].time, _from), b = MIN(s[j].time, _to);
        if (b > a) OKFill(CGRectMake(X(a), p.origin.y, MAX(px, X(b) - X(a)), p.size.height));
        i = MAX(i, j - (j > i));
    }

    // Scale.
    for (double v = ceil(low / self.step) * self.step; v <= high + 1e-6; v += self.step) {
        CGFloat y = round(Y(v) / px) * px;
        [fabs(v) < 1e-6 && low < 0 ? UIColor.secondaryLabelColor : UIColor.separatorColor setFill];
        OKFill(CGRectMake(p.origin.x, y - px / 2, p.size.width, px));
        NSString *t = self.axis(v);
        CGSize z = [t sizeWithAttributes:ink];
        [t drawAtPoint:CGPointMake(CGRectGetMaxX(p) + 6, y - z.height / 2) withAttributes:ink];
    }
    NSString *format;
    NSArray<NSDate *> *ticks = [self ticksWithFormat:&format];
    NSDateFormatter *f = [NSDateFormatter new];
    [f setLocalizedDateFormatFromTemplate:format];
    CGFloat lastEnd = 0;
    for (NSDate *d in ticks) {
        CGFloat x = X(d.timeIntervalSince1970);
        [UIColor.separatorColor setFill];
        OKFill(CGRectMake(round(x / px) * px, CGRectGetMaxY(p), px, 5));
        NSString *t = [f stringFromDate:d];
        CGFloat w = [t sizeWithAttributes:ink].width, at = MIN(MAX(p.origin.x, x - w / 2), CGRectGetMaxX(p) + kAxis - 6 - w);
        if (at < lastEnd + 6) continue;
        [t drawAtPoint:CGPointMake(at, CGRectGetMaxY(p) + 6) withAttributes:ink];
        lastEnd = at + w;
    }

    // The line: one point per 1.5 pt, the average of what falls into it, with a
    // faint band for the lowest and highest.
    NSUInteger columns = MAX(1, (NSUInteger)(p.size.width / 1.5));
    UIBezierPath *line = [UIBezierPath bezierPath], *area = [UIBezierPath bezierPath], *band = [UIBezierPath bezierPath];
    CGFloat zero = Y(MAX(low, 0)), startX = 0, prevX = 0, prevMin = 0, prevMax = 0, lastX = NAN, lastY = NAN;
    uint32_t prevTime = 0;
    BOOL open = NO;
    NSUInteger i = 0;
    while (i < n && s[i].time < _from) i++;
    while (i < n && s[i].time <= _to) {
        NSUInteger col = (NSUInteger)((s[i].time - _from) / span * columns);
        double sum = 0, lo = INFINITY, hi = -INFINITY, tsum = 0;
        uint32_t first = s[i].time, last = first;
        int count = 0;
        for (; i < n && s[i].time <= _to && (NSUInteger)((s[i].time - _from) / span * columns) == col; i++) {
            double v = self.value(&s[i]);
            if (isnan(v)) continue;
            sum += v; lo = MIN(lo, v); hi = MAX(hi, v); tsum += s[i].time - first; last = s[i].time; count++;
        }
        if (!count) continue;
        CGFloat x = X(first + tsum / count), y = Y(sum / count);
        BOOL gap = open && first - prevTime > OK_HISTORY_GAP;
        if (gap) { [area addLineToPoint:CGPointMake(prevX, zero)]; [area addLineToPoint:CGPointMake(startX, zero)]; [area closePath]; }
        if (!open || gap) {
            [line moveToPoint:CGPointMake(x, y)];
            [area moveToPoint:CGPointMake(x, zero)];
            [area addLineToPoint:CGPointMake(x, y)];
            startX = x;
        } else {
            [line addLineToPoint:CGPointMake(x, y)];
            [area addLineToPoint:CGPointMake(x, y)];
            [band moveToPoint:CGPointMake(prevX, prevMin)];
            [band addLineToPoint:CGPointMake(prevX, prevMax)];
            [band addLineToPoint:CGPointMake(x, Y(hi))];
            [band addLineToPoint:CGPointMake(x, Y(lo))];
            [band closePath];
        }
        open = YES; prevX = x; prevMin = Y(lo); prevMax = Y(hi); prevTime = last; lastX = x; lastY = y;
    }
    if (open) { [area addLineToPoint:CGPointMake(prevX, zero)]; [area addLineToPoint:CGPointMake(startX, zero)]; [area closePath]; }
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectInset(p, -2, -2));
    if (self.fill) { [[self.color colorWithAlphaComponent:0.16] setFill]; [area fill]; }
    [[self.color colorWithAlphaComponent:0.25] setFill];
    [band fill];
    line.lineWidth = 2; line.lineJoinStyle = kCGLineJoinRound; line.lineCapStyle = kCGLineCapRound;
    [self.color setStroke];
    [line stroke];
    CGContextRestoreGState(c);

    const OKBatSample *m = [self marked];
    if (_mark) {
        CGFloat x = m ? X(MAX(m->time, _from)) : X(_mark.doubleValue);
        [UIColor.secondaryLabelColor setFill];
        OKFill(CGRectMake(round(x / px) * px, p.origin.y, px, p.size.height));
    }
    if (m) { lastX = X(MAX(m->time, _from)); lastY = Y(self.value(m)); }
    if (!isnan(lastX) && (m || !_mark)) {   // the touched point, or the newest
        CGRect dot = CGRectMake(lastX - 4, lastY - 4, 8, 8);
        [self.backgroundColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(dot, -2, -2)] fill];
        [self.color setFill];
        [[UIBezierPath bezierPathWithOvalInRect:dot] fill];
    }
}
@end

#pragma mark - All of them

@implementation OKHistoryView {
    UISegmentedControl *_ranges;
    UILabel *_note;
    NSArray<OKHistoryChart *> *_charts;   // level, temperature, power, capacity
}

- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _ranges = [[UISegmentedControl alloc] initWithItems:@[ @"24 Hours", @"7 Days", @"30 Days", @"All" ]];
    _ranges.selectedSegmentIndex = 0;
    [_ranges addTarget:self action:@selector(rangePicked) forControlEvents:UIControlEventValueChanged];
    [self addSubview:_ranges];
    _note = [UILabel new];
    _note.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _note.textColor = UIColor.secondaryLabelColor;
    _note.numberOfLines = 0;
    [self addSubview:_note];

    NSMutableArray *charts = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (int i = 0; i < 4; i++) {
        OKHistoryChart *c = [OKHistoryChart new];
        c.onTouch = ^(NSNumber *t) { [weakSelf mark:t]; };
        [charts addObject:c];
        [self addSubview:c];
    }
    _charts = charts;
    OKHistoryChart *level = charts[0], *temp = charts[1], *power = charts[2], *cap = charts[3];
    level.title = @"Battery Level"; level.color = UIColor.systemGreenColor; level.fill = YES;
    level.value = ^double(const OKBatSample *s) { return s->level; };
    level.format = level.axis = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; };
    temp.title = @"Temperature"; temp.color = UIColor.systemOrangeColor;
    temp.value = ^double(const OKBatSample *s) { return s->temp ? s->temp / 100.0 : NAN; };
    temp.format = ^NSString *(double v) { return [NSString stringWithFormat:@"%.1f °C", v]; };
    temp.axis = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f°", v]; };
    power.title = @"Power"; power.color = UIColor.systemBlueColor; power.fill = YES;
    power.value = ^double(const OKBatSample *s) { return s->power / 100.0; };
    power.format = ^NSString *(double v) { return fabs(v) < 0.05 ? @"0 W" : [NSString stringWithFormat:@"%.1f W %@", fabs(v), v > 0 ? @"in" : @"out"]; };
    power.axis = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f W", v]; };
    cap.title = @"Maximum Capacity"; cap.color = UIColor.systemPurpleColor;
    cap.format = ^NSString *(double v) { return [NSString stringWithFormat:@"%.1f%%", v]; };
    cap.axis = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; };
    return self;
}

- (void)mark:(NSNumber *)t { for (OKHistoryChart *c in _charts) c.mark = t; }

- (void)rangePicked {
    self.range = _ranges.selectedSegmentIndex;
    if (self.onRange) self.onRange(_range);
}

- (void)setRange:(OKHistoryRange)range { _range = range; _ranges.selectedSegmentIndex = range; [self mark:nil]; [self refresh]; }
- (void)setSamples:(NSData *)samples { _samples = samples; [self refresh]; }

- (BOOL)showsCapacity { return _range == OKHistoryAll && self.designCapacity > 0; }

- (void)refresh {
    uint32_t from, to;
    OKHistorySpan(_range, _samples, &from, &to);
    NSUInteger n, used = 0;
    const OKBatSample *s = OKSamples(_samples, &n);
    int design = self.designCapacity;
    _charts[3].value = ^double(const OKBatSample *x) { return x->capacity && design > 0 ? 100.0 * x->capacity / design : NAN; };
    double lo[4], hi[4], last[4];
    for (int k = 0; k < 4; k++) { lo[k] = INFINITY; hi[k] = -INFINITY; last[k] = NAN; }
    BOOL charged = NO;
    for (NSUInteger i = 0; i < n; i++) {
        if (s[i].time < from || s[i].time > to) continue;
        used++;
        if (s[i].flags & OKBatPlugged) charged = YES;
        for (int k = 0; k < 4; k++) {
            double v = _charts[k].value(&s[i]);
            if (isnan(v)) continue;
            lo[k] = MIN(lo[k], v); hi[k] = MAX(hi[k], v); last[k] = v;
        }
    }
    _note.text = !used ? @"Nothing recorded for this period yet." : charged ? @"Shaded: on a charger. Touch a chart to read it at that time." : @"Touch a chart to read it at that time.";
    // Scales on round numbers.
    OKHistoryChart *level = _charts[0], *temp = _charts[1], *power = _charts[2], *cap = _charts[3];
    level.low = 0; level.high = 100; level.step = 50;
    temp.step = 5;
    temp.low = isfinite(lo[1]) ? floor(lo[1] / 5) * 5 : 20; temp.high = isfinite(hi[1]) ? ceil(hi[1] / 5) * 5 : 40;
    if (temp.high - temp.low < 10) temp.high = temp.low + 10;
    if (temp.high - temp.low > 20) temp.step = 10;
    double top = isfinite(hi[2]) ? MAX(0, hi[2]) : 5, bottom = isfinite(lo[2]) ? MIN(0, lo[2]) : -2, reach = MAX(2, top - bottom);
    power.step = reach > 24 ? 10 : reach > 10 ? 5 : reach > 5 ? 2 : 1;
    power.low = floor(bottom / power.step) * power.step; power.high = MAX(power.step, ceil(top / power.step) * power.step);
    cap.high = isfinite(hi[3]) ? MIN(110, ceil(hi[3] / 5) * 5 + 5) : 100; cap.low = isfinite(lo[3]) ? floor(lo[3] / 5) * 5 - 5 : 70; cap.step = cap.high - cap.low > 20 ? 10 : 5;
    for (int k = 0; k < 4; k++) {
        OKHistoryChart *c = _charts[k];
        c.summary = isnan(last[k]) ? @"—" : k == 0 || k == 3 ? c.format(last[k]) : k == 1 ? [NSString stringWithFormat:@"%.0f–%.0f °C", lo[k], hi[k]]
                  : hi[k] >= 0.05 ? [NSString stringWithFormat:@"up to %.1f W in, %.1f W out", hi[k], MAX(0, -lo[k])] : [NSString stringWithFormat:@"up to %.1f W out", MAX(0, -lo[k])];
        c.spoken = isnan(last[k]) ? @"no records" : [NSString stringWithFormat:@"now %@, lowest %@, highest %@", c.format(last[k]), c.format(lo[k]), c.format(hi[k])];
        [c setSamples:_samples from:from to:to range:_range];
    }
    cap.hidden = !self.showsCapacity;
    [self setNeedsLayout];
}

- (CGFloat)noteHeight:(CGFloat)w { return ceil([_note sizeThatFits:CGSizeMake(w - 2 * kPad, CGFLOAT_MAX)].height); }
- (CGFloat)margin:(CGFloat)w { return w >= 375 ? 16 : 12; }

- (CGFloat)heightForWidth:(CGFloat)w {
    CGFloat in = w - 2 * [self margin:w];
    return 16 + 32 + 14 + (self.showsCapacity ? 4 : 3) * (kTitle + kPlot + kTimes + 12) - 4 + [self noteHeight:in] + 8;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, m = [self margin:w], y = 16;
    _ranges.frame = CGRectMake(m, y, w - 2 * m, 32);
    y += 46;
    for (OKHistoryChart *c in _charts) {
        if (c.hidden) continue;
        c.frame = CGRectMake(m, y, w - 2 * m, kTitle + kPlot + kTimes);
        y += c.frame.size.height + 12;
    }
    _note.frame = CGRectMake(m + kPad, y - 4, w - 2 * m - 2 * kPad, [self noteHeight:w - 2 * m]);
}
@end
