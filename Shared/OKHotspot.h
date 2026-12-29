// Devices on the hotspot: what Settings, okctl, the dashboard and hsdevices (Tools/hotspot/hsdevices.m) agree on.
//
// OK_HSRULES_PATH, by MAC address, edited by whoever has something to change:
//   name = "TV"; block = 1; down = 5000; up = 1000 (kbit/s); limit = 2048 (MB) per period = "day" | "month";
//   vpn = "on" | "off"; over = "<day or month>" (may go past its limit until then)
// OK_HSUSAGE_PATH, written by hsdevices only:
//   on; updated; devices = { <MAC> = { ip; name; up, down (bytes/s); day, dayUp, dayDown; month, monthUp, monthDown (bytes);
//   seen; here; why = "you" | "limit" | "new" (blocked) } }
#pragma once
#import "OKPrefs.h"
#include <notify.h>

#define OK_HSRULES_PATH    OK_CONTAINERS_DIR @"/hotspot-rules.plist"
#define OK_HSUSAGE_PATH    OK_CONTAINERS_DIR @"/hotspot-usage.plist"
#define OK_DEVICES_PATH    OK_CONTAINERS_DIR @"/hotspot-devices.plist"     // what each device is, from okasikit-identify
#define OK_HSVPN_PATH      @"/var/jb/var/lib/okasikit/hotspot-vpn"         // for pftun: "except" or "only", then an address per line
#define OK_NOTIFY_HSRULES  "com.okasi.okasikit/hotspot-rules"              // the rules changed
#define OK_NOTIFY_HSWATCH  "com.okasi.okasikit/hotspot-watch"              // someone is looking: keep the numbers fresh for OK_HSWATCH seconds
#define OK_NOTIFY_HSUSAGE  "com.okasi.okasikit/hotspot-usage"              // fresh numbers
#define OK_NOTIFY_HSJOINED "com.okasi.okasikit/hotspot-joined"             // a device okctl should identify
#define OK_HSWATCH 12

static inline NSMutableDictionary *OKHSRules(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:OK_HSRULES_PATH];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *mac in d) if ([d[mac] isKindOfClass:NSDictionary.class]) m[mac] = [d[mac] mutableCopy];
    return m;
}

static inline BOOL OKHSEdit(NSString *mac, void (^change)(NSMutableDictionary *rule)) {
    NSMutableDictionary *all = OKHSRules(), *r = all[mac] ?: [NSMutableDictionary dictionary];
    change(r);
    if (r.count) all[mac] = r; else [all removeObjectForKey:mac];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToFile:OK_HSRULES_PATH atomically:YES]) return NO;
    if (getuid() == 0) lchown(OK_HSRULES_PATH.fileSystemRepresentation, 501, 501);
    notify_post(OK_NOTIFY_HSRULES);
    return YES;
}

// "2026-12-27" or "2026-12".
static inline NSString *OKHSPeriod(NSString *period) {
    time_t now = time(NULL);
    struct tm t;
    char s[16];
    strftime(s, sizeof s, [period isEqual:@"month"] ? "%Y-%m" : "%Y-%m-%d", localtime_r(&now, &t));
    return @(s);
}

static inline double OKHSNumber(id v) { return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : 0; }

// What the device used this day or month.
static inline double OKHSUsed(NSDictionary *use, NSString *period) {
    BOOL month = [period isEqual:@"month"];
    if (![use[month ? @"month" : @"day"] isEqual:OKHSPeriod(period)]) return 0;
    return month ? OKHSNumber(use[@"monthUp"]) + OKHSNumber(use[@"monthDown"]) : OKHSNumber(use[@"dayUp"]) + OKHSNumber(use[@"dayDown"]);
}

// The user's name for it, the one it gave when joining, or what okctl worked out.
static inline NSString *OKHSName(NSDictionary *rule, NSDictionary *use, NSDictionary *known) {
    NSDictionary *info = [known[@"info"] isKindOfClass:NSDictionary.class] ? known[@"info"] : @{};
    for (id n in @[ rule[@"name"] ?: @"", use[@"name"] ?: @"", info[@"name"] ?: @"" ]) if ([n isKindOfClass:NSString.class] && [n length]) return n;
    return @"Unknown Device";
}
