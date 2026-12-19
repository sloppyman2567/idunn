// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Uses the Darwin mmap, munmap, mprotect and madvise system calls directly.

#define SYS_MUNMAP 73
#define SYS_MPROTECT 74
#define SYS_MADVISE 75
#define SYS_MMAP 197

#define PROT_NONE 0x0
#define PROT_READ 0x1
#define PROT_WRITE 0x2
#define PROT_EXEC 0x4

#define MAP_SHARED 0x0001
#define MAP_PRIVATE 0x0002
#define MAP_FIXED 0x0010
#define MAP_NORESERVE 0x0040
#define MAP_JIT 0x0800
#define MAP_ANON 0x1000
#define MAP_UNIX03 0x40000

#define EINVAL 22
#define ENOMEM 12
#define ENOTSUP 45

#define MADV_NORMAL 0
#define MADV_DONTNEED 4
#define MADV_FREE 5
#define MADV_PAGEOUT 10

// Raw Darwin syscall: number in x16, svc #0x80. On error the kernel sets the
// carry flag, returns the errno in x0 and zeroes x1.
static long darwin_syscall6(long number, long a0, long a1, long a2, long a3,
                            long a4, long a5, int *failed) {
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    register long x3 __asm__("x3") = a3;
    register long x4 __asm__("x4") = a4;
    register long x5 __asm__("x5") = a5;
    register long x16 __asm__("x16") = number;
    unsigned long carry;
    __asm__ volatile(
        "svc #0x80\n\t"
        "cset %6, cs"
        : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3), "+r"(x4), "+r"(x5), "=&r"(carry)
        : "r"(x16)
        : "memory", "cc");
    *failed = carry != 0;
    return x0;
}

static long sys_mmap(long addr, long len, int prot, int flags, int fd,
                     long long offset, int *failed) {
    return darwin_syscall6(SYS_MMAP, addr, len, prot, flags, fd, (long)offset, failed);
}

static long sys_munmap(long addr, long len, int *failed) {
    return darwin_syscall6(SYS_MUNMAP, addr, len, 0, 0, 0, 0, failed);
}

static long sys_mprotect(long addr, long len, int prot, int *failed) {
    return darwin_syscall6(SYS_MPROTECT, addr, len, prot, 0, 0, 0, failed);
}

static long sys_madvise(long addr, long len, int behavior, int *failed) {
    return darwin_syscall6(SYS_MADVISE, addr, len, behavior, 0, 0, 0, failed);
}

