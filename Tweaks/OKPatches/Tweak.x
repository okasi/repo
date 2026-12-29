// Security fixes Apple hasn't shipped for this iOS. Each has its own switch
// (patchBrotli, patchCertChain, patchBackup, patchGlyphs, patchXSLT, patchNotifText) and checks that what it hooks is
// there with the shape it expects, so another iOS version leaves it off.
//
// CVE-2026-111497: a crafted Brotli stream writes out of bounds in Google's
// decoder before 1.2.1. iOS 16 has 1.0.9 in libcompression (what CFNetwork,
// Safari and fonts use) and 1.0.7 in JetEngine (the store apps), so all their
// decoding goes to the fixed one built into this dylib.
//
// CVE-2026-114015: TLS hands the peer's certificates to Security one by one and
// skips any that Security can't parse. A malformed first certificate carrying
// the attacker's key was skipped, so the second was judged as the server's
// while the handshake was signed with the attacker's key. Reject the chain when
// any certificate is dropped (Apple's fix aborts the conversion the same way).
//
// CVE-2026-145459: backupd opens SQLite databases inside iMessage attachment
// folders while backing up, which a crafted file can turn into code execution.
// Apple's fix stops treating files there as databases; so do we.
//
// CVE-2026-86950: CoreGraphics turns a glyph's coordinates into 32-bit fixed
// point without a limit, so a crafted font makes the glyph's bounding box come
// out too small and drawing writes past the bitmap. Apple's fix limits the
// numbers in private inlined code; we draw such a glyph as an empty one.
//
// CVE-2026-125350 and others: memory bugs in libxslt, reachable from any web
// page. WebKit gets no stylesheet from it any more, so XSLT is off there.
//
// CVE-2026-28950: iOS logs the text of every notification for its suggestions
// and keeps it for weeks after the notification is gone. The log is still
// written, without the text; duetexpertd, which owns the log, blanks what is
// already in it (okctl runs as a daemon without access to that folder).
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <substrate.h>
#include <brotli/decode.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <math.h>
#include <notify.h>
#include <ptrauth.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#include "Brotli.h"
#import "Emoji.h"

static os_log_t patchLog(void) { return os_log_create("com.okasi.okasikit", "patches"); }

#pragma mark - Brotli

static compression_status (*origInit)(compression_stream *, compression_stream_operation, compression_algorithm);
static compression_status (*origProcess)(compression_stream *, int);
static compression_status (*origDestroy)(compression_stream *);
static size_t (*origDecode)(uint8_t *, size_t, const uint8_t *, size_t, void *, compression_algorithm);

static compression_status newInit(compression_stream *stream, compression_stream_operation op, compression_algorithm alg) {
    if (op == COMPRESSION_STREAM_DECODE && alg == COMPRESSION_BROTLI) return OKBrotliStreamInit(stream);
    return origInit(stream, op, alg);
}

static compression_status newProcess(compression_stream *stream, int flags) {
    return OKBrotliOwns(stream) ? OKBrotliStreamProcess(stream, flags) : origProcess(stream, flags);
}

static compression_status newDestroy(compression_stream *stream) {
    return OKBrotliOwns(stream) ? OKBrotliStreamDestroy(stream) : origDestroy(stream);
}

static size_t newDecode(uint8_t *dst, size_t dstSize, const uint8_t *src, size_t srcSize, void *scratch, compression_algorithm alg) {
    if (alg == COMPRESSION_BROTLI) return OKBrotliDecodeBuffer(dst, dstSize, src, srcSize);
    return origDecode(dst, dstSize, src, srcSize, scratch, alg);
}

static void patchCompression(void) {
    // Streams come from ours only once the calls that use them are in place.
    MSHookFunction((void *)compression_stream_destroy, (void *)newDestroy, (void **)&origDestroy);
    MSHookFunction((void *)compression_stream_process, (void *)newProcess, (void **)&origProcess);
    MSHookFunction((void *)compression_decode_buffer, (void *)newDecode, (void **)&origDecode);
    if (origDestroy && origProcess)
        MSHookFunction((void *)compression_stream_init, (void *)newInit, (void **)&origInit);
}

