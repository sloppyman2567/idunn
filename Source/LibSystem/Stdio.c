// Streams and the printf family.
#include "Thread.h"

// The values feof_unlocked and ferror_unlocked test in the macOS headers.
enum {
    LINE_BUFFERED = 0x01,
    UNBUFFERED = 0x02,
    READING = 0x04,
    WRITING = 0x08,
    READ_WRITE = 0x10, // may change between reading and writing
    AT_EOF = 0x20,
    FAILED = 0x40,
    OWN_BUFFER = 0x80, // free the buffer when the stream closes
};

#define BUFFER_SIZE 16384
#define PUSHBACK 8 // room in front of the buffer for ungetc

static FILE streams[3] = {
    {._flags = READING, ._file = 0, .next = &streams[1], .in_use = 1},
    {._flags = WRITING, ._file = 1, .next = &streams[2], .in_use = 1},
    {._flags = WRITING | UNBUFFERED, ._file = 2, .in_use = 1},
};
EXPORT FILE *__stdinp = &streams[0];
EXPORT FILE *__stdoutp = &streams[1];
EXPORT FILE *__stderrp = &streams[2];
static FILE *all_streams = &streams[0];
struct lock streams_lock; // for opening. Streams never leave the list.

// Every public function holds its stream's lock, which one thread can take
// several times (flockfile).
EXPORT void flockfile(FILE *stream) {
    struct thread *self = current_thread();
    if (__atomic_load_n(&stream->owner, __ATOMIC_RELAXED) != self) {
        acquire(&stream->lock);
        __atomic_store_n(&stream->owner, self, __ATOMIC_RELAXED);
    }
    stream->depth++;
}
EXPORT int ftrylockfile(FILE *stream) {
    struct thread *self = current_thread();
    if (__atomic_load_n(&stream->owner, __ATOMIC_RELAXED) != self) {
        if (!os_unfair_lock_trylock(&stream->lock)) return -1;
        __atomic_store_n(&stream->owner, self, __ATOMIC_RELAXED);
    }
    stream->depth++;
    return 0;
}
EXPORT void funlockfile(FILE *stream) {
    if (--stream->depth) return;
    __atomic_store_n(&stream->owner, NULL, __ATOMIC_RELAXED);
    release(&stream->lock);
}

// A thread that is not here can never unlock its stream.
void free_streams_of_other_threads(void) {
    for (FILE *stream = all_streams; stream; stream = stream->next) {
        if (stream->owner == current_thread()) continue;
        stream->lock = (struct lock){0};
        stream->owner = NULL;
        stream->depth = 0;
    }
}

static void unlock_at_return(FILE **stream) { funlockfile(*stream); }
#define HOLD(stream)                                                                               \
    __attribute__((cleanup(unlock_at_return))) FILE *held = (stream);                              \
    flockfile(held)

static int fail(FILE *stream, int error) {
    errno = error;
    stream->_flags |= FAILED;
    return EOF;
}

static int make_buffer(FILE *stream) {
    if (stream->_bf.base) return 0;
    unsigned char *memory = malloc(BUFFER_SIZE + PUSHBACK);
    if (!memory) return EOF;
    stream->_bf = (struct buffer){memory + PUSHBACK, BUFFER_SIZE};
    stream->_p = stream->_bf.base;
    stream->_flags |= OWN_BUFFER;
    int saved = errno;
    if (!(stream->_flags & UNBUFFERED) && isatty(stream->_file)) {
        stream->_flags |= LINE_BUFFERED;
    }
    errno = saved;
    return 0;
}

// Write out what the buffer holds. What cannot be written is dropped.
static int flush(FILE *stream) {
    if (!(stream->_flags & WRITING) || !stream->_bf.base) return 0;
    unsigned char *next = stream->_bf.base, *end = stream->_p;
    stream->_p = next;
    while (next < end) {
        ssize_t written = write(stream->_file, next, (size_t)(end - next));
        if (written <= 0) {
            stream->_flags |= FAILED;
            return EOF;
        }
        next += written;
    }
    return 0;
}

static FILE *first_stream(void) { return __atomic_load_n(&all_streams, __ATOMIC_ACQUIRE); }

