// A keychain per container. iOS keeps one for the whole app, so items of a container with its own identity are
// marked: their service (generic passwords), security domain (internet passwords) or application tag (keys)
// begins with the container's tag, which also keeps equal items of two containers apart, and their creator
// code is OKKeychainMark, which finds them all again. The app never sees either.
//
// Everywhere else in the app, a request that names no service would come across those marked items. "Delete all
// passwords", which many apps do on their first start, would then sign the other containers out. Such requests
// are carried out item by item, without the marked ones.
#import "Identity.h"
#import <Security/Security.h>
#import <substrate.h>
#import "../../Shared/OKContainersState.h"

#define K(x) ((__bridge id)(x))
#define TAG "okc-"      // then 8 characters and a dot
#define TAG_LENGTH 13

static OSStatus (*oAdd)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*oCopy)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*oUpdate)(CFDictionaryRef, CFDictionaryRef);
static OSStatus (*oDelete)(CFDictionaryRef);
static NSString *kTag;
static NSNumber *kMark;

// Which attribute carries the tag; nil for what isn't separated (certificates, or no class).
static id KField(NSDictionary *q) {
    id cls = q[K(kSecClass)], ref = q[K(kSecValueRef)];
    if (!cls && ref && CFGetTypeID((__bridge CFTypeRef)ref) == SecKeyGetTypeID()) cls = K(kSecClassKey);
    if ([cls isEqual:K(kSecClassGenericPassword)]) return K(kSecAttrService);
    if ([cls isEqual:K(kSecClassInternetPassword)]) return K(kSecAttrSecurityDomain);
    if ([cls isEqual:K(kSecClassKey)]) return K(kSecAttrApplicationTag);
    return nil;
}

static BOOL KTagged(id v) {
    if ([v isKindOfClass:NSString.class]) return [v length] >= TAG_LENGTH && [v hasPrefix:@TAG] && [v characterAtIndex:TAG_LENGTH - 1] == '.';
    if ([v isKindOfClass:NSData.class]) return [v length] >= TAG_LENGTH && !memcmp([v bytes], TAG, strlen(TAG)) && ((const char *)[v bytes])[TAG_LENGTH - 1] == '.';
    return NO;
}

