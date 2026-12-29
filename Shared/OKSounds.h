// classicSounds: iOS 6's own sounds in place of today's. okctl has them
// downloaded (Tools/ios6) and Tweaks/OKSounds plays them.
#pragma once
#import <Foundation/Foundation.h>

#define OK_SOUNDS_DIR      @"/var/jb/var/mobile/Library/OkasiKit/Sounds"
#define OK_SOUNDS_VERSION  1                 // raise it to have them downloaded again
#define OK_SOUNDS_MARK     @"version.plist"  // written last: "version", or "error" if the download failed
#define OK_NOTIFY_SOUNDS   "com.okasi.okasikit/sounds-changed"   // they're there, or were removed
#define OK_CLASSIC_UNLOCK  OK_SOUNDS_DIR @"/unlock.caf"

static inline NSDictionary *OKSoundsMark(void) {
    return [NSDictionary dictionaryWithContentsOfFile:OK_SOUNDS_DIR @"/" OK_SOUNDS_MARK] ?: @{};
}
static inline BOOL OKSoundsReady(void) { return [OKSoundsMark()[@"version"] isEqual:@OK_SOUNDS_VERSION]; }
