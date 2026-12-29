#include "ClassicKeysArt.h"
#include <math.h>

typedef struct { unsigned char r, g, b; } C3;
typedef struct { C3 top, bottom, edge, inside; } KeyColors;   // gradient, lit top edge, second line (dark keys, space)

static const KeyColors kLight[4] = {
    { { 255, 255, 255 }, { 206, 207, 210 }, { 255, 255, 255 }, { 0, 0, 0 } },
    { { 249, 249, 250 }, { 201, 202, 205 }, { 255, 255, 255 }, { 0, 0, 0 } },
    { { 241, 242, 243 }, { 194, 196, 199 }, { 255, 255, 255 }, { 0, 0, 0 } },
    { { 214, 217, 218 }, { 178, 180, 184 }, { 255, 255, 255 }, { 0, 0, 0 } },
};
static const KeyColors kSpace        = { { 214, 217, 218 }, { 178, 180, 184 }, { 229, 230, 231 }, { 220, 221, 223 } };
static const KeyColors kSpacePressed = { { 169, 173, 180 }, { 122, 128, 139 }, { 201, 204, 209 }, { 0, 0, 0 } };
static const KeyColors kDark3        = { { 146, 154, 165 }, { 103, 112, 127 }, { 183, 188, 195 }, { 158, 165, 175 } };
static const KeyColors kDark4        = { { 123, 131, 142 }, { 82, 91, 103 },   { 161, 167, 176 }, { 136, 143, 153 } };
static const KeyColors kBlue         = { { 66, 135, 245 },  { 25, 79, 220 },   { 108, 172, 249 }, { 0, 0, 0 } };

// The shadow at a key's lower left corner, as black's alpha in half points:
// four outside the key, the rest under it. The last column goes on along the
// bottom, the first row up the side.
static const unsigned char kUnder[7][13] = {
    { 5, 10, 18, 35, 48, 82, 130, 192, 255, 255, 255, 255, 255 },
    { 2, 6, 13, 27, 51, 89, 141, 208, 255, 255, 255, 255, 255 },
    { 2, 5, 11, 22, 41, 70, 112, 165, 224, 255, 255, 255, 255 },
    { 1, 2, 6, 12, 23, 41, 65, 96, 130, 165, 192, 208, 208 },
    { 0, 1, 2, 5, 10, 17, 27, 41, 56, 70, 82, 89, 89 },
    { 0, 0, 0, 1, 3, 5, 8, 12, 17, 22, 25, 27, 27 },
    { 0, 0, 0, 0, 0, 1, 2, 2, 4, 5, 5, 6, 6 },
};
// And above it, outermost row first.
static const unsigned char kOver[4][11] = {
    { 0, 0, 1, 2, 4, 6, 8, 11, 14, 17, 12 },
    { 1, 1, 3, 5, 8, 13, 18, 24, 30, 36, 27 },
    { 1, 3, 5, 9, 14, 21, 30, 40, 50, 60, 45 },
    { 2, 4, 7, 12, 19, 28, 40, 53, 67, 80, 60 },
};

static void Fill(CGContextRef c, C3 k, double a) {
    CGContextSetRGBFillColor(c, k.r / 255., k.g / 255., k.b / 255., a);
}

static void Gradient(CGContextRef c, const C3 *k, const CGFloat *at, size_t n, CGFloat from, CGFloat to) {
    CGFloat v[4 * 16];
    if (n > 16) return;
    for (size_t i = 0; i < n; i++) { v[4 * i] = k[i].r / 255.; v[4 * i + 1] = k[i].g / 255.; v[4 * i + 2] = k[i].b / 255.; v[4 * i + 3] = 1; }
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColorComponents(rgb, v, at, n);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, from), CGPointMake(0, to), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
}

static void AddRounded(CGContextRef c, CGRect r, CGFloat radius) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void ShadowRow(CGContextRef c, const unsigned char *a, int n, CGRect key, CGFloat y) {
    CGFloat x0 = CGRectGetMinX(key) - 2, x1 = CGRectGetMaxX(key) + 2;
    for (int i = 0; i < n - 1; i++) {
        if (!a[i]) continue;
        CGContextSetRGBFillColor(c, 0, 0, 0, a[i] / 255.);
        CGContextFillRect(c, CGRectMake(x0 + i * .5, y, .5, .5));
        CGContextFillRect(c, CGRectMake(x1 - (i + 1) * .5, y, .5, .5));
    }
    CGContextSetRGBFillColor(c, 0, 0, 0, a[n - 1] / 255.);
    CGContextFillRect(c, CGRectMake(x0 + (n - 1) * .5, y, x1 - x0 - (n - 1), .5));
}

