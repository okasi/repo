// Security fixes Apple hasn't shipped for this iOS. Each has its own switch
// (patchBrotli, patchCertChain, patchBackup) and checks that what it hooks is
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
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <substrate.h>
#include <brotli/decode.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <string.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHook.h"
#include "Brotli.h"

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
    MSImageRef image = MSGetImageByName(OK_BORINGSSL);
    if (!image) return;
    size_t (*count)(const void *) = (size_t (*)(const void *))(MSFindSymbol(image, "_sk_num") ?: MSFindSymbol(image, "_OPENSSL_sk_num"));
    void *target = MSFindSymbol(image, "_boringssl_helper_copy_certificates_from_CRYPTO_BUFFERs");
    if (!count || !target) { os_log(patchLog(), "TLS certificate fix skipped: BoringSSL has other names here"); return; }
    if (!__sync_bool_compare_and_swap(&certHooked, 0, 1)) return;
    skNum = count;
    MSHookFunction(target, (void *)newCopyCerts, (void **)&origCopyCerts);
}

// BoringSSL may be loaded after this tweak is.
static void onImage(const struct mach_header *mh, intptr_t slide) {
    if (certHooked) return;
    Dl_info info;
    if (!dladdr(mh, &info) || !info.dli_fname || !strstr(info.dli_fname, "libboringssl.dylib")) return;
    patchCertChain();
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

%ctor {
    @autoreleasepool {
        // The mirror only: this runs in every process, cfprefsd among them.
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH];
        BOOL (^on)(NSString *) = ^BOOL(NSString *key) { return !prefs[key] || OKBool(prefs, key); };
        if (on(@"patchBrotli")) {
            patchCompression();
            patchJetEngine();
        }
        if (on(@"patchCertChain")) {
            patchCertChain();
            if (!certHooked) _dyld_register_func_for_add_image(onImage);
        }
        const char *name = getprogname();
        if (name && (!strcmp(name, "backupd") || !strcmp(name, "BackupAgent2")) && on(@"patchBackup"))
            patchBackup();
        os_log_debug(patchLog(), "security fixes applied");
    }
}
