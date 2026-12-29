// newEmoji: iOS 27's emoji, in every process that draws text.
//
// Part of OKPatches because that is loaded in all of them anyway: another library costs
// each process that starts about 1 ms.
//
// Three things are exchanged, all in memory; iOS's own files stay as they are:
//   the font        GSFont says where each system font's file is
//   the lists       CoreEmoji (what is an emoji, its names, search) reads its files from ours
//   the keyboard    EmojiFoundation has its categories and skin tones built in
// okctl had the files made (Tools/emoji). They are laid out like CoreEmoji's own folder.
//
// Processes load these once, so a change of the setting shows in apps opened after it,
// and in the keyboard and SpringBoard after a respring.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <substrate.h>
#include <dlfcn.h>
#include <unistd.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKEmoji.h"
#import "../../Shared/OKHook.h"
#import "EmojiLists.h"
#import "Emoji.h"

static os_log_t gLog;

#pragma mark - Font

static CFStringRef (*origFontPath)(CFStringRef, void *, void *, void *);
static CFStringRef newFontPath(CFStringRef name, void *b, void *c, void *d) {
    CFStringRef path = origFontPath(name, b, c, d);
    if (!path || CFGetTypeID(path) != CFStringGetTypeID() || !CFStringFind(path, CFSTR("/AppleColorEmoji"), 0).length) return path;
    CFRelease(path);
    return CFSTR("/var/jb/var/mobile/Library/OkasiKit/Emoji/AppleColorEmoji.ttc");
}

// CoreText doesn't ask the font which characters it has: GSFont has that ready, for each
// system font and for all together. A character set there is 2, the size of its bitmap (one
// for each plane, all but the first with their number in front), then runs of 16-bit words:
// the top two bits say zeros, ones or as written, the rest how many. An odd last byte follows.
static NSData *OKWithNewCharacters(NSData *set) {
    if (![set isKindOfClass:NSData.class] || set.length < 10) return nil;
    const uint8_t *p = set.bytes, *end = p + set.length;
    uint32_t head[2];
    memcpy(head, p, 8);
    uint32_t size = head[1], odd = size & 1;
    if (head[0] != 2 || size < 8192 || size > 17 * 8193) return nil;
    NSMutableData *bits = [NSMutableData dataWithLength:size];
    uint8_t *b = bits.mutableBytes;
    uint32_t at = 0;
    for (p += 8, end -= odd; p + 2 <= end;) {
        uint16_t w;
        memcpy(&w, p, 2);
        p += 2;
        uint32_t n = (w & 0x3FFF) * 2, kind = w >> 14;
        if (kind == 3 || at + n > size - odd || (kind == 2 && p + n > end)) return nil;
        if (kind == 1) memset(b + at, 0xFF, n);
        if (kind == 2) { memcpy(b + at, p, n); p += n; }
        at += n;
    }
    if (at != size - odd || p != end) return nil;
    if (odd) b[at] = *p;
    uint8_t *plane = NULL;   // the first one after the basic characters
    for (uint32_t o = 8192; o + 8193 <= size; o += 8193) if (b[o] == 1) plane = b + o + 1;
    if (!plane) return nil;
    for (size_t i = 0; i < sizeof(kNewCharacters) / sizeof(*kNewCharacters); i++) plane[(kNewCharacters[i] & 0xFFFF) >> 3] |= 1 << (kNewCharacters[i] & 7);

    NSMutableData *out = [NSMutableData dataWithBytes:head length:8];
    const uint32_t words = size / 2;
    #define WORD(i) (b[(i) * 2] | b[(i) * 2 + 1] << 8)
    #define KIND(i) (WORD(i) == 0 ? 0 : WORD(i) == 0xFFFF ? 1 : 2)
    for (uint32_t i = 0; i < words;) {
        uint32_t kind = KIND(i), n = 1;
        while (i + n < words && n < 0x3FFF && (uint32_t)KIND(i + n) == kind) n++;
        uint16_t w = (uint16_t)(kind << 14 | n);
        [out appendBytes:&w length:2];
        if (kind == 2) [out appendBytes:b + i * 2 length:n * 2];
        i += n;
    }
    if (odd) [out appendBytes:b + size - 1 length:1];
    return out;
}

