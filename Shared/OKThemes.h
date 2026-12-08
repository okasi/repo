// Anemone-style themes: /var/jb/Library/Themes/<Name>.theme/IconBundles/<bundle id>[-large][@2x|@3x].png
#pragma once
#import <Foundation/Foundation.h>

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
