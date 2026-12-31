// Newer-iOS apps: finish the launch of apps SpringBoard started suspended
// (see Shared/OKCompat.h), and `okctl compat` to list which ones can run.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <libkern/OSByteOrder.h>
#include <mach/mach.h>
#include <mach/notify.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <mach-o/dyld_images.h>
#include <ptrauth.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <os/lock.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/proc.h>
#include <sys/event.h>
#include <sys/sysctl.h>
#include <unistd.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKCompat.h"
#import "compat.h"

extern char **environ;
extern int proc_pidpath(int pid, void *buffer, uint32_t size);
extern bool _dyld_shared_cache_contains_path(const char *path);
typedef struct { uint64_t version, address, size; uint8_t uuid[16]; const char *path; uint64_t offset; } OKCachedLib;
extern int dyld_shared_cache_iterate_text(const uint8_t *uuid, void (^f)(const OKCachedLib *lib));
extern bool _dyld_get_shared_cache_uuid(uint8_t *uuid);
extern const void *_dyld_get_shared_cache_range(size_t *length);
extern int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int size);
#define OK_PROC_PPID_ONLY 6
extern kern_return_t mach_vm_region(vm_map_t, mach_vm_address_t *, mach_vm_size_t *, vm_region_flavor_t, vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
extern kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t, mach_vm_size_t, mach_vm_address_t, mach_vm_size_t *);
extern kern_return_t mach_vm_write(vm_map_t, mach_vm_address_t, vm_offset_t, mach_msg_type_number_t);
extern kern_return_t mach_vm_protect(vm_map_t, mach_vm_address_t, mach_vm_size_t, boolean_t, vm_prot_t);

#define OK_CHAINED_FIXUPS 0x80000034u   // LC_DYLD_CHAINED_FIXUPS
#define OK_MAX_TABLE (64u << 20)

// The names our library has. An app asks for tens of thousands while it waits to start, so no objects here.
@interface OKNames : NSObject { @public NSData *text; uint32_t *slots, mask; } @end
@implementation OKNames
- (void)dealloc { free(slots); }
@end
static uint32_t OKHash(const char *s, size_t n) { uint32_t h = 2166136261u; for (size_t i = 0; i < n; i++) h = (h ^ (uint8_t)s[i]) * 16777619u; return h; }
static OKNames *OKCompatSymbols(void) {
    OKNames *x = [OKNames new]; x->text = [NSData dataWithContentsOfFile:OK_COMPAT_SYMS];
    const char *t = x->text.bytes; size_t n = x->text.length, count = 0; if (!n || n > UINT32_MAX) return nil;
    for (size_t i = 0; i < n; i++) count += t[i] == '\n';
    uint32_t size = 64; while (size < count * 2) size *= 2;
    x->slots = calloc(size, 4); x->mask = size - 1;   // where in the text a name starts, plus one
    for (size_t i = 0, end; i < n; i = end + 1) {
        for (end = i; end < n && t[end] != '\n';) end++;
        if (end == i || end == n) continue;
        uint32_t at = OKHash(t + i, end - i) & x->mask; while (x->slots[at]) at = (at + 1) & x->mask;
        x->slots[at] = (uint32_t)i + 1;
    }
    return x;
}
static BOOL OKHasName(OKNames *x, const char *name) {
    size_t n = strlen(name); if (!x || !n) return NO;
    const char *t = x->text.bytes; size_t all = x->text.length;
    for (uint32_t at = OKHash(name, n) & x->mask; x->slots[at]; at = (at + 1) & x->mask) {
        size_t i = x->slots[at] - 1; if (i + n < all && t[i + n] == '\n' && !memcmp(t + i, name, n)) return YES;
    }
    return NO;
}

#pragma mark - Import tables

// Called for each import; returns bits: 1 look it up in every loaded library, 2 allow it to be missing.
typedef int (^OKImport)(int ordinal, const char *name, BOOL optional);

static BOOL OKLeb(const uint8_t *b, uint32_t n, uint32_t *i, uint64_t *out) {
    uint64_t v = 0; int shift = 0;
    while (*i < n) {
        uint8_t c = b[(*i)++];
        if (shift < 64) v |= (uint64_t)(c & 0x7f) << shift;
        shift += 7;
        if (!(c & 0x80)) { if (out) *out = v; return YES; }
    }
    return NO;
}

// LC_DYLD_INFO bind opcodes. One "set library" opcode can serve several symbols, so the
// whole run moves to flat lookup when any of them needs it; the size never changes.
static BOOL OKRewriteOpcodes(uint8_t *b, uint32_t n, OKImport f) {
    uint32_t i = 0, ordAt = 0, ordLen = 0, nameAt = 0; int ord = 0; BOOL named = NO, ask = NO;
    while (i < n) {
        uint32_t at = i; uint8_t op = b[i] & 0xf0, imm = b[i] & 0x0f; i++;
        if (ask && op >= 0x90) {   // where it is used: some linkers name the function first and its library after that
            ask = NO;
            int r = f(ord, (const char *)b + nameAt + 1, b[nameAt] & 1);
            if (r & 2) b[nameAt] |= 0x01;
            if ((r & 1) && ordLen) memset(b + ordAt, 0x3e, ordLen);   // flat lookup
        }
        uint64_t v;
        switch (op) {
            case 0x10: ord = imm; ordAt = at; ordLen = 1; ask = named; break;
            case 0x20: if (!OKLeb(b, n, &i, &v)) return NO; ord = (int)v; ordAt = at; ordLen = i - at; ask = named; break;
            case 0x30: ord = imm ? (int8_t)(0xf0 | imm) : 0; ordLen = 0; break;
            case 0x40:
                while (i < n && b[i]) i++;
                if (i++ >= n) return NO;
                nameAt = at; named = ask = YES;
                break;
            case 0x60: case 0x70: case 0x80: case 0xa0: if (!OKLeb(b, n, &i, NULL)) return NO; break;
            case 0xc0: if (!OKLeb(b, n, &i, NULL) || !OKLeb(b, n, &i, NULL)) return NO; break;
            case 0x00: case 0x50: case 0x90: case 0xb0: break;
            default: return NO;   // threaded binds and anything unknown
        }
    }
    return YES;
}

// LC_DYLD_CHAINED_FIXUPS import table.
static BOOL OKRewriteChained(uint8_t *b, uint32_t n, OKImport f) {
    if (n < 28) return NO;
    uint32_t *h = (uint32_t *)b, imports = h[2], names = h[3], count = h[4], format = h[5];
    if (!count) return YES;   // imports nothing
    uint32_t size = format == 1 ? 4 : format == 2 ? 8 : format == 3 ? 16 : 0;
    if (!size || h[6] != 0 || names >= n || imports > n || (uint64_t)count * size > n - imports || b[n - 1] != 0) return NO;
    for (uint32_t k = 0; k < count; k++) {
        uint8_t *e = b + imports + k * size;
        if (format == 3) {
            uint64_t v; memcpy(&v, e, 8);
            uint32_t off = (uint32_t)(v >> 32); if (off >= n - names) return NO;
            int r = f((int16_t)(v & 0xffff), (char *)b + names + off, (v >> 16) & 1);
            if (r & 1) v = (v & ~0xffffull) | 0xfffe;
            if (r & 2) v |= 0x10000;
            memcpy(e, &v, 8);
        } else {
            uint32_t v; memcpy(&v, e, 4);
            uint32_t off = v >> 9; if (off >= n - names) return NO;
            int o = v & 0xff; if (o > 0xf0) o = (int8_t)o;
            int r = f(o, (char *)b + names + off, (v >> 8) & 1);
            if (r & 1) v = (v & ~0xffu) | 0xfe;
            if (r & 2) v |= 0x100;
            memcpy(e, &v, 4);
        }
    }
    return YES;
}

typedef struct { uint64_t text, linkedit, linkeditOff; uint32_t off[3], size[3]; } OKTables;   // [2] is the chained one

static BOOL OKParseCommands(const uint8_t *lc, uint32_t size, uint32_t ncmds, OKTables *t, NSMutableArray<NSString *> *libs) {
    memset(t, 0, sizeof *t);
    const uint8_t *q = lc, *end = lc + size;
    for (uint32_t i = 0; i < ncmds; i++) {
        const struct load_command *l = (const void *)q;
        if (q + sizeof *l > end || l->cmdsize < sizeof *l || q + l->cmdsize > end) return NO;
        if (l->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *s = (const void *)q;
            if (!strncmp(s->segname, "__TEXT", 16)) t->text = s->vmaddr;
            if (!strncmp(s->segname, "__LINKEDIT", 16)) { t->linkedit = s->vmaddr; t->linkeditOff = s->fileoff; }
        } else if (l->cmd == LC_DYLD_INFO_ONLY || l->cmd == LC_DYLD_INFO) {
            const struct dyld_info_command *d = (const void *)q;
            t->off[0] = d->bind_off; t->size[0] = d->bind_size; t->off[1] = d->lazy_bind_off; t->size[1] = d->lazy_bind_size;
        } else if (l->cmd == OK_CHAINED_FIXUPS) {
            const struct linkedit_data_command *d = (const void *)q;
            t->off[2] = d->dataoff; t->size[2] = d->datasize;
        } else if (l->cmd == LC_LOAD_DYLIB || l->cmd == LC_LOAD_WEAK_DYLIB || l->cmd == LC_REEXPORT_DYLIB || l->cmd == LC_LOAD_UPWARD_DYLIB) {
            const struct dylib_command *d = (const void *)q;
            uint32_t o = d->dylib.name.offset;
            [libs addObject:o < l->cmdsize ? ([[NSString alloc] initWithBytes:q + o length:strnlen((const char *)q + o, l->cmdsize - o) encoding:NSUTF8StringEncoding] ?: @"") : @""];
        }
        q += l->cmdsize;
    }
    return YES;
}

