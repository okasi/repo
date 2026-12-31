// Newer compilers refer to an Objective-C protocol inside a type's name by
// address (control byte 0x0C), which iOS 16's Swift runtime can't read: every
// type mentioning one would come out null. Swift's lookup has a spare pointer for
// overriding it; ours spells those protocols out and carries on with the original.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <os/log.h>
#include <mach-o/getsect.h>
#include "memo.h"
#include "scan.h"

typedef struct { const char *p; size_t n; } Name;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static CFMutableDictionaryRef known;   // original name -> rewritten one
static char *pool; static size_t left;

// Names point at things by 32-bit distance, so copies must stay near the program.
char *ok_room(const char *near, size_t n) {
    static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER; pthread_mutex_lock(&one);
    n = (n + 7) & ~7;
    if (n > left) {
        size_t size = 1 << 20; Dl_info i;
        if (!dladdr(near, &i)) near = i.dli_fbase = (void *)_dyld_get_image_header(0);   // a name the app has put together itself (Claude's widget)
        for (uintptr_t a = (uintptr_t)i.dli_fbase + (1ull << 28); a < (uintptr_t)near + 0x70000000; a += size) {
            vm_address_t v = a;
            if (vm_allocate(mach_task_self(), &v, size, VM_FLAGS_FIXED) == KERN_SUCCESS) { pool = (char *)v; left = size; break; }
        }
        if (n > left) { pthread_mutex_unlock(&one); return NULL; }
    }
    char *r = pool; pool += n; left -= n; pthread_mutex_unlock(&one); return r;
}
static size_t skip(uint8_t c) { return c == 0 || c > 0x1f ? 1 : c < 0x18 ? 5 : 9; }

extern char *ok_protocol(const char *name);
extern const char leftOutType[] __asm__("_$s6OKShim9OKLeftOutVMn");
static Name rewrite(const char *p, size_t n) {
    NSMutableData *d = [NSMutableData data], *at = [NSMutableData data];   // new text; where its references are and what they point at
    for (size_t i = 0; i < n; i += skip(p[i])) {
        uint8_t c = p[i]; int32_t rel; intptr_t to;
        if (skip(c) != 5) { [d appendBytes:p + i length:MIN(skip(c), n - i)]; continue; }
        memcpy(&rel, p + i + 1, 4); to = (intptr_t)(p + i + 1) + rel;
        if (c == 2 && !*(const void *const *)to) {   // see leftOut
            const void **slot = (const void **)ok_room(p, 8); if (!slot) return (Name){ p, n };
            *slot = leftOutType; to = (intptr_t)slot;
        }
        if (c == 0x0C) {
            const int32_t *r = (const int32_t *)to; const char *s = (const char *)(r + 1) + r[1];
            char *full = ok_protocol(s); if (full) s = full;
            size_t k = strlen(s); if (k > 2 && !strcmp(s + k - 2, "_p")) k -= 2;
            [d appendBytes:s length:k]; free(full);
        } else {
            size_t where = d.length + 1; [at appendBytes:&where length:8]; [at appendBytes:&to length:8]; [d appendBytes:p + i length:5];
        }
    }
    char *q = ok_room(p, d.length + 1); if (!q) return (Name){ p, n };
    memcpy(q, d.bytes, d.length); q[d.length] = 0;
    const intptr_t *a = at.bytes;
    for (size_t i = 0; i < at.length / 8; i += 2) {
        intptr_t rel = a[i + 1] - (intptr_t)(q + a[i]);
        if (rel != (int32_t)rel) return (Name){ p, n };
        int32_t r = (int32_t)rel; memcpy(q + a[i], &r, 4);
    }
    return (Name){ q, d.length };
}
extern Name ok_packs(const char *p, size_t n, const void *args, const void *fn);
static BOOL hasObjC(const char *p, size_t n) { for (size_t i = OKNextMark(p, 0, n); i < n; i = OKNextMark(p, i + skip(p[i]), n)) if (p[i] == 0x0C) return YES; return NO; }
static Name objc(const char *p, size_t n) {
    pthread_mutex_lock(&lock);
    if (!known) known = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    const char *q = CFDictionaryGetValue(known, p); Name r;
    if (q) { r.p = q; r.n = 0; while (q[r.n]) r.n += skip(q[r.n]); }
    else @autoreleasepool { r = rewrite(p, n); if (r.p != p) CFDictionarySetValue(known, p, r.p); }
    pthread_mutex_unlock(&lock);
    return r;
}