static id KPut(id field, id value) {
    if ([field isEqual:K(kSecAttrApplicationTag)]) {
        NSMutableData *d = [[kTag dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
        if ([value isKindOfClass:NSData.class]) [d appendData:value];
        else if ([value isKindOfClass:NSString.class]) [d appendData:[value dataUsingEncoding:NSUTF8StringEncoding]];
        return d;
    }
    if ([value isKindOfClass:NSData.class]) value = [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding];
    return [kTag stringByAppendingString:[value isKindOfClass:NSString.class] ? value : @""];
}

// Names one item outright.
static BOOL KByReference(NSDictionary *q) { return q[K(kSecValuePersistentRef)] || q[K(kSecMatchItemList)] || q[K(kSecValueRef)]; }

// Results as the app expects them.
static id KClean(id r) {
    if ([r isKindOfClass:NSArray.class]) {
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:[r count]];
        for (id x in r) [a addObject:KClean(x)];
        return a;
    }
    if (![r isKindOfClass:NSDictionary.class]) return r;
    NSMutableDictionary *d = [r mutableCopy];
    for (id f in @[ K(kSecAttrService), K(kSecAttrSecurityDomain), K(kSecAttrApplicationTag) ]) {
        if (!KTagged(d[f])) continue;
        if ([d[f] isKindOfClass:NSString.class]) d[f] = [d[f] substringFromIndex:TAG_LENGTH];
        else d[f] = [d[f] subdataWithRange:NSMakeRange(TAG_LENGTH, [d[f] length] - TAG_LENGTH)];
        if (![d[f] length]) [d removeObjectForKey:f];
        [d removeObjectForKey:K(kSecAttrCreator)];
    }
    return d;
}

#pragma mark - In a container with its own identity

static NSMutableDictionary *KQuery(NSDictionary *q) {
    id f = KField(q);
    if (!f || KByReference(q)) return nil;
    NSMutableDictionary *m = [q mutableCopy];
    if (q[f]) m[f] = KPut(f, q[f]);
    m[K(kSecAttrCreator)] = kMark;
    if (m[K(kSecAttrSynchronizable)]) m[K(kSecAttrSynchronizable)] = K(kSecAttrSynchronizableAny);   // see KAdd
    return m;
}

static OSStatus KAdd(CFDictionaryRef q, CFTypeRef *out) {
    @autoreleasepool {
        NSDictionary *d = (__bridge NSDictionary *)q;
        id f = d ? KField(d) : nil;
        if (!f) return oAdd(q, out);
        NSMutableDictionary *m = [d mutableCopy];
        m[f] = KPut(f, d[f]);
        m[K(kSecAttrCreator)] = kMark;
        [m removeObjectForKey:K(kSecAttrSynchronizable)];   // stays on this phone, out of iCloud Keychain
        CFTypeRef r = NULL;
        OSStatus s = oAdd((__bridge CFDictionaryRef)m, out ? &r : NULL);
        if (out) *out = r ? CFBridgingRetain(KClean(CFBridgingRelease(r))) : NULL;
        return s;
    }
}

static OSStatus KCopy(CFDictionaryRef q, CFTypeRef *out) {
    @autoreleasepool {
        NSDictionary *m = q ? KQuery((__bridge NSDictionary *)q) : nil;
        CFTypeRef r = NULL;
        OSStatus s = oCopy(m ? (__bridge CFDictionaryRef)m : q, out ? &r : NULL);
        if (out) *out = r ? CFBridgingRetain(KClean(CFBridgingRelease(r))) : NULL;
        return s;
    }
}

static OSStatus KUpdate(CFDictionaryRef q, CFDictionaryRef to) {
    @autoreleasepool {
        NSDictionary *m = q ? KQuery((__bridge NSDictionary *)q) : nil;
        if (!m || !to) return oUpdate(q, to);
        NSMutableDictionary *t = [(__bridge NSDictionary *)to mutableCopy];
        id f = KField(m);
        if (t[f]) t[f] = KPut(f, t[f]);
        [t removeObjectForKey:K(kSecAttrCreator)];
        [t removeObjectForKey:K(kSecAttrSynchronizable)];
        return oUpdate((__bridge CFDictionaryRef)m, (__bridge CFDictionaryRef)t);
    }
}

static OSStatus KDelete(CFDictionaryRef q) {
    @autoreleasepool {
        NSDictionary *m = q ? KQuery((__bridge NSDictionary *)q) : nil;
        return oDelete(m ? (__bridge CFDictionaryRef)m : q);
    }
}

#pragma mark - Everywhere else in the app

// The items a request without a service is about, leaving out marked ones; nil when there's nothing to leave
// out, and the request can go ahead as it is. `failed`: they couldn't be listed, so nobody knows.
static NSArray<NSDictionary *> *KOthers(NSDictionary *q, OSStatus *failed) {
    *failed = errSecSuccess;
    id f = q ? KField(q) : nil;
    if (!f || q[f] || KByReference(q)) return nil;
    NSMutableDictionary *m = [q mutableCopy];
    [m removeObjectsForKeys:@[ K(kSecReturnData), K(kSecReturnRef) ]];
    m[K(kSecReturnAttributes)] = @YES;
    m[K(kSecReturnPersistentRef)] = @YES;
    m[K(kSecMatchLimit)] = K(kSecMatchLimitAll);
    CFTypeRef r = NULL;
    OSStatus s = oCopy((__bridge CFDictionaryRef)m, &r);
    if (s != errSecSuccess && s != errSecItemNotFound) *failed = s;
    if (s != errSecSuccess || !r) return nil;
    NSArray *all = CFBridgingRelease(r);
    if (![all isKindOfClass:NSArray.class]) return nil;
    NSArray *others = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *i, id b) { return !KTagged(i[f]); }]];
    return others.count == all.count ? nil : others;
}

