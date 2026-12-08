// Renders the OkasiKit logo PNGs from Shared/OKLogo.h (macOS):
//   clang -O2 -o /tmp/render-icons scripts/render-icons.c -framework CoreGraphics -framework ImageIO -framework CoreFoundation
//   /tmp/render-icons <out.png> <pixels> [tile=1] ...
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <stdlib.h>
#include "../Shared/OKLogo.h"

static int render(const char *path, int px) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, px, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGContextTranslateCTM(ctx, 0, px);   // y-down like UIKit
    CGContextScaleCTM(ctx, 1, -1);
    OKLogoDraw(ctx, px, true);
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
    for (int i = 1; i + 1 < argc; i += 2) rc |= render(argv[i], atoi(argv[i + 1]));
    return rc;
}
