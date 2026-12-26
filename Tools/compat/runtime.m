// Swift runtime entry points newer than iOS 16.
#include <stdint.h>
#include <stddef.h>
extern const void *swift_getFunctionTypeMetadata(size_t flags, const void *const *params, const uint32_t *paramFlags, const void *result);
extern const void *swift_getFunctionTypeMetadataGlobalActor(size_t flags, size_t diff, const void *const *params, const uint32_t *paramFlags, const void *result, const void *actor);

// Typed throws and isolation can't be expressed in this runtime's metadata: such a function's type is the plain one.
const void *swift_getExtendedFunctionTypeMetadata(size_t flags, size_t diff, const void *const *params, const uint32_t *paramFlags, const void *result, const void *actor, uint32_t ext, const void *thrown) {
    flags &= ~(size_t)0x80000000u;   // no extended flags
    return actor ? swift_getFunctionTypeMetadataGlobalActor(flags, diff, params, paramFlags, result, actor) : swift_getFunctionTypeMetadata(flags, params, paramFlags, result);
}
void swift_willThrowTypedImpl(void *value, const void *type, void **witness) { }   // only a debugger hook

extern const char okDouble __asm("_$sSdMn");
const void *const ok_double_type __attribute__((used, visibility("default"))) = &okDouble;   // see build.py
extern const char okKeyEquivalent __asm("_$s7SwiftUI13KeyEquivalentVMn");
const void *const ok_key_type __attribute__((used, visibility("default"))) = &okKeyEquivalent;

#define TYPE(name, symbol) extern const char name##_type __asm(symbol); const void *const ok_##name##_type __attribute__((used, visibility("default"))) = &name##_type;
TYPE(cgfloat, "_$s12CoreGraphics7CGFloatVMn") TYPE(uuid, "_$s10Foundation4UUIDVMn") TYPE(never, "_$ss5NeverOMn")

#pragma mark - Protocol requirements iOS 16 lacks

// The missing requirements' descriptors are null. Swift skips a null one when it
// builds a conformance, but asking for the associated type behind it needs an answer.
#include <dlfcn.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <os/log.h>
#define SWIFT __attribute__((swiftcall))
typedef struct { const void *type; size_t state; } Response;
extern const void *ok_error_type(void) SWIFT, *ok_resolved_type(void) SWIFT, *ok_resolved_style(void) SWIFT;
static const void *base(const char *n) { return dlsym(RTLD_DEFAULT, n); }
static BOOL isStyle(const void *b) { static const void *p; if (!p) p = base("$s7SwiftUI10ShapeStyleTL") ?: (void *)1; return b == p; }
SWIFT Response swift_getAssociatedTypeWitness(size_t req, const void *wt, const void *type, const void *reqBase, const void *assoc) {
    static SWIFT Response (*orig)(size_t, const void *, const void *, const void *, const void *);
    if (!orig) orig = dlsym(RTLD_NEXT, "swift_getAssociatedTypeWitness");
    if (assoc) return orig(req, wt, type, reqBase, assoc);
    return (Response){ isStyle(reqBase) ? ok_resolved_type() : ok_error_type(), 0 };   // AsyncSequence.Failure
}
SWIFT const void *swift_getAssociatedConformanceWitness(const void *wt, const void *type, const void *assoc, const void *reqBase, const void *conf) {
    static SWIFT const void *(*orig)(const void *, const void *, const void *, const void *, const void *);
    static const void *error;
    if (!orig) { orig = dlsym(RTLD_NEXT, "swift_getAssociatedConformanceWitness"); error = base("$ss5ErrorWS"); }
    return conf ? orig(wt, type, assoc, reqBase, conf) : isStyle(reqBase) ? ok_resolved_style() : error;
}

