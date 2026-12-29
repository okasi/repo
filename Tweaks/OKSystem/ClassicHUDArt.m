// Shapes, gradients and shadows were measured from iOS 6.1.3's own artwork.
#import <Foundation/Foundation.h>
#import "ClassicHUDArt.h"

typedef struct { CGFloat y; uint8_t r, g, b; CGFloat a; } OKStop;
#define COUNT(t) (sizeof(t) / sizeof(t[0]))

static void OKFill(CGContextRef c, CGFloat r, CGFloat g, CGFloat b, CGFloat a) { CGContextSetRGBFillColor(c, r / 255, g / 255, b / 255, a); }

// Top to bottom between the first and last stop, inside the current clip.
static void OKVertical(CGContextRef c, const OKStop *s, size_t n) {
    CGFloat comps[n * 4], at[n], top = s[0].y, h = s[n - 1].y - top;
    for (size_t i = 0; i < n; i++) {
        comps[i * 4] = s[i].r / 255.0; comps[i * 4 + 1] = s[i].g / 255.0; comps[i * 4 + 2] = s[i].b / 255.0; comps[i * 4 + 3] = s[i].a;
        at[i] = (s[i].y - top) / h;
    }
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColorComponents(rgb, comps, at, n);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, top), CGPointMake(0, top + h), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
}

static void OKRadial(CGContextRef c, CGPoint p, CGFloat radius, const CGFloat *comps, const CGFloat *at, size_t n, CGGradientDrawingOptions o) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColorComponents(rgb, comps, at, n);
    CGContextDrawRadialGradient(c, g, p, 0, p, radius, o);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
}

static void OKShadow(CGContextRef c, CGFloat down, CGFloat sigma, CGFloat alpha, CGFloat unit) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGColorRef black = CGColorCreate(rgb, (CGFloat[]){0, 0, 0, alpha});
    CGContextSetShadowWithColor(c, CGSizeMake(0, down * unit), 2 * sigma * fabs(unit), black);
    CGColorRelease(black);
    CGColorSpaceRelease(rgb);
}

static void OKAddRound(CGContextRef c, CGRect r, CGFloat radius) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

#pragma mark - Volume and ringer

// Lit waves, or -1 for a bell.
static int OKWaves(OKGlyph g) {
    switch (g) {
        case OKGlyphSpeaker: return 3;
        case OKGlyphSpeaker2: return 2;
        case OKGlyphSpeaker1: return 1;
        case OKGlyphMute: return 0;
        default: return -1;
    }
}

CGSize OKGlyphSize(OKGlyph g) { return OKWaves(g) >= 0 ? CGSizeMake(162, 152) : CGSizeMake(174, 176); }

static void OKArcs(CGContextRef c, int n) {
    static const CGFloat arcs[3][3] = { { 73.8, 24.07, 0.99 }, { 74.59, 51.78, 1.01 }, { 75.38, 79.5, 1.01 } };   // centre, radius, half angle
    CGContextSetLineWidth(c, 10.1);
    CGContextSetLineCap(c, kCGLineCapRound);
    for (int i = 0; i < n; i++) {
        CGContextBeginPath(c);
        CGContextAddArc(c, arcs[i][0], 73, arcs[i][1], -arcs[i][2], arcs[i][2], 0);
        CGContextStrokePath(c);
    }
}

