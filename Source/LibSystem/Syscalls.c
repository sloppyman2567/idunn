// Darwin system calls: number in x16, `svc #0x80`, result in x0. On an error
// the carry flag is set and x0 holds the errno value.
#include "LibSystem.h"

enum {
    SYS_EXIT = 1,
    SYS_READ = 3,
    SYS_WRITE = 4,
    SYS_OPEN = 5,
    SYS_CLOSE = 6,
    SYS_UNLINK = 10,
    SYS_DUP = 41,
    SYS_PIPE = 42,
    SYS_IOCTL = 54,
    SYS_MSYNC = 65,
    SYS_MUNMAP = 73,
    SYS_MPROTECT = 74,
    SYS_MADVISE = 75,
    SYS_DUP2 = 90,
    SYS_GETTIMEOFDAY = 116,
    SYS_RENAME = 128,
    SYS_MKDIR = 136,
    SYS_MMAP = 197,
    SYS_LSEEK = 199,
    SYS_STAT64 = 338,
    SYS_FSTAT64 = 339,
    SYS_GETDIRENTRIES64 = 344,
};

#define TIOCGWINSZ 0x40087468

static int error_number; // one thread only, so far

EXPORT int *__error(void) { return &error_number; }

static long call_pair(long number, long a, long b, long c, long d, long e, long f, long *second) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x5 __asm__("x5") = f;
    register long x16 __asm__("x16") = number;
    unsigned failed;
    __asm__ volatile("svc #0x80\n\tcset %w[failed], cs"
                     : "+r"(x0), "+r"(x1), [failed] "=r"(failed)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16)
                     : "cc", "memory");
    if (failed) {
        errno = (int)x0;
        return -1;
    }
    if (second) *second = x1;
    return x0;
}

static long call(long number, long a, long b, long c) {
    return call_pair(number, a, b, c, 0, 0, 0, NULL);
}

EXPORT NORETURN void _exit(int status) {
    call(SYS_EXIT, status, 0, 0);
    __builtin_trap();
}

EXPORT NORETURN void _Exit(int status) { _exit(status); }

EXPORT ssize_t read(int fd, void *buffer, size_t size) {
    return call(SYS_READ, fd, (long)buffer, (long)size);
}

EXPORT ssize_t write(int fd, const void *buffer, size_t size) {
    return call(SYS_WRITE, fd, (long)buffer, (long)size);
}

EXPORT int open(const char *path, int flags, ...) {
    int mode = 0;
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, flags);
        mode = va_arg(arguments, int);
        va_end(arguments);
    }
    return (int)call(SYS_OPEN, (long)path, flags, mode);
}

EXPORT int close(int fd) { return (int)call(SYS_CLOSE, fd, 0, 0); }
EXPORT int unlink(const char *path) { return (int)call(SYS_UNLINK, (long)path, 0, 0); }
EXPORT int dup(int fd) { return (int)call(SYS_DUP, fd, 0, 0); }
EXPORT int dup2(int from, int to) { return (int)call(SYS_DUP2, from, to, 0); }

EXPORT int pipe(int fds[2]) {
    long second = 0;
    long first = call_pair(SYS_PIPE, 0, 0, 0, 0, 0, 0, &second);
    if (first < 0) return -1;
    fds[0] = (int)first;
    fds[1] = (int)second;
    return 0;
}

EXPORT off_t lseek(int fd, off_t offset, int whence) {
    return call(SYS_LSEEK, fd, offset, whence);
}

EXPORT void *mmap(void *address, size_t size, int protection, int flags, int fd, off_t offset) {
    return (void *)call_pair(SYS_MMAP, (long)address, (long)size, protection, flags, fd, offset,
                             NULL);
}

EXPORT int munmap(void *address, size_t size) {
    return (int)call(SYS_MUNMAP, (long)address, (long)size, 0);
}

EXPORT int mprotect(void *address, size_t size, int protection) {
    return (int)call(SYS_MPROTECT, (long)address, (long)size, protection);
}

EXPORT int madvise(void *address, size_t size, int advice) {
    return (int)call(SYS_MADVISE, (long)address, (long)size, advice);
}

EXPORT int msync(void *address, size_t size, int flags) {
    return (int)call(SYS_MSYNC, (long)address, (long)size, flags);
}

EXPORT int stat(const char *path, void *result) {
    return (int)call(SYS_STAT64, (long)path, (long)result, 0);
}

EXPORT int fstat(int fd, void *result) { return (int)call(SYS_FSTAT64, fd, (long)result, 0); }

// Only terminals have a window size.
EXPORT int isatty(int fd) {
    unsigned short size[4];
    return call(SYS_IOCTL, fd, TIOCGWINSZ, (long)size) == 0;
}

EXPORT int mkdir(const char *path, unsigned short mode) {
    return (int)call(SYS_MKDIR, (long)path, mode, 0);
}

EXPORT int rename(const char *from, const char *to) {
    return (int)call(SYS_RENAME, (long)from, (long)to, 0);
}

long getdirentries64(int fd, void *buffer, size_t size) {
    long position;
    return call_pair(SYS_GETDIRENTRIES64, fd, (long)buffer, (long)size, (long)&position, 0, 0,
                     NULL);
}

EXPORT int gettimeofday(void *time, void *zone) {
    return (int)call(SYS_GETTIMEOFDAY, (long)time, (long)zone, 0);
}

EXPORT long time(long *result) {
    struct {
        long seconds;
        int microseconds;
    } now;
    if (gettimeofday(&now, NULL)) return -1;
    if (result) *result = now.seconds;
    return now.seconds;
}