EXPORT int fflush(FILE *stream) {
    if (stream) {
        HOLD(stream);
        return flush(stream);
    }
    int result = 0;
    for (stream = first_stream(); stream; stream = stream->next) {
        // Another thread may hold a stream while it waits for input.
        if (!(stream->_flags & WRITING)) continue;
        HOLD(stream);
        result |= flush(stream);
    }
    return result;
}

// Without locks, because the other threads may hold them for good.
void flush_at_exit(void) {
    for (FILE *stream = first_stream(); stream; stream = stream->next) flush(stream);
}

// Forget buffered input and put the file offset where the reader is.
static void drop_input(FILE *stream) {
    if (stream->_r > 0) {
        int saved = errno;
        lseek(stream->_file, -stream->_r, SEEK_CUR);
        errno = saved;
    }
    stream->_r = 0;
    if (stream->_bf.base) stream->_p = stream->_bf.base;
}

static int start_writing(FILE *stream) {
    if (!(stream->_flags & WRITING)) {
        if (!(stream->_flags & READ_WRITE)) return fail(stream, EBADF);
        drop_input(stream);
        stream->_flags = (short)((stream->_flags & ~(READING | AT_EOF)) | WRITING);
    }
    return make_buffer(stream);
}

static int start_reading(FILE *stream) {
    if (!(stream->_flags & READING)) {
        if (!(stream->_flags & READ_WRITE)) return fail(stream, EBADF);
        if (flush(stream)) return EOF;
        stream->_flags = (short)((stream->_flags & ~WRITING) | READING);
        stream->_r = 0;
    }
    return make_buffer(stream);
}

static int put_bytes(FILE *stream, const char *data, size_t size) {
    unsigned char *end = stream->_bf.base + stream->_bf.size;
    while (size) {
        if (stream->_p == end && flush(stream)) return EOF;
        size_t room = (size_t)(end - stream->_p);
        size_t part = size < room ? size : room;
        memcpy(stream->_p, data, part);
        stream->_p += part;
        data += part;
        size -= part;
    }
    return 0;
}

// Every public call ends here, so each one writes to stderr at once.
static int finish_writing(FILE *stream, int newline) {
    int now = stream->_flags & UNBUFFERED || (stream->_flags & LINE_BUFFERED && newline);
    return now ? flush(stream) : 0;
}

EXPORT size_t fwrite(const void *restrict data, size_t size, size_t count, FILE *restrict stream) {
    HOLD(stream);
    size_t total;
    if (__builtin_mul_overflow(size, count, &total)) {
        fail(stream, EOVERFLOW);
        return 0;
    }
    if (total == 0 || start_writing(stream) || put_bytes(stream, data, total)) return 0;
    int newline = stream->_flags & LINE_BUFFERED && memchr(data, '\n', total);
    return finish_writing(stream, newline) ? 0 : count;
}

EXPORT int fputs(const char *restrict text, FILE *restrict stream) {
    HOLD(stream);
    size_t size = strlen(text);
    return fwrite(text, 1, size, stream) == size ? 0 : EOF;
}

EXPORT int fputc(int c, FILE *stream) {
    HOLD(stream);
    char value = (char)c;
    if (start_writing(stream) || put_bytes(stream, &value, 1)) return EOF;
    return finish_writing(stream, value == '\n') ? EOF : (unsigned char)value;
}
EXPORT int putc(int c, FILE *stream) { return fputc(c, stream); }
EXPORT int putchar(int c) { return fputc(c, __stdoutp); }

// What the inline putc and getc of the macOS headers call.
EXPORT int __swbuf(int c, FILE *stream) {
    HOLD(stream);
    stream->_w = 0;
    return fputc(c, stream);
}

EXPORT int puts(const char *text) {
    HOLD(__stdoutp);
    if (start_writing(__stdoutp) || put_bytes(__stdoutp, text, strlen(text)) ||
        put_bytes(__stdoutp, "\n", 1)) {
        return EOF;
    }
    return finish_writing(__stdoutp, 1) ? EOF : '\n';
}

