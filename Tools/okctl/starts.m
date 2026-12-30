// Faster App Starts (Shared/OKStarts.h). For its first few starts okctl notes which pieces of iOS's shared cache and
// of the app's own files were read; from then on it asks for all of them the moment the app starts.
//
// iOS's shared cache is mapped here too, so a piece is fetched by touching it, from several threads, because the
// storage answers many questions at once much faster than one after another. Files only get a read hint (F_RDADVISE):
// touching a file that is being replaced would end okctl.
//
// Files are not looked up in the file cache, as App Store apps are encrypted and iOS drops the encrypted copy at once.
// The app's own memory tells which pages it has.

#import "starts.h"
#import "../../Shared/OKStarts.h"
#import "../../Shared/OKPrefs.h"
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/dyld_images.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <notify.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/mman.h>

kern_return_t mach_vm_region(vm_map_t, mach_vm_address_t *, mach_vm_size_t *, vm_region_flavor_t, vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t, mach_vm_size_t, mach_vm_address_t, mach_vm_size_t *);
kern_return_t mach_vm_page_range_query(vm_map_t, mach_vm_offset_t, mach_vm_size_t, mach_vm_address_t, mach_vm_size_t *);
const void *_dyld_get_shared_cache_range(size_t *length);
bool _dyld_get_shared_cache_uuid(uuid_t uuid);
int proc_listallpids(void *buffer, int size);
int proc_pidpath(int pid, void *buffer, uint32_t size);

#define SHIFT      14
#define PAGE       (1u << SHIFT)
// A start with everything still in memory teaches little, so one that read a lot from storage counts for more.
// Two of those are enough: each also adds what other processes happened to read meanwhile.
#define LEARN      16
#define LEARN_COLD 8
#define COLD_PAGES 500
#define LEARN_AFTER 3.0     // s
#define MAX_PAGES  12000    // 187 MB. An app that needs more pushes its own pages out again.
#define THREADS    12
#define MAGIC      0x31534B4Fu   // "OKS1"

typedef struct { uint32_t magic, learned, ranges, files; uuid_t cache; int64_t size, changed; } SHead;   // of the app's main program
typedef struct { uint32_t file, page, count; } SRange;   // file 0 is the shared cache, 1 the first path after the ranges

#pragma mark - iOS's shared cache

typedef struct { const char *at; uint32_t first, count; } SRegion;
static SRegion sRegions[256];
static int sRegionCount;
static uint32_t sCachePages;

static void SFindCache(void) {
    size_t size = 0;
    mach_vm_address_t base = (mach_vm_address_t)_dyld_get_shared_cache_range(&size), a = base;
    while (base && a < base + size && sRegionCount < 256) {
        mach_vm_size_t s; vm_region_basic_info_data_64_t i; mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t o;
        if (mach_vm_region(mach_task_self(), &a, &s, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&i, &n, &o) || a >= base + size) break;
        if (i.protection & VM_PROT_READ) {
            sRegions[sRegionCount++] = (SRegion){ (const char *)a, sCachePages, (uint32_t)(s >> SHIFT) };
            sCachePages += s >> SHIFT;
        }
        a += s;
    }
}

static uint8_t *SInMemory(void) {   // one byte per page of the shared cache, the low bit says it's in memory
    uint8_t *b = calloc(sCachePages, 1);
    for (int i = 0; b && i < sRegionCount; i++)
        if (mincore((void *)sRegions[i].at, (size_t)sRegions[i].count << SHIFT, (char *)b + sRegions[i].first)) memset(b + sRegions[i].first, 0, sRegions[i].count);
    return b;
}

typedef struct { const char **pages; uint32_t count; _Atomic uint32_t next; } STouch;
static void *STouchThread(void *arg) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    STouch *t = arg;
    for (uint32_t i; (i = atomic_fetch_add(&t->next, 1)) < t->count;) (void)*(volatile const char *)t->pages[i];
    return NULL;
}

#pragma mark - What an app needs

static NSString *SPath(uint64_t app) { return [OK_STARTS_DIR stringByAppendingFormat:@"/%016llx", app]; }

// nil when there's nothing for this app, or it was learned with another iOS or another version of the app.
static NSData *SLoad(uint64_t app, NSArray<NSString *> **files) {
    NSData *d = [NSData dataWithContentsOfFile:SPath(app)];
    const SHead *h = d.bytes;
    uuid_t cache;
    if (d.length < sizeof *h || h->magic != MAGIC || !_dyld_get_shared_cache_uuid(cache) || uuid_compare(cache, h->cache)
        || h->ranges > (d.length - sizeof *h) / sizeof(SRange)) return nil;
    NSUInteger at = sizeof *h + h->ranges * sizeof(SRange);
    NSString *names = [[NSString alloc] initWithData:[d subdataWithRange:NSMakeRange(at, d.length - at)] encoding:NSUTF8StringEncoding];
    NSArray *f = [names componentsSeparatedByString:@"\n"];
    struct stat st;
    if (!f.count || f.count != h->files || stat([f[0] fileSystemRepresentation], &st) || st.st_size != h->size || st.st_mtime != h->changed) return nil;
    if (files) *files = f;
    return d;
}