// JetEngine carries its own copy and exports it under Google's names.
static void patchJetEngine(void) {
    void *jet = dlopen("/System/Library/PrivateFrameworks/JetEngine.framework/JetEngine", RTLD_NOLOAD | RTLD_LAZY);
    if (!jet) return;
    // Every call that touches a decoder, its maker last. Ours has another
    // layout, so a state is only ever handled by one side's code: all or
    // nothing, and this has to run before the image's decoders are used
    // (it is, as the image is already loaded when the tweak starts).
    struct { const char *name; void *fixed; void *found; } calls[] = {
        { "BrotliDecoderDestroyInstance", (void *)BrotliDecoderDestroyInstance },
        { "BrotliDecoderDecompressStream", (void *)BrotliDecoderDecompressStream },
        { "BrotliDecoderDecompress", (void *)BrotliDecoderDecompress },
        { "BrotliDecoderSetParameter", (void *)BrotliDecoderSetParameter },
        { "BrotliDecoderHasMoreOutput", (void *)BrotliDecoderHasMoreOutput },
        { "BrotliDecoderTakeOutput", (void *)BrotliDecoderTakeOutput },
        { "BrotliDecoderIsUsed", (void *)BrotliDecoderIsUsed },
        { "BrotliDecoderIsFinished", (void *)BrotliDecoderIsFinished },
        { "BrotliDecoderGetErrorCode", (void *)BrotliDecoderGetErrorCode },
        { "BrotliDecoderErrorString", (void *)BrotliDecoderErrorString },
        { "BrotliDecoderVersion", (void *)BrotliDecoderVersion },
        { "BrotliDecoderCreateInstance", (void *)BrotliDecoderCreateInstance },
    };
    const size_t n = sizeof(calls) / sizeof(calls[0]);
    for (size_t i = 0; i < n; i++)
        if (!(calls[i].found = dlsym(jet, calls[i].name))) return;
    for (size_t i = 0; i < n; i++) MSHookFunction(calls[i].found, calls[i].fixed, NULL);
}

#pragma mark - TLS certificate chain

#define OK_BORINGSSL "/usr/lib/libboringssl.dylib"

static size_t (*skNum)(const void *);
static CFArrayRef (*origCopyCerts)(void *, void *);
static volatile int certHooked;

static CFArrayRef newCopyCerts(void *ctx, void *certs) {
    CFArrayRef chain = origCopyCerts(ctx, certs);
    // One entry per certificate the peer sent; fewer means one was dropped.
    if (chain && certs && CFArrayGetCount(chain) != (CFIndex)skNum(certs)) {
        CFRelease(chain);
        os_log(patchLog(), "TLS certificate chain rejected: a certificate could not be read");
        return NULL;
    }
    return chain;
}

static void patchCertChain(void) {
    // Both are exported: MSFindSymbol reads the whole symbol table, over 1 ms in every process.
    void *lib = dlopen(OK_BORINGSSL, RTLD_NOLOAD | RTLD_LAZY);
    if (!lib) return;
    size_t (*count)(const void *) = (size_t (*)(const void *))(dlsym(lib, "sk_num") ?: dlsym(lib, "OPENSSL_sk_num"));
    void *target = dlsym(lib, "boringssl_helper_copy_certificates_from_CRYPTO_BUFFERs");
    if (!count || !target) { os_log(patchLog(), "TLS certificate fix skipped: BoringSSL has other names here"); return; }
    if (!__sync_bool_compare_and_swap(&certHooked, 0, 1)) return;
    skNum = count;
    MSHookFunction(target, (void *)newCopyCerts, (void **)&origCopyCerts);
}

#pragma mark - Glyph shapes

// This tweak loads into processes without CoreGraphics, so nothing of it is linked.
static struct {
    CFTypeID (*typeID)(void);
    void (*apply)(CGPathRef, void *, CGPathApplierFunction);
    CGMutablePathRef (*create)(void);
} cg;
static volatile int glyphHooked;

// In pixels. iOS overflows from 262144 on; a glyph drawn through a bitmap is at
// most a few hundred across.
#define OK_MAX_GLYPH 65536.0

static void checkElement(void *bad, const CGPathElement *e) {
    static const uint8_t points[] = { 1, 1, 2, 3, 0 };   // move, line, quad, curve, close
    if ((unsigned)e->type >= sizeof(points)) return;
    for (int i = 0; i < points[e->type]; i++)
        // Written so that a NaN counts as too far.
        if (!(fabs(e->points[i].x) < OK_MAX_GLYPH && fabs(e->points[i].y) < OK_MAX_GLYPH)) *(BOOL *)bad = YES;
}

