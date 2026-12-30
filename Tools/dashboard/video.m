#import "video.h"
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <VideoToolbox/VideoToolbox.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include "screen.h"

#define RATE_MOST  12e6    // bits a second
#define RATE_LEAST 6e5
#define SETTLED    0.008   // after a refresh: apps hand in their next frame in its first 4 ms, some a little later. Sooner
                           // than that, a capture sometimes gets it and sometimes not: 12 frames a second missed, 12 double
#define AFTER      10      // frames after the last change, in which the picture gets sharp
#define WAITING    65536   // bytes the connection hasn't taken yet: more would only make the picture late

static void (*render)(mach_port_t, CFStringRef, IOSurfaceRef, int, int);
static uint32_t (*changes)(mach_port_t);

@interface VStreamer : NSObject {
@public
    int fd;
    BOOL (^go)(void);
    VTCompressionSessionRef encoder;
    CVPixelBufferPoolRef pool;
    mach_port_t server;
    CMFormatDescriptionRef format;     // the encoder's thread only, as the bytes sent there
    atomic_int inside;                 // frames the encoder has, or that are being sent
    atomic_bool gone, fresh;
    uint32_t seen;
    int after, width, height, skipped, calm;
    double start, sent, second, rate;
    double due;
    dispatch_source_t timer;
    NSObject *line;                    // one message at a time
}
@end

// iOS doesn't write into the stream that its frames come in order, so decoders hold 8 of them back to be sure (134 ms).
// This adds it to the avcC's first parameter set: the last bit there, 0 in what we get, says whether such limits follow.
// Only if it ends the way ours do, in the three colour bytes and 6 flags that are 0; otherwise it stays as it is.
static NSData *VInOrder(NSData *avcC) {
    const uint8_t *a = avcC.bytes;
    size_t n = avcC.length > 8 ? (size_t)(a[6] << 8 | a[7]) : 0;
    if (n < 8 || n > 200 || 8 + n > avcC.length || (a[5] & 31) != 1) return avcC;
    NSMutableString *bits = [NSMutableString string];
    for (size_t i = 0, zeros = 0; i < n; i++) {
        uint8_t b = a[8 + i];
        if (zeros >= 2 && b == 3) { zeros = 0; continue; }   // there only to keep apart what would look like a start
        zeros = b ? 0 : zeros + 1;
        for (int k = 7; k >= 0; k--) [bits appendString:b >> k & 1 ? @"1" : @"0"];
    }
    NSUInteger end = [bits rangeOfString:@"1" options:NSBackwardsSearch].location;
    if (end == NSNotFound) return avcC;
    [bits deleteCharactersInRange:NSMakeRange(end, bits.length - end)];
    if (![bits hasSuffix:@"000000010000110100000001000000"]) return avcC;
    [bits deleteCharactersInRange:NSMakeRange(bits.length - 1, 1)];
    // Limits follow; vectors may leave the picture; no limit on bytes and bits; vectors up to 2^15; 0 out of order; 4 kept at most.
    [bits appendString:@"1" "1" "1" "1" "000010000" "000010000" "1" "00101" "1"];
    while (bits.length % 8) [bits appendString:@"0"];
    NSMutableData *set = [NSMutableData data];
    int zeros = 0;
    for (NSUInteger i = 0; i < bits.length; i += 8) {
        uint8_t b = (uint8_t)strtoul([bits substringWithRange:NSMakeRange(i, 8)].UTF8String, NULL, 2), three = 3;
        if (zeros >= 2 && b <= 3) { [set appendBytes:&three length:1]; zeros = 0; }
        zeros = b ? 0 : zeros + 1;
        [set appendBytes:&b length:1];
    }
    NSMutableData *d = [avcC mutableCopy];
    uint16_t length = htons((uint16_t)set.length);
    [d replaceBytesInRange:NSMakeRange(8, n) withBytes:set.bytes length:set.length];
    [d replaceBytesInRange:NSMakeRange(6, 2) withBytes:&length];
    return d;
}

@implementation VStreamer

