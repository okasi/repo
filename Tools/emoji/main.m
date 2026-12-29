// iOS 27's emoji for this iOS. The artwork is Apple's, so it isn't in OkasiKit: this gets
// the emoji font and CoreEmoji's lists from the iOS 27.3.1 update on Apple's own server,
// 140 MB of its 10 GB, and makes them readable for this iOS.
//
// The update's system image is an Apple Encrypted Archive: clusters of 256 segments, each
// segment 1 MB of the image, encrypted (AES-CTR) and maybe compressed by itself. Apple
// hands out the archive's key to everyone; from it come the keys of the clusters below, and
// from those the ones for each segment. Every file must match its hash, so the archive's
// own signatures aren't looked at.
//
// okctl runs it as root when newEmoji is turned on, and when another language comes into use:
// then it gets just that one's names and search words. It changes no setting; it says what
// went wrong in OK_EMOJI_DIR's version.plist, for the pane.
#import "../../Shared/OKEmoji.h"
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonCryptor.h>
#include <compression.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <zlib.h>

#define UPDATE @"https://updates.cdn-apple.com/2026FallFCS/f39d41c2-0a48-433b-9ff1-03f92aac808d/iPhone17,3_27.3.1_24C101_Restore.ipsw"
#define SEGMENT (1u << 20)
#define SEGMENTS 256
#define HEADER (SEGMENTS * 40)   // of a cluster, for each segment: size, packed size, hash. 8224 bytes of signatures follow it

static const struct { unsigned index; unsigned long long at; const char *key; } kClusters[] = {   // where in the update
    { 7, 4862478591, "d882baf2620444e8f0aaaba14a2189369e93c3539d543bd80d113623185b05ed" },
    { 8, 5102306103, "88a6f1e09aca466e8d1af7f880eeee12cef98296ea948c2d43171be2dc436c4c" },
    { 19, 7914483574, "506e4e48d30285a245faf2a999721ae4e33a39158a0234aa87e99567f8f85495" },
    { 20, 8165316261, "a1f3871a1a727eb627c7dd390937afd4ee3ba536ffa8aac20cfadbf0d9821978" },
};
#define CLUSTERS (sizeof(kClusters) / sizeof(kClusters[0]))

// size: what it takes in the image. packed: a file APFS keeps compressed, size is that of its resource fork.
typedef struct { const char *name; unsigned long long at; unsigned size; BOOL packed; const char *sha256; } OKFile;
static const OKFile kFiles[] = {
    { "font", 2061406208, 139281528, NO, "c7ec8cc546e25814453fe5047181ad65b40d6c737143d421b043082aaa8dd1f0" },
    { "emoji.dat", 5256175616, 29931, YES, "6f979c82853a63f741f56b0d28a622419763f8a07b26d212e7ddfca744baa34e" },
    { "emojimeta.dat", 5256208384, 44127, YES, "7f1ce178915bd1a369c29e79ecaddd9d236c04a31b14b206ea83badc99300e58" },
    { "emoji.bitmap", 5256171520, 708, YES, "6929c79ff1a3adae99786b82f925fe06f29d9b0cb1d4526a7e2caef59884fb51" },
};
#define FILES (sizeof(kFiles) / sizeof(kFiles[0]))
#define EMOJI 4142   // on that list, with every skin tone
#include "languages.h"

static NSString *const kNoSpace = @"The emoji couldn't be saved. Is the phone's storage full?";
static NSString *const kDamaged = @"The download was damaged. Try again.";

static NSString *OKSHA256(const void *p, size_t n) {
    uint8_t h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX c;
    CC_SHA256_Init(&c);
    CC_SHA256_Update(&c, p, (CC_LONG)n);
    CC_SHA256_Final(h, &c);
    NSMutableString *s = [NSMutableString string];
    for (size_t k = 0; k < sizeof(h); k++) [s appendFormat:@"%02x", h[k]];
    return s;
}

#pragma mark - Download

