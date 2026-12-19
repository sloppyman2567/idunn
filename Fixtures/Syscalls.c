// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Uses the Darwin read, write, open and close system calls directly.
// argv[1] is a file path to create and read; argv[2] is a missing path.

#define SYS_READ 3
#define SYS_WRITE 4
#define SYS_OPEN 5
#define SYS_CLOSE 6

#define O_RDONLY 0x0000
#define O_RDWR 0x0002
#define O_CREAT 0x0200
#define O_TRUNC 0x0400

#define EBADF 9
#define ENOENT 2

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
    if (argc != 3) {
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

    return 42;
}