static void *(*origGlyphBitmap)(CGPathRef, uint64_t, void *, uint32_t, const CGAffineTransform *, double, double);
static void *newGlyphBitmap(CGPathRef path, uint64_t ident, void *strike, uint32_t options, const CGAffineTransform *m, double dx, double dy) {
    if (path && CFGetTypeID(path) == cg.typeID()) {
        BOOL bad = NO;
        cg.apply(path, &bad, checkElement);
        if (bad) {
            os_log(patchLog(), "glyph refused: its shape reaches too far");
            CGMutablePathRef empty = cg.create();
            void *bitmap = origGlyphBitmap(empty, ident, strike, options, m, dx, dy);
            if (empty) CFRelease(empty);
            return bitmap;
        }
    }
    return origGlyphBitmap(path, ident, strike, options, m, dx, dy);
}

static void patchGlyphs(void) {
    // The function isn't public; its arguments were read from iOS 16's code only.
    if (floor(kCFCoreFoundationVersionNumber / 100) != 19) return;
    void *lib = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOLOAD | RTLD_LAZY);
    if (!lib) return;
    void *target = dlsym(lib, "CGGlyphBitmapCreateWithPathAndDilation");
    cg.typeID = dlsym(lib, "CGPathGetTypeID");
    cg.apply = dlsym(lib, "CGPathApply");
    cg.create = dlsym(lib, "CGPathCreateMutable");
    if (!target || !cg.typeID || !cg.apply || !cg.create) { os_log(patchLog(), "glyph fix skipped: CoreGraphics has other names here"); return; }
    if (!__sync_bool_compare_and_swap(&glyphHooked, 0, 1)) return;
    MSHookFunction(target, (void *)newGlyphBitmap, (void **)&origGlyphBitmap);
}

#pragma mark - XSLT

static volatile int xsltHooked;
static void *(*origParseSheet)(void *);
static void *newParseSheet(void *doc) {
    // WebKit takes NULL as a stylesheet with an error in it, and keeps the
    // document. An app that uses XSLT for its own files still can.
    Dl_info from;
    void *caller = ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address);
    if (dladdr(caller, &from) && from.dli_fname && strstr(from.dli_fname, "/WebCore.framework/")) {
        os_log(patchLog(), "XSLT refused in a web page");
        return NULL;
    }
    os_log_debug(patchLog(), "XSLT allowed for %{public}s", from.dli_fname ?: "?");
    return origParseSheet(doc);
}

static void patchXSLT(void) {
    void *lib = dlopen("/usr/lib/libxslt.1.dylib", RTLD_NOLOAD | RTLD_LAZY);
    void *target = lib ? dlsym(lib, "xsltParseStylesheetDoc") : NULL;
    if (!target || !__sync_bool_compare_and_swap(&xsltHooked, 0, 1)) return;
    MSHookFunction(target, (void *)newParseSheet, (void **)&origParseSheet);
    os_log_debug(patchLog(), "XSLT hooked");
}

#pragma mark - Libraries loaded later

static BOOL wantCert, wantGlyphs, wantXSLT;
static volatile int notifHooked;
static void patchNotifText(void);
static __thread BOOL registering;
extern const char *dyld_image_path_containing_address(const void *addr);   // much cheaper than dladdr, which also looks for a symbol

// BoringSSL, CoreGraphics, libxslt (always, in WebKit) and AppPrediction (the
// notification log) may be loaded after this tweak is.
static void onImage(const struct mach_header *mh, intptr_t slide) {
    if (registering) return;   // the hundreds already loaded: the constructor asks for ours by name
    BOOL cert = wantCert && !certHooked, glyphs = wantGlyphs && !glyphHooked, xslt = wantXSLT && !xsltHooked, notif = !notifHooked;
    if (!cert && !glyphs && !xslt && !notif) return;
    const char *path = dyld_image_path_containing_address(mh);
    if (!path) return;
    if (cert && strstr(path, "libboringssl.dylib")) patchCertChain();
    else if (glyphs && strstr(path, "/CoreGraphics.framework/CoreGraphics")) patchGlyphs();
    else if (xslt && strstr(path, "/libxslt.1.dylib")) patchXSLT();
    else if (notif && strstr(path, "/AppPredictionInternal.framework/AppPredictionInternal"))
        // Its classes are registered once this callback is through.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ patchNotifText(); });
}

#pragma mark - Notification text