// A type the app can do without and that isn't here: the reference to it is empty, and iOS 16's Swift would
// follow it. The app never uses such a type, but classes holding one are set up all the same, so a placeholder
// stands in. Not for a generic type or a protocol, which can't be swapped for a plain one.
static const void *leftOut(const char *p, size_t n, BOOL *plain) {
    const void *r = NULL; *plain = YES;
    for (size_t i = OKNextMark(p, 0, n); i + 5 <= n; i = OKNextMark(p, i + skip(p[i]), n)) {
        if (p[i] != 2) continue;
        int32_t d; memcpy(&d, p + i + 1, 4); const void *const *to = (const void *const *)(p + i + 1 + d);
        if (*to) continue;
        r = to; const char *after = p + i + 5; size_t more = n - i - 5;
        if (more && (*after == 'y' || *after == 'p' || (more > 1 && !memcmp(after, "_p", 2)))) *plain = NO;
    }
    return r;
}
Name ok_fix_name(const char *p, size_t n, const void *args, const void *fn) {
    BOOL plain; const void *empty = leftOut(p, n, &plain);
    if (empty) {
        Name r = plain ? objc(p, n) : (Name){ p, n };
        if (r.p != p) return ok_packs(r.p, r.n, args, fn);
        Dl_info i; int ok = dladdr(empty, &i);
        os_log_error(OS_LOG_DEFAULT, "OKCompat: the type for %{public}s+%lx isn't on this iOS", ok ? strrchr(i.dli_fname, '/') + 1 : "?", ok ? (long)((const char *)empty - (const char *)i.dli_fbase) : 0L);
        return (Name){ "4None4NoneV", 11 };
    }
    if (!hasObjC(p, n)) return ok_packs(p, n, args, fn);
    Name r = ok_packs(p, n, args, fn); if (r.p != p) return r;
    r = objc(p, n); return r.p == p ? r : ok_packs(r.p, r.n, args, fn);
}

// Names Swift can't find a type for, each once: an app that needs one stops right after.
static BOOL ready;   // the runtime marks results the way we think: 0 found, 1 not; see init
static uintptr_t mark[4];   // of the lookup before
void ok_name_result(const uintptr_t *r, const char *p, size_t n) {
    if (!ready) { memcpy(mark, r, sizeof mark); return; }
    if (!(uint8_t)r[3] && r[0]) return;
    static const char *seen[64]; static int count;
    pthread_mutex_lock(&lock);
    BOOL new = count < 64; for (int i = 0; i < count && new; i++) new = seen[i] != p;
    if (new) seen[count++] = p;
    pthread_mutex_unlock(&lock);
    if (!new) return;
    char w[900]; size_t k = 0;
    for (size_t i = 0; i < n && k < sizeof w - 300; i += skip(p[i])) {
        uint8_t c = p[i]; Dl_info in;
        if (skip(c) == 1) { w[k++] = c; continue; }
        const char *to;
        if (skip(c) == 9) memcpy(&to, p + i + 1, 8); else { int32_t d; memcpy(&d, p + i + 1, 4); to = p + i + 1 + d; }
        if (c == 2) to = *(const char *const *)to;
        if (!to || !dladdr(to, &in)) { k += snprintf(w + k, 40, "{%d:%p}", c, to); continue; }
        const char *file = strrchr(in.dli_fname, '/'), *name = c <= 2 && (*(const uint32_t *)to & 31) >= 16 ? to + 8 + *(const int32_t *)(to + 8) : "";
        k += snprintf(w + k, 290, "{%d:%.60s+%lx %.120s}", c, file ? file + 1 : "", (long)(to - (const char *)in.dli_fbase), name);
    }
    w[k] = 0;
    os_log_error(OS_LOG_DEFAULT, "OKCompat: Swift found no type for %{public}s", w);
}

