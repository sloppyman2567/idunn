// Darwin system calls: number in x16, `svc #0x80`, result in x0. On an error
// the carry flag is set and x0 holds the errno value.
#include "Thread.h"

enum {
    SYS_EXIT = 1,
    SYS_FORK = 2,
    SYS_WAIT4 = 7,
    SYS_SETUID = 23,
    SYS_EXECVE = 59,
    SYS_CHROOT = 61,
    SYS_GETGROUPS = 79,
    SYS_SETGROUPS = 80,
    SYS_GETPGRP = 81,
    SYS_SETPGID = 82,
    SYS_SETREUID = 126,
    SYS_SETREGID = 127,
    SYS_SETSID = 147,
    SYS_GETPGID = 151,
    SYS_SETGID = 181,
    SYS_SETEGID = 182,
    SYS_SETEUID = 183,
    SYS_POSIX_SPAWN = 244,
    SYS_GETSID = 310,
    SYS_RECVMSG = 27,
    SYS_SENDMSG = 28,
    SYS_RECVFROM = 29,
    SYS_ACCEPT = 30,
    SYS_GETPEERNAME = 31,
    SYS_GETSOCKNAME = 32,
    SYS_SOCKET = 97,
    SYS_CONNECT = 98,
    SYS_BIND = 104,
    SYS_SETSOCKOPT = 105,
    SYS_LISTEN = 106,
    SYS_GETSOCKOPT = 118,
    SYS_SENDTO = 133,
    SYS_SHUTDOWN = 134,
    SYS_SOCKETPAIR = 135,
    SYS_READ = 3,
    SYS_WRITE = 4,
    SYS_OPEN = 5,
    SYS_CLOSE = 6,
    SYS_LINK = 9,
    SYS_UNLINK = 10,
    SYS_CHDIR = 12,
    SYS_FCHDIR = 13,
    SYS_CHMOD = 15,
    SYS_CHOWN = 16,
    SYS_GETPID = 20,
    SYS_GETUID = 24,
    SYS_GETEUID = 25,
    SYS_ACCESS = 33,
    SYS_KILL = 37,
    SYS_GETPPID = 39,
    SYS_DUP = 41,
    SYS_PIPE = 42,
    SYS_GETEGID = 43,
    SYS_SIGACTION = 46,
    SYS_GETGID = 47,
    SYS_SIGPROCMASK = 48,
    SYS_SIGPENDING = 52,
    SYS_SIGALTSTACK = 53,
    SYS_IOCTL = 54,
    SYS_SYMLINK = 57,
    SYS_READLINK = 58,
    SYS_UMASK = 60,
    SYS_MSYNC = 65,
    SYS_MUNMAP = 73,
    SYS_MPROTECT = 74,
    SYS_MADVISE = 75,
    SYS_SETITIMER = 83,
    SYS_GETITIMER = 86,
    SYS_DUP2 = 90,
    SYS_FCNTL = 92,
    SYS_FSYNC = 95,
    SYS_SETPRIORITY = 96,
    SYS_GETPRIORITY = 100,
    SYS_SIGSUSPEND = 111,
    SYS_GETTIMEOFDAY = 116,
    SYS_GETRUSAGE = 117,
    SYS_READV = 120,
    SYS_WRITEV = 121,
    SYS_FCHOWN = 123,
    SYS_FCHMOD = 124,
    SYS_RENAME = 128,
    SYS_FLOCK = 131,
    SYS_MKFIFO = 132,
    SYS_MKDIR = 136,
    SYS_RMDIR = 137,
    SYS_UTIMES = 138,
    SYS_FUTIMES = 139,
    SYS_PREAD = 153,
    SYS_PWRITE = 154,
    SYS_SIGRETURN = 184,
    SYS_GETRLIMIT = 194,
    SYS_SETRLIMIT = 195,
    SYS_MMAP = 197,
    SYS_LSEEK = 199,
    SYS_TRUNCATE = 200,
    SYS_FTRUNCATE = 201,
    SYS_SYSCTL = 202,
    SYS_FSETATTRLIST = 229,
    SYS_POLL = 230,
    SYS_KQUEUE = 362,
    SYS_KEVENT = 363,
    SYS_KEVENT64 = 369,
    SYS_SELECT = 93,
    SYS_PSELECT = 394,
    SYS_GETXATTR = 234,
    SYS_FGETXATTR = 235,
    SYS_SETXATTR = 236,
    SYS_FSETXATTR = 237,
    SYS_REMOVEXATTR = 238,
    SYS_FREMOVEXATTR = 239,
    SYS_LISTXATTR = 240,
    SYS_FLISTXATTR = 241,
    SYS_SYSCTLBYNAME = 274,
    SYS_ISSETUGID = 327,
    SYS_PTHREAD_KILL = 328,
    SYS_PTHREAD_SIGMASK = 329,
    SYS_SIGWAIT = 330,
    SYS_DISABLE_THREADSIGNAL = 331,
    SYS_SEMWAIT_SIGNAL = 334,
    SYS_STAT64 = 338,
    SYS_FSTAT64 = 339,
    SYS_LSTAT64 = 340,
    SYS_GETDIRENTRIES64 = 344,
    SYS_STATFS64 = 345,
    SYS_FSTATFS64 = 346,
    SYS_BSDTHREAD_CREATE = 360,
    SYS_BSDTHREAD_REGISTER = 366,
    SYS_THREAD_SELFID = 372,
    SYS_OPENAT = 463,
    SYS_RENAMEAT = 465,
    SYS_FACCESSAT = 466,
    SYS_FCHMODAT = 467,
    SYS_FCHOWNAT = 468,
    SYS_FSTATAT64 = 470,
    SYS_LINKAT = 471,
    SYS_UNLINKAT = 472,
    SYS_READLINKAT = 473,
    SYS_SYMLINKAT = 474,
    SYS_MKDIRAT = 475,
    SYS_RENAMEATX_NP = 488,
    SYS_GETENTROPY = 500,
    SYS_ULOCK_WAIT = 515,
    SYS_ULOCK_WAKE = 516,
    SYS_SETATTRLISTAT = 524,
    SYS_ULOCK_WAIT2 = 544,
};


