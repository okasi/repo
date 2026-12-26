// The OkasiKit logo, drawn with CoreGraphics only so the same code renders the
// PNG icons on macOS (scripts/render-icons.c) and the hero logo in Settings.
//
// A black tile with a green terminal prompt: ">ok" and a cursor, the
// same look as the ">okasi_kit" wordmark. The letters are strokes, not a font,
// so the icon looks the same everywhere.
//
// Coordinates are y-down (UIKit). On a y-up context, flip the CTM first.
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>

// Draws the logo into the square (0, 0, s, s). `tile` draws the rounded
// dark background; without it only the green glyphs are drawn. `square`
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

        const CGFloat c[] = { 0.10, 0.09, 0.16, 1,   0.02, 0.02, 0.05, 1 };   // #1A1729 → #05050D
        const CGFloat l[] = { 0, 1 };
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, c, l, 2);
        CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(s * 0.4, s), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(g);

        // A faint green glow under the prompt, like a lit screen.
        const CGFloat gc[] = { 0.29, 0.87, 0.50, 0.20,   0.29, 0.87, 0.50, 0 };
        CGGradientRef gg = CGGradientCreateWithColorComponents(cs, gc, l, 2);
        CGContextDrawRadialGradient(ctx, gg, CGPointMake(s * 0.5, s * 0.56), 0, CGPointMake(s * 0.5, s * 0.56), s * 0.62, 0);
        CGGradientRelease(gg);
    }

    // Glyphs: green (#4ADE80) with a soft glow.
    const CGFloat sc[] = { 0.29, 0.87, 0.50, 0.55 };
    CGColorRef glow = CGColorCreate(cs, sc);
    CGContextSetShadowWithColor(ctx, CGSizeZero, s * 0.05, glow);
    CGColorRelease(glow);
    CGContextBeginTransparencyLayer(ctx, NULL);
    CGContextSetRGBFillColor(ctx, 0.29, 0.87, 0.50, 1);
    CGContextSetRGBStrokeColor(ctx, 0.29, 0.87, 0.50, 1);
    CGContextSetLineWidth(ctx, s * 0.075);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    const CGFloat dy = s * 0.005;   // optical centring: the k's stem is taller than the rest
    CGContextSetLineWidth(ctx, s * 0.070);
    // ">" prompt
    CGContextMoveToPoint(ctx, s * 0.095, s * 0.440 + dy);
    CGContextAddLineToPoint(ctx, s * 0.195, s * 0.545 + dy);
    CGContextAddLineToPoint(ctx, s * 0.095, s * 0.650 + dy);
    CGContextStrokePath(ctx);
    // "o"
    CGContextStrokeEllipseInRect(ctx, CGRectMake(s * 0.325, s * 0.470 + dy, s * 0.170, s * 0.170));
    // "k": a stem and two arms
    CGContextMoveToPoint(ctx, s * 0.615, s * 0.335 + dy);
    CGContextAddLineToPoint(ctx, s * 0.615, s * 0.640 + dy);
    CGContextMoveToPoint(ctx, s * 0.745, s * 0.460 + dy);
    CGContextAddLineToPoint(ctx, s * 0.615, s * 0.560 + dy);
    CGContextMoveToPoint(ctx, s * 0.655, s * 0.540 + dy);
    CGContextAddLineToPoint(ctx, s * 0.755, s * 0.640 + dy);
    CGContextStrokePath(ctx);
    // Cursor: an underscore block, wide enough that it doesn't read as a letter
    CGContextFillRect(ctx, CGRectMake(s * 0.820, s * 0.605 + dy, s * 0.100, s * 0.070));

    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
    CGColorSpaceRelease(cs);
}

static inline void OKLogoDraw(CGContextRef ctx, CGFloat s, bool tile) { OKLogoDrawShape(ctx, s, tile, false); }
