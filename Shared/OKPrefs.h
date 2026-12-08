// OkasiKit shared settings access. Used by every component (tweaks run in
// processes owned by mobile and by root, sandboxed and not), so values are
// read from the plist file first and from cfprefsd (user "mobile") second.
#pragma once
#import <Foundation/Foundation.h>

#define OK_DOMAIN               @"com.okasi.okasikit"
#define OK_PREFS_PATH           @"/var/mobile/Library/Preferences/com.okasi.okasikit.plist"
#define OK_NOTIFY_APPLY         "com.okasi.okasikit/apply"
#define OK_NOTIFY_CONT_REQUEST  "com.okasi.okasikit/containers-request"
#define OK_NOTIFY_CONT_CHANGED  "com.okasi.okasikit/containers-changed"
// Under /var/jb so sandboxed daemons (containermanagerd) can read it.
#define OK_CONTAINERS_DIR       @"/var/jb/var/mobile/Library/OkasiKit"
#define OK_CONTAINERS_PATH      @"/var/jb/var/mobile/Library/OkasiKit/containers.plist"
#define OK_ALT_PREFIX           @"com.okasi.okasikit.container."

// Defaults for every key. Anything not listed defaults to NO / nil.
static inline NSDictionary *OKDefaults(void) {
    return @{
        @"hotspotKeepAwake": @YES,
        @"hotspotVPN": @YES,
        @"hotspotProxy": @NO,
        @"hideOTABadge": @YES,
        @"blockOTA": @YES,
        @"perfEnabled": @NO,
        @"storeSpoofMode": @1,          // 0 off, 1 MuffinStore downloads, 2 all purchases
        @"storeSpoofVersion": @"18.7",
        @"allowNewerApps": @YES,
        @"spoofVersionInApps": @NO,
        @"containersEnabled": @YES,
    };
}

static inline NSDictionary *OKReadPrefs(void) {
    NSMutableDictionary *d = [OKDefaults() mutableCopy];
    NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:OK_PREFS_PATH];
    if (file) {
        [d addEntriesFromDictionary:file];
    } else {
        CFArrayRef keys = CFPreferencesCopyKeyList((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
        if (keys) {
            CFDictionaryRef vals = CFPreferencesCopyMultiple(keys, (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
            if (vals) { [d addEntriesFromDictionary:(__bridge NSDictionary *)vals]; CFRelease(vals); }
            CFRelease(keys);
        }
    }
    return d;
}

static inline BOOL OKBool(NSDictionary *p, NSString *k) { id v = p[k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO; }
static inline NSInteger OKInt(NSDictionary *p, NSString *k) { id v = p[k]; return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0; }

// Performance services (from flylarb/iOS-Performance-Tweaks' list) and the OTA
// services. Applied by okctl with a non-persistent launchctl unload, so a
// reboot or turning the switch off restores them.
static inline NSArray<NSString *> *OKPerfServices(void) {
    return @[ @"com.apple.hangreporter", @"com.apple.analyticsd", @"com.apple.sysdiagnose_helper",
              @"com.apple.hangtracerd", @"com.apple.UsageTrackingAgent", @"com.apple.watchlistd",
              @"com.apple.spotlight.IndexAgent", @"com.apple.photoanalysisd", @"com.apple.suggestd" ];
}
static inline NSArray<NSString *> *OKOTAServices(void) {
    return @[ @"com.apple.softwareupdateservicesd", @"com.apple.mobile.softwareupdated", @"com.apple.OTATaskingAgent" ];
}
