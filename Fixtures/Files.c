// File attributes, descriptor flags, record locks, poll, options and system
// information. Runs in an empty folder. Returns 42, or the number of the check
// that failed.
//
// With -DREAL_HEADERS it uses the system's headers, like Fixtures/Threads.c.
#ifdef REAL_HEADERS
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <libgen.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#define MTIME st_mtimespec
#define ATIME st_atimespec
#else
#define O_SEARCH O_DIRECTORY
#define MTIME st_mtim
#define ATIME st_atim
#endif
#else
#define MTIME st_mtimespec
#define ATIME st_atimespec
typedef unsigned long size_t;
typedef struct thread *pthread_t;
struct timespec { long tv_sec, tv_nsec; };
struct timeval { long tv_sec; int tv_usec; };
struct stat {
    int st_dev;
    unsigned short st_mode, st_nlink;
    unsigned long st_ino;
    unsigned st_uid, st_gid, st_rdev, pad;
    struct timespec st_atimespec, st_mtimespec, change, birth;
    long st_size;
    char rest[40];
};
struct flock { long l_start, l_len; int l_pid; short l_type, l_whence; };
struct pollfd { int fd; short events, revents; };
struct iovec { void *iov_base; size_t iov_len; };
struct option { const char *name; int has_arg, *flag, val; };
struct rlimit { unsigned long rlim_cur, rlim_max; };
struct utsname { char sysname[256], nodename[256], release[256], version[256], machine[256]; };
#define NULL ((void *)0)
#define S_ISLNK(mode) (((mode) & 0170000) == 0120000)
enum { ENOENT = 2, EBADF = 9, ENOMEM = 12, EINVAL = 22, EAGAIN = 35 };
enum { O_RDONLY = 0, O_WRONLY = 1, O_RDWR = 2, O_ACCMODE = 3, O_NONBLOCK = 4, O_APPEND = 8, O_CREAT = 0x200, O_SEARCH = 0x40100000 };
enum { F_DUPFD = 0, F_GETFD = 1, F_SETFD = 2, F_GETFL = 3, F_SETFL = 4, F_GETLK = 7, F_SETLK = 8, F_SETLKW = 9 };
enum { FD_CLOEXEC = 1, F_UNLCK = 2, F_WRLCK = 3, F_GETPATH = 50, SEEK_SET = 0 };
enum { POLLIN = 1, POLLOUT = 4, POLLHUP = 16, POLLNVAL = 32, RLIMIT_NOFILE = 8, UTIME_OMIT = -2 };
enum { R_OK = 4, W_OK = 2, F_OK = 0, _SC_PAGESIZE = 29, _SC_NPROCESSORS_ONLN = 58 };
extern char *optarg;
extern int optind;
int *__error(void);
#define errno (*__error())
int open(const char *, int, ...), open_dprotected_np(const char *, int, int, int, ...), close(int), fcntl(int, int, ...), unlink(const char *);
long read(int, void *, size_t), write(int, const void *, size_t);
long pread(int, void *, size_t, long), pwrite(int, const void *, size_t, long);
long readv(int, const struct iovec *, int), writev(int, const struct iovec *, int);
long lseek(int, long, int), readlink(const char *, char *, size_t), sysconf(int);
int stat(const char *, struct stat *), lstat(const char *, struct stat *), fstat(int, struct stat *);
int chmod(const char *, unsigned short), fchmod(int, unsigned short), link(const char *, const char *);
int symlink(const char *, const char *), mkdir(const char *, unsigned short), rmdir(const char *);
int chdir(const char *), access(const char *, int), truncate(const char *, long), ftruncate(int, long);
int fsync(int), pipe(int *), dup(int), usleep(unsigned), poll(struct pollfd *, unsigned, int);
int utimes(const char *, const struct timeval *), futimens(int, const struct timespec *);
unsigned short umask(unsigned short);
int getrlimit(int, struct rlimit *), setrlimit(int, const struct rlimit *), uname(struct utsname *);
int getpid(void), getppid(void), getpgrp(void);
unsigned getuid(void), geteuid(void);
int sysctl(int *, unsigned, void *, size_t *, void *, size_t);
int sysctlbyname(const char *, void *, size_t *, void *, size_t);
int getopt(int, char *const *, const char *);
int getopt_long(int, char *const *, const char *, const struct option *, int *);
char *dirname(char *), *basename(char *);
int pthread_create(pthread_t *, const void *, void *(*)(void *), void *), pthread_join(pthread_t, void **);
int strcmp(const char *, const char *), memcmp(const void *, const void *, size_t);
char *strcat(char *, const char *), *strcpy(char *, const char *);
size_t strlen(const char *);
#define no_argument 0
#define required_argument 1
#define optional_argument 2
#endif