- (void)send:(uint8_t)kind at:(uint32_t)ms parts:(NSArray<NSData *> *)parts {
    NSMutableData *d = [NSMutableData data];
    uint32_t n = 0, t = htonl(ms);
    if (kind) {
        n = 5;
        for (NSData *p in parts) n += p.length;
        n = htonl(n);
    }
    [d appendBytes:&n length:4];
    if (kind) {
        [d appendBytes:&kind length:1];
        [d appendBytes:&t length:4];
        for (NSData *p in parts) [d appendData:p];
    }
    @synchronized (line) {
        const char *p = d.bytes;
        for (size_t left = d.length; left && !gone;) {
            ssize_t w = send(fd, p, left, 0);
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) { gone = YES; break; }
            p += w; left -= (size_t)w;
        }
    }
}

- (void)encoded:(CMSampleBufferRef)b {
    CMFormatDescriptionRef f = CMSampleBufferGetFormatDescription(b);
    uint32_t ms = (uint32_t)(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)) * 1000);
    if (!format || !CMFormatDescriptionEqual(f, format)) {
        NSDictionary *atoms = (__bridge NSDictionary *)CMFormatDescriptionGetExtension(f, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
        NSData *avcC = [atoms isKindOfClass:NSDictionary.class] ? atoms[@"avcC"] : nil;
        if (![avcC isKindOfClass:NSData.class]) { gone = YES; return; }
        if (format) CFRelease(format);
        format = (CMFormatDescriptionRef)CFRetain(f);
        uint16_t size[2] = { htons((uint16_t)width), htons((uint16_t)height) };
        [self send:1 at:ms parts:@[ [NSData dataWithBytes:size length:4], VInOrder(avcC) ]];
    }
    NSArray *all = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false);
    BOOL key = ![all.firstObject[(id)kCMSampleAttachmentKey_NotSync] boolValue];
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(b);
    size_t n = block ? CMBlockBufferGetDataLength(block) : 0;
    NSMutableData *d = [NSMutableData dataWithLength:n];
    if (!n || CMBlockBufferCopyDataBytes(block, 0, n, d.mutableBytes) != noErr) { fresh = YES; return; }
    [self send:key ? 2 : 3 at:ms parts:@[ d ]];
}

static void VEncoded(void *me, void *frame, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef b) {
    VStreamer *s = (__bridge VStreamer *)me;
    @autoreleasepool {
        if (status == noErr && b && !(flags & kVTEncodeInfo_FrameDropped)) [s encoded:b];
        else if (status != noErr) s->fresh = YES;   // the next one mustn't build on it
    }
    atomic_fetch_sub(&s->inside, 1);
}

- (void)setRate:(double)r {
    rate = MIN(RATE_MOST, MAX(RATE_LEAST, r));
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFTypeRef)@((int)rate));
}

- (BOOL)prepare {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        render = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
        changes = dlsym(RTLD_DEFAULT, "CARenderServerGetDirtyFrameCount");
    });
    mach_port_t (*port)(CFStringRef) = dlsym(RTLD_DEFAULT, "CARenderServerGetServerPort");
    server = port ? port(NULL) : MACH_PORT_NULL;
    CGSize size = OKScreenSize();
    if (!render || size.width < 1) return NO;
    // Of the display's size, or the picture would be cut off; H.264 wants even numbers and the encoder scales to them.
    width = (int)size.width & ~1; height = (int)size.height & ~1;
    NSDictionary *a = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @((int)size.width), (id)kCVPixelBufferHeightKey: @((int)size.height),
                         (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    if (CVPixelBufferPoolCreate(NULL, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferPoolMinimumBufferCountKey: @4 }, (__bridge CFDictionaryRef)a, &pool) != kCVReturnSuccess) return NO;
    if (VTCompressionSessionCreate(NULL, width, height, kCMVideoCodecType_H264, NULL, (__bridge CFDictionaryRef)a, NULL, VEncoded, (__bridge void *)self, &encoder) != noErr) return NO;
    CFTypeRef hardware = NULL;
    VTSessionCopyProperty(encoder, CFSTR("UsingHardwareAcceleratedVideoEncoder"), NULL, &hardware);
    BOOL fast = hardware == kCFBooleanTrue;
    if (hardware) CFRelease(hardware);
    if (!fast) return NO;
    NSDictionary *p = @{ (id)kVTCompressionPropertyKey_RealTime: @YES, (id)kVTCompressionPropertyKey_AllowFrameReordering: @NO, (id)kVTCompressionPropertyKey_ExpectedFrameRate: @60,
                         (id)kVTCompressionPropertyKey_ProfileLevel: (__bridge id)kVTProfileLevel_H264_High_AutoLevel, (id)kVTCompressionPropertyKey_MaxKeyFrameInterval: @1000000,
                         (id)kVTCompressionPropertyKey_ColorPrimaries: (__bridge id)kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                         (id)kVTCompressionPropertyKey_TransferFunction: (__bridge id)kCMFormatDescriptionTransferFunction_sRGB,
                         (id)kVTCompressionPropertyKey_YCbCrMatrix: (__bridge id)kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 };
    for (id k in p) VTSessionSetProperty(encoder, (__bridge CFStringRef)k, (__bridge CFTypeRef)p[k]);
    [self setRate:8e6];
    VTCompressionSessionPrepareToEncodeFrames(encoder);
    return YES;
}

