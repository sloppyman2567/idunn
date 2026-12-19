// Real ARM64 Mach-O test program for standard stream fstat on pipes.
// The test runs this through the command line with stdin, stdout and stderr
// connected to anonymous pipes.

#define SYS_FSTAT 189
#define SYS_FSTAT64 339

#define S_IFIFO 0010000
#define PIPE_BLKSIZE 16384
#define PIPE_MODE (S_IFIFO | 0660)

struct darwin_timespec {
    long long tv_sec;
    long long tv_nsec;
};
struct darwin_stat_old {
    int st_dev;
    unsigned int st_ino;
    unsigned short st_mode;
    unsigned short st_nlink;
    unsigned int st_uid;
    unsigned int st_gid;
    int st_rdev;
    struct darwin_timespec st_atimespec;
    struct darwin_timespec st_mtimespec;
    struct darwin_timespec st_ctimespec;
    long long st_size;
    long long st_blocks;
    int st_blksize;
    unsigned int st_flags;
    unsigned int st_gen;
    int st_lspare;
    long long st_qspare[2];
};
struct darwin_stat64v {
    int st_dev;
    unsigned short st_mode;
    unsigned short st_nlink;
    unsigned long long st_ino;
    unsigned int st_uid;
    unsigned int st_gid;
    int st_rdev;
    struct darwin_timespec st_atimespec;
    struct darwin_timespec st_mtimespec;
    struct darwin_timespec st_ctimespec;
    struct darwin_timespec st_birthtimespec;
    long long st_size;
    long long st_blocks;
    int st_blksize;
    unsigned int st_flags;
    unsigned int st_gen;
    unsigned int st_lspare;
    long long st_qspare[2];
};
_Static_assert(sizeof(struct darwin_stat_old) == 120, "user64_stat size");
_Static_assert(sizeof(struct darwin_stat64v) == 144, "user64_stat64 size");

static long darwin_syscall2(long number, long a0, long a1, int *failed) {
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x16 __asm__("x16") = number;
    unsigned long carry;
    __asm__ volatile(
        "svc #0x80\n\t"
        "cset %2, cs"
        : "+r"(x0), "+r"(x1), "=&r"(carry)
        : "r"(x16)
        : "memory", "cc");
    *failed = carry != 0;
    return x0;
}

int main(void) {
    int failed = 0;
    struct darwin_stat64v st;
    struct darwin_stat_old oldst;
    for (long fd = 0; fd < 3; fd++) {
        long result = darwin_syscall2(SYS_FSTAT64, fd, (long)&st, &failed);
        if (failed || result != 0) {
            return 1 + (int)fd;
        }
        if (st.st_mode != PIPE_MODE) {
            return 10 + (int)fd;
        }
        if (st.st_dev != 0 || st.st_nlink != 0 || st.st_rdev != 0) {
            return 20 + (int)fd;
        }
        if (st.st_blksize != PIPE_BLKSIZE || st.st_size != 0 ||
            st.st_blocks != 0) {
            return 30 + (int)fd;
        }
        if (st.st_ino == 0) {
            return 40 + (int)fd;
        }
        result = darwin_syscall2(SYS_FSTAT, fd, (long)&oldst, &failed);
        if (failed || result != 0) {
            return 50 + (int)fd;
        }
        if (oldst.st_mode != PIPE_MODE || oldst.st_dev != 0 ||
            oldst.st_nlink != 0 || oldst.st_rdev != 0 ||
            oldst.st_blksize != PIPE_BLKSIZE) {
            return 60 + (int)fd;
        }
    }
    return 42;
}