// Sorts a failed download into something the user can act on; nil is worth another try.
static NSString *OKWhy(NSHTTPURLResponse *r, NSError *e) {
    if (e.code == NSURLErrorNotConnectedToInternet) return @"There is no internet connection.";
    if (e && e.code != NSURLErrorCancelled) return [NSString stringWithFormat:@"Apple's server couldn't be reached. %@", e.localizedDescription];
    if (r.statusCode == 404 || r.statusCode == 403) return @"Apple's server no longer has this iOS 27 update.";
    return @"This network changes downloads. Try another one, or turn off the VPN.";
}

// A server that ignores the range would send all 10 GB: then nothing is taken in.
@interface OKRange : NSObject <NSURLSessionDataDelegate>
@end
@implementation OKRange {
    NSMutableDictionary<NSNumber *, NSMutableData *> *_got;
    NSMutableDictionary<NSNumber *, void (^)(NSData *, NSString *)> *_then;
    NSLock *_lock;
}
- (instancetype)init {
    if ((self = [super init])) { _got = [NSMutableDictionary dictionary]; _then = [NSMutableDictionary dictionary]; _lock = [NSLock new]; }
    return self;
}
- (void)get:(NSURLSession *)s at:(unsigned long long)at size:(size_t)size then:(void (^)(NSData *, NSString *))then {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:UPDATE]];
    [r setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", at, at + size - 1] forHTTPHeaderField:@"Range"];
    [r setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [r setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *t = [s dataTaskWithRequest:r];
    t.taskDescription = [@(size) stringValue];
    [_lock lock];
    _then[@(t.taskIdentifier)] = then;
    [_lock unlock];
    [t resume];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSHTTPURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
    BOOL ok = r.statusCode == 206 && r.expectedContentLength == t.taskDescription.longLongValue;
    if (ok) _got[@(t.taskIdentifier)] = [NSMutableData dataWithCapacity:(NSUInteger)r.expectedContentLength];
    done(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { [_got[@(t.taskIdentifier)] appendData:d]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
    NSNumber *i = @(t.taskIdentifier);
    NSData *d = _got[i];
    [_got removeObjectForKey:i];
    [_lock lock];
    void (^then)(NSData *, NSString *) = _then[i];
    [_then removeObjectForKey:i];
    [_lock unlock];
    BOOL ok = !e && (long long)d.length == t.taskDescription.longLongValue;
    then(ok ? d : nil, ok ? nil : OKWhy((NSHTTPURLResponse *)t.response, e));
}
@end

#pragma mark - Archive

// RFC 5869 with an empty salt, as the archive makes one key from another: 32 bytes for
// signatures, 32 for AES and 16 to start counting from.
static void OKKey(const uint8_t *from, const char *what, const uint32_t *number, uint8_t out[80]) {
    uint8_t zero[32] = { 0 }, prk[32], t[32], info[32];
    size_t n = strlen(what);
    memcpy(info, what, n);
    if (number) { uint32_t le = OSSwapHostToLittleInt32(*number); memcpy(info + n, &le, 4); n += 4; }
    CCHmac(kCCHmacAlgSHA256, zero, 32, from, 32, prk);
    for (uint8_t i = 1; i <= 3; i++) {
        CCHmacContext c;
        CCHmacInit(&c, kCCHmacAlgSHA256, prk, 32);
        if (i > 1) CCHmacUpdate(&c, t, 32);
        CCHmacUpdate(&c, info, n);
        CCHmacUpdate(&c, &i, 1);
        CCHmacFinal(&c, t);
        memcpy(out + 32 * (i - 1), t, i == 3 ? 16 : 32);
    }
}

static NSMutableData *OKDecrypt(const uint8_t *p, size_t n, const uint8_t key[80]) {
    NSMutableData *out = [NSMutableData dataWithLength:n];
    CCCryptorRef c = NULL;
    size_t moved = 0;
    if (CCCryptorCreateWithMode(kCCDecrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, key + 64, key + 32, 32, NULL, 0, 0, kCCModeOptionCTR_BE, &c)) return nil;
    CCCryptorStatus r = CCCryptorUpdate(c, p, n, out.mutableBytes, n, &moved);
    CCCryptorRelease(c);
    return r == kCCSuccess && moved == n ? out : nil;
}

typedef struct { uint8_t key[32]; unsigned long long at[SEGMENTS + 1]; uint32_t size[SEGMENTS]; } OKCluster;

static BOOL OKReadCluster(unsigned i, NSData *d, OKCluster *c) {
    for (int k = 0; k < 32; k++) sscanf(kClusters[i].key + 2 * k, "%2hhx", &c->key[k]);
    uint8_t key[80];
    OKKey(c->key, "AEA_CHEK", NULL, key);
    NSData *h = OKDecrypt(d.bytes, HEADER, key);
    if (!h) return NO;
    c->at[0] = kClusters[i].at + HEADER + 32 + SEGMENTS * 32;
    for (int s = 0; s < SEGMENTS; s++) {
        const uint8_t *p = (const uint8_t *)h.bytes + 40 * s;
        uint32_t packed = OSReadLittleInt32(p, 4);
        c->size[s] = OSReadLittleInt32(p, 0);
        if (c->size[s] != SEGMENT || packed > SEGMENT) return NO;
        c->at[s + 1] = c->at[s] + packed;
    }
    return YES;
}

static NSData *OKSegment(const OKCluster *c, uint32_t s, const uint8_t *p) {
    uint8_t key[80];
    OKKey(c->key, "AEA_SK", &s, key);
    size_t n = (size_t)(c->at[s + 1] - c->at[s]);
    NSData *d = OKDecrypt(p, n, key);
    if (!d || n == c->size[s]) return d;
    NSMutableData *out = [NSMutableData dataWithLength:c->size[s]];
    return compression_decode_buffer(out.mutableBytes, out.length, d.bytes, n, NULL, COMPRESSION_LZFSE) == out.length ? out : nil;
}

// The files into fd, each from its own start. nil when it worked.
static NSString *OKFetch(int fd, const OKFile *const *files, const off_t *starts, unsigned count) {
    NSURLSessionConfiguration *conf = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    conf.HTTPMaximumConnectionsPerHost = 4;
    conf.timeoutIntervalForRequest = 30;
    conf.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    OKRange *get = [OKRange new];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:conf delegate:get delegateQueue:nil];   // calls it one at a time
    dispatch_queue_t work = dispatch_queue_create("com.okasi.okasikit.emoji", DISPATCH_QUEUE_CONCURRENT);
    dispatch_semaphore_t room = dispatch_semaphore_create(4);   // 4 pieces of up to 4 MB in memory
    dispatch_group_t all = dispatch_group_create();
    OKCluster *clusters = calloc(CLUSTERS, sizeof(OKCluster));
    __block NSString *why = nil;
    __block BOOL full = NO;

    // Each piece gets three tries.
    __block __weak void (^again)(unsigned long long, size_t, int, BOOL (^)(NSData *));
    void (^piece)(unsigned long long, size_t, int, BOOL (^)(NSData *)) = ^(unsigned long long at, size_t size, int tries, BOOL (^use)(NSData *)) {
        void (^more)(unsigned long long, size_t, int, BOOL (^)(NSData *)) = again;
        [get get:session at:at size:size then:^(NSData *d, NSString *error) {
            dispatch_async(work, ^{ @autoreleasepool {
                BOOL ok = d && use(d);
                if (!ok && tries > 1 && !full) { sleep(2); more(at, size, tries - 1, use); return; }
                if (!ok) @synchronized (get) { why = why ?: full ? kNoSpace : error ?: kDamaged; }
                dispatch_semaphore_signal(room);
                dispatch_group_leave(all);
            } });
        }];
    };
    again = piece;
    void (^fetch)(unsigned long long, size_t, BOOL (^)(NSData *)) = ^(unsigned long long at, size_t size, BOOL (^use)(NSData *)) {
        dispatch_semaphore_wait(room, DISPATCH_TIME_FOREVER);
        dispatch_group_enter(all);
        piece(at, size, 3, use);
    };

    // Small files share a segment, so this goes by segments.
    NSMutableIndexSet *segments = [NSMutableIndexSet indexSet], *used = [NSMutableIndexSet indexSet];
    for (unsigned f = 0; f < count; f++) {
        NSUInteger first = files[f]->at / SEGMENT, last = (files[f]->at + files[f]->size - 1) / SEGMENT;
        [segments addIndexesInRange:NSMakeRange(first, last - first + 1)];
        [used addIndexesInRange:NSMakeRange(first / SEGMENTS, last / SEGMENTS - first / SEGMENTS + 1)];
    }
    for (unsigned i = 0; i < CLUSTERS; i++)
        if ([used containsIndex:kClusters[i].index]) fetch(kClusters[i].at, HEADER, ^BOOL(NSData *d) { return OKReadCluster(i, d, &clusters[i]); });
    dispatch_group_wait(all, DISPATCH_TIME_FOREVER);

    for (NSUInteger s = segments.firstIndex; s != NSNotFound && !why;) {
        unsigned i = 0, from = s % SEGMENTS, run = 1;
        while (i < CLUSTERS && kClusters[i].index != s / SEGMENTS) i++;
        if (i == CLUSTERS) { why = kDamaged; break; }
        while (run < 4 && from + run < SEGMENTS && [segments containsIndex:s + run]) run++;
        const OKCluster *c = &clusters[i];
        fetch(c->at[from], (size_t)(c->at[from + run] - c->at[from]), ^BOOL(NSData *d) {
            for (unsigned k = 0; k < run; k++) {
                NSData *out = OKSegment(c, from + k, (const uint8_t *)d.bytes + (c->at[from + k] - c->at[from]));
                if (!out) return NO;
                unsigned long long begin = (unsigned long long)(s + k) * SEGMENT, end = begin + SEGMENT;
                for (unsigned f = 0; f < count; f++) {   // the parts of files in this segment
                    unsigned long long a = MAX(files[f]->at, begin), b = MIN(files[f]->at + files[f]->size, end);
                    if (a < b && pwrite(fd, (const char *)out.bytes + (a - begin), (size_t)(b - a), starts[f] + (off_t)(a - files[f]->at)) != (ssize_t)(b - a)) { full = YES; return NO; }
                }
            }
            return YES;
        });
        s = [segments indexGreaterThanIndex:s + run - 1];
    }
    dispatch_group_wait(all, DISPATCH_TIME_FOREVER);
    [session invalidateAndCancel];
    free(clusters);
    return why;
}

// A resource fork with a file in it: blocks of 64 KB, each deflated or, after 0xff, as is.
static NSData *OKUnpack(const uint8_t *p, size_t n) {
    if (n < 0x108) return nil;
    uint32_t count = OSReadLittleInt32(p, 0x104);
    NSMutableData *all = [NSMutableData data];
    for (uint32_t i = 0; i < count; i++) {
        if (0x108 + 8 * (size_t)i + 8 > n) return nil;
        size_t at = 0x104 + (size_t)OSReadLittleInt32(p, 0x108 + 8 * i), len = OSReadLittleInt32(p, 0x10c + 8 * i);
        if (!len || at > n || len > n - at) return nil;
        if ((p[at] & 0xf) == 0xf) { [all appendBytes:p + at + 1 length:len - 1]; continue; }
        uint8_t block[65536];
        uLongf got = sizeof(block);
        if (uncompress(block, &got, p + at, len) != Z_OK) return nil;
        [all appendBytes:block length:got];
    }
    return all;
}

#pragma mark - Lists

// iOS 27 put two bytes in front of emojimeta.dat's list. Without them, and with every
// position in it two less, it is what this iOS reads: "count, 1263, length", then for
// each emoji its flags, three numbers and the positions of its characters and its name.
// Later iOS versions than 16 may have the two bytes too.
static NSData *OKOlderMeta(NSData *d) {
    if (d.length < 10 || OSReadLittleInt16(d.bytes, 0)) return nil;
    NSMutableData *m = [[d subdataWithRange:NSMakeRange(2, d.length - 2)] mutableCopy];
    uint8_t *p = m.mutableBytes;
    uint32_t count = OSReadLittleInt16(p, 0);
    if (OSReadLittleInt32(p, 4) != d.length || 8 + 16 * (size_t)count > m.length) return nil;
    OSWriteLittleInt32(p, 4, (uint32_t)m.length);
    for (uint32_t i = 0; i < count; i++) {
        uint8_t *r = p + 8 + 16 * i;
        for (int k = 8; k <= 12; k += 4) {
            uint32_t at = OSReadLittleInt32(r, k);
            if (at < 2 || at - 2 >= m.length) return nil;
            OSWriteLittleInt32(r, k, at - 2);
        }
    }
    return m;
}

#pragma mark - Font

// A glyph's picture at its own size, mirrored or not, as PNG.
static NSData *OKPicture(CTFontRef font, CGGlyph g, unsigned side, BOOL mirror) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, side, side, 8, side * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!c) return nil;
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    if (mirror) { CGContextTranslateCTM(c, side, 0); CGContextScaleCTM(c, -1, 1); }
    CGRect box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &g, NULL, 1);
    CGPoint at = CGPointMake(-box.origin.x, -box.origin.y);
    CTFontDrawGlyphs(font, &g, &at, 1, c);
    CGImageRef i = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    if (!i) return nil;
    NSMutableData *d = [NSMutableData data];
    CGImageDestinationRef to = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)d, CFSTR("public.png"), 1, NULL);
    if (to) { CGImageDestinationAddImage(to, i, NULL); if (!CGImageDestinationFinalize(to)) d = nil; CFRelease(to); }
    CGImageRelease(i);
    return to ? d : nil;
}

