// What a container with its own identity tells its app about the phone. All of it follows from the container's
// store id, so it stays the same for as long as the container's data does.
#pragma once
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonCrypto.h>

typedef struct { const char *machine, *board, *name; int from, to; } OKModel;   // iOS versions it runs

// iPhones with the same screen: an app lays itself out for the real one either way.
static const OKModel OKModels[][8] = {
    { { "iPhone10,1", "D20AP", "iPhone 8", 11, 16 }, { "iPhone10,4", "D201AP", "iPhone 8", 11, 16 }, { "iPhone12,8", "D79AP", "iPhone SE (2nd generation)", 13, 26 }, { "iPhone14,6", "D49AP", "iPhone SE (3rd generation)", 15, 26 } },
    { { "iPhone11,8", "N841AP", "iPhone XR", 12, 18 }, { "iPhone12,1", "N104AP", "iPhone 11", 13, 26 } },
    { { "iPhone10,3", "D22AP", "iPhone X", 11, 16 }, { "iPhone10,6", "D221AP", "iPhone X", 11, 16 }, { "iPhone11,2", "D321AP", "iPhone XS", 12, 18 }, { "iPhone12,3", "D421AP", "iPhone 11 Pro", 13, 26 } },
    { { "iPhone11,4", "D331AP", "iPhone XS Max", 12, 18 }, { "iPhone11,6", "D331pAP", "iPhone XS Max", 12, 18 }, { "iPhone12,5", "D431AP", "iPhone 11 Pro Max", 13, 26 } },
    { { "iPhone13,1", "D52gAP", "iPhone 12 mini", 14, 26 }, { "iPhone14,4", "D16AP", "iPhone 13 mini", 15, 26 } },
    { { "iPhone13,2", "D53gAP", "iPhone 12", 14, 26 }, { "iPhone13,3", "D53pAP", "iPhone 12 Pro", 14, 26 }, { "iPhone14,5", "D17AP", "iPhone 13", 15, 26 }, { "iPhone14,2", "D63AP", "iPhone 13 Pro", 15, 26 }, { "iPhone14,7", "D27AP", "iPhone 14", 16, 26 } },
    { { "iPhone13,4", "D54pAP", "iPhone 12 Pro Max", 14, 26 }, { "iPhone14,3", "D64AP", "iPhone 13 Pro Max", 15, 26 }, { "iPhone14,8", "D28AP", "iPhone 14 Plus", 16, 26 } },
    { { "iPhone15,2", "D73AP", "iPhone 14 Pro", 16, 26 }, { "iPhone15,4", "D37AP", "iPhone 15", 17, 26 }, { "iPhone16,1", "D83AP", "iPhone 15 Pro", 17, 26 }, { "iPhone17,3", "D47AP", "iPhone 16", 18, 26 } },
    { { "iPhone15,3", "D74AP", "iPhone 14 Pro Max", 16, 26 }, { "iPhone15,5", "D38AP", "iPhone 15 Plus", 17, 26 }, { "iPhone16,2", "D84AP", "iPhone 15 Pro Max", 17, 26 }, { "iPhone17,4", "D48AP", "iPhone 16 Plus", 18, 26 } },
};

static inline NSData *OKIdentityBytes(NSString *store, NSString *what) {
    NSData *d = [[NSString stringWithFormat:@"okasikit/%@/%@", what, store] dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *h = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h.mutableBytes);
    return h;
}

static inline NSUUID *OKIdentityUUID(NSString *store, NSString *what) {
    uint8_t b[16];
    memcpy(b, OKIdentityBytes(store, what).bytes, sizeof b);
    b[6] = (b[6] & 0x0F) | 0x40;   // a random UUID, like iOS's own
    b[8] = (b[8] & 0x3F) | 0x80;
    return [[NSUUID alloc] initWithUUIDBytes:b];
}

// The iOS version the model has to run. An app made for a newer iOS than this one is told it has that (OKApp), and
// an iPhone 8 with iOS 18 would stand out. From the app's own folder, so its extensions and Settings get the same.
static inline int OKIdentityIOS(NSString *app) {
    NSString *ios = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"][@"ProductVersion"];
    id min = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]][@"MinimumOSVersion"];
    return MAX(ios.intValue, [min isKindOfClass:NSString.class] ? [min intValue] : 0);
}

// NULL when this phone isn't in the list (iPads, for one); the app then sees the real model.
static inline const OKModel *OKIdentityModel(NSString *store, const char *real, int ios) {
    for (size_t g = 0; g < sizeof OKModels / sizeof *OKModels; g++) {
        const OKModel *fit[8];
        uint32_t n = 0;
        BOOL here = NO;
        for (int i = 0; i < 8 && OKModels[g][i].machine; i++) {
            const OKModel *m = &OKModels[g][i];
            here = here || !strcmp(m->machine, real);
            if (ios >= m->from && ios <= m->to) fit[n++] = m;
        }
        if (!here || !n) continue;
        uint32_t r;
        memcpy(&r, OKIdentityBytes(store, @"model").bytes, sizeof r);
        return fit[r % n];
    }
    return NULL;
}