static void SFetch(NSData *d, NSArray<NSString *> *files) {
    const SHead *h = d.bytes;
    const SRange *r = (const SRange *)(h + 1);
    STouch t = { malloc(MAX_PAGES * sizeof(char *)), 0, 0 };
    if (!t.pages) return;
    for (uint32_t i = 0; i < h->ranges; i++) for (int k = 0; !r[i].file && k < sRegionCount; k++) {
        if (r[i].page < sRegions[k].first || r[i].page >= sRegions[k].first + sRegions[k].count) continue;
        for (uint32_t p = r[i].page - sRegions[k].first, end = MIN(p + r[i].count, sRegions[k].count); p < end && t.count < MAX_PAGES; p++)
            t.pages[t.count++] = sRegions[k].at + ((size_t)p << SHIFT);
        break;
    }
    pthread_t th[THREADS]; int n = 0;
    pthread_attr_t at; pthread_attr_init(&at); pthread_attr_setstacksize(&at, 64 << 10);
    while (n < THREADS && t.count && !pthread_create(&th[n], &at, STouchThread, &t)) n++;
    pthread_attr_destroy(&at);

    int fd = -1; uint32_t cur = 0, left = MAX_PAGES;
    for (uint32_t i = 0; i < h->ranges && left; i++) {
        if (!r[i].file || r[i].file > files.count) continue;
        if (r[i].file != cur) { if (fd >= 0) close(fd); fd = open([files[(cur = r[i].file) - 1] fileSystemRepresentation], O_RDONLY | O_NONBLOCK); }
        for (uint32_t p = 0, c; fd >= 0 && p < r[i].count && left; p += c, left -= c) {   // 1 MB at a time
            c = MIN(MIN(64u, left), r[i].count - p);
            struct radvisory a = { (off_t)(r[i].page + p) << SHIFT, (int)(c << SHIFT) };
            fcntl(fd, F_RDADVISE, &a);
        }
    }
    if (fd >= 0) close(fd);
    for (int i = 0; i < n; i++) pthread_join(th[i], NULL);
    free(t.pages);
}

#pragma mark - Learning

typedef NSMutableDictionary<NSString *, NSMutableIndexSet *> SPages;

static BOOL SRead(task_t t, mach_vm_address_t at, void *to, size_t n) {
    mach_vm_size_t got = 0;
    return !mach_vm_read_overwrite(t, at, n, (mach_vm_address_t)to, &got) && got == n;
}

// Where the program that starts with this header is in a file for several processors.
static off_t SSlice(NSString *path, const struct mach_header_64 *mh) {
    uint32_t b[2 + 5 * 8] = {0};
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK);
    if (fd < 0) return -1;
    ssize_t n = pread(fd, b, sizeof b, 0);
    close(fd);
    if (n != sizeof b) return -1;
    if (b[0] != FAT_CIGAM) return 0;
    const struct fat_arch *a = (const struct fat_arch *)(b + 2);
    for (uint32_t i = 0; i < OSSwapBigToHostInt32(b[1]) && i < 8; i++)
        if ((cpu_type_t)OSSwapBigToHostInt32(a[i].cputype) == mh->cputype && (cpu_subtype_t)OSSwapBigToHostInt32(a[i].cpusubtype) == mh->cpusubtype) return OSSwapBigToHostInt32(a[i].offset);
    return -1;
}