EXPORT int *__error(void) { return &current_thread()->error_number; }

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

// The protection class says when a locked phone can read the file, which has no meaning here.
EXPORT int open_dprotected_np(const char *path, int flags, int class, int protection_flags, ...) {
    enum { O_DP_AUTHENTICATE = 4 };
    (void)class;
    int mode = 0;
    if (protection_flags & O_DP_AUTHENTICATE) {
        errno = EINVAL;
        return -1;
    }
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, protection_flags);
        mode = va_arg(arguments, int);
        va_end(arguments);
    }
    return open(path, flags, mode);
}

EXPORT int close(int fd) { return (int)call(SYS_CLOSE, fd, 0, 0); }
// Threads cannot be cancelled here, so this is the same.
EXPORT int close_nocancel(int fd) __asm__("_close$NOCANCEL");
int close_nocancel(int fd) { return close(fd); }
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

EXPORT int posix_madvise(void *address, size_t size, int advice) {
    return madvise(address, size, advice) ? errno : 0;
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

// Functions that only pass their arguments on.
#define CALL1(name, number, A)                                                                     \
    EXPORT int name(A a) { return (int)call(number, (long)a, 0, 0); }
#define CALL2(name, number, A, B)                                                                  \
    EXPORT int name(A a, B b) { return (int)call(number, (long)a, (long)b, 0); }
#define CALL3(name, number, A, B, C)                                                               \
    EXPORT int name(A a, B b, C c) { return (int)call(number, (long)a, (long)b, (long)c); }

// The same calls with paths that start in the folder of a descriptor.
#define HERE (-2) // AT_FDCWD, the current folder
#define NOFOLLOW 0x20
EXPORT int openat(int folder, const char *path, int flags, ...) {
    int mode = 0;
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, flags);
        mode = va_arg(arguments, int);
        va_end(arguments);
    }
    return (int)call_pair(SYS_OPENAT, folder, (long)path, flags, mode, 0, 0, NULL);
}
EXPORT int creat(const char *path, unsigned short mode) {
    return open(path, O_WRONLY | O_CREAT | O_TRUNC, mode);
}
EXPORT int renameat(int from_folder, const char *from, int to_folder, const char *to) {
    return (int)call_pair(SYS_RENAMEAT, from_folder, (long)from, to_folder, (long)to, 0, 0, NULL);
}
EXPORT int renameatx_np(int from_folder, const char *from, int to_folder, const char *to,
                        unsigned flags) {
    return (int)call_pair(SYS_RENAMEATX_NP, from_folder, (long)from, to_folder, (long)to, flags, 0,
                          NULL);
}
EXPORT int renamex_np(const char *from, const char *to, unsigned flags) {
    return renameatx_np(HERE, from, HERE, to, flags);
}
EXPORT int faccessat(int folder, const char *path, int mode, int flags) {
    return (int)call_pair(SYS_FACCESSAT, folder, (long)path, mode, flags, 0, 0, NULL);
}
EXPORT int fchmodat(int folder, const char *path, unsigned short mode, int flags) {
    return (int)call_pair(SYS_FCHMODAT, folder, (long)path, mode, flags, 0, 0, NULL);
}
EXPORT int lchmod(const char *path, unsigned short mode) {
    return fchmodat(HERE, path, mode, NOFOLLOW);
}
EXPORT int fchownat(int folder, const char *path, unsigned user, unsigned group, int flags) {
    return (int)call_pair(SYS_FCHOWNAT, folder, (long)path, user, group, flags, 0, NULL);
}
EXPORT int lchown(const char *path, unsigned user, unsigned group) {
    return fchownat(HERE, path, user, group, NOFOLLOW);
}
EXPORT int fstatat(int folder, const char *path, void *result, int flags) {
    return (int)call_pair(SYS_FSTATAT64, folder, (long)path, (long)result, flags, 0, 0, NULL);
}
EXPORT int linkat(int from_folder, const char *from, int to_folder, const char *to, int flags) {
    return (int)call_pair(SYS_LINKAT, from_folder, (long)from, to_folder, (long)to, flags, 0, NULL);
}
EXPORT ssize_t readlinkat(int folder, const char *restrict path, char *restrict buffer,
                          size_t size) {
    return call_pair(SYS_READLINKAT, folder, (long)path, (long)buffer, (long)size, 0, 0, NULL);
}
CALL3(unlinkat, SYS_UNLINKAT, int, const char *, int)
CALL3(symlinkat, SYS_SYMLINKAT, const char *, int, const char *)
CALL3(mkdirat, SYS_MKDIRAT, int, const char *, unsigned short)
CALL2(flock, SYS_FLOCK, int, int)

