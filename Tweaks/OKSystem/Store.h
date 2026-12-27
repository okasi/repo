// Shared by the App Store (Store.x) and appstored (Tweak.x).
#pragma once
#import "../../Shared/OKPrefs.h"

// A download from the Versions list carries the iOS to report for it; appstored takes this off before sending.
#define OK_STORE_HEADER @"X-OkasiKit-iOS"

// The iOS version Apple is told, or nil when spoofing is off.
static inline NSString *OKStoreVersion(NSDictionary *prefs) {
    if (OKInt(prefs, @"storeSpoofMode") == 0) return nil;
    // Some keyboards only offer a decimal comma.
    NSString *v = [[prefs[@"storeSpoofVersion"] description] stringByReplacingOccurrencesOfString:@"," withString:@"."];
    return [v rangeOfString:@"^[0-9]+(\\.[0-9]+)*$" options:NSRegularExpressionSearch].location == NSNotFound ? OKDefaults()[@"storeSpoofVersion"] : v;
}
