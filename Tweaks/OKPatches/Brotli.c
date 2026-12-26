// Behaves as libcompression does on iOS 16.7 (read from its code), including
// the large window its stream decoder allows and the one-shot one not.
#include <brotli/decode.h>
#include <os/lock.h>
#include <stdint.h>
#include <stdlib.h>
#include "Brotli.h"

// Our streams, so a stream Apple's code made is never mistaken for one of
// ours (its state is theirs to lay out, so nothing in it is read here).
typedef struct OKStream {
    struct OKStream *next;
    BrotliDecoderState *decoder;
} OKStream;

static OKStream *streams;
static os_unfair_lock streamsLock = OS_UNFAIR_LOCK_INIT;

compression_status OKBrotliStreamInit(compression_stream *stream) {
    OKStream *s = calloc(1, sizeof(*s));
    if (!s) return COMPRESSION_STATUS_ERROR;
    s->decoder = BrotliDecoderCreateInstance(NULL, NULL, NULL);
    if (!s->decoder) { free(s); return COMPRESSION_STATUS_ERROR; }
    BrotliDecoderSetParameter(s->decoder, BROTLI_DECODER_PARAM_LARGE_WINDOW, 1);
    os_unfair_lock_lock(&streamsLock);
    s->next = streams;
    streams = s;
    os_unfair_lock_unlock(&streamsLock);
    stream->state = s;
    return COMPRESSION_STATUS_OK;
}

bool OKBrotliOwns(const compression_stream *stream) {
    const void *state = stream->state;
    if (!state) return false;
    os_unfair_lock_lock(&streamsLock);
    OKStream *s = streams;
    while (s && s != state) s = s->next;
    os_unfair_lock_unlock(&streamsLock);
    return s != NULL;
}

compression_status OKBrotliStreamProcess(compression_stream *stream, int flags) {
    OKStream *s = stream->state;
    const uint8_t *src = stream->src_ptr;
    const uint8_t *dst = stream->dst_ptr;
    BrotliDecoderResult result = BrotliDecoderDecompressStream(s->decoder, &stream->src_size, &stream->src_ptr,
                                                              &stream->dst_size, &stream->dst_ptr, NULL);
    if (result == BROTLI_DECODER_RESULT_SUCCESS) return COMPRESSION_STATUS_END;
    if (result == BROTLI_DECODER_RESULT_ERROR) return COMPRESSION_STATUS_ERROR;
    // No progress on the last call means the input was cut short.
    if ((flags & COMPRESSION_STREAM_FINALIZE) && stream->src_ptr == src && stream->dst_ptr == dst)
        return COMPRESSION_STATUS_ERROR;
    return COMPRESSION_STATUS_OK;
}

compression_status OKBrotliStreamDestroy(compression_stream *stream) {
    OKStream *s = stream->state;
    os_unfair_lock_lock(&streamsLock);
    for (OKStream **p = &streams; *p; p = &(*p)->next)
        if (*p == s) { *p = s->next; break; }
    os_unfair_lock_unlock(&streamsLock);
    BrotliDecoderDestroyInstance(s->decoder);
    free(s);
    stream->state = NULL;
    return COMPRESSION_STATUS_OK;
}

size_t OKBrotliDecodeBuffer(uint8_t *dst, size_t dstSize, const uint8_t *src, size_t srcSize) {
    size_t size = dstSize;
    // Unlike the other algorithms, output that doesn't fit is a failure.
    return BrotliDecoderDecompress(srcSize, src, &size, dst) == BROTLI_DECODER_RESULT_SUCCESS ? size : 0;
}