static CFTypeRef (*origFontData)(CFStringRef);
static CFDictionaryRef OKFontCache(void) {
    static CFDictionaryRef made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *was = (__bridge NSDictionary *)origFontData(CFSTR("CTFontInfo.plist"));
        if (![was isKindOfClass:NSDictionary.class]) return;
        NSDictionary *fonts = was[@"Attrs"], *sets = was[@"CTCharacterSets"];
        if (![fonts isKindOfClass:NSDictionary.class] || ![sets isKindOfClass:NSDictionary.class]) return;
        NSMutableDictionary *all = [was mutableCopy], *f = [fonts mutableCopy], *s = [sets mutableCopy];
        NSString *key = @"NSCTFontCharacterSetAttribute";
        for (NSString *name in @[ @"AppleColorEmoji", @".AppleColorEmojiUI" ]) {
            if (![fonts[name] isKindOfClass:NSDictionary.class]) return;
            NSMutableDictionary *one = [fonts[name] mutableCopy];
            NSData *d = OKWithNewCharacters(one[key]);
            if (!d) { os_log(gLog, "unknown character set for %{public}@", name); return; }
            one[key] = d;
            f[name] = one;
        }
        for (NSString *name in @[ @"CTFontDefaultFallbacksComboCharacterSet", @"CTFontSystemComboCharacterSet" ]) {
            NSData *d = OKWithNewCharacters(sets[name]);
            if (d) s[name] = d;
        }
        all[@"Attrs"] = f;
        all[@"CTCharacterSets"] = s;
        made = (CFDictionaryRef)CFBridgingRetain(all);
    });
    return made;
}
// CoreText gets it in both ways: as it is, and by the name it, or a part of it, has as a file.
static CFDictionaryRef (*origFontCache)(void);
static CFDictionaryRef newFontCache(void) { return OKFontCache() ?: origFontCache(); }
static CFTypeRef newFontData(CFStringRef file) {
    if (file && CFGetTypeID(file) == CFStringGetTypeID() && OKFontCache()) {
        if (CFEqual(file, CFSTR("CTFontInfo.plist"))) return OKFontCache();
        if (CFEqual(file, CFSTR("CTCharacterSets.plist"))) return CFDictionaryGetValue(OKFontCache(), CFSTR("CTCharacterSets"));
    }
    return origFontData(file);
}

#pragma mark - Lists

// Ours for a file in CoreEmoji's folder, if there is one.
static CFURLRef OKOursURL(CFURLRef url) {
    char path[1024], ours[1024];
    if (!url || !CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, sizeof(path))) return url;
    const char *in = strstr(path, "/CoreEmoji.framework/");
    if (!in || snprintf(ours, sizeof(ours), "%s/%s", OK_EMOJI_DIR.UTF8String, in + 21) >= (int)sizeof(ours) || access(ours, R_OK)) return url;
    CFRelease(url);
    return CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)ours, (CFIndex)strlen(ours), false);
}

static CFURLRef (*origURL)(CFBundleRef, CFStringRef, CFStringRef, CFStringRef);
static CFURLRef newURL(CFBundleRef b, CFStringRef name, CFStringRef type, CFStringRef dir) { return OKOursURL(origURL(b, name, type, dir)); }
static CFURLRef (*origURLFor)(CFBundleRef, CFStringRef, CFStringRef, CFStringRef, CFStringRef);
static CFURLRef newURLFor(CFBundleRef b, CFStringRef name, CFStringRef type, CFStringRef dir, CFStringRef l) { return OKOursURL(origURLFor(b, name, type, dir, l)); }

