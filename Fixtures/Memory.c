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

#define EPERM 1
#define ENOMEM 12
#define EACCES 13
#define EINVAL 22
#define ENOTSUP 45

#define MADV_NORMAL 0
#define MADV_DONTNEED 4
#define MADV_FREE 5
#define MADV_ZERO_WIRED_PAGES 6
#define MADV_FREE_REUSABLE 7
#define MADV_PAGEOUT 10
#define MADV_ZERO 11

// arm64 macOS uses 16 KiB user map pages.
#define PAGE 16384L
// MACH_VM_MAX_ADDRESS on arm64 macOS (osfmk/mach/arm/vm_param.h).
#define USER_MAP_MAX 0x7ffffe000000L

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
    long base = sys_mmap(0, 2 * PAGE, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || base <= 0 || (base & (PAGE - 1)) != 0) {
        return 1;
    }
    volatile unsigned char *p = (volatile unsigned char *)base;
    if (p[0] != 0 || p[PAGE - 1] != 0 || p[PAGE] != 0 ||
        p[2 * PAGE - 1] != 0) {
        return 2;
    }
    p[0] = 0x11;
    p[PAGE - 1] = 0x22;
    p[PAGE] = 0x33;
    p[2 * PAGE - 1] = 0x44;
    if (p[0] != 0x11 || p[PAGE - 1] != 0x22 || p[PAGE] != 0x33 ||
        p[2 * PAGE - 1] != 0x44) {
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
    result = sys_mmap(0, PAGE, PROT_READ,
                      MAP_PRIVATE | MAP_ANON | (int)0x40000000, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 6;
    }
    result = sys_mmap(0, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED | MAP_JIT, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 7;
    }
    result = sys_mmap(0, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON, 99, 0, &failed);
    if (!failed || result != EINVAL) {
        return 8;
    }
    // MAP_UNIX03 requires MAP_PRIVATE or MAP_SHARED.
    result = sys_mmap(0, PAGE, PROT_READ, MAP_ANON | MAP_UNIX03, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 9;
    }
    // MAP_FIXED requires the 16 KiB page alignment of the user map.
    result = sys_mmap(0x300005000L, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (!failed || result != EINVAL) {
        return 10;
    }

    // A free non-fixed hint is rounded up to a page.
    long hint = 0x300000000L;
    long hinted = sys_mmap(hint + 0x123, PAGE, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || hinted != hint + PAGE) {
        return 11;
    }
    if (sys_munmap(hinted, PAGE, &failed) || failed) {
        return 12;
    }

    // MAP_FIXED replaces an existing mapping with zero-filled pages.
    long fixed = 0x300004000L;
    result = sys_mmap(fixed, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (failed || result != fixed) {
        return 13;
    }
    volatile unsigned char *fp = (volatile unsigned char *)fixed;
    fp[0] = 0x5a;
    result = sys_mmap(fixed, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (failed || result != fixed || fp[0] != 0) {
        return 14;
    }
    fp[0] = 0x7e;
    if (fp[0] != 0x7e) {
        return 15;
    }
    if (sys_munmap(fixed, PAGE, &failed) || failed) {
        return 16;
    }

    // mprotect requires a page-aligned start. WRITE implies READ.
    result = sys_mprotect(base + 1, PAGE, PROT_READ, &failed);
    if (!failed || result != EINVAL) {
        return 17;
    }
    result = sys_mprotect(base + 0x1000, PAGE, PROT_READ, &failed);
    if (!failed || result != EINVAL) {
        return 18;
    }
    result = sys_mprotect(base, PAGE, PROT_WRITE, &failed);
    if (failed || result != 0) {
        return 19;
    }
    if (p[0] != 0x11) {
        return 20;
    }
    p[0] = 0x66;
    if (p[0] != 0x66) {
        return 21;
    }
    result = sys_mprotect(base, PAGE, PROT_READ, &failed);
    if (failed || result != 0 || p[0] != 0x66) {
        return 22;
    }

    // madvise accepts known behaviors and rejects unknown ones. PAGEOUT is
    // not supported on release kernels.
    result = sys_madvise(base, PAGE, MADV_NORMAL, &failed);
    if (failed || result != 0) {
        return 23;
    }
    result = sys_madvise(base, PAGE, MADV_DONTNEED, &failed);
    if (failed || result != 0) {
        return 24;
    }
    result = sys_madvise(base, PAGE, MADV_FREE, &failed);
    if (failed || result != 0) {
        return 25;
    }
    result = sys_madvise(base, PAGE, 99, &failed);
    if (!failed || result != EINVAL) {
        return 26;
    }
    result = sys_madvise(base, PAGE, MADV_PAGEOUT, &failed);
    if (!failed || result != ENOTSUP) {
        return 27;
    }
    // arm64 rejects address 0 for MADV_FREE and MADV_FREE_REUSABLE when the
    // range is nonempty.
    result = sys_madvise(0, PAGE, MADV_FREE, &failed);
    if (!failed || result != EINVAL) {
        return 28;
    }
    result = sys_madvise(0, PAGE, MADV_FREE_REUSABLE, &failed);
    if (!failed || result != EINVAL) {
        return 29;
    }
    // The end of the range must fit in the arm64 user map maximum.
    result = sys_madvise(USER_MAP_MAX, PAGE, MADV_NORMAL, &failed);
    if (!failed || result != ENOMEM) {
        return 30;
    }
    result = sys_madvise(USER_MAP_MAX - PAGE, PAGE, MADV_NORMAL, &failed);
    if (!failed || result != EINVAL) {
        return 31;
    }
    result = sys_madvise(USER_MAP_MAX - PAGE, 2 * PAGE, MADV_NORMAL, &failed);
    if (!failed || result != ENOMEM) {
        return 32;
    }

    // A zero length succeeds for every known behavior, even at an unmapped
    // address.
    result = sys_madvise(base + 0x123, 0, MADV_NORMAL, &failed);
    if (failed || result != 0) {
        return 33;
    }
    result = sys_madvise(0xdeadbeef000L, 0, MADV_DONTNEED, &failed);
    if (failed || result != 0) {
        return 34;
    }
    result = sys_madvise(0, 0, MADV_FREE_REUSABLE, &failed);
    if (failed || result != 0) {
        return 35;
    }

    // munmap checks page alignment and zero length.
    result = sys_munmap(base + 1, PAGE, &failed);
    if (!failed || result != EINVAL) {
        return 36;
    }
    result = sys_munmap(base + 0x1000, PAGE, &failed);
    if (!failed || result != EINVAL) {
        return 37;
    }
    result = sys_munmap(base, 0, &failed);
    if (!failed || result != EINVAL) {
        return 38;
    }

    // Partial munmap keeps the remaining page mapped.
    long two = sys_mmap(0, 2 * PAGE, PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || two <= 0 || (two & (PAGE - 1)) != 0) {
        return 40;
    }
    volatile unsigned char *tp = (volatile unsigned char *)two;
    tp[0] = 0x11;
    tp[PAGE] = 0x22;
    tp[2 * PAGE - 1] = 0x33;
    if (sys_munmap(two, PAGE, &failed) || failed) {
        return 41;
    }
    result = sys_mprotect(two, PAGE, PROT_READ | PROT_WRITE, &failed);
    if (!failed || result != ENOMEM) {
        return 43;
    }
    result = sys_mprotect(two + PAGE, PAGE, PROT_READ, &failed);
    if (failed || result != 0) {
        return 44;
    }
    if (tp[PAGE] != 0x22 || tp[2 * PAGE - 1] != 0x33) {
        return 45;
    }
    if (sys_munmap(two + PAGE, PAGE, &failed) || failed) {
        return 46;
    }
    result = sys_mprotect(two + PAGE, PAGE, PROT_READ, &failed);
    if (!failed || result != ENOMEM) {
        return 47;
    }

    // A mapping hint that collides with an existing mapping gets another
    // free page instead of overlapping it.
    long first = sys_mmap(hint, PAGE, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || first != hint) {
        return 48;
    }
    long second = sys_mmap(hint, PAGE, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || second <= 0 || (second & (PAGE - 1)) != 0 ||
        (second < hint + PAGE && second + PAGE > hint)) {
        return 49;
    }
    if (sys_munmap(first, PAGE, &failed) || failed ||
        sys_munmap(second, PAGE, &failed) || failed) {
        return 50;
    }

    if (sys_munmap(base, 2 * PAGE, &failed) || failed) {
        return 51;
    }
    result = sys_mprotect(base, PAGE, PROT_READ, &failed);
    if (!failed || result != ENOMEM) {
        return 52;
    }

    // MADV_ZERO clears only the given pages of a writable mapping.
    long zero = sys_mmap(0, 3 * PAGE, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANON, -1, 0, &failed);
    if (failed || zero <= 0) {
        return 53;
    }
    volatile unsigned char *zp = (volatile unsigned char *)zero;
    zp[PAGE - 1] = 0x11;
    zp[PAGE] = 0x22;
    zp[2 * PAGE - 1] = 0x33;
    zp[2 * PAGE] = 0x44;
    result = sys_madvise(zero + PAGE, PAGE, MADV_ZERO, &failed);
    if (failed || result != 0) {
        return 54;
    }
    if (zp[PAGE - 1] != 0x11 || zp[PAGE] != 0 || zp[2 * PAGE - 1] != 0 ||
        zp[2 * PAGE] != 0x44) {
        return 55;
    }
    zp[PAGE] = 0x55;
    if (zp[PAGE] != 0x55) {
        return 56;
    }
    // Zeroing a read-only page fails with EPERM and keeps its contents.
    if (sys_mprotect(zero, PAGE, PROT_READ, &failed) || failed) {
        return 57;
    }
    result = sys_madvise(zero, PAGE, MADV_ZERO, &failed);
    if (!failed || result != EPERM || zp[PAGE - 1] != 0x11) {
        return 58;
    }
    result = sys_madvise(zero, 2 * PAGE, MADV_ZERO_WIRED_PAGES, &failed);
    if (!failed || result != EPERM) {
        return 59;
    }
    if (sys_munmap(zero, 3 * PAGE, &failed) || failed) {
        return 60;
    }

    // __TEXT has no write permission in its maximum protection. A failed
    // mprotect leaves the running code executable.
    long text = (long)&main & ~(PAGE - 1);
    result = sys_mprotect(text, PAGE, PROT_READ | PROT_WRITE, &failed);
    if (!failed || result != EACCES) {
        return 61;
    }

    // __PAGEZERO is below the lowest address of the map.
    result = sys_madvise(PAGE, PAGE, MADV_NORMAL, &failed);
    if (!failed || result != ENOMEM) {
        return 62;
    }
    result = sys_mmap(PAGE, PAGE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0, &failed);
    if (!failed || result != ENOMEM) {
        return 63;
    }
    result = sys_mprotect(PAGE, PAGE, PROT_READ, &failed);
    if (!failed || result != ENOMEM) {
        return 64;
    }

    // The descriptor of anonymous memory can be a tag, here that of mimalloc (100), but not
    // any number (xnu kern_mman.c).
    result = sys_mmap(0, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON,
                      100 << 24, 0, &failed);
    if (failed) {
        return 67;
    }
    result = sys_mmap(0, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON,
                      100 << 24 | 8, 0, &failed);
    if (!failed || result != EINVAL) {
        return 68;
    }

    // Clear 256 bytes with DC ZVA, as xnu's bzero does without reading
    // DCZID_EL0. The bytes around them stay.
    result = sys_mmap(0, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON,
                      -1, 0, &failed);
    if (failed) {
        return 65;
    }
    volatile unsigned char *block = (volatile unsigned char *)result;
    for (int i = 0; i < 384; i++) {
        block[i] = 0xFF;
    }
    for (long at = result + 64; at < result + 320; at += 64) {
        __asm__ volatile("dc zva, %0" : : "r"(at) : "memory");
    }
    for (int i = 0; i < 384; i++) {
        if (block[i] != (i >= 64 && i < 320 ? 0 : 0xFF)) {
            return 66;
        }
    }

    return 42;
}
