// Streams, and the functions that compress or decompress one block of memory.
#include "Zlib.h"

// The host has the stream itself, under this number.
struct state {
    long number;
    char message[64];      // the host writes it
    unsigned char *window; // for inflateBack
    unsigned window_size;
};

EXPORT const char *zlibVersion(void) { return "1.2.12"; }
EXPORT unsigned long zlibCompileFlags(void) { return 0xa9; } // the sizes of the types

EXPORT const char *zError(int error) {
    static const char *const messages[] = {
        "need dictionary",     "stream end",   "",
        "file error",          "stream error", "data error",
        "insufficient memory", "buffer error", "incompatible version"};
    return error > Z_NEED_DICT || error < Z_VERSION_ERROR ? "" : messages[Z_NEED_DICT - error];
}

static void *default_allocate(void *opaque, unsigned count, unsigned size) {
    (void)opaque;
    return calloc(count, size);
}
static void default_free(void *opaque, void *address) {
    (void)opaque;
    free(address);
}

static long number_of(const z_stream *stream) {
    return stream && stream->state ? stream->state->number : 0; // which is never a stream
}

// Make the guest's part of a stream. Returns an error.
static int prepare(z_stream *stream, const char *version, int size) {
    if (!version || version[0] != '1' || size != sizeof *stream) return Z_VERSION_ERROR;
    if (!stream) return Z_STREAM_ERROR;
    stream->msg = NULL;
    if (!stream->zalloc) {
        stream->zalloc = default_allocate;
        stream->opaque = NULL;
    }
    if (!stream->zfree) stream->zfree = default_free;
    stream->state = stream->zalloc(stream->opaque, 1, sizeof *stream->state);
    if (!stream->state) return Z_MEM_ERROR;
    memset(stream->state, 0, sizeof *stream->state);
    return Z_OK;
}
static void forget(z_stream *stream) {
    stream->zfree(stream->opaque, stream->state);
    stream->state = NULL;
}
// Take over what the host answered to the start of a stream.
static int begin(z_stream *stream, struct pair answer) {
    if ((int)answer.first != Z_OK) {
        forget(stream);
        return (int)answer.first;
    }
    stream->state->number = answer.second;
    stream->total_in = stream->total_out = 0;
    stream->data_type = 2; // unknown
    return Z_OK;
}

EXPORT int deflateInit2_(z_stream *stream, int level, int method, int window_bits, int memory_level,
                         int strategy, const char *version, int size) {
    int error = prepare(stream, version, size);
    if (error) return error;
    stream->adler = window_bits <= WINDOW_BITS; // where a CRC starts, or an Adler-32
    return begin(stream,
                 host_call(CALL_deflate_init, level, method, window_bits, memory_level, strategy));
}
EXPORT int deflateInit_(z_stream *stream, int level, const char *version, int size) {
    return deflateInit2_(stream, level, Z_DEFLATED, WINDOW_BITS, 8, 0, version, size);
}
EXPORT int inflateInit2_(z_stream *stream, int window_bits, const char *version, int size) {
    int error = prepare(stream, version, size);
    if (error) return error;
    if (window_bits >= 0) stream->adler = window_bits <= WINDOW_BITS;
    return begin(stream, host_call(CALL_inflate_init, window_bits, 0, 0, 0, 0));
}
EXPORT int inflateInit_(z_stream *stream, const char *version, int size) {
    return inflateInit2_(stream, WINDOW_BITS, version, size);
}

static int end(z_stream *stream) {
    if (!number_of(stream)) return Z_STREAM_ERROR;
    int result = (int)host_call(CALL_end, stream->state->number, 0, 0, 0, 0).first;
    forget(stream);
    return result;
}
EXPORT int deflateEnd(z_stream *stream) { return end(stream); }
EXPORT int inflateEnd(z_stream *stream) { return end(stream); }

// A call that works with the stream's buffers.
static int run(long call, z_stream *stream, int a, int b) {
    if (!number_of(stream)) return Z_STREAM_ERROR;
    struct state *state = stream->state;
    return (int)host_call(call, state->number, (long)stream, a, b, (long)state->message).first;
}
EXPORT int deflate(z_stream *stream, int flush) {
    if (flush < Z_NO_FLUSH || flush > 5) return Z_STREAM_ERROR; // Z_BLOCK is the last
    if (stream && stream->state && stream->next_out && !stream->avail_out) {
        stream->msg = zError(Z_BUF_ERROR);
        return Z_BUF_ERROR;
    }
    return run(CALL_run, stream, flush, 0);
}
EXPORT int inflate(z_stream *stream, int flush) { return run(CALL_run, stream, flush, 0); }
EXPORT int inflateSync(z_stream *stream) { return run(CALL_sync, stream, 0, 0); }
EXPORT int deflateParams(z_stream *stream, int level, int strategy) {
    return run(CALL_parameters, stream, level, strategy);
}

