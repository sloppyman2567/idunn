// Idunn's zlib for the guest. The host's zlib compresses and decompresses
// through Host.c, and what works with files is done here. This is our own
// implementation of the public interface of zlib.h, not a copy of zlib.
#pragma once

#include "../LibSystem/LibSystem.h"

enum {
#define CALL(name) CALL_##name,
#include "Calls.def"
#undef CALL
};

enum {
    Z_NO_FLUSH,
    Z_PARTIAL_FLUSH,
    Z_SYNC_FLUSH,
    Z_FULL_FLUSH,
    Z_FINISH,
    Z_OK = 0,
    Z_STREAM_END = 1,
    Z_NEED_DICT = 2,
    Z_ERRNO = -1,
    Z_STREAM_ERROR = -2,
    Z_DATA_ERROR = -3,
    Z_MEM_ERROR = -4,
    Z_BUF_ERROR = -5,
    Z_VERSION_ERROR = -6,
    Z_DEFLATED = 8,
    WINDOW_BITS = 15,
    AS_GZIP = 16, // added to the window bits
};

struct state;
typedef struct {
    const unsigned char *next_in;
    unsigned avail_in;
    unsigned long total_in;
    unsigned char *next_out;
    unsigned avail_out;
    unsigned long total_out;
    const char *msg;
    struct state *state;
    void *(*zalloc)(void *opaque, unsigned count, unsigned size);
    void (*zfree)(void *opaque, void *address);
    void *opaque;
    int data_type;
    unsigned long adler;
    unsigned long reserved;
} z_stream;
_Static_assert(sizeof(z_stream) == 112, "the layout of zlib.h");

struct pair {
    long first, second;
};
struct pair host_call(long number, long a, long b, long c, long d, long e);

const char *zError(int error);
const char *zlibVersion(void);
unsigned long crc32(unsigned long value, const unsigned char *data, unsigned size);
int deflateInit2_(z_stream *stream, int level, int method, int window_bits, int memory_level,
                  int strategy, const char *version, int size);
int deflate(z_stream *stream, int flush);
int deflateEnd(z_stream *stream);
int deflateReset(z_stream *stream);
int deflateParams(z_stream *stream, int level, int strategy);
int inflateInit2_(z_stream *stream, int window_bits, const char *version, int size);
int inflate(z_stream *stream, int flush);
int inflateEnd(z_stream *stream);
int inflateReset(z_stream *stream);