// When not lit the waves are thinner, taper off and are not quite symmetric.
static void OKMutedArcs(CGContextRef c, int from) {
    static const CGPoint a[] = { {103.8, 72.5}, {104.2, 90.5}, {82.2, 105.2}, {82.1, 94.5}, {82, 89.6}, {98.9, 86.7}, {96.6, 70.6}, {94.6, 56}, {81.6, 57.2}, {82.8, 50.5},
        {83, 49.8}, {83.4, 49}, {84, 48.5}, {90.1, 44.2}, {103.6, 60.4}, {103.8, 72.5} };
    static const CGPoint b[] = { {133.8, 72.5}, {134.1, 85.8}, {129.1, 98.8}, {120.1, 108.6}, {115.6, 113.5}, {110.4, 117.6}, {104.5, 120.5}, {97.8, 123.8}, {95.7, 118.4}, {97.9, 115.4},
        {99.4, 113.3}, {103.6, 112}, {105.9, 110.4}, {119.5, 101.3}, {127.8, 85}, {125.9, 68.5}, {122.8, 41.5}, {101.8, 35.7}, {98.9, 31.5}, {98.1, 30.3}, {97.9, 28.9}, {98.6, 27.5},
        {101.1, 22.1}, {109, 28.3}, {112, 30.5}, {125.4, 40.4}, {133.5, 55.8}, {133.8, 72.5} };
    static const CGPoint d[] = { {159.2, 72.5}, {159.4, 98.1}, {148.1, 122.6}, {127.5, 138}, {124.4, 140.4}, {114.5, 148.4}, {111.7, 142.7}, {111, 141.3}, {111.1, 139.8}, {112, 138.6},
        {113.4, 136.6}, {117.8, 134.9}, {120, 133.5}, {138.9, 121.1}, {150.1, 99.8}, {151.4, 77.5}, {154.4, 29.4}, {114.9, 11.9}, {113.5, 9.1}, {111.4, 5}, {114.3, 0.8}, {121.5, 5},
        {127.7, 8.6}, {133, 13.3}, {138, 18.5}, {151.9, 32.7}, {159, 52.9}, {159.2, 72.5} };
    const CGPoint *all[] = { a, b, d };
    const size_t n[] = { COUNT(a), COUNT(b), COUNT(d) };
    for (int i = from; i < 3; i++) {
        CGContextMoveToPoint(c, all[i][0].x, all[i][0].y);
        for (size_t k = 1; k + 2 < n[i]; k += 3) CGContextAddCurveToPoint(c, all[i][k].x, all[i][k].y, all[i][k + 1].x, all[i][k + 1].y, all[i][k + 2].x, all[i][k + 2].y);
        CGContextClosePath(c);
    }
    CGContextFillPath(c);
}

static void OKSpeaker(CGContextRef c) {
    static const CGPoint p[] = { {2, 54}, {30, 54}, {68, 16}, {68, 130}, {30, 92}, {2, 92} };
    CGContextAddLines(c, p, COUNT(p));
    CGContextClosePath(c);
    CGContextFillPath(c);
}

static void OKBell(CGContextRef c) {
    // The loop on top, open where the bell starts.
    CGMutablePathRef body = CGPathCreateMutable();
    CGPathMoveToPoint(body, NULL, 86, 14);
    for (int side = 1; side >= -1; side -= 2) {   // right half down to the rim, then left half
        #define X(v) (86 + side * ((v) - 86))
        CGPathMoveToPoint(body, NULL, 86, 14);
        CGPathAddCurveToPoint(body, NULL, X(91), 14, X(96.5), 14.7, X(100.5), 16.16);
        CGPathAddCurveToPoint(body, NULL, X(104.3), 17.68, X(108.1), 19.05, X(111.5), 21.41);
        CGPathAddCurveToPoint(body, NULL, X(133.38), 36.57, X(130.26), 69.28, X(139.14), 90.5);
        CGPathAddCurveToPoint(body, NULL, X(142.13), 97.64, X(146.56), 104.25, X(151.12), 110.5);
        CGPathAddCurveToPoint(body, NULL, X(153.08), 113.18, X(158.38), 119.1, X(159.5), 121.69);
        CGPathAddCurveToPoint(body, NULL, X(159.9), 122.7, X(159.95), 123.8, X(159.8), 125.07);
        CGPathAddLineToPoint(body, NULL, 86, 125.07);
        CGPathCloseSubpath(body);
        #undef X
    }
    CGMutablePathRef rim = CGPathCreateMutable();
    CGPathAddEllipseInRect(rim, NULL, CGRectMake(86 - 73.9, 125.07 - 13, 147.8, 26));
    CGRect hole = CGRectMake(86 - 70, 123.05 - 11, 140, 22);
    // Everything but the opening of the bell, then the clapper inside it.
    CGContextSaveGState(c);
    CGContextAddRect(c, CGRectMake(-20, -20, 214, 216));
    CGContextAddEllipseInRect(c, hole);
    CGContextEOClip(c);
    CGContextAddPath(c, body);
    CGContextFillPath(c);
    CGContextAddPath(c, rim);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(40, 114.4, 92, 20));
    CGContextFillEllipseInRect(c, CGRectMake(86 - 21.5, 104.4 - 21.5, 43, 43));
    CGContextRestoreGState(c);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(60, 0, 52, 16.2));
    CGContextSetLineWidth(c, 4);
    CGContextStrokeEllipseInRect(c, CGRectMake(86 - 11.95, 16 - 11.95, 23.9, 23.9));
    CGContextRestoreGState(c);
    CGPathRelease(body);
    CGPathRelease(rim);
}

