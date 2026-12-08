// Dark versions of light app icons, in the style of a dark theme's own
// (Solid Glass Dark): the icon's background becomes a dark graphite plate,
// and the glyph stays on top of it. OkasiKit uses it only for the white icons
// a dark theme ships (Google apps, Office, …), so everything else keeps the
// artwork its theme or app gave it.
//
//   - Coloured background, light glyph (App Store, Messages, most apps):
//     the glyph takes the background's colour, like iOS 18 dark icons.
//   - White / light grey background (Gmail, Google apps): the glyph keeps
//     its own colours; black or dark grey parts turn light so they stay
//     visible on the dark plate.
//   - Already dark background: left alone.
//   - Busy background (a photo, a complex gradient): dimmed instead.
//
// The background is estimated from a band just inside the icon's edge, per
// side, so straight vertical or horizontal gradients count as background.
// Only colours change; the image's alpha (a mask, if any) is kept.

#pragma once
#import <UIKit/UIKit.h>

// Theme icons count as light (and get darkened) above this edge luminance.
#define OK_DARK_MIN_BACKGROUND 0.85f

typedef struct { float r, g, b; } OKRGB;

static inline float OKLum(OKRGB c) { return 0.2126f * c.r + 0.7152f * c.g + 0.0722f * c.b; }
static inline float OKSat(OKRGB c) {
    float mx = fmaxf(c.r, fmaxf(c.g, c.b)), mn = fminf(c.r, fminf(c.g, c.b));
    return mx > 0.001f ? (mx - mn) / mx : 0;
}
static inline float OKDist(OKRGB a, OKRGB b) {
    float dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b;
    return sqrtf(dr * dr + dg * dg + db * db);
}
static inline OKRGB OKMix(OKRGB a, OKRGB b, float t) {
    return (OKRGB){ a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}
static inline float OKSmooth(float e0, float e1, float x) {
    float t = fminf(1, fmaxf(0, (x - e0) / (e1 - e0)));
    return t * t * (3 - 2 * t);
}

// Why the last call returned nil (for debugging).
static const char *okDarkWhy = "";

// Returns nil when the icon should stay as it is (already dark, or unreadable),
// or, with a minBackground above 0, unless its background is plain (not
// busy), neutral and at least that light (0–1 luminance). Pass 0 to convert
// any icon.
static inline UIImage *OKDarkIcon(UIImage *src, float minBackground) {
    okDarkWhy = "";
    CGImageRef cg = src.CGImage;
    if (!cg) { okDarkWhy = "no CGImage"; return nil; }
    size_t W = CGImageGetWidth(cg), H = CGImageGetHeight(cg);
    if (W < 16 || H < 16 || W > 1024 || H > 1024) { okDarkWhy = "size"; return nil; }
    uint8_t *px = calloc(W * H, 4);
    if (!px) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, W, H, 8, W * 4, cs, kCGImageAlphaPremultipliedLast);
    if (!ctx) { CGColorSpaceRelease(cs); free(px); return nil; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), cg);

    // Unpremultiplied colour of a pixel (row 0 = top), or NO if not opaque enough.
    BOOL (^at)(size_t, size_t, OKRGB *) = ^BOOL(size_t x, size_t y, OKRGB *out) {
        uint8_t *p = px + (y * W + x) * 4;
        if (p[3] < 240) return NO;
        float a = p[3] / 255.f;
        *out = (OKRGB){ p[0] / 255.f / a, p[1] / 255.f / a, p[2] / 255.f / a };
        return YES;
    };

    // Median colour of each side's band, 3–7 % in from the edge, skipping the
    // corners (a median, so a logo touching the band doesn't skew it).
    size_t i0 = (size_t)(W * 0.03), i1 = (size_t)(W * 0.07) + 1, j0 = (size_t)(H * 0.03), j1 = (size_t)(H * 0.07) + 1;
    size_t c0x = (size_t)(W * 0.2), c1x = (size_t)(W * 0.8), c0y = (size_t)(H * 0.2), c1y = (size_t)(H * 0.8);
    OKRGB side[4] = {{0}};   // top, bottom, left, right
    size_t cap = (MAX(W, H)) * (MAX(i1 - i0, j1 - j0) + 1);
    OKRGB allMed[4];
    float *ch[3] = { malloc(cap * sizeof(float)), malloc(cap * sizeof(float)), malloc(cap * sizeof(float)) };
    BOOL ok = ch[0] && ch[1] && ch[2];
    for (int s = 0; ok && s < 4; s++) {
        size_t n = 0;
        for (size_t a = (s < 2 ? c0x : c0y); a < (s < 2 ? c1x : c1y); a++)
            for (size_t d = (s < 2 ? j0 : i0); d < (s < 2 ? j1 : i1) && n < cap; d++) {
                size_t x = s == 0 || s == 1 ? a : (s == 2 ? d : W - 1 - d);
                size_t y = s == 2 || s == 3 ? a : (s == 0 ? d : H - 1 - d);
                OKRGB c;
                if (!at(x, y, &c)) continue;
                ch[0][n] = c.r; ch[1][n] = c.g; ch[2][n] = c.b; n++;
            }
        if (n < 8) { ok = NO; okDarkWhy = "band not opaque"; break; }
        float med[3];
        for (int k = 0; k < 3; k++) {
            qsort_b(ch[k], n, sizeof(float), ^int(const void *l, const void *r) { float a = *(const float *)l, b = *(const float *)r; return a < b ? -1 : a > b; });
            med[k] = ch[k][n / 2];
        }
        side[s] = (OKRGB){ med[0], med[1], med[2] };
        allMed[s] = side[s];
    }
    // A side that doesn't fit a straight gradient through the other three (a
    // logo filling that band, like Amazon's tape) is replaced by what the
    // gradient predicts there: twice the middle of the two neighbouring sides
    // minus the opposite one.
    for (int s = 0; ok && s < 4; s++) {
        int opp = s ^ 1;                          // top<->bottom, left<->right
        int n1 = s < 2 ? 2 : 0, n2 = n1 + 1;      // the two neighbouring sides
        OKRGB mid = OKMix(allMed[n1], allMed[n2], 0.5f), opposite = allMed[opp];
        OKRGB expect = { fminf(1, fmaxf(0, 2 * mid.r - opposite.r)), fminf(1, fmaxf(0, 2 * mid.g - opposite.g)), fminf(1, fmaxf(0, 2 * mid.b - opposite.b)) };
        if (OKDist(allMed[s], expect) > 0.2f && OKDist(allMed[n1], allMed[n2]) < 0.15f) side[s] = expect;
    }
    free(ch[0]); free(ch[1]); free(ch[2]);
    if (!ok) { CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px); return nil; }
    OKRGB sTop = side[0], sBottom = side[1], sLeft = side[2], sRight = side[3];
    // A gradient runs along whichever axis its sides differ on; average the
    // two only when neither dominates.
    float dv = OKDist(sTop, sBottom), dh = OKDist(sLeft, sRight);
    float wv = dv > dh * 2 ? 1 : dh > dv * 2 ? 0 : 0.5f;
    OKRGB (^bgAt)(size_t, size_t) = ^OKRGB(size_t x, size_t y) {
        OKRGB v = OKMix(sTop, sBottom, (float)y / (H - 1)), h = OKMix(sLeft, sRight, (float)x / (W - 1));
        return OKMix(h, v, wv);
    };
    OKRGB bg = { (side[0].r + side[1].r + side[2].r + side[3].r) / 4, (side[0].g + side[1].g + side[2].g + side[3].g) / 4,
                 (side[0].b + side[1].b + side[2].b + side[3].b) / 4 };

    // Gradients are rarely perfectly straight: allow more slack the more the
    // background changes across the icon.
    float tol = 0.12f + fmaxf(dv, dh) * 0.35f;

    // How well that model fits the whole border band: low means a busy background.
    int fit = 0, total = 0;
    for (size_t y = j0; y < H - j0; y++)
        for (size_t x = i0; x < W - i0; x++) {
            BOOL band = x < i1 || x >= W - i1 || y < j1 || y >= H - j1;
            OKRGB c;
            if (!band || !at(x, y, &c)) continue;
            total++;
            if (OKDist(c, bgAt(x, y)) < tol) fit++;
        }
    BOOL busy = total == 0 || fit < total * 0.6;
    // A busy icon that is dark overall (a dark theme's own artwork, like a
    // map) is already dark: leave it.
    if (busy) {
        double sum = 0; size_t n = 0;
        for (size_t y = 0; y < H; y += 2)
            for (size_t x = 0; x < W; x += 2) { OKRGB c; if (at(x, y, &c)) { sum += OKLum(c); n++; } }
        if (n && sum / n < 0.25) { okDarkWhy = "already dark (busy)"; CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px); return nil; }
    }
    float bgLum = OKLum(bg), bgSat = OKSat(bg);
