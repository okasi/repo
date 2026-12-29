#import "devices.h"
#import "../../Shared/OKHotspot.h"

static NSString *DBytes(double n) { return [NSByteCountFormatter stringFromByteCount:(long long)n countStyle:NSByteCountFormatterCountStyleFile]; }

static NSDictionary *DPlist(NSString *path) { return [NSDictionary dictionaryWithContentsOfFile:path] ?: @{}; }

// By MAC address, address on the hotspot, or name.
static NSString *DFind(NSString *what, NSDictionary *devices, NSDictionary *rules, NSDictionary *known) {
    NSMutableSet *all = [NSMutableSet setWithArray:devices.allKeys];
    [all addObjectsFromArray:rules.allKeys];
    NSMutableArray *named = [NSMutableArray array];
    for (NSString *mac in all) {
        if ([mac caseInsensitiveCompare:what] == NSOrderedSame) return mac;
        if ([devices[mac][@"here"] boolValue] && [devices[mac][@"ip"] isEqual:what]) return mac;
        if ([OKHSName(rules[mac], devices[mac], known[mac]) caseInsensitiveCompare:what] == NSOrderedSame) [named addObject:mac];
    }
    if (named.count == 1) return named[0];
    fprintf(stderr, named.count ? "%s: more than one device has this name, use its MAC address\n" : "%s: no such device (see okctl hotspot list)\n", what.UTF8String);
    return nil;
}