static KeyColors Colors(OKKeyKind kind, int row, bool pressed) {
    row = row < 1 ? 1 : row > 4 ? 4 : row;
    switch (kind) {
        case OKKeyBlue: return kBlue;
        case OKKeySpace: return pressed ? kSpacePressed : kSpace;
        case OKKeyDark:
            if (!pressed) return row == 4 ? kDark4 : kDark3;
            return row == 4 ? kSpace : kLight[2];
        default: return kLight[row - 1];
    }
}

void OKKeyDraw(CGContextRef c, CGRect key, OKKeyKind kind, int row, bool pressed) {
    if (key.size.width < 16 || key.size.height < 12) return;
    KeyColors k = Colors(kind, row, pressed);
    CGFloat x = key.origin.x, y = key.origin.y, w = key.size.width, h = key.size.height;
    bool second = k.inside.r || k.inside.g;
    CGContextSaveGState(c);
    CGContextSetBlendMode(c, kCGBlendModeNormal);

    for (int i = 0; i < 4; i++) ShadowRow(c, kOver[i], 11, key, y - 2 + i * .5);
    for (int i = 0; i < 4; i++) {
        CGContextSetRGBFillColor(c, 0, 0, 0, kUnder[0][i] / 255.);
        CGContextFillRect(c, CGRectMake(x - 2 + i * .5, y, .5, h - 1.5));
        CGContextFillRect(c, CGRectMake(x + w + 1.5 - i * .5, y, .5, h - 1.5));
    }
    for (int i = 0; i < 7; i++) ShadowRow(c, kUnder[i], 13, key, y + h - 1.5 + i * .5);

    AddRounded(c, key, 4);
    CGContextClip(c);
    CGFloat at[2] = { 0, 1 };
    C3 g[2] = { k.top, k.bottom };
    Gradient(c, g, at, 2, y, y + h);

    // Lighter at the sides, and a lit top edge that follows the corners.
    C3 white = { 255, 255, 255 };
    Fill(c, white, kind == OKKeyDark && !pressed ? .10 : .25);
    CGContextFillRect(c, CGRectMake(x, y, .5, h));
    CGContextFillRect(c, CGRectMake(x + w - .5, y, .5, h));
    if (kind == OKKeyDark && !pressed) {
        Fill(c, white, .04);
        CGContextFillRect(c, CGRectMake(x, y + h - .5, w, .5));
    }
    for (int i = second ? 1 : 0; i >= 0; i--) {
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(x, y, w, 3));
        AddRounded(c, CGRectOffset(key, 0, i * .5), 4);
        AddRounded(c, CGRectOffset(key, 0, (i + 1) * .5), 4);
        Fill(c, i ? k.inside : k.edge, 1);
        CGContextEOFillPath(c);
        CGContextRestoreGState(c);
    }
    CGContextRestoreGState(c);
}

OKKeyInk OKKeyInkFor(OKKeyKind kind, int row, bool pressed, bool disabled) {
    OKKeyRGB white = { 255, 255, 255, 1 }, black = { 0, 0, 0, 1 };
    switch (kind) {
        case OKKeySpace:
            if (disabled) return (OKKeyInk){ { 168, 173, 180, 1 }, { 255, 255, 255, .45 }, 1 };
            if (pressed) return (OKKeyInk){ { 66, 74, 84, 1 }, { 255, 255, 255, .5 }, 1 };
            return (OKKeyInk){ { 82, 92, 105, 1 }, { 255, 255, 255, .9 }, 1 };
        case OKKeyDark:
            if (disabled) return (OKKeyInk){ { 173, 173, 173, 1 }, { 0, 0, 0, .25 }, -1 };
            if (pressed && row == 4) return (OKKeyInk){ { 82, 92, 105, 1 }, { 255, 255, 255, .9 }, 1 };
            if (pressed) return (OKKeyInk){ { 102, 111, 126, 1 }, white, 1 };
            return (OKKeyInk){ white, { 0, 0, 0, .5 }, -1 };
        case OKKeyBlue: return (OKKeyInk){ white, { 0, 0, 0, .5 }, -1 };
        default: return (OKKeyInk){ black, white, 1 };
    }
}

