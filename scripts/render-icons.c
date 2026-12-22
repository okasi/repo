// Renders the OkasiKit logo PNGs from Shared/OKLogo.h (macOS):
//   clang -O2 -o /tmp/render-icons scripts/render-icons.c -framework CoreGraphics -framework ImageIO -framework CoreFoundation
//   /tmp/render-icons <out.png> <pixels> ...
// A size like s180 renders a square app icon (iOS masks the corners itself).
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <stdlib.h>
#include "../Shared/OKLogo.h"

static int render(const char *path, int px, bool square) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, px, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGContextTranslateCTM(ctx, 0, px);   // y-down like UIKit
    CGContextScaleCTM(ctx, 1, -1);
    OKLogoDrawShape(ctx, px, true, square);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), false);
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dst, img, NULL);
    bool ok = CGImageDestinationFinalize(dst);
    CFRelease(dst); CFRelease(url); CGImageRelease(img); CGContextRelease(ctx); CGColorSpaceRelease(cs);
    return ok ? 0 : 1;
}

int main(int argc, char **argv) {
    int rc = 0;
    for (int i = 1; i + 1 < argc; i += 2) {
        bool sq = argv[i + 1][0] == 's';
        rc |= render(argv[i], atoi(argv[i + 1] + sq), sq);
    }
    return rc;
}