// An emoji's name. iOS's own table goes underneath, for one that ours leaves out.
static CFDictionaryRef (*origTable)(CFBundleRef, CFStringRef, CFStringRef);
static CFDictionaryRef newTable(CFBundleRef b, CFStringRef table, CFStringRef l) {
    CFDictionaryRef t = origTable(b, table, l);
    CFStringRef id_ = b ? CFBundleGetIdentifier(b) : NULL;
    if (!table || !l || !id_ || !CFEqual(id_, CFSTR("com.apple.CoreEmoji"))) return t;
    NSString *base = [OK_EMOJI_DIR stringByAppendingFormat:@"/%@.lproj/%@", l, table];
    NSDictionary *ours = [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingString:@".strings"]] ?: [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingString:@".stringsdict"]];
    if (!ours.count) return t;
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:(__bridge NSDictionary *)t ?: @{}];
    [all addEntriesFromDictionary:ours];
    if (t) CFRelease(t);
    return (CFDictionaryRef)CFBridgingRetain(all);
}

#pragma mark - Keyboard

// iOS 27's list for one of EMFEmojiCategory's methods: an array or a set, as this iOS has it.
static void OKReplaceList(Class meta, const char *name, const char *emoji) {
    SEL sel = sel_registerName(name);
    if (!OKHasMethod(gLog, @"EMFEmojiCategory", sel, YES, "@")) return;
    Method m = class_getInstanceMethod(meta, sel);
    id (*was)(id, SEL) = (id (*)(id, SEL))method_getImplementation(m);
    __block id made = nil;
    dispatch_once_t *o = calloc(1, sizeof(*o));   // one for each list, never freed
    class_replaceMethod(meta, sel, imp_implementationWithBlock(^id(id self) {
        dispatch_once(o, ^{
            id old = was(self, sel);
            NSArray *a = [@(emoji) componentsSeparatedByString:@" "];
            made = [old isKindOfClass:NSArray.class] ? a : [old isKindOfClass:NSOrderedSet.class] ? [NSOrderedSet orderedSetWithArray:a] : [old isKindOfClass:NSSet.class] ? [NSSet setWithArray:a] : old;
        });
        return made;
    }), method_getTypeEncoding(m));
}

// Sark got a flag in Emoji 16. iOS sorts the flags by the regions' names and this one has
// none here (its code would throw), so it goes in afterwards by the English one.
static NSArray *OKWithSark(NSArray *flags) {
    NSString *sark = @"\U0001F1E8\U0001F1F6";
    if (![flags isKindOfClass:NSArray.class] || [flags containsObject:sark]) return flags;
    NSUInteger at = flags.count, i = 0;
    BOOL afghanistan = NO;   // the list starts with flags that aren't sorted
    for (NSString *f in flags) {
        NSString *name = nil;
        if (f.length == 4 && [f characterAtIndex:0] == 0xD83C && [f characterAtIndex:1] >= 0xDDE6 && [f characterAtIndex:2] == 0xD83C && [f characterAtIndex:3] >= 0xDDE6)
            name = [NSLocale.currentLocale localizedStringForCountryCode:[NSString stringWithFormat:@"%c%c", [f characterAtIndex:1] - 0xDDE6 + 'A', [f characterAtIndex:3] - 0xDDE6 + 'A']];
        afghanistan = afghanistan || [f isEqual:@"\U0001F1E6\U0001F1EB"];
        if (afghanistan && name && [name localizedStandardCompare:@"Sark"] == NSOrderedDescending) { at = i; break; }
        i++;
    }
    NSMutableArray *m = [flags mutableCopy];
    [m insertObject:sark atIndex:at];
    return m;
}

