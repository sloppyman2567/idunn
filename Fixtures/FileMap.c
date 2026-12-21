// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Uses the Darwin mmap and msync system calls on files.
// argv[1] is a 20000-byte file where byte i is i % 251; argv[2] is a
// directory; argv[3] is another 20000-byte file. The program changes bytes 5
// and 19999 of the first file to 0xAA and 0xBB, and byte 6 to 0xCC. It
// empties the second file.

#define SYS_READ 3
#define SYS_WRITE 4
#define SYS_OPEN 5
#define SYS_CLOSE 6
#define SYS_PIPE 42
#define SYS_MSYNC 65
#define SYS_MUNMAP 73
#define SYS_MPROTECT 74
#define SYS_MADVISE 75
#define SYS_MMAP 197
#define SYS_LSEEK 199

#define O_RDONLY 0x0000
#define O_WRONLY 0x0001
#define O_RDWR 0x0002
#define O_TRUNC 0x0400

#define PROT_NONE 0x0
#define PROT_READ 0x1
#define PROT_WRITE 0x2
#define RW (PROT_READ | PROT_WRITE)

#define MAP_SHARED 0x0001
#define MAP_PRIVATE 0x0002
#define MAP_FIXED 0x0010
#define MAP_ANON 0x1000
#define MAP_UNIX03 0x40000

#define MS_ASYNC 0x1
#define MS_SYNC 0x10
#define MADV_ZERO 11

#define EPERM 1
#define EBADF 9
#define ENOMEM 12
#define EACCES 13
#define EFAULT 14
#define ENODEV 19
#define EINVAL 22
#define ENOTSUP 45

#define PAGE 16384L
#define FILE_SIZE 20000L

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

static int failed;

static long sys3(long number, long a0, long a1, long a2) {
    return darwin_syscall6(number, a0, a1, a2, 0, 0, 0, &failed);
}

static long map(long addr, long len, int prot, int flags, long fd, long offset) {
    return darwin_syscall6(SYS_MMAP, addr, len, prot, flags, fd, offset, &failed);
}

// True when the last system call failed with this errno.
static int is_error(long result, long expected) {
    return failed && result == expected;
}

// Read one byte of the file with lseek and read.
static int file_byte(long fd, long offset) {
    unsigned char byte = 0;
    sys3(SYS_LSEEK, fd, offset, 0);
    if (failed || sys3(SYS_READ, fd, (long)&byte, 1) != 1) {
        return -1;
    }
    return byte;
}

