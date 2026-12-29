// Battery history: fixed-size records that okctl appends to one file and the
// Battery History page reads.
#pragma once
#import <Foundation/Foundation.h>

#define OK_HISTORY_PATH @"/var/jb/var/mobile/Library/OkasiKit/battery-history.bin"

enum { OKBatCharging = 1, OKBatPlugged = 2, OKBatWireless = 4, OKBatImported = 8 };   // imported: from iOS's power log

typedef struct {
    uint32_t time;       // seconds since 1970
    uint16_t capacity;   // what a full charge holds now, mAh (0 unknown)
    uint16_t cycles;
    int16_t temp;        // 0.01 °C
    int16_t power;       // 10 mW, average since the last record; positive goes into the battery
    uint8_t level;       // %
    uint8_t flags;
    uint8_t watts;       // the charger's
    uint8_t reserved;
} OKBatSample;
_Static_assert(sizeof(OKBatSample) == 16, "the file format");

#define OK_HISTORY_FIRST 1767225600u   // 2026: an earlier date is a clock that isn't set
#define OK_HISTORY_GAP (2 * 3600)   // no records for longer than this: the phone was off

static inline const OKBatSample *OKSamples(NSData *d, NSUInteger *n) { *n = d.length / sizeof(OKBatSample); return (const OKBatSample *)d.bytes; }

// Every record, oldest first. The clock can have been changed, so they aren't always in order.
static inline NSData *OKHistoryLoad(NSString *path) {
    NSMutableData *d = [NSMutableData dataWithContentsOfFile:path];
    d.length -= d.length % sizeof(OKBatSample);
    OKBatSample *s = d.mutableBytes;
    NSUInteger n = d.length / sizeof(OKBatSample), keep = 0;
    uint32_t end = (uint32_t)time(NULL) + 3600;
    BOOL sorted = YES;
    for (NSUInteger i = 0; i < n; i++) {
        if (s[i].time > end || s[i].time < OK_HISTORY_FIRST || s[i].level > 100) continue;
        if (keep && s[i].time < s[keep - 1].time) sorted = NO;
        s[keep++] = s[i];
    }
    d.length = keep * sizeof(OKBatSample);
    if (!sorted) mergesort_b(d.mutableBytes, keep, sizeof(OKBatSample), ^int(const void *a, const void *b) {
        uint32_t x = ((const OKBatSample *)a)->time, y = ((const OKBatSample *)b)->time;
        return x < y ? -1 : x > y;
    });
    return d;
}