@interface ATXUserNotification : NSObject
- (void)setTitle:(NSString *)title;
- (void)setSubtitle:(NSString *)subtitle;
- (void)setBody:(NSString *)body;
- (void)setUserInfo:(NSData *)info;
@end
@interface ATXUserNotificationLoggingEvent : NSObject
+ (instancetype)eventWithData:(NSData *)data dataVersion:(unsigned)version;
- (unsigned)dataVersion;
- (ATXUserNotification *)notification;
@end

static NSData *(*origSerialize)(ATXUserNotificationLoggingEvent *, SEL);
static NSData *newSerialize(ATXUserNotificationLoggingEvent *self, SEL _cmd) {
    NSData *data = origSerialize(self, _cmd);
    if (!data) return nil;
    // Read here, so the switch needs no respring; notifications are rare.
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH];
    if (prefs[@"patchNotifText"] && !OKBool(prefs, @"patchNotifText")) return data;
    // A copy made from the data: the event itself may still be in use.
    ATXUserNotificationLoggingEvent *copy = [object_getClass(self) eventWithData:data dataVersion:self.dataVersion];
    ATXUserNotification *n = copy.notification;
    if (!n) return data;
    [n setTitle:nil];
    [n setSubtitle:nil];
    [n setBody:nil];
    [n setUserInfo:nil];
    return origSerialize(copy, _cmd) ?: data;
}

// What was logged before this took effect. The log is a Biome stream (iOS 15 and
// 16): a 56-byte header (end of the entries first, "SEGB" last), then entries of
// 32 bytes (length, state, two dates, CRC-32) and their data, 8-aligned. The text
// is blanked in place with every length unchanged: iOS has the stream open, and
// still uses the rest (which app, when, what became of it).
#define OK_NOTIF_LOG "/var/mobile/Library/DuetExpertCenter/streams/userNotificationEvents/local"

static BOOL varint(const uint8_t **p, const uint8_t *end, uint64_t *v) {
    *v = 0;
    for (int shift = 0; *p < end && shift < 64; shift += 7) {
        uint8_t c = *(*p)++;
        *v |= (uint64_t)(c & 127) << shift;
        if (c < 128) return YES;
    }
    return NO;
}

// The next field of a protobuf message; *len is 0 for a number.
static BOOL nextField(const uint8_t **p, const uint8_t *end, uint64_t *field, const uint8_t **data, uint64_t *len) {
    uint64_t key, v;
    if (*p >= end || !varint(p, end, &key)) return NO;
    *field = key >> 3;
    *len = 0;
    switch (key & 7) {
        case 0: return varint(p, end, &v);
        case 1: v = 8; break;
        case 5: v = 4; break;
        case 2: if (!varint(p, end, &v)) return NO; *len = v; break;
        default: return NO;
    }
    if (v > (uint64_t)(end - *p)) return NO;
    *data = *p;
    *p += v;
    return YES;
}

// One event: field 1 is the notification, whose fields 3, 4 and 5 are title, subtitle and body.
static BOOL blankEvent(uint8_t *data, size_t len) {
    BOOL changed = NO;
    const uint8_t *p = data, *end = data + len, *note, *text;
    uint64_t field, n, m;
    while (nextField(&p, end, &field, &note, &n)) {
        if (field != 1 || !n) continue;
        const uint8_t *q = note, *stop = note + n;
        while (nextField(&q, stop, &field, &text, &m)) {
            if (field < 3 || field > 5) continue;
            for (uint64_t i = 0; i < m; i++)
                if (text[i] != ' ') { ((uint8_t *)text)[i] = ' '; changed = YES; }
        }
    }
    return changed;
}

static int blankNotifFile(const char *path) {
    int fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC), blanked = 0;
    if (fd < 0) return 0;
    struct stat st;
    uint8_t head[56], *rec = NULL;
    size_t cap = 0;
    uint32_t used;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || pread(fd, head, sizeof head, 0) != (ssize_t)sizeof head) goto out;
    memcpy(&used, head, 4);
    if (memcmp(head + 52, "SEGB", 4) || used > st.st_size) goto out;
    for (uint64_t at = 56; at + 32 <= used; ) {
        int32_t len, state;
        uint8_t h[8];
        if (pread(fd, h, 8, at) != 8) break;
        memcpy(&len, h, 4);
        memcpy(&state, h + 4, 4);
        if (len <= 0 || len > 1 << 20 || at + 32 + (uint64_t)len > used) break;
        if (state == 1) {
            // From the checksum on, so that it and the data go out in one write.
            size_t n = 8 + (size_t)len;
            if (cap < n) { rec = realloc(rec, n); cap = rec ? n : 0; if (!rec) break; }
            uint32_t crc;
            if (pread(fd, rec, n, at + 24) == (ssize_t)n) {
                memcpy(&crc, rec, 4);
                // The checksum also tells that this is the layout we think it is.
                if (crc == (uint32_t)crc32(0, rec + 8, (uInt)len) && blankEvent(rec + 8, (size_t)len)) {
                    crc = (uint32_t)crc32(0, rec + 8, (uInt)len);
                    memcpy(rec, &crc, 4);
                    if (pwrite(fd, rec, n, at + 24) == (ssize_t)n) blanked++;
                }
            }
        }
        at = (at + 32 + (uint64_t)len + 7) & ~7ull;
    }