int main(void) {
    int failed = 0;
    long result;

    // Anonymous mmap returns a page-aligned, zero-filled writable range.
    long base = sys_mmap(0, 8192, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || base <= 0 || (base & 4095) != 0) {
        return 1;
    }
    volatile unsigned char *p = (volatile unsigned char *)base;
    if (p[0] != 0 || p[4095] != 0 || p[4096] != 0 || p[8191] != 0) {
        return 2;
    }
    p[0] = 0x11;
    p[4095] = 0x22;
    p[4096] = 0x33;
    p[8191] = 0x44;
    if (p[0] != 0x11 || p[4095] != 0x22 || p[4096] != 0x33 || p[8191] != 0x44) {
        return 3;
    }

    // Zero-length mmap returns NULL success without MAP_UNIX03, and EINVAL
    // with MAP_UNIX03.
    result = sys_mmap(0, 0, PROT_READ, MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || result != 0) {
        return 4;
    }
    result = sys_mmap(0, 0, PROT_READ, MAP_PRIVATE | MAP_ANON | MAP_UNIX03,
                      -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 5;
    }

    // Unknown flags, MAP_JIT with MAP_FIXED, and an unexpected MAP_ANON fd
    // fail with EINVAL.
    result = sys_mmap(0, 4096, PROT_READ,
                      MAP_PRIVATE | MAP_ANON | (int)0x40000000, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 6;
    }
    result = sys_mmap(0, 4096, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED | MAP_JIT, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 7;
    }
    result = sys_mmap(0, 4096, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON, 99, 0, &failed);
    if (!failed || result != EINVAL) {
        return 8;
    }
    // MAP_UNIX03 requires MAP_PRIVATE or MAP_SHARED.
    result = sys_mmap(0, 4096, PROT_READ, MAP_ANON | MAP_UNIX03, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 9;
    }

    // A free non-fixed hint is rounded up to a page.
    long hint = 0x300000000L;
    long hinted = sys_mmap(hint + 0x123, 4096, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || hinted != hint + 0x1000) {
        return 10;
    }
    if (sys_munmap(hinted, 4096, &failed) || failed) {
        return 11;
    }

    // MAP_FIXED replaces an existing mapping with zero-filled pages.
    long fixed = 0x300002000L;
    result = sys_mmap(fixed, 4096, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (failed || result != fixed) {
        return 12;
    }
    volatile unsigned char *fp = (volatile unsigned char *)fixed;
    fp[0] = 0x5a;
    result = sys_mmap(fixed, 4096, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (failed || result != fixed || fp[0] != 0) {
        return 13;
    }
    fp[0] = 0x7e;
    if (fp[0] != 0x7e) {
        return 14;
    }
    if (sys_munmap(fixed, 4096, &failed) || failed) {
        return 15;
    }

    // mprotect requires a page-aligned start. WRITE implies READ.
    result = sys_mprotect(base + 1, 4096, PROT_READ, &failed);
    if (!failed || result != EINVAL) {
        return 16;
    }
    result = sys_mprotect(base, 4096, PROT_WRITE, &failed);
    if (failed || result != 0) {
        return 17;
    }
    if (p[0] != 0x11) {
        return 18;
    }
    p[0] = 0x66;
    if (p[0] != 0x66) {
        return 19;
    }
    result = sys_mprotect(base, 4096, PROT_READ, &failed);
    if (failed || result != 0 || p[0] != 0x66) {
        return 20;
    }

    // madvise accepts known behaviors and rejects unknown ones. PAGEOUT is
    // not supported on release kernels.
    result = sys_madvise(base, 4096, MADV_NORMAL, &failed);
    if (failed || result != 0) {
        return 21;
    }
    result = sys_madvise(base, 4096, MADV_DONTNEED, &failed);
    if (failed || result != 0) {
        return 22;
    }
    result = sys_madvise(base, 4096, MADV_FREE, &failed);
    if (failed || result != 0) {
        return 23;
    }
    result = sys_madvise(base, 4096, 99, &failed);
    if (!failed || result != EINVAL) {
        return 24;
    }
    result = sys_madvise(base, 4096, MADV_PAGEOUT, &failed);
    if (!failed || result != ENOTSUP) {
        return 25;
    }
    // arm64 rejects address 0 for MADV_FREE when the range is nonempty.
    result = sys_madvise(0, 4096, MADV_FREE, &failed);
    if (!failed || result != EINVAL) {
        return 26;
    }

    // munmap checks alignment and zero length, and removes the range.
    result = sys_munmap(base + 1, 4096, &failed);
    if (!failed || result != EINVAL) {
        return 27;
    }
    result = sys_munmap(base, 0, &failed);
    if (!failed || result != EINVAL) {
        return 28;
    }

    // Partial munmap keeps the remaining page mapped.
    long two = sys_mmap(0, 8192, PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || two <= 0 || (two & 4095) != 0) {
        return 29;
    }
    volatile unsigned char *tp = (volatile unsigned char *)two;
    tp[0] = 0x11;
    tp[4096] = 0x22;
    tp[8191] = 0x33;
    if (sys_munmap(two, 4096, &failed) || failed) {
        return 30;
    }
    result = sys_mprotect(two, 4096, PROT_READ | PROT_WRITE, &failed);
    if (!failed || result != ENOMEM) {
        return 31;
    }
    result = sys_mprotect(two + 4096, 4096, PROT_READ, &failed);
    if (failed || result != 0) {
        return 32;
    }
    if (tp[4096] != 0x22 || tp[8191] != 0x33) {
        return 33;
    }
    if (sys_munmap(two + 4096, 4096, &failed) || failed) {
        return 34;
    }
    result = sys_mprotect(two + 4096, 4096, PROT_READ, &failed);
    if (!failed || result != ENOMEM) {
        return 35;
    }

    // A mapping hint that collides with an existing mapping gets another
    // free page instead of overlapping it.
    long first = sys_mmap(hint, 4096, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || first != hint) {
        return 36;
    }
    long second = sys_mmap(hint, 4096, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || second <= 0 || (second & 4095) != 0 ||
        (second < hint + 4096 && second + 4096 > hint)) {
        return 37;
    }
    if (sys_munmap(first, 4096, &failed) || failed ||
        sys_munmap(second, 4096, &failed) || failed) {
        return 38;
    }

    if (sys_munmap(base, 8192, &failed) || failed) {
        return 39;
    }
    result = sys_mprotect(base, 4096, PROT_READ, &failed);
    if (!failed || result != ENOMEM) {
        return 40;
    }

    return 42;
}
