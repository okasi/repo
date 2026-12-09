// The iOS 27 style Clock icon face (white rounded-square dial, ticks running
// out to the corners, 12/3/6/9), drawn in code so it is sharp at every size.
// Proportions match Solid Glass 27's ClockIconBackgroundSquare artwork, without
// the stray highlight that artwork has over the 1–2 o'clock ticks.
#pragma once
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#include <math.h>

// Distance from the centre along a direction to a rounded square of half-size h
// and corner radius rr.
static inline CGFloat OKRoundSquareRay(CGFloat dx, CGFloat dy, CGFloat h, CGFloat rr) {
    dx = fabs(dx); dy = fabs(dy);
    CGFloat m = fmax(dx, dy), t = h / m;
    if (fmin(dx, dy) * t <= h - rr) return t;
    // Corner arc centred at (h - rr, h - rr).
    CGFloat c = h - rr, b = dx * c + dy * c, cc = 2 * c * c - rr * rr;
    return b + sqrt(fmax(0, b * b - cc));   // dx² + dy² = 1
}

// Draws into a context whose origin is at the top left (flipped, UIKit style)
// and whose user space is `size` points.
static inline void OKDrawClockFace(CGContextRef ctx, CGSize size) {
    CGFloat w = size.width, k = w / 180.0;   // measured on a 180 px face
    CGPoint m = CGPointMake(w / 2, size.height / 2);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    // Background: white at the top to a light grey at the bottom.
    CGFloat comps[] = { 0.998, 0.998, 0.998, 1,   0.944, 0.944, 0.948, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(0, size.height), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g);

    // Ticks: radial, between two rounded squares.
    CGContextSetLineCap(ctx, kCGLineCapButt);
    for (int i = 0; i < 60; i++) {
        double a = i / 60.0 * 2 * M_PI, dx = sin(a), dy = -cos(a);
        BOOL major = i % 5 == 0;
        CGFloat outer = OKRoundSquareRay(dx, dy, 80.8 * k, 44 * k);
        // 12, 3, 6 and 9 stop short of their numerals.
        CGFloat inner = i % 15 == 0 ? 65.5 * k : major ? OKRoundSquareRay(dx, dy, 57 * k, 30 * k) : OKRoundSquareRay(dx, dy, 71.1 * k, 37 * k);
        CGContextSetRGBStrokeColor(ctx, major ? 0.08 : 0.74, major ? 0.08 : 0.74, major ? 0.09 : 0.75, 1);
        CGContextSetLineWidth(ctx, (major ? 3.0 : 1.6) * k);
        CGContextMoveToPoint(ctx, m.x + dx * inner, m.y + dy * inner);
        CGContextAddLineToPoint(ctx, m.x + dx * outer, m.y + dy * outer);
        CGContextStrokePath(ctx);
    }

    // 12, 3, 6, 9, centred on their ink.
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 25.5 * k, NULL);
    CTFontRef medium = NULL;
    {
        CFNumberRef wt = CFNumberCreate(NULL, kCFNumberCGFloatType, &(CGFloat){ 0.23 });   // UIFontWeightMedium
        const void *tk[] = { kCTFontWeightTrait }, *tv[] = { wt };
        CFDictionaryRef traits = CFDictionaryCreate(NULL, tk, tv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *ak[] = { kCTFontTraitsAttribute }, *av[] = { traits };
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, ak, av, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CTFontDescriptorRef d = CTFontDescriptorCreateWithAttributes(attrs);
        medium = CTFontCreateCopyWithAttributes(font, 25.5 * k, NULL, d);
        CFRelease(d); CFRelease(attrs); CFRelease(traits); CFRelease(wt);
    }
    CGFloat ink[] = { 0.11, 0.11, 0.12, 1 };
    CGColorRef inkColor = CGColorCreate(cs, ink);
    const char *labels[] = { "12", "3", "6", "9" };
    CGFloat ox[] = { 0, 52.5, 0, -52.5 }, oy[] = { -52, 0, 50.5, 0 };
    for (int i = 0; i < 4; i++) {
        CFStringRef s = CFStringCreateWithCString(NULL, labels[i], kCFStringEncodingUTF8);
        const void *keys[] = { kCTFontAttributeName, kCTForegroundColorAttributeName }, *vals[] = { medium ?: font, inkColor };
        CFDictionaryRef at = CFDictionaryCreate(NULL, keys, vals, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFAttributedStringRef as = CFAttributedStringCreate(NULL, s, at);
        CTLineRef line = CTLineCreateWithAttributedString(as);
        CGRect b = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
        CGPoint c = CGPointMake(m.x + ox[i] * k, m.y + oy[i] * k);
        CGContextSaveGState(ctx);
        // Text draws upwards; flip around the label's centre.
        CGContextTranslateCTM(ctx, c.x, c.y);
        CGContextScaleCTM(ctx, 1, -1);
        CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
        CGContextSetTextPosition(ctx, -(b.origin.x + b.size.width / 2), -(b.origin.y + b.size.height / 2));
        CTLineDraw(line, ctx);
        CGContextRestoreGState(ctx);
        CFRelease(line); CFRelease(as); CFRelease(at); CFRelease(s);
    }
    CGColorRelease(inkColor);
    if (medium) CFRelease(medium);
    CFRelease(font);
    CGColorSpaceRelease(cs);
}