CALL2(link, SYS_LINK, const char *, const char *)
CALL2(symlink, SYS_SYMLINK, const char *, const char *)
CALL1(chdir, SYS_CHDIR, const char *)
CALL1(fchdir, SYS_FCHDIR, int)
CALL1(rmdir, SYS_RMDIR, const char *)
CALL2(chmod, SYS_CHMOD, const char *, unsigned short)
CALL2(fchmod, SYS_FCHMOD, int, unsigned short)
CALL3(chown, SYS_CHOWN, const char *, unsigned, unsigned)
CALL3(fchown, SYS_FCHOWN, int, unsigned, unsigned)
CALL2(access, SYS_ACCESS, const char *, int)
CALL2(lstat, SYS_LSTAT64, const char *, void *)
CALL2(statfs, SYS_STATFS64, const char *, void *)
CALL2(fstatfs, SYS_FSTATFS64, int, void *)

// The portable form of the same facts (sys/statvfs.h).
struct statvfs {
    unsigned long block_size, fragment_size;
    unsigned blocks, free, available, files, free_files, available_files;
    unsigned long id, flags, name_size;
};
static int statvfs_from(int result, const uint32_t *from, struct statvfs *to) {
    if (result) return result;
    // Two sizes, five counts, the number of the file system in two parts, its
    // owner, its type and its flags. The low flags are the same ones.
    const uint64_t *counts = (const uint64_t *)(from + 2);
    unsigned values[5];
    for (int i = 0; i < 5; i++) values[i] = counts[i] > UINT_MAX ? UINT_MAX : (unsigned)counts[i];
    *to = (struct statvfs){from[1], from[0], values[0], values[1], values[2], values[3], values[4],
                           values[4], from[12], from[16] & 1, 255};
    return 0;
}
EXPORT int statvfs(const char *restrict path, struct statvfs *restrict result) {
    uint64_t facts[271];
    return statvfs_from(statfs(path, facts), (const uint32_t *)facts, result);
}
EXPORT int fstatvfs(int fd, struct statvfs *result) {
    uint64_t facts[271];
    return statvfs_from(fstatfs(fd, facts), (const uint32_t *)facts, result);
}
CALL2(truncate, SYS_TRUNCATE, const char *, off_t)
CALL2(ftruncate, SYS_FTRUNCATE, int, off_t)
CALL1(fsync, SYS_FSYNC, int)
CALL2(utimes, SYS_UTIMES, const char *, const void *)
CALL2(futimes, SYS_FUTIMES, int, const void *)
CALL3(poll, SYS_POLL, void *, unsigned, int)

