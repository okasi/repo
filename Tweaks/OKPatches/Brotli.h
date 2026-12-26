// libcompression's Brotli decoding, done by the fixed decoder in vendor/brotli.
// Plain C with no hooking in it, so it can be checked against Apple's on a Mac.
#pragma once
#include <compression.h>
#include <stdbool.h>

compression_status OKBrotliStreamInit(compression_stream *stream);
// Whether the stream was set up by OKBrotliStreamInit; the two below only take those.
bool OKBrotliOwns(const compression_stream *stream);
compression_status OKBrotliStreamProcess(compression_stream *stream, int flags);
compression_status OKBrotliStreamDestroy(compression_stream *stream);
size_t OKBrotliDecodeBuffer(uint8_t *dst, size_t dstSize, const uint8_t *src, size_t srcSize);