// The implementation a conformance gives for a requirement iOS 16 doesn't have.
static const void *extraWitness(const void *const *wt) {
    const int32_t *d = wt[0]; uint32_t flags = d[3]; if (!(flags & 0x10000)) return NULL;
    const int32_t *p = d + 4; if (flags & 0x40) p++;
    p += 3 * ((flags >> 8) & 0xff);
    Dl_info i; if (!dladdr(d, &i)) return NULL;
    unsigned long n; const uint8_t *text = getsectiondata(i.dli_fbase, "__TEXT", "__text", &n);
    for (uint32_t k = *p++; k; k--, p += 2) {
        const void *req = (const char *)p + (p[0] & ~1); if (p[0] & 1) req = *(const void *const *)req;
        const uint8_t *impl = (const uint8_t *)(p + 1) + p[1];
        if (!req && impl >= text && impl < text + n) return impl;
    }
    return NULL;
}
SWIFT bool ok_style_resolve(void *out, const void *env, const void *value, const void *type, const void *wt) {
    SWIFT void (*f)(__attribute__((swift_indirect_result)) void *, const void *, const void *, const void *, __attribute__((swift_context)) const void *) = extraWitness(wt);
    if (!f) return false;
    f(out, env, type, wt, value); return true;
}

#pragma mark - Raw layout (Mutex's storage)

#include <stdlib.h>
#include <string.h>
typedef struct { size_t size, stride; uint32_t flags, extra; } TypeLayout;
void swift_initRawStructMetadata2(void **self, size_t flags, const TypeLayout *like, intptr_t count, size_t rawFlags) {
    struct { void *fn[8]; TypeLayout l; } *w = malloc(sizeof *w);
    memcpy(w, self[-1], sizeof *w);
    BOOL array = rawFlags & 1;                              // otherwise room for one value
    w->l.stride = array ? like->stride * count : like->stride;
    w->l.size = array ? w->l.stride : like->size;
    if (!w->l.stride) w->l.stride = 1;
    uint32_t f = like->flags | 0x10000;                     // has a deinit
    if (w->l.size > 24 || (f & 0xff) > 7) f |= 0x20000;     // doesn't fit in an existential's buffer
    w->l.flags = f; w->l.extra = 0;
    self[-1] = w;
}

#pragma mark - Swift overlays of the classes in newapi.m

#import <Foundation/Foundation.h>
static void *make(NSString *c) { return (__bridge_retained void *)[NSClassFromString(c) new]; }
void ok_zoom_rect(void) __asm__("_$sSo23UIZoomTransitionOptionsC5UIKitE21alignmentRectProviderSo6CGRectVSgSo0ab9AlignmentF7ContextCcSgvs");
void ok_zoom_rect(void) { }
void *ok_zoom(void) __asm__("_$sSo26UIViewControllerTransitionC5UIKitE4zoom7options18sourceViewProviderABXDSo06UIZoomC7OptionsCSg_So0A0CSgSo0jc6SourcehI7ContextCctFZ");
void *ok_zoom(void) { return make(@"UIViewControllerTransition"); }
void *ok_menu(void) __asm__("_$sSo27UITextItemMenuConfigurationC5UIKitE7preview4menuA2bCE7PreviewOSg_So6UIMenuCtcfC");
void *ok_menu(void) { return make(@"UITextItemMenuConfiguration"); }

#pragma mark - Conformance tables referenced by address

