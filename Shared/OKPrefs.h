// OkasiKit shared settings access. Used by every component (tweaks run in
// processes owned by mobile and by root, sandboxed and not).
//
// The Settings pane and `okctl set` write each change twice: through cfprefsd
// (so the pane shows it) and synchronously into OK_SETTINGS_PATH, which is
// what everything reads. cfprefsd flushes its plist late, and on Dopamine it
// stores it under /var/jb for some clients and /var/mobile for others, so the
// cfprefsd plist is only a fallback for installs that predate the mirror.
#pragma once
#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <unistd.h>

#define OK_DOMAIN               @"com.okasi.okasikit"
#define OK_PREFS_PATH           @"/var/mobile/Library/Preferences/com.okasi.okasikit.plist"
// Dopamine's rootlesshooks make cfprefsd keep non-Apple domains under /var/jb,
// but not every process sees that redirect, so read whichever file is newer.
#define OK_PREFS_PATH_JB        @"/var/jb/var/mobile/Library/Preferences/com.okasi.okasikit.plist"
#define OK_NOTIFY_APPLY         "com.okasi.okasikit/apply"
#define OK_NOTIFY_CONT_REQUEST  "com.okasi.okasikit/containers-request"
#define OK_NOTIFY_CONT_CHANGED  "com.okasi.okasikit/containers-changed"
// Under /var/jb so sandboxed daemons (containermanagerd) can read it.
#define OK_CONTAINERS_DIR       @"/var/jb/var/mobile/Library/OkasiKit"
#define OK_CONTAINERS_PATH      @"/var/jb/var/mobile/Library/OkasiKit/containers.plist"
#define OK_ALT_PREFIX           @"com.okasi.okasikit.container."
#define OK_NOTIFY_CLEAN         "com.okasi.okasikit/clean"
#define OK_NOTIFY_CLEAN_DONE    "com.okasi.okasikit/clean-done"
#define OK_BATTERY_PATH         @"/var/jb/var/mobile/Library/OkasiKit/battery.plist"
#define OK_FEATURES_PATH        @"/var/jb/var/mobile/Library/OkasiKit/features.plist"
#define OK_CLEAN_PATH           @"/var/jb/var/mobile/Library/OkasiKit/clean.plist"
#define OK_SETTINGS_PATH        @"/var/jb/var/mobile/Library/OkasiKit/settings.plist"
// Remote Access: okctl writes Tailscale's state here for the pane.
#define OK_TAILSCALE_PATH       @"/var/jb/var/mobile/Library/OkasiKit/tailscale.plist"
#define OK_NOTIFY_TS_REFRESH    "com.okasi.okasikit/tailscale-refresh"
#define OK_NOTIFY_TS_LOGIN      "com.okasi.okasikit/tailscale-login"
#define OK_NOTIFY_TS_LOGOUT     "com.okasi.okasikit/tailscale-logout"
#define OK_NOTIFY_TS_CHANGED    "com.okasi.okasikit/tailscale-changed"

