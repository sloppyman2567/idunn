// Compressed files with an interface like stdio's.
#include "Zlib.h"

int vsnprintf(char *restrict text, size_t size, const char *restrict pattern, va_list arguments);

typedef struct gzFile_s {
    // The macro gzgetc of zlib.h uses these three: decompressed data that was
    // not read yet, and the place in it.
    unsigned have;
    unsigned char *next;
    long position;

    int fd, is_writing;
    int is_plain; // not compressed. When reading, it is known after the start.
    int is_started, in_member;
    int at_end;   // of the file
    int was_past; // the program tried to read more than there is
    int level, strategy;
    long skip;  // to do before the next reading or writing
    long start; // where the file began
    unsigned size;
    unsigned char *in, *out;
    z_stream stream;
    int error;
    const char *message;
    char *path, *own_message;
} *gzFile;

enum { USUAL_SIZE = 8192 };

static int set_error(gzFile file, int error, const char *message) {
    free(file->own_message);
    file->own_message = NULL;
    file->error = error;
    file->message = message ? message : "";
    if (!message || error == Z_MEM_ERROR) return -1;
    size_t size = strlen(file->path) + strlen(message) + 3;
    file->own_message = malloc(size);
    if (file->own_message) {
        snprintf(file->own_message, size, "%s: %s", file->path, message);
        file->message = file->own_message;
    }
    return -1;
}

// ---- Opening ----

static gzFile open_file(const char *path, int fd, const char *mode) {
    int flags = -1, extra = 0;
    struct gzFile_s settings = {.size = USUAL_SIZE, .level = -1};
    for (; *mode; mode++) {
        if (*mode >= '0' && *mode <= '9') settings.level = *mode - '0';
        switch (*mode) {
        case 'r': flags = O_RDONLY; break;
        case 'w': flags = O_WRONLY | O_CREAT | O_TRUNC; break;
        case 'a': flags = O_WRONLY | O_CREAT | O_APPEND; break;
        case '+': return NULL;
        case 'x': extra |= O_EXCL; break;
        case 'e': extra |= O_CLOEXEC; break;
        case 'f': settings.strategy = 1; break;
        case 'h': settings.strategy = 2; break;
        case 'R': settings.strategy = 3; break;
        case 'F': settings.strategy = 4; break;
        case 'T': settings.is_plain = 1; break;
        }
    }
    if (flags == -1 || (flags == O_RDONLY && settings.is_plain)) return NULL;
    settings.is_writing = flags != O_RDONLY;
    gzFile file = malloc(sizeof *file);
    if (!file) return NULL;
    *file = settings;
    char name[32];
    if (!path) snprintf(name, sizeof name, "<fd:%d>", fd);
    file->path = strdup(path ? path : name);
    file->fd = fd >= 0 ? fd : open(path, flags | extra, 0666);
    if (!file->path || file->fd < 0) {
        free(file->path);
        free(file);
        return NULL;
    }
    if (flags & O_APPEND) lseek(file->fd, 0, SEEK_END);
    int saved = errno;
    file->start = lseek(file->fd, 0, SEEK_CUR);
    if (file->start < 0) file->start = 0; // a pipe
    errno = saved;
    return file;
}
EXPORT gzFile gzopen(const char *path, const char *mode) {
    return path ? open_file(path, -1, mode) : NULL;
}
EXPORT gzFile gzopen64(const char *path, const char *mode) { return gzopen(path, mode); }
EXPORT gzFile gzdopen(int fd, const char *mode) {
    return fd < 0 ? NULL : open_file(NULL, fd, mode);
}

EXPORT int gzbuffer(gzFile file, unsigned size) {
    if (!file || file->is_started || size > UINT_MAX / 2) return -1;
    file->size = size < 8 ? 8 : size;
    return 0;
}

// Get the buffers and the stream at the first use.
static int start(gzFile file) {
    if (file->is_started) return 0;
    file->in = malloc(file->size);
    file->out = malloc(2 * (size_t)file->size); // the first half is for gzungetc
    if (!file->in || !file->out) return set_error(file, Z_MEM_ERROR, "out of memory");
    int error = Z_OK;
    if (!file->is_writing) {
        error =
            inflateInit2_(&file->stream, WINDOW_BITS + AS_GZIP, zlibVersion(), sizeof file->stream);
    } else if (!file->is_plain) {
        error = deflateInit2_(&file->stream, file->level, Z_DEFLATED, WINDOW_BITS + AS_GZIP, 8,
                              file->strategy, zlibVersion(), sizeof file->stream);
    }
    if (error) return set_error(file, error, zError(error));
    file->stream.next_in = file->in;
    file->is_started = 1;
    return 0;
}

