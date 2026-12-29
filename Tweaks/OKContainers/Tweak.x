// OKContainers: per-app data containers, redirected live inside containermanagerd.
//
// When an app has an alternate container active, every lookup of that app's
// data container (class 2) is answered with the alternate container's cache
// entry instead, so the app, RunningBoard (HOME at launch), the kernel sandbox
// upcall and cfprefsd all agree on the same path. installd and okctl keep
// seeing the real container so installs, updates and uninstalls are unchanged.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#include <notify.h>
#include <pthread.h>
#import "../../Shared/OKContainersState.h"

#define MCM_CLASS_APP_DATA 2

@interface MCMUserIdentity : NSObject @end
@interface MCMContainerIdentityMinimal : NSObject
@property (readonly) NSString *identifier;
@property (readonly) unsigned long long containerClass;
@property (readonly) MCMUserIdentity *userIdentity;
@property (readonly) unsigned int platform;
@end
@interface MCMContainerIdentity : MCMContainerIdentityMinimal
@property (readonly) BOOL transient;
// iOS 15-17
+ (instancetype)containerIdentityWithUserIdentity:(MCMUserIdentity *)user identifier:(NSString *)identifier containerClass:(unsigned long long)cls platform:(unsigned int)platform transient:(BOOL)transient error:(unsigned long long *)error;
// iOS 18
+ (instancetype)containerIdentityWithUserIdentity:(MCMUserIdentity *)user identifier:(NSString *)identifier containerConfig:(id)config platform:(unsigned int)platform transient:(BOOL)transient userIdentityCache:(id)cache error:(unsigned long long *)error;
- (id)containerConfig;
- (id)userIdentityCache;
@end
@interface MCMContainerPath : NSObject
@property (readonly) NSURL *containerRootURL;
@property (readonly) NSURL *containerDataURL;
@end
@interface MCMContainerCacheEntry : NSObject
@property (readonly) MCMContainerPath *containerPath;
@end
@interface MCMClientCodeSignInfo : NSObject
@property (readonly) NSString *identifier;
@end
@interface MCMClientIdentity : NSObject
@property (readonly) MCMClientCodeSignInfo *codeSignInfo;
@end
@interface MCMContext : NSObject
@property (readonly) MCMClientIdentity *clientIdentity;
@end
@interface MCMCommand : NSObject
@property (readonly) MCMContext *context;
@end
@interface MCMContainerCache : NSObject
- (id)entryForContainerIdentity:(id)identity error:(id *)error;
- (BOOL)_concurrent_setSandboxContainerMappingForUserIdentity:(id)user identifier:(NSString *)identifier containerClass:(unsigned long long)cls url:(NSURL *)url;
@end

static os_log_t gLog;
static NSDictionary<NSString *, NSString *> *gMap;      // bundle id -> alternate identifier
static pthread_rwlock_t gMapLock = PTHREAD_RWLOCK_INITIALIZER;
static BOOL gEnabled = YES;
static __weak MCMContainerCache *gCache;
static MCMUserIdentity *gUser;
static unsigned int gPlatform = 2;
static id gConfig, gUserCache;                             // iOS 18: taken from a real app-data identity
static __thread const char *tClient;                     // code-signing identifier of the current client

static NSSet<NSString *> *OKExcludedClients(void) {
    static NSSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSSet setWithObjects:@"com.apple.mobile.installd", @"com.okasi.okctl", nil]; });
    return s;
}

static NSString *OKAltFor(NSString *identifier, unsigned long long cls, BOOL honourClient) {
    if (!gEnabled || cls != MCM_CLASS_APP_DATA || !identifier.length || [identifier hasPrefix:OK_ALT_PREFIX]) return nil;
    if (honourClient && tClient && [OKExcludedClients() containsObject:@(tClient)]) return nil;
    pthread_rwlock_rdlock(&gMapLock);
    NSString *alt = gMap[identifier];
    pthread_rwlock_unlock(&gMapLock);
    return alt;
}

static NSMutableDictionary<NSString *, NSURL *> *gAltURLs;   // alternate identifier -> container URL
static pthread_mutex_t gURLLock = PTHREAD_MUTEX_INITIALIZER;

static NSURL *OKAltURL(NSString *alt) {
    pthread_mutex_lock(&gURLLock);
    NSURL *u = gAltURLs[alt];
    pthread_mutex_unlock(&gURLLock);
    return u;
}