// ---- Queues of events (sys/event.h) ----

EXPORT int kqueue(void) { return (int)call(SYS_KQUEUE, 0, 0, 0); }
EXPORT int kevent(int queue, const void *changes, int change_count, void *events, int event_count,
                  const struct timespec *time) {
    return (int)call_pair(SYS_KEVENT, queue, (long)changes, change_count, (long)events, event_count, (long)time, NULL);
}
EXPORT int kevent64(int queue, const void *changes, int change_count, void *events, int event_count, unsigned flags,
                    const struct timespec *time) {
    register long x0 __asm__("x0") = queue;
    register const void *x1 __asm__("x1") = changes;
    register long x2 __asm__("x2") = change_count;
    register void *x3 __asm__("x3") = events;
    register long x4 __asm__("x4") = event_count;
    register long x5 __asm__("x5") = flags;
    register const struct timespec *x6 __asm__("x6") = time; // one more than call_pair has
    register long x16 __asm__("x16") = SYS_KEVENT64;
    unsigned failed;
    __asm__ volatile("svc #0x80\n\tcset %w[failed], cs"
                     : "+r"(x0), "+r"(x1), [failed] "=r"(failed)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x6), "r"(x16)
                     : "cc", "memory");
    if (!failed) return (int)x0;
    errno = (int)x0;
    return -1;
}
CALL2(mkfifo, SYS_MKFIFO, const char *, unsigned short)

// The macOS headers give both of these other names for some settings.
#define SELECT(name, symbol)                                                                       \
    EXPORT int name(int count, void *restrict reading, void *restrict writing,                     \
                    void *restrict exceptions, void *restrict time) __asm__(symbol);               \
    int name(int count, void *restrict reading, void *restrict writing, void *restrict exceptions, \
             void *restrict time) {                                                                \
        return (int)call_pair(SYS_SELECT, count, (long)reading, (long)writing, (long)exceptions,   \
                              (long)time, 0, NULL);                                                \
    }
SELECT(select, "_select")
SELECT(select_1050, "_select$1050")
SELECT(select_extension, "_select$DARWIN_EXTSN")
#define PSELECT(name, symbol)                                                                      \
    EXPORT int name(int count, void *restrict reading, void *restrict writing,                     \
                    void *restrict exceptions, const struct timespec *restrict time,               \
                    const uint32_t *restrict mask) __asm__(symbol);                                \
    int name(int count, void *restrict reading, void *restrict writing, void *restrict exceptions, \
             const struct timespec *restrict time, const uint32_t *restrict mask) {                \
        return (int)call_pair(SYS_PSELECT, count, (long)reading, (long)writing, (long)exceptions,  \
                              (long)time, (long)mask, NULL);                                       \
    }
PSELECT(pselect, "_pselect")
PSELECT(pselect_1050, "_pselect$1050")
PSELECT(pselect_extension, "_pselect$DARWIN_EXTSN")
// The macros for sets ask this before they touch the bit of a descriptor. A
// program can say that its sets are larger than usual.
EXPORT int __darwin_check_fd_set_overflow(int fd, const void *set, int has_larger_sets) {
    enum { USUAL_SIZE = 1024 };
    (void)set;
    return fd >= 0 && (fd < USUAL_SIZE || has_larger_sets);
}