// Defaults for every key. Anything not listed defaults to NO / nil.
static inline NSDictionary *OKDefaults(void) {
    return @{
        @"hotspotKeepAwake": @YES,
        @"hotspotVPN": @YES,
        @"hotspotProxy": @NO,
        @"tailscaleEnabled": @NO,       // Remote Access through Tailscale
        @"tailscaleShareHotspot": @YES, // offer the hotspot's network to the tailnet
        @"hideOTABadge": @YES,
        @"blockOTA": @YES,
        @"perfEnabled": @NO,
        @"storeSpoofMode": @1,          // 0 off, 1 downloads from the Versions list, 2 all purchases
        @"storeSpoofVersion": @"27.2",
        @"allowNewerApps": @YES,
        @"spoofVersionInApps": @YES,
        @"compatMissingAPIs": @YES,     // add the iOS 17 API newer apps need (iOS 16)
        @"containersEnabled": @YES,
        @"patchBrotli": @YES,           // fixed Brotli decoding in every app (CVE-2026-111497)
        @"patchCertChain": @YES,        // refuse TLS chains with a certificate Security can't read (CVE-2026-114015)
        @"patchBackup": @YES,           // backups don't open iMessage attachments as databases (CVE-2026-145459)
        // Look & feel (SpringBoard)
        @"animSpeed": @1.0,             // 1, 1.5, 2, 2.5 (OK_MAX_SPEED)
        @"animInApps": @YES,
        @"themingEnabled": @NO,         // Anemone-style icon themes
        @"themes": @[],                 // enabled theme names, highest priority first            // apply animSpeed inside apps too
        @"animNoFlyIn": @NO,
        @"animNoJiggle": @NO,
        @"tvLock": @NO,
        @"popOutButtons": @NO,
        @"bannerTint": @NO,
        @"bannerTintStrength": @0.35,
        @"bannerBorder": @NO,
        @"ccWifiOff": @NO,
        @"ccBluetoothOff": @NO,
        @"keepAliveEnabled": @YES,
        @"keepAliveApps": @[],
        // System (okctl)
        @"chargeLimitEnabled": @NO,
        @"chargeLimit": @80,
        @"chargeSound": @YES,           // the chime when charging starts
        @"chargeNoPause": @YES,         // turn off iOS's Optimised / Clean Energy charging holds
        @"wirelessCurrent": @0,         // wireless charging current held on average, mA (0 full speed)
        @"magsafeAnimation": @2,        // MagSafe charging ring: 0 off, 1 wireless (Qi) only, 2 every charger
        @"skipLockScreen": @NO,         // wake straight to the Home Screen
        @"classicLock": @NO,            // the iOS 6 Lock Screen, with slide to unlock
        @"homeTorch": @NO,              // hold Home on the Lock Screen for the flashlight
        @"autoLowPower": @NO,           // Low Power Mode after 5 min idle / 30 s locked, off when used again
        @"cleanAppCaches": @YES,
        @"cleanLogs": @YES,
        @"cleanAptCache": @YES,
        @"cleanTmp": @YES,
    };
}

// What cfprefsd has, for migrating to the mirror.
static inline NSDictionary *OKReadLegacyPrefs(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSDictionary *file = nil;
    NSDate *newest = nil;
    for (NSString *path in @[OK_PREFS_PATH_JB, OK_PREFS_PATH]) {
        NSDate *m = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL].fileModificationDate;
        NSDictionary *pl = m ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
        if (pl && (!newest || [m compare:newest] == NSOrderedDescending)) { file = pl; newest = m; }
    }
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

// Fastest Animation Speed; older settings may hold 3, which counts as this.
#define OK_MAX_SPEED 2.5

static inline NSDictionary *OKReadPrefs(void) {
    NSMutableDictionary *d = [OKDefaults() mutableCopy];
    NSDictionary *mirror = [NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH];
    [d addEntriesFromDictionary:mirror ?: OKReadLegacyPrefs()];
    return d;
}

// Record one change in the mirror (atomically, before anyone is notified).
static inline BOOL OKWriteSetting(NSString *key, id value) {
    NSMutableDictionary *m = [([NSDictionary dictionaryWithContentsOfFile:OK_SETTINGS_PATH] ?: OKReadLegacyPrefs()) mutableCopy];
    if (value) m[key] = value; else [m removeObjectForKey:key];
    // Settings (mobile) and okctl (root) both write here: the folder must be
    // mobile's, or Settings can't save into it.
    [[NSFileManager defaultManager] createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions: @0755, NSFileOwnerAccountName: @"mobile", NSFileGroupOwnerAccountName: @"mobile" } error:nil];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:m format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToFile:OK_SETTINGS_PATH atomically:YES]) return NO;
    if (getuid() == 0) chown(OK_SETTINGS_PATH.fileSystemRepresentation, 501, 501);
    chmod(OK_SETTINGS_PATH.fileSystemRepresentation, 0644);
    return YES;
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