#ifdef OKDARK_DEBUG
    fprintf(stderr, "  fit %d/%d tol %.2f dv %.2f dh %.2f bgLum %.2f sat %.2f\n", fit, total, tol, dv, dh, bgLum, bgSat);
#endif
    if (!busy && bgLum < 0.2f) { okDarkWhy = "already dark"; CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px); return nil; }
    if (minBackground > 0 && (busy || bgSat >= 0.2f)) { okDarkWhy = "background not plain white"; CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px); return nil; }
    if (bgLum < minBackground) { okDarkWhy = "background not light"; CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px); return nil; }
    BOOL lightBg = bgSat < 0.2f && bgLum > 0.55f;
    BOOL lightBusy = busy && bgLum > 0.6f;

    // The glyph colour for colour-on-white icons turned around: the background's
    // hue, bright enough to read on the plate.
    UIColor *tc = [UIColor colorWithRed:bg.r green:bg.g blue:bg.b alpha:1];
    CGFloat hh, ss, bb, aa;
    [tc getHue:&hh saturation:&ss brightness:&bb alpha:&aa];
    tc = [UIColor colorWithHue:hh saturation:MIN(1, ss * 1.05) brightness:MAX(bb, 0.92) alpha:1];
    CGFloat tr, tg, tb;
    [tc getRed:&tr green:&tg blue:&tb alpha:&aa];
    OKRGB tint = { tr, tg, tb };

    // How much of each pixel the logo covers, from "colour to alpha" against
    // the background (light-background icons only).
    float *covMap = NULL;
    uint8_t *orig = NULL;   // untouched pixels, as the loop below writes in place
    if (!busy && lightBg) {
        covMap = calloc(W * H, sizeof(float));
        orig = malloc(W * H * 4);
        memcpy(orig, px, W * H * 4);
        for (size_t y = 0; y < H; y++) for (size_t x = 0; x < W; x++) {
            uint8_t *p = px + (y * W + x) * 4;
            if (p[3] == 0) continue;
            float a = p[3] / 255.f;
            float cr[3] = { p[0] / 255.f / a, p[1] / 255.f / a, p[2] / 255.f / a };
            OKRGB bgc = bgAt(x, y);
            OKRGB cc = { cr[0], cr[1], cr[2] };
            float br[3] = { bgc.r, bgc.g, bgc.b }, cov = 0;
            BOOL neutral = OKSat(cc) < 0.2f;
            // Grey a touch lighter than the white is highlight or outline
            // shading on the background, not part of the logo.
            if (neutral && OKLum(cc) >= OKLum(bgc) - 0.01f) continue;
            for (int k = 0; k < 3; k++) {
                float d = cr[k] - br[k];
                cov = fmaxf(cov, d < 0 ? (br[k] > 0.001f ? -d / br[k] : 0) : (br[k] < 0.999f ? d / (1 - br[k]) : 0));
            }
            // Coloured logos: solid inside. Grey/black ones: the exact
            // coverage, so their edges blend instead of stair-stepping.
            if (!neutral) cov = fmaxf(cov, OKSmooth(tol * 0.85f, tol * 0.85f + 0.2f, OKDist(cc, bgc)));
            covMap[y * W + x] = fminf(1, cov);
        }
    }
    // Faint pixels away from the logo are soft shadows or texture on the
    // white, not anti-aliasing; keep them as plate so they don't glow.
    int edgeR = MAX(1, (int)lroundf(W / 110.f));

    const OKRGB plateTop = { 0x2a / 255.f, 0x2a / 255.f, 0x2b / 255.f }, plateBottom = { 0x12 / 255.f, 0x12 / 255.f, 0x12 / 255.f };
    for (size_t y = 0; y < H; y++) {
        OKRGB plate = OKMix(plateTop, plateBottom, (float)y / (H - 1));
        for (size_t x = 0; x < W; x++) {
            uint8_t *p = px + (y * W + x) * 4;
            if (p[3] == 0) continue;
            float a = p[3] / 255.f;
            OKRGB c = { p[0] / 255.f / a, p[1] / 255.f / a, p[2] / 255.f / a }, out;
            if (busy && lightBusy) {
                // Light and busy (holographic, photos on white): flip the
                // brightness but keep the hue, so light areas go dark and
                // dark text goes light.
                float l = OKLum(c), shift = (1 - l) - l;
                OKRGB inv = { c.r + shift, c.g + shift, c.b + shift };
                out = OKMix(plate, inv, 0.88f);
            } else if (busy) {
                out = OKMix(plate, c, 0.62f);   // dim it towards the plate
            } else {
                OKRGB bgc = bgAt(x, y);
                float fg = OKSmooth(tol * 0.85f, tol * 0.85f + 0.2f, OKDist(c, bgc));
                OKRGB g = c;
                if (lightBg) {
                    // Edge pixels are the logo blended with the background:
                    // split each into the logo's colour and how much of the
                    // pixel it covers ("colour to alpha"), so edges stay
                    // smooth on the plate instead of keeping a light fringe.
                    float cr[3] = { c.r, c.g, c.b }, br[3] = { bgc.r, bgc.g, bgc.b };
                    float cov = covMap[y * W + x];
                    if (cov < 0.5f) {
                        BOOL nearLogo = NO;
                        for (int dy = -edgeR; dy <= edgeR && !nearLogo; dy++) for (int dx = -edgeR; dx <= edgeR; dx++) {
                            long xx = (long)x + dx, yy = (long)y + dy;
                            if (xx < 0 || yy < 0 || xx >= (long)W || yy >= (long)H) continue;
                            if (covMap[yy * W + xx] >= 0.6f) { nearLogo = YES; break; }
                        }
                        if (!nearLogo) cov = 0;
                    }
                    if (cov < 0.004f) { out = plate; goto store; }
                    float raw = 0;
                    for (int k = 0; k < 3; k++) {
                        float d = cr[k] - br[k];
                        raw = fmaxf(raw, d < 0 ? (br[k] > 0.001f ? -d / br[k] : 0) : (br[k] < 0.999f ? d / (1 - br[k]) : 0));
                    }
                    if (raw < 0.9f && OKSat(c) >= 0.1f) {
                        // Coloured edge: its real colour is that of the solid
                        // logo next to it (the strongest one nearby); the
                        // coverage is how far it sits from the background
                        // towards that colour.
                        float best = 0; long bi = -1;
                        BOOL touchesBg = NO;
                        for (int dy = -1; dy <= 1 && !touchesBg; dy++) for (int dx = -1; dx <= 1; dx++) {
                            long xx = (long)x + dx, yy = (long)y + dy;
                            if (xx >= 0 && yy >= 0 && xx < (long)W && yy < (long)H && covMap[yy * W + xx] < 0.08f) { touchesBg = YES; break; }
                        }
                        if (touchesBg)
                        for (int dy = -edgeR - 1; dy <= edgeR + 1; dy++) for (int dx = -edgeR - 1; dx <= edgeR + 1; dx++) {
                            long xx = (long)x + dx, yy = (long)y + dy;
                            if (xx < 0 || yy < 0 || xx >= (long)W || yy >= (long)H) continue;
                            if (covMap[yy * W + xx] < 0.97f) continue;
                            uint8_t *q = orig + (yy * W + xx) * 4;
                            if (q[3] == 0) continue;
                            float qa = q[3] / 255.f;
                            float v = OKDist((OKRGB){ q[0] / 255.f / qa, q[1] / 255.f / qa, q[2] / 255.f / qa }, bgc);
                            if (v > best) { best = v; bi = yy * W + xx; }
                        }
                        if (bi >= 0) {
                            uint8_t *q = orig + bi * 4;
                            float qa = q[3] / 255.f;
                            OKRGB gi = { q[0] / 255.f / qa, q[1] / 255.f / qa, q[2] / 255.f / qa };
                            OKRGB d = { gi.r - bgc.r, gi.g - bgc.g, gi.b - bgc.b };
                            float dd = d.r * d.r + d.g * d.g + d.b * d.b;
                            if (dd > 0.01f) {
                                float t = ((c.r - bgc.r) * d.r + (c.g - bgc.g) * d.g + (c.b - bgc.b) * d.b) / dd;
                                t = fminf(1, fmaxf(0, t));
                                out = OKMix(plate, gi, t);
                                goto store;
                            }
                        }
                    }
                    g = (OKRGB){ br[0] + (cr[0] - br[0]) / cov, br[1] + (cr[1] - br[1]) / cov, br[2] + (cr[2] - br[2]) / cov };
                    g = (OKRGB){ fminf(1, fmaxf(0, g.r)), fminf(1, fmaxf(0, g.g)), fminf(1, fmaxf(0, g.b)) };
                    float gl = OKLum(g);
                    if (OKSat(g) < 0.2f && gl < 0.35f) { float v = 1 - gl * 0.6f; g = (OKRGB){ v, v, v }; }   // dark text → light
                    fg = cov;
                } else if (OKSat(c) < 0.25f) {
                    float l = OKLum(c);
                    g = OKMix(tint, (OKRGB){ 1, 1, 1 }, fmaxf(0, l - 0.85f) * 0.6f);                  // white glyph → app colour
                }
                out = OKMix(plate, g, fg);
            }
        store:
            p[0] = (uint8_t)lroundf(fminf(1, fmaxf(0, out.r)) * 255 * a);
            p[1] = (uint8_t)lroundf(fminf(1, fmaxf(0, out.g)) * 255 * a);
            p[2] = (uint8_t)lroundf(fminf(1, fmaxf(0, out.b)) * 255 * a);
        }
    }
    free(covMap);
    free(orig);
    CGImageRef outImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(px);
    if (!outImg) return nil;
    UIImage *res = [UIImage imageWithCGImage:outImg scale:src.scale orientation:UIImageOrientationUp];
    CGImageRelease(outImg);
    return res;
}

// Whether a theme is a dark one, by its name ("Dark", "Clear Dark", …) or an
// explicit OKDarkIcons key in its Info.plist.
static inline BOOL OKThemeIsDark(NSString *name, NSDictionary *info) {
    id flag = info[@"OKDarkIcons"];
    if ([flag respondsToSelector:@selector(boolValue)]) return [flag boolValue];
    return [name rangeOfString:@"dark" options:NSCaseInsensitiveSearch].location != NSNotFound;
}