static int reset(long call, z_stream *stream, int window_bits) {
    struct pair answer = host_call(call, number_of(stream), window_bits, 0, 0, 0);
    if ((int)answer.first != Z_OK) return (int)answer.first;
    stream->adler = (unsigned long)answer.second;
    stream->total_in = stream->total_out = 0;
    stream->msg = NULL;
    return Z_OK;
}
EXPORT int deflateReset(z_stream *stream) { return reset(CALL_reset, stream, 0); }
EXPORT int inflateReset(z_stream *stream) { return reset(CALL_reset, stream, 0); }
EXPORT int deflateResetKeep(z_stream *stream) { return reset(CALL_reset_keep, stream, 0); }
EXPORT int inflateResetKeep(z_stream *stream) { return reset(CALL_reset_keep, stream, 0); }
EXPORT int inflateReset2(z_stream *stream, int window_bits) {
    return reset(CALL_inflate_reset, stream, window_bits);
}
static int set_dictionary(z_stream *stream, const unsigned char *data, unsigned size) {
    return (int)host_call(CALL_set_dictionary, number_of(stream), (long)data, size, (long)stream, 0)
        .first;
}
EXPORT int deflateSetDictionary(z_stream *stream, const unsigned char *data, unsigned size) {
    return data ? set_dictionary(stream, data, size) : Z_STREAM_ERROR;
}
EXPORT int inflateSetDictionary(z_stream *stream, const unsigned char *data, unsigned size) {
    return set_dictionary(stream, data, size);
}

static int get_dictionary(z_stream *stream, unsigned char *data, unsigned *size) {
    struct pair answer = host_call(CALL_get_dictionary, number_of(stream), (long)data, 0, 0, 0);
    if ((int)answer.first == Z_OK && size) *size = (unsigned)answer.second;
    return (int)answer.first;
}
EXPORT int deflateGetDictionary(z_stream *stream, unsigned char *data, unsigned *size) {
    return get_dictionary(stream, data, size);
}
EXPORT int inflateGetDictionary(z_stream *stream, unsigned char *data, unsigned *size) {
    return get_dictionary(stream, data, size);
}

static int copy(z_stream *to, z_stream *from) {
    if (!to || !number_of(from)) return Z_STREAM_ERROR;
    struct state *state = from->zalloc(from->opaque, 1, sizeof *state);
    if (!state) return Z_MEM_ERROR;
    struct pair answer = host_call(CALL_copy, from->state->number, 0, 0, 0, 0);
    if ((int)answer.first != Z_OK) {
        from->zfree(from->opaque, state);
        return (int)answer.first;
    }
    *state = *from->state;
    state->number = answer.second;
    *to = *from;
    to->state = state;
    if (to->msg == from->state->message) to->msg = state->message;
    return Z_OK;
}
EXPORT int deflateCopy(z_stream *to, z_stream *from) { return copy(to, from); }
EXPORT int inflateCopy(z_stream *to, z_stream *from) { return copy(to, from); }

EXPORT int deflateTune(z_stream *stream, int good, int lazy, int nice, int chain) {
    return (int)host_call(CALL_tune, number_of(stream), good, lazy, nice, chain).first;
}
static int prime(z_stream *stream, int bits, int value) {
    return (int)host_call(CALL_prime, number_of(stream), bits, value, 0, 0).first;
}
EXPORT int deflatePrime(z_stream *stream, int bits, int value) {
    return prime(stream, bits, value);
}
EXPORT int inflatePrime(z_stream *stream, int bits, int value) {
    return prime(stream, bits, value);
}
EXPORT int deflatePending(z_stream *stream, unsigned *bytes, int *bits) {
    struct pair answer = host_call(CALL_pending, number_of(stream), 0, 0, 0, 0);
    if ((int)answer.first != Z_OK) return (int)answer.first;
    if (bytes) *bytes = (unsigned)answer.second;
    if (bits) *bits = (int)(answer.second >> 32);
    return Z_OK;
}
EXPORT long inflateMark(z_stream *stream) {
    return number_of(stream) ? host_call(CALL_mark, stream->state->number, 0, 0, 0, 0).first
                             : -(1L << 16);
}

// Enough for every zlib and its settings: blocks of 5 bytes for each 16 KiB
// that does not shrink, up to an eighth more for its fastest method, and the
// largest header.
EXPORT unsigned long compressBound(unsigned long size) {
    return size + (size >> 3) + (size >> 12) + 64;
}
EXPORT unsigned long deflateBound(z_stream *stream, unsigned long size) {
    if (!number_of(stream)) return compressBound(size);
    return (unsigned long)host_call(CALL_bound, stream->state->number, (long)size, 0, 0, 0).first;
}

// ---- One block of memory ----