%group Flags
%hook EMFEmojiCategory
+ (NSArray *)computeEmojiFlagsSortedByLanguage { return OKWithSark(%orig); }
%end
// iOS keeps the sorted flags in its settings until the next update; without this they
// would lack the new one now, and still have it once the setting is off.
%hook EMFEmojiPreferences
+ (NSArray *)_cachedFlagCategoryEmoji:(NSArray *(^)(void))make {
    static NSMutableDictionary *made;
    if (!make) return %orig;
    @synchronized (self) {
        NSString *l = NSLocale.currentLocale.localeIdentifier ?: @"";
        if (!made[l]) { made = [NSMutableDictionary dictionary]; made[l] = make(); }
        return made[l];
    }
}
%end
%end

// 👯 and 🤼 have a skin tone for each person since Emoji 17, so the keyboard gets them
// from here, in the form it has for 👫.
typedef struct { int kind, who, left, right; } OKPair;   // kind 1 👯, 2 🤼; who 0 🧑, 1 👩, 2 👨; tones 0 (none) to 5

static const UTF32Char kPairs[] = { 0, 0x1F46F, 0x1F93C }, kJoin[] = { 0, 0x1F430, 0x1FAEF }, kWho[] = { 0x1F9D1, 0x1F469, 0x1F468 };
static NSString *const kTones[] = { @"", @"\U0001F3FB", @"\U0001F3FC", @"\U0001F3FD", @"\U0001F3FE", @"\U0001F3FF" };

#define SPEC @"EMFSkinToneSpecifierTypeFitzpatrick"
static NSString *const kSpecifiers[] = { SPEC @"None", SPEC @"1_2", SPEC @"3", SPEC @"4", SPEC @"5", SPEC @"6" };
static int OKTone(id specifier) {
    for (int t = 1; t <= 5; t++) if ([kSpecifiers[t] isEqual:specifier]) return t;
    return 0;
}

static NSString *const kRight = @"\u200D\u27A1\uFE0F";

static OKPair OKParse(NSString *s) {
    OKPair p = { 0 }, none = { 0 };
    UTF32Char c[10];
    NSUInteger used = 0;
    NSUInteger n = s.length;
    if (n < 2 || n > 14) return none;
    unichar first = [s characterAtIndex:0];
    if (first != 0xD83D && first != 0xD83E) return none;   // all of them start with one of these
    if (![s getBytes:c maxLength:sizeof(c) usedLength:&used encoding:NSUTF32LittleEndianStringEncoding options:0 range:NSMakeRange(0, n) remainingRange:NULL]) return none;
    n = used / 4;
    NSUInteger i = 0;
    #define TONE(to) if (i < n && c[i] >= 0x1F3FB && c[i] <= 0x1F3FF) to = (int)(c[i++] - 0x1F3FB) + 1
    if (c[0] == kPairs[1] || c[0] == kPairs[2]) {
        p.kind = c[0] == kPairs[1] ? 1 : 2;
        i = 1;
        TONE(p.left);
        p.right = p.left;
        if (i + 1 < n && c[i] == 0x200D && (c[i + 1] == 0x2640 || c[i + 1] == 0x2642)) { p.who = c[i + 1] == 0x2640 ? 1 : 2; i += 2; }
        if (i < n && c[i] == 0xFE0F) i++;
        return i == n ? p : none;
    }
    for (int w = 0; w < 3; w++) {
        if (c[0] != kWho[w]) continue;
        p.who = w;
        i = 1;
        TONE(p.left);
        if (i + 3 >= n || c[i] != 0x200D || c[i + 2] != 0x200D || c[i + 3] != kWho[w]) return none;
        p.kind = c[i + 1] == kJoin[1] ? 1 : c[i + 1] == kJoin[2] ? 2 : 0;
        i += 4;
        TONE(p.right);
        return i == n ? p : none;
    }
    return none;
}