CALL3(socket, SYS_SOCKET, int, int, int)
CALL3(connect, SYS_CONNECT, int, const void *, unsigned)
CALL3(bind, SYS_BIND, int, const void *, unsigned)
CALL2(listen, SYS_LISTEN, int, int)
CALL2(shutdown, SYS_SHUTDOWN, int, int)
CALL3(accept, SYS_ACCEPT, int, void *restrict, unsigned *restrict)
CALL3(getsockname, SYS_GETSOCKNAME, int, void *restrict, unsigned *restrict)
CALL3(getpeername, SYS_GETPEERNAME, int, void *restrict, unsigned *restrict)
EXPORT int socketpair(int domain, int type, int protocol, int fds[2]) {
    return (int)call_pair(SYS_SOCKETPAIR, domain, type, protocol, (long)fds, 0, 0, NULL);
}
EXPORT int setsockopt(int fd, int level, int name, const void *value, unsigned size) {
    return (int)call_pair(SYS_SETSOCKOPT, fd, level, name, (long)value, size, 0, NULL);
}
EXPORT int getsockopt(int fd, int level, int name, void *restrict value, unsigned *restrict size) {
    return (int)call_pair(SYS_GETSOCKOPT, fd, level, name, (long)value, (long)size, 0, NULL);
}
EXPORT ssize_t sendto(int fd, const void *bytes, size_t size, int flags, const void *address,
                      unsigned address_size) {
    return call_pair(SYS_SENDTO, fd, (long)bytes, (long)size, flags, (long)address, address_size,
                     NULL);
}
EXPORT ssize_t recvfrom(int fd, void *restrict bytes, size_t size, int flags,
                        void *restrict address, unsigned *restrict address_size) {
    return call_pair(SYS_RECVFROM, fd, (long)bytes, (long)size, flags, (long)address,
                     (long)address_size, NULL);
}
EXPORT ssize_t send(int fd, const void *bytes, size_t size, int flags) {
    return sendto(fd, bytes, size, flags, NULL, 0);
}
EXPORT ssize_t recv(int fd, void *bytes, size_t size, int flags) {
    return recvfrom(fd, bytes, size, flags, NULL, NULL);
}
EXPORT ssize_t sendmsg(int fd, const void *message, int flags) {
    return call(SYS_SENDMSG, fd, (long)message, flags);
}
EXPORT ssize_t recvmsg(int fd, void *message, int flags) {
    return call(SYS_RECVMSG, fd, (long)message, flags);
}
// Libc's getpeereid.c. The user and the first group are in struct xucred.
EXPORT int getpeereid(int fd, unsigned *user, unsigned *group) {
    enum { SOL_LOCAL = 0, LOCAL_PEERCRED = 1 };
    unsigned credentials[19], size = sizeof credentials;
    if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, credentials, &size)) return -1;
    *user = credentials[1];
    *group = credentials[3];
    return 0;
}

CALL2(getrlimit, SYS_GETRLIMIT, int, uint64_t *)
CALL2(setrlimit, SYS_SETRLIMIT, int, const uint64_t *)
CALL2(getrusage, SYS_GETRUSAGE, int, void *)
CALL3(setpriority, SYS_SETPRIORITY, int, unsigned, int)
CALL2(getentropy, SYS_GETENTROPY, void *, size_t)
CALL2(getitimer, SYS_GETITIMER, int, void *)
CALL3(setitimer, SYS_SETITIMER, int, const void *, void *)

// The last argument asks for the rules of POSIX.
EXPORT int kill(int process, int signal) { return (int)call(SYS_KILL, process, signal, 1); }

EXPORT unsigned short umask(unsigned short mask) {
    return (unsigned short)call(SYS_UMASK, mask, 0, 0);
}
EXPORT unsigned getpid(void) { return (unsigned)call(SYS_GETPID, 0, 0, 0); }
EXPORT unsigned getppid(void) { return (unsigned)call(SYS_GETPPID, 0, 0, 0); }
EXPORT unsigned getuid(void) { return (unsigned)call(SYS_GETUID, 0, 0, 0); }
EXPORT unsigned geteuid(void) { return (unsigned)call(SYS_GETEUID, 0, 0, 0); }
EXPORT unsigned getgid(void) { return (unsigned)call(SYS_GETGID, 0, 0, 0); }
EXPORT unsigned getegid(void) { return (unsigned)call(SYS_GETEGID, 0, 0, 0); }
EXPORT int issetugid(void) { return (int)call(SYS_ISSETUGID, 0, 0, 0); }

// -1 is a priority too, so a program looks at errno.
EXPORT int getpriority(int which, unsigned who) {
    errno = 0;
    return (int)call(SYS_GETPRIORITY, which, who, 0);
}

int setpriority(int which, unsigned who, int priority);
EXPORT int nice(int change) {
    if (setpriority(0, 0, getpriority(0, 0) + change)) return -1;
    return getpriority(0, 0);
}

EXPORT ssize_t readlink(const char *restrict path, char *restrict buffer, size_t size) {
    return call(SYS_READLINK, (long)path, (long)buffer, (long)size);
}
EXPORT ssize_t readv(int fd, const void *parts, int count) {
    return call(SYS_READV, fd, (long)parts, count);
}
EXPORT ssize_t writev(int fd, const void *parts, int count) {
    return call(SYS_WRITEV, fd, (long)parts, count);
}
EXPORT ssize_t pread(int fd, void *buffer, size_t size, off_t offset) {
    return call_pair(SYS_PREAD, fd, (long)buffer, (long)size, offset, 0, 0, NULL);
}
EXPORT ssize_t pwrite(int fd, const void *buffer, size_t size, off_t offset) {
    return call_pair(SYS_PWRITE, fd, (long)buffer, (long)size, offset, 0, 0, NULL);
}

