// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Uses the Darwin read, write, open, close, lseek, dup, dup2 and unlink
// system calls directly.
// argv[1] is a file path to create and read; argv[2] is a missing path;
// argv[3] is an existing directory.

#define SYS_READ 3
#define SYS_WRITE 4
#define SYS_OPEN 5
#define SYS_CLOSE 6
#define SYS_UNLINK 10
#define SYS_DUP 41
#define SYS_DUP2 90
#define SYS_LSEEK 199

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
#define EINVAL 22
#define EOVERFLOW 84

#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define OPEN_MAX 10240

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

int main(int argc, char **argv) {
    if (argc != 4) {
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
    fd = darwin_syscall3(SYS_OPEN, (long)argv[2], O_RDONLY | O_CREAT, 0600, &failed);
    if (failed || fd < 0) {
        return 17;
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

    return 42;
}
