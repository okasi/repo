// Mac-side check of Brotli.c against Apple's own libcompression: same results
// on good, cut-short, damaged and oversized input, for the one-shot call and
// the stream call at many buffer sizes. Build and run with scripts/check-brotli.sh.
//   check <file.br>...   (each is compressed data; the damaged variants are made here)
#include <compression.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "Brotli.h"

static unsigned rng = 12345;
static unsigned rnd(void) { rng = rng * 1103515245u + 12345u; return rng >> 8; }

static int failures, cases, ended, errored, decoded;

typedef struct { int status; size_t size; uint8_t *out; } Result;

// Drives either implementation the way NSData and CFNetwork do: feed a chunk,
// give an output buffer, finalize once the input is all handed over.
static Result runStream(const uint8_t *src, size_t n, size_t inChunk, size_t outChunk, int ours) {
    Result r = { COMPRESSION_STATUS_OK, 0, NULL };
    size_t cap = 1 << 16;
    r.out = malloc(cap);
    compression_stream st;
    memset(&st, 0, sizeof(st));
    if (ours) { if (OKBrotliStreamInit(&st) != COMPRESSION_STATUS_OK) { r.status = -9; return r; } }
    else if (compression_stream_init(&st, COMPRESSION_STREAM_DECODE, COMPRESSION_BROTLI) != COMPRESSION_STATUS_OK) { r.status = -9; return r; }
    size_t pos = 0;
    uint8_t *buf = malloc(outChunk);
    int spins = 0;
    for (;;) {
        if (st.src_size == 0 && pos < n) {
            size_t k = n - pos < inChunk ? n - pos : inChunk;
            st.src_ptr = src + pos; st.src_size = k; pos += k;
        }
        st.dst_ptr = buf; st.dst_size = outChunk;
        int flags = pos >= n ? COMPRESSION_STREAM_FINALIZE : 0;
        size_t before = st.src_size;
        compression_status s = ours ? OKBrotliStreamProcess(&st, flags) : compression_stream_process(&st, flags);
        size_t made = outChunk - st.dst_size;
        if (r.size + made > cap) { while (r.size + made > cap) cap *= 2; r.out = realloc(r.out, cap); }
        memcpy(r.out + r.size, buf, made);
        r.size += made;
        if (s == COMPRESSION_STATUS_END || s == COMPRESSION_STATUS_ERROR) { r.status = s; break; }
        // A caller that makes no progress at all would loop forever; treat as stuck.
        if (made == 0 && st.src_size == before && pos >= n) { if (++spins > 3) { r.status = 99; break; } } else spins = 0;
    }
    if (ours) OKBrotliStreamDestroy(&st); else compression_stream_destroy(&st);
    free(buf);
    return r;
}

static void fail(const char *what, const char *name, size_t a, size_t b) {
    failures++;
    printf("DIFF %-34s %s (%zu / %zu)\n", what, name, a, b);
}

static void compare(const char *name, const uint8_t *src, size_t n) {
    // One-shot, with room for the answer, short, and plenty.
    size_t sizes[] = { 1u << 20, 0, 1, 100, 4096 };
    for (int i = 0; i < 5; i++) {
        size_t cap = sizes[i];
        uint8_t *a = calloc(cap + 1, 1), *b = calloc(cap + 1, 1);
        size_t ra = compression_decode_buffer(a, cap, src, n, NULL, COMPRESSION_BROTLI);
        size_t rb = OKBrotliDecodeBuffer(b, cap, src, n);
        cases++;
        if (ra) decoded++;
        if (ra != rb) fail("one-shot size", name, ra, rb);
        else if (ra && memcmp(a, b, ra)) fail("one-shot bytes", name, ra, rb);
        free(a); free(b);
    }
    size_t ins[] = { 1, 5, 64, 4096, 1u << 20 }, outs[] = { 1, 13, 1000, 1u << 16 };
    for (int i = 0; i < 5; i++)
        for (int j = 0; j < 4; j++) {
            if (n > 20000 && ins[i] == 1) continue;
            if (n > 20000 && outs[j] == 1) continue;
            Result a = runStream(src, n, ins[i], outs[j], 0), b = runStream(src, n, ins[i], outs[j], 1);
            cases++;
            if (a.status == COMPRESSION_STATUS_END) ended++; else errored++;
            if (a.status != b.status) { char w[64]; snprintf(w, sizeof w, "stream status in=%zu out=%zu", ins[i], outs[j]); fail(w, name, a.status, b.status); }
            else if (a.size != b.size || memcmp(a.out, b.out, a.size)) { char w[64]; snprintf(w, sizeof w, "stream bytes in=%zu out=%zu", ins[i], outs[j]); fail(w, name, a.size, b.size); }
            free(a.out); free(b.out);
        }
}

int main(int argc, char **argv) {
    for (int f = 1; f < argc; f++) {
        FILE *fp = fopen(argv[f], "rb");
        if (!fp) { perror(argv[f]); return 2; }
        fseek(fp, 0, SEEK_END); size_t n = ftell(fp); fseek(fp, 0, SEEK_SET);
        uint8_t *d = malloc(n + 1);
        if (fread(d, 1, n, fp) != n) return 2;
        fclose(fp);
        const char *name = strrchr(argv[f], '/') ? strrchr(argv[f], '/') + 1 : argv[f];
        compare(name, d, n);
        // Cut short at a few places.
        for (int i = 0; i < 6 && n > 1; i++) compare("cut", d, 1 + rnd() % (n - 1));
        // Damaged: flip a bit somewhere.
        for (int i = 0; i < 40 && n; i++) {
            uint8_t *m = malloc(n);
            memcpy(m, d, n);
            m[rnd() % n] ^= 1u << (rnd() % 8);
            compare("flipped", m, n);
            free(m);
        }
        // Followed by more data.
        uint8_t *t = malloc(n + 16);
        memcpy(t, d, n);
        for (int i = 0; i < 16; i++) t[n + i] = rnd();
        compare("trailing", t, n + 16);
        free(t); free(d);
    }
    printf("%d cases, %d differences (streams: %d finished, %d failed; one-shot: %d decoded)\n", cases, failures, ended, errored, decoded);
    return failures ? 1 : 0;
}