// ---- Reading ----

// Read behind the input that is still there. Returns 0 also at the end.
static int load(gzFile file) {
    z_stream *stream = &file->stream;
    if (stream->avail_in) memmove(file->in, stream->next_in, stream->avail_in);
    stream->next_in = file->in;
    while (stream->avail_in < file->size && !file->at_end) {
        ssize_t got = read(file->fd, file->in + stream->avail_in, file->size - stream->avail_in);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) return set_error(file, Z_ERRNO, strerror(errno));
        if (!got) file->at_end = 1;
        stream->avail_in += (unsigned)got;
        if (stream->avail_in >= 2) break; // a terminal gives no more now
    }
    return 0;
}

// Fill the empty output buffer. At the end of the data it stays empty.
static int fetch(gzFile file) {
    z_stream *stream = &file->stream;
    if (start(file)) return -1;
    unsigned char *out = file->out + file->size;
    while (!file->have) {
        if (!file->in_member) {
            if (stream->avail_in < 2 && load(file)) return -1;
            if (!stream->avail_in) return 0;
            int is_gzip =
                stream->avail_in >= 2 && stream->next_in[0] == 0x1f && stream->next_in[1] == 0x8b;
            if (is_gzip && !file->is_plain) {
                inflateReset(stream);
                file->in_member = 1;
            } else if (file->is_plain || !stream->total_in) {
                file->is_plain = 1;
                memcpy(out, stream->next_in, stream->avail_in);
                file->next = out;
                file->have = stream->avail_in;
                stream->avail_in = 0;
                return 0;
            } else { // something else follows the compressed data
                stream->avail_in = 0;
                file->at_end = 1;
                return 0;
            }
        }
        if (!stream->avail_in && load(file)) return -1;
        if (!stream->avail_in) {
            return set_error(file, Z_BUF_ERROR, "unexpected end of file");
        }
        stream->next_out = out;
        stream->avail_out = file->size;
        int result = inflate(stream, Z_NO_FLUSH);
        file->next = out;
        file->have = file->size - stream->avail_out;
        if (result == Z_STREAM_END) {
            file->in_member = 0;
        } else if (result != Z_OK && result != Z_BUF_ERROR) {
            if (result == Z_NEED_DICT) result = Z_DATA_ERROR;
            return set_error(file, result, stream->msg ? stream->msg : "compressed data error");
        }
    }
    return 0;
}

static int cannot_read(gzFile file) {
    return !file || file->is_writing || (file->error != Z_OK && file->error != Z_BUF_ERROR);
}

static size_t read_some(gzFile file, void *buffer, size_t size) {
    unsigned char *to = buffer;
    size_t done = 0;
    while (done < size || file->skip) {
        if (!file->have && fetch(file)) break;
        if (!file->have) {
            file->skip = 0;
            file->was_past = 1;
            break;
        }
        size_t wanted = file->skip ? (size_t)file->skip : size - done;
        unsigned count = wanted < file->have ? (unsigned)wanted : file->have;
        if (file->skip) {
            file->skip -= count;
        } else {
            if (to) memcpy(to + done, file->next, count);
            done += count;
        }
        file->next += count;
        file->have -= count;
        file->position += count;
    }
    return done;
}

EXPORT int gzread(gzFile file, void *buffer, unsigned size) {
    if (cannot_read(file)) return -1;
    if (size > INT_MAX) return set_error(file, Z_STREAM_ERROR, "request does not fit in an int");
    size_t done = read_some(file, buffer, size);
    return !done && file->error != Z_OK && file->error != Z_BUF_ERROR ? -1 : (int)done;
}
EXPORT size_t gzfread(void *buffer, size_t size, size_t count, gzFile file) {
    size_t all;
    if (cannot_read(file) || !size) return 0;
    if (__builtin_mul_overflow(size, count, &all)) {
        set_error(file, Z_STREAM_ERROR, "request does not fit in a size_t");
        return 0;
    }
    return read_some(file, buffer, all) / size;
}
EXPORT int gzgetc(gzFile file) {
    unsigned char c;
    return gzread(file, &c, 1) == 1 ? c : -1;
}
EXPORT int gzgetc_(gzFile file) { return gzgetc(file); }

EXPORT int gzungetc(int c, gzFile file) {
    if (cannot_read(file) || c < 0 || start(file)) return -1;
    if (file->skip) read_some(file, NULL, 0);
    if (!file->have) file->next = file->out + file->size;
    if (file->next == file->out)
        return set_error(file, Z_DATA_ERROR, "out of room to push characters");
    *--file->next = (unsigned char)c;
    file->have++;
    file->position--;
    file->was_past = 0;
    return c;
}

