// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Uses the Darwin read, write, open, close, lseek, dup, dup2, unlink, pipe,
// stat, fstat, stat64 and fstat64 system calls directly.
// argv[1] is a file path to create and read; argv[2] is a missing path;
// argv[3] is an existing directory; argv[4] is a symlink to argv[1];
// argv[5] is a symlink loop; argv[6] is a FIFO.

#define SYS_READ 3
#define SYS_WRITE 4
#define SYS_OPEN 5
#define SYS_CLOSE 6
#define SYS_UNLINK 10
#define SYS_DUP 41
#define SYS_PIPE 42
#define SYS_SIGACTION 46
#define SYS_DUP2 90
#define SYS_STAT 188
#define SYS_FSTAT 189
#define SYS_LSEEK 199
#define SYS_STAT64 338
#define SYS_FSTAT64 339

#define O_RDONLY 0x0000
#define O_WRONLY 0x0001
#define O_RDWR 0x0002
#define O_APPEND 0x0008
#define O_CREAT 0x0200
#define O_TRUNC 0x0400
#define O_EXCL 0x0800

#define EPERM 1
#define ENOENT 2
#define EBADF 9
#define EFAULT 14
#define EEXIST 17
#define ENOTDIR 20
#define EINVAL 22
#define ESPIPE 29
#define EPIPE 32
#define ELOOP 62
#define ENAMETOOLONG 63
#define EOVERFLOW 84

#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define OPEN_MAX 10240

#define S_IFMT 0170000
#define S_IFIFO 0010000
#define S_IFCHR 0020000
#define S_IFDIR 0040000
#define S_IFREG 0100000
#define PIPE_BLKSIZE 16384
#define PIPE_MODE (S_IFIFO | 0660)

// xnu bsd/sys/stat.h user64_stat (stat/fstat) and user64_stat64
// (stat64/fstat64) layouts for a 64-bit process.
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

// Raw Darwin syscall: number in x16, svc #0x80. On error the kernel sets the
// carry flag, returns the errno in x0 and zeroes x1, so x1 is an output too.
static long darwin_syscall3(long number, long a0, long a1, long a2, int *failed) {
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    register long x16 __asm__("x16") = number;
    unsigned long carry;
    __asm__ volatile(
        "svc #0x80\n\t"
        "cset %2, cs"
        : "+r"(x0), "+r"(x1), "=&r"(carry)
        : "r"(x2), "r"(x16)
        : "memory", "cc");
    *failed = carry != 0;
    return x0;
}

static long darwin_syscall2(long number, long a0, long a1, int *failed) {
    return darwin_syscall3(number, a0, a1, 0, failed);
}

// Darwin pipe(2) has no user pointer: the kernel puts the read end in
// retval[0] and the write end in retval[1], and ARM64 returns them in x0/x1.
static long darwin_pipe(long *write_fd, int *failed) {
    register long x0 __asm__("x0") = 0;
    register long x1 __asm__("x1") = 0;
    register long x16 __asm__("x16") = SYS_PIPE;
    unsigned long carry;
    __asm__ volatile(
        "svc #0x80\n\t"
        "cset %2, cs"
        : "+r"(x0), "+r"(x1), "=&r"(carry)
        : "r"(x16)
        : "memory", "cc");
    *failed = carry != 0;
    *write_fd = x1;
    return x0;
}

