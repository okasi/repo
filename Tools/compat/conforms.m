// Whether a type conforms to a protocol is something Swift, and SwiftUI most of all, asks thousands of times while an
// app starts. For what's in iOS there is a table. For the app itself Apple's loader prepares one too, but not when a
// library is added to the launch, and iOS 16 then reads through every conformance in the app for each new question:
// 3 ms each in an app with 45,000 of them, over a second of the main thread and ten on others (Copilot). So the app's
// are put in a table here. Anything out of the ordinary goes to the original, which still knows the full rules.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <pthread.h>
#include <stdatomic.h>
#include "memo.h"

typedef struct { int32_t protocol, type, table; uint32_t flags; } Record;   // the first three are distances from themselves
typedef const void *(*Conforms)(const void *type, const void *protocol);
typedef struct { uintptr_t kind; const void *value; } Found;   // from the loader; kind 2: it doesn't know
enum { kUnknown = 2 };

typedef struct Index { struct Index *next; uintptr_t mask; const uintptr_t *slots; const uintptr_t *objc; size_t objcCount; } Index;   // a slot: a record, with some bits of its hash on top
static _Atomic(Index *) indexes;
static _Atomic bool pending;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
typedef struct { const int32_t *start, *end; } Section;
static Section *sections; static size_t sectionCount, sectionRoom;
static Found (*inCache)(const void *, const void *, const void *), (*onDisk)(const void *, const void *, const void *, uint32_t);
static const void *(*witness)(const Record *, const void *, const void *const *);
static uintptr_t cacheStart, cacheEnd;
static const void *(*inContext)(const char *, size_t, const void *, const void *const *);

static const void *protocolOf(const Record *r) {
    int32_t d = r->protocol; if (!d) return NULL;
    const char *p = (const char *)r + (d & ~1); return d & 1 ? *(const void *const *)p : p;
}
static int typeKind(const Record *r) { return r->flags >> 3 & 7; }   // 0 a description, 1 a pointer to one, others name an Objective-C class
static const void *typeOf(const Record *r) {
    if (!r->type || typeKind(r) > 1) return NULL;
    const char *p = (const char *)&r->type + r->type; return typeKind(r) ? *(const void *const *)p : p;
}
static uint64_t hash(const void *protocol, const void *type) {
    uint64_t h = ((uint64_t)protocol >> 2) * 0x9E3779B97F4A7C15ull ^ ((uint64_t)type >> 2); h *= 0xD6E8FEB86659FD93ull; return h ^ h >> 32;
}
#define TAG(h) ((uintptr_t)((h) >> 48) << 48)
#define RECORD(s) ((const Record *)((s) & 0xffffffffffffull))

static void gather(void) {   // what came since the last time
    pthread_mutex_lock(&lock);
    if (!atomic_load(&pending)) { pthread_mutex_unlock(&lock); return; }
    size_t total = 0;
    for (size_t i = 0; i < sectionCount; i++) total += sections[i].end - sections[i].start;
    if (total) {
        size_t size = 64; while (size < total * 2) size *= 2;
        Index *x = calloc(1, sizeof *x); uintptr_t *slots = calloc(size, sizeof *slots), *objc = NULL; size_t objcRoom = 0;
        for (size_t i = 0; i < sectionCount; i++) {
            for (const int32_t *l = sections[i].start; l < sections[i].end; l++) {
                if (!*l) continue;
                const Record *r = (const Record *)((const char *)l + *l);
                const void *p = protocolOf(r), *t = p ? typeOf(r) : NULL; if (!p) continue;
                if (!t) {
                    if (typeKind(r) < 2) continue;
                    if (x->objcCount == objcRoom) objc = realloc(objc, (objcRoom = objcRoom * 2 ?: 32) * sizeof *objc);
                    objc[x->objcCount++] = (uintptr_t)p; continue;
                }
                uint64_t h = hash(p, t); size_t at = h & (size - 1);
                while (slots[at]) at = (at + 1) & (size - 1);
                slots[at] = (uintptr_t)r | TAG(h);
            }
        }
        x->mask = size - 1; x->slots = slots; x->objc = objc; x->next = atomic_load(&indexes);
        atomic_store(&indexes, x);
    }
    sectionCount = 0; atomic_store(&pending, false);
    pthread_mutex_unlock(&lock);
}
static const Record *look(const void *protocol, const void *type, int *count) {
    const Record *found = NULL; uint64_t h = hash(protocol, type);
    for (const Index *x = atomic_load(&indexes); x; x = x->next)
        for (size_t at = h & x->mask; x->slots[at]; at = (at + 1) & x->mask) {
            if ((x->slots[at] ^ TAG(h)) >> 48) continue;
            const Record *r = RECORD(x->slots[at]);
            if (protocolOf(r) == protocol && typeOf(r) == type) { found = r; ++*count; }
        }
    return found;
}
static bool forObjC(const void *protocol) {
    for (const Index *x = atomic_load(&indexes); x; x = x->next)
        for (size_t i = 0; i < x->objcCount; i++) if (x->objc[i] == (uintptr_t)protocol) return true;
    return false;
}