static BOOL OKSystemLib(NSArray<NSString *> *libs, int ordinal) {
    if (ordinal < 1 || ordinal > (int)libs.count) return NO;
    return [libs[ordinal - 1] hasPrefix:@"/System/"] || [libs[ordinal - 1] hasPrefix:@"/usr/lib/"];
}

// An app's framework can pass on functions of iOS as its own, one by one. dyld looks for such a function only in the
// library the framework names, and iOS 16 may have it in another one or not at all. So these count as iOS's own imports.
static void OKWalkExports(const uint8_t *t, uint32_t size, uint32_t at, char *name, uint32_t len, int depth, NSMutableSet *out, NSArray *libs) {
    uint64_t n, flags, ord;
    if (depth > 128 || at >= size || !OKLeb(t, size, &at, &n) || n >= size - at) return;
    uint32_t next = at + (uint32_t)n, i = at;
    if (n && OKLeb(t, size, &i, &flags) && (flags & 8) && OKLeb(t, size, &i, &ord) && ord <= libs.count && OKSystemLib(libs, (int)ord)) {   // 8: passed on
        NSString *s = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
        if (s) [out addObject:s];
    }
    uint32_t kids = t[next++];
    while (kids-- && next < size) {
        uint32_t l = (uint32_t)strnlen((const char *)t + next, size - next); uint64_t to;
        if (l >= size - next || len + l >= 4096) return;
        memcpy(name + len, t + next, l); next += l + 1;
        if (!OKLeb(t, size, &next, &to)) return;
        if (to && to < size) OKWalkExports(t, size, (uint32_t)to, name, len + l, depth + 1, out, libs);
    }
}
// lib: "@rpath/Some.framework/Some"; exe: a program of the app that has it.
static NSSet *OKPassedOn(NSString *lib, NSString *exe) {
    static NSMutableDictionary *known; static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    NSRange app = [exe rangeOfString:@".app/"];
    if (![lib hasPrefix:@"@rpath/"] || app.location == NSNotFound || [lib containsString:@".."]) return nil;
    NSString *path = [NSString stringWithFormat:@"%@Frameworks/%@", [exe substringToIndex:NSMaxRange(app)], [lib substringFromIndex:7]];
    os_unfair_lock_lock(&lock); NSSet *had = known[path]; os_unfair_lock_unlock(&lock);
    if (had) return had;
    NSMutableSet *out = [NSMutableSet set];
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
    const uint8_t *m = d.bytes; const struct mach_header_64 *h = (const void *)m;
    OKTables t; NSMutableArray *libs = [NSMutableArray array];
    if (d.length > sizeof *h && h->magic == MH_MAGIC_64 && sizeof *h + (uint64_t)h->sizeofcmds <= d.length && OKParseCommands(m + sizeof *h, h->sizeofcmds, h->ncmds, &t, libs)) {
        const uint8_t *q = m + sizeof *h;
        for (uint32_t i = 0; i < h->ncmds; i++) {
            const struct load_command *l = (const void *)q; uint32_t off = 0, size = 0;
            if (l->cmd == LC_DYLD_EXPORTS_TRIE) { const struct linkedit_data_command *x = (const void *)q; off = x->dataoff; size = x->datasize; }
            else if (l->cmd == LC_DYLD_INFO_ONLY || l->cmd == LC_DYLD_INFO) { const struct dyld_info_command *x = (const void *)q; off = x->export_off; size = x->export_size; }
            char name[4096];
            if (size && (uint64_t)off + size <= d.length) OKWalkExports(m + off, size, 0, name, 0, 0, out, libs);
            q += l->cmdsize;
        }
    }
    os_unfair_lock_lock(&lock); if (!known) known = [NSMutableDictionary dictionary]; known[path] = out; os_unfair_lock_unlock(&lock);
    return out;
}
static BOOL OKSystemImport(NSArray<NSString *> *libs, int ordinal, const char *name, NSString *exe) {
    if (OKSystemLib(libs, ordinal)) return YES;
    if (ordinal < 1 || ordinal > (int)libs.count) return NO;
    NSSet *s = OKPassedOn(libs[ordinal - 1], exe);
    return s.count && [s containsObject:@(name) ?: @""];
}

// Does this iOS have the function where the app looks for it? That is most of them, and those are left alone: looking
// through every loaded library takes dyld up to 0.1 ms each, half of the start for an app with thousands.
@interface OKSystemExports : NSObject { @public const uint8_t *trie; uint32_t size; NSMutableArray<OKSystemExports *> *also; } @end
@implementation OKSystemExports @end
static OKSystemExports *OKExportsOf(const char *path, int depth) {   // of a library in iOS's shared cache, nil for any other
    static NSMutableDictionary *known; if (!known) known = [NSMutableDictionary dictionary];
    NSString *key = @(path); if (!key) return nil;
    id had = known[key]; if (had) return had == NSNull.null ? nil : had;
    known[key] = NSNull.null;
    uint8_t uuid[16]; size_t length = 0; const uint8_t *cache = _dyld_get_shared_cache_range(&length);
    __block const struct mach_header_64 *h = NULL;
    if (depth > 8 || !cache || !_dyld_get_shared_cache_uuid(uuid)) return nil;
    dyld_shared_cache_iterate_text(uuid, ^(const OKCachedLib *l) { if (!h && !strcmp(l->path, path) && l->offset < length) h = (const void *)(cache + l->offset); });
    if (!h || h->magic != MH_MAGIC_64) return nil;
    OKSystemExports *x = [OKSystemExports new]; x->also = [NSMutableArray array];
    uint64_t text = 0, linkedit = 0, linkeditOff = 0; uint32_t off = 0;
    const uint8_t *q = (const void *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        const struct load_command *l = (const void *)q; const struct segment_command_64 *s = (const void *)q;
        if (l->cmd == LC_SEGMENT_64 && !strncmp(s->segname, "__TEXT", 16)) text = s->vmaddr;
        else if (l->cmd == LC_SEGMENT_64 && !strncmp(s->segname, "__LINKEDIT", 16)) { linkedit = s->vmaddr; linkeditOff = s->fileoff; }
        else if (l->cmd == LC_DYLD_EXPORTS_TRIE) { const struct linkedit_data_command *d = (const void *)q; off = d->dataoff; x->size = d->datasize; }
        else if (l->cmd == LC_DYLD_INFO_ONLY || l->cmd == LC_DYLD_INFO) { const struct dyld_info_command *d = (const void *)q; off = d->export_off; x->size = d->export_size; }
        else if (l->cmd == LC_REEXPORT_DYLIB) { OKSystemExports *r = OKExportsOf((const char *)q + ((const struct dylib_command *)q)->dylib.name.offset, depth + 1); if (r) [x->also addObject:r]; }
        q += l->cmdsize;
    }
    if (!text || !linkedit || off < linkeditOff) x->size = 0;
    else x->trie = (const uint8_t *)h + (linkedit - text) + (off - linkeditOff);
    known[key] = x;
    return x;
}
static BOOL OKExports(OKSystemExports *x, const char *name, int depth) {
    if (!x || depth > 8) return NO;
    const uint8_t *t = x->trie; uint32_t at = 0; const char *s = name;
    while (at < x->size) {   // names are stored as shared pieces
        uint64_t n, to; if (!OKLeb(t, x->size, &at, &n) || n >= x->size - at) break;
        if (!*s) { if (n) return YES; break; }
        uint32_t next = at + (uint32_t)n, kids = t[next++]; BOOL on = NO;
        while (kids-- && next < x->size && !on) {
            uint32_t l = (uint32_t)strnlen((const char *)t + next, x->size - next);
            on = l && !strncmp((const char *)t + next, s, l); next += l + 1;
            if (!OKLeb(t, x->size, &next, &to)) return NO;
            if (on) { s += l; at = to < x->size ? (uint32_t)to : x->size; }
        }
        if (!on) break;
    }
    for (OKSystemExports *r in x->also) if (OKExports(r, name, depth + 1)) return YES;
    return NO;
}
// The libraries one program names, looked up once: it has thousands of imports from each.
typedef struct { BOOL system; __unsafe_unretained OKSystemExports *exports; __unsafe_unretained NSSet *passed; } OKAsked;   // the lists of known ones keep them
static OKAsked *OKAskedLibs(NSArray<NSString *> *libs, NSString *exe) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    OKAsked *a = calloc(libs.count + 1, sizeof *a);
    os_unfair_lock_lock(&lock);
    for (int i = 1; i <= (int)libs.count; i++) if ((a[i].system = OKSystemLib(libs, i))) a[i].exports = OKExportsOf(libs[i - 1].UTF8String, 0);
    os_unfair_lock_unlock(&lock);
    for (int i = 1; i <= (int)libs.count; i++) if (!a[i].system) { NSSet *s = OKPassedOn(libs[i - 1], exe); if (s.count) a[i].passed = s; }
    return a;
}