int main(int argc, char **argv) {
    if (argc != 7) {
        return 1;
    }
    int failed = 0;
    const char payload[] = "hello\n";

    long fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDWR | O_CREAT | O_TRUNC, 0644, &failed);
    if (failed || fd < 0) {
        return 2;
    }
    long written = darwin_syscall3(SYS_WRITE, fd, (long)payload, 6, &failed);
    if (failed || written != 6) {
        return 3;
    }
    long closed = darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed);
    if (failed || closed != 0) {
        return 4;
    }

    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 5;
    }
    char buffer[16];
    long got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 6) {
        return 6;
    }
    for (long i = 0; i < 6; i++) {
        if (buffer[i] != payload[i]) {
            return 7;
        }
    }
    // At end of file, read returns 0 and still clears carry.
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 0) {
        return 8;
    }
    closed = darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed);
    if (failed || closed != 0) {
        return 9;
    }

    // Closing it again fails with EBADF and the carry flag set.
    long result = darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed);
    if (!failed || result != EBADF) {
        return 10;
    }

    // A missing file fails with ENOENT and the carry flag set.
    result = darwin_syscall3(SYS_OPEN, (long)argv[2], O_RDONLY, 0, &failed);
    if (!failed || result != ENOENT) {
        return 11;
    }

    // Darwin truncates with O_TRUNC even for O_RDONLY.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY | O_TRUNC, 0, &failed);
    if (failed || fd < 0) {
        return 12;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 13;
    }
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 14;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 0) {
        return 15;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 16;
    }

    // Darwin allows creating a file with O_RDONLY access.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[2], O_RDONLY | O_CREAT, 01600, &failed);
    if (failed || fd < 0) {
        return 17;
    }
    // open clears the sticky bit of the create mode.
    struct darwin_stat64v created;
    result = darwin_syscall2(SYS_FSTAT64, fd, (long)&created, &failed);
    if (failed || result != 0 || created.st_mode != (S_IFREG | 0600)) {
        return 161;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 18;
    }

    // O_APPEND with O_TRUNC truncates first, then writes at the end.
    fd = darwin_syscall3(
        SYS_OPEN, (long)argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0644, &failed);
    if (failed || fd < 0) {
        return 19;
    }
    written = darwin_syscall3(SYS_WRITE, fd, (long)"one", 3, &failed);
    if (failed || written != 3) {
        return 20;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 21;
    }
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_WRONLY | O_APPEND | O_TRUNC, 0, &failed);
    if (failed || fd < 0) {
        return 22;
    }
    written = darwin_syscall3(SYS_WRITE, fd, (long)"two", 3, &failed);
    if (failed || written != 3) {
        return 23;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 24;
    }
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 25;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 3 || buffer[0] != 't' || buffer[1] != 'w' || buffer[2] != 'o') {
        return 26;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 27;
    }

    // O_CREAT|O_EXCL on an existing file fails with EEXIST.
    result = darwin_syscall3(
        SYS_OPEN, (long)argv[1], O_WRONLY | O_CREAT | O_EXCL, 0644, &failed);
    if (!failed || result != EEXIST) {
        return 28;
    }

    // Access mode 3 is invalid and fails with EINVAL.
    result = darwin_syscall3(SYS_OPEN, (long)argv[1], 3, 0, &failed);
    if (!failed || result != EINVAL) {
        return 29;
    }

    // lseek moves the file offset and returns the new offset.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 30;
    }
    long pos = darwin_syscall3(SYS_LSEEK, fd, 1, SEEK_SET, &failed);
    if (failed || pos != 1) {
        return 31;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, 1, &failed);
    if (failed || got != 1 || buffer[0] != 'w') {
        return 32;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, -1, SEEK_END, &failed);
    if (failed || pos != 2) {
        return 33;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, 0, SEEK_CUR, &failed);
    if (failed || pos != 2) {
        return 34;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, 1, &failed);
    if (failed || got != 1 || buffer[0] != 'o') {
        return 35;
    }
    result = darwin_syscall3(SYS_LSEEK, fd, 0, 99, &failed);
    if (!failed || result != EINVAL) {
        return 36;
    }
    result = darwin_syscall3(SYS_LSEEK, 99, 0, SEEK_SET, &failed);
    if (!failed || result != EBADF) {
        return 37;
    }

    // dup returns a new descriptor that shares the file offset.
    long copy = darwin_syscall3(SYS_DUP, fd, 0, 0, &failed);
    if (failed || copy < 0 || copy == fd) {
        return 38;
    }
    pos = darwin_syscall3(SYS_LSEEK, copy, 0, SEEK_SET, &failed);
    if (failed || pos != 0) {
        return 39;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, 1, &failed);
    if (failed || got != 1 || buffer[0] != 't') {
        return 40;
    }
    pos = darwin_syscall3(SYS_LSEEK, copy, 0, SEEK_CUR, &failed);
    if (failed || pos != 1) {
        return 41;
    }
    // Closing the original keeps the copy open.
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 50;
    }
    pos = darwin_syscall3(SYS_LSEEK, copy, 1, SEEK_SET, &failed);
    if (failed || pos != 1) {
        return 51;
    }
    got = darwin_syscall3(SYS_READ, copy, (long)buffer, 1, &failed);
    if (failed || got != 1 || buffer[0] != 'w') {
        return 52;
    }
    if (darwin_syscall3(SYS_CLOSE, copy, 0, 0, &failed) || failed) {
        return 53;
    }

    // dup2 places the descriptor at the requested number and shares the offset.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 54;
    }
    result = darwin_syscall3(SYS_DUP2, fd, 7, 0, &failed);
    if (failed || result != 7) {
        return 55;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, 2, SEEK_SET, &failed);
    if (failed || pos != 2) {
        return 56;
    }
    got = darwin_syscall3(SYS_READ, 7, (long)buffer, 1, &failed);
    if (failed || got != 1 || buffer[0] != 'o') {
        return 57;
    }
    // dup2 to the same descriptor returns it unchanged.
    result = darwin_syscall3(SYS_DUP2, fd, fd, 0, &failed);
    if (failed || result != fd) {
        return 58;
    }
    result = darwin_syscall3(SYS_DUP2, fd, OPEN_MAX, 0, &failed);
    if (!failed || result != EBADF) {
        return 59;
    }
    result = darwin_syscall3(SYS_DUP2, 99, 8, 0, &failed);
    if (!failed || result != EBADF) {
        return 60;
    }
    if (darwin_syscall3(SYS_CLOSE, 7, 0, 0, &failed) || failed) {
        return 61;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 62;
    }

    // dup2 over an open descriptor closes the old target.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 63;
    }
    // Open a second, independent description for the old target.
    copy = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || copy < 0) {
        return 64;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, 0, SEEK_SET, &failed);
    if (failed || pos != 0) {
        return 65;
    }
    pos = darwin_syscall3(SYS_LSEEK, copy, 2, SEEK_SET, &failed);
    if (failed || pos != 2) {
        return 66;
    }
    result = darwin_syscall3(SYS_DUP2, fd, copy, 0, &failed);
    if (failed || result != copy) {
        return 67;
    }
    pos = darwin_syscall3(SYS_LSEEK, copy, 0, SEEK_CUR, &failed);
    if (failed || pos != 0) {
        return 68;
    }
    if (darwin_syscall3(SYS_CLOSE, copy, 0, 0, &failed) || failed) {
        return 69;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 70;
    }

    // dup of a closed or invalid descriptor fails with EBADF.
    result = darwin_syscall3(SYS_DUP, 99, 0, 0, &failed);
    if (!failed || result != EBADF) {
        return 71;
    }

    // unlink removes argv[2], which was created earlier.
    result = darwin_syscall3(SYS_UNLINK, (long)argv[2], 0, 0, &failed);
    if (failed || result != 0) {
        return 72;
    }
    result = darwin_syscall3(SYS_OPEN, (long)argv[2], O_RDONLY, 0, &failed);
    if (!failed || result != ENOENT) {
        return 73;
    }
    result = darwin_syscall3(SYS_UNLINK, (long)argv[2], 0, 0, &failed);
    if (!failed || result != ENOENT) {
        return 74;
    }
    result = darwin_syscall3(SYS_UNLINK, 0, 0, 0, &failed);
    if (!failed || result != EFAULT) {
        return 75;
    }

    // lseek with a positive relative offset that overflows fails with EOVERFLOW.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 76;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, 2, SEEK_SET, &failed);
    if (failed || pos != 2) {
        return 77;
    }
    result = darwin_syscall3(SYS_LSEEK, fd, 0x7fffffffffffffffL, SEEK_CUR, &failed);
    if (!failed || result != EOVERFLOW) {
        return 78;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 79;
    }

    // Character devices keep the requested offset, including negative offsets.
    fd = darwin_syscall3(SYS_OPEN, (long)"/dev/null", O_RDWR, 0, &failed);
    if (failed || fd < 0) {
        return 80;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, -5, SEEK_SET, &failed);
    if (failed || pos != -5) {
        return 81;
    }
    pos = darwin_syscall3(SYS_LSEEK, fd, 0, SEEK_CUR, &failed);
    if (failed || pos != -5) {
        return 82;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 83;
    }

    // unlink of a directory fails with EPERM.
    result = darwin_syscall3(SYS_UNLINK, (long)argv[3], 0, 0, &failed);
    if (!failed || result != EPERM) {
        return 84;
    }

    // stat/fstat return the Darwin stat layouts. The old stat/fstat syscalls
    // use user64_stat (120 bytes), stat64/fstat64 use user64_stat64 (144).
    struct darwin_stat_old oldst;
    struct darwin_stat64v st;
    for (long i = 0; i < (long)sizeof(st); i++) {
        ((unsigned char *)&st)[i] = 0xaa;
    }
    for (long i = 0; i < (long)sizeof(oldst); i++) {
        ((unsigned char *)&oldst)[i] = 0xaa;
    }
    result = darwin_syscall2(SYS_STAT, (long)argv[1], (long)&oldst, &failed);
    if (failed || result != 0) {
        return 85;
    }
    if ((oldst.st_mode & S_IFMT) != S_IFREG || oldst.st_size != 3) {
        return 86;
    }
    if (oldst.st_ino == 0 || oldst.st_nlink == 0 || oldst.st_blksize <= 0) {
        return 87;
    }
    if (oldst.st_flags != 0 || oldst.st_lspare != 0 ||
        oldst.st_qspare[0] != 0 || oldst.st_qspare[1] != 0) {
        return 88;
    }

    result = darwin_syscall2(SYS_STAT64, (long)argv[1], (long)&st, &failed);
    if (failed || result != 0) {
        return 89;
    }
    if ((st.st_mode & S_IFMT) != S_IFREG || st.st_size != 3) {
        return 90;
    }
    if (st.st_ino == 0 || st.st_nlink == 0 || st.st_blksize <= 0) {
        return 91;
    }
    if (st.st_dev != oldst.st_dev ||
        (unsigned int)st.st_ino != oldst.st_ino ||
        st.st_mode != oldst.st_mode || st.st_uid != oldst.st_uid ||
        st.st_gid != oldst.st_gid) {
        return 92;
    }
    if (st.st_flags != 0 || st.st_lspare != 0 ||
        st.st_qspare[0] != 0 || st.st_qspare[1] != 0) {
        return 93;
    }
    if (st.st_atimespec.tv_sec != oldst.st_atimespec.tv_sec ||
        st.st_atimespec.tv_nsec != oldst.st_atimespec.tv_nsec) {
        return 94;
    }

    // stat follows symlinks by default and reports directory types.
    result = darwin_syscall2(SYS_STAT64, (long)argv[3], (long)&st, &failed);
    if (failed || result != 0) {
        return 95;
    }
    if ((st.st_mode & S_IFMT) != S_IFDIR || st.st_nlink == 0) {
        return 96;
    }
    result = darwin_syscall2(SYS_STAT64, (long)argv[4], (long)&st, &failed);
    if (failed || result != 0) {
        return 97;
    }
    if ((st.st_mode & S_IFMT) != S_IFREG || st.st_size != 3) {
        return 98;
    }
    result = darwin_syscall2(SYS_STAT64, (long)argv[2], (long)&st, &failed);
    if (!failed || result != ENOENT) {
        return 99;
    }
    result = darwin_syscall2(SYS_STAT64, (long)argv[5], (long)&st, &failed);
    if (!failed || result != ELOOP) {
        return 100;
    }
    result = darwin_syscall2(SYS_STAT64, 0, (long)&st, &failed);
    if (!failed || result != EFAULT) {
        return 101;
    }
    result = darwin_syscall2(SYS_STAT64, (long)argv[1], 0, &failed);
    if (!failed || result != EFAULT) {
        return 102;
    }
    // Lookup happens before copyout in xnu fstatat_internal, so a missing
    // file with a NULL buffer returns ENOENT, not EFAULT.
    result = darwin_syscall2(SYS_STAT64, (long)argv[2], 0, &failed);
    if (!failed || result != ENOENT) {
        return 103;
    }

    char long_path[1025];
    for (long i = 0; i < 1024; i++) {
        long_path[i] = 'a';
    }
    long_path[1024] = 0;
    result = darwin_syscall2(SYS_STAT64, (long)long_path, (long)&st, &failed);
    if (!failed || result != ENAMETOOLONG) {
        return 104;
    }

    char notdir[1024];
    long len = 0;
    while (argv[1][len] != 0 && len < 1000) {
        notdir[len] = argv[1][len];
        len++;
    }
    if (len == 0 || len > 1000) {
        return 105;
    }
    notdir[len++] = '/';
    notdir[len++] = 'x';
    notdir[len] = 0;
    result = darwin_syscall2(SYS_STAT64, (long)notdir, (long)&st, &failed);
    if (!failed || result != ENOTDIR) {
        return 106;
    }

    result = darwin_syscall2(SYS_STAT64, (long)"/dev/null", (long)&st, &failed);
    if (failed || result != 0) {
        return 107;
    }
    if ((st.st_mode & S_IFMT) != S_IFCHR || st.st_rdev == 0) {
        return 108;
    }

    // fstat on a regular descriptor.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 109;
    }
    result = darwin_syscall2(SYS_FSTAT, fd, (long)&oldst, &failed);
    if (failed || result != 0) {
        return 110;
    }
    result = darwin_syscall2(SYS_FSTAT64, fd, (long)&st, &failed);
    if (failed || result != 0) {
        return 111;
    }
    if ((st.st_mode & S_IFMT) != S_IFREG || st.st_size != 3) {
        return 112;
    }
    if ((unsigned int)st.st_ino != oldst.st_ino ||
        st.st_dev != oldst.st_dev || st.st_nlink != oldst.st_nlink) {
        return 113;
    }
    result = darwin_syscall2(SYS_FSTAT64, fd, 0, &failed);
    if (!failed || result != EFAULT) {
        return 114;
    }
    result = darwin_syscall2(SYS_FSTAT64, 99, (long)&st, &failed);
    if (!failed || result != EBADF) {
        return 115;
    }
    // xnu fstat looks up the descriptor before copyout.
    result = darwin_syscall2(SYS_FSTAT64, 99, 0, &failed);
    if (!failed || result != EBADF) {
        return 116;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 117;
    }

    // pipe returns the read end in x0 and the write end in x1.
    long pipe_write = -1;
    long pipe_read = darwin_pipe(&pipe_write, &failed);
    if (failed || pipe_read < 0 || pipe_write < 0 ||
        pipe_read == pipe_write) {
        return 118;
    }
    if (pipe_read != 3 || pipe_write != 4) {
        return 119;
    }
    result = darwin_syscall2(SYS_FSTAT64, pipe_read, (long)&st, &failed);
    if (failed || result != 0) {
        return 120;
    }
    if (st.st_mode != PIPE_MODE) {
        return 121;
    }
    if (st.st_dev != 0 || st.st_nlink != 0 || st.st_rdev != 0) {
        return 122;
    }
    if (st.st_blksize != PIPE_BLKSIZE || st.st_size != 0 ||
        st.st_blocks != 0) {
        return 123;
    }
    if (st.st_ino == 0) {
        return 124;
    }
    struct darwin_stat64v stw;
    result = darwin_syscall2(SYS_FSTAT64, pipe_write, (long)&stw, &failed);
    if (failed || result != 0) {
        return 125;
    }
    if (stw.st_mode != PIPE_MODE || stw.st_dev != 0 || stw.st_nlink != 0 ||
        stw.st_blksize != PIPE_BLKSIZE || stw.st_size != 0 ||
        stw.st_blocks != 0) {
        return 126;
    }
    if (stw.st_uid != st.st_uid || stw.st_gid != st.st_gid) {
        return 127;
    }
    result = darwin_syscall2(SYS_FSTAT, pipe_read, (long)&oldst, &failed);
    if (failed || result != 0 || oldst.st_mode != PIPE_MODE ||
        oldst.st_blksize != PIPE_BLKSIZE) {
        return 128;
    }

    written = darwin_syscall3(SYS_WRITE, pipe_write, (long)"hello", 5, &failed);
    if (failed || written != 5) {
        return 129;
    }
    result = darwin_syscall2(SYS_FSTAT64, pipe_read, (long)&st, &failed);
    if (failed || result != 0 || st.st_size != 5 || st.st_blocks != 1 ||
        st.st_blksize != PIPE_BLKSIZE || st.st_mode != PIPE_MODE) {
        return 130;
    }
    result = darwin_syscall2(SYS_FSTAT64, pipe_write, (long)&stw, &failed);
    if (failed || result != 0 || stw.st_size != 5 || stw.st_blocks != 1) {
        return 131;
    }
    // lseek checks for a pipe before the whence switch and returns ESPIPE.
    result = darwin_syscall3(SYS_LSEEK, pipe_read, 0, SEEK_SET, &failed);
    if (!failed || result != ESPIPE) {
        return 132;
    }
    result = darwin_syscall3(SYS_LSEEK, pipe_read, 0, 99, &failed);
    if (!failed || result != ESPIPE) {
        return 133;
    }
    result = darwin_syscall3(SYS_LSEEK, pipe_write, 0, SEEK_CUR, &failed);
    if (!failed || result != ESPIPE) {
        return 134;
    }
    result = darwin_syscall3(SYS_WRITE, pipe_read, (long)payload, 1, &failed);
    if (!failed || result != EBADF) {
        return 135;
    }
    result = darwin_syscall3(SYS_READ, pipe_write, (long)buffer, 1, &failed);
    if (!failed || result != EBADF) {
        return 136;
    }
    got = darwin_syscall3(SYS_READ, pipe_read, (long)buffer, 16, &failed);
    if (failed || got != 5) {
        return 137;
    }
    if (buffer[0] != 'h' || buffer[1] != 'e' || buffer[2] != 'l' ||
        buffer[3] != 'l' || buffer[4] != 'o') {
        return 138;
    }
    result = darwin_syscall2(SYS_FSTAT64, pipe_read, (long)&st, &failed);
    if (failed || result != 0 || st.st_size != 0 || st.st_blocks != 0) {
        return 139;
    }
    if (darwin_syscall3(SYS_CLOSE, pipe_read, 0, 0, &failed) || failed) {
        return 140;
    }
    // Ignore SIGPIPE, which would end the program: {handler SIG_IGN,
    // trampoline, mask and flags}.
    static const long ignore[3] = {1, 0, 0};
    if (darwin_syscall3(SYS_SIGACTION, 13, (long)ignore, 0, &failed) || failed) {
        return 173;
    }
    result = darwin_syscall3(SYS_WRITE, pipe_write, (long)"x", 1, &failed);
    if (!failed || result != EPIPE) {
        return 141;
    }
    if (darwin_syscall3(SYS_CLOSE, pipe_write, 0, 0, &failed) || failed) {
        return 142;
    }

    // A failed read into an invalid guest pointer keeps the bytes in the pipe.
    long err_read = -1;
    long err_write = -1;
    err_read = darwin_pipe(&err_write, &failed);
    if (failed || err_read < 0 || err_write < 0) {
        return 143;
    }
    written = darwin_syscall3(SYS_WRITE, err_write, (long)"hello", 5, &failed);
    if (failed || written != 5) {
        return 144;
    }
    result = darwin_syscall3(SYS_READ, err_read, 0, 5, &failed);
    if (!failed || result != EFAULT) {
        return 145;
    }
    result = darwin_syscall2(SYS_FSTAT64, err_read, (long)&st, &failed);
    if (failed || result != 0 || st.st_size != 5 || st.st_blocks != 1 ||
        st.st_blksize != PIPE_BLKSIZE) {
        return 146;
    }
    char kept[16];
    got = darwin_syscall3(SYS_READ, err_read, (long)kept, sizeof(kept), &failed);
    if (failed || got != 5 || kept[0] != 'h' || kept[1] != 'e' ||
        kept[2] != 'l' || kept[3] != 'l' || kept[4] != 'o') {
        return 147;
    }
    result = darwin_syscall2(SYS_FSTAT64, err_read, (long)&st, &failed);
    if (failed || result != 0 || st.st_size != 0 || st.st_blocks != 0) {
        return 148;
    }

    // Closing the read end discards unread data; the write end then reports
    // size 0 and the fallback PIPE_SIZE block size.
    written = darwin_syscall3(SYS_WRITE, err_write, (long)"world", 5, &failed);
    if (failed || written != 5) {
        return 149;
    }
    result = darwin_syscall2(SYS_FSTAT64, err_write, (long)&stw, &failed);
    if (failed || result != 0 || stw.st_size != 5 || stw.st_blocks != 1) {
        return 150;
    }
    if (darwin_syscall3(SYS_CLOSE, err_read, 0, 0, &failed) || failed) {
        return 151;
    }
    result = darwin_syscall2(SYS_FSTAT64, err_write, (long)&stw, &failed);
    if (failed || result != 0 || stw.st_size != 0 || stw.st_blocks != 0 ||
        stw.st_blksize != PIPE_BLKSIZE || stw.st_mode != PIPE_MODE) {
        return 152;
    }
    result = darwin_syscall3(SYS_WRITE, err_write, (long)"x", 1, &failed);
    if (!failed || result != EPIPE) {
        return 153;
    }
    if (darwin_syscall3(SYS_CLOSE, err_write, 0, 0, &failed) || failed) {
        return 154;
    }

    // A large write grows the xnu pipe buffer to 65536 for pipe_stat.
    long big_read = -1;
    long big_write = -1;
    big_read = darwin_pipe(&big_write, &failed);
    if (failed || big_read < 0 || big_write < 0) {
        return 155;
    }
    char big[20000];
    for (long i = 0; i < 20000; i++) {
        big[i] = (char)('a' + (i % 26));
    }
    written = darwin_syscall3(SYS_WRITE, big_write, (long)big, 20000, &failed);
    if (failed || written != 20000) {
        return 156;
    }
    result = darwin_syscall2(SYS_FSTAT64, big_read, (long)&st, &failed);
    if (failed || result != 0 || st.st_size != 20000 || st.st_blocks != 1 ||
        st.st_blksize != 65536) {
        return 157;
    }
    result = darwin_syscall2(SYS_FSTAT64, big_write, (long)&stw, &failed);
    if (failed || result != 0 || stw.st_size != 20000 || stw.st_blocks != 1 ||
        stw.st_blksize != 65536) {
        return 158;
    }
    if (darwin_syscall3(SYS_CLOSE, big_read, 0, 0, &failed) || failed) {
        return 159;
    }
    if (darwin_syscall3(SYS_CLOSE, big_write, 0, 0, &failed) || failed) {
        return 160;
    }

    // A count above INT_MAX fails before the descriptor lookup.
    result = darwin_syscall3(SYS_READ, 99, (long)buffer, 0x80000000L, &failed);
    if (!failed || result != EINVAL) {
        return 162;
    }
    result = darwin_syscall3(SYS_WRITE, 99, (long)buffer, 0x80000000L, &failed);
    if (!failed || result != EINVAL) {
        return 163;
    }

    // open checks the access mode before it reads the path.
    result = darwin_syscall3(SYS_OPEN, 8, 3, 0, &failed);
    if (!failed || result != EINVAL) {
        return 164;
    }

    // A read into a bad buffer keeps the file offset.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[1], O_RDONLY, 0, &failed);
    if (failed || fd < 0) {
        return 165;
    }
    result = darwin_syscall3(SYS_READ, fd, 8, 2, &failed);
    if (!failed || result != EFAULT) {
        return 166;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 3 || buffer[0] != 't') {
        return 167;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 168;
    }

    // A FIFO read returns the bytes that are ready and does not wait for
    // the full count.
    fd = darwin_syscall3(SYS_OPEN, (long)argv[6], O_RDWR, 0, &failed);
    if (failed || fd < 0) {
        return 169;
    }
    written = darwin_syscall3(SYS_WRITE, fd, (long)"abc", 3, &failed);
    if (failed || written != 3) {
        return 170;
    }
    got = darwin_syscall3(SYS_READ, fd, (long)buffer, sizeof(buffer), &failed);
    if (failed || got != 3 || buffer[0] != 'a' || buffer[2] != 'c') {
        return 171;
    }
    if (darwin_syscall3(SYS_CLOSE, fd, 0, 0, &failed) || failed) {
        return 172;
    }

    return 42;
}