void OKKeyDrawHalo(CGContextRef c, CGRect key) {
    // iOS 6 stretches a soft white spot over the key, 74% white in the middle.
    CGContextSaveGState(c);
    AddRounded(c, key, 4);
    CGContextClip(c);
    static const CGFloat at[7] = { 0, .19, .375, .56, .75, .9, 1 };
    static const CGFloat a[7] = { .74, .705, .61, .475, .33, .175, .05 };
    CGFloat v[28];
    for (int i = 0; i < 7; i++) { v[4 * i] = v[4 * i + 1] = v[4 * i + 2] = 1; v[4 * i + 3] = a[i]; }
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColorComponents(rgb, v, at, 7);
    CGContextTranslateCTM(c, CGRectGetMidX(key), CGRectGetMidY(key));
    CGContextScaleCTM(c, key.size.width / 2, key.size.height / 2);
    CGContextDrawRadialGradient(c, g, CGPointZero, 0, CGPointZero, 1, 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(rgb);
    CGContextRestoreGState(c);
}

void OKKeyDrawShift(CGContextRef c, CGRect key, OKKeyInk ink, bool on) {
    static const CGPoint p[15] = {
        { 8, 0 }, { 16, 8 }, { 15.75, 8.65 }, { 15, 9 }, { 11, 9 }, { 11, 13.25 }, { 10.75, 13.75 }, { 10.25, 14 },
        { 5.75, 14 }, { 5.25, 13.75 }, { 5, 13.25 }, { 5, 9 }, { 1, 9 }, { .25, 8.65 }, { 0, 8 },
    };
    CGFloat sx = 18 / 16., sy = 17 / 16.;
    CGAffineTransform t = CGAffineTransformMake(sx, 0, 0, sy, CGRectGetMidX(key) - 8 * sx, CGRectGetMidY(key) - 7 * sy);
    for (int pass = 0; pass < 2; pass++) {
        OKKeyRGB k = pass ? ink.text : ink.etch;
        CGAffineTransform m = pass ? t : CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(0, ink.etchY));
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathAddLines(path, &m, p, 15);
        CGPathCloseSubpath(path);
        CGContextSaveGState(c);
        CGContextSetLineWidth(c, 2);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextSetRGBStrokeColor(c, k.r / 255., k.g / 255., k.b / 255., k.a);
        CGContextSetRGBFillColor(c, k.r / 255., k.g / 255., k.b / 255., k.a);
        CGContextAddPath(c, path);
        CGContextDrawPath(c, on && pass ? kCGPathFillStroke : kCGPathStroke);
        CGContextRestoreGState(c);
        CGPathRelease(path);
    }
}

void OKKeyDrawPopup(CGContextRef c, CGPathRef shape) {
    CGRect b = CGPathGetPathBoundingBox(shape);
    if (CGRectIsEmpty(b)) return;
    static const C3 k[13] = {
        { 247, 247, 247 }, { 246, 246, 246 }, { 242, 242, 242 }, { 236, 236, 236 }, { 227, 227, 227 }, { 215, 215, 215 }, { 202, 202, 202 },
        { 190, 191, 191 }, { 184, 185, 185 }, { 185, 186, 187 }, { 192, 193, 194 }, { 201, 203, 204 }, { 216, 218, 220 },
    };
    static const CGFloat at[13] = { 0, .034, .111, .188, .266, .343, .42, .498, .575, .652, .729, .807, 1 };
    CGContextSaveGState(c);
    CGContextSetBlendMode(c, kCGBlendModeNormal);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGFloat black[4] = { 0, 0, 0, .85 };
    CGColorRef shadow = CGColorCreate(rgb, black);
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeZero, 5 * fabs(CGContextGetCTM(c).d), shadow);   // blur is in pixels
    CGContextAddPath(c, shape);
    CGContextSetRGBFillColor(c, .75, .75, .75, 1);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    CGColorRelease(shadow);
    CGColorSpaceRelease(rgb);
    CGContextAddPath(c, shape);
    CGContextClip(c);
    Gradient(c, k, at, 13, CGRectGetMinY(b), CGRectGetMaxY(b));
    CGContextRestoreGState(c);
}

void OKKeyboardDrawBackground(CGContextRef c, CGRect all) {
    CGFloat x = all.origin.x, y = all.origin.y, w = all.size.width;
    CGContextSaveGState(c);
    CGContextClipToRect(c, all);
    C3 g[2] = { { 145, 153, 164 }, { 68, 78, 92 } };
    CGFloat at[2] = { 0, 1 };
    Gradient(c, g, at, 2, y + 1.5, CGRectGetMaxY(all));
    static const C3 line[3] = { { 37, 37, 37 }, { 183, 188, 195 }, { 163, 169, 179 } };
    for (int i = 0; i < 3; i++) {
        Fill(c, line[i], 1);
        CGContextFillRect(c, CGRectMake(x, y + i * .5, w, .5));
    }
    CGContextRestoreGState(c);
}
