// Shared per-app container state.
//
// /var/jb/var/mobile/Library/OkasiKit/containers.plist
// {
//   apps = {
//     "com.example.app" = {
//       active = "<container id>" | "";          // "" = the app's original container, Default
//       containers = ( { id = "<uuid>"; name = "Work"; created = 1; deleted = 0; path = "/private/var/mobile/Containers/Data/Application/<uuid>";
//                        store = "<uuid>";       // where its data is, once that's no longer the id (temporary containers get a new one)
//                        temp = 1; fresh = 1;    // erased when the app closes; nothing in it yet
//                        own = 1;                // its own identity and keychain (Tweaks/OKIdentity)
//                        lock = 1;               // asks for Touch ID, Face ID or the passcode
//                        net = { kind; server; rev; } | { error; }; }, ... );   // its VPN or proxy (Tools/okctl/net.m)
//       def = { lock; net; };                    // the same for Default
//       trash = ( "<store>", ... );              // okctl still has to erase these
//     };
//   };
// }
//
// SpringBoard edits names, active and deleted flags (and makes a Home Screen
// icon for every container), then posts
// OK_NOTIFY_CONT_REQUEST. okctl (root) creates and destroys the backing
// MobileContainerManager containers, flushes cfprefsd and posts
// OK_NOTIFY_CONT_CHANGED. The containermanagerd hook only reads this file, and
// says per app when a switch is in place (OKReadyName).
#pragma once
#import "OKPrefs.h"
#include <stdio.h>
#include <unistd.h>

static inline NSString *OKAltIdentifier(NSString *cid) { return [OK_ALT_PREFIX stringByAppendingString:cid]; }

// containermanagerd sets this notification's state to the OKReadyValue of the
// container it now opens the app with; 0 means it hasn't said.
static inline NSString *OKReadyName(NSString *bid) { return [@"com.okasi.okasikit/container-ready." stringByAppendingString:bid]; }
static inline uint64_t OKReadyValue(NSString *cid) {
    if (!cid.length) return 1;   // Default
    uint64_t h = 14695981039346656037ull;   // FNV-1a
    for (const char *p = cid.UTF8String; *p; p++) h = (h ^ (uint8_t)*p) * 1099511628211ull;
    return h | 2;
}

// The same from okctl's network part (Tools/okctl/net.m): the connection it now holds the app to.
static inline NSString *OKNetReadyName(NSString *bid) { return [@"com.okasi.okasikit/container-net." stringByAppendingString:bid]; }
static inline uint64_t OKNetReadyValue(NSString *netID, NSDictionary *net) {
    return net ? OKReadyValue([NSString stringWithFormat:@"%@#%@", netID, net[@"rev"]]) : 1;
}

// A locked container: 1 when it may be shown, 2 when that was refused, 0 otherwise. The app sets it back
// to 0 when it leaves the screen, SpringBoard when it closes.
static inline NSString *OKUnlockedName(NSString *bid) { return [@"com.okasi.okasikit/container-unlocked." stringByAppendingString:bid]; }
#define OK_NOTIFY_CONT_UNLOCK "com.okasi.okasikit/container-unlock"   // an app asks SpringBoard; the state is the OKReadyValue of its bundle id

// Where a container's data is.
static inline NSString *OKStore(NSDictionary *c) { return [c[@"store"] length] ? c[@"store"] : c[@"id"]; }

// The settings of a container of this app ("" is Default); nil if there's no such container.
static inline NSDictionary *OKContainer(NSDictionary *app, NSString *cid) {
    if (!cid.length) return app[@"def"] ?: @{};
    for (NSDictionary *c in app[@"containers"]) if ([c[@"id"] isEqual:cid] && ![c[@"deleted"] boolValue]) return c;
    return nil;
}

// A container with its own identity (Tweaks/OKIdentity) keeps its app group files in a folder of its own
// inside each group, and its keychain items carry a mark: 'O' and 24 bits of its store's hash.
#define OK_GROUP_DIR "Library/OkasiKit"
static inline uint64_t OKReadyValue(NSString *cid);
static inline int OKKeychainMark(NSString *store) { return 0x4F000000 | (int)((OKReadyValue(store) >> 8) & 0xFFFFFF); }

// Give a temporary container empty data; okctl makes it and erases the old.
static inline void OKRenew(NSMutableDictionary *app, NSMutableDictionary *c) {
    if ([c[@"created"] boolValue]) app[@"trash"] = [(app[@"trash"] ?: @[]) arrayByAddingObject:OKStore(c)];
    c[@"store"] = NSUUID.UUID.UUIDString;
    c[@"created"] = @NO;
    c[@"fresh"] = @YES;
    [c removeObjectForKey:@"path"];
}

#define OK_NET_DROP_DIR   OK_CONTAINERS_DIR @"/net"                   // where Settings leaves a new connection for okctl
#define OK_NOTIFY_NET_CHECK   "com.okasi.okasikit/net-check"          // look at <id>.check there, answer in <id>.result
#define OK_NOTIFY_NET_CHECKED "com.okasi.okasikit/net-checked"