static int DList(NSDictionary *devices, NSDictionary *rules, NSDictionary *known, BOOL on) {
    if (!OKBool(OKReadPrefs(), @"hotspotDevices")) printf("Device Controls is off: okctl set hotspotDevices 1\n");
    else if (!on) printf("The hotspot is off.\n");
    NSMutableSet *all = [NSMutableSet setWithArray:devices.allKeys];
    [all addObjectsFromArray:rules.allKeys];
    for (NSString *mac in [all.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *u = devices[mac] ?: @{}, *r = rules[mac] ?: @{};
        BOOL here = [u[@"here"] boolValue];
        NSMutableArray *w = [NSMutableArray array];
        if ([r[@"block"] boolValue]) [w addObject:@"blocked"];
        else if (u[@"waiting"]) [w addObject:@"waiting to be allowed"];
        else if ([u[@"why"] isEqual:@"limit"]) [w addObject:@"blocked: data limit"];
        if (OKHSNumber(r[@"down"])) [w addObject:[NSString stringWithFormat:@"down %g Mbit/s", OKHSNumber(r[@"down"]) / 1000]];
        if (OKHSNumber(r[@"up"])) [w addObject:[NSString stringWithFormat:@"up %g Mbit/s", OKHSNumber(r[@"up"]) / 1000]];
        if (OKHSNumber(r[@"limit"])) [w addObject:[NSString stringWithFormat:@"%g GB a %@", OKHSNumber(r[@"limit"]) / 1000, [r[@"period"] isEqual:@"month"] ? @"month" : @"day"]];
        if (r[@"vpn"]) [w addObject:[@"VPN " stringByAppendingString:[r[@"vpn"] description]]];
        printf("%s  %-15s  %s\n    today %s, month %s%s%s%s\n", mac.UTF8String, here ? [u[@"ip"] description].UTF8String : "away", OKHSName(r, u, known[mac]).UTF8String,
               DBytes(OKHSUsed(u, @"day")).UTF8String, DBytes(OKHSUsed(u, @"month")).UTF8String,
               here ? [NSString stringWithFormat:@", now down %@/s up %@/s", DBytes(OKHSNumber(u[@"down"])), DBytes(OKHSNumber(u[@"up"]))].UTF8String : "",
               w.count ? "\n    " : "", [w componentsJoinedByString:@", "].UTF8String);
    }
    return 0;
}

static BOOL DNumber(const char *s, double max, double *out) {
    char *end = NULL;
    double v = strtod(s, &end);
    if (end == s || *end || !(v >= 0) || v > max) { fprintf(stderr, "%s: not a number from 0 to %g\n", s, max); return NO; }
    *out = v;
    return YES;
}

int OKDevicesCLI(int argc, char *argv[]) {
    NSString *sub = argc > 2 ? @(argv[2]) : @"list";
    NSDictionary *usage = DPlist(OK_HSUSAGE_PATH), *devices = [usage[@"devices"] isKindOfClass:NSDictionary.class] ? usage[@"devices"] : @{};
    NSDictionary *rules = OKHSRules(), *known = DPlist(OK_DEVICES_PATH);
    if ([sub isEqual:@"list"]) return DList(devices, rules, known, [usage[@"on"] boolValue]);

    void (^change)(NSMutableDictionary *) = nil;
    __block BOOL spent = NO;
    NSString *a = argc > 4 ? @(argv[4]) : nil;
    if ([sub isEqual:@"block"] && argc == 4) change = ^(NSMutableDictionary *r) { r[@"block"] = @YES; };
    else if ([sub isEqual:@"allow"] && argc == 4) {
        change = ^(NSMutableDictionary *r) { r[@"block"] = @NO; if (spent) r[@"over"] = OKHSPeriod(r[@"period"]); };
    } else if ([sub isEqual:@"speed"] && argc == 6) {
        double down, up;
        if (!DNumber(argv[4], 2000, &down) || !DNumber(argv[5], 2000, &up)) return 1;
        change = ^(NSMutableDictionary *r) {
            r[@"down"] = down > 0 ? @(MAX(8, lround(down * 1000))) : nil;
            r[@"up"] = up > 0 ? @(MAX(8, lround(up * 1000))) : nil;
        };
    } else if ([sub isEqual:@"data"] && [a isEqual:@"off"]) change = ^(NSMutableDictionary *r) { [r removeObjectsForKeys:@[ @"limit", @"period", @"over" ]]; };
    else if ([sub isEqual:@"data"] && argc == 6 && (!strcmp(argv[5], "day") || !strcmp(argv[5], "month"))) {
        double gb;
        NSString *period = @(argv[5]);
        if (!DNumber(argv[4], 100000, &gb)) return 1;
        if (gb < 0.001) { fprintf(stderr, "use off, or block\n"); return 1; }
        change = ^(NSMutableDictionary *r) { r[@"limit"] = @(lround(gb * 1000)); r[@"period"] = period; [r removeObjectForKey:@"over"]; };
    } else if ([sub isEqual:@"vpn"] && argc == 5 && [@[ @"on", @"off", @"auto" ] containsObject:a]) change = ^(NSMutableDictionary *r) { r[@"vpn"] = [a isEqual:@"auto"] ? nil : a; };
    else if ([sub isEqual:@"name"] && argc <= 5 && argc > 3) change = ^(NSMutableDictionary *r) { r[@"name"] = a.length ? a : nil; };
    if (!change) {
        fprintf(stderr, "usage: okctl hotspot [list]\n"
                        "       okctl hotspot block | allow <device>\n"
                        "       okctl hotspot speed <device> <down> <up>          Mbit/s, 0 for no limit\n"
                        "       okctl hotspot data <device> <GB> day | month\n"
                        "       okctl hotspot data <device> off\n"
                        "       okctl hotspot vpn <device> on | off | auto\n"
                        "       okctl hotspot name <device> [name]\n"
                        "<device> is a MAC address, an address on the hotspot, or a name.\n");
        return 1;
    }
    NSString *mac = DFind(@(argv[3]), devices, rules, known);
    if (!mac) return 1;
    spent = [devices[mac][@"why"] isEqual:@"limit"];
    if (!OKHSEdit(mac, change)) { fprintf(stderr, "couldn't save\n"); return 1; }
    if (!OKBool(OKReadPrefs(), @"hotspotDevices")) printf("Saved, but Device Controls is off: okctl set hotspotDevices 1\n");
    return 0;
}
