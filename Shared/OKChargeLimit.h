// Limit Charging: when to stop, and when to start again. Plain C, so it can be run
// against a recorded battery history on a Mac.
//
// The level goes on rising after charging stops, by nothing on a new battery and by 1 to
// 4% on a worn one: the reading is held down by the current, and the battery may take a
// minute or two to stop. A phone that lives on a charger then stays at that higher level
// for hours. So after each charge this looks how far the level rose, and stops that much
// earlier the next time.
#pragma once
#include <math.h>
#include <stdbool.h>

#define OK_LIMIT_RISE     2.0      // expected before anything was measured
#define OK_LIMIT_RISE_MAX 4.0
#define OK_LIMIT_WATCH    2700.0   // seconds to look at the level after a charge
#define OK_LIMIT_ENOUGH   600.0    // unplugged sooner than this, it says nothing

typedef struct {
    bool held;        // paused at the limit; stays so until the level is down again, unplugged too
    int limit;        // the setting `held` was decided for
    double rise;      // % the level rises after a stop, on average
    int from;         // lowest level since charging was allowed
    int base, peak;   // level at the stop, and the highest since
    double since;     // when it stopped, while that is being watched; otherwise 0
} OKLimitState;

static inline int OKLimitStop(const OKLimitState *s, int limit) { return limit - (int)lround(s->rise); }

// Whether charging has to be paused now. `now` in seconds, from a clock that never jumps.
static inline bool OKLimitDecide(OKLimitState *s, int limit, int level, bool plugged, bool charging, double now) {
    int stop = OKLimitStop(s, limit), again = limit - 5 < stop - 3 ? limit - 5 : stop - 3;
    if (s->held && s->limit < limit && level < stop) s->held = false;   // a higher limit was chosen
    s->limit = limit;
    bool hold = s->held ? level > again : level >= stop;
    if (hold && !s->held) {
        bool full = plugged && charging && s->from <= level - 2;   // a real charge, not one that began at the limit
        s->since = full ? now : 0;
        s->base = s->peak = level;
    }
    if (hold) {
        s->from = 100;
        if (level > s->peak) s->peak = level;
        double t = now - s->since;
        if (s->since > 0 && (!plugged || t >= OK_LIMIT_WATCH)) {
            if (t >= OK_LIMIT_ENOUGH) s->rise = fmin(OK_LIMIT_RISE_MAX, (s->rise + s->peak - s->base) / 2);
            s->since = 0;
        }
    } else {
        s->since = 0;
        if (level < s->from) s->from = level;
    }
    s->held = hold;
    return hold;
}