EXPORT char *gzgets(gzFile file, char *text, int size) {
    if (cannot_read(file) || !text || size < 1) return NULL;
    if (file->skip) read_some(file, NULL, 0);
    size_t done = 0, room = (size_t)size - 1;
    while (done < room) {
        if (!file->have && fetch(file)) break;
        if (!file->have) {
            file->was_past = 1;
            break;
        }
        size_t count = room - done < file->have ? room - done : file->have;
        const unsigned char *line = memchr(file->next, '\n', count);
        if (line) count = (size_t)(line - file->next) + 1;
        read_some(file, text + done, count);
        done += count;
        if (line) break;
    }
    if (!done) return NULL;
    text[done] = 0;
    return text;
}

EXPORT int gzdirect(gzFile file) {
    if (!file) return 0;
    if (!file->is_writing && !file->is_started && !file->have) fetch(file);
    return file->is_plain;
}
EXPORT int gzeof(gzFile file) { return file && !file->is_writing && file->was_past; }

// ---- Writing ----

static int write_out(gzFile file, const unsigned char *data, size_t size) {
    while (size) {
        ssize_t count = write(file->fd, data, size);
        if (count < 0 && errno == EINTR) continue;
        if (count < 0) return set_error(file, Z_ERRNO, strerror(errno));
        data += count;
        size -= (size_t)count;
    }
    return 0;
}

// Compress what is in the buffer.
static int compress_buffer(gzFile file, int flush) {
    z_stream *stream = &file->stream;
    if (start(file)) return -1;
    if (file->is_plain) {
        int result = write_out(file, stream->next_in, stream->avail_in);
        stream->next_in = file->in;
        stream->avail_in = 0;
        return result;
    }
    int result;
    do {
        stream->next_out = file->out;
        stream->avail_out = 2 * file->size;
        result = deflate(stream, flush);
        if (result == Z_STREAM_ERROR)
            return set_error(file, result, "internal error: deflate stream corrupt");
        if (write_out(file, file->out, 2 * (size_t)file->size - stream->avail_out)) return -1;
    } while (!stream->avail_out);
    if (flush == Z_FINISH) deflateReset(stream); // more would be a member of its own
    stream->next_in = file->in;
    return 0;
}

static int cannot_write(gzFile file) { return !file || !file->is_writing || file->error != Z_OK; }

// NULL writes zeros.
static size_t write_some(gzFile file, const void *data, size_t size) {
    const unsigned char *from = data;
    if (start(file)) return 0;
    if (file->skip) {
        size_t zeros = (size_t)file->skip;
        file->skip = 0;
        if (write_some(file, NULL, zeros) != zeros) return 0;
    }
    z_stream *stream = &file->stream;
    for (size_t left = size; left;) {
        size_t room = file->size - stream->avail_in, count = left < room ? left : room;
        unsigned char *to = file->in + stream->avail_in;
        if (from) {
            memcpy(to, from + (size - left), count);
        } else {
            memset(to, 0, count);
        }
        stream->avail_in += (unsigned)count;
        file->position += (long)count;
        left -= count;
        if (stream->avail_in == file->size && compress_buffer(file, Z_NO_FLUSH)) return 0;
    }
    return size;
}

EXPORT int gzwrite(gzFile file, const void *data, unsigned size) {
    if (cannot_write(file)) return 0;
    if (size > INT_MAX) {
        set_error(file, Z_DATA_ERROR, "requested length does not fit in int");
        return 0;
    }
    return size ? (int)write_some(file, data, size) : 0;
}
EXPORT size_t gzfwrite(const void *data, size_t size, size_t count, gzFile file) {
    size_t all;
    if (cannot_write(file) || !size) return 0;
    if (__builtin_mul_overflow(size, count, &all)) {
        set_error(file, Z_STREAM_ERROR, "request does not fit in a size_t");
        return 0;
    }
    return all ? write_some(file, data, all) / size : 0;
}
EXPORT int gzputc(gzFile file, int c) {
    unsigned char byte = (unsigned char)c;
    return gzwrite(file, &byte, 1) == 1 ? byte : -1;
}
EXPORT int gzputs(gzFile file, const char *text) {
    size_t size = strlen(text);
    if (cannot_write(file) || size > INT_MAX) return -1;
    return write_some(file, text, size) == size ? (int)size : -1;
}
EXPORT int gzvprintf(gzFile file, const char *pattern, va_list arguments) {
    if (cannot_write(file)) return Z_STREAM_ERROR;
    va_list again;
    va_copy(again, arguments);
    char small[256], *text = small;
    int size = vsnprintf(small, sizeof small, pattern, arguments);
    if (size >= (int)sizeof small) {
        text = malloc((size_t)size + 1);
        if (text) vsnprintf(text, (size_t)size + 1, pattern, again);
    }
    va_end(again);
    int result = size > 0 && text ? (int)write_some(file, text, (size_t)size) : 0;
    if (text != small) free(text);
    return file->error ? file->error : result;
}
EXPORT int gzprintf(gzFile file, const char *pattern, ...)
    VARIADIC(pattern, gzvprintf(file, pattern, arguments))

        EXPORT int gzflush(gzFile file, int flush) {
    if (cannot_write(file)) return Z_STREAM_ERROR;
    if (flush < 0 || flush > Z_FINISH) return Z_STREAM_ERROR;
    if (file->skip) write_some(file, NULL, 0);
    compress_buffer(file, flush);
    return file->error;
}
EXPORT int gzsetparams(gzFile file, int level, int strategy) {
    if (cannot_write(file) || file->is_plain) return Z_STREAM_ERROR;
    if (file->skip) write_some(file, NULL, 0);
    if (file->is_started) {
        // What was written before keeps the old settings.
        if (compress_buffer(file, 5)) return file->error; // Z_BLOCK
        deflateParams(&file->stream, level, strategy);
    }
    file->level = level;
    file->strategy = strategy;
    return Z_OK;
}