// Extended attributes, of a path or a descriptor.
#define GET_ATTRIBUTE(name, number, FILE)                                                          \
    EXPORT ssize_t name(FILE file, const char *attribute, void *value, size_t size,                \
                        unsigned position, int options) {                                          \
        return call_pair(number, (long)file, (long)attribute, (long)value, (long)size, position,   \
                         options, NULL);                                                           \
    }
#define SET_ATTRIBUTE(name, number, FILE)                                                          \
    EXPORT int name(FILE file, const char *attribute, const void *value, size_t size,              \
                    unsigned position, int options) {                                              \
        return (int)call_pair(number, (long)file, (long)attribute, (long)value, (long)size,        \
                              position, options, NULL);                                            \
    }
#define LIST_ATTRIBUTES(name, number, FILE)                                                        \
    EXPORT ssize_t name(FILE file, char *names, size_t size, int options) {                        \
        return call_pair(number, (long)file, (long)names, (long)size, options, 0, 0, NULL);        \
    }
GET_ATTRIBUTE(getxattr, SYS_GETXATTR, const char *)
GET_ATTRIBUTE(fgetxattr, SYS_FGETXATTR, int)
SET_ATTRIBUTE(setxattr, SYS_SETXATTR, const char *)
SET_ATTRIBUTE(fsetxattr, SYS_FSETXATTR, int)
LIST_ATTRIBUTES(listxattr, SYS_LISTXATTR, const char *)
LIST_ATTRIBUTES(flistxattr, SYS_FLISTXATTR, int)
CALL3(removexattr, SYS_REMOVEXATTR, const char *, const char *, int)
CALL3(fremovexattr, SYS_FREMOVEXATTR, int, const char *, int)

EXPORT int ioctl(int fd, unsigned long command, ...) {
    va_list arguments;
    va_start(arguments, command);
    long argument = va_arg(arguments, long);
    va_end(arguments);
    return (int)call(SYS_IOCTL, fd, (long)command, argument);
}
CALL1(fdatasync, SYS_FSYNC, int)

// The argument is a number or a pointer.
EXPORT int fcntl(int fd, int command, ...) {
    va_list arguments;
    va_start(arguments, command);
    long argument = va_arg(arguments, long);
    va_end(arguments);
    return (int)call(SYS_FCNTL, fd, command, argument);
}

// Times with nanoseconds go through setattrlist, as macOS's do.
struct attributes {
    unsigned short count, reserved;
    unsigned common, volume, directory, file, fork;
};
enum { MODIFIED = 0x400, ACCESSED = 0x1000, TIME_NOW = -1, TIME_OMIT = -2 };

// For a path in `folder`, or for a descriptor if there is no path.
static int set_times(int folder, const char *path, const struct timespec times[2], long options) {
    struct attributes list = {.count = 5};
    struct timespec now, values[2];
    int used = 0;
    clock_gettime(CLOCK_REALTIME, &now);
    // The access time comes first in `times`, and last in the kernel's list.
    for (int i = 1; i >= 0; i--) {
        if (times && times[i].tv_nsec == TIME_OMIT) continue;
        list.common |= i ? MODIFIED : ACCESSED;
        values[used++] = !times || times[i].tv_nsec == TIME_NOW ? now : times[i];
    }
    if (!used) return 0;
    long size = used * (long)sizeof values[0];
    if (!path) {
        return (int)call_pair(SYS_FSETATTRLIST, folder, (long)&list, (long)values, size, options, 0,
                              NULL);
    }
    return (int)call_pair(SYS_SETATTRLISTAT, folder, (long)path, (long)&list, (long)values, size,
                          options, NULL);
}
EXPORT int futimens(int fd, const struct timespec times[2]) {
    return set_times(fd, NULL, times, 0);
}
EXPORT int utimensat(int folder, const char *path, const struct timespec times[2], int flags) {
    return set_times(folder, path, times, flags & NOFOLLOW ? 1 : 0);
}
EXPORT int utime(const char *path, const long times[2]) {
    if (!times) return utimensat(HERE, path, NULL, 0);
    struct timespec both[2] = {{times[0], 0}, {times[1], 0}};
    return utimensat(HERE, path, both, 0);
}