static int check_names(void) {
    struct stat info;
    char text[64] = "";
    umask(022);
    int fd = open("file", O_RDWR | O_CREAT, 0666);
    if (fd < 0 || write(fd, "0123456789", 10) != 10 || fsync(fd)) return 1;
    if (fstat(fd, &info) || (info.st_mode & 0777) != 0644) return 2;
    if (chmod("file", 0600) || stat("file", &info) || (info.st_mode & 0777) != 0600) return 3;
    if (fchmod(fd, 0640) || stat("file", &info) || (info.st_mode & 0777) != 0640) return 4;
    if (link("file", "second") || stat("second", &info) || info.st_nlink != 2) return 5;
    if (symlink("file", "pointer") || lstat("pointer", &info) || !S_ISLNK(info.st_mode)) return 6;
    if (readlink("pointer", text, 3) != 3 || memcmp(text, "fil", 4)) return 7;
    if (access("pointer", R_OK | W_OK) || !access("missing", F_OK) || errno != ENOENT) return 8;
    if (mkdir("folder", 0777) || chdir("folder") || access("../file", F_OK) || chdir("..")) return 9;
#if !defined(REAL_HEADERS) || defined(__APPLE__)
    // Crashlytics opens its files with a protection class, here C, and closes what it gets.
    int kept = open_dprotected_np("protected", O_RDWR | O_CREAT, 3, 0, 0600);
    if (kept <= 2 || fstat(kept, &info) || (info.st_mode & 0777) != 0600 || close(kept)) return 97;
    if (open_dprotected_np("missing", O_RDONLY, 3, 0) != -1 || errno != ENOENT) return 98;
    if (open_dprotected_np("file", O_RDONLY, 3, 4) != -1 || errno != EINVAL) return 99; // O_DP_AUTHENTICATE
    unlink("protected");
#endif
    // xz writes its folder to the disk like this.
    int folder = open("folder", O_SEARCH);
    if (folder < 0 || fsync(folder) || close(folder)) return 10;
    if (rmdir("folder") || !rmdir("folder") || errno != ENOENT) return 22;

    if (pread(fd, text, 3, 4) != 3 || memcmp(text, "456", 3)) return 11;
    if (pwrite(fd, "ab", 2, 8) != 2 || lseek(fd, 0, 1) != 10) return 12;
    char one[4] = "", two[8] = "";
    struct iovec parts[2] = {{one, 3}, {two, 7}};
    lseek(fd, 0, SEEK_SET);
    if (readv(fd, parts, 2) != 10 || memcmp(one, "012", 3) || memcmp(two, "34567ab", 7)) return 13;
    if (writev(fd, parts, 2) != 10 || ftruncate(fd, 15) || lseek(fd, 0, 2) != 15) return 14;
    if (truncate("file", 5) || stat("file", &info) || info.st_size != 5) return 15;

    struct timespec times[2] = {{1000, 123456789}, {2000, 987654321}};
    if (futimens(fd, times) || stat("file", &info)) return 16;
    if (info.ATIME.tv_nsec != 123456789 || info.MTIME.tv_sec != 2000) return 17;
    if (info.MTIME.tv_nsec != 987654321) return 18;
    times[0].tv_nsec = UTIME_OMIT;
    times[1].tv_sec = 3000;
    if (futimens(fd, times) || stat("file", &info)) return 19;
    if (info.ATIME.tv_sec != 1000 || info.MTIME.tv_sec != 3000) return 20;
    struct timeval old[2] = {{4000, 5}, {5000, 6}};
    if (utimes("file", old) || stat("file", &info) || info.MTIME.tv_nsec != 6000) return 21;
    close(fd);
    return 0;
}

static int ends[2];
static void *write_later(void *argument) {
    usleep(20000);
    write(ends[1], "x", 1);
    return argument;
}