static void SAddImage(task_t t, mach_vm_address_t base, NSString *path, SPages *pages) {
    struct mach_header_64 mh;
    if (!SRead(t, base, &mh, sizeof mh) || mh.magic != MH_MAGIC_64 || mh.sizeofcmds > 1 << 20) return;
    off_t slice = SSlice(path, &mh);
    char *cmds = slice < 0 ? NULL : malloc(mh.sizeofcmds);
    if (!cmds || !SRead(t, base + sizeof mh, cmds, mh.sizeofcmds)) { free(cmds); return; }
    NSMutableIndexSet *set = pages[path] ?: (pages[path] = [NSMutableIndexSet indexSet]);
    uint64_t text = 0;
    for (int pass = 0; pass < 2; pass++) {
        const char *p = cmds;
        for (uint32_t i = 0; i < mh.ncmds && p + sizeof(struct load_command) <= cmds + mh.sizeofcmds; i++) {
            const struct segment_command_64 *s = (const void *)p;
            if (s->cmdsize < sizeof(struct load_command)) break;
            p += s->cmdsize;
            if (s->cmd != LC_SEGMENT_64 || p > cmds + mh.sizeofcmds) continue;
            if (!pass) { if (!strcmp(s->segname, SEG_TEXT)) text = s->vmaddr; continue; }
            uint32_t n = (uint32_t)((MIN(s->filesize, s->vmsize) + PAGE - 1) >> SHIFT);
            int *q = n && n < 1 << 16 ? calloc(n, sizeof(int)) : NULL;
            for (uint32_t o = 0; q && o < n; o += 4096) {
                mach_vm_size_t c = MIN(4096, n - o);
                if (mach_vm_page_range_query(t, base + s->vmaddr - text + ((uint64_t)o << SHIFT), (mach_vm_size_t)c << SHIFT, (mach_vm_address_t)(q + o), &c)) break;
            }
            for (uint32_t k = 0; q && k < n; k++)
                if (q[k] & (VM_PAGE_QUERY_PAGE_PRESENT | VM_PAGE_QUERY_PAGE_PAGED_OUT)) [set addIndex:(NSUInteger)((slice + s->fileoff) >> SHIFT) + k];
            free(q);
        }
    }
    free(cmds);
}

static void SAddImages(task_t t, SPages *pages) {
    struct task_dyld_info i; mach_msg_type_number_t c = TASK_DYLD_INFO_COUNT;
    struct dyld_all_image_infos all;
    if (task_info(t, TASK_DYLD_INFO, (task_info_t)&i, &c) || !SRead(t, i.all_image_info_addr, &all, offsetof(struct dyld_all_image_infos, dyldImageLoadAddress))) return;
    uint32_t n = MIN(all.infoArrayCount, 6000u);
    struct dyld_image_info *im = malloc(n * sizeof *im);
    size_t size = 0; mach_vm_address_t cache = (mach_vm_address_t)_dyld_get_shared_cache_range(&size);
    if (im && SRead(t, (mach_vm_address_t)all.infoArray, im, n * sizeof *im)) for (uint32_t k = 0; k < n; k++) @autoreleasepool {
        mach_vm_address_t at = (mach_vm_address_t)im[k].imageLoadAddress, name = (mach_vm_address_t)im[k].imageFilePath;
        if (at >= cache && at < cache + size) continue;
        char path[1024] = {0};
        for (size_t o = 0; o < sizeof path - 1;) {   // never across a page that may not be there
            size_t m = MIN(sizeof path - 1 - o, (size_t)(256 - ((name + o) & 255)));
            if (!SRead(t, name + o, path + o, m) || memchr(path + o, 0, m)) break;
            o += m;
        }
        if (path[0] == '/' && !strchr(path, '\n') && path[strnlen(path, sizeof path) - 1]) SAddImage(t, at, @(path), pages);
    }
    free(im);
}

static pid_t SFind(uint64_t app, char path[4096]) {
    int pids[2048];
    int n = proc_listallpids(pids, sizeof pids);
    for (int i = n - 1; i >= 0; i--) {
        if (proc_pidpath(pids[i], path, 4096) <= 0) continue;
        char *s = strrchr(path, '/');
        if (!s || s - path < 4 || strncmp(s - 4, ".app", 4)) continue;
        *s = 0; uint64_t h = OKStartID(path); *s = '/';
        if (h == app) return pids[i];
    }
    return 0;
}

static void SAddRanges(NSMutableData *to, uint32_t file, NSIndexSet *set, uint32_t gap, uint32_t *count) {
    __block SRange last = {0};
    void (^put)(void) = ^{ if (last.count) { [to appendBytes:&last length:sizeof last]; (*count)++; } };
    [set enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
        if (last.count && r.location <= last.page + last.count + gap) { last.count = (uint32_t)(NSMaxRange(r) - last.page); return; }
        put();
        last = (SRange){ file, (uint32_t)r.location, (uint32_t)r.length };
    }];
    put();
}