void OKDrawGlyph(CGContextRef c, OKGlyph g, CGFloat unit) {
    CGContextSaveGState(c);
    int waves = OKWaves(g);
    BOOL speaker = waves >= 0;
    if (g == OKGlyphMute) OKShadow(c, 1, 2.11, 0.75, unit);
    else if (speaker) OKShadow(c, 3, 1.21, 0.505, unit);
    else OKShadow(c, 3, 2.05, 0.59, unit);
    // One shadow for the whole picture.
    CGContextBeginTransparencyLayer(c, NULL);
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
    if (speaker) {
        OKSpeaker(c);
        OKArcs(c, waves);
    } else {
        OKBell(c);
        if (g == OKGlyphSilent) {
            CGPoint line[2] = { {7.79, 5.78}, {166.36, 164.36} };
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetBlendMode(c, kCGBlendModeClear);
            CGContextSetLineWidth(c, 16.7);
            CGContextStrokeLineSegments(c, line, 2);
            CGContextSetBlendMode(c, kCGBlendModeNormal);
            CGContextSetLineWidth(c, 11.6);
            CGContextStrokeLineSegments(c, line, 2);
        }
    }
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
    if (speaker && waves < 3) {   // the other waves are only dimmed, and have no shadow
        CGContextSaveGState(c);
        CGContextSetRGBFillColor(c, 0, 0, 0, 0.5);
        OKMutedArcs(c, waves);
        CGContextRestoreGState(c);
    }
}

void OKDrawBlock(CGContextRef c, CGRect r, BOOL on, CGFloat unit) {
    CGContextSaveGState(c);
    if (on) {
        OKShadow(c, 2, 2.11, 0.75, unit);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    } else {
        CGContextSetRGBFillColor(c, 0, 0, 0, 0.5);
    }
    CGContextFillRect(c, r);
    CGContextRestoreGState(c);
}

#pragma mark - Alert

void OKDrawAlertBackground(CGContextRef c, CGFloat w, CGFloat h, CGFloat unit) {
    CGRect outer = CGRectMake(8, 2, w - 16, h - 20), inner = CGRectInset(outer, 4, 4);
    CGPathRef shape = CGPathCreateWithRoundedRect(outer, 19.75, 19.75, NULL);
    // The shadows only show outside: the glass is see-through.
    static const CGFloat shadows[2][3] = { { 9.26, 3.81, 0.47 }, { 0, 2.05, 0.89 } };
    for (int i = 0; i < 2; i++) {
        CGContextSaveGState(c);
        CGContextAddRect(c, CGRectMake(-40, -40, w + 80, h + 80));
        CGContextAddPath(c, shape);
        CGContextEOClip(c);
        OKShadow(c, shadows[i][0], shadows[i][1], shadows[i][2], unit);
        CGContextSetRGBFillColor(c, 0, 0, 0, 1);
        CGContextAddPath(c, shape);
        CGContextFillPath(c);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, 0.8);
    CGContextBeginTransparencyLayer(c, NULL);
    OKFill(c, 0, 19, 69, 1);
    CGContextAddPath(c, shape);
    CGContextFillPath(c);
    CGContextAddPath(c, shape);
    CGContextClip(c);
    // Gloss down to a shallow arc.
    CGContextSaveGState(c);
    CGFloat r = 2106.3;
    CGContextAddEllipseInRect(c, CGRectMake(w / 2 - r, 60.13 - 2 * r, 2 * r, 2 * r));
    CGContextClip(c);
    static const OKStop gloss[] = { {2, 255, 255, 255, 0.618}, {6.5, 255, 255, 255, 0.588}, {12.5, 255, 255, 255, 0.539}, {24.5, 255, 255, 255, 0.426},
        {36.5, 255, 255, 255, 0.314}, {48.5, 255, 255, 255, 0.216}, {54.5, 255, 255, 255, 0.176}, {61, 255, 255, 255, 0.142} };
    OKVertical(c, gloss, COUNT(gloss));
    CGContextRestoreGState(c);
    // Border, with a brighter line along its top.
    CGContextSetRGBFillColor(c, 1, 1, 1, 0.745);
    CGContextAddPath(c, shape);
    OKAddRound(c, inner, 15.75);
    CGContextEOFillPath(c);
    CGContextSetRGBFillColor(c, 1, 1, 1, 0.24);
    CGContextFillRect(c, CGRectMake(8, 22, 1, h - 60));
    CGContextFillRect(c, CGRectMake(w - 9, 22, 1, h - 60));
    static const CGFloat shine[3] = { 1, 0.667, 0.25 };
    for (int i = 0; i < 3; i++) {
        CGContextSetRGBFillColor(c, 1, 1, 1, shine[i]);
        CGContextAddRect(c, CGRectMake(0, 0, w, h));
        OKAddRound(c, CGRectOffset(outer, 0, i + 1), 19.75);
        CGContextSaveGState(c);
        CGContextEOClip(c);
        CGContextFillRect(c, CGRectMake(0, 0, w, 40));
        CGContextRestoreGState(c);
    }
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
    CGPathRelease(shape);
}