static int check_descriptors(void) {
    char text[8];
    int fd = open("file", O_RDWR | O_APPEND);
    int flags = fcntl(fd, F_GETFL);
    if ((flags & O_ACCMODE) != O_RDWR || !(flags & O_APPEND) || flags & O_NONBLOCK) return 30;
    if (fcntl(fd, F_GETFD) || fcntl(fd, F_SETFD, FD_CLOEXEC) || fcntl(fd, F_GETFD) != 1) return 31;
    int copy = fcntl(fd, F_DUPFD, 20);
    if (copy != 20 || fcntl(copy, F_GETFD) || fcntl(99, F_GETFD) != -1 || errno != EBADF) return 32;
    if (fcntl(fd, F_DUPFD, -1) != -1 || errno != EINVAL) return 33;
#if !defined(REAL_HEADERS) || defined(__APPLE__)
    char path[1024];
    if (fcntl(fd, F_GETPATH, path) || path[0] != '/' || strcmp(basename(path), "file")) return 34;
#endif

    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET, .l_start = 1, .l_len = 2};
    if (fcntl(fd, F_SETLK, &lock) || fcntl(fd, F_SETLKW, &lock)) return 35;
    if (fcntl(fd, F_GETLK, &lock) || lock.l_type != F_UNLCK) return 36; // our own does not count
    lock.l_type = F_UNLCK;
    if (fcntl(fd, F_SETLK, &lock)) return 37;
    close(copy);
    close(fd);

    pipe(ends);
    if (fcntl(ends[0], F_SETFL, O_NONBLOCK) || !(fcntl(ends[0], F_GETFL) & O_NONBLOCK)) return 40;
    if (read(ends[0], text, 1) != -1 || errno != EAGAIN) return 41;
    struct pollfd fds[3] = {{ends[0], POLLIN, 0}, {ends[1], POLLOUT, 0}, {-1, POLLIN, 7}};
    if (poll(fds, 3, 0) != 1 || fds[0].revents || fds[1].revents != POLLOUT || fds[2].revents) return 42;
    pthread_t thread;
    pthread_create(&thread, NULL, write_later, NULL);
    if (poll(fds, 1, 5000) != 1 || fds[0].revents != POLLIN) return 43;
    pthread_join(thread, NULL);
    if (read(ends[0], text, 8) != 1 || poll(fds, 1, 10) != 0) return 44;
    close(ends[1]);
    if (poll(fds, 1, 1000) != 1 || !(fds[0].revents & POLLHUP)) return 45;
    fds[0].fd = 98;
    if (poll(fds, 1, -1) != 1 || fds[0].revents != POLLNVAL) return 46;
    fcntl(ends[0], F_SETFL, 0);
    if (read(ends[0], text, 1) != 0) return 47;
    close(ends[0]);
    return 0;
}

// Write what the options are, one after the other.
static char seen[256];
static void parse(int count, char **arguments, const char *known, const struct option *options) {
    seen[0] = 0;
    optind = 1;
    for (int option; (option = getopt_long(count, arguments, known, options, NULL)) != -1;) {
        char text[2] = {(char)option, 0};
        strcat(strcat(strcat(seen, text), optarg ? optarg : ""), " ");
    }
    strcat(seen, "|");
    for (int i = optind; i < count; i++) strcat(strcat(seen, " "), arguments[i]);
}

static int check_options(void) {
    static const struct option options[] = {{"all", no_argument, NULL, 'a'},
                                            {"block", required_argument, NULL, 'b'},
                                            {"color", optional_argument, NULL, 'c'},
                                            {"block-size", required_argument, NULL, 'B'},
                                            {NULL, 0, NULL, 0}};
#define PARSE(known, ...)                                                                          \
    do {                                                                                           \
        char *list[] = {"program", __VA_ARGS__, NULL};                                             \
        parse((int)(sizeof list / sizeof *list) - 1, list, known, options);                        \
    } while (0)
    PARSE("ab:c::", "x", "-ab5", "y", "--col=red", "-c", "z", "--", "-a", "w");
    if (strcmp(seen, "a b5 cred c | x y z -a w")) return 50;
    PARSE("ab:c::", "one", "two", "--block", "7", "three", "-b", "8", "-cblue");
    if (strcmp(seen, "b7 b8 cblue | one two three")) return 51;
    PARSE("+ab:", "-a", "x", "-b", "1");
    if (strcmp(seen, "a | x -b 1")) return 52;
    PARSE("-a", "x", "-a", "y");
    if (strcmp(seen, "\001x a \001y |")) return 53;
    PARSE(":ab:", "--block", "3", "-q", "--none", "--bl", "-b");
    if (strcmp(seen, "b3 ? ? ? : |")) return 54;
    char *plain[] = {"program", "-xf", "name", "rest", NULL};
    optind = 1;
    if (getopt(4, plain, "xf:") != 'x' || getopt(4, plain, "xf:") != 'f') return 55;
    if (strcmp(optarg, "name") || getopt(4, plain, "xf:") != -1 || optind != 3) return 56;
    return 0;
}