out:
    free(rec);
    close(fd);
    return blanked;
}

static void blankNotifLog(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.okasi.okasikit.notiflog", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{ @autoreleasepool {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH];
        if (prefs[@"patchNotifText"] && !OKBool(prefs, @"patchNotifText")) return;
        int n = 0;
        NSError *error = nil;
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@OK_NOTIF_LOG error:&error];
        for (NSString *f in files)
            n += blankNotifFile([@OK_NOTIF_LOG stringByAppendingPathComponent:f].fileSystemRepresentation);
        if (n) os_log(patchLog(), "notification log: text removed from %d entries", n);
        else os_log_debug(patchLog(), "notification log: %lu files, nothing to remove (%{public}@)", (unsigned long)files.count, error.localizedDescription ?: @"ok");
    } });
}

static void patchNotifText(void) {
    NSString *event = @"ATXUserNotificationLoggingEvent", *note = @"ATXUserNotification";
    if (!NSClassFromString(event)) return;   // nearly every process
    os_log_t log = patchLog();
    if (OKHasMethod(log, event, @selector(serialize), NO, "@") && OKHasMethod(log, event, @selector(dataVersion), NO, "I") &&
        OKHasMethod(log, event, @selector(notification), NO, "@") && OKHasMethod(log, event, @selector(eventWithData:dataVersion:), YES, "@@I") &&
        OKHasMethod(log, note, @selector(setTitle:), NO, "v@") && OKHasMethod(log, note, @selector(setSubtitle:), NO, "v@") &&
        OKHasMethod(log, note, @selector(setBody:), NO, "v@") && OKHasMethod(log, note, @selector(setUserInfo:), NO, "v@") &&
        __sync_bool_compare_and_swap(&notifHooked, 0, 1))
    {
        MSHookMessageEx(NSClassFromString(event), @selector(serialize), (IMP)newSerialize, (IMP *)&origSerialize);
        // The log's owner clears what is there, now and whenever the switch is turned on.
        if (!strcmp(getprogname(), "duetexpertd")) {
            static int token;
            notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) { blankNotifLog(); });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ blankNotifLog(); });
        }
    }
}

#pragma mark - Backup

// Where iMessage puts what other people send; the folders Apple stopped
// treating as databases in iOS 27.3.1.
static BOOL excludedBackupPath(NSString *path) {
    static const char *prefixes[] = {
        "/Library/SMS/Attachments/", "/Library/SMS/Parts/", "/Library/SMS/Recents/",
        "/Library/SMS/StickerCache/", "/Library/MessagesMetaData/",
    };
    if (![path isKindOfClass:[NSString class]] || !path.length) return NO;
    const char *p = [[NSString stringWithFormat:@"/%@/", path] UTF8String];
    if (!p) return NO;
    for (size_t i = 0; i < sizeof(prefixes) / sizeof(*prefixes); i++)
        if (strcasestr(p, prefixes[i])) return YES;
    return NO;
}

static BOOL (*origIsSQLite)(id, SEL, NSString *, BOOL *, NSError **);
static BOOL newIsSQLite(id self, SEL _cmd, NSString *path, BOOL *result, NSError **error) {
    if (excludedBackupPath(path)) { if (result) *result = NO; return YES; }
    return origIsSQLite(self, _cmd, path, result, error);
}

static BOOL (*origCopyTimeout)(id, SEL, NSString *, NSString *, NSTimeInterval, NSError **);
static BOOL newCopyTimeout(id self, SEL _cmd, NSString *src, NSString *dst, NSTimeInterval timeout, NSError **error) {
    if (excludedBackupPath(src)) return NO;
    return origCopyTimeout(self, _cmd, src, dst, timeout, error);
}