int main(int argc, char **argv) {
    if (argc != 4) {
        return 1;
    }
    long result;
    long ro = sys3(SYS_OPEN, (long)argv[1], O_RDONLY, 0);
    if (failed) {
        return 2;
    }
    long rw = sys3(SYS_OPEN, (long)argv[1], O_RDWR, 0);
    if (failed) {
        return 3;
    }

    // A private mapping has the file bytes, then zeros to the end of the
    // page. Writes stay in memory, even from a read-only descriptor.
    long address = map(0, FILE_SIZE, RW, MAP_PRIVATE, ro, 0);
    if (failed || (address & (PAGE - 1)) != 0) {
        return 4;
    }
    volatile unsigned char *p = (volatile unsigned char *)address;
    for (long i = 0; i < 2 * PAGE; i++) {
        if (p[i] != (i < FILE_SIZE ? i % 251 : 0)) {
            return 5;
        }
    }
    p[5] = 0x11;
    if (p[5] != 0x11 || file_byte(ro, 5) != 5) {
        return 6;
    }
    result = sys3(SYS_MADVISE, address, PAGE, MADV_ZERO);
    if (!is_error(result, ENOTSUP)) {
        return 7;
    }
    if (sys3(SYS_MUNMAP, address, FILE_SIZE, 0) || failed) {
        return 8;
    }

    // Writes to a shared mapping reach the file, also in its partly filled
    // last page, and writes to the file show in the mapping.
    address = map(0, FILE_SIZE, RW, MAP_SHARED, rw, 0);
    if (failed) {
        return 9;
    }
    p = (volatile unsigned char *)address;
    if (p[0] != 0 || p[250] != 250 || p[FILE_SIZE - 1] != (FILE_SIZE - 1) % 251) {
        return 10;
    }
    p[5] = 0xAA;
    p[FILE_SIZE - 1] = 0xBB;
    if (file_byte(ro, 5) != 0xAA || file_byte(ro, FILE_SIZE - 1) != 0xBB) {
        return 11;
    }
    unsigned char byte = 0xCC;
    sys3(SYS_LSEEK, rw, 6, 0);
    if (failed || sys3(SYS_WRITE, rw, (long)&byte, 1) != 1 || p[6] != 0xCC) {
        return 12;
    }
    // Bytes after the end of the file are memory only.
    p[FILE_SIZE] = 0x22;
    p[2 * PAGE - 1] = 0x33;
    if (p[FILE_SIZE] != 0x22 || p[2 * PAGE - 1] != 0x33 ||
        sys3(SYS_LSEEK, ro, 0, 2) != FILE_SIZE) {
        return 13;
    }
    result = sys3(SYS_MADVISE, address, PAGE, MADV_ZERO);
    if (!is_error(result, EPERM) || p[5] != 0xAA) {
        return 14;
    }

    // msync needs an aligned address, a length, and one of the two modes.
    if (sys3(SYS_MSYNC, address, FILE_SIZE, MS_SYNC) || failed) {
        return 15;
    }
    if (sys3(SYS_MSYNC, address, FILE_SIZE, MS_ASYNC) || failed) {
        return 16;
    }
    result = sys3(SYS_MSYNC, address + 1, PAGE, MS_SYNC);
    if (!is_error(result, EINVAL)) {
        return 17;
    }
    result = sys3(SYS_MSYNC, address, 0, MS_SYNC);
    if (!is_error(result, EINVAL)) {
        return 18;
    }
    result = sys3(SYS_MSYNC, address, PAGE, MS_SYNC | MS_ASYNC);
    if (!is_error(result, EINVAL)) {
        return 19;
    }

    // Anonymous memory that replaces the mapping is not tied to the file.
    result = map(address, 2 * PAGE, RW, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0);
    if (failed || result != address || p[5] != 0) {
        return 20;
    }
    p[5] = 0x44;
    if (file_byte(ro, 5) != 0xAA) {
        return 21;
    }
    if (sys3(SYS_MUNMAP, address, 2 * PAGE, 0) || failed) {
        return 22;
    }
    result = sys3(SYS_MSYNC, address, PAGE, MS_SYNC);
    if (!is_error(result, ENOMEM)) {
        return 23;
    }

    // A shared mapping cannot be writable without a writable descriptor.
    result = map(0, PAGE, RW, MAP_SHARED, ro, 0);
    if (!is_error(result, EACCES)) {
        return 24;
    }
    address = map(0, PAGE, PROT_READ, MAP_SHARED, ro, 0);
    if (failed) {
        return 25;
    }
    result = sys3(SYS_MPROTECT, address, PAGE, RW);
    if (!is_error(result, EACCES)) {
        return 26;
    }
    if (sys3(SYS_MUNMAP, address, PAGE, 0) || failed) {
        return 27;
    }

    // Pages after the last file page are mapped but cannot be used.
    address = map(0, 3 * PAGE, RW, MAP_SHARED, rw, 0);
    if (failed) {
        return 28;
    }
    if (sys3(SYS_MPROTECT, address, 3 * PAGE, PROT_READ) || failed) {
        return 29;
    }
    sys3(SYS_LSEEK, rw, 0, 0);
    result = sys3(SYS_WRITE, rw, address + 2 * PAGE, 1);
    if (!is_error(result, EFAULT)) {
        return 30;
    }
    if (sys3(SYS_MSYNC, address, 3 * PAGE, MS_SYNC) || failed) {
        return 31;
    }
    if (sys3(SYS_MUNMAP, address, 3 * PAGE, 0) || failed) {
        return 32;
    }

    // The offset selects the file page. An unaligned offset moves the result
    // inside the page unless MAP_UNIX03 is set.
    address = map(0, 100, PROT_READ, MAP_PRIVATE, ro, PAGE);
    if (failed || *(volatile unsigned char *)address != PAGE % 251) {
        return 33;
    }
    long inside = map(0, 100, PROT_READ, MAP_SHARED, ro, PAGE + 100);
    if (failed || (inside & (PAGE - 1)) != 100 ||
        *(volatile unsigned char *)inside != (PAGE + 100) % 251) {
        return 34;
    }
    result = map(0, 100, PROT_READ, MAP_SHARED | MAP_UNIX03, ro, PAGE + 100);
    if (!is_error(result, EINVAL)) {
        return 35;
    }
    result = map(address, 100, PROT_READ, MAP_PRIVATE | MAP_FIXED, ro, 100);
    if (!is_error(result, EINVAL)) {
        return 36;
    }
    result = map(address + 100, 100, PROT_READ, MAP_PRIVATE | MAP_FIXED, ro, 100);
    if (failed || result != address + 100 ||
        *(volatile unsigned char *)result != 100) {
        return 37;
    }

    // Descriptors that cannot be mapped.
    result = map(0, PAGE, PROT_READ, MAP_PRIVATE, 99, 0);
    if (!is_error(result, EBADF)) {
        return 38;
    }
    long fd = sys3(SYS_OPEN, (long)argv[1], O_WRONLY, 0);
    if (failed) {
        return 39;
    }
    result = map(0, PAGE, PROT_WRITE, MAP_SHARED, fd, 0);
    if (!is_error(result, EACCES)) {
        return 40;
    }
    sys3(SYS_CLOSE, fd, 0, 0);
    fd = sys3(SYS_OPEN, (long)argv[2], O_RDONLY, 0);
    if (failed) {
        return 41;
    }
    result = map(0, PAGE, PROT_READ, MAP_PRIVATE, fd, 0);
    if (!is_error(result, EINVAL)) {
        return 43;
    }
    sys3(SYS_CLOSE, fd, 0, 0);
    fd = sys3(SYS_OPEN, (long)"/dev/null", O_RDWR, 0);
    if (failed) {
        return 44;
    }
    result = map(0, PAGE, PROT_READ, MAP_PRIVATE, fd, 0);
    if (!is_error(result, ENODEV)) {
        return 45;
    }
    sys3(SYS_CLOSE, fd, 0, 0);
    fd = sys3(SYS_PIPE, 0, 0, 0);
    if (failed) {
        return 46;
    }
    result = map(0, PAGE, PROT_READ, MAP_PRIVATE, fd, 0);
    if (!is_error(result, EINVAL)) {
        return 47;
    }

    // A zero length succeeds with 0, but the descriptor is checked first.
    result = map(0, 0, PROT_READ, MAP_PRIVATE, ro, 0);
    if (failed || result != 0) {
        return 48;
    }
    result = map(0, 0, PROT_READ, MAP_PRIVATE, 99, 0);
    if (!is_error(result, EBADF)) {
        return 49;
    }

    // A mapping stays valid after its descriptor is closed.
    address = map(0, FILE_SIZE, PROT_READ, MAP_SHARED, ro, 0);
    if (failed) {
        return 50;
    }
    sys3(SYS_CLOSE, ro, 0, 0);
    sys3(SYS_CLOSE, rw, 0, 0);
    p = (volatile unsigned char *)address;
    if (p[5] != 0xAA || p[6] != 0xCC || p[FILE_SIZE - 1] != 0xBB) {
        return 51;
    }

    // System calls fail with EFAULT when the file behind their buffer got
    // shorter, and the program goes on.
    ro = sys3(SYS_OPEN, (long)argv[1], O_RDONLY, 0);
    if (failed) {
        return 52;
    }
    rw = sys3(SYS_OPEN, (long)argv[3], O_RDWR, 0);
    if (failed) {
        return 53;
    }
    address = map(0, FILE_SIZE, RW, MAP_SHARED, rw, 0);
    if (failed || ((volatile unsigned char *)address)[PAGE] != PAGE % 251) {
        return 54;
    }
    sys3(SYS_OPEN, (long)argv[3], O_WRONLY | O_TRUNC, 0);
    if (failed) {
        return 55;
    }
    result = sys3(SYS_READ, ro, address, 16);
    if (!is_error(result, EFAULT)) {
        return 56;
    }
    result = sys3(SYS_READ, ro, address, FILE_SIZE);
    if (!is_error(result, EFAULT)) {
        return 57;
    }
    result = sys3(SYS_WRITE, rw, address + PAGE, 16);
    if (!is_error(result, EFAULT)) {
        return 58;
    }
    result = sys3(SYS_OPEN, address, O_RDONLY, 0);
    if (!is_error(result, EFAULT)) {
        return 59;
    }
    return 42;
}