// Whole system libraries can be new too (Observation, Synchronization). Make those optional;
// their symbols then come from our library like the rest. Returns whether anything changed.
static BOOL OKRewriteCommands(uint8_t *lc, uint32_t size, uint32_t ncmds) {
    BOOL changed = NO;
    uint8_t *q = lc, *end = lc + size;
    for (uint32_t i = 0; i < ncmds && q + sizeof(struct dylib_command) <= end; i++) {
        struct dylib_command *d = (void *)q;
        if (d->cmd == LC_LOAD_DYLIB && d->dylib.name.offset < d->cmdsize && q + d->cmdsize <= end && q[d->cmdsize - 1] == 0) {
            const char *p = (char *)q + d->dylib.name.offset;
            if ((!strncmp(p, "/usr/lib/", 9) || !strncmp(p, "/System/", 8)) && !_dyld_shared_cache_contains_path(p) && access(p, F_OK)) { d->cmd = LC_LOAD_WEAK_DYLIB; changed = YES; }
        }
        // Apps for iOS 18 keep Objective-C selectors where dyld makes memory read-only. iOS 16's
        // Objective-C runtime writes to them, so have dyld leave that memory writable.
        struct segment_command_64 *g = (void *)q;
        if (g->cmd == LC_SEGMENT_64 && q + sizeof *g <= end && (g->flags & 0x10)) { g->flags &= ~0x10u; changed = YES; }   // SG_READ_ONLY
        q += d->cmdsize;
    }
    return changed;
}

#pragma mark - Prepared changes

// Working out what to change takes a quarter of a second for a large app, which stands still meanwhile. The answer is
// the same each time, so it's kept: per app a file with, for each of its programs, which words of the import tables
// change into what. It's made after the app's first start, by a short-lived okctl (OKPrepare), which also has the time to
// find out what no library has. dyld would go through all thousand it has loaded for each of those.
typedef struct { uint32_t magic, version; uint64_t names; uint8_t ios[16]; } OKPreparedHead;
typedef struct { uint64_t program; uint32_t count, features; } OKPreparedProgram;   // that many changes follow
typedef struct { uint32_t table : 2, word : 30, value; } OKChange;
enum { kPreparedMagic = 0x4f4b5052, kPreparedVersion = 1 };

static uint64_t OKLongHash(const void *p, size_t n) { const uint8_t *b = p; uint64_t h = 14695981039346656037ull; for (size_t i = 0; i < n; i++) h = (h ^ b[i]) * 1099511628211ull; return h; }
static OKPreparedHead OKPreparedNow(OKNames *syms) {
    OKPreparedHead h = { kPreparedMagic, kPreparedVersion, OKLongHash(syms->text.bytes, syms->text.length), {0} };
    _dyld_get_shared_cache_uuid(h.ios); return h;
}
// exe: any program inside the app; its extensions share the app's file.
static NSString *OKPreparedPath(NSString *exe) {
    NSString *root = @"/Bundle/Application/"; NSRange at = [exe rangeOfString:root]; if (at.location == NSNotFound) return nil;
    NSString *id = [exe substringFromIndex:NSMaxRange(at)].pathComponents.firstObject;
    return id.length == 36 ? [OK_PREPARED_DIR stringByAppendingPathComponent:id] : nil;
}
static NSData *OKPrepared(NSString *exe, OKNames *syms) {   // nil when there is none, or it is for another iOS or version of ours
    NSString *path = OKPreparedPath(exe); NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
    if (d.length < sizeof(OKPreparedHead)) return nil;
    OKPreparedHead now = OKPreparedNow(syms); return memcmp(d.bytes, &now, sizeof now) ? nil : d;
}
static const OKPreparedProgram *OKPreparedFind(NSData *d, uint64_t program) {
    const uint8_t *b = d.bytes; size_t n = d.length;
    for (size_t i = sizeof(OKPreparedHead); i + sizeof(OKPreparedProgram) <= n;) {
        const OKPreparedProgram *p = (const void *)(b + i); i += sizeof *p;
        if (p->count > (n - i) / sizeof(OKChange)) return NULL;
        if (p->program == program) return p;
        i += p->count * sizeof(OKChange);
    }
    return NULL;
}

// What to do about an import: 0 leave it alone, else the bits for OKImport. somewhere: whether any library has it; NULL:
// not known.
typedef BOOL (^OKSomewhere)(const char *name);
static int OKDecide(const OKAsked *asked, int count, OKNames *syms, int ord, const char *name, NSUInteger *features, OKSomewhere somewhere) {
    const OKAsked *l = ord > 0 && ord <= count ? asked + ord : asked;
    if (!l->system && !(l->passed && [l->passed containsObject:@(name) ?: @""])) return 0;   // the app's own frameworks
    if (OKHasName(syms, name)) { ++*features; return 3; }
    if (OKExports(l->exports, name, 0)) return 0;
    // For the rest every loaded library, not only ours: iOS 17 also moved API between libraries (libswiftUIKit
    // into UIKit, libswiftNetwork into Network). What's still missing is left out rather than fatal.
    return somewhere && !somewhere(name) ? 2 : 3;
}

#pragma mark - Launch

static struct { dispatch_semaphore_t wake; int announced, watching; void (^log)(NSString *); } gExt;