EXPORT int sysctl(int *name, unsigned count, void *old, size_t *old_size, void *new,
                  size_t new_size) {
    return (int)call_pair(SYS_SYSCTL, (long)name, count, (long)old, (long)old_size, (long)new,
                          (long)new_size, NULL);
}
EXPORT int sysctlbyname(const char *name, void *old, size_t *old_size, void *new,
                        size_t new_size) {
    return (int)call_pair(SYS_SYSCTLBYNAME, (long)name, (long)strlen(name), (long)old,
                          (long)old_size, (long)new, (long)new_size, NULL);
}

// The calls behind Signal.c.
int kernel_sigaction(int signal, const void *new, void *old) {
    return (int)call(SYS_SIGACTION, signal, (long)new, (long)old);
}
void kernel_sigreturn(void *context, int style, void *token) {
    call(SYS_SIGRETURN, (long)context, style, (long)token);
}
CALL3(sigprocmask, SYS_SIGPROCMASK, int, const uint32_t *, uint32_t *)
CALL1(sigpending, SYS_SIGPENDING, uint32_t *)
CALL2(sigaltstack, SYS_SIGALTSTACK, const void *, void *)
EXPORT int sigsuspend(const uint32_t *mask) { return (int)call(SYS_SIGSUSPEND, *mask, 0, 0); }

void disable_signals(void) { call(SYS_DISABLE_THREADSIGNAL, 1, 0, 0); }

// These return the error instead of setting errno.
static int without_errno(long number, long a, long b, long c) {
    int saved = errno;
    int result = call(number, a, b, c) == -1 ? errno : 0;
    errno = saved;
    return result;
}
EXPORT int pthread_sigmask(int how, const uint32_t *set, uint32_t *old) {
    return without_errno(SYS_PTHREAD_SIGMASK, how, (long)set, (long)old);
}
unsigned pthread_mach_thread_np(struct thread *thread);
EXPORT int pthread_kill(struct thread *thread, int signal) {
    if (signal < 0 || signal > 32) return EINVAL;
    unsigned port = pthread_mach_thread_np(thread);
    return port ? without_errno(SYS_PTHREAD_KILL, port, signal, 0) : ESRCH;
}
EXPORT int sigwait(const uint32_t *set, int *signal) {
    return without_errno(SYS_SIGWAIT, (long)set, (long)signal, 0);
}

long getdirentries64(int fd, void *buffer, size_t size) {
    long position;
    return call_pair(SYS_GETDIRENTRIES64, fd, (long)buffer, (long)size, (long)&position, 0, 0,
                     NULL);
}

// Threads. ulock_wait and ulock_wake return an error as a negative number
// here (ULF_NO_ERRNO), so they leave errno alone.
enum { UL_COMPARE_AND_WAIT = 1, ULF_WAKE_ALL = 0x100, ULF_NO_ERRNO = 0x1000000 };

int wait_on(uint32_t *address, uint32_t expected, const uint64_t *nanoseconds) {
    if (nanoseconds && !*nanoseconds) return ETIMEDOUT; // the kernel takes 0 for no limit
    long result = call_pair(SYS_ULOCK_WAIT2, UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, (long)address,
                            expected, nanoseconds ? (long)*nanoseconds : 0, 0, 0, NULL);
    return (int)result == -ETIMEDOUT ? ETIMEDOUT : 0;
}

// The same calls for libc++, with its own locks.
EXPORT int __ulock_wait(uint32_t operation, void *address, uint64_t expected, uint32_t microseconds) {
    return (int)call_pair(SYS_ULOCK_WAIT, operation, (long)address, (long)expected, microseconds, 0,
                          0, NULL);
}
EXPORT int __ulock_wake(uint32_t operation, void *address, uint64_t thread) {
    return (int)call(SYS_ULOCK_WAKE, operation, (long)address, (long)thread);
}

void wake_one(uint32_t *address) {
    call(SYS_ULOCK_WAKE, UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, (long)address, 0);
}

void wake_all(uint32_t *address) {
    call(SYS_ULOCK_WAKE, UL_COMPARE_AND_WAIT | ULF_WAKE_ALL | ULF_NO_ERRNO, (long)address, 0);
}

int sleep_for(long seconds, long nanoseconds) {
    int saved = errno;
    call_pair(SYS_SEMWAIT_SIGNAL, 0, 0, 1, 1, seconds, nanoseconds, NULL);
    int result = errno;
    errno = saved;
    return result == ETIMEDOUT ? 0 : result;
}