static MCMContainerIdentity *OKMakeIdentity(MCMUserIdentity *user, NSString *bid) {
    Class c = objc_getClass("MCMContainerIdentity");
    if ([c respondsToSelector:@selector(containerIdentityWithUserIdentity:identifier:containerClass:platform:transient:error:)])
        return [c containerIdentityWithUserIdentity:user identifier:bid containerClass:MCM_CLASS_APP_DATA platform:gPlatform transient:NO error:NULL];
    if (gConfig && [c respondsToSelector:@selector(containerIdentityWithUserIdentity:identifier:containerConfig:platform:transient:userIdentityCache:error:)])
        return [c containerIdentityWithUserIdentity:user identifier:bid containerConfig:gConfig platform:gPlatform transient:NO userIdentityCache:gUserCache error:NULL];
    os_log_error(gLog, "cannot build a container identity for %{public}@", bid);
    return nil;
}

// Tell SpringBoard which container the app opens with now; `value` is an OKReadyValue, or OK_READY_WORKING.
#define OK_READY_WORKING 3
static NSMutableDictionary<NSString *, NSNumber *> *gReady;   // bundle id -> notify token
static NSMutableSet<NSString *> *gDone;                       // apps whose container is in place and published
static void OKPublish(NSString *bid, uint64_t value) {
    @synchronized (gReady) {
        if (value == OK_READY_WORKING) [gDone removeObject:bid];
        int token;
        if (gReady[bid]) token = gReady[bid].intValue;
        else {
            if (notify_register_check(OKReadyName(bid).UTF8String, &token) != NOTIFY_STATUS_OK) return;
            gReady[bid] = @(token);   // kept: the state lives as long as someone is registered
        }
        if (notify_set_state(token, value) != NOTIFY_STATUS_OK) return;
        if (value != OK_READY_WORKING) [gDone addObject:bid];
    }
}

static NSMutableSet<NSString *> *gWaiting;   // to map once the first lookup has shown the cache and the user

// Point the kernel sandbox's container mapping for `bid` at whatever container
// is active now. Never called on a class cache's queue (the cache lookups
// below dispatch_sync onto it), so always hop to a global queue first.
static void OKRemap(NSString *bid) {
    OKPublish(bid, OK_READY_WORKING);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        MCMContainerCache *cache = gCache;
        MCMUserIdentity *user = gUser;
        if (!cache || !user) { @synchronized (gWaiting) { [gWaiting addObject:bid]; } return; }
        NSString *alt = OKAltFor(bid, MCM_CLASS_APP_DATA, NO);
        MCMContainerIdentity *ident = OKMakeIdentity(user, bid);
        MCMContainerCacheEntry *entry = ident ? [cache entryForContainerIdentity:ident error:NULL] : nil;   // redirected if an alternate is active
        NSURL *url = entry.containerPath.containerRootURL;
        if (!url) return;
        NSString *got = [entry respondsToSelector:@selector(identifier)] ? [(id)entry identifier] : nil;
        if (alt && got && ![got isEqual:alt]) return;   // its container is missing; not ready
        os_log(gLog, "sandbox mapping %{public}@ -> %{public}@", bid, url.path);
        [cache _concurrent_setSandboxContainerMappingForUserIdentity:user identifier:bid containerClass:MCM_CLASS_APP_DATA url:url];
        NSString *now = OKAltFor(bid, MCM_CLASS_APP_DATA, NO);
        if (now == alt || [now isEqual:alt]) OKPublish(bid, OKReadyValue(alt ? [alt substringFromIndex:OK_ALT_PREFIX.length] : @""));   // else a newer switch is on its way
    });
}

static void OKReload(void) {
    NSDictionary *prefs = OKReadPrefs();
    NSDictionary *state = OKContainersLoad();
    NSDictionary *map = OKContainersActiveMap(state);
    pthread_rwlock_wrlock(&gMapLock);
    NSDictionary *old = gMap ?: @{};
    gMap = map;
    BOOL wasEnabled = gEnabled;
    gEnabled = OKBool(prefs, @"containersEnabled");
    pthread_rwlock_unlock(&gMapLock);
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *k in map) [pairs addObject:[NSString stringWithFormat:@"%@=%@", k, map[k]]];
    os_log(gLog, "reload: enabled=%d active=[%{public}@]", gEnabled, [pairs componentsJoinedByString:@", "]);

    NSMutableSet *changed = [NSMutableSet setWithArray:old.allKeys];
    [changed addObjectsFromArray:map.allKeys];
    [changed addObjectsFromArray:[state[@"apps"] allKeys]];
    for (NSString *bid in changed) {
        BOOL done;
        @synchronized (gReady) { done = [gDone containsObject:bid]; }
        // Not done: this daemon just started (a switch may have come while it wasn't running), or the last try failed.
        BOOL same = old[bid] == map[bid] || [old[bid] isEqual:map[bid]];
        if (wasEnabled != gEnabled || !same || !done) OKRemap(bid);
    }
}

