// Names of types run to thousands of letters, and only a few places in them matter: references (a byte under 0x20 and
// what follows it) and Q. The next of those from i on, or n.
#pragma once
#include <arm_neon.h>
#include <stddef.h>
#include <stdint.h>
static inline size_t OKNextMark(const char *p, size_t i, size_t n) {
    for (; i + 16 <= n; i += 16) {
        uint8x16_t v = vld1q_u8((const uint8_t *)p + i), hit = vorrq_u8(vcltq_u8(v, vdupq_n_u8(0x20)), vceqq_u8(v, vdupq_n_u8('Q')));
        uint64_t m = vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(hit), 4)), 0);
        if (m) return i + (__builtin_ctzll(m) >> 2);
    }
    for (; i < n; i++) if ((uint8_t)p[i] < 0x20 || p[i] == 'Q') return i;
    return n;
}