static int check_paths(void) {
    static const char *const cases[][3] = {
        {"/usr/lib/", "/usr", "lib"}, {"file", ".", "file"}, {"/", "/", "/"}, {"", ".", "."},
        {"a//b//", "a", "b"},         {"/x", "/", "x"},
    };
    for (int i = 0; i < 6; i++) {
        char one[32], two[32];
        strcpy(one, cases[i][0]);
        strcpy(two, cases[i][0]);
        if (strcmp(dirname(one), cases[i][1])) return 60 + i;
#if !defined(REAL_HEADERS) || defined(__APPLE__)
        if (strcmp(basename(two), cases[i][2])) return 70 + i;
#endif
    }
    return 0;
}

static int check_system(void) {
    struct utsname names;
    struct rlimit limit;
    if (sysconf(_SC_PAGESIZE) < 4096 || sysconf(_SC_NPROCESSORS_ONLN) < 1 || getpid() < 2) return 80;
    if (uname(&names) || !names.sysname[0] || !names.machine[0]) return 81;
    if (getrlimit(RLIMIT_NOFILE, &limit) || limit.rlim_cur < 64) return 82;
    limit.rlim_cur = 50;
    if (setrlimit(RLIMIT_NOFILE, &limit) || fcntl(1, F_DUPFD, 50) != -1) return 83;
#if !defined(REAL_HEADERS) || defined(__APPLE__)
    int count = 0;
    long large = 0;
    char type[8];
    size_t size = sizeof count;
    if (sysctlbyname("hw.ncpu", &count, &size, NULL, 0) || count < 1 || size != 4) return 84;
    size = sizeof large;
    if (sysctlbyname("hw.ncpu", &large, &size, NULL, 0) || large != count || size != 8) return 85;
    if (sysctlbyname("hw.memsize", &large, &size, NULL, 0) || large < 1 << 26) return 86;
    if (sysctlbyname("kern.ostype", NULL, &size, NULL, 0) || size != 7) return 87;
    if (sysctlbyname("kern.ostype", type, &size, NULL, 0) || strcmp(type, "Darwin")) return 88;
    if (!sysctlbyname("hw.nothing", NULL, &size, NULL, 0) || errno != ENOENT) return 89;

    // CTL_KERN, KERN_PROC, KERN_PROC_PID. Darwin arm64 kinfo_proc.
    int mib[] = {1, 14, 1, getpid()};
    int info[648 / sizeof(int)] = {-1};
    if (sysctl(mib, 4, NULL, &size, NULL, 0) || size < sizeof info) return 90;
    size = sizeof info - 1;
    if (sysctl(mib, 4, info, &size, NULL, 0) != -1 || errno != ENOMEM || size || info[0] != -1) return 91;
    size = sizeof info;
    if (sysctl(mib, 4, info, &size, NULL, 0) || size != sizeof info) return 92;
    if (!(info[32 / 4] & 4) || info[40 / 4] != getpid() || info[560 / 4] != getppid() ||
        info[564 / 4] != getpgrp() || !((char *)info)[243]) return 93;
    if (!sysctl(mib, 3, info, &size, NULL, 0) || errno != EINVAL) return 94;
    mib[3] = -1;
    if (sysctl(mib, 4, info, &size, NULL, 0) || size) return 95;
#ifndef REAL_HEADERS
    // Idunn exposes only this guest. The test executable is named Program.
    int filters[][2] = {{0, 0}, {2, getpgrp()}, {5, (int)geteuid()}, {6, (int)getuid()}};
    for (int i = 0; i < 4; i++) {
        mib[2] = filters[i][0];
        mib[3] = filters[i][1];
        size = sizeof info;
        if (sysctl(mib, i ? 4 : 3, info, &size, NULL, 0) || size != sizeof info ||
            strcmp((char *)info + 243, "Program")) return 96;
    }
#endif
#endif
    return 0;
}

int main(void) {
    int failed = check_names();
    if (!failed) failed = check_descriptors();
    if (!failed) failed = check_options();
    if (!failed) failed = check_paths();
    if (!failed) failed = check_system();
    return failed ? failed : 42;
}