@interface MCMContainerClassCache : NSObject
@property (readonly) unsigned long long containerClass;
@end

// An alternate container's entry must never be stored under the original
// identifier (MCM writes entries back after updating them). Also remembers
// where each alternate container lives for the sandbox mapping hook.
static NSString *OKFixKey(MCMContainerCacheEntry *entry, NSString *identifier) {
    NSString *eid = [entry respondsToSelector:@selector(identifier)] ? [(id)entry identifier] : nil;
    if ([eid hasPrefix:OK_ALT_PREFIX]) {
        NSURL *url = entry.containerPath.containerRootURL;
        if (url) {
            pthread_mutex_lock(&gURLLock);
            BOOL isNew = ![gAltURLs[eid] isEqual:url];
            gAltURLs[eid] = url;
            pthread_mutex_unlock(&gURLLock);
            if (isNew) {
                pthread_rwlock_rdlock(&gMapLock);
                NSArray *users = [gMap allKeysForObject:eid];
                pthread_rwlock_unlock(&gMapLock);
                for (NSString *bid in users) OKRemap(bid);
            }
        }
        if (![identifier isEqualToString:eid]) return eid;
    }
    return identifier;
}

%group Core
%hook MCMContainerClassCache

- (id)cacheEntryForIdentifier:(NSString *)identifier {
    NSString *alt = OKAltFor(identifier, self.containerClass, YES);
    if (alt) {
        id entry = %orig(alt);
        if (entry) { os_log_debug(gLog, "redirect %{public}@ -> %{public}@ (client %{public}s)", identifier, alt, tClient ?: "?"); return entry; }
        os_log_error(gLog, "alternate container %{public}@ for %{public}@ missing; using the original", alt, identifier);
    }
    return %orig;
}

- (id)setCacheEntry:(id)entry forIdentifier:(NSString *)identifier { return %orig(entry, OKFixKey(entry, identifier)); }
- (id)setCacheEntry:(id)entry forIdentifier:(NSString *)identifier writeThrough:(BOOL)writeThrough { return %orig(entry, OKFixKey(entry, identifier), writeThrough); }

%end
%end

%group SetEntry16
%hook MCMContainerClassCache
- (id)_setEntry:(id)entry forIdentifier:(NSString *)identifier writeThrough:(BOOL)writeThrough { return %orig(entry, OKFixKey(entry, identifier), writeThrough); }
%end
%end

%group SetEntry18
%hook MCMContainerClassCache
- (id)_setEntry:(id)entry forIdentifier:(NSString *)identifier containerPath:(id)path writeThrough:(BOOL)writeThrough replace:(BOOL)replace { return %orig(entry, OKFixKey(entry, identifier), path, writeThrough, replace); }
%end
%end

%group CoreCache
%hook MCMContainerCache

- (id)entryForContainerIdentity:(MCMContainerIdentity *)identity error:(id *)error {
    gCache = self;
    if (!gUser && [identity respondsToSelector:@selector(containerClass)] && identity.containerClass == MCM_CLASS_APP_DATA && identity.userIdentity) {
        gUser = identity.userIdentity;
        gPlatform = identity.platform;
    }
    if (!gConfig && [identity respondsToSelector:@selector(containerConfig)] && identity.containerClass == MCM_CLASS_APP_DATA) {
        gConfig = [identity containerConfig];
        if ([identity respondsToSelector:@selector(userIdentityCache)]) gUserCache = [identity userIdentityCache];
    }
    if (gUser) {
        NSArray *waiting = nil;
        @synchronized (gWaiting) { if (gWaiting.count) { waiting = gWaiting.allObjects; [gWaiting removeAllObjects]; } }
        for (NSString *bid in waiting) OKRemap(bid);
    }
    return %orig;
}

// Runs inside the class cache's write-through handler, i.e. on its queue:
// no cache lookups here, only the URLs recorded by OKFixKey.
- (BOOL)_concurrent_setSandboxContainerMappingForUserIdentity:(MCMUserIdentity *)user identifier:(NSString *)identifier containerClass:(unsigned long long)cls url:(NSURL *)url {
    gCache = self;
    if (cls == MCM_CLASS_APP_DATA && user && !gUser) gUser = user;
    NSString *alt = OKAltFor(identifier, cls, NO);
    NSURL *altURL = alt ? OKAltURL(alt) : nil;
    return %orig(user, identifier, cls, altURL ?: url);
}

%end
%end