// `before` says what was already in memory. That may have been needed too, so later starts add to the list.
static NSString *SLearn(uint64_t app, const uint8_t *before) {
    char path[4096]; task_t task = MACH_PORT_NULL; struct stat st;
    pid_t pid = SFind(app, path);
    if (!pid || stat(path, &st) || task_for_pid(mach_task_self(), pid, &task)) return nil;
    SPages *pages = [NSMutableDictionary dictionary];
    SAddImages(task, pages);
    mach_port_deallocate(mach_task_self(), task);
    NSMutableIndexSet *cache = [NSMutableIndexSet indexSet];
    uint8_t *now = SInMemory();
    for (uint32_t i = 0; now && i < sCachePages; i++) if (now[i] & 1 && !(before[i] & 1)) [cache addIndex:i];
    free(now);
    BOOL cold = cache.count >= COLD_PAGES;

    NSArray<NSString *> *had = nil;
    NSData *old = SLoad(app, &had);
    const SHead *oh = old.bytes;
    for (uint32_t i = 0; old && i < oh->ranges; i++) {
        const SRange r = ((const SRange *)(oh + 1))[i];
        if (r.file > had.count) continue;
        NSMutableIndexSet *s = !r.file ? cache : pages[had[r.file - 1]] ?: (pages[had[r.file - 1]] = [NSMutableIndexSet indexSet]);
        [s addIndexesInRange:NSMakeRange(r.page, r.count)];
    }

    NSString *main = @(path);
    NSMutableArray<NSString *> *files = [NSMutableArray arrayWithObject:main];
    for (NSString *f in [pages keysSortedByValueUsingComparator:^NSComparisonResult(NSIndexSet *a, NSIndexSet *b) { return [@(b.count) compare:@(a.count)]; }])
        if (![f isEqual:main] && pages[f].count) [files addObject:f];
    SHead h = { MAGIC, (old ? oh->learned : 0) + (cold ? LEARN_COLD : 1), 0, (uint32_t)files.count, {0}, st.st_size, st.st_mtime };
    _dyld_get_shared_cache_uuid(h.cache);
    NSMutableData *out = [NSMutableData dataWithLength:sizeof h];
    NSUInteger total = cache.count;
    for (NSUInteger i = 0; i < files.count; i++) { SAddRanges(out, (uint32_t)i + 1, pages[files[i]], 2, &h.ranges); total += pages[files[i]].count; }
    SAddRanges(out, 0, cache, 0, &h.ranges);
    [out replaceBytesInRange:NSMakeRange(0, sizeof h) withBytes:&h];
    [out appendData:[[files componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    [NSFileManager.defaultManager createDirectoryAtPath:OK_STARTS_DIR withIntermediateDirectories:YES attributes:nil error:nil];   // gone after the switch was off
    if (![out writeToFile:SPath(app) atomically:YES] || h.learned < LEARN) return nil;
    return [NSString stringWithFormat:@"faster starts: learned %@ (%lu MB, %lu files)", main.lastPathComponent, (unsigned long)total >> 6, (unsigned long)files.count];
}

#pragma mark -

static void SPrune(void) {   // apps that are gone or were updated
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *f in [fm contentsOfDirectoryAtPath:OK_STARTS_DIR error:nil])
        if (f.length == 16 && !SLoad(strtoull(f.UTF8String, NULL, 16), NULL)) [fm removeItemAtPath:[OK_STARTS_DIR stringByAppendingPathComponent:f] error:nil];
}

void OKStartsForget(void) { [NSFileManager.defaultManager removeItemAtPath:OK_STARTS_DIR error:nil]; }

static void SStarting(uint64_t app, dispatch_queue_t learn, void (^log)(NSString *)) {
    // SpringBoard says so at the tap and again when it makes the process. An app that is running needs nothing.
    static uint64_t last, at;
    uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    char path[4096];
    if ((app == last && t - at < 4 * NSEC_PER_SEC) || SFind(app, path)) return;
    last = app; at = t;
    NSArray *files = nil;
    NSData *d = SLoad(app, &files);
    uint8_t *before = !d || ((const SHead *)d.bytes)->learned < LEARN ? SInMemory() : NULL;
    if (d) SFetch(d, files);
    if (!before) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LEARN_AFTER * NSEC_PER_SEC)), learn, ^{ @autoreleasepool {
        NSString *m = SLearn(app, before);
        free(before);
        if (m) log(m);
    } });
}

void OKStartsWatch(void (^log)(NSString *)) {
    SFindCache();
    if (!sCachePages || vm_page_size != PAGE) return;
    dispatch_queue_t q = dispatch_queue_create("com.okasi.okctl.starts", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_queue_t learn = dispatch_queue_create("com.okasi.okctl.learn", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    dispatch_async(learn, ^{ @autoreleasepool { SPrune(); } });
    static int token;
    notify_register_dispatch(OK_NOTIFY_START, &token, q, ^(int t) { @autoreleasepool {
        uint64_t app = 0;
        if (!notify_get_state(t, &app) && app && OKBool(OKReadPrefs(), @"fasterStarts")) SStarting(app, learn, log);
    } });
}