static NSString *OKChar(UTF32Char c) { c = OSSwapHostToLittleInt32(c); return [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding]; }
static NSString *OKComposed(OKPair p, int left, int right) {
    return [NSString stringWithFormat:@"%@%@\u200D%@\u200D%@%@", OKChar(kWho[p.who]), kTones[left], OKChar(kJoin[p.kind]), OKChar(kWho[p.who]), kTones[right]];
}
static NSString *OKSame(OKPair p, int tone) {   // both with one tone, or none
    return [NSString stringWithFormat:@"%@%@%@", OKChar(kPairs[p.kind]), kTones[tone], p.who == 1 ? @"\u200D\u2640\uFE0F" : p.who == 2 ? @"\u200D\u2642\uFE0F" : @""];
}
static NSArray *OKVariants(OKPair p) {
    NSMutableArray *a = [NSMutableArray array];
    for (int l = 1; l <= 5; l++) for (int r = 1; r <= 5; r++) [a addObject:l == r ? OKSame(p, l) : OKComposed(p, l, r)];
    return a;
}
static NSArray *OKChooser(OKPair p) {
    NSMutableArray *a = [NSMutableArray array];
    for (int t = 1; t <= 5; t++) [a addObject:OKComposed(p, t, t)];
    return @[ a, [a copy] ];
}

%group Pairs
%hook EMFStringUtilities
+ (BOOL)_hasSkinToneVariantsForString:(NSString *)s { return OKParse(s).kind ? YES : %orig; }
+ (NSArray *)_skinToneVariantsForString:(NSString *)s {
    OKPair p = OKParse(s);
    if (p.kind) return OKVariants(p);
    NSArray *a = %orig;
    // Someone who walks, runs or kneels to the right: this iOS finds the ones facing left.
    if (![s hasSuffix:kRight] || ![a isKindOfClass:NSArray.class] || [a.firstObject hasSuffix:kRight]) return a;
    NSMutableArray *m = [NSMutableArray arrayWithCapacity:a.count];
    for (NSString *v in a) [m addObject:[v stringByAppendingString:kRight]];
    return m;
}
+ (NSArray *)_skinToneChooserVariantsForString:(NSString *)s { OKPair p = OKParse(s); return p.kind ? OKChooser(p) : %orig; }
+ (NSArray *)_skinToneChooserVariantsForString:(NSString *)s usesSilhouetteSpecifiers:(BOOL)b { OKPair p = OKParse(s); return p.kind ? OKChooser(p) : %orig; }
+ (NSArray *)_coupleSkinToneChooserVariantsForString:(NSString *)s { OKPair p = OKParse(s); return p.kind ? OKChooser(p) : %orig; }
+ (NSString *)_baseStringForEmojiString:(NSString *)s { OKPair p = OKParse(s); return p.kind ? OKSame(p, 0) : %orig; }
+ (NSArray *)_skinToneSpecifiersForString:(NSString *)s {
    OKPair p = OKParse(s);
    if (!p.kind) return %orig;
    return p.left == p.right ? @[ kSpecifiers[p.left] ] : @[ kSpecifiers[p.left], kSpecifiers[p.right] ];
}
+ (long long)multiPersonTypeForString:(NSString *)s { OKPair p = OKParse(s); return p.kind ? (long long[]){ 4, 2, 3 }[p.who] : %orig; }   // as for 🧑‍🤝‍🧑, 👭 and 👬
+ (NSString *)_multiPersonStringForString:(NSString *)s skinToneVariantSpecifier:(NSArray *)to {
    OKPair p = OKParse(s);
    if (!p.kind || ![to isKindOfClass:NSArray.class] || !to.count) return %orig;
    int left = OKTone(to.firstObject), right = OKTone(to.lastObject);
    return left == right ? OKSame(p, left) : OKComposed(p, left, right);
}
%end
%hook EMFEmojiCategory
+ (BOOL)_isCoupleMultiSkinToneEmoji:(NSString *)s { return OKParse(s).kind ? YES : %orig; }
+ (BOOL)_supportsCoupleSkinToneSelection:(NSString *)s { return OKParse(s).kind ? YES : %orig; }
+ (BOOL)_isComposedCoupleMultiSkinToneEmoji:(NSString *)s { OKPair p = OKParse(s); return p.kind ? p.left != p.right : %orig; }
%end
%end