static BOOL (*origCopy)(id, SEL, NSString *, NSString *, NSError **);
static BOOL newCopy(id self, SEL _cmd, NSString *src, NSString *dst, NSError **error) {
    if (excludedBackupPath(src)) return NO;
    return origCopy(self, _cmd, src, dst, error);
}

static BOOL (*origCompact)(id, SEL, NSString *, NSString *, NSError **);
static BOOL newCompact(id self, SEL _cmd, NSString *src, NSString *dst, NSError **error) {
    if (excludedBackupPath(src)) return NO;
    return origCompact(self, _cmd, src, dst, error);
}

// types: the return type then one character per argument, as OKHasMethod wants.
static void hookClassMethod(NSString *cls, SEL sel, const char *types, IMP imp, IMP *orig) {
    if (!OKHasMethod(patchLog(), cls, sel, YES, types)) return;
    MSHookMessageEx(object_getClass(NSClassFromString(cls)), sel, imp, orig);
}

static void patchBackup(void) {
    // The first two are the ones backup uses to decide and to copy; the rest
    // stop the same files reaching it by another door.
    NSString *cls = @"MBSQLiteFileHandle";
    hookClassMethod(cls, @selector(isSQLiteFileAtPath:result:error:), "B@^^", (IMP)newIsSQLite, (IMP *)&origIsSQLite);
    hookClassMethod(cls, @selector(copySQLiteFileAtPath:toPath:timeout:error:), "B@@d^", (IMP)newCopyTimeout, (IMP *)&origCopyTimeout);
    hookClassMethod(cls, @selector(copySQLiteFileAtPath:toPath:error:), "B@@^", (IMP)newCopy, (IMP *)&origCopy);
    hookClassMethod(cls, @selector(compactSQLiteDatabaseAtPath:toPath:error:), "B@@^", (IMP)newCompact, (IMP *)&origCompact);
}

#pragma mark - Containers

// OKIdentity (an app's own identity and lock for each of its containers) is needed by the few
// apps that have any, so it isn't a tweak of its own that every app would load. An extension's
// identifier starts with its app's.
#define OK_IDENTITY "/var/jb/usr/lib/okasikit/OKIdentity.dylib"
static void loadIdentity(NSDictionary *prefs) {
    char exe[PATH_MAX];   // not the first image's name: that is the jailbreak's library
    uint32_t size = sizeof exe;
    if (_NSGetExecutablePath(exe, &size) || !strstr(exe, "/containers/Bundle/Application/")) return;
    if (prefs[@"containersEnabled"] && !OKBool(prefs, @"containersEnabled")) return;
    NSDictionary *apps = [NSDictionary dictionaryWithContentsOfFile:OK_CONTAINERS_PATH][@"apps"];
    if (![apps isKindOfClass:NSDictionary.class] || !apps.count) return;
    NSString *bid = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@"."];
    BOOL mine = !bid;   // it finds out itself
    for (NSString *app in apps) mine = mine || [bid hasPrefix:[app stringByAppendingString:@"."]];
    if (mine && !dlopen(OK_IDENTITY, RTLD_NOW)) os_log_error(patchLog(), "containers: %{public}s", dlerror() ?: "?");
}

%ctor {
    @autoreleasepool {
        // The mirror only: this runs in every process, cfprefsd among them.
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH];
        BOOL (^on)(NSString *) = ^BOOL(NSString *key) { return !prefs[key] || OKBool(prefs, key); };
        if (on(@"patchBrotli")) {
            patchCompression();
            patchJetEngine();
        }
        wantCert = on(@"patchCertChain");
        wantGlyphs = on(@"patchGlyphs");
        wantXSLT = on(@"patchXSLT");
        // First, so that nothing loaded meanwhile is missed.
        registering = YES;
        _dyld_register_func_for_add_image(onImage);
        registering = NO;
        if (wantCert) patchCertChain();
        if (wantGlyphs) patchGlyphs();
        if (wantXSLT) patchXSLT();
        patchNotifText();
        const char *name = getprogname();
        if (name && (!strcmp(name, "backupd") || !strcmp(name, "BackupAgent2")) && on(@"patchBackup"))
            patchBackup();
        os_log_debug(patchLog(), "security fixes applied");
        if (OKBool(prefs, @"newEmoji")) OKEmojiStart();
        loadIdentity(prefs);
    }
}
