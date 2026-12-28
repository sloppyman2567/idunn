// Shared declarations of Idunn's libSystem, a small C library that runs
// as ARM64 code inside the guest. It is our own implementation of the public
// C and POSIX interfaces. Types that programs look into through macros in the
// macOS headers (FILE, the rune table, struct stat) keep the macOS layout.
#pragma once

#include <limits.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

#define EXPORT __attribute__((visibility("default")))
#define NORETURN __attribute__((noreturn))

typedef long ssize_t;
typedef long long off_t;

// Errors (sys/errno.h).
#define EPERM 1
#define ENOENT 2
#define EINTR 4
#define ESRCH 3
#define EBADF 9
#define EDEADLK 11
#define ENOMEM 12
#define EBUSY 16
#define EEXIST 17
#define ENOTDIR 20
#define ENOTTY 25
#define EINVAL 22
#define ERANGE 34
#define EAGAIN 35
#define ENOTSUP 45
#define ETIMEDOUT 60
#define ELOOP 62
#define ENAMETOOLONG 63
#define ENOSYS 78
#define EOVERFLOW 84
#define EILSEQ 92
int *__error(void);
#define errno (*__error())

#define PATH_SIZE 1024 // PATH_MAX

// System calls (Syscalls.c).
#define O_RDONLY 0x0
#define O_WRONLY 0x1
#define O_RDWR 0x2
#define O_APPEND 0x8
#define O_CREAT 0x200
#define O_TRUNC 0x400
#define O_EXCL 0x800
#define O_CLOEXEC 0x1000000
#define F_GETPATH 50
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define PROT_READ_WRITE 3
#define MAP_PRIVATE_ANON 0x1002
#define MAP_FAILED ((void *)-1)
NORETURN void _exit(int status);
ssize_t read(int fd, void *buffer, size_t size);
ssize_t write(int fd, const void *buffer, size_t size);
int open(const char *path, int flags, ...);
int close(int fd);
int unlink(const char *path);
off_t lseek(int fd, off_t offset, int whence);
void *mmap(void *address, size_t size, int protection, int flags, int fd, off_t offset);
int munmap(void *address, size_t size);
int mprotect(void *address, size_t size, int protection);
int gettimeofday(void *time, void *zone);
long getdirentries64(int fd, void *buffer, size_t size);
int isatty(int fd);
int ioctl(int fd, unsigned long command, ...);
#define TIOCGWINSZ 0x40087468
int dup2(int from, int to);
int access(const char *path, int mode);
ssize_t readlink(const char *restrict path, char *restrict buffer, size_t size);
int mkdir(const char *path, unsigned short mode);
int getentropy(void *bytes, size_t size);
int fcntl(int fd, int command, ...);
int sysctlbyname(const char *name, void *old, size_t *old_size, void *new, size_t new_size);
int getrlimit(int which, uint64_t limits[2]);
int getrusage(int who, void *usage);
unsigned getpid(void);
int sleep_for(long seconds, long nanoseconds); // 0, or EINTR after a signal
struct thread;
void set_thread_pointer(void **values);
uint64_t thread_selfid(void);
int bsdthread_register(void (*start)(struct thread *thread, unsigned port));
unsigned mach_thread_self(void);
void disable_signals(void); // for a thread that ends
int bsdthread_create(void *function, void *argument, void *stack, struct thread *thread,
                     int flags);

// Locks for data that all threads use (Lock.c). It is an os_unfair_lock.
struct lock {
    uint32_t word;
};
void acquire(struct lock *lock);
void release(struct lock *lock);
_Bool os_unfair_lock_trylock(struct lock *lock);

// Mach ports (Port.c).
extern unsigned mach_task_self_;
extern size_t vm_page_size, vm_page_mask;
void mig_dealloc_reply_port(unsigned port);
int vm_deallocate(unsigned task, uintptr_t address, size_t size);
extern struct lock exceptions_lock;
void forget_ports(void); // in the child of a fork

// Clocks (Clock.c).
#define CLOCK_REALTIME 0
struct timespec {
    long tv_sec;
    long tv_nsec;
};
int clock_gettime(int clock, struct timespec *time);
long time(long *result);
struct tm {
    int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
    long tm_gmtoff;
    char *tm_zone;
};
struct tm *gmtime_r(const long *time, struct tm *out); // Date.c
size_t strftime(char *restrict text, size_t size, const char *restrict pattern,
                const struct tm *restrict date);