const void *ok_t1[48] __asm__("_$s7SwiftUI33LimitedAvailabilityToolbarContentVAA0eF0AAWP") = {0};
const void *ok_t2[48] __asm__("_$s7SwiftUI33LimitedAvailabilityToolbarContentVAA012CustomizableeF0AAWP") = {0};
const void *ok_t3[48] __asm__("_$sSd7SwiftUI10AnimatableAAWP") = {0}, *ok_t4[48] __asm__("_$s7SwiftUI20_GeometryGroupEffectVAA12ViewModifierAAWP") = {0};
const void *ok_t5[48] __asm__("_$s7SwiftUI4TextV9LayoutKeyVAA010PreferenceE0AAWP") = {0}, *ok_t6[48] __asm__("_$ss5NeverOSesWP") = {0}, *ok_t7[48] __asm__("_$ss5NeverOSEsWP") = {0};
const void *ok_t8[48] __asm__("_$s7SwiftUI010TabBarOnlyC9ViewStyleVAA0cfG0AAWP") = {0}, *ok_t9[48] __asm__("_$s5UIKit33UIContentUnavailableConfigurationVAA0bD0AAWP") = {0}, *ok_t10[48] __asm__("_$s6Charts10SectorMarkVAA12ChartContentAAWP") = {0};
const void *ok_t11[48] __asm__("_$s7SwiftUI28SidebarAdaptableTabViewStyleVAA0efG0AAWP") = {0}, *ok_t12[48] __asm__("_$s7SwiftUI5ColorV8ResolvedVAA10ShapeStyleAAWP") = {0}, *ok_t13[48] __asm__("_$s7SwiftUI7SubviewVAA4ViewAAWP") = {0};
extern SWIFT const void *const *ok_toolbar_table(bool custom), *const *ok_table(intptr_t n);
static void copyTable(const void **to, const void *const *t) {
    const int32_t *conf = t[0];
    const uint32_t *proto = (const void *)((const char *)conf + (conf[0] & ~1)); if (conf[0] & 1) proto = *(const uint32_t *const *)proto;
    memcpy(to, t, 8 * MIN(proto[4] + 1, 48));
}
__attribute__((constructor)) static void tables(void) {
    copyTable(ok_t1, ok_toolbar_table(0)); copyTable(ok_t2, ok_toolbar_table(1));
    const void **more[] = { ok_t3, ok_t4, ok_t5, ok_t6, ok_t7, ok_t8, ok_t9, ok_t10, ok_t11, ok_t12, ok_t13 };
    for (int k = 0; k < 11; k++) copyTable(more[k], ok_table(k));
}

// A protocol call of next(isolation:) carries the error's place before the type, a plain function after
// it, so shuffle and go on to our default. Its context (second number) only has to be big enough.
__asm__(".text\n.p2align 2\n.globl _$sScI4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKFTj\n"
    "_$sScI4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKFTj:\n"
    "mov x9, x3\n mov x3, x4\n mov x4, x5\n mov x5, x9\n"
    "b _$sScIsE4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKF\n"
    ".section __TEXT,__const\n.p2align 3\n.globl _$sScI4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKFTjTu\n"
    "_$sScI4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKFTjTu:\n"
    ".long _$sScI4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKFTj - .\n .long 256\n.text\n");

// Swift 6 keeps constant arrays in the app itself, as a class of their own (__StaticArrayStorage). Here
// that is the class of empty arrays, which works like it except when Objective-C gets the array: it
// finds nothing in it. So such an array is copied to an ordinary one first.
extern void ok_hook(void *function, void *replacement, void **original);
extern void *ok_heap_array(void *array, void *element);   // Swift, returns a new reference
extern void swift_release(void *);
extern struct objc_class okEmptyArray __asm("_$ss19__EmptyArrayStorageCN");
static void *(*bridgeSwift)(void *array, void *element), *(*bridgeFoundation)(void *array, void *element);
static void *bridge(void *array, void *element, void *(*orig)(void *, void *)) {
    uintptr_t *a = array;
    if ((uintptr_t)a >> 56 || (a[0] & 0xffffffff8ull) != (uintptr_t)&okEmptyArray || !a[2]) return orig(array, element);
    void *copy = ok_heap_array(array, element), *r = orig(copy, element);
    swift_release(copy); return r;
}
static void *bridge1(void *array, void *element) { return bridge(array, element, bridgeSwift); }
static void *bridge2(void *array, void *element) { return bridge(array, element, bridgeFoundation); }
__attribute__((constructor)) static void addBridge(void) {
    ok_hook(dlsym(RTLD_DEFAULT, "$sSa23_bridgeToObjectiveCImplyXlyF"), bridge1, (void **)&bridgeSwift);
    ok_hook(dlsym(RTLD_DEFAULT, "$sSa10FoundationE19_bridgeToObjectiveCSo7NSArrayCyF"), bridge2, (void **)&bridgeFoundation);
}

#pragma mark - Waiting for tasks on the main thread