// Redirect the missing imports of one program or framework in another process, before dyld links it.
// Returns nil, or why it couldn't.
static NSString *OKFixImage(task_t task, mach_vm_address_t base, NSString *exe, OKNames *syms, NSData *prepared, NSUInteger *moved, BOOL *embeds) {
    struct mach_header_64 h = {0}; mach_vm_size_t got = 0; kern_return_t kr;
    if (mach_vm_read_overwrite(task, base, sizeof h, (mach_vm_address_t)&h, &got) || h.magic != MH_MAGIC_64 || h.sizeofcmds > (4u << 20)) return @"unreadable header";
    OKTables t; NSMutableArray *libs = [NSMutableArray array]; NSString *err = nil;
    uint8_t *lc = malloc(h.sizeofcmds); OKAsked *asked = NULL;
    if (mach_vm_read_overwrite(task, base + sizeof h, h.sizeofcmds, (mach_vm_address_t)lc, &got) || !OKParseCommands(lc, h.sizeofcmds, h.ncmds, &t, libs)) { err = @"unreadable load commands"; goto out; }
    if (embeds) for (NSString *l in libs) if ([l hasPrefix:@"@"]) *embeds = YES;   // frameworks of its own
    const OKPreparedProgram *known = prepared ? OKPreparedFind(prepared, OKLongHash(lc, h.sizeofcmds)) : NULL;   // the commands hold its UUID
    if (OKRewriteCommands(lc, h.sizeofcmds, h.ncmds)) {
        mach_vm_size_t len = (sizeof h + h.sizeofcmds + vm_page_mask) & ~(mach_vm_size_t)vm_page_mask;
        if ((kr = mach_vm_protect(task, base, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY))
            || (kr = mach_vm_write(task, base + sizeof h, (vm_offset_t)lc, h.sizeofcmds))) { err = [NSString stringWithFormat:@"couldn't change its libraries (%d)", kr]; goto out; }
        mach_vm_protect(task, base, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    }
    if (!known) asked = OKAskedLibs(libs, exe);
    int count = (int)libs.count; const OKChange *change = known ? (const void *)(known + 1) : NULL, *last = known ? change + known->count : NULL;
    if (known) *moved += known->features;
    for (int i = 0; i < 3 && !err; i++) {
        uint32_t n = t.size[i];
        if (!n) continue;
        if (n > OK_MAX_TABLE || t.off[i] < t.linkeditOff) { err = @"unexpected import table"; break; }
        const OKChange *first = change; while (change < last && change->table == i) change++;
        if (known && first == change) continue;
        mach_vm_address_t at = base - t.text + t.linkedit + (t.off[i] - t.linkeditOff), from = at, to = at + n;
        if (known) {   // only the pages that change
            if ((uint64_t)change[-1].word * 4 + 4 > n) { err = @"prepared for another version"; break; }
            from = MAX(at, (at + first->word * 4ull) & ~(mach_vm_address_t)vm_page_mask); to = MIN(to, (at + change[-1].word * 4ull + 4 + vm_page_mask) & ~(mach_vm_address_t)vm_page_mask);
        }
        uint8_t *b = malloc(to - from); NSUInteger features = 0, *k = &features;
        for (int tries = 0; (kr = mach_vm_read_overwrite(task, from, to - from, (mach_vm_address_t)b, &got)) && tries < 20; tries++) usleep(2000);   // reading it from storage can fail for a moment
        if (kr) err = [NSString stringWithFormat:@"unreadable import table (%d)", kr];
        else if (known) for (const OKChange *c = first; c < change; c++) { uint64_t p = at + c->word * 4ull - from; uint32_t v = c->value; if (p + 4 <= to - from) memcpy(b + p, &v, 4); }
        else {
            OKImport f = ^int(int ord, const char *name, BOOL optional) { return OKDecide(asked, count, syms, ord, name, k, nil); };
            if (!(i == 2 ? OKRewriteChained(b, n, f) : OKRewriteOpcodes(b, n, f))) err = @"unknown import format";
        }
        if (!err) {
            mach_vm_address_t pg = from & ~(mach_vm_address_t)vm_page_mask, end = (to + vm_page_mask) & ~(mach_vm_address_t)vm_page_mask;
            // VM_PROT_COPY: a private copy for this process; the file isn't written.
            if ((kr = mach_vm_protect(task, pg, end - pg, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY))) err = @"-";
            const OKChange *c = first;
            for (mach_vm_address_t p = from; p < to && !kr;) {
                mach_vm_address_t next = MIN(to, (p + vm_page_size) & ~(mach_vm_address_t)vm_page_mask);
                BOOL touched = !known; while (c < change && at + c->word * 4ull < next) { touched = YES; c++; }
                if (known && c > first && at + c[-1].word * 4ull + 4 > p) touched = YES;   // one across two pages
                if (touched) kr = mach_vm_write(task, p, (vm_offset_t)(b + (p - from)), (mach_msg_type_number_t)(next - p));
                p = next;
            }
            if (kr) err = [NSString stringWithFormat:@"couldn't change the import table (%d)", kr];
            mach_vm_protect(task, pg, end - pg, FALSE, VM_PROT_READ);
            *moved += features;
        }
        free(b);
    }
out:
    free(lc); free(asked);
    return err;
}

// The app's own frameworks need the same. dyld loads them all, tells a debugger about them by calling an empty
// function, and then links them. So stop the starting thread at that function, with a hardware breakpoint.

static const struct dyld_all_image_infos *OKDyldInfo(task_t task, mach_vm_address_t *at) {
    struct task_dyld_info i = {0}; mach_msg_type_number_t c = TASK_DYLD_INFO_COUNT;
    *at = task_info(task, TASK_DYLD_INFO, (task_info_t)&i, &c) ? 0 : i.all_image_info_addr;
    return (const void *)*at;
}

// Where that function is in the task, going by where it is here: both run the same dyld.
static mach_vm_address_t OKDebuggerHook(task_t task) {
    mach_vm_address_t mine, theirs;
    const struct dyld_all_image_infos *i = OKDyldInfo(mach_task_self(), &mine);
    if (!mine || !OKDyldInfo(task, &theirs) || !i->dyldImageLoadAddress) return 0;
    const uint8_t *base = (const void *)i->dyldImageLoadAddress;
    mach_vm_address_t there = theirs - (mine - (mach_vm_address_t)base);
    uint8_t *b = malloc(4096); mach_vm_size_t got = 0;
    BOOL same = !mach_vm_read_overwrite(task, there, 4096, (mach_vm_address_t)b, &got) && !memcmp(b, base, 4096);   // load commands, with its UUID
    free(b);
    return same ? there + ((const uint8_t *)ptrauth_strip((void *)i->notification, ptrauth_key_function_pointer) - base) : 0;
}

// Stop at an address (0: nowhere), or after the next instruction.
static kern_return_t OKBreak(thread_t th, mach_vm_address_t at, BOOL step) {
    arm_debug_state64_t d; mach_msg_type_number_t c = ARM_DEBUG_STATE64_COUNT;
    kern_return_t kr = thread_get_state(th, ARM_DEBUG_STATE64, (thread_state_t)&d, &c);
    if (kr) return kr;
    d.__bvr[0] = at; d.__bcr[0] = at ? 0x1e5 : 0;   // on, in user mode, whole instruction
    d.__mdscr_el1 = (d.__mdscr_el1 & ~1ull) | (step ? 1 : 0);
    return thread_set_state(th, ARM_DEBUG_STATE64, (thread_state_t)&d, ARM_DEBUG_STATE64_COUNT);
}

typedef struct { task_t task; thread_t thread; mach_port_t port; mach_vm_address_t hook; void *syms, *prepared; char name[64]; } OKFollow;

// The thread stopped at the function (0: loading, count, list of images). Returns whether that was for the frameworks.
static BOOL OKLoaded(OKFollow *f) {
    arm_thread_state64_t s; mach_msg_type_number_t c = ARM_THREAD_STATE64_COUNT; mach_vm_size_t got = 0;
    if (thread_get_state(f->thread, ARM_THREAD_STATE64, (thread_state_t)&s, &c) || s.__x[0] || !s.__x[1] || s.__x[1] > 10000) return NO;
    uint32_t n = (uint32_t)s.__x[1]; BOOL ours = n > 1;
    struct dyld_image_info *im = calloc(n, sizeof *im);
    NSUInteger moved = 0; int count = 0; uint64_t from = OKUptime();
    if (!mach_vm_read_overwrite(f->task, s.__x[2], n * sizeof *im, (mach_vm_address_t)im, &got)) for (uint32_t i = 0; i < n; i++) {
        char path[1024] = {0};
        mach_vm_address_t p = (mach_vm_address_t)im[i].imageFilePath, head = (mach_vm_address_t)im[i].imageLoadAddress;
        for (size_t k = 0; k < sizeof path - 1;) {   // up to the end of a page at a time
            size_t want = MIN(sizeof path - 1 - k, vm_page_size - ((p + k) & vm_page_mask));
            if (mach_vm_read_overwrite(f->task, p + k, want, (mach_vm_address_t)path + k, &got) || strnlen(path + k, want) < want) break;
            k += want;
        }
        uint32_t type = 0;
        if (!strstr(path, "/Bundle/Application/") || mach_vm_read_overwrite(f->task, head + offsetof(struct mach_header_64, filetype), 4, (mach_vm_address_t)&type, &got) || type == MH_EXECUTE) continue;
        NSString *err = OKFixImage(f->task, head, @(path) ?: @"", (__bridge OKNames *)f->syms, (__bridge NSData *)f->prepared, &moved, NULL);
        if (err) gExt.log([NSString stringWithFormat:@"newer-iOS app %s: %s: %@", f->name, strrchr(path, '/') + 1, err]);
        count++; ours = YES;
    }
    free(im);
    if (count) gExt.log([NSString stringWithFormat:@"newer-iOS app %s: %d frameworks, %lu iOS features added in %llu ms", f->name, count, (unsigned long)moved, (OKUptime() - from) / NSEC_PER_MSEC]);
    return ours;
}

static void *OKFollowThread(void *arg) {
    OKFollow *f = arg;
    pthread_setname_np("frameworks");
    BOOL done = NO, step = NO;
    while (!done) @autoreleasepool {
        struct { mach_msg_header_t h; mach_msg_body_t b; mach_msg_port_descriptor_t thread, task; NDR_record_t n; exception_type_t type; mach_msg_type_number_t c; uint32_t code[4]; char more[64]; } m = {0};   // two 64-bit codes, at a multiple of 4
        // No time limit: iOS starts apps ahead of time and freezes them right here, until they're opened hours later.
        if (mach_msg(&m.h, MACH_RCV_MSG, 0, sizeof m, f->port, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL)) break;
        if (m.h.msgh_id == MACH_NOTIFY_DEAD_NAME) { mach_port_deallocate(mach_task_self(), f->task); break; }   // it ended; the message comes with a right of its own
        arm_thread_state64_t s; mach_msg_type_number_t c = ARM_THREAD_STATE64_COUNT;
        kern_return_t kr = thread_get_state(f->thread, ARM_THREAD_STATE64, (thread_state_t)&s, &c);
        for (int i = 0; kr && i < 20; i++) { usleep(500); c = ARM_THREAD_STATE64_COUNT; kr = thread_get_state(f->thread, ARM_THREAD_STATE64, (thread_state_t)&s, &c); }
        BOOL mine = m.type == EXC_BREAKPOINT && !kr;
        uint64_t pc = kr ? 0 : (uint64_t)arm_thread_state64_get_pc(s);
        // A step is sometimes reported twice, the second time wherever the thread is by then. Those are ours as well:
        // steps and hardware breakpoints come without an address, a brk in the program with its own.
        BOOL debug = m.c == 2 && !m.code[2] && !m.code[3];
        if (mine && pc != f->hook && (step || debug)) { step = NO; OKBreak(f->thread, f->hook, NO); }
        else if (mine && pc == f->hook) {
            if ((done = OKLoaded(f))) OKBreak(f->thread, 0, NO);
            else { step = YES; OKBreak(f->thread, 0, YES); }   // that was the program itself: step over, stop again next time
        } else {   // a crash
            mine = NO;
            gExt.log([NSString stringWithFormat:@"newer-iOS app %s: stopped at 0x%llx, not at 0x%llx (type %d, 0x%x%08x, %d)", f->name, pc, f->hook, m.type, m.code[3], m.code[2], kr]);
        }
        struct { mach_msg_header_t h; NDR_record_t n; kern_return_t r; } a = { .n = m.n, .r = mine ? KERN_SUCCESS : KERN_FAILURE };
        a.h.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(m.h.msgh_bits), 0); a.h.msgh_size = sizeof a; a.h.msgh_remote_port = m.h.msgh_remote_port; a.h.msgh_id = m.h.msgh_id + 100;
        if (done) thread_set_exception_ports(f->thread, EXC_MASK_BREAKPOINT, MACH_PORT_NULL, EXCEPTION_DEFAULT, THREAD_STATE_NONE);
        kr = mach_msg(&a.h, MACH_SEND_MSG, sizeof a, 0, MACH_PORT_NULL, 0, MACH_PORT_NULL);
        if (kr) { gExt.log([NSString stringWithFormat:@"newer-iOS app %s: no answer possible (0x%x)", f->name, kr]); mach_msg_destroy(&a.h); }
        mach_port_deallocate(mach_task_self(), m.thread.name); mach_port_deallocate(mach_task_self(), m.task.name);
    }
    if (!done) {
        OKBreak(f->thread, 0, NO);
        thread_set_exception_ports(f->thread, EXC_MASK_BREAKPOINT, MACH_PORT_NULL, EXCEPTION_DEFAULT, THREAD_STATE_NONE);
    }
    mach_port_mod_refs(mach_task_self(), f->port, MACH_PORT_RIGHT_RECEIVE, -1);
    mach_port_deallocate(mach_task_self(), f->thread); mach_port_deallocate(mach_task_self(), f->task);
    CFRelease(f->syms); if (f->prepared) CFRelease(f->prepared); free(f);
    return NULL;
}