int nanosleep(const struct timespec *time, struct timespec *rest);

// Signals (Signal.c).
#define SIGABRT 6
#define SIG_DFL NULL
int raise(int signal);
void (*signal(int number, void (*handler)(int signal, void *info, void *context)))(int signal,
                                                                                   void *info,
                                                                                   void *context);
int sigprocmask(int how, const uint32_t *set, uint32_t *old);

// Memory and strings (Memory.c, String.c).
void *memcpy(void *restrict to, const void *restrict from, size_t size);
void *memmove(void *to, const void *from, size_t size);
void *memset(void *to, int value, size_t size);
int memcmp(const void *left, const void *right, size_t size);
void *memchr(const void *data, int value, size_t size);
size_t strlen(const char *text);
size_t strnlen(const char *text, size_t limit);
size_t strlcpy(char *restrict to, const char *restrict from, size_t size);
int strcmp(const char *left, const char *right);
int strncmp(const char *left, const char *right, size_t limit);
char *strchr(const char *text, int value);
char *strrchr(const char *text, int value);
char *strerror(int error);

char *strdup(const char *text);

// Heap (Malloc.c).
void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *pointer, size_t size);
void free(void *pointer);

// Characters (Ctype.c).
int isalnum(int c);
int isspace(int c);
int isdigit(int c);
int tolower(int c);
void fill_rune_table(void);

// Process (Stdlib.c).
NORETURN void abort(void);
NORETURN void exit(int status);
extern char **environ;
char *getenv(const char *name);
const char *getprogname(void); // Path.c
int make_temporary(char *path, size_t suffix, int flags);
uint32_t arc4random(void);
void arc4random_buf(void *bytes, size_t size);
uint32_t arc4random_uniform(uint32_t limit);
void setprogname(const char *name);
long strtol(const char *restrict text, char **restrict end, int base);
unsigned long strtoul(const char *restrict text, char **restrict end, int base);
double strtod(const char *restrict text, char **restrict end);
float strtof(const char *restrict text, char **restrict end);

// Formatted output (Format.c). A sink receives the text piece by piece.
struct sink {
    void (*write)(struct sink *sink, const char *text, size_t size);
    size_t total;
};
int format(struct sink *sink, const char *pattern, va_list arguments);

// Streams (Stdio.c). The first fields, the flags, and _w and _lbfsize being
// zero let the inline getc and putc of the macOS headers work.
struct buffer {
    unsigned char *base;
    int size;
};
typedef struct __sFILE {
    unsigned char *_p; // next byte to read or write
    int _r;            // bytes left to read
    int _w;            // always 0, so that inline putc calls __swbuf
    short _flags;
    short _file;
    struct buffer _bf;
    int _lbfsize; // always 0, see _w
    void *_cookie;
    void *_operations[4];
    struct buffer _ub;
    void *_extra;
    int _ur;
    unsigned char _ubuf[3];
    unsigned char _nbuf[1];
    struct buffer _lb;
    int _blksize;
    off_t _offset;
    // Not part of the macOS layout.
    struct __sFILE *next;
    int in_use; // a closed stream stays in the list for the next one
    struct lock lock;
    int depth; // how often `owner` holds the lock
    struct thread *owner;
} FILE;
#define EOF (-1)
extern FILE *__stdinp, *__stdoutp, *__stderrp;
int fprintf(FILE *stream, const char *pattern, ...);
int fflush(FILE *stream);
void flush_at_exit(void);
int vfprintf(FILE *restrict stream, const char *restrict pattern, va_list arguments);
FILE *fdopen(int fd, const char *mode);
int fgetc(FILE *stream);
int fputc(int c, FILE *stream);
int snprintf(char *restrict text, size_t size, const char *restrict pattern, ...);
int ungetc(int c, FILE *stream);
void flockfile(FILE *stream);
void funlockfile(FILE *stream);

// Define a variadic function that passes its arguments to `call`.
#define VARIADIC(last, call)                                                                       \
    {                                                                                              \
        va_list arguments;                                                                         \
        va_start(arguments, last);                                                                 \
        int result = call;                                                                         \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }
