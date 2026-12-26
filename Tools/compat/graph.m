// The parts of AttributeGraph (SwiftUI's engine) that Observation.swift needs.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <pthread.h>

typedef struct { uint32_t attribute, seed; } AGWeak;
static uint32_t (*agCurrent)(void);
static AGWeak (*agMakeWeak)(uint32_t);
static uint32_t (*agFromWeak)(AGWeak);
static void (*agInvalidate)(uint32_t);
static void *(*agOutput)(void *type);
static uintptr_t (*agClear)(void);
static void (*agSet)(uintptr_t);
static void *(*agGraph)(uint32_t);
static void *(*agContext)(void *);
static Class viewGraph;
static ptrdiff_t viewGraphDelegate;
extern void *swift_unknownObjectWeakLoadStrong(void *);
static BOOL ready;
#define AG_NONE 2u

// A view with @State and the like only runs its body again when one of those changed, or when it
// has no value yet. So an invalidated view is told once that it has no value.
static NSMutableSet<NSNumber *> *forced;   // main thread
static void *okOutput(void *type) {
    if (forced.count && pthread_main_np()) {
        NSNumber *n = @(agCurrent());
        if ([forced containsObject:n]) { [forced removeObject:n]; return NULL; }
    }
    return agOutput(type);
}

// Only from a constructor: hooking stops all other threads and then needs memory, so it hangs if one of them was just allocating.
void ok_hook(void *function, void *replacement, void **original) {
    void (*hook)(void *, void *, void **) = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!hook) hook = dlsym(dlopen("/var/jb/usr/lib/libellekit.dylib", RTLD_LAZY), "MSHookFunction");
    if (hook && function) hook(function, replacement, original);
}
__attribute__((constructor)) static void addOutput(void) {
    ok_hook(dlsym(dlopen("/System/Library/PrivateFrameworks/AttributeGraph.framework/AttributeGraph", RTLD_LAZY), "AGGraphGetOutputValue"), okOutput, (void **)&agOutput);
}
static void load(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/AttributeGraph.framework/AttributeGraph", RTLD_LAZY);
        agCurrent = dlsym(h, "AGGraphGetCurrentAttribute"); agMakeWeak = dlsym(h, "AGCreateWeakAttribute");
        agFromWeak = dlsym(h, "AGWeakAttributeGetAttribute"); agInvalidate = dlsym(h, "AGGraphInvalidateValue");
        agClear = dlsym(h, "AGGraphClearUpdate"); agSet = dlsym(h, "AGGraphSetUpdate");
        agGraph = dlsym(h, "AGGraphGetAttributeGraph"); agContext = dlsym(h, "AGGraphGetContext");
        viewGraph = objc_lookUpClass("_TtC7SwiftUI9ViewGraph");
        Ivar delegate = viewGraph ? class_getInstanceVariable(viewGraph, "delegate") : NULL;
        viewGraphDelegate = delegate ? ivar_getOffset(delegate) : 0;
        forced = [NSMutableSet set];
        // The engine's "current update" slot is set up with the first graph; asking for it earlier crashes.
        CFTypeRef (*make)(void *) = dlsym(h, "AGGraphCreateShared");
        static CFTypeRef first;
        if (make) first = make(NULL); else agCurrent = NULL;
        ready = agCurrent && agMakeWeak && agFromWeak && agInvalidate;
    });
}
uint64_t ok_ag_current(void) {
    load();
    uint32_t a = ready ? agCurrent() : AG_NONE;
    // SwiftUI computes some views with the update hidden (marked in its lowest bit), so that what they
    // read of its own isn't counted. What they read of the app's still has to be.
    if (ready && a == AG_NONE && agClear && agSet) {
        uintptr_t u = agClear();
        if ((u & 1) && (u & ~1ul)) { agSet(u & ~1ul); a = agCurrent(); }
        agSet(u);
    }
    if (a == AG_NONE || a == 0) return 0;
    AGWeak w = agMakeWeak(a);
    return (uint64_t)w.seed << 32 | w.attribute;
}
static uint32_t strong(uint64_t w) { return agFromWeak((AGWeak){ (uint32_t)w, (uint32_t)(w >> 32) }); }
BOOL ok_ag_alive(uint64_t w) { uint32_t a = strong(w); return a != AG_NONE && a != 0; }
// The engine tells SwiftUI about a change once per update cycle, and SwiftUI drops it if it's busy just then.
// Without this the view stays as it is until something else has it laid out.
static void redraw(uint32_t a) {
    if (!viewGraphDelegate || !agGraph || !agContext) return;
    void *graph = agGraph(a), *host = graph ? agContext(graph) : NULL;
    if (!host || object_getClass((__bridge id)host) != viewGraph) return;
    id view = CFBridgingRelease(swift_unknownObjectWeakLoadStrong((char *)host + viewGraphDelegate));
    if ([view isKindOfClass:UIView.class]) [view setNeedsLayout];
}
void ok_ag_invalidate(uint64_t w) {
    uint32_t a = strong(w);
    if (a == AG_NONE || a == 0) return;
    [forced addObject:@(a)];
    agInvalidate(a);
    redraw(a);
}