// Gemini ends Live by blocking the main thread, for up to 5 s, on a task that itself needs the main actor:
// nothing moves until the time is up. A blocked thread can't do anything else, so do the main actor's
// work right in the wait. Only once a wait looks stuck, and never inside another task's work.
#include <pthread.h>
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <os/lock.h>
typedef struct { const void *identity, *table; } Executor;
typedef struct Waiting { struct Waiting *next; void *job; } Waiting;
static os_unfair_lock waitLock = OS_UNFAIR_LOCK_INIT;
static _Atomic(bool) waiting;           // the main thread is; checked without the lock
static dispatch_semaphore_t waiter;
static Waiting *firstJob, **lastJob = &firstJob;
static SWIFT void (*enqueueOrig)(void *job, dispatch_queue_t queue);   // main actor work comes through here too
static SWIFT void enqueueOnQueue(void *job, dispatch_queue_t queue) {
    if (waiting && queue == dispatch_get_main_queue()) {
        os_unfair_lock_lock(&waitLock);
        dispatch_semaphore_t s = waiter;
        if (s) {
            Waiting *w = malloc(sizeof *w); *w = (Waiting){ NULL, job };
            *lastJob = w; lastJob = &w->next;
            dispatch_semaphore_signal(s);
        }
        os_unfair_lock_unlock(&waitLock);
        if (s) return;
    }
    enqueueOrig(job, queue);
}
static Waiting *nextJob(void) {
    os_unfair_lock_lock(&waitLock);
    Waiting *w = firstJob;
    if (w && !(firstJob = w->next)) lastJob = &firstJob;
    os_unfair_lock_unlock(&waitLock);
    return w;
}
static SWIFT void (*runJob)(void *, Executor); static SWIFT Executor (*mainExecutor)(void); static SWIFT void *(*currentTask)(void);
__attribute__((constructor)) static void addWait(void) {
    runJob = dlsym(RTLD_DEFAULT, "swift_job_run"); mainExecutor = dlsym(RTLD_DEFAULT, "swift_task_getMainExecutor"); currentTask = dlsym(RTLD_DEFAULT, "swift_task_getCurrent");
    if (runJob && mainExecutor && currentTask) ok_hook(dlsym(RTLD_DEFAULT, "swift_task_enqueueOnDispatchQueue"), enqueueOnQueue, (void **)&enqueueOrig);
}
SWIFT uint8_t ok_group_wait(const dispatch_time_t *timeout, __attribute__((swift_context)) dispatch_group_t group)
    __asm("_$sSo17OS_dispatch_groupC8DispatchE4wait7timeoutAC0D13TimeoutResultOAC0D4TimeV_tF");
SWIFT uint8_t ok_group_wait(const dispatch_time_t *timeout, __attribute__((swift_context)) dispatch_group_t group) {
    dispatch_time_t end = *timeout, soon = dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC);
    if (!pthread_main_np() || end <= soon) return dispatch_group_wait(group, end) != 0;
    if (!enqueueOrig || waiting || currentTask()) return dispatch_group_wait(group, end) != 0;
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    os_unfair_lock_lock(&waitLock); waiter = s; waiting = true; os_unfair_lock_unlock(&waitLock);
    long late = dispatch_group_wait(group, soon);
    if (late) {
        dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ dispatch_semaphore_signal(s); });
        while ((late = dispatch_group_wait(group, DISPATCH_TIME_NOW)) && !dispatch_semaphore_wait(s, end)) {
            Waiting *w = nextJob();
            if (w) { runJob(w->job, mainExecutor()); free(w); }
        }
    }
    os_unfair_lock_lock(&waitLock); waiter = nil; waiting = false; os_unfair_lock_unlock(&waitLock);
    for (Waiting *w; (w = nextJob()); free(w)) enqueueOrig(w->job, dispatch_get_main_queue());
    return late != 0;
}

#pragma mark - Atomics, and waiting on an address (iOS 17.4)

