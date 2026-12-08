// Anemone-style themes: /var/jb/Library/Themes/<Name>.theme/IconBundles/<bundle id>[-large][@2x|@3x].png
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#define OK_THEMES_DIR @"/var/jb/Library/Themes"

// Installed theme names (without ".theme"), sorted.
static inline NSArray<NSString *> *OKInstalledThemes(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:OK_THEMES_DIR error:nil])
        if ([f.pathExtension isEqualToString:@"theme"]) [out addObject:f.stringByDeletingPathExtension];
    return [out sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

static inline NSString *OKThemePath(NSString *name) {
    return [OK_THEMES_DIR stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"theme"]];
}

// bundle id -> best icon file in one theme (prefers -large and the highest scale).
static inline NSDictionary<NSString *, NSString *> *OKThemeIcons(NSString *name) {
    NSString *dir = [OKThemePath(name) stringByAppendingPathComponent:@"IconBundles"];
    NSMutableDictionary *best = [NSMutableDictionary dictionary], *score = [NSMutableDictionary dictionary];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        if (![f.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        NSString *b = f.stringByDeletingPathExtension;
        int s = 0;
        if ([b hasSuffix:@"@3x"]) { s += 3; b = [b substringToIndex:b.length - 3]; }
        else if ([b hasSuffix:@"@2x"]) { s += 2; b = [b substringToIndex:b.length - 3]; }
        if ([b hasSuffix:@"-large"]) { s += 10; b = [b substringToIndex:b.length - 6]; }
        if (!b.length) continue;
        if (s >= [score[b] intValue] || !best[b]) { best[b] = [dir stringByAppendingPathComponent:f]; score[b] = @(s); }
    }
    return best;
}

// Whether the theme wants its icons cut to the system icon shape (Anemone's IB-MaskIcons).
static inline BOOL OKThemeMasks(NSString *name) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[OKThemePath(name) stringByAppendingPathComponent:@"Info.plist"]];
    id v = info[@"IB-MaskIcons"];
    return v ? [v boolValue] : YES;
}

// bundle id -> @[path, @(mask)] across the enabled themes; the first theme listed wins.
static inline NSDictionary<NSString *, NSArray *> *OKThemeIndex(NSArray<NSString *> *enabled) {
    NSMutableDictionary *idx = [NSMutableDictionary dictionary];
    for (NSString *name in enabled) {
        if (![name isKindOfClass:NSString.class]) continue;
        NSNumber *mask = @(OKThemeMasks(name));
        [OKThemeIcons(name) enumerateKeysAndObjectsUsingBlock:^(NSString *bid, NSString *path, BOOL *stop) {
            if (!idx[bid]) idx[bid] = @[ path, mask ];
        }];
    }
    return idx;
}

// A theme's Anemone "Info.plist" (calendar text colours and so on).
static inline NSDictionary *OKThemeInfo(NSString *name) {
    return [NSDictionary dictionaryWithContentsOfFile:[OKThemePath(name) stringByAppendingPathComponent:@"Info.plist"]] ?: @{};
}

// Bundles/<bundle id>/<name>[@Nx][~iphone|~ipad].png in the first enabled theme
// that has it, preferring the screen's scale and this device's idiom.
static inline NSString *OKThemeBundleFile(NSArray<NSString *> *enabled, NSString *bundleID, NSString *name, CGFloat scale, BOOL pad) {
    if (!bundleID.length || !name.length) return nil;
    NSString *idiom = pad ? @"~ipad" : @"~iphone";
    int s = (int)MAX(1, MIN(3, round(scale)));
    NSMutableArray *cands = [NSMutableArray array];
    for (int k = s; k <= 3; k++) {
        NSString *sfx = k == 1 ? @"" : [NSString stringWithFormat:@"@%dx", k];
        [cands addObject:[NSString stringWithFormat:@"%@%@%@.png", name, sfx, idiom]];
        [cands addObject:[NSString stringWithFormat:@"%@%@.png", name, sfx]];
    }
    for (int k = s - 1; k >= 1; k--) {
        NSString *sfx = k == 1 ? @"" : [NSString stringWithFormat:@"@%dx", k];
        [cands addObject:[NSString stringWithFormat:@"%@%@%@.png", name, sfx, idiom]];
        [cands addObject:[NSString stringWithFormat:@"%@%@.png", name, sfx]];
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *t in enabled) {
        NSString *dir = [[OKThemePath(t) stringByAppendingPathComponent:@"Bundles"] stringByAppendingPathComponent:bundleID];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
        for (NSString *c in cands) {
            NSString *p = [dir stringByAppendingPathComponent:c];
            if ([fm fileExistsAtPath:p]) return p;
        }
    }
    return nil;
}

// Bundle ids that the enabled themes have Bundles/ folders for.
static inline NSSet<NSString *> *OKThemeBundleIDs(NSArray<NSString *> *enabled) {
    NSMutableSet *ids = [NSMutableSet set];
    for (NSString *t in enabled)
        [ids addObjectsFromArray:[[NSFileManager defaultManager] contentsOfDirectoryAtPath:[OKThemePath(t) stringByAppendingPathComponent:@"Bundles"] error:nil] ?: @[]];
    [ids removeObject:@".DS_Store"];
    return ids;
}

// The enabled themes, if theming is on.
static inline NSArray<NSString *> *OKEnabledThemes(NSDictionary *prefs) {
    id on = prefs[@"themingEnabled"];
    if (![on respondsToSelector:@selector(boolValue)] || ![on boolValue]) return @[];
    // One theme at a time: older settings may list several, the first one wins.
    NSArray *t = [prefs[@"themes"] isKindOfClass:NSArray.class] ? prefs[@"themes"] : @[];
    return t.count > 1 ? @[ t[0] ] : t;
}