// A call to the processor code of the kernel, not a BSD system call.
void set_thread_pointer(void **values) {
    register void **x0 __asm__("x0") = values;
    register long x3 __asm__("x3") = 2;
    register long x16 __asm__("x16") = 0x80000000;
    __asm__ volatile("svc #0x80" : "+r"(x0) : "r"(x3), "r"(x16) : "x1", "x2", "cc", "memory");
}

uint64_t thread_selfid(void) { return (uint64_t)call(SYS_THREAD_SELFID, 0, 0, 0); }

// Mach traps return x0 directly (xnu mach/arm/syscall_sw.h). The carry
// flag may still be set by the caller. Only BSD calls use it for errno.
static long mach_trap(long number, long argument) {
    register long x0 __asm__("x0") = argument;
    register long x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x80" : "+r"(x0) : "r"(x16) : "memory", "cc");
    return x0;
}
EXPORT unsigned mach_thread_self(void) { return (unsigned)mach_trap(-27, 0); }

// Mach messages to thread ports are handled inside the emulator.
EXPORT __attribute__((naked)) int thread_suspend(unsigned port) {
    __asm__("mov x16, #1\n svc #0x55\n ret");
}
EXPORT __attribute__((naked)) int thread_resume(unsigned port) {
    __asm__("mov x16, #2\n svc #0x55\n ret");
}
EXPORT __attribute__((naked)) int thread_get_state(unsigned port, int flavor, unsigned *state, unsigned *count) {
    __asm__("mov x16, #3\n svc #0x55\n ret");
}
__attribute__((naked)) static size_t current_cpu(void) { __asm__("mov x16, #4\n svc #0x55\n ret"); }
EXPORT int pthread_cpu_number_np(size_t *number) {
    if (!number) return errno = EINVAL;
    *number = current_cpu();
    return 0;
}

int bsdthread_register(void (*start)(struct thread *thread, unsigned port)) {
    return (int)call(SYS_BSDTHREAD_REGISTER, (long)start, 0, 0);
}

int bsdthread_create(void *function, void *argument, void *stack, struct thread *thread,
                     int flags) {
    return call_pair(SYS_BSDTHREAD_CREATE, (long)function, (long)argument, (long)stack,
                     (long)thread, flags, 0, NULL) == -1
               ? -1
               : 0;
}

// The Mach trap swtch_pri.
// As in Apple's libpthread. Idunn gives every thread the same priority.
EXPORT int sched_get_priority_min(int policy) {
    (void)policy;
    return 15;
}
EXPORT int sched_get_priority_max(int policy) {
    (void)policy;
    return 47;
}
EXPORT int sched_yield(void) {
    mach_trap(-59, 0);
    return 0;
}
EXPORT void pthread_yield_np(void) { sched_yield(); }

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

// Processes. The parent of a fork gets the child's number, and the child
// *is_child.
int kernel_fork(long *is_child) {
    return (int)call_pair(SYS_FORK, 0, 0, 0, 0, 0, 0, is_child);
}
// Returns 0 or an error, like posix_spawn.
int kernel_spawn(int *process, const char *path, const void *description,
                 char *const arguments[], char *const environment[]) {
    int saved = errno, error = 0;
    if (call_pair(SYS_POSIX_SPAWN, (long)process, (long)path, (long)description, (long)arguments,
                  (long)environment, 0, NULL)) {
        error = errno;
    }
    errno = saved;
    return error;
}
EXPORT int wait4(int process, int *status, int options, void *usage) {
    return (int)call_pair(SYS_WAIT4, process, (long)status, options, (long)usage, 0, 0, NULL);
}
CALL3(execve, SYS_EXECVE, const char *, char *const *, char *const *)
CALL1(chroot, SYS_CHROOT, const char *)
CALL2(getgroups, SYS_GETGROUPS, int, unsigned *)
CALL2(setgroups, SYS_SETGROUPS, int, const unsigned *)
CALL2(setpgid, SYS_SETPGID, int, int)
CALL1(getpgid, SYS_GETPGID, int)
CALL1(getsid, SYS_GETSID, int)
CALL1(setuid, SYS_SETUID, unsigned)
CALL1(seteuid, SYS_SETEUID, unsigned)
CALL2(setreuid, SYS_SETREUID, unsigned, unsigned)
CALL1(setgid, SYS_SETGID, unsigned)
CALL1(setegid, SYS_SETEGID, unsigned)
CALL2(setregid, SYS_SETREGID, unsigned, unsigned)
EXPORT int getpgrp(void) { return (int)call(SYS_GETPGRP, 0, 0, 0); }
EXPORT int setsid(void) { return (int)call(SYS_SETSID, 0, 0, 0); }