#include <errno.h>
#include <stdatomic.h>
void *ok_atomic_load(_Atomic(void *) *p) SWIFT; void *ok_atomic_load(_Atomic(void *) *p) { return atomic_load_explicit(p, memory_order_acquire); }
void *ok_atomic_set(_Atomic(void *) *p, void *v) SWIFT; void *ok_atomic_set(_Atomic(void *) *p, void *v) { void *old = NULL; return atomic_compare_exchange_strong(p, &old, v) ? v : old; }
extern int __ulock_wait2(uint32_t op, void *addr, uint64_t value, uint64_t timeoutNs, uint64_t value2), __ulock_wake(uint32_t op, void *addr, uint64_t value);
static uint32_t lockOp(size_t size, uint32_t flags) { return flags & 1 ? size == 8 ? 6 : 3 : size == 8 ? 5 : 1; }   // compare and wait: shared or not, 8 or 4 bytes
int os_sync_wait_on_address(void *a, uint64_t v, size_t size, uint32_t flags) { return __ulock_wait2(lockOp(size, flags), a, v, 0, 0); }
int os_sync_wait_on_address_with_timeout(void *a, uint64_t v, size_t size, uint32_t flags, uint32_t clock, uint64_t ns) {
    if (!ns) { errno = EINVAL; return -1; } return __ulock_wait2(lockOp(size, flags), a, v, ns, 0); }
int os_sync_wake_by_address_any(void *a, size_t size, uint32_t flags) { return __ulock_wake(lockOp(size, flags), a, 0); }
int os_sync_wake_by_address_all(void *a, size_t size, uint32_t flags) { return __ulock_wake(lockOp(size, flags) | 0x100, a, 0); }

#pragma mark - Task executors and discarding task groups

SWIFT void swift_job_run_on_task_executor(void *job, Executor task) { runJob(job, (Executor){ 0, 0 }); }
// A discarding group is an ordinary one here (Concurrency.swift), so its tasks have to have a result: nothing.
extern const char okVoid __asm("_$sytN");
typedef struct { void *task, *context; } NewTask;
static SWIFT NewTask (*createTask)(size_t flags, void *options, const void *result, void *function, void *context);
static SWIFT NewTask createTaskHere(size_t flags, void *options, const void *result, void *function, void *context) {
    if (flags & 1 << 14) { flags &= ~(size_t)(1 << 14); result = &okVoid + 8; }   // past the table in front of it
    return createTask(flags, options, result, function, context);
}
extern SWIFT void swift_taskGroup_initialize(void *group, const void *type);
SWIFT void swift_taskGroup_initializeWithFlags(size_t flags, void *group, const void *type) { swift_taskGroup_initialize(group, flags & 1 << 8 ? &okVoid + 8 : type); }
__attribute__((constructor)) static void addDiscarding(void) { ok_hook(dlsym(RTLD_DEFAULT, "swift_task_create"), createTaskHere, (void **)&createTask); }

#pragma mark - Key paths by offset

// A key path object with one stored struct field: the class's header, the buffer's size, the field.
SWIFT void *ok_offset_key_path(const void *root, const void *value, intptr_t offset) __asm("_$ss25_createOffsetBasedKeyPath4root5value6offsets03AnydE0CypXp_ypXpSitF");
extern void *swift_allocObject(const void *type, size_t size, size_t alignMask);
SWIFT void *ok_offset_key_path(const void *root, const void *value, intptr_t offset) {
    const void *(*type)(size_t, const void *, const void *) = dlsym(RTLD_DEFAULT, "$ss7KeyPathCMa");
    const void *t = ((SWIFT Response (*)(size_t, const void *, const void *))type)(0, root, value).type;
    char *o = swift_allocObject(t, 40, 7); memset(o + 16, 0, 24);
    *(uint32_t *)(o + 24) = 4 | 1u << 31;                    // 4 bytes of parts, nothing in them to release
    *(uint32_t *)(o + 32) = 1u << 24 | (uint32_t)offset;     // a let of a struct
    return o;
}

void *swift_coroFrameAlloc(size_t size, uint64_t type) { return malloc(size); }

#pragma mark - #available

