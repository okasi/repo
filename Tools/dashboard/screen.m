#import "screen.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <IOSurface/IOSurfaceRef.h>
#include <dlfcn.h>
#include <mach/mach.h>

#define MAX_WIDTH 750   // wider screens are scaled down to this

static int OKScreenSide(CFStringRef key) {
    static CFTypeRef (*answer)(CFStringRef);
    if (!answer) answer = dlsym(dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW), "MGCopyAnswer");
    id v = answer ? (__bridge_transfer id)answer(key) : nil;
    return [v respondsToSelector:@selector(intValue)] ? [v intValue] : 0;
}

CGSize OKScreenSize(void) {
    int w = OKScreenSide(CFSTR("main-screen-width")), h = OKScreenSide(CFSTR("main-screen-height"));
    return w < 1 || h < 1 ? CGSizeZero : CGSizeMake(MIN(w, h), MAX(w, h));
}

@implementation OKScreen {
    void (*_render)(mach_port_t, CFStringRef, IOSurfaceRef, int, int);
    IOSurfaceRef _surface;
    CGContextRef _full, _small;   // _small only when scaling
    NSMutableData *_last;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW);
    _render = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
    CGSize size = OKScreenSize();
    int w = (int)size.width, h = (int)size.height;
    if (!_render || w < 1) return self;
    _surface = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h),
                                                            (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
    if (!_surface) return self;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little;
    _last = [NSMutableData dataWithLength:IOSurfaceGetBytesPerRow(_surface) * (size_t)h];
    // Encodes from our copy, which the next capture can't change halfway.
    _full = CGBitmapContextCreate(_last.mutableBytes, (size_t)w, (size_t)h, 8, IOSurfaceGetBytesPerRow(_surface), cs, info);
    if (w > MAX_WIDTH) {
        _small = CGBitmapContextCreate(NULL, MAX_WIDTH, (size_t)(h * (double)MAX_WIDTH / w), 8, 0, cs, info);
        CGContextSetInterpolationQuality(_small, kCGInterpolationMedium);
    }
    CGColorSpaceRelease(cs);
    return self;
}

- (void)dealloc {
    if (_full) CGContextRelease(_full);
    if (_small) CGContextRelease(_small);
    if (_surface) CFRelease(_surface);
}

- (BOOL)works { return _full != NULL; }

- (NSData *)frame:(BOOL)force {
    if (!_full) return nil;
    _render(MACH_PORT_NULL, CFSTR("LCD"), _surface, 0, 0);
    IOSurfaceLock(_surface, kIOSurfaceLockReadOnly, NULL);
    BOOL same = memcmp(IOSurfaceGetBaseAddress(_surface), _last.bytes, _last.length) == 0;
    if (!same) memcpy(_last.mutableBytes, IOSurfaceGetBaseAddress(_surface), _last.length);
    IOSurfaceUnlock(_surface, kIOSurfaceLockReadOnly, NULL);
    if (same && !force) return nil;
    CGImageRef image = CGBitmapContextCreateImage(_full);
    if (_small) {
        CGContextDrawImage(_small, CGRectMake(0, 0, CGBitmapContextGetWidth(_small), CGBitmapContextGetHeight(_small)), image);
        CGImageRelease(image);
        image = CGBitmapContextCreateImage(_small);
    }
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef out = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg, CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(out, image, (__bridge CFDictionaryRef)@{ (id)kCGImageDestinationLossyCompressionQuality: @0.55 });
    BOOL ok = CGImageDestinationFinalize(out);
    CFRelease(out);
    CGImageRelease(image);
    return ok ? jpeg : nil;
}
@end