void OKDrawAlertButton(CGContextRef c, CGFloat w, CGFloat h, BOOL pressed) {
    static const OKStop up[] = { {2, 255, 255, 255, 0.643}, {4.5, 255, 255, 255, 0.643}, {10.5, 255, 255, 255, 0.6}, {32.5, 255, 255, 255, 0.373}, {42, 255, 255, 255, 0.302},
        {42, 255, 255, 255, 0.208}, {45.5, 255, 255, 255, 0.2}, {52.5, 255, 255, 255, 0.212}, {82, 255, 255, 255, 0.306} };
    static const OKStop down[] = { {2, 142, 142, 142, 0.737}, {4.5, 142, 142, 142, 0.737}, {11.5, 131, 131, 131, 0.718}, {32.5, 79, 79, 79, 0.635}, {40.5, 62, 62, 62, 0.612}, {42, 52, 52, 52, 0.612},
        {42, 11, 11, 11, 0.612}, {43.5, 3, 3, 3, 0.612}, {53.5, 3, 3, 3, 0.604}, {82, 25, 25, 25, 0.569} };
    CGRect outer = CGRectMake(0, 0, w, h - 2), inner = CGRectInset(outer, 2, 2);
    // Light catching the lower edge.
    for (int i = 1; i <= 2; i++) {
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(0, h / 2, w, h / 2));
        CGContextAddRect(c, CGRectMake(0, 0, w, h));
        OKAddRound(c, CGRectOffset(outer, 0, i - 1), 11);
        CGContextEOClip(c);
        CGContextSetRGBFillColor(c, 1, 1, 1, i == 1 ? 0.125 : 0.06);
        OKAddRound(c, CGRectOffset(outer, 0, i), 11);
        CGContextFillPath(c);
        CGContextRestoreGState(c);
    }
    CGContextSetRGBFillColor(c, 0, 0, 0, 0.302);
    OKAddRound(c, outer, 11);
    OKAddRound(c, inner, 9);
    CGContextEOFillPath(c);
    CGContextSaveGState(c);
    OKAddRound(c, inner, 9);
    CGContextClip(c);
    if (pressed) OKVertical(c, down, COUNT(down));
    else OKVertical(c, up, COUNT(up));
    CGContextSetRGBFillColor(c, 1, 1, 1, 0.15);
    CGContextAddRect(c, inner);
    CGRect in = CGRectInset(inner, 1, 0);
    in.origin.y += 1; in.size.height -= 1;
    OKAddRound(c, in, 8);
    CGContextEOFillPath(c);
    static const CGFloat shine[2] = { 0.37, 0.17 };
    for (int i = 0; i < 2; i++) {
        CGContextSaveGState(c);
        CGContextAddRect(c, inner);
        OKAddRound(c, CGRectOffset(inner, 0, i + 1), 9);
        CGContextEOClip(c);
        CGContextSetRGBFillColor(c, 1, 1, 1, shine[i]);
        CGContextFillRect(c, CGRectMake(0, 0, w, h / 2));
        CGContextRestoreGState(c);
    }
    CGContextRestoreGState(c);
}

