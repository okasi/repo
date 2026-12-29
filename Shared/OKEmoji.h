// newEmoji: iOS 27's emoji on this iOS. okctl has the font and Apple's list of emoji
// downloaded (Tools/emoji), and Tweaks/OKPatches/Emoji.x has every process use them.
#pragma once
#import <Foundation/Foundation.h>

#define OK_EMOJI_DIR      @"/var/jb/var/mobile/Library/OkasiKit/Emoji"
#define OK_EMOJI_VERSION  1                 // raise it to have them downloaded and made again
#define OK_EMOJI_MARK     @"version.plist"  // written last: "version" and "languages", or "error" if it failed
#define OK_EMOJI_FONT     @"AppleColorEmoji.ttc"
#define CORE_EMOJI        @"/System/Library/PrivateFrameworks/CoreEmoji.framework"
#define OK_NOTIFY_EMOJI   "com.okasi.okasikit/emoji-changed"   // they're there, or were removed

static inline NSDictionary *OKEmojiMark(void) {
    return [NSDictionary dictionaryWithContentsOfFile:OK_EMOJI_DIR @"/" OK_EMOJI_MARK] ?: @{};
}
static inline BOOL OKEmojiReady(void) { return [OKEmojiMark()[@"version"] isEqual:@OK_EMOJI_VERSION]; }

// The languages whose emoji names and search words are needed, as in "sv": those iOS and
// the keyboards are set to, and English. For root; Apple's own names for a few of them.
static inline NSArray<NSString *> *OKEmojiLanguages(void) {
    NSMutableSet *all = [NSMutableSet setWithObject:@"en"];
    NSDictionary *same = @{ @"nb": @"no", @"nn": @"no", @"tl": @"fil", @"yue": @"zh" };
    for (NSString *key in @[ @"AppleLanguages", @"AppleKeyboards" ]) {   // "sv-SE"; "sv_SE@sw=QWERTY-Swedish;hw=Automatic"
        id a = CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)key, kCFPreferencesAnyApplication, CFSTR("mobile"), kCFPreferencesAnyHost));
        for (NSString *l in [a isKindOfClass:NSArray.class] ? a : @[]) {
            if (![l isKindOfClass:NSString.class] || [l hasPrefix:@"emoji"]) continue;
            NSString *code = [l componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_@"]][0];
            [all addObject:same[code] ?: code];
        }
    }
    if ([all containsObject:@"zh"]) [all addObject:@"yue"];
    return [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