- (void)tick:(CADisplayLink *)link {
    due = link.timestamp;
    double in = MAX(0, due + SETTLED - CACurrentMediaTime());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(in * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, 0);
}

- (void)look {
    double now = CACurrentMediaTime();
    uint32_t c = changes && server ? changes(server) : seen + 1;
    BOOL changed = c != seen || !sent;
    if (now - second >= 1) {
        // What the connection can't carry comes out as skipped frames: smaller ones then, and larger again bit by bit.
        if (skipped > 2) { [self setRate:rate * 0.7]; calm = 0; }
        else if (++calm >= 4 && rate < RATE_MOST) { [self setRate:rate * 1.2]; calm = 0; }
        skipped = 0; second = now;
        if (now - sent > 1 && !inside) { [self send:0 at:0 parts:nil]; sent = now; }
    }
    if (changed) after = AFTER;
    else if (!after) return;
    int waiting = 0;
    socklen_t n = sizeof waiting;
    getsockopt(fd, SOL_SOCKET, SO_NWRITE, &waiting, &n);
    if (inside >= 3 || waiting > WAITING) { skipped++; return; }   // `seen` stays: the change is still to be shown
    CVPixelBufferRef b = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &b) != kCVReturnSuccess) return;
    seen = c;
    after--;
    render(MACH_PORT_NULL, CFSTR("LCD"), CVPixelBufferGetIOSurface(b), 0, 0);
    BOOL whole = atomic_exchange(&fresh, NO);
    atomic_fetch_add(&inside, 1);
    if (VTCompressionSessionEncodeFrame(encoder, b, CMTimeMakeWithSeconds(now - start, 1000000), kCMTimeInvalid,
                                        whole ? (__bridge CFDictionaryRef)@{ (id)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES } : NULL, NULL, NULL) != noErr) { atomic_fetch_sub(&inside, 1); fresh = YES; }
    CVPixelBufferRelease(b);
    sent = now;
}

- (void)run {
    start = second = CACurrentMediaTime();
    fresh = YES;
    // A strict timer: iOS stretches every other wait of a daemon, 2 ms into 60.
    dispatch_queue_t q = dispatch_queue_create("screen", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, q);
    __unsafe_unretained VStreamer *me = self;
    dispatch_source_set_event_handler(timer, ^{ @autoreleasepool { if (!me->gone) [me look]; } });
    dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(timer);
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    link.preferredFramesPerSecond = 60;
    [link addToRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    while (!gone && go()) @autoreleasepool { [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.25]]; }
    [link invalidate];
    dispatch_source_cancel(timer);
    dispatch_sync(q, ^{});   // the last look is over
}

- (void)dealloc {
    if (encoder) { VTCompressionSessionInvalidate(encoder); CFRelease(encoder); }
    if (pool) CVPixelBufferPoolRelease(pool);
    if (format) CFRelease(format);
}
@end

BOOL VStream(int fd, BOOL (^begin)(void), BOOL (^go)(void)) {
    VStreamer *s = [VStreamer new];
    s->fd = fd;
    s->go = go;
    s->line = [NSObject new];
    if (![s prepare]) return NO;
    if (!begin()) return YES;
    dispatch_semaphore_t end = dispatch_semaphore_create(0);
    NSThread *t = [[NSThread alloc] initWithBlock:^{ [s run]; dispatch_semaphore_signal(end); }];
    t.name = @"screen";
    [t start];
    dispatch_semaphore_wait(end, DISPATCH_TIME_FOREVER);
    shutdown(fd, SHUT_RDWR);   // a frame may still be on its way out
    VTCompressionSessionCompleteFrames(s->encoder, kCMTimeInvalid);
    return YES;
}