// Darkens the screen around the alert, to half black at the corners.
void OKDrawSpotlight(CGContextRef c, CGRect r) {
    static const uint8_t dark[] = { 0, 1, 3, 7, 11, 17, 24, 31, 39, 47, 56, 64, 72, 79, 86, 92, 98, 103, 108, 112, 115, 117, 120, 122, 123, 124, 125, 126, 126, 127 };   // every 20
    size_t n = COUNT(dark);
    CGFloat comps[COUNT(dark) * 4], at[COUNT(dark)];
    for (size_t i = 0; i < n; i++) {
        comps[i * 4] = comps[i * 4 + 1] = comps[i * 4 + 2] = 0;
        comps[i * 4 + 3] = dark[i] / 255.0;
        at[i] = i / (CGFloat)(n - 1);
    }
    CGContextSaveGState(c);
    CGContextClipToRect(c, r);
    CGContextTranslateCTM(c, r.origin.x, r.origin.y);
    CGContextScaleCTM(c, r.size.width / 640, r.size.height / 960);
    OKRadial(c, CGPointMake(319, 497), 20 * (n - 1), comps, at, n, kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(c);
}

#pragma mark - Battery

typedef struct { uint16_t from, end; uint32_t top, bottom; } OKBand;
typedef struct { CGFloat x; const OKBand *bands; size_t count; } OKStrip;
#define STRIP(x, t) { x, t, COUNT(t) }
#include "ClassicBattery.h"
#define TABLE(t) t, COUNT(t)

// Replaces what is there, so that see-through glass can be drawn over other parts.
static void OKBands(CGContextRef c, const OKBand *b, size_t n) {
    OKStop s[n * 2];
    for (size_t i = 0; i < n * 2; i++) {
        const OKBand *k = &b[i / 2];
        uint32_t v = i % 2 ? k->bottom : k->top;
        CGFloat a = (v & 255) / 255.0, up = a > 0 ? 1 / a : 0;
        s[i] = (OKStop){ i % 2 ? k->end : k->from, (uint8_t)MIN(255, (v >> 24) * up), (uint8_t)MIN(255, (v >> 16 & 255) * up), (uint8_t)MIN(255, (v >> 8 & 255) * up), a };
    }
    CGContextSaveGState(c);
    CGContextSetBlendMode(c, kCGBlendModeCopy);
    OKVertical(c, s, n * 2);
    CGContextRestoreGState(c);
}

typedef enum { OKLeft, OKRight, OKNub } OKSide;

// The battery is a tube seen from the front: its ends curve away to the sides.
static CGFloat OKCurve(OKSide side, CGFloat x, CGFloat y) {
    if (side == OKNub) return x - 4.5 * MAX(0, MIN((x - 460) / 17, 1)) * pow(MIN(fabs(y - 160) / 46, 1), 4.5);
    CGFloat t = MIN(fabs(y - 161.5) / 95.5, 1);
    if (side == OKLeft) {
        CGFloat k = MAX(0, MIN((x - 67) / 14, 1));
        return x + (8 - 1.4 * k) * pow(t, 6.3 - 3.5 * k);
    }
    CGFloat k = MAX(0, MIN((460 - x) / 13, 1));
    return x - (6 - 1.8 * k) * pow(t, 5 - 2.2 * k);
}

static void OKStrips(CGContextRef c, OKSide side, const OKStrip *s, size_t n, CGFloat end) {
    CGFloat bottom = side == OKNub ? 208 : 258;
    for (size_t i = 0; i < n; i++) {   // each a little into the next, which covers it
        CGFloat right = i + 1 < n ? MIN(s[i + 1].x + 1.5, end) : end;
        CGContextSaveGState(c);
        // The caps stand out 1 above the glass.
        CGFloat top = side == OKNub ? 111 : (side == OKLeft ? s[i].x > 83 : s[i].x < 442) ? 66 : 65;
        for (CGFloat y = top; y <= bottom; y += 2) {
            if (y == top) CGContextMoveToPoint(c, OKCurve(side, s[i].x, y), y);
            else CGContextAddLineToPoint(c, OKCurve(side, s[i].x, y), y);
        }
        for (CGFloat y = bottom; y >= top; y -= 2) CGContextAddLineToPoint(c, OKCurve(side, right, y), y);
        CGContextClosePath(c);
        CGContextClip(c);
        OKBands(c, s[i].bands, s[i].count);
        CGContextRestoreGState(c);
    }
}

// White light around the metal parts.
static void OKHalo(CGContextRef c, CGFloat x, CGFloat y, CGFloat rx, CGFloat ry, CGFloat power, CGFloat alpha) {
    enum { n = 24 };
    CGFloat comps[n * 4], at[n], far = 3.2;
    for (int i = 0; i < n; i++) {
        at[i] = i / (CGFloat)(n - 1);
        comps[i * 4] = comps[i * 4 + 1] = comps[i * 4 + 2] = 0.93;
        comps[i * 4 + 3] = i == n - 1 ? 0 : alpha * exp(-pow(at[i] * far, power));
    }
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, x, y);
    CGContextScaleCTM(c, rx, ry);
    OKRadial(c, CGPointZero, far, comps, at, n, 0);
    CGContextRestoreGState(c);
}

