// Answers that never change, kept by up to three addresses. Swift and SwiftUI ask some questions hundreds of thousands
// of times while an app starts. Reading takes no lock: an entry is written once and only then put in its place.
#pragma once
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>

typedef struct { const void *a, *b, *c, *answer; uint64_t age; } OKAnswer;
enum { kAnswers = 1 << 14, kTries = 4, kMostAnswers = 40000 };   // entries aren't freed when replaced, so there is an end to it
typedef struct { _Atomic(OKAnswer *) at[kAnswers]; _Atomic uint32_t count; } OKMemo;

static inline size_t OKMemoSpot(const void *a, const void *b, const void *c) {
    uint64_t h = ((uint64_t)a >> 2) * 0x9E3779B97F4A7C15ull ^ (uint64_t)b; h = (h ^ h >> 29) * 0xD6E8FEB86659FD93ull ^ (uint64_t)c;
    return (h * 0x9E3779B97F4A7C15ull) >> 50;   // 14 bits
}
static inline const OKAnswer *OKRecall(OKMemo *m, const void *a, const void *b, const void *c) {
    size_t s = OKMemoSpot(a, b, c);
    for (int i = 0; i < kTries; i++) {
        const OKAnswer *e = atomic_load_explicit(&m->at[(s + i) & (kAnswers - 1)], memory_order_acquire);
        if (!e) return NULL;
        if (e->a == a && e->b == b && e->c == c) return e;
    }
    return NULL;
}
static inline void OKRemember(OKMemo *m, const void *a, const void *b, const void *c, const void *answer, uint64_t age) {
    if (atomic_fetch_add_explicit(&m->count, 1, memory_order_relaxed) >= kMostAnswers) return;
    OKAnswer *e = malloc(sizeof *e); if (!e) return;
    *e = (OKAnswer){ a, b, c, answer, age };
    size_t s = OKMemoSpot(a, b, c), put = s;
    for (int i = 0; i < kTries; i++) {
        size_t at = (s + i) & (kAnswers - 1); const OKAnswer *had = atomic_load_explicit(&m->at[at], memory_order_acquire);
        if (!had || (had->a == a && had->b == b && had->c == c)) { put = at; break; }
    }
    atomic_store_explicit(&m->at[put], e, memory_order_release);
}