// What describes a type, NULL when nothing does (a plain Objective-C class for one); false for what isn't handled here.
static bool describe(const void *type, const uint32_t **description, bool *class) {
    uintptr_t kind = *(const uintptr_t *)type; const uint32_t *d = NULL;
    *class = kind > 0x7ff || kind == 0;
    if (*class) { if (((const uint8_t *)type)[32] & 2) d = ((const uint32_t *const *)type)[8]; }
    else if (kind >= 0x200 && kind <= 0x202) { d = ((const uint32_t *const *)type)[1]; if (!d) return false; }   // struct, enum, optional
    else if (kind == 0x303) {   // any P: its protocol, when it's one and not Objective-C's
        const uint32_t *w = type; int super = w[2] >> 30 & 1; const uintptr_t *list = (const uintptr_t *)(w + 4);
        if (w[3] == 1 && !(super && list[0]) && !(list[super] & 1)) d = (const uint32_t *)list[super];
    }
    else if (kind != 0x301 && kind != 0x302 && kind != 0x304 && kind != 0x306) return false;   // tuples, functions and types themselves have none
    // One from C is described anew in every library, and those are compared by name.
    if (d && (!(*d & 0x40) || ((*d & 31) >= 16 && (*d & 0x30000) == 0x20000))) return false;
    *description = d; return true;
}
static bool plain(const void *type) { uintptr_t kind = *(const uintptr_t *)type; return kind && kind <= 0x7ff && kind != 0x305; }   // not a class
static bool inside(const void *p) { return (uintptr_t)p - cacheStart < cacheEnd - cacheStart; }

// One that holds only when the type's parts conform too (an array of something Equatable). The original would first
// read through the whole app for the record we already have: up to 4 ms, 1,800 times in one start of ChatGPT.
// false: a condition of another kind, or a type it can't be worked out for here.
static const void *ask(const void *type, const void *protocol, Conforms original);
static bool conditional(const Record *r, const void *type, const uint32_t *d, Conforms original, const void **answer, bool *sure) {
    if (!inContext || *(const uintptr_t *)type - 0x200 > 2 || r->flags >> 24) return false;   // struct, enum, optional: what they are made of follows the description
    const int32_t *q = (const int32_t *)(r + 1) + (r->flags >> 6 & 1); const void *found[16]; int n = r->flags >> 8 & 0xff, k = 0;
    if (n > 16) return false;
    for (int i = 0; i < n; i++, q += 3) {
        if (q[0] & 0x7f || q[2] & 2) return false;   // only "conforms to", and to a protocol of Swift's
        const char *name = (const char *)(q + 1) + q[1]; size_t length = 0;
        for (uint8_t c; (c = name[length]); ) length += c > 0x1f ? 1 : c < 0x18 ? 5 : 9;
        const void *part = inContext(name, length, d, (const void *const *)type + 2); if (!part) return false;
        const char *to = (const char *)(q + 2) + (q[2] & ~3); const void *protocol = q[2] & 1 ? *(const void *const *)to : to;
        const void *w = ask(part, protocol, original); if (!w) { if (!plain(part)) *sure = false; *answer = NULL; return true; }
        if (q[0] & 0x80) found[k++] = w;
    }
    *answer = witness(r, type, found); return true;
}