// The fill's end is the round surface of a liquid: a line at eye level in the middle
// of the battery, more of a lens the closer it is to either end. `mid` is where the
// two halves meet, `left` and `right` how far each reaches.
typedef struct { CGFloat mid, left, right; } OKLens;
#define LENS_TOP 72
#define LENS_HALF 89
static OKLens OKLensFor(int image) {
    static const CGFloat edge[] = { 110, 132, 154, 178, 200, 222, 244, 267.6, 290, 314, 338, 362, 386, 410, 434 };
    static const CGFloat bulge[] = { 7, 7, 6, 4, 3, 2, 1, 1, 1, 2, 3, 4, 5, 6, 7 };
    static const CGFloat width[] = { 15, 14, 12.5, 10, 7.5, 5, 2, 1.5, 2, 5.5, 8, 11, 12.5, 15, 18 };
    int i = image - 2;
    return (OKLens){ edge[i] - bulge[i], width[i] - bulge[i], bulge[i] };
}

static void OKAddHalf(CGContextRef c, CGFloat x, CGFloat reach, BOOL right) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGAffineTransform t = CGAffineTransformScale(CGAffineTransformMakeTranslation(x, LENS_TOP + LENS_HALF), reach, LENS_HALF);
    CGPathAddArc(p, &t, 0, 0, 1, -M_PI_2, M_PI_2, !right);
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void OKAddFill(CGContextRef c, int image) {
    OKLens l = OKLensFor(image);
    CGContextAddRect(c, CGRectMake(84, 66, l.mid - 84, 192));
    OKAddHalf(c, l.mid, l.right, YES);
}

static void OKGlow(CGContextRef c, BOOL red, CGFloat sigma, CGFloat alpha, CGFloat unit) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGColorRef color = CGColorCreate(rgb, red ? (CGFloat[]){0.92, 0.09, 0.09, alpha} : (CGFloat[]){0.17, 0.98, 0.32, alpha});
    // Drawn from far away, so that only the glow lands in the picture.
    CGContextSetShadowWithColor(c, CGSizeMake(4000 * fabs(unit), 0), 2 * sigma * fabs(unit), color);
    CGContextTranslateCTM(c, -4000, 0);
    CGColorRelease(color);
    CGColorSpaceRelease(rgb);
}