static uint32_t OKChecksum(uint32_t sum, const uint8_t *p, size_t n) {
    for (size_t k = 0; k < n; k++) sum += (uint32_t)p[k] << (8 * (3 - k % 4));
    return sum;
}

// iOS 27's font shows people facing right by mirroring another glyph's picture ("flip"),
// which this iOS can't, and leaves out a few of the small pictures. Here each gets one of
// its own. The pictures' table (sbix) is the last in the file and belongs to both fonts in it.
static NSString *OKMakeFont(const uint8_t *p, size_t size, NSString *from, NSString *to) {
    uint32_t fonts = OSReadBigInt32(p, 8), at = 0, len = 0, glyphs = 0;
    for (uint32_t i = 0; i < fonts; i++) {
        const uint8_t *f = p + OSReadBigInt32(p, 12 + 4 * i);
        for (int t = 0; t < OSReadBigInt16(f, 4); t++) {
            const uint8_t *e = f + 12 + 16 * t;
            if (!memcmp(e, "sbix", 4)) { at = OSReadBigInt32(e, 8); len = OSReadBigInt32(e, 12); }
            if (!memcmp(e, "maxp", 4)) glyphs = OSReadBigInt16(p + OSReadBigInt32(e, 8), 4);
        }
    }
    if (!glyphs || !at || (size_t)at + len != size) return kDamaged;
    NSArray *d = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[NSURL fileURLWithPath:from]));
    if (!d.count) return @"This iOS can't read iOS 27's emoji.";

    int fd = open(to.fileSystemRepresentation, O_CREAT | O_TRUNC | O_RDWR, 0644);
    FILE *out = fd < 0 ? NULL : fdopen(fd, "w+");
    if (!out) return kNoSpace;
    fwrite(p, 1, at, out);
    const uint8_t *sbix = p + at;
    uint32_t strikes = OSReadBigInt32(sbix, 4), pos = 8 + 4 * strikes;
    NSMutableData *head = [NSMutableData dataWithBytes:sbix length:pos];   // where each strike starts
    fwrite(head.bytes, 1, pos, out);
    NSString *why = nil;
    NSMutableArray *indexes = [NSMutableArray array];
    for (uint32_t s = 0; s < strikes && !why; s++) @autoreleasepool {
        const uint8_t *strike = sbix + OSReadBigInt32(sbix, 8 + 4 * s), *where = strike + 4;
        const uint8_t *large = sbix + OSReadBigInt32(sbix, 8 + 4 * (strikes - 1));   // it has them all
        unsigned side = OSReadBigInt16(strike, 0);
        id font = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)d[0], side, NULL));
        OSWriteBigInt32(head.mutableBytes, 8 + 4 * s, pos);
        NSMutableData *index = [NSMutableData dataWithLength:4 + 4 * ((size_t)glyphs + 1)];
        uint8_t *x = index.mutableBytes;
        memcpy(x, strike, 4);
        [indexes addObject:index];
        fwrite(x, 1, index.length, out);
        uint32_t o = (uint32_t)index.length;
        for (uint32_t g = 0; g < glyphs && !why; g++) @autoreleasepool {
            uint32_t a = OSReadBigInt32(where, 4 * g), n = OSReadBigInt32(where, 4 * g + 4) - a;
            uint32_t la = OSReadBigInt32(large, 4 + 4 * g), ln = OSReadBigInt32(large, 8 + 4 * g) - la;
            const uint8_t *r = strike + a, *l = large + la;
            OSWriteBigInt32(x, 4 + 4 * g, o);
            BOOL flip = n >= 10 && !memcmp(r + 4, "flip", 4), missing = !n && ln;
            if (!flip && !missing) { fwrite(r, 1, n, out); o += n; continue; }
            if (missing) { r = l; flip = ln >= 10 && !memcmp(l + 4, "flip", 4); }
            NSData *png = OKPicture((__bridge CTFontRef)font, flip ? OSReadBigInt16(r, 8) : (CGGlyph)g, side, flip);
            if (!png) { why = @"This iOS can't read iOS 27's emoji."; break; }
            uint8_t start[8] = { 0, 0, 0, 0, 'p', 'n', 'g', ' ' };
            fwrite(start, 1, 8, out);
            fwrite(png.bytes, 1, png.length, out);
            o += 8 + (uint32_t)png.length;
        }
        OSWriteBigInt32(x, 4 + 4 * glyphs, o);
        for (; o % 4; o++) fputc(0, out);
        pos += o;
    }
    BOOL ok = !why && fflush(out) == 0 && !ferror(out);
    ok = ok && pwrite(fd, head.bytes, head.length, at) == (ssize_t)head.length;
    for (uint32_t s = 0; ok && s < strikes; s++) ok = pwrite(fd, [indexes[s] bytes], [indexes[s] length], at + OSReadBigInt32(head.bytes, 8 + 4 * s)) == (ssize_t)[indexes[s] length];
    if (ok) {
        uint8_t *m = mmap(NULL, at + pos, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        ok = m != MAP_FAILED;
        if (ok) {
            uint32_t sum = OKChecksum(0, m + at, pos);
            for (uint32_t i = 0; i < fonts; i++) {
                uint8_t *f = m + OSReadBigInt32(m, 12 + 4 * i);
                for (int t = 0; t < OSReadBigInt16(f, 4); t++) {
                    uint8_t *e = f + 12 + 16 * t;
                    if (memcmp(e, "sbix", 4)) continue;
                    OSWriteBigInt32(e, 4, sum);
                    OSWriteBigInt32(e, 12, pos);
                }
            }
            munmap(m, at + pos);
        }
    }
    fclose(out);
    return why ?: ok ? nil : kNoSpace;
}