// Read more input. Returns EOF at the end or on an error.
static int fill(FILE *stream) {
    stream->_r = 0;
    if (start_reading(stream)) return EOF;
    // A question printed without a newline should show before the answer.
    if (stream->_flags & (LINE_BUFFERED | UNBUFFERED) && __stdoutp->_flags & LINE_BUFFERED) {
        // Never wait for it: another thread may hold it and want this stream.
        if (!ftrylockfile(__stdoutp)) {
            flush(__stdoutp);
            funlockfile(__stdoutp);
        }
    }
    size_t size = stream->_flags & UNBUFFERED ? 1 : (size_t)stream->_bf.size;
    ssize_t count = read(stream->_file, stream->_bf.base, size);
    stream->_p = stream->_bf.base;
    if (count <= 0) {
        stream->_flags |= count < 0 ? FAILED : AT_EOF;
        return EOF;
    }
    stream->_r = (int)count;
    return 0;
}

EXPORT int __srget(FILE *stream) {
    HOLD(stream);
    if (fill(stream)) return EOF;
    stream->_r--;
    return *stream->_p++;
}

EXPORT int fgetc(FILE *stream) {
    HOLD(stream);
    if (stream->_r <= 0) return __srget(stream);
    stream->_r--;
    return *stream->_p++;
}
EXPORT int getc(FILE *stream) { return fgetc(stream); }
EXPORT int getchar(void) { return fgetc(__stdinp); }
// The lock can be taken again, so these need no versions without it.
EXPORT int getc_unlocked(FILE *stream) { return fgetc(stream); }
EXPORT int getchar_unlocked(void) { return fgetc(__stdinp); }
EXPORT int putc_unlocked(int c, FILE *stream) { return fputc(c, stream); }
EXPORT int putchar_unlocked(int c) { return fputc(c, __stdoutp); }

EXPORT int ungetc(int c, FILE *stream) {
    HOLD(stream);
    if (c == EOF || start_reading(stream)) return EOF;
    if (stream->_r < 0) stream->_r = 0; // left by the inline getc
    if (stream->_p == stream->_bf.base - PUSHBACK) return EOF;
    *--stream->_p = (unsigned char)c;
    stream->_r++;
    stream->_flags &= ~AT_EOF;
    return (unsigned char)c;
}

EXPORT size_t fread(void *restrict data, size_t size, size_t count, FILE *restrict stream) {
    HOLD(stream);
    size_t total;
    if (__builtin_mul_overflow(size, count, &total)) {
        fail(stream, EOVERFLOW);
        return 0;
    }
    if (total == 0) return 0;
    size_t done = 0;
    while (done < total) {
        if (stream->_r <= 0 && fill(stream)) break;
        size_t part = total - done < (size_t)stream->_r ? total - done : (size_t)stream->_r;
        memcpy((char *)data + done, stream->_p, part);
        stream->_p += part;
        stream->_r -= (int)part;
        done += part;
    }
    return done / size;
}

EXPORT char *fgets(char *restrict text, int size, FILE *restrict stream) {
    HOLD(stream);
    if (size <= 0) {
        errno = EINVAL;
        return NULL;
    }
    int count = 0;
    while (count < size - 1) {
        int c = fgetc(stream);
        if (c == EOF) {
            if (count == 0 || stream->_flags & FAILED) return NULL;
            break;
        }
        text[count++] = (char)c;
        if (c == '\n') break;
    }
    text[count] = 0;
    return text;
}

EXPORT ssize_t getdelim(char **restrict line, size_t *restrict capacity, int stop,
                        FILE *restrict stream) {
    HOLD(stream);
    size_t count = 0;
    for (int c = 0; c != stop;) {
        c = fgetc(stream);
        if (c == EOF) {
            if (count == 0 || stream->_flags & FAILED) return -1;
            break;
        }
        if (!*line || count + 2 > *capacity) {
            size_t larger = *line && *capacity > 60 ? *capacity * 2 : 120;
            char *moved = realloc(*line, larger);
            if (!moved) return -1;
            *line = moved;
            *capacity = larger;
        }
        (*line)[count++] = (char)c;
    }
    (*line)[count] = 0;
    return (ssize_t)count;
}
EXPORT ssize_t getline(char **restrict line, size_t *restrict capacity, FILE *restrict stream) {
    return getdelim(line, capacity, '\n', stream);
}

EXPORT int fseeko(FILE *stream, off_t offset, int whence) {
    HOLD(stream);
    if (stream->_flags & WRITING) {
        if (flush(stream)) return -1;
    } else if (whence == SEEK_CUR && stream->_r > 0) {
        offset -= stream->_r;
    }
    if (lseek(stream->_file, offset, whence) < 0) return -1;
    stream->_r = 0;
    if (stream->_bf.base) stream->_p = stream->_bf.base;
    stream->_flags &= ~AT_EOF;
    return 0;
}
EXPORT int fseek(FILE *stream, long offset, int whence) { return fseeko(stream, offset, whence); }