static NSString *OKFixFrameworks(task_t task, const char *name, OKNames *syms, NSData *prepared) {
    mach_vm_address_t hook = OKDebuggerHook(task);
    if (!hook) return @"runs another dyld";
    thread_act_array_t all = NULL; mach_msg_type_number_t n = 0;
    kern_return_t kr = task_threads(task, &all, &n);
    if (kr || !n) return [NSString stringWithFormat:@"no threads (%d)", kr];
    OKFollow *f = calloc(1, sizeof *f);
    f->task = task; f->thread = all[0]; f->hook = hook; f->syms = (void *)CFBridgingRetain(syms); f->prepared = prepared ? (void *)CFBridgingRetain(prepared) : NULL; strlcpy(f->name, name, sizeof f->name);
    for (mach_msg_type_number_t i = 1; i < n; i++) mach_port_deallocate(mach_task_self(), all[i]);
    vm_deallocate(mach_task_self(), (vm_address_t)all, n * sizeof *all);
    mach_port_mod_refs(mach_task_self(), task, MACH_PORT_RIGHT_SEND, 1);
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &f->port);
    mach_port_insert_right(mach_task_self(), f->port, f->port, MACH_MSG_TYPE_MAKE_SEND);
    mach_port_t before = MACH_PORT_NULL;
    kr = mach_port_request_notification(mach_task_self(), f->task, MACH_NOTIFY_DEAD_NAME, 1, f->port, MACH_MSG_TYPE_MAKE_SEND_ONCE, &before);
    if (before) mach_port_deallocate(mach_task_self(), before);
    if (!kr) kr = thread_set_exception_ports(f->thread, EXC_MASK_BREAKPOINT, f->port, (exception_behavior_t)(EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES), THREAD_STATE_NONE);
    mach_port_deallocate(mach_task_self(), f->port);
    if (!kr) kr = OKBreak(f->thread, hook, NO);
    pthread_t th; pthread_attr_t a; pthread_attr_init(&a); pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INTERACTIVE, 0);
    if (!kr && !(kr = pthread_create(&th, &a, OKFollowThread, f))) { pthread_detach(th); return nil; }
    OKBreak(f->thread, 0, NO);
    mach_port_mod_refs(mach_task_self(), f->port, MACH_PORT_RIGHT_RECEIVE, -1);
    mach_port_deallocate(mach_task_self(), f->thread); mach_port_deallocate(mach_task_self(), task);
    CFRelease(f->syms); if (f->prepared) CFRelease(f->prepared); free(f);
    return [NSString stringWithFormat:@"can't stop at its frameworks (%d)", kr];
}

// A starting app can be seen twice, as SpringBoard's and as launchd's. Two of us following it would end it.
static BOOL OKClaimed(pid_t pid, BOOL claim) {
    static struct { pid_t pid; uint64_t at; } seen[64]; static int next; static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    uint64_t now = OKUptime(); BOOL mine = YES;
    os_unfair_lock_lock(&lock);
    for (int i = 0; i < 64; i++) if (seen[i].pid == pid && now - seen[i].at < 60 * NSEC_PER_SEC) mine = NO;
    if (mine && claim) { seen[next].pid = pid; seen[next].at = now; next = (next + 1) % 64; }
    os_unfair_lock_unlock(&lock);
    return !mine;
}
static BOOL OKClaim(pid_t pid) { return !OKClaimed(pid, YES); }

// Have `okctl compat prepare` see to the apps nothing is prepared for, once things are quiet.
static void OKPrepareSoon(int seconds) {
    static _Atomic BOOL waiting; if (atomic_exchange(&waiting, YES)) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        waiting = NO;
        char *args[] = { "/var/jb/usr/libexec/okctl", "compat", "prepare", NULL }; pid_t pid; int st;
        if (!posix_spawn(&pid, args[0], NULL, NULL, args, environ)) waitpid(pid, &st, 0);
    });
}

// Redirect the suspended process's missing imports. Returns nil, or why it couldn't.
static NSString *OKCompatPrepare(pid_t pid, const char *path, OKNames *syms, NSUInteger *moved) {
    mach_port_t task = MACH_PORT_NULL;
    kern_return_t kr = task_for_pid(mach_task_self(), pid, &task);
    if (kr) return [NSString stringWithFormat:@"no access to the process (%d)", kr];
    mach_vm_address_t base = 0;
    struct mach_header_64 h = {0};
    for (mach_vm_address_t a = 0;;) {
        mach_vm_size_t sz = 0, got = 0; vm_region_basic_info_data_64_t info; mach_port_t obj;
        mach_msg_type_number_t c = VM_REGION_BASIC_INFO_COUNT_64;
        if (mach_vm_region(task, &a, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &c, &obj)) break;
        if (!mach_vm_read_overwrite(task, a, sizeof h, (mach_vm_address_t)&h, &got) && h.magic == MH_MAGIC_64 && h.filetype == MH_EXECUTE) { base = a; break; }
        a += sz;
    }
    BOOL embeds = NO; NSData *prepared = OKPrepared(@(path) ?: @"", syms); if (!prepared) OKPrepareSoon(10);
    NSString *err = base ? OKFixImage(task, base, @(path) ?: @"", syms, prepared, moved, &embeds) : @"no main executable";
    if (!err && embeds) err = OKFixFrameworks(task, strrchr(path, '/') ? strrchr(path, '/') + 1 : path, syms, prepared);
    mach_port_deallocate(mach_task_self(), task);
    return err;
}

// Newer-iOS apps that are stopped before their first instruction.
static NSArray<NSNumber *> *OKWaitingApps(void) {
    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t len = 0;
    if (sysctl(mib, 3, NULL, &len, NULL, 0)) return @[];
    len += 32 * sizeof(struct kinfo_proc);
    struct kinfo_proc *p = malloc(len);
    NSMutableArray *out = [NSMutableArray array];
    if (sysctl(mib, 3, p, &len, NULL, 0) == 0) {
        for (size_t i = 0; i < len / sizeof *p; i++) {
            if (p[i].kp_proc.p_stat != SSTOP) continue;
            char path[4096] = {0};
            if (proc_pidpath(p[i].kp_proc.p_pid, path, sizeof path) > 0 && OKNewerAppMinimum(@(path))) [out addObject:@(p[i].kp_proc.p_pid)];
        }
    }
    free(p);
    return out;
}

static void OKCompatLaunch(int rounds, void (^log)(NSString *)) {
    OKNames *syms = OKCompatSymbols();
    // The process appears just after the notification. Keep looking briefly after the last one:
    // several can start at once (widgets) and their notifications merge.
    for (int tries = 0, found = 0; tries < (found ? found + 25 : rounds); tries++) {
        NSArray *waiting = OKWaitingApps();
        for (NSNumber *n in waiting) {
            pid_t pid = n.intValue;
            char path[4096] = {0};
            proc_pidpath(pid, path, sizeof path);
            NSUInteger moved = 0;
            BOOL mine = OKClaim(pid);
            NSString *err = !mine ? nil : syms ? OKCompatPrepare(pid, path, syms, &moved) : @"compatibility library missing";
            kill(pid, SIGCONT);   // always: at worst it stops at launch as it would without us
            if (mine) log([NSString stringWithFormat:@"newer-iOS app %s: %@", strrchr(path, '/') ? strrchr(path, '/') + 1 : path,
                 err ?: [NSString stringWithFormat:@"started, %lu iOS features added", (unsigned long)moved]]);
        }
        if (waiting.count) found = tries + 1;
        usleep(20000);
    }
}

// iOS starts widgets over and over: log one only when its outcome changes.
static void OKLogExtension(const char *path, NSString *what, void (^log)(NSString *)) {
    static NSMutableDictionary *last;   // only used on the extension thread
    if (!last) last = [NSMutableDictionary dictionary];
    NSString *name = @(path).lastPathComponent;
    if ([last[name] isEqual:what]) return;
    last[name] = what;
    log([NSString stringWithFormat:@"newer-iOS extension %@: %@", name, what]);
}

