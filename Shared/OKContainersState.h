// Shared per-app container state.
//
// /var/jb/var/mobile/Library/OkasiKit/containers.plist
// {
//   apps = {
//     "com.example.app" = {
//       active = "<container id>" | "";          // "" = the app's original container
//       containers = ( { id = "<uuid>"; name = "Work"; created = 1; deleted = 0; path = "/private/var/mobile/Containers/Data/Application/<uuid>"; }, ... );
//     };
//   };
// }
//
// SpringBoard edits names, active and deleted flags, then posts
// OK_NOTIFY_CONT_REQUEST. okctl (root) creates and destroys the backing
// MobileContainerManager containers, flushes cfprefsd and posts
// OK_NOTIFY_CONT_CHANGED. The containermanagerd hook only reads this file.
#pragma once
#import "OKPrefs.h"

static inline NSString *OKAltIdentifier(NSString *cid) { return [OK_ALT_PREFIX stringByAppendingString:cid]; }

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
            if ([c isKindOfClass:[NSDictionary class]] && [c[@"id"] length]) [cs addObject:[c mutableCopy]];
        mapps[bid] = [@{ @"active": [a[@"active"] isKindOfClass:[NSString class]] ? a[@"active"] : @"", @"containers": cs } mutableCopy];
    }
    m[@"apps"] = mapps;
    return m;
}

static inline BOOL OKContainersSave(NSDictionary *state) {
    [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions: @0755, NSFileOwnerAccountName: @"mobile", NSFileGroupOwnerAccountName: @"mobile" } error:nil];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToFile:OK_CONTAINERS_PATH atomically:YES]) return NO;
    if (getuid() == 0) chown(OK_CONTAINERS_PATH.fileSystemRepresentation, 501, 501);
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
            if ([c[@"id"] isEqual:active] && [c[@"created"] boolValue] && ![c[@"deleted"] boolValue]) map[bid] = OKAltIdentifier(active);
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
