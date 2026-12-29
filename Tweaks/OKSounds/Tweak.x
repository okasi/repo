// classicSounds: iOS 6's lock, keyboard, charging and Tri-tone sounds.
//
// Runs in mediaserverd, which plays system sounds for every process and opens
// each file with AudioFileOpenURL. There, iOS's file is exchanged for the old
// one; volume, the silent switch and Settings' own sound switches stay iOS's.
//
// It keeps the sounds it has loaded, so after a change it's restarted, as iOS
// itself does whenever it ends; whatever is playing stops for a moment.
//
// With keyboard haptics on, each app loads the key clicks itself: those are
// exchanged in Tweaks/OKApp/KeyHaptics.x.
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <os/log.h>
#import <substrate.h>
#include <notify.h>
#include <stdlib.h>
#include <string.h>
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKSounds.h"

static const struct { const char *now; const char *then; } kSounds[] = {
    { "lock.caf", "lock" },
    { "key_press_click.caf", "Tock" }, { "key_press_delete.caf", "Tock" }, { "key_press_modifier.caf", "Tock" },   // iOS 6 has one for all keys
    { "PINEnterDigit.caf", "Tock" }, { "PINDelete.caf", "Tock" },
    { "connect_power.caf", "beep-beep" },
    { "sms-received1.caf", "sms-received1" },
};

static OSStatus (*origOpen)(CFURLRef, AudioFilePermissions, AudioFileTypeID, AudioFileID *);

static OSStatus newOpen(CFURLRef url, AudioFilePermissions perm, AudioFileTypeID type, AudioFileID *out) {
    char path[1024];
    if (url && perm == kAudioFileReadPermission && CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, sizeof(path))
        && !strncmp(path, "/System/Library/Audio/UISounds/", 31)) {
        const char *name = strrchr(path, '/') + 1;
        for (size_t i = 0; i < sizeof(kSounds) / sizeof(kSounds[0]); i++) {
            if (strcmp(name, kSounds[i].now)) continue;
            CFURLRef old = (__bridge_retained CFURLRef)[NSURL fileURLWithPath:[OK_SOUNDS_DIR stringByAppendingFormat:@"/%s.caf", kSounds[i].then] isDirectory:NO];
            OSStatus err = origOpen(old, perm, kAudioFileCAFType, out);
            CFRelease(old);
            if (!err) return err;
            break;   // else iOS's own
        }
    }
    return origOpen(url, perm, type, out);
}

static BOOL wanted(void) { return OKBool(OKReadPrefs(), @"classicSounds") && OKSoundsReady(); }

%ctor {
    static BOOL on;
    on = wanted();
    if (on) MSHookFunction((void *)AudioFileOpenURL, (void *)newOpen, (void **)&origOpen);
    void (^changed)(int) = ^(int t) {
        if (wanted() == on) return;
        os_log(os_log_create("com.okasi.okasikit", "sounds"), "iOS 6 sounds: restarting mediaserverd");
        exit(0);
    };
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), changed);
    notify_register_dispatch(OK_NOTIFY_SOUNDS, &token, dispatch_get_main_queue(), changed);
}