static void OKHookKeyboard(void) {
    Class c = NSClassFromString(@"EMFEmojiCategory");
    if (!c) return;
    for (size_t i = 0; i < sizeof(kLists) / sizeof(kLists[0]); i++) OKReplaceList(object_getClass(c), kLists[i].method, kLists[i].emoji);
    if (OKHasMethod(gLog, @"EMFEmojiCategory", @selector(computeEmojiFlagsSortedByLanguage), YES, "@") && OKHasMethod(gLog, @"EMFEmojiPreferences", @selector(_cachedFlagCategoryEmoji:), YES, "@@")) %init(Flags);
    BOOL ok = YES;
    for (NSString *s in @[ @"_skinToneVariantsForString:", @"_skinToneChooserVariantsForString:", @"_coupleSkinToneChooserVariantsForString:", @"_baseStringForEmojiString:", @"_skinToneSpecifiersForString:" ])
        ok = OKHasMethod(gLog, @"EMFStringUtilities", NSSelectorFromString(s), YES, "@@") && ok;
    ok = OKHasMethod(gLog, @"EMFStringUtilities", @selector(_hasSkinToneVariantsForString:), YES, "B@") && ok;
    ok = OKHasMethod(gLog, @"EMFStringUtilities", @selector(_skinToneChooserVariantsForString:usesSilhouetteSpecifiers:), YES, "@@B") && ok;
    for (NSString *s in @[ @"_isCoupleMultiSkinToneEmoji:", @"_supportsCoupleSkinToneSelection:", @"_isComposedCoupleMultiSkinToneEmoji:" ])
        ok = OKHasMethod(gLog, @"EMFEmojiCategory", NSSelectorFromString(s), YES, "B@") && ok;
    ok = OKHasMethod(gLog, @"EMFStringUtilities", @selector(multiPersonTypeForString:), YES, "q@") && OKHasMethod(gLog, @"EMFStringUtilities", @selector(_multiPersonStringForString:skinToneVariantSpecifier:), YES, "@@@") && ok;
    if (ok) %init(Pairs);
}

void OKEmojiStart(void) {
    @autoreleasepool {
        void *font = dlsym(RTLD_DEFAULT, "GSFontCopyFontFilePath");
        if (!font) return;   // it comes with CoreText; without that nothing here draws text
        if (!OKEmojiReady() || access((OK_EMOJI_DIR @"/" OK_EMOJI_FONT).fileSystemRepresentation, R_OK)) return;
        gLog = os_log_create("com.okasi.okasikit", "emoji");
        MSHookFunction(font, (void *)newFontPath, (void **)&origFontPath);
        // Not GSFontCacheGetDictionary, which the first one calls: it is so short that hooking it
        // takes a breakpoint, and an app that handles its own crashes (Edge) ends there.
        void *cache = dlsym(RTLD_DEFAULT, "GSFontGetCacheDictionary"), *data = dlsym(RTLD_DEFAULT, "GSFontCacheGetData");
        if (cache && data) {
            MSHookFunction(data, (void *)newFontData, (void **)&origFontData);
            MSHookFunction(cache, (void *)newFontCache, (void **)&origFontCache);
        } else os_log(gLog, "no GSFontCache");
        MSHookFunction((void *)CFBundleCopyResourceURL, (void *)newURL, (void **)&origURL);
        MSHookFunction((void *)CFBundleCopyResourceURLForLocalization, (void *)newURLFor, (void **)&origURLFor);
        void *table = dlsym(RTLD_DEFAULT, "CFBundleCopyLocalizedStringTableForLocalization");
        if (table) MSHookFunction(table, (void *)newTable, (void **)&origTable);
        OKHookKeyboard();   // UIKit brings EmojiFoundation along; a process without either has no keyboard
    }
}