EXPORT off_t ftello(FILE *stream) {
    HOLD(stream);
    off_t offset = lseek(stream->_file, 0, SEEK_CUR);
    if (offset < 0 || !stream->_bf.base) return offset;
    if (stream->_flags & WRITING) return offset + (stream->_p - stream->_bf.base);
    return stream->_r > 0 ? offset - stream->_r : offset;
}
EXPORT long ftell(FILE *stream) { return ftello(stream); }

EXPORT void rewind(FILE *stream) {
    HOLD(stream);
    fseeko(stream, 0, SEEK_SET);
    stream->_flags &= ~(FAILED | AT_EOF);
}

EXPORT int feof(FILE *stream) { return (stream->_flags & AT_EOF) != 0; }
EXPORT int ferror(FILE *stream) { return (stream->_flags & FAILED) != 0; }
EXPORT void clearerr(FILE *stream) { stream->_flags &= ~(FAILED | AT_EOF); }
EXPORT int fileno(FILE *stream) { return stream->_file; }

// Only before the first use of the stream, as the C standard asks.
EXPORT int setvbuf(FILE *restrict stream, char *restrict memory, int mode, size_t size) {
    HOLD(stream);
    if (mode < 0 || mode > 2 || stream->_bf.base) return EOF;
    stream->_flags &= ~(LINE_BUFFERED | UNBUFFERED);
    // Our own buffer stays in use: it needs the room for ungetc.
    (void)memory;
    (void)size;
    if (make_buffer(stream)) return EOF;
    stream->_flags &= ~LINE_BUFFERED;
    stream->_flags |= mode == 1 ? LINE_BUFFERED : mode == 2 ? UNBUFFERED : 0;
    return 0;
}
EXPORT void setbuf(FILE *restrict stream, char *restrict memory) {
    setvbuf(stream, memory, memory ? 0 : 2, 1024);
}

// Turn a mode such as "r+" into open flags and stream flags.
static int parse_mode(const char *mode, int *stream_flags) {
    int flags;
    switch (*mode++) {
    case 'r': flags = O_RDONLY; *stream_flags = READING; break;
    case 'w': flags = O_WRONLY | O_CREAT | O_TRUNC; *stream_flags = WRITING; break;
    case 'a': flags = O_WRONLY | O_CREAT | O_APPEND; *stream_flags = WRITING; break;
    default: errno = EINVAL; return -1;
    }
    for (; *mode; mode++) {
        if (*mode == '+') {
            flags = (flags & ~O_WRONLY) | O_RDWR;
            *stream_flags |= READ_WRITE;
        } else if (*mode == 'x') {
            flags |= O_EXCL;
        } else if (*mode == 'e') {
            flags |= O_CLOEXEC;
        }
    }
    return flags;
}

static FILE *make_stream(int fd, int flags) {
    acquire(&streams_lock);
    FILE *stream = all_streams;
    while (stream && __atomic_load_n(&stream->in_use, __ATOMIC_ACQUIRE)) stream = stream->next;
    if (!stream && (stream = calloc(1, sizeof *stream))) {
        stream->next = all_streams;
        __atomic_store_n(&all_streams, stream, __ATOMIC_RELEASE);
    }
    if (stream) {
        HOLD(stream);
        stream->_file = (short)fd;
        stream->_flags = (short)flags;
        stream->in_use = 1;
    }
    release(&streams_lock);
    return stream;
}

EXPORT FILE *fdopen(int fd, const char *mode) {
    int stream_flags;
    return parse_mode(mode, &stream_flags) < 0 ? NULL : make_stream(fd, stream_flags);
}

EXPORT FILE *fopen(const char *restrict path, const char *restrict mode) {
    int stream_flags;
    int flags = parse_mode(mode, &stream_flags);
    if (flags < 0) return NULL;
    int fd = open(path, flags, 0666);
    if (fd < 0) return NULL;
    if (flags & O_APPEND) lseek(fd, 0, SEEK_END);
    FILE *stream = make_stream(fd, stream_flags);
    if (!stream) close(fd);
    return stream;
}

