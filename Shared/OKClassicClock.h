// iOS 6's Clock icon with hands that move. There it was a picture showing 10:15, so this
// takes the hands out of that picture and draws them again, one by one.
// Everything is in the picture's own pixels: 120 wide, measured on iOS 6.1.3's icon.
#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define OK_CC_SIDE 120
#define OK_CC_X    60.5   // the middle of the dial
#define OK_CC_Y    58.0

typedef enum { OKClassicHour, OKClassicMinute, OKClassicHub, OKClassicSecond } OKClassicClockPart;   // bottom to top

// The icon without its hands, or NULL if it isn't the picture this was measured on.
static inline CGImageRef OKClassicClockFace(CGImageRef icon) CF_RETURNS_RETAINED {
    enum { N = OK_CC_SIDE };
    if (!icon || CGImageGetWidth(icon) != N || CGImageGetHeight(icon) != N) return NULL;
    uint32_t *p = calloc(N * N, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = p ? CGBitmapContextCreate(p, N, N, 8, N * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    CGColorSpaceRelease(cs);
    if (!c) { free(p); return NULL; }
    CGContextDrawImage(c, CGRectMake(0, 0, N, N), icon);
    uint8_t *b = (uint8_t *)p;
#define OK_CC_AT(x, y) (b + ((y) * N + (x)) * 4)
    CGImageRef out = NULL;
    const uint8_t *red = OK_CC_AT(60, 30), *black = OK_CC_AT(80, 58), *clear = OK_CC_AT(45, 58);
    if (red[0] > 150 && red[1] < 90 && black[0] < 40 && clear[0] > 200) {
        // The hour hand: the dial is the same on both sides, its gloss too.
        for (int y = 38; y < 52; y++) for (int x = 38; x < 57; x++) p[y * N + x] = p[y * N + 120 - x];
        // The minute hand and the hub: a row has one color here.
        for (int y = 51; y < 66; y++) for (int x = 48; x < 94; x++) p[y * N + x] = p[y * N + 45];
        // The seconds hand, which also covers the left edge of the 2 in "12" (rows 19 to 27).
        static const uint8_t two[] = { 139, 201, 255, 255, 255, 255, 175, 50, 180 };
        for (int y = 15; y < 52; y++) {
            uint32_t dial = p[y * N + 53];
            int covered = y >= 19 && y <= 27 ? two[y - 19] : 255;
            for (int x = 59; x < 62; x++) {
                uint8_t *q = OK_CC_AT(x, y), g = q[1];
                p[y * N + x] = dial;
                if (covered == 255 || x == 59) continue;
                if (x == 60) g = covered;
                q[0] = q[1] = q[2] = g;
            }
        }
        out = CGBitmapContextCreateImage(c);
    }
#undef OK_CC_AT
    CGContextRelease(c);
    free(p);
    return out;
}

// How far a part reaches from the middle, with a clear edge so that it stays smooth when turned.
static inline CGRect OKClassicClockBounds(OKClassicClockPart part) {
    switch (part) {
        case OKClassicHour:   return CGRectMake(-4, -26, 8, 27);
        case OKClassicMinute: return CGRectMake(-4, -36, 8, 37);
        case OKClassicHub:    return CGRectMake(-8, -8, 16, 16);
        case OKClassicSecond: return CGRectMake(-2, -44, 4, 45);
    }
    return CGRectNull;
}

// Draws a part pointing at 12 with the middle of the dial at 0, 0 and y growing downwards.
static inline void OKClassicClockDraw(CGContextRef c, OKClassicClockPart part) {
    switch (part) {
        case OKClassicHour:
        case OKClassicMinute: {
            CGFloat len = part == OKClassicHour ? 24.5 : 33.5;
            CGContextSetRGBFillColor(c, 0, 0, 0, 1);
            CGContextFillRect(c, CGRectMake(-1.8, -len, 3.6, len));
            break;
        }
        case OKClassicHub:
            CGContextSetRGBFillColor(c, .95, .95, .95, 1);
            CGContextFillEllipseInRect(c, CGRectMake(-5.6, -5.6, 11.2, 11.2));
            CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
            CGContextSetLineWidth(c, 1.8);
            CGContextStrokeEllipseInRect(c, CGRectMake(-5.6, -5.6, 11.2, 11.2));
            CGContextSetRGBFillColor(c, .98, .3, .3, 1);
            CGContextFillEllipseInRect(c, CGRectMake(-1.6, -1.6, 3.2, 3.2));
            break;
        case OKClassicSecond:
            CGContextSetRGBFillColor(c, .93, 0, 0, 1);
            CGContextFillRect(c, CGRectMake(-.7, -42, 1.4, 42));
            break;
    }
}

// Where a part points, in radians clockwise from 12.
static inline double OKClassicClockAngle(OKClassicClockPart part, int hour, int minute, int second) {
    switch (part) {
        case OKClassicHour:   return (hour % 12 + minute / 60.) / 12 * 2 * M_PI;
        case OKClassicMinute: return (minute + second / 60.) / 60 * 2 * M_PI;
        case OKClassicSecond: return second / 60. * 2 * M_PI;
        case OKClassicHub:    break;
    }
    return 0;
}