static const void *findOut(const void *type, const void *protocol, Conforms original, bool *sure) {
    if (atomic_load_explicit(&pending, memory_order_acquire)) gather();
    const uint32_t *d; bool class;
    // An Objective-C class comes wrapped; what counts is the class in it.
    const void *start = *(const uintptr_t *)type == 0x305 ? ((const void *const *)type)[1] : type;
    // What the loader knows goes first, and the original doesn't read through the app for that.
    for (const void *t = start; t; ) {
        if (!describe(t, &d, &class)) return original(type, protocol);
        const void *object = class ? t : NULL;
        if (onDisk && onDisk(protocol, object, d, 0).kind != kUnknown) return original(type, protocol);
        if (inside(protocol) && (inside(object) || inside(d)) && inCache(protocol, object, d).kind != kUnknown) return original(type, protocol);
        if (!class) break;
        const void *super = ((const void *const *)t)[1];
        if (!super && d && d[5]) { *sure = false; return original(type, protocol); }   // still being set up
        t = super;
    }
    for (const void *t = start; t; t = class ? ((const void *const *)t)[1] : NULL) {
        describe(t, &d, &class);
        if (!d) { if (class && forObjC(protocol)) return original(type, protocol); continue; }
        int count = 0; const Record *r = look(protocol, d, &count);
        if (!r) continue;
        if (count > 1) return original(type, protocol);
        const void *answer; if (r->flags >> 8 & 0xff) return conditional(r, t, d, original, &answer, sure) ? answer : original(type, protocol);
        return witness(r, t, NULL);
    }
    return NULL;
}

// What was asked before. A yes stays; a no holds until another library is loaded, and for classes, which can still be
// on their way, it isn't kept at all.
static OKMemo memo; static _Atomic uint64_t libraries;
static const void *ask(const void *type, const void *protocol, Conforms original) {
    const OKAnswer *e = OKRecall(&memo, type, protocol, NULL); uint64_t age = atomic_load(&libraries);
    if (e && (e->answer || e->age == age)) return e->answer;
    bool sure = true; const void *r = findOut(type, protocol, original, &sure);
    if (sure && (r || plain(type))) OKRemember(&memo, type, protocol, NULL, r, age);
    return r;
}
const void *ok_conforms(const void *type, const void *protocol, Conforms original) {
    return type && protocol ? ask(type, protocol, original) : original(type, protocol);
}

static void add(const int32_t *start, const int32_t *end) {
    if (start >= end) return;
    pthread_mutex_lock(&lock);
    if (sectionCount == sectionRoom) sections = realloc(sections, (sectionRoom = sectionRoom * 2 ?: 64) * sizeof *sections);
    sections[sectionCount++] = (Section){ start, end }; atomic_store(&pending, true);
    pthread_mutex_unlock(&lock);
}
static void added(const struct mach_header *h, intptr_t slide) {
    atomic_fetch_add(&libraries, 1);
    if (h->flags & MH_DYLIB_IN_CACHE) return;
    unsigned long n = 0; const int32_t *l = (const int32_t *)getsectiondata((const struct mach_header_64 *)h, "__TEXT", "__swift5_proto", &n);
    if (l) add(l, l + n / 4);
}
// Apps built with a newer Swift (Claude) add some themselves as they start: those for types that depend on the version of iOS.
static void (*registerMore)(const int32_t *, const int32_t *);
static void moreAdded(const int32_t *start, const int32_t *end) { registerMore(start, end); add(start, end); atomic_fetch_add(&libraries, 1); }

extern void ok_hook(void *function, void *replacement, void **original);
extern void **ok_spare(const uint32_t *f);
extern const void *_dyld_get_shared_cache_range(size_t *length);
__attribute__((constructor(102))) static void init(void) {
    void *swift = dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_LAZY);
    const uint32_t *f = dlsym(swift, "swift_conformsToProtocol"); const void *number = dlsym(swift, "$sSiN"), *equatable = dlsym(swift, "$sSQMp");
    inCache = dlsym(RTLD_DEFAULT, "_dyld_find_protocol_conformance"); onDisk = dlsym(RTLD_DEFAULT, "_dyld_find_protocol_conformance_on_disk");
    witness = dlsym(swift, "swift_getWitnessTable"); inContext = dlsym(swift, "swift_getTypeByMangledNameInContext");
    size_t length = 0; cacheStart = (uintptr_t)_dyld_get_shared_cache_range(&length); cacheEnd = cacheStart + length;
    if (!f || !number || !equatable || !inCache || !witness || !cacheStart) return;
    const void *is = ((Conforms)f)(number, equatable);   // sets the pointer up
    void **slot = ok_spare(f); if (!is || !slot || *slot) return;
    ok_hook(dlsym(swift, "swift_registerProtocolConformances"), moreAdded, (void **)&registerMore); if (!registerMore) return;
    _dyld_register_func_for_add_image(added);
    *slot = (void *)ok_conforms;
}