// The names the macOS headers give fopen and fdopen for some deployment
// targets.
EXPORT FILE *fopen_extension(const char *restrict path, const char *restrict mode)
    __asm__("_fopen$DARWIN_EXTSN");
FILE *fopen_extension(const char *restrict path, const char *restrict mode) {
    return fopen(path, mode);
}
EXPORT FILE *fdopen_extension(int fd, const char *mode) __asm__("_fdopen$DARWIN_EXTSN");
FILE *fdopen_extension(int fd, const char *mode) { return fdopen(fd, mode); }

EXPORT int fclose(FILE *stream) {
    flockfile(stream);
    int result = flush(stream);
    if (stream->_flags & READING) drop_input(stream);
    if (close(stream->_file)) result = EOF;
    if (stream->_flags & OWN_BUFFER) free(stream->_bf.base - PUSHBACK);
    // Clear all but the place in the list and the lock.
    memset(stream, 0, offsetof(FILE, next));
    stream->_file = -1;
    int is_static = stream >= streams && stream < streams + 3;
    if (!is_static) __atomic_store_n(&stream->in_use, 0, __ATOMIC_RELEASE);
    funlockfile(stream);
    return result;
}

// Open another file as this stream. The descriptor stays the same if it can,
// because programs do this to the standard streams.
EXPORT FILE *freopen(const char *restrict path, const char *restrict mode, FILE *restrict stream) {
    HOLD(stream);
    int stream_flags, flags = parse_mode(mode, &stream_flags);
    if (flags < 0) return NULL;
    flush(stream);
    if (!path) { // only another mode, which the descriptor has to allow
        stream->_flags = (short)((stream->_flags & (OWN_BUFFER | UNBUFFERED | LINE_BUFFERED)) | stream_flags);
        return stream;
    }
    int old = stream->_file, fd = open(path, flags, 0666);
    if (stream->_flags & OWN_BUFFER) free(stream->_bf.base - PUSHBACK);
    short unbuffered = stream->_flags & UNBUFFERED;
    memset(stream, 0, offsetof(FILE, next));
    if (fd >= 0 && old >= 0 && fd != old && dup2(fd, old) >= 0) {
        close(fd);
        fd = old;
    }
    stream->_file = (short)fd;
    if (fd < 0) {
        int error = errno;
        close(old);
        errno = error;
        return NULL;
    }
    if (flags & O_APPEND) lseek(fd, 0, SEEK_END);
    stream->_flags = (short)(stream_flags | unbuffered);
    return stream;
}

// A file without a name, which is gone once it is closed.
EXPORT FILE *tmpfile(void) {
    const char *folder = getenv("TMPDIR");
    char path[PATH_SIZE];
    int size = snprintf(path, sizeof path, "%s/tmp.XXXXXXXXXX", folder && *folder ? folder : "/tmp");
    if (size < 0 || (size_t)size >= sizeof path) {
        errno = ENAMETOOLONG;
        return NULL;
    }
    int fd = make_temporary(path, 0, 0);
    if (fd < 0) return NULL;
    unlink(path);
    FILE *stream = fdopen(fd, "w+");
    if (!stream) close(fd);
    return stream;
}

// Forget what is in the buffer.
EXPORT int fpurge(FILE *stream) {
    HOLD(stream);
    if (stream->_flags & READING) {
        stream->_r = 0;
        stream->_ur = 0;
    }
    stream->_p = stream->_bf.base;
    return 0;
}

EXPORT int remove(const char *path) { return unlink(path); }

struct stream_sink {
    struct sink sink;
    FILE *stream;
    int failed, newline;
};

static void write_stream(struct sink *base, const char *text, size_t size) {
    struct stream_sink *sink = (struct stream_sink *)base;
    if (sink->failed) return;
    if (put_bytes(sink->stream, text, size)) sink->failed = 1;
    if (sink->stream->_flags & LINE_BUFFERED && memchr(text, '\n', size)) sink->newline = 1;
}

EXPORT int vfprintf(FILE *restrict stream, const char *restrict pattern, va_list arguments) {
    HOLD(stream);
    if (start_writing(stream)) return -1;
    struct stream_sink sink = {.sink.write = write_stream, .stream = stream};
    int result = format(&sink.sink, pattern, arguments);
    if (finish_writing(stream, sink.newline) || sink.failed) return -1;
    return result;
}