// ---- Places ----

EXPORT int gzrewind(gzFile file) {
    if (cannot_read(file) || lseek(file->fd, file->start, SEEK_SET) < 0) return -1;
    file->have = 0;
    file->position = file->skip = 0;
    file->at_end = file->was_past = file->in_member = file->is_plain = 0;
    file->stream.avail_in = 0;
    file->stream.total_in = 0;
    set_error(file, Z_OK, NULL);
    return 0;
}
EXPORT long gzseek64(gzFile file, long offset, int from) {
    if (!file || (file->error != Z_OK && file->error != Z_BUF_ERROR)) return -1;
    if (from != SEEK_SET && from != SEEK_CUR) return -1;
    long here = file->position + file->skip, target = from == SEEK_SET ? offset : here + offset;
    if (target < 0) return -1;
    if (target < file->position) {
        if (file->is_writing || gzrewind(file)) return -1;
    }
    file->skip = target - file->position;
    file->was_past = 0;
    // What is in the buffer is skipped now, because gzgetc may be a macro.
    if (!file->is_writing) {
        unsigned count = file->skip < file->have ? (unsigned)file->skip : file->have;
        file->next += count;
        file->have -= count;
        file->position += count;
        file->skip -= count;
    }
    return target;
}
EXPORT long gzseek(gzFile file, long offset, int from) { return gzseek64(file, offset, from); }
EXPORT long gztell64(gzFile file) { return file ? file->position + file->skip : -1; }
EXPORT long gztell(gzFile file) { return gztell64(file); }
EXPORT long gzoffset64(gzFile file) {
    long offset = file ? lseek(file->fd, 0, SEEK_CUR) : -1;
    return offset < 0 || file->is_writing ? offset : offset - file->stream.avail_in;
}
EXPORT long gzoffset(gzFile file) { return gzoffset64(file); }

// ---- The end ----

EXPORT const char *gzerror(gzFile file, int *error) {
    if (!file) return NULL;
    if (error) *error = file->error;
    return file->message ? file->message : "";
}
EXPORT void gzclearerr(gzFile file) {
    if (!file) return;
    if (!file->is_writing) file->at_end = file->was_past = 0;
    set_error(file, Z_OK, NULL);
}

EXPORT int gzclose(gzFile file) {
    if (!file) return Z_STREAM_ERROR;
    int result = Z_OK;
    if (file->is_writing) {
        // An empty file still gets a header.
        if (file->error == Z_OK) {
            if (file->skip) write_some(file, NULL, 0);
            compress_buffer(file, Z_FINISH);
        }
        result = file->error;
        if (!file->is_plain && file->is_started) deflateEnd(&file->stream);
    } else {
        if (file->error == Z_BUF_ERROR) result = Z_BUF_ERROR;
        if (file->is_started) inflateEnd(&file->stream);
    }
    if (close(file->fd) && result == Z_OK) result = Z_ERRNO;
    free(file->in);
    free(file->out);
    free(file->own_message);
    free(file->path);
    free(file);
    return result;
}
EXPORT int gzclose_r(gzFile file) {
    return file && !file->is_writing ? gzclose(file) : Z_STREAM_ERROR;
}
EXPORT int gzclose_w(gzFile file) {
    return file && file->is_writing ? gzclose(file) : Z_STREAM_ERROR;
}