// Track which client each command runs for. Every MCMCommand subclass defines
// its own -execute, so each one is hooked at runtime.
static NSMutableDictionary<NSString *, NSValue *> *gExecOrig;
static __thread void *tExecSelf;    // object and class whose original -execute is running,
static __thread Class tExecClass;   // so a [super execute] continues up the chain
static void OKExecute(MCMCommand *self, SEL _cmd) {
    Class start = object_getClass(self);
    if (tExecSelf == (__bridge void *)self && tExecClass) start = class_getSuperclass(tExecClass);
    IMP orig = NULL;
    Class found = nil;
    for (Class c = start; c; c = class_getSuperclass(c)) {
        orig = [gExecOrig[NSStringFromClass(c)] pointerValue];
        if (orig) { found = c; break; }
    }
    if (!orig) return;
    const char *prevClient = tClient;
    void *prevSelf = tExecSelf;
    Class prevClass = tExecClass;
    NSString *ident = nil;
    @try { ident = self.context.clientIdentity.codeSignInfo.identifier; } @catch (id e) {}
    if (ident) tClient = ident.UTF8String;
    tExecSelf = (__bridge void *)self;
    tExecClass = found;
    ((void (*)(id, SEL))orig)(self, _cmd);
    tExecSelf = prevSelf;
    tExecClass = prevClass;
    tClient = prevClient;
}

static void OKHookCommands(void) {
    gExecOrig = [NSMutableDictionary dictionary];
    Class base = objc_getClass("MCMCommand");
    if (!base) return;
    unsigned int n = 0;
    Class *classes = objc_copyClassList(&n);
    for (unsigned int i = 0; i < n; i++) {
        Class c = classes[i];
        BOOL isCommand = NO;
        for (Class s = c; s; s = class_getSuperclass(s)) if (s == base) { isCommand = YES; break; }
        if (!isCommand) continue;
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) != @selector(execute)) continue;
            IMP orig = NULL;
            MSHookMessageEx(c, @selector(execute), (IMP)OKExecute, &orig);
            if (orig) gExecOrig[NSStringFromClass(c)] = [NSValue valueWithPointer:(const void *)orig];
        }
        free(ms);
    }
    free(classes);
}

static BOOL OKHas(const char *cls, SEL sel, const char *ret) {
    Method m = class_getInstanceMethod(objc_getClass(cls), sel);
    char r[8] = {0};
    if (m) method_getReturnType(m, r, sizeof(r));
    if (!m || r[0] != ret[0]) { os_log_error(gLog, "missing or changed: -[%{public}s %{public}s]", cls, sel_getName(sel)); return NO; }
    return YES;
}

%ctor {
    gLog = os_log_create("com.okasi.okasikit", "containers");
    gAltURLs = [NSMutableDictionary dictionary];
    gReady = [NSMutableDictionary dictionary];
    gDone = [NSMutableSet set];
    gWaiting = [NSMutableSet set];
    // Containers only redirect when every piece is present; otherwise the
    // daemon runs untouched (and okctl still manages container state).
    BOOL core = OKHas("MCMContainerClassCache", @selector(cacheEntryForIdentifier:), "@")
        && OKHas("MCMContainerClassCache", @selector(setCacheEntry:forIdentifier:), "@")
        && OKHas("MCMContainerClassCache", @selector(setCacheEntry:forIdentifier:writeThrough:), "@")
        && OKHas("MCMContainerCache", @selector(entryForContainerIdentity:error:), "@")
        && OKHas("MCMContainerCache", @selector(_concurrent_setSandboxContainerMappingForUserIdentity:identifier:containerClass:url:), "B")
        && OKHas("MCMContainerClassCache", @selector(containerClass), "Q");
    BOOL set16 = class_getInstanceMethod(objc_getClass("MCMContainerClassCache"), @selector(_setEntry:forIdentifier:writeThrough:)) != NULL;
    BOOL set18 = class_getInstanceMethod(objc_getClass("MCMContainerClassCache"), @selector(_setEntry:forIdentifier:containerPath:writeThrough:replace:)) != NULL;
    if (!core || !(set16 || set18)) { os_log_error(gLog, "OKContainers disabled: containermanagerd API not recognised"); return; }
    OKReload();
    OKHookCommands();
    %init(Core);
    %init(CoreCache);
    if (set16) %init(SetEntry16);
    if (set18) %init(SetEntry18);
    int token;
    notify_register_dispatch(OK_NOTIFY_CONT_CHANGED, &token, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(int t) { OKReload(); });
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(int t) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ OKReload(); });
    });
    os_log(gLog, "OKContainers loaded in containermanagerd");
}