static NSMutableDictionary *KOne(NSDictionary *q, NSDictionary *item) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    m[K(kSecValuePersistentRef)] = item[K(kSecValuePersistentRef)];
    for (id k in @[ K(kSecReturnAttributes), K(kSecReturnData), K(kSecReturnRef), K(kSecReturnPersistentRef), K(kSecUseAuthenticationContext), K(kSecUseAuthenticationUI) ])
        if (q[k]) m[k] = q[k];
    return m;
}

static OSStatus GCopy(CFDictionaryRef q, CFTypeRef *out) {
    @autoreleasepool {
        NSDictionary *d = (__bridge NSDictionary *)q;
        OSStatus failed;
        NSArray *items = KOthers(d, &failed);   // reading: iOS gives its own error then
        if (!items) return oCopy(q, out);
        if (!items.count) return errSecItemNotFound;
        id limit = d[K(kSecMatchLimit)];
        NSUInteger max = [limit isEqual:K(kSecMatchLimitAll)] ? NSUIntegerMax : [limit isKindOfClass:NSNumber.class] ? [limit unsignedIntegerValue] : 1;
        BOOL one = !limit || [limit isEqual:K(kSecMatchLimitOne)];
        NSMutableArray *found = [NSMutableArray array];
        OSStatus last = errSecItemNotFound;
        for (NSDictionary *i in items) {
            CFTypeRef r = NULL;
            last = oCopy((__bridge CFDictionaryRef)KOne(d, i), out ? &r : NULL);
            if (one) { if (out) *out = r; return last; }
            if (last != errSecSuccess) { if (r) CFRelease(r); return last; }   // as iOS does when one of them can't be read
            if (r) [found addObject:CFBridgingRelease(r)];
            if (found.count >= max) break;
        }
        if (out) *out = CFBridgingRetain(found);
        return errSecSuccess;
    }
}

static OSStatus GEach(NSArray *items, OSStatus (^act)(CFDictionaryRef one)) {
    if (!items.count) return errSecItemNotFound;
    OSStatus result = errSecSuccess;
    for (NSDictionary *i in items) {
        OSStatus s = act((__bridge CFDictionaryRef)@{ K(kSecValuePersistentRef): i[K(kSecValuePersistentRef)] });
        if (s != errSecSuccess) result = s;
    }
    return result;
}

static OSStatus GUpdate(CFDictionaryRef q, CFDictionaryRef to) {
    @autoreleasepool {
        OSStatus failed;
        NSArray *items = KOthers((__bridge NSDictionary *)q, &failed);
        if (failed) return failed;   // it could change another container's
        return items ? GEach(items, ^(CFDictionaryRef one) { return oUpdate(one, to); }) : oUpdate(q, to);
    }
}

static OSStatus GDelete(CFDictionaryRef q) {
    @autoreleasepool {
        OSStatus failed;
        NSArray *items = KOthers((__bridge NSDictionary *)q, &failed);
        if (failed) return failed;   // it could delete another container's
        return items ? GEach(items, ^(CFDictionaryRef one) { return oDelete(one); }) : oDelete(q);
    }
}

void OKKeychainInit(NSString *store) {
    if (store) {
        kTag = [NSString stringWithFormat:@TAG "%08x.", (unsigned)(OKReadyValue(store) >> 32)];
        kMark = @(OKKeychainMark(store));
        MSHookFunction((void *)SecItemAdd, (void *)KAdd, (void **)&oAdd);
        MSHookFunction((void *)SecItemCopyMatching, (void *)KCopy, (void **)&oCopy);
        MSHookFunction((void *)SecItemUpdate, (void *)KUpdate, (void **)&oUpdate);
        MSHookFunction((void *)SecItemDelete, (void *)KDelete, (void **)&oDelete);
    } else {
        MSHookFunction((void *)SecItemCopyMatching, (void *)GCopy, (void **)&oCopy);
        MSHookFunction((void *)SecItemUpdate, (void *)GUpdate, (void **)&oUpdate);
        MSHookFunction((void *)SecItemDelete, (void *)GDelete, (void **)&oDelete);
    }
}