#pragma mark -

// The files for the languages that aren't there yet: those of all its regions, as one
// language's keyboard may use another's. English is what CoreEmoji falls back to.
static NSArray<NSValue *> *OKLanguageFiles(NSString *dir, NSArray<NSString *> *languages) {
    NSMutableArray *a = [NSMutableArray array];
    for (unsigned i = 0; i < LANGUAGE_FILES; i++) {
        NSString *name = @(kLanguages[i].name), *folder = name.stringByDeletingLastPathComponent;
        NSString *code = [folder hasPrefix:@"SearchModel-"] ? @"en" : [folder.stringByDeletingPathExtension componentsSeparatedByString:@"_"][0];
        if (![languages containsObject:code] || access([CORE_EMOJI stringByAppendingPathComponent:folder].fileSystemRepresentation, F_OK)) continue;
        if (access([dir stringByAppendingPathComponent:name].fileSystemRepresentation, F_OK)) [a addObject:[NSValue valueWithPointer:&kLanguages[i]]];
    }
    return a;
}

// nil when it worked, else what to tell the user.
static NSString *OKGetEmoji(NSString *dir, BOOL all, NSArray<NSString *> *languages) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSData *own = [NSData dataWithContentsOfFile:CORE_EMOJI @"/emojimeta.dat"];
    if (own.length < 16) return @"This iOS keeps its emoji in another way.";
    BOOL newer = OSReadLittleInt16(own.bytes, 0) == 0;
    if (OSReadLittleInt16(own.bytes, newer ? 2 : 0) >= EMOJI) return @"This iOS already has these emoji.";

    NSArray *more = OKLanguageFiles(dir, languages);
    unsigned count = 0;
    const OKFile *files[FILES + LANGUAGE_FILES];
    if (all) for (unsigned f = 0; f < FILES; f++) files[count++] = &kFiles[f];
    for (NSValue *v in more) files[count++] = v.pointerValue;
    if (!count) return nil;
    off_t starts[FILES + LANGUAGE_FILES], total = 0;
    for (unsigned f = 0; f < count; f++) { starts[f] = total; total += (files[f]->size + 0x3fff) & ~0x3fff; }
    NSNumber *free = [fm attributesOfFileSystemForPath:dir error:nil][NSFileSystemFreeSize];
    if (all && free && free.longLongValue < 3 * total) return @"There isn't enough free storage. The emoji need 500 MB while they are made, and 150 MB after that.";

    // The font first, so that the start of this file is a font too.
    NSString *raw = [dir stringByAppendingPathComponent:@".download"], *made = [dir stringByAppendingPathComponent:@".font"];
    int fd = open(raw.fileSystemRepresentation, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (fd < 0) return kNoSpace;
    NSString *why = ftruncate(fd, total) ? kNoSpace : OKFetch(fd, files, starts, count);
    uint8_t *p = why ? MAP_FAILED : mmap(NULL, (size_t)total, PROT_READ, MAP_SHARED, fd, 0);
    if (!why && p == MAP_FAILED) why = kNoSpace;
    NSMutableDictionary *lists = [NSMutableDictionary dictionary];
    for (unsigned f = 0; f < count && !why; f++) @autoreleasepool {
        const uint8_t *b = p + starts[f];
        NSData *d = files[f]->packed ? OKUnpack(b, files[f]->size) : nil;
        if (files[f]->packed && !d) why = kDamaged;
        else if (![(d ? OKSHA256(d.bytes, d.length) : OKSHA256(b, files[f]->size)) isEqual:@(files[f]->sha256)]) why = kDamaged;
        else if (d) lists[@(files[f]->name)] = d;
    }
    if (!why && all) {
        if (!newer) lists[@"emojimeta.dat"] = OKOlderMeta(lists[@"emojimeta.dat"]);
        if (!lists[@"emojimeta.dat"]) why = kDamaged;
        if (!why) why = OKMakeFont(p, files[0]->size, raw, made);
        if (!why && rename(made.fileSystemRepresentation, [dir stringByAppendingPathComponent:OK_EMOJI_FONT].fileSystemRepresentation)) why = kNoSpace;
    }
    for (NSString *n in why ? @{} : lists) {
        NSString *to = [dir stringByAppendingPathComponent:n];
        [fm createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if (![lists[n] writeToFile:to atomically:YES]) why = kNoSpace;
    }
    if (p != MAP_FAILED) munmap(p, (size_t)total);
    close(fd);
    [fm removeItemAtPath:raw error:nil];
    [fm removeItemAtPath:made error:nil];
    return why;
}

// okasikit-emoji [folder [language…]]
int main(int argc, char *argv[]) {
    @autoreleasepool {
        umask(022);   // every process reads them
        NSString *dir = argc > 1 ? @(argv[1]) : OK_EMOJI_DIR, *path = [dir stringByAppendingPathComponent:OK_EMOJI_MARK];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableArray *languages = [NSMutableArray array];
        for (int i = 2; i < argc; i++) [languages addObject:@(argv[i])];
        NSArray *wanted = languages.count ? languages : OKEmojiLanguages();
        NSDictionary *mark = [NSDictionary dictionaryWithContentsOfFile:path];
        BOOL ready = [mark[@"version"] isEqual:@OK_EMOJI_VERSION] && access([dir stringByAppendingPathComponent:OK_EMOJI_FONT].fileSystemRepresentation, R_OK) == 0;
        NSString *why = OKGetEmoji(dir, !ready, wanted);
        // With only a language missing the emoji still work: okctl tries again later.
        if (!why) [@{ @"version": @OK_EMOJI_VERSION, @"languages": wanted } writeToFile:path atomically:YES];
        else if (!ready) [@{ @"error": why } writeToFile:path atomically:YES];
        printf("%s\n", why.UTF8String ?: "done");
        return why != nil;
    }
}