// Libraries inside an app are often built for older versions than the app itself, so they check for iOS 17 and otherwise use
// their own replacement. Point-Free's Perception does: it then never hears of changes to the app's Observable objects, which
// use our Observation. An app always gets a yes up to the version it needs, so answer that.
bool _availability_version_check(uint32_t count, const uint32_t (*versions)[2]) __attribute__((visibility("default")));
bool _availability_version_check(uint32_t count, const uint32_t (*versions)[2]) {
    static bool (*orig)(uint32_t, const uint32_t (*)[2]); static uint32_t needed; static dispatch_once_t once;
    dispatch_once(&once, ^{
        orig = dlsym(RTLD_NEXT, "_availability_version_check");
        int a = 0, b = 0, c = 0; NSString *v = [NSBundle mainBundle].infoDictionary[@"MinimumOSVersion"];
        if ([v isKindOfClass:NSString.class]) sscanf(v.UTF8String, "%d.%d.%d", &a, &b, &c);
        needed = (uint32_t)(a << 16 | b << 8 | c);
    });
    if (orig && orig(count, versions)) return true;
    // This library asks too, and has to hear what iOS really has.
    extern struct mach_header __dso_handle; static unsigned long size; if (!size) getsegmentdata((const struct mach_header_64 *)&__dso_handle, "__TEXT", &size);
    if ((uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0)) - (uintptr_t)&__dso_handle < size) return false;
    for (uint32_t i = 0; i < count; i++) if (versions[i][0] == 2 && versions[i][1] <= needed) return true;   // 2: iOS
    return false;
}

// Declared by Swift itself, so Swift code can't declare it again (Later.swift).
extern __attribute__((swiftcall)) bool swift_task_isCurrentExecutor(uintptr_t executor, uintptr_t how);
__attribute__((swiftcall)) bool ok_is_current(uintptr_t executor, uintptr_t how) { return swift_task_isCurrentExecutor(executor, how); }

#include <objc/runtime.h>
// A navigation stack tells its views when its state changed, also when all that happened is that they were drawn
// and listed the pages they can lead to once more. iOS 17 leaves that out; on iOS 16 a page drawn from the stack's
// state (Copilot's chats) then draws itself forever, and iOS ends the app. So after a few in a row the news stays
// inside, and one last update goes out a little later in case something else changed meanwhile.
@interface OKNavigationNews : NSObject { @public CFAbsoluteTime last; int row; BOOL waiting, final; } @end
@implementation OKNavigationNews @end
typedef __attribute__((swiftcall)) void (*Send)(__attribute__((swift_context)) void *self);
typedef __attribute__((swiftcall)) void *(*Publisher)(const void *type, const void *table, __attribute__((swift_context)) void *self);
static Send sendNews; static Publisher publisherOf; static const char newsKey;
static __attribute__((swiftcall)) void sendNewsOnce(__attribute__((swift_context)) void *self) {
    OKNavigationNews *n = pthread_main_np() ? objc_getAssociatedObject((__bridge id)self, &newsKey) : nil;
    if (!n) { sendNews(self); return; }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    n->row = now - n->last < 0.1 ? n->row + 1 : 0; n->last = now;
    if (n->row == 0) n->final = NO;
    if (n->row < 6) { sendNews(self); return; }
    if (n->waiting || n->final) return;
    n->waiting = YES; id publisher = (__bridge id)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
        n->waiting = NO; n->final = YES; n->row = 6; n->last = CFAbsoluteTimeGetCurrent();   // what this one sets off isn't news either
        sendNews((__bridge void *)publisher);
    });
}
static __attribute__((swiftcall)) void *publisherNoted(const void *type, const void *table, __attribute__((swift_context)) void *self) {
    void *p = publisherOf(type, table, self);
    static Class host; static dispatch_once_t once; dispatch_once(&once, ^{ host = objc_lookUpClass("SwiftUI.NavigationStateHost"); });
    if (p && host && type == (__bridge const void *)host && !objc_getAssociatedObject((__bridge id)p, &newsKey)) objc_setAssociatedObject((__bridge id)p, &newsKey, [OKNavigationNews new], OBJC_ASSOCIATION_RETAIN);
    return p;
}
__attribute__((constructor)) static void calmNavigation(void) {
    void *h = dlopen("/System/Library/Frameworks/Combine.framework/Combine", RTLD_LAZY);
    void *send = dlsym(h, "$s7Combine25ObservableObjectPublisherC4sendyyF"), *get = dlsym(h, "$s7Combine16ObservableObjectPA2A0bC9PublisherC0c10WillChangeD0RtzrlE06objecteF0AEvg");
    if (!send || !get) return;
    ok_hook(get, publisherNoted, (void **)&publisherOf); ok_hook(send, sendNewsOnce, (void **)&sendNews);
}