struct memory_sink {
    struct sink sink;
    char *text;
    size_t size;
};

static void write_memory(struct sink *base, const char *text, size_t size) {
    struct memory_sink *sink = (struct memory_sink *)base;
    if (base->total >= sink->size) return;
    size_t room = sink->size - base->total;
    memcpy(sink->text + base->total, text, size < room ? size : room);
}

EXPORT int vsnprintf(char *restrict text, size_t size, const char *restrict pattern,
                     va_list arguments) {
    struct memory_sink sink = {.sink.write = write_memory, .text = text, .size = size};
    int result = format(&sink.sink, pattern, arguments);
    if (size) text[sink.sink.total < size ? sink.sink.total : size - 1] = 0;
    return result;
}

EXPORT int vasprintf(char **restrict result, const char *restrict pattern, va_list arguments) {
    *result = NULL;
    int size = vsnprintf(NULL, 0, pattern, arguments);
    if (size < 0) return -1;
    char *text = malloc((size_t)size + 1);
    if (!text) return -1;
    *result = text;
    return vsnprintf(text, (size_t)size + 1, pattern, arguments);
}

// vsprintf does not know the size. The limit keeps the end from overflowing.
EXPORT int vsprintf(char *restrict text, const char *restrict pattern, va_list arguments) {
    return vsnprintf(text, INT_MAX, pattern, arguments);
}

EXPORT int vprintf(const char *restrict pattern, va_list arguments) {
    return vfprintf(__stdoutp, pattern, arguments);
}

EXPORT int vdprintf(int fd, const char *restrict pattern, va_list arguments) {
    char *text;
    int size = vasprintf(&text, pattern, arguments);
    if (size < 0) return -1;
    ssize_t written = 0;
    for (int done = 0; done < size && written >= 0; done += (int)written) {
        written = write(fd, text + done, (size_t)(size - done));
    }
    free(text);
    return written < 0 ? -1 : size;
}

EXPORT int printf(const char *restrict pattern, ...)
    VARIADIC(pattern, vprintf(pattern, arguments))
EXPORT int fprintf(FILE *restrict stream, const char *restrict pattern, ...)
    VARIADIC(pattern, vfprintf(stream, pattern, arguments))
EXPORT int dprintf(int fd, const char *restrict pattern, ...)
    VARIADIC(pattern, vdprintf(fd, pattern, arguments))
EXPORT int sprintf(char *restrict text, const char *restrict pattern, ...)
    VARIADIC(pattern, vsprintf(text, pattern, arguments))
EXPORT int snprintf(char *restrict text, size_t size, const char *restrict pattern, ...)
    VARIADIC(pattern, vsnprintf(text, size, pattern, arguments))
EXPORT int asprintf(char **restrict result_text, const char *restrict pattern, ...)
    VARIADIC(pattern, vasprintf(result_text, pattern, arguments))

// The checked forms, see Memory.c. `flags` asks for stricter %n handling.
EXPORT int __vsnprintf_chk(char *text, size_t size, int flags, size_t available,
                           const char *pattern, va_list arguments) {
    (void)flags;
    if (size > available) abort();
    return vsnprintf(text, size, pattern, arguments);
}
EXPORT int __vsprintf_chk(char *text, int flags, size_t available, const char *pattern,
                          va_list arguments) {
    (void)flags;
    size_t size = available < INT_MAX ? available : INT_MAX;
    int result = vsnprintf(text, size, pattern, arguments);
    if (result >= 0 && (size_t)result >= available) abort();
    return result;
}
EXPORT int __snprintf_chk(char *text, size_t size, int flags, size_t available,
                          const char *pattern, ...)
    VARIADIC(pattern, __vsnprintf_chk(text, size, flags, available, pattern, arguments))
EXPORT int __sprintf_chk(char *text, int flags, size_t available, const char *pattern, ...)
    VARIADIC(pattern, __vsprintf_chk(text, flags, available, pattern, arguments))

EXPORT void perror(const char *text) {
    int error = errno;
    if (text && *text) {
        fprintf(__stderrp, "%s: %s\n", text, strerror(error));
    } else {
        fprintf(__stderrp, "%s\n", strerror(error));
    }
}
