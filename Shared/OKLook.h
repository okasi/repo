// classicHome and classicStatusBar: iOS 6's Home Screen and status bar. okctl has their
// images downloaded (Tools/ios6); Tweaks/OKSystem/ClassicHome.x and ClassicBar.x draw with them.
#pragma once
#import <Foundation/Foundation.h>

#define OK_LOOK_DIR      @"/var/jb/var/mobile/Library/OkasiKit/iOS6Look"   // <iOS 6's name>@2x.png
#define OK_LOOK_VERSION  1                 // raise it to have them downloaded again
#define OK_LOOK_MARK     @"version.plist"  // written last: "version", or "error" if the download failed
#define OK_NOTIFY_LOOK   "com.okasi.okasikit/look-changed"   // they're there, or were removed

static inline NSDictionary *OKLookMark(void) {
    return [NSDictionary dictionaryWithContentsOfFile:OK_LOOK_DIR @"/" OK_LOOK_MARK] ?: @{};
}
static inline BOOL OKLookReady(void) { return [OKLookMark()[@"version"] isEqual:@OK_LOOK_VERSION]; }
