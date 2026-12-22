// The OkasiKit logo, drawn with CoreGraphics only so the same code renders the
// PNG icons on macOS (scripts/render-icons.c) and the hero logo in Settings.
//
// A violet→pink tile holding a white ring (the "O") whose stroke is cut by a
// lightning spark: one kit, switched on.
//
// Coordinates are y-down (UIKit). On a y-up context, flip the CTM first.
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>

static inline CGGradientRef OKLogoGradient(CGColorSpaceRef cs) {
    const CGFloat c[] = {
        0.36, 0.30, 1.00, 1,   // #5C4DFF indigo
        0.66, 0.28, 0.98, 1,   // #A947FA violet
        1.00, 0.36, 0.56, 1,   // #FF5C8F pink
        1.00, 0.62, 0.38, 1,   // #FF9E61 apricot
    };
    const CGFloat l[] = { 0, 0.45, 0.82, 1 };
    return CGGradientCreateWithColorComponents(cs, c, l, 4);
}

// Four-point sparkle centred on (x, y) with radius r.
static inline void OKLogoAddSparkle(CGMutablePathRef p, CGFloat x, CGFloat y, CGFloat r) {
    const CGFloat k = r * 0.16;   // how plump the arms are
    CGPathMoveToPoint(p, NULL, x, y - r);
    CGPathAddQuadCurveToPoint(p, NULL, x + k, y - k, x + r, y);
    CGPathAddQuadCurveToPoint(p, NULL, x + k, y + k, x, y + r);
    CGPathAddQuadCurveToPoint(p, NULL, x - k, y + k, x - r, y);
    CGPathAddQuadCurveToPoint(p, NULL, x - k, y - k, x, y - r);
    CGPathCloseSubpath(p);
}

// Draws the logo into the square (0, 0, s, s). `tile` draws the rounded
// gradient background; without it only the white glyph is drawn. `square`
// leaves the tile's corners unrounded, for app icons that iOS masks itself.
static inline void OKLogoDrawShape(CGContextRef ctx, CGFloat s, bool tile, bool square) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextSaveGState(ctx);

    if (tile) {
        // iOS-style corner radius (≈22.4 %), continuous enough at icon sizes.
        CGFloat r = square ? 0 : s * 0.2237;
        CGPathRef bg = CGPathCreateWithRoundedRect(CGRectMake(0, 0, s, s), r, r, NULL);
        CGContextAddPath(ctx, bg);
        CGContextClip(ctx);
        CGPathRelease(bg);

        CGGradientRef g = OKLogoGradient(cs);
        CGContextDrawLinearGradient(ctx, g, CGPointMake(s * 0.05, 0), CGPointMake(s * 0.95, s), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(g);

        // Soft sheen from the top left and a darker bottom edge for depth.
        const CGFloat hc[] = { 1, 1, 1, 0.30,  1, 1, 1, 0 }, hl[] = { 0, 1 };
        CGGradientRef hg = CGGradientCreateWithColorComponents(cs, hc, hl, 2);
        CGContextDrawRadialGradient(ctx, hg, CGPointMake(s * 0.22, s * 0.08), 0, CGPointMake(s * 0.22, s * 0.08), s * 0.80, 0);
        CGGradientRelease(hg);
        const CGFloat dc[] = { 0.10, 0, 0.25, 0,  0.10, 0, 0.25, 0.22 }, dl[] = { 0, 1 };
        CGGradientRef dg = CGGradientCreateWithColorComponents(cs, dc, dl, 2);
        CGContextDrawLinearGradient(ctx, dg, CGPointMake(0, s * 0.55), CGPointMake(0, s), 0);
        CGGradientRelease(dg);
    }

    // Glyph, with a soft drop shadow so it lifts off the tile.
    const CGFloat sc[] = { 0.10, 0.02, 0.25, 0.35 };
    CGColorRef shadow = CGColorCreate(cs, sc);
    CGContextSetShadowWithColor(ctx, CGSizeZero, s * 0.045, shadow);
    CGColorRelease(shadow);
    CGContextBeginTransparencyLayer(ctx, NULL);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 1);

    // The ring, open at the top right where the spark sits.
    const CGFloat cx = s * 0.445, cy = s * 0.560, r = s * 0.230, w = s * 0.100;
    CGContextSetLineWidth(ctx, w);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextAddArc(ctx, cx, cy, r, -M_PI * 0.06, -M_PI * 0.56 + 2 * M_PI, false);
    CGContextStrokePath(ctx);

    // Main spark at the gap, a small one beside it.
    CGMutablePathRef sp = CGPathCreateMutable();
    OKLogoAddSparkle(sp, s * 0.715, s * 0.285, s * 0.150);
    OKLogoAddSparkle(sp, s * 0.845, s * 0.500, s * 0.058);
    CGContextAddPath(ctx, sp);
    CGContextFillPath(ctx);
    CGPathRelease(sp);

    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
    CGColorSpaceRelease(cs);
}

static inline void OKLogoDraw(CGContextRef ctx, CGFloat s, bool tile) { OKLogoDrawShape(ctx, s, tile, false); }
