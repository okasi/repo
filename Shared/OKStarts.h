// Faster App Starts: a phone with little memory has thrown most of iOS's and an app's code out again by the time
// the app starts, and iOS reads it back one small piece after another while the app waits (on an iPhone 8, 70% of
// the time Settings needs). SpringBoard tells okctl which app it is about to start, and okctl reads what that app
// needed the last times, all at once.
#pragma once
#import <Foundation/Foundation.h>
#include <string.h>

#define OK_NOTIFY_START "com.okasi.okasikit/app-start"   // SpringBoard, state: OKStartID of the app it starts
#define OK_STARTS_DIR   @"/var/jb/var/mobile/Library/OkasiKit/starts"

// By the app's folder, which is a new one after every update.
static inline uint64_t OKStartID(const char *app) {
    if (!strncmp(app, "/private/", 9)) app += 8;
    uint64_t h = 14695981039346656037ull;
    for (; *app; app++) h = (h ^ (uint8_t)*app) * 1099511628211ull;
    return h ?: 1;
}