// iOS ends an extension that uses more memory than its kind may: 30 MB for widgets. What we add, and the
// newer frameworks an app brings along, count too. ChatGPT's needs 58 MB for its first second and 36 MB after
// that: it was ended each time it started, and started again. So the ones we add to may use this much.
#define OK_EXTENSION_MB 80
int memorystatus_control(uint32_t cmd, int32_t pid, uint32_t flags, void *buf, size_t size);

// NO once the process is gone.
static BOOL OKRaiseLimit(pid_t pid, NSString *path) {
    char now[4096] = {0};
    struct { int32_t active; uint32_t activeFatal; int32_t inactive; uint32_t inactiveFatal; } l = {0};
    if (proc_pidpath(pid, now, sizeof now) <= 0 || strcmp(now, path.fileSystemRepresentation)) return NO;
    if (memorystatus_control(8 /* GET_MEMLIMIT_PROPERTIES */, pid, 0, &l, sizeof l)) return YES;
    if (l.active <= 0 || l.active >= OK_EXTENSION_MB) return YES;   // none, or a kind that may use more anyway
    l.active = OK_EXTENSION_MB;
    if (l.inactive > 0 && l.inactive < OK_EXTENSION_MB) l.inactive = OK_EXTENSION_MB;
    memorystatus_control(7 /* SET_MEMLIMIT_PROPERTIES */, pid, 0, &l, sizeof l);
    return YES;
}

static void OKRaiseLimitSoon(pid_t pid, NSString *path, const int *after, size_t n) {   // ms
    for (size_t i = 0; i < n; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, after[i] * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ OKRaiseLimit(pid, path); });
}

@interface RBSProcessIdentifier : NSObject
+ (instancetype)identifierWithPid:(int)pid;
@end
@interface RBSProcessPredicate : NSObject
+ (instancetype)predicateMatchingIdentifier:(id)identifier;
@end
@interface RBSProcessStateDescriptor : NSObject
+ (instancetype)descriptor;
- (void)setValues:(unsigned long long)values;
@end
@interface RBSProcessMonitor : NSObject
+ (instancetype)monitorWithConfiguration:(void (^)(RBSProcessMonitor *config))block;
- (void)setPredicates:(NSArray *)predicates;
- (void)setStateDescriptor:(id)descriptor;
- (void)setUpdateHandler:(void (^)(id monitor, id handle, id update))handler;
- (void)invalidate;
@end

// runningboardd puts its own limit back each time an extension's state changes: when it has started, when it is put
// to sleep after drawing (ChatGPT's then holds 36 MB) and when it wakes. It says so within a few milliseconds.
// One that is growing in just those milliseconds is still ended (1 start in 10 for ChatGPT's), and iOS starts it
// again. Only a hook in runningboardd could prevent that, and the whole system hangs on that process.
static void OKMoreMemory(pid_t pid, NSString *path) {
    static const int start[] = { 0, 50, 200, 600, 2000 }, change[] = { 20, 150 };
    static NSMutableDictionary<NSNumber *, RBSProcessMonitor *> *monitors;
    static Class M, I, P, D;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        monitors = [NSMutableDictionary dictionary];
        queue = dispatch_queue_create("com.okasi.okasikit.limits", DISPATCH_QUEUE_SERIAL);
        dlopen("/System/Library/PrivateFrameworks/RunningBoardServices.framework/RunningBoardServices", RTLD_LAZY);
        M = NSClassFromString(@"RBSProcessMonitor"); I = NSClassFromString(@"RBSProcessIdentifier");
        P = NSClassFromString(@"RBSProcessPredicate"); D = NSClassFromString(@"RBSProcessStateDescriptor");
        if (![M respondsToSelector:@selector(monitorWithConfiguration:)] || ![M instancesRespondToSelector:@selector(invalidate)]
            || ![I respondsToSelector:@selector(identifierWithPid:)] || ![P respondsToSelector:@selector(predicateMatchingIdentifier:)]
            || ![D respondsToSelector:@selector(descriptor)] || ![D instancesRespondToSelector:@selector(setValues:)]) M = Nil;
    });
    OKRaiseLimitSoon(pid, path, start, sizeof start / sizeof *start);
    if (!M) return;
    dispatch_async(queue, ^{ @autoreleasepool {
        for (NSNumber *old in monitors.allKeys)
            if (old.intValue == pid || (kill(old.intValue, 0) && errno == ESRCH)) { [monitors[old] invalidate]; [monitors removeObjectForKey:old]; }
        @try {
            monitors[@(pid)] = [M monitorWithConfiguration:^(RBSProcessMonitor *c) {
                RBSProcessStateDescriptor *d = [D descriptor];
                [d setValues:~0ull];
                [c setPredicates:@[ [P predicateMatchingIdentifier:[I identifierWithPid:pid]] ]];
                [c setStateDescriptor:d];
                [c setUpdateHandler:^(id monitor, id handle, id update) {
                    if (OKRaiseLimit(pid, path)) { OKRaiseLimitSoon(pid, path, change, sizeof change / sizeof *change); return; }
                    dispatch_async(queue, ^{ if (monitors[@(pid)] == monitor) { [monitors[@(pid)] invalidate]; [monitors removeObjectForKey:@(pid)]; } });
                }];
            }];
        } @catch (NSException *e) { M = Nil; }
    } });
}

// Suspend a just-started extension and add what it's missing. Too late does no harm: dyld has
// then already stopped it, as it would without us, and iOS starts it again.
static void OKCatchExtension(pid_t pid, const char *path, OKNames *syms, void (^log)(NSString *)) {
    mach_port_t task = MACH_PORT_NULL;
    kern_return_t kr = task_for_pid(mach_task_self(), pid, &task);
    if (!kr) kr = task_suspend(task);   // first of all: every millisecond counts
    if (!kr) {
        if (OKNewerAppMinimum(@(path)) && OKClaim(pid)) {
            NSUInteger moved = 0;
            NSString *err = OKCompatPrepare(pid, path, syms, &moved);
            if (!err && strstr(path, ".appex/")) OKMoreMemory(pid, @(path));
            task_resume(task);
            OKLogExtension(path, err ?: [NSString stringWithFormat:@"started, %lu iOS features added", (unsigned long)moved], log);
        } else task_resume(task);
    } else OKLogExtension(path, @"was gone too soon", log);
    if (task) mach_port_deallocate(mach_task_self(), task);
}

// iOS stretches a daemon's short sleeps to many milliseconds, except on a real-time thread.
static void OKRealTime(void) {
    mach_timebase_info_data_t tb; mach_timebase_info(&tb);
    uint32_t us = (uint32_t)(1000ull * tb.denom / tb.numer);
    thread_time_constraint_policy_data_t p = { .period = 500 * us, .computation = 150 * us, .constraint = 500 * us, .preemptible = TRUE };
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&p, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
}

// SpringBoard starts apps stopped, and OKCompatLaunch sees to those.
static BOOL OKStopped(pid_t pid) {
    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc p = {0}; size_t n = sizeof p;
    return sysctl(mib, 4, &p, &n, NULL, 0) == 0 && n == sizeof p && p.kp_proc.p_stat == SSTOP;
}

// Signalled when launchd starts a process, and by OKWakeExtensions.
static int OKLaunches(void) {
    static int q = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        struct kevent e[2];
        EV_SET(&e[0], 1, EVFILT_PROC, EV_ADD | EV_CLEAR, NOTE_FORK, 0, NULL);
        EV_SET(&e[1], 1, EVFILT_USER, EV_ADD | EV_CLEAR, 0, 0, NULL);
        q = kqueue();
        if (q >= 0 && kevent(q, e, 2, NULL, 0, NULL)) { close(q); q = -1; }
    });
    return q;
}