// Run a stream over buffers that may be larger than its counters. Returns the
// last result; *out_size becomes the size of the output.
static int run_all(z_stream *stream, int (*step)(z_stream *, int), unsigned char *out,
                   unsigned long *out_size, const unsigned char *in, unsigned long *in_size) {
    unsigned long in_left = *in_size, out_left = *out_size;
    int result;
    stream->next_in = in;
    stream->next_out = out;
    stream->avail_in = stream->avail_out = 0;
    do {
        if (!stream->avail_in) {
            stream->avail_in = in_left > UINT_MAX ? UINT_MAX : (unsigned)in_left;
            in_left -= stream->avail_in;
        }
        if (!stream->avail_out) {
            stream->avail_out = out_left > UINT_MAX ? UINT_MAX : (unsigned)out_left;
            out_left -= stream->avail_out;
        }
        result = step(stream, in_left ? Z_NO_FLUSH : Z_FINISH);
    } while (result == Z_OK && (stream->avail_out || out_left));
    *out_size = (unsigned long)(stream->next_out - out);
    *in_size = (unsigned long)(stream->next_in - in);
    return result;
}

EXPORT int compress2(unsigned char *out, unsigned long *out_size, const unsigned char *in,
                     unsigned long in_size, int level) {
    z_stream stream = {0};
    int error = deflateInit_(&stream, level, zlibVersion(), sizeof stream);
    if (error) return error;
    int result = run_all(&stream, deflate, out, out_size, in, &in_size);
    deflateEnd(&stream);
    return result == Z_STREAM_END ? Z_OK : result == Z_OK ? Z_BUF_ERROR : result;
}
EXPORT int compress(unsigned char *out, unsigned long *out_size, const unsigned char *in,
                    unsigned long in_size) {
    return compress2(out, out_size, in, in_size, -1);
}

EXPORT int uncompress2(unsigned char *out, unsigned long *out_size, const unsigned char *in,
                       unsigned long *in_size) {
    z_stream stream = {0};
    int error = inflateInit_(&stream, zlibVersion(), sizeof stream);
    if (error) return error;
    unsigned long all = *in_size, room = *out_size;
    unsigned char nothing;
    // zlib needs a place even for no output.
    int result = run_all(&stream, inflate, room ? out : &nothing, out_size, in, in_size);
    inflateEnd(&stream);
    if (result == Z_STREAM_END) return Z_OK;
    if (result == Z_NEED_DICT) return Z_DATA_ERROR;
    // Without more input the data is damaged, or else the room is too small.
    if (result == Z_BUF_ERROR && *in_size == all && *out_size < room) return Z_DATA_ERROR;
    return result == Z_OK ? Z_BUF_ERROR : result;
}
EXPORT int uncompress(unsigned char *out, unsigned long *out_size, const unsigned char *in,
                      unsigned long in_size) {
    return uncompress2(out, out_size, in, &in_size);
}

// ---- Decompressing with callbacks ----

typedef unsigned read_function(void *argument, const unsigned char **data);
typedef int write_function(void *argument, unsigned char *data, unsigned size);

EXPORT int inflateBackInit_(z_stream *stream, int window_bits, unsigned char *window,
                            const char *version, int size) {
    if (!window || window_bits < 8 || window_bits > WINDOW_BITS) return Z_STREAM_ERROR;
    int error = inflateInit2_(stream, -window_bits, version, size);
    if (error) return error;
    stream->state->window = window;
    stream->state->window_size = 1u << window_bits;
    return Z_OK;
}
EXPORT int inflateBackEnd(z_stream *stream) { return end(stream); }

// The program's window is only the buffer for the output, because the host has
// a window of its own.
EXPORT int inflateBack(z_stream *stream, read_function *read, void *read_argument,
                       write_function *write, void *write_argument) {
    if (!number_of(stream) || !stream->state->window) return Z_STREAM_ERROR;
    struct state *state = stream->state;
    int result = inflateReset(stream);
    if (result != Z_OK) return result;
    if (!stream->next_in) stream->avail_in = 0;
    do {
        stream->next_out = state->window;
        stream->avail_out = state->window_size;
        do {
            if (!stream->avail_in) {
                const unsigned char *data = NULL;
                unsigned size = read(read_argument, &data);
                if (!size) {
                    stream->next_in = NULL; // tells whose fault it was
                    return Z_BUF_ERROR;
                }
                stream->next_in = data;
                stream->avail_in = size;
            }
            result = inflate(stream, Z_NO_FLUSH);
            // The rest of the output may need no more input.
            if (result == Z_BUF_ERROR) result = Z_OK;
        } while (result == Z_OK && stream->avail_out);
        unsigned made = state->window_size - stream->avail_out;
        if (made && result >= Z_OK && write(write_argument, state->window, made)) {
            return Z_BUF_ERROR;
        }
    } while (result == Z_OK);
    return result;
}
