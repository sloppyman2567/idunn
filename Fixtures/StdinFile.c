// Real ARM64 Mach-O test program for a standard input redirected from a file.
// The test gives it a 200000-byte file where byte i is i % 251.

#define SYS_READ 3
#define SYS_LSEEK 199

#define SEEK_SET 0
#define SEEK_CUR 1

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

static unsigned char data[150000];

int main(void) {
    int failed = 0;

    // A short read moves the shared file offset by exactly that much.
    long got = darwin_syscall3(SYS_READ, 0, (long)data, 1, &failed);
    if (failed || got != 1 || data[0] != 0) {
        return 1;
    }
    long pos = darwin_syscall3(SYS_LSEEK, 0, 0, SEEK_CUR, &failed);
    if (failed || pos != 1) {
        return 2;
    }

    // A regular file fills the whole count.
    got = darwin_syscall3(SYS_READ, 0, (long)data, sizeof(data), &failed);
    if (failed || got != sizeof(data)) {
        return 3;
    }
    for (long i = 0; i < got; i++) {
        if (data[i] != (i + 1) % 251) {
            return 4;
        }
    }

    // A read after lseek starts at the new offset.
    pos = darwin_syscall3(SYS_LSEEK, 0, 100, SEEK_SET, &failed);
    if (failed || pos != 100) {
        return 5;
    }
    got = darwin_syscall3(SYS_READ, 0, (long)data, 1, &failed);
    if (failed || got != 1 || data[0] != 100) {
        return 6;
    }
    return 42;
}