static void OKWakeExtensions(void) {
    struct kevent e;
    EV_SET(&e, 1, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
    kevent(OKLaunches(), &e, 1, NULL, 0, NULL);
}

// Watch launchd's new processes until 1.5 s after the last announcement.
static void OKCatchExtensions(int announced, int watching, OKNames *syms, void (^log)(NSString *)) {
    pid_t pids[2048];
    NSMutableIndexSet *known = nil;
    int again = 0, q = OKLaunches();
    // Announcements made during a watch wake us once more after it, with nothing left to do.
    if (notify_check(announced, &again) == NOTIFY_STATUS_OK && !again) return;
    mach_timebase_info_data_t tb; mach_timebase_info(&tb);
    uint64_t now = OKUptime(), until = now + 1500 * NSEC_PER_MSEC, busy = 0;
    for (; now < until; now = OKUptime()) {
        int n = proc_listpids(OK_PROC_PPID_ONLY, 1, pids, sizeof pids) / (int)sizeof(pid_t);
        if (!known) {
            known = [NSMutableIndexSet indexSet];
            for (int i = 0; i < n; i++) [known addIndex:(NSUInteger)pids[i]];
            notify_set_state(watching, until);
        }
        BOOL starting = NO;
        for (int i = 0; i < n; i++) {
            if ([known containsIndex:(NSUInteger)pids[i]]) continue;
            char path[4096] = {0};
            // Until its exec is done, a new process has no path or still launchd's.
            if (proc_pidpath(pids[i], path, sizeof path) <= 0 || !strcmp(path, "/sbin/launchd")) { starting = YES; continue; }
            [known addIndex:(NSUInteger)pids[i]];
            if (!strstr(path, "/Bundle/Application/")) continue;
            // Not one that's being followed already: suspending it in the middle of a step ends it.
            if (strstr(path, ".appex/") || (!OKStopped(pids[i]) && !OKClaimed(pids[i], NO))) OKCatchExtension(pids[i], path, syms, log);
        }
        if (notify_check(announced, &again) == NOTIFY_STATUS_OK && again) notify_set_state(watching, until = OKUptime() + 1500 * NSEC_PER_MSEC);
        // Looking all the time costs thousands of wakeups a second: only do it while a process is starting.
        now = OKUptime();
        if (q >= 0 && !starting && now >= busy && now < until) {
            struct timespec left = { .tv_sec = (until - now) / NSEC_PER_SEC, .tv_nsec = (until - now) % NSEC_PER_SEC };
            struct kevent e;
            if (kevent(q, NULL, 0, &e, 1, &left) > 0 && e.filter == EVFILT_PROC) busy = OKUptime() + 3 * NSEC_PER_MSEC;
        } else mach_wait_until(mach_absolute_time() + 150000ull * tb.denom / tb.numer);
    }
    notify_set_state(watching, 0);
}

static void *OKExtensionThread(void *unused) {
    pthread_setname_np("extensions");
    OKRealTime();
    OKNames *syms = nil;
    for (;;) @autoreleasepool {
        dispatch_semaphore_wait(gExt.wake, DISPATCH_TIME_FOREVER);
        if (syms || (syms = OKCompatSymbols())) OKCatchExtensions(gExt.announced, gExt.watching, syms, gExt.log);
    }
    return NULL;
}

// Apps that iOS started ahead of time and froze while they loaded. The service before this one may still have been waiting
// for them, and an update has replaced the library they were given: opened now, they'd crash. None of their own code has
// run yet, so end them and let iOS start them again.
static void OKEndFrozen(void (^log)(NSString *)) {
    pid_t pids[2048];
    int n = proc_listpids(OK_PROC_PPID_ONLY, 1, pids, sizeof pids) / (int)sizeof(pid_t);
    for (int i = 0; i < n; i++) @autoreleasepool {
        char path[4096] = {0}; task_t task = MACH_PORT_NULL; mach_vm_address_t at = 0; mach_vm_size_t got = 0; struct dyld_all_image_infos info = {0};
        if (proc_pidpath(pids[i], path, sizeof path) <= 0 || !strstr(path, "/Bundle/Application/") || !OKNewerAppMinimum(@(path)) || task_for_pid(mach_task_self(), pids[i], &task)) continue;
        // libSystem comes before everything of the app's.
        if (OKDyldInfo(task, &at), at && !mach_vm_read_overwrite(task, at, offsetof(struct dyld_all_image_infos, dyldImageLoadAddress), (mach_vm_address_t)&info, &got) && !info.libSystemInitialized) {
            log([NSString stringWithFormat:@"newer-iOS app %s: was waiting to be opened (%u), ended", strrchr(path, '/') + 1, info.infoArrayCount]);
            kill(pids[i], SIGKILL);
        }
        mach_port_deallocate(mach_task_self(), task);
    }
}

void OKCompatWatch(void (^log)(NSString *)) {
    static int ready, token, ext;
    if (!OKCompatSupported()) return;
    OKEndFrozen(log);
    // Its own queue: an app is waiting on screen, so it can't queue behind settings work.
    dispatch_queue_t q = dispatch_queue_create("com.okasi.okctl.compat", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    notify_register_dispatch(OK_NOTIFY_COMPAT, &token, q, ^(int t) { @autoreleasepool { OKCompatLaunch(100, log); } });
    gExt.wake = dispatch_semaphore_create(0);
    gExt.log = log;
    notify_register_check(OK_NOTIFY_COMPAT_EXT, &gExt.announced);
    notify_register_check(OK_NOTIFY_COMPAT_WATCH, &gExt.watching);
    notify_set_state(gExt.watching, 0);
    pthread_t th;
    if (pthread_create(&th, NULL, OKExtensionThread, NULL) == 0) {
        pthread_detach(th);
        // And one for this: the queue above is taken for half a second after an app starts, just when many start their extensions.
        dispatch_queue_t x = dispatch_queue_create("com.okasi.okctl.extensions", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        notify_register_dispatch(OK_NOTIFY_COMPAT_EXT, &ext, x, ^(int t) { dispatch_semaphore_signal(gExt.wake); OKWakeExtensions(); });
    }
    notify_register_check(OK_NOTIFY_COMPAT_READY, &ready);
    notify_set_state(ready, (uint64_t)getpid());
    notify_post(OK_NOTIFY_COMPAT_READY);
    OKPrepareSoon(60);
}

#pragma mark - okctl compat

static NSString *OKDemangle(NSString *s) {
    static char *(*demangle)(const char *, size_t, char *, size_t *, uint32_t);
    if (!demangle) demangle = dlsym(RTLD_DEFAULT, "swift_demangle");
    if (!demangle || ![s hasPrefix:@"_$s"]) return s;
    char *d = demangle(s.UTF8String + 1, s.length - 1, NULL, NULL, 0);
    NSString *r = d ? @(d) : s;
    free(d);
    return r;
}

// What one program or framework needs from iOS that this one lacks. NO if it can't be read.
static BOOL OKMissing(NSString *exe, OKNames *syms, NSMutableSet *added, NSMutableSet *missing) {
    NSData *d = [NSData dataWithContentsOfFile:exe options:NSDataReadingMappedAlways error:nil];
    const uint8_t *m = d.bytes; const struct mach_header_64 *h = (const void *)m;
    OKTables t; NSMutableArray<NSString *> *libs = [NSMutableArray array];
    if (d.length < sizeof *h || h->magic != MH_MAGIC_64 || sizeof *h + h->sizeofcmds > d.length || !OKParseCommands(m + sizeof *h, h->sizeofcmds, h->ncmds, &t, libs)) return NO;
    static NSMutableDictionary *handles;
    if (!handles) handles = [NSMutableDictionary dictionary];
    BOOL ok = YES;
    for (int i = 0; i < 3; i++) {
        if (!t.size[i] || (uint64_t)t.off[i] + t.size[i] > d.length) continue;
        uint8_t *b = malloc(t.size[i]); memcpy(b, m + t.off[i], t.size[i]);
        OKImport f = ^int(int ord, const char *n, BOOL optional) {
            if (optional || n[0] != '_' || !OKSystemImport(libs, ord, n, exe)) return 0;
            if (!strcmp(n, "__objc_empty_vtable")) return 0;   // an unused slot in old classes, empty on every iOS
            NSString *lib = libs[ord - 1];
            if (!handles[lib]) handles[lib] = @((uintptr_t)dlopen(lib.UTF8String, RTLD_LAZY));
            void *hd = (void *)[handles[lib] unsignedLongValue];
            if ((hd && dlsym(hd, n + 1)) || dlsym(RTLD_DEFAULT, n + 1)) return 0;
            [(OKHasName(syms, n) ? added : missing) addObject:@(n)];
            return 0;
        };
        ok &= i == 2 ? OKRewriteChained(b, t.size[i], f) : OKRewriteOpcodes(b, t.size[i], f);
        free(b);
    }
    return ok;
}

// The programs in an app's Frameworks folder.
static NSArray<NSString *> *OKFrameworks(NSString *app) {
    NSMutableArray *out = [NSMutableArray array];
    NSString *dir = [app stringByAppendingPathComponent:@"Frameworks"];
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *p = [dir stringByAppendingPathComponent:f];
        if ([f hasSuffix:@".dylib"]) [out addObject:p];
        else if ([f hasSuffix:@".framework"]) [out addObject:[p stringByAppendingPathComponent:[NSDictionary dictionaryWithContentsOfFile:[p stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleExecutable"] ?: f.stringByDeletingPathExtension]];
    }
    return out;
}

// One app or extension bundle. NO if this iOS is new enough for it.
static BOOL OKCompatReport(NSString *app, NSString *indent, OKNames *syms, int verbose) {
    NSString *name = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleExecutable"];
    NSString *exe = [app stringByAppendingPathComponent:name ?: @"?"];
    NSString *min = OKNewerAppMinimum(exe);
    if (!min) return NO;
    NSMutableSet *added = [NSMutableSet set], *missing = [NSMutableSet set];
    if (!OKMissing(exe, syms, added, missing)) { printf("%s%s (iOS %s): can't read it\n", indent.UTF8String, name.UTF8String, min.UTF8String); return YES; }
    for (NSString *f in OKFrameworks(app)) @autoreleasepool { OKMissing(f, syms, added, missing); }
    printf("%s%s (needs iOS %s): %s; %lu missing features added by OkasiKit, %lu not available\n", indent.UTF8String, name.UTF8String, min.UTF8String,
           missing.count ? "may not run" : "should run", (unsigned long)added.count, (unsigned long)missing.count);
    if (verbose) for (NSString *s in [missing.allObjects sortedArrayUsingSelector:@selector(compare:)]) printf("    %s\n", verbose > 1 ? s.UTF8String : OKDemangle(s).UTF8String);
    return YES;
}

int OKCompatCLI(int verbose) {
    if (!OKCompatSupported()) { printf("only needed and supported on iOS 16\n"); return 0; }
    OKNames *syms = OKCompatSymbols();
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = @"/var/containers/Bundle/Application";
    // What the app will have loaded next to its own libraries (see OKCompatPrepare).
    for (NSString *l in [@[ @"Core", @"UIKit", @"Network", @"Foundation" ] arrayByAddingObjectsFromArray:OK_MOVED_LIBS]) dlopen([NSString stringWithFormat:@"/usr/lib/swift/libswift%@.dylib", l].UTF8String, RTLD_LAZY | RTLD_GLOBAL);
    int found = 0;
    for (NSString *u in [fm contentsOfDirectoryAtPath:root error:nil]) for (NSString *a in [fm contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:u] error:nil]) @autoreleasepool {
        if (![a hasSuffix:@".app"]) continue;
        NSString *app = [[root stringByAppendingPathComponent:u] stringByAppendingPathComponent:a];
        found += OKCompatReport(app, @"", syms, verbose);
        for (NSString *dir in @[ @"PlugIns", @"Extensions" ]) for (NSString *x in [fm contentsOfDirectoryAtPath:[app stringByAppendingPathComponent:dir] error:nil])
            if ([x hasSuffix:@".appex"]) found += OKCompatReport([[app stringByAppendingPathComponent:dir] stringByAppendingPathComponent:x], @"  ", syms, verbose);
    }
    if (!found) printf("no installed app needs a newer iOS\n");
    return 0;
}

#pragma mark - okctl compat prepare

// The changes for one program, added to out. NO if it isn't one we can read.
static BOOL OKPrepareProgram(NSString *exe, OKNames *syms, OKSomewhere somewhere, NSMutableData *out) {
    NSData *d = [NSData dataWithContentsOfFile:exe options:NSDataReadingMappedAlways error:nil];
    const uint8_t *m = d.bytes; const struct mach_header_64 *h = (const void *)m;
    OKTables t; NSMutableArray<NSString *> *libs = [NSMutableArray array];
    if (d.length < sizeof *h || h->magic != MH_MAGIC_64 || sizeof *h + (uint64_t)h->sizeofcmds > d.length || !OKParseCommands(m + sizeof *h, h->sizeofcmds, h->ncmds, &t, libs)) return NO;
    OKPreparedProgram p = { OKLongHash(m + sizeof *h, h->sizeofcmds), 0, 0 };
    OKAsked *asked = OKAskedLibs(libs, exe); int count = (int)libs.count; BOOL ok = YES;
    NSMutableData *changes = [NSMutableData data]; NSUInteger features = 0, *k = &features;
    for (int i = 0; i < 3 && ok; i++) {
        uint32_t n = t.size[i]; if (!n) continue;
        if (n > OK_MAX_TABLE || (uint64_t)t.off[i] + n > d.length) { ok = NO; break; }
        uint8_t *b = malloc(n); memcpy(b, m + t.off[i], n);
        OKImport f = ^int(int ord, const char *name, BOOL optional) { return OKDecide(asked, count, syms, ord, name, k, somewhere); };
        ok = i == 2 ? OKRewriteChained(b, n, f) : OKRewriteOpcodes(b, n, f);
        if (ok && n % 4 && memcmp(b + n / 4 * 4, m + t.off[i] + n / 4 * 4, n % 4)) ok = NO;   // never seen: those end in zeros
        for (uint32_t w = 0; ok && w < n / 4; w++) {
            uint32_t was, is; memcpy(&was, m + t.off[i] + w * 4, 4); memcpy(&is, b + w * 4, 4);
            if (was != is) { OKChange c = { (uint32_t)i, w, is }; [changes appendBytes:&c length:sizeof c]; }
        }
        free(b);
    }
    free(asked); if (!ok) return NO;
    p.count = (uint32_t)(changes.length / sizeof(OKChange)); p.features = (uint32_t)features;
    [out appendBytes:&p length:sizeof p]; [out appendData:changes]; return YES;
}

int OKCompatPrepareCLI(void) {
    if (!OKCompatSupported()) return 0;
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    OKNames *syms = OKCompatSymbols(); if (!syms) return 1;
    NSFileManager *fm = NSFileManager.defaultManager; NSString *root = @"/var/containers/Bundle/Application";
    if (mkdir(OK_PREPARED_DIR.UTF8String, 0755) && errno != EEXIST) { [fm createDirectoryAtPath:OK_PREPARED_DIR withIntermediateDirectories:YES attributes:nil error:nil]; }
    NSArray *ids = [fm contentsOfDirectoryAtPath:root error:nil]; if (!ids.count) return 1;
    for (NSString *old in [fm contentsOfDirectoryAtPath:OK_PREPARED_DIR error:nil]) if (![ids containsObject:old]) [fm removeItemAtPath:[OK_PREPARED_DIR stringByAppendingPathComponent:old] error:nil];   // updated or removed apps
    NSMutableArray<OKSystemExports *> *system = nil;
    OKPreparedHead head = OKPreparedNow(syms);
    for (NSString *id in ids) for (NSString *a in [fm contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:id] error:nil]) @autoreleasepool {
        if (![a hasSuffix:@".app"]) continue;
        NSString *app = [[root stringByAppendingPathComponent:id] stringByAppendingPathComponent:a];
        NSMutableArray *exes = [NSMutableArray array]; BOOL newer = NO;
        NSMutableArray *bundles = [NSMutableArray arrayWithObject:app];
        for (NSString *dir in @[ @"PlugIns", @"Extensions" ]) for (NSString *x in [fm contentsOfDirectoryAtPath:[app stringByAppendingPathComponent:dir] error:nil])
            if ([x hasSuffix:@".appex"]) [bundles addObject:[[app stringByAppendingPathComponent:dir] stringByAppendingPathComponent:x]];
        for (NSString *b in bundles) {
            NSString *n = [NSDictionary dictionaryWithContentsOfFile:[b stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleExecutable"]; if (![n isKindOfClass:NSString.class]) continue;
            n = [b stringByAppendingPathComponent:n]; if (OKNewerAppMinimum(n)) { newer = YES; [exes addObject:n]; }
        }
        if (!newer || OKPrepared(exes[0], syms)) continue;
        for (NSString *b in bundles) [exes addObjectsFromArray:OKFrameworks(b)];
        if (!system) {   // every library iOS has
            uint8_t uuid[16]; _dyld_get_shared_cache_uuid(uuid); NSMutableArray *paths = [NSMutableArray array]; system = [NSMutableArray array];
            dyld_shared_cache_iterate_text(uuid, ^(const OKCachedLib *l) { [paths addObject:@(l->path) ?: @""]; });
            for (NSString *p in paths) { OKSystemExports *x = OKExportsOf(p.UTF8String, 0); if (x && (x->size || x->also.count)) [system addObject:x]; }
        }
        // And what the app brings itself.
        NSMutableArray<OKSystemExports *> *own = [NSMutableArray array]; NSMutableArray *open = [NSMutableArray array];
        for (NSString *e in exes) {
            NSData *d = [NSData dataWithContentsOfFile:e options:NSDataReadingMappedAlways error:nil]; const struct mach_header_64 *h = d.bytes; if (d.length < sizeof *h || h->magic != MH_MAGIC_64 || sizeof *h + (uint64_t)h->sizeofcmds > d.length) continue;
            const uint8_t *q = (const void *)(h + 1);
            for (uint32_t i = 0; i < h->ncmds && ((const struct load_command *)q)->cmdsize; q += ((const struct load_command *)q)->cmdsize, i++) {
                const struct load_command *l = (const void *)q; uint32_t off = 0, size = 0;
                if (l->cmd == LC_DYLD_EXPORTS_TRIE) { off = ((const struct linkedit_data_command *)q)->dataoff; size = ((const struct linkedit_data_command *)q)->datasize; }
                else if (l->cmd == LC_DYLD_INFO_ONLY || l->cmd == LC_DYLD_INFO) { off = ((const struct dyld_info_command *)q)->export_off; size = ((const struct dyld_info_command *)q)->export_size; }
                if (!size || (uint64_t)off + size > d.length) continue;
                OKSystemExports *x = [OKSystemExports new]; x->trie = (const uint8_t *)h + off; x->size = size; [own addObject:x]; [open addObject:d];
            }
        }
        NSMutableDictionary *asked = [NSMutableDictionary dictionary];
        OKSomewhere somewhere = ^BOOL(const char *name) {
            NSString *s = @(name); NSNumber *had = s ? asked[s] : nil; if (had) return had.boolValue;
            BOOL yes = NO;
            for (OKSystemExports *x in own) if ((yes = OKExports(x, name, 0))) break;
            if (!yes) for (OKSystemExports *x in system) if ((yes = OKExports(x, name, 0))) break;
            if (s) asked[s] = @(yes); return yes;
        };
        NSMutableData *out = [NSMutableData dataWithBytes:&head length:sizeof head]; int bad = 0;
        for (NSString *e in exes) @autoreleasepool { if (!OKPrepareProgram(e, syms, somewhere, out)) { bad++; printf("  can't read %s\n", e.lastPathComponent.UTF8String); } }
        [out writeToFile:OKPreparedPath(exes[0]) atomically:YES];
        printf("%s: %lu programs, %lu KB\n", a.UTF8String, (unsigned long)exes.count - bad, (unsigned long)out.length / 1024);
    }
    return 0;
}