// Hand okctl a connection: a proxy's address or a WireGuard configuration, empty for none.
static inline BOOL OKNetDrop(NSString *netID, NSData *config) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:OK_NET_DROP_DIR withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
    if (getuid() == 0) lchown(OK_NET_DROP_DIR.fileSystemRepresentation, 501, 501);
    NSString *to = [OK_NET_DROP_DIR stringByAppendingPathComponent:[netID stringByAppendingString:@".new"]], *tmp = [to stringByAppendingString:@".tmp"];
    return [fm createFileAtPath:tmp contents:config attributes:@{ NSFilePosixPermissions: @0600 }] && rename(tmp.fileSystemRepresentation, to.fileSystemRepresentation) == 0;
}

// The name of a container's connection. Default has none of its own, so it goes by the app.
static inline NSString *OKNetID(NSString *bid, NSString *cid) { return cid.length ? cid : [@"default-" stringByAppendingString:bid]; }
static inline BOOL OKNetHas(NSDictionary *c) { return [c[@"net"] isKindOfClass:NSDictionary.class] && [c[@"net"][@"kind"] length]; }
static inline BOOL OKNetUsed(NSDictionary *app) {
    if (OKNetHas(app[@"def"])) return YES;
    for (NSDictionary *c in app[@"containers"]) if (OKNetHas(c)) return YES;
    return NO;
}

// Everything running as mobile can write the file, and root makes paths out of these.
static inline BOOL OKIsStore(id v) { return [v isKindOfClass:NSString.class] && [[NSUUID alloc] initWithUUIDString:v] != nil; }

// What a container or Default may say, without values of another kind.
static inline NSMutableDictionary *OKContainerChecked(NSDictionary *c) {
    NSMutableDictionary *m = [c mutableCopy];
    for (NSString *k in @[ @"name", @"path" ]) if (m[k] && ![m[k] isKindOfClass:NSString.class]) [m removeObjectForKey:k];
    if (m[@"store"] && !OKIsStore(m[@"store"])) [m removeObjectForKey:@"store"];
    for (NSString *k in @[ @"created", @"deleted", @"temp", @"fresh", @"own", @"lock", @"shown" ]) if (m[k] && ![m[k] isKindOfClass:NSNumber.class]) [m removeObjectForKey:k];
    NSDictionary *net = m[@"net"];
    BOOL good = [net isKindOfClass:NSDictionary.class];
    if (good) for (id k in net) if (![net[k] isKindOfClass:NSString.class]) good = NO;
    if (net && !good) [m removeObjectForKey:@"net"];
    return m;
}

static inline NSMutableDictionary *OKContainersLoad(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:OK_CONTAINERS_PATH];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSDictionary *apps = [d[@"apps"] isKindOfClass:[NSDictionary class]] ? d[@"apps"] : @{};
    NSMutableDictionary *mapps = [NSMutableDictionary dictionary];
    for (NSString *bid in apps) {
        NSDictionary *a = apps[bid];
        if (![a isKindOfClass:[NSDictionary class]]) continue;
        NSMutableArray *cs = [NSMutableArray array];
        for (NSDictionary *c in ([a[@"containers"] isKindOfClass:[NSArray class]] ? a[@"containers"] : @[]))
            if ([c isKindOfClass:[NSDictionary class]] && OKIsStore(c[@"id"])) [cs addObject:OKContainerChecked(c)];
        NSMutableDictionary *app = [@{ @"active": [a[@"active"] isKindOfClass:[NSString class]] ? a[@"active"] : @"", @"containers": cs } mutableCopy];
        if ([a[@"def"] isKindOfClass:NSDictionary.class] && [a[@"def"] count]) app[@"def"] = OKContainerChecked(a[@"def"]);
        NSMutableArray *trash = [NSMutableArray array];
        for (id s in [a[@"trash"] isKindOfClass:NSArray.class] ? a[@"trash"] : @[]) if (OKIsStore(s)) [trash addObject:s];
        if (trash.count) app[@"trash"] = trash;
        mapps[bid] = app;
    }
    m[@"apps"] = mapps;
    return m;
}

static inline BOOL OKContainersSave(NSDictionary *state) {
    [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions: @0755, NSFileOwnerAccountName: @"mobile", NSFileGroupOwnerAccountName: @"mobile" } error:nil];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToFile:OK_CONTAINERS_PATH atomically:YES]) return NO;
    if (getuid() == 0) lchown(OK_CONTAINERS_PATH.fileSystemRepresentation, 501, 501);
    return YES;
}

// bundle id -> alternate MCM identifier, for apps whose active container is
// an alternate one that okctl has finished creating.
static inline NSDictionary<NSString *, NSString *> *OKContainersActiveMap(NSDictionary *state) {
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSDictionary *apps = state[@"apps"];
    for (NSString *bid in apps) {
        NSString *active = apps[bid][@"active"];
        if (!active.length) continue;
        for (NSDictionary *c in apps[bid][@"containers"])
            if ([c[@"id"] isEqual:active] && [c[@"created"] boolValue] && ![c[@"deleted"] boolValue]) map[bid] = OKAltIdentifier(OKStore(c));
    }
    return map;
}

// bundle id -> data container path of the active alternate container.
static inline NSDictionary<NSString *, NSString *> *OKContainersActivePaths(NSDictionary *state) {
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSDictionary *apps = state[@"apps"];
    for (NSString *bid in apps) {
        NSString *active = apps[bid][@"active"];
        if (!active.length) continue;
        for (NSDictionary *c in apps[bid][@"containers"])
            if ([c[@"id"] isEqual:active] && [c[@"created"] boolValue] && ![c[@"deleted"] boolValue] && [c[@"path"] length]) map[bid] = c[@"path"];
    }
    return map;
}