// (x0 request, x1 x2 name, x3 arguments, x4 x5 functions, x6 original, x8 result): change the name, then the original.
__asm__(".text\n.p2align 2\n_ok_name_override:\n"
        "stp x29, x30, [sp, #-0x50]!\n mov x29, sp\n stp x0, x3, [sp, #0x10]\n stp x4, x5, [sp, #0x20]\n stp x6, x8, [sp, #0x30]\n"
        "mov x0, x1\n mov x1, x2\n mov x2, x3\n mov x3, x4\n bl _ok_fix_name\n stp x0, x1, [sp, #0x40]\n mov x2, x1\n mov x1, x0\n"
        "ldp x0, x3, [sp, #0x10]\n ldp x4, x5, [sp, #0x20]\n ldp x6, x8, [sp, #0x30]\n blr x6\n"
        "ldr x0, [sp, #0x38]\n ldp x1, x2, [sp, #0x40]\n bl _ok_name_result\n ldp x29, x30, [sp], #0x50\n ret\n");
extern void ok_name_override(void);

// Where a Swift runtime function keeps its spare pointer, once it has been called; NULL when it looks different.
void **ok_spare(const uint32_t *f) {
    for (int i = 0; i < 30; i++) {
        uint32_t a = f[i], b = f[i + 1], c = f[i + 2];   // adrp x, page; ldr y, [x, #n]; cbz y
        if ((a & 0x9f000000) != 0x90000000 || (b & 0xffc00000) != 0xf9400000 || (c & 0xff000000) != 0xb4000000) continue;
        if (((b >> 5) & 31) != (a & 31) || (b & 31) != (c & 31)) continue;
        int64_t page = (int64_t)(((uint64_t)((a >> 5) & 0x7ffff) << 2 | ((a >> 29) & 3)) << 43) >> 31;
        return (void **)(((uintptr_t)(f + i) & ~0xfffull) + page + ((b >> 10) & 0xfff) * 8);
    }
    os_log_error(OS_LOG_DEFAULT, "OKCompat: this iOS's Swift runtime looks different; some types won't be found");
    return NULL;
}
__attribute__((constructor(101))) static void init(void) {
    const uint32_t *f = dlsym(dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_LAZY), "swift_getTypeByMangledNameInContext");
    if (!f) return;
    ((const void *(*)(const char *, size_t, const void *, const void *))f)("Si", 2, NULL, NULL);   // sets the pointer up
    for (int i = 0; i < 40; i++) if (f[i] >> 26 == 0x25) { f += i + ((int32_t)(f[i] << 6) >> 6); break; }
    void **slot = ok_spare(f); if (!slot || *slot) return;
    *slot = (void *)ok_name_override;
    // What the runtime puts there for a type that exists and for one that doesn't.
    const void *(*find)(const char *, size_t, const void *, const void *) = dlsym(RTLD_DEFAULT, "swift_getTypeByMangledNameInContext");
    find("Si", 2, NULL, NULL); uint8_t yes = (uint8_t)mark[3]; find("4None4NoneV", 11, NULL, NULL);
    ready = yes == 0 && (uint8_t)mark[3] == 1;
}

// SwiftUI compares views by their parts, and for that looks through the types of everything they hold. It keeps nothing
// of what it finds inside: 285,000 of ChatGPT's 315,000 questions while it starts were asked before, 0.8 s on a thread next to
// the main one. Only its questions, and only where the list of arguments is a type's own: another's may be used again.
typedef const void *(*InContext)(const char *, size_t, const void *, const void *const *);
static InContext lookUp; static uintptr_t graphStart, graphSize; static OKMemo types;
static const void *lookUpOnce(const char *p, size_t n, const void *context, const void *const *args) {
    if ((uintptr_t)__builtin_return_address(0) - graphStart >= graphSize || !context
        || (args && (args[-1] != context || (uintptr_t)args[-2] - 0x200 > 2))) return lookUp(p, n, context, args);
    const OKAnswer *e = OKRecall(&types, p, context, args); if (e) return e->answer;
    const void *r = lookUp(p, n, context, args); if (r) OKRemember(&types, p, context, args, r, 0);
    return r;
}
extern void ok_hook(void *function, void *replacement, void **original);
__attribute__((constructor(103))) static void remember(void) {
    Dl_info i; void *f = dlsym(dlopen("/System/Library/PrivateFrameworks/AttributeGraph.framework/AttributeGraph", RTLD_LAZY), "AGGraphCreate");
    unsigned long size = 0; if (!f || !dladdr(f, &i)) return;
    graphStart = (uintptr_t)getsegmentdata(i.dli_fbase, "__TEXT", &size); graphSize = size; if (!graphStart) return;
    ok_hook(dlsym(RTLD_DEFAULT, "swift_getTypeByMangledNameInContext"), lookUpOnce, (void **)&lookUp);
}