static void OKDrawLens(CGContextRef c, int image) {
    OKLens l = OKLensFor(image);
    BOOL red = image < 5;
    CGFloat x0 = l.mid - l.left, x1 = l.mid + l.right;
    CGContextSaveGState(c);
    OKAddHalf(c, l.mid, l.left, NO);
    OKAddHalf(c, l.mid, l.right, YES);
    CGContextClip(c);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGFloat at[] = { 0, 0.12, 0.3, 0.6, 1 };
    CGFloat redLens[] = { 0.89, 0.05, 0.05, 1,  0.86, 0.02, 0.02, 1,  0.79, 0, 0, 1,  0.7, 0, 0, 1,  0.62, 0, 0, 1 };
    CGFloat dark[] = { 0.03, 0.72, 0, 0.1,  0.02, 0.69, 0, 0.25,  0.01, 0.67, 0, 0.3,  0.01, 0.67, 0, 0.3,  0.02, 0.7, 0, 0.25 };
    CGFloat light[] = { 0.08, 0.36, 0.08, 1,  0.07, 0.36, 0.07, 1,  0.04, 0.29, 0.04, 1,  0.02, 0.24, 0.03, 1,  0.06, 0.35, 0.06, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(rgb, red ? redLens : image < 9 ? dark : light, at, 5);
    if (!red && image >= 9) CGContextSetBlendMode(c, kCGBlendModeScreen);
    CGContextDrawLinearGradient(c, g, CGPointMake(x0, 0), CGPointMake(x1, 0), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
    CGContextSetBlendMode(c, kCGBlendModeNormal);
    if (red) {
        static const OKStop shine[] = { {87, 255, 70, 70, 0.22}, {135, 255, 70, 70, 0} };
        CGContextClipToRect(c, CGRectMake(x0, 87, x1 - x0, 48));
        OKVertical(c, shine, 2);
    }
    CGContextRestoreGState(c);
    if (red) return;
    // Rim: 5 to 8 catch little light.
    static const CGFloat rims[5][4] = { {40, 215, 0, 0.35}, {40, 215, 0, 0.35}, {60, 230, 20, 0.45}, {80, 250, 50, 0.5}, {60, 250, 80, 0.75} };
    const CGFloat *r = rims[MIN(image, 9) - 5];
    CGContextSaveGState(c);
    OKAddHalf(c, l.mid, l.right, YES);
    CGContextClip(c);
    CGContextClipToRect(c, CGRectMake(l.mid, 0, l.right + 1, OK_BATTERY_H));
    CGContextSetRGBStrokeColor(c, r[0] / 255, r[1] / 255, r[2] / 255, r[3]);
    CGContextSetLineWidth(c, 4);
    CGContextStrokeEllipseInRect(c, CGRectMake(l.mid - l.right, LENS_TOP, 2 * l.right, 2 * LENS_HALF));
    CGContextRestoreGState(c);
}

void OKDrawBattery(CGContextRef c, int image, CGFloat unit) {
    BOOL red = image >= 2 && image <= 4, green = image >= 5, full = image == 17;
    CGRect tube = CGRectMake(84, 66, 366, 192);
    CGContextSaveGState(c);
    if (red || green) {   // glow above the fill
        CGFloat end = full ? 446 : OKLensFor(image).mid;
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(0, 0, OK_BATTERY_W, full ? OK_BATTERY_H : 66));
        OKGlow(c, red, full ? 19 : red ? 9.7 : 11.2, full ? 0.58 : red ? 0.36 : 0.28, unit);
        CGContextFillRect(c, CGRectMake(red ? 92 : 85, 66, end - (red ? 92 : 85), 191));
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextClipToRect(c, tube);
    if (full) OKBands(c, TABLE(tubeGreen)); else OKBands(c, TABLE(tubeEmpty));
    CGContextRestoreGState(c);
    // A little shade under the lower half of the caps.
    CGContextSaveGState(c);
    OKShadow(c, 0, 4, 0.2, unit);
    CGContextFillRect(c, CGRectMake(73, 125, 7, 118));
    CGContextFillRect(c, CGRectMake(448, 205, 6, 38));
    CGContextRestoreGState(c);
    OKHalo(c, 73.7, 95, 14.4, 18.3, 1.24, 0.6);
    if (!full) OKHalo(c, 445.6, 94, 28, 27.8, 1.86, 0.39);
    OKHalo(c, 476.7, 135.4, 14.9, 16.6, 1.62, 0.19);
    if (full) OKHalo(c, 455, 94, 20, 24, 1.6, 0.35);

    if (full) OKStrips(c, OKRight, TABLE(rightGreen), 460.5); else OKStrips(c, OKRight, TABLE(rightEmpty), 460.5);
    if (full) OKStrips(c, OKNub, TABLE(nubGreen), 477.2); else OKStrips(c, OKNub, TABLE(nubEmpty), 476.7);

    if (!red && !green) {
        OKStrips(c, OKLeft, TABLE(leftEmpty), 112);
        CGContextRestoreGState(c);
        return;
    }
    if (!full) {
        if (image < 4) OKStrips(c, OKLeft, TABLE(leftEmpty), 112);
        // Light it throws on the glass next to it.
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(90, 68, 380, 187));
        OKGlow(c, red, red ? 8 : 6.5, red ? 0.65 : 0.37 * MIN(1, OKLensFor(image).right / 3), unit);
        OKAddFill(c, image);
        CGContextFillPath(c);
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        OKAddFill(c, image);
        CGContextClip(c);
        if (red) OKBands(c, TABLE(tubeRed)); else OKBands(c, TABLE(tubeGreen));
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    if (image < 4) {
        CGContextAddRect(c, CGRectMake(0, 0, 84, OK_BATTERY_H));
        OKAddFill(c, image);
        CGContextClip(c);
    }
    if (red) OKStrips(c, OKLeft, TABLE(leftRed), 112); else OKStrips(c, OKLeft, TABLE(leftGreen), 112);
    CGContextRestoreGState(c);
    if (!full) OKDrawLens(c, image);
    CGContextRestoreGState(c);
}
