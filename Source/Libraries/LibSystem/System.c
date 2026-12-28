// The computer and its limits: sysconf, uname and their relatives.
#include "LibSystem.h"

enum {
    SC_ARG_MAX = 1,
    SC_CHILD_MAX = 2,
    SC_CLK_TCK = 3,
    SC_NGROUPS_MAX = 4,
    SC_OPEN_MAX = 5,
    SC_VERSION = 8,
    SC_LINE_MAX = 15,
    SC_PAGESIZE = 29,
    SC_IOV_MAX = 56,
    SC_NPROCESSORS_CONF = 57,
    SC_NPROCESSORS_ONLN = 58,
    SC_GETGR_R_SIZE_MAX = 70,
    SC_GETPW_R_SIZE_MAX = 71,
    SC_HOST_NAME_MAX = 72,
    SC_THREAD_STACK_MIN = 93,
    SC_THREADS = 96,
    SC_PHYS_PAGES = 200,
    LIMIT_NPROC = 7,
    LIMIT_NOFILE = 8,
    PAGE = 16384,
    NAME_SIZE = 256,
};

static long number(const char *name) {
    long value = 0;
    size_t size = sizeof value;
    return sysctlbyname(name, &value, &size, NULL, 0) ? -1 : value;
}
static long limit(int which) {
    uint64_t limits[2];
    if (getrlimit(which, limits)) return -1;
    return limits[0] > LONG_MAX - 1 ? -1 : (long)limits[0];
}

EXPORT long sysconf(int name) {
    switch (name) {
    case SC_ARG_MAX: return number("kern.argmax");
    case SC_CHILD_MAX: return limit(LIMIT_NPROC);
    case SC_CLK_TCK: return 100;
    case SC_NGROUPS_MAX: return 16;
    case SC_OPEN_MAX: return limit(LIMIT_NOFILE);
    case SC_VERSION: return 200112;
    case SC_LINE_MAX: return 2048;
    case SC_PAGESIZE: return PAGE;
    case SC_IOV_MAX: return 1024;
    case SC_NPROCESSORS_CONF: return number("hw.ncpu");
    case SC_NPROCESSORS_ONLN: return number("hw.activecpu");
    case SC_GETGR_R_SIZE_MAX:
    case SC_GETPW_R_SIZE_MAX: return 4096;
    case SC_HOST_NAME_MAX: return 255;
    case SC_THREAD_STACK_MIN: return PAGE;
    case SC_THREADS: return 200112;
    case SC_PHYS_PAGES: return number("hw.memsize") / PAGE;
    default: errno = EINVAL; return -1;
    }
}

// The limits of macOS's file systems (sys/unistd.h).
EXPORT long pathconf(const char *path, int name) {
    static const long values[] = {[1] = 32767, 1024, 1024, 255, 1024, 512, 1, 1, 0};
    if (access(path, 0)) return -1;
    if (name >= 1 && name <= 9) return values[name];
    errno = EINVAL;
    return -1;
}

EXPORT int getpagesize(void) { return PAGE; }
EXPORT size_t vm_page_size = PAGE, vm_page_mask = PAGE - 1;
EXPORT int vm_page_shift = 14;

EXPORT int gethostname(char *name, size_t size) {
    return sysctlbyname("kern.hostname", name, &size, NULL, 0);
}

struct names {
    char system[NAME_SIZE], node[NAME_SIZE], release[NAME_SIZE], version[NAME_SIZE],
        machine[NAME_SIZE];
};
EXPORT int uname(struct names *names) {
    static const char *const sources[] = {"kern.ostype", "kern.hostname", "kern.osrelease",
                                          "kern.version", "hw.machine"};
    memset(names, 0, sizeof *names);
    for (int i = 0; i < 5; i++) {
        size_t size = NAME_SIZE;
        if (sysctlbyname(sources[i], (char *)names + i * NAME_SIZE, &size, NULL, 0)) return -1;
    }
    return 0;
}

// The length of the value with its NUL, or 0. The only name that programs use
// is the path of the standard tools.
EXPORT size_t confstr(int name, char *text, size_t size) {
    static const char path[] = "/usr/bin:/bin:/usr/sbin:/sbin";
    if (name != 1) { // _CS_PATH
        errno = EINVAL;
        return 0;
    }
    if (text && size) snprintf(text, size, "%s", path);
    return sizeof path;
}

// How many threads wanted to run in the last 1, 5 and 15 minutes.
EXPORT int getloadavg(double averages[], int count) {
    struct {
        uint32_t averages[3];
        long scale;
    } load;
    size_t size = sizeof load;
    if (sysctlbyname("vm.loadavg", &load, &size, NULL, 0)) return -1;
    if (count > 3) count = 3;
    for (int i = 0; i < count; i++) averages[i] = (double)load.averages[i] / (double)load.scale;
    return count;
}

// Requests to a file system. The ones that programs know are for AFP servers.
EXPORT int fsctl(const char *path, unsigned long request, void *data, unsigned options) {
    (void)path, (void)request, (void)data, (void)options;
    errno = ENOTTY;
    return -1;
}

// The number of this computer, which SQLite writes into locks.
EXPORT int gethostuuid(unsigned char id[16], const struct timespec *wait) {
    (void)wait;
    char text[33] = {0};
    int fd = open("/etc/machine-id", O_RDONLY);
    if (fd < 0 || read(fd, text, 32) != 32) {
        if (fd >= 0) close(fd);
        errno = ENOENT;
        return -1;
    }
    close(fd);
    for (int i = 0; i < 16; i++) {
        char byte[] = {text[i * 2], text[i * 2 + 1], 0};
        id[i] = (unsigned char)strtoul(byte, NULL, 16);
    }
    return 0;
}

// The file name of a terminal.
EXPORT int ttyname_r(int fd, char *name, size_t size) {
    char path[PATH_SIZE];
    if (!isatty(fd) || fcntl(fd, F_GETPATH, path)) return errno;
    if (strlen(path) >= size) return ERANGE;
    memcpy(name, path, strlen(path) + 1);
    return 0;
}
EXPORT char *ttyname(int fd) {
    static char name[PATH_SIZE];
    int error = ttyname_r(fd, name, sizeof name);
    if (!error) return name;
    errno = error;
    return NULL;
}

// CommonCrypto. Returns 0, or kCCRNGFailure.
EXPORT int CCRandomGenerateBytes(void *bytes, size_t count) {
    enum { MOST = 256 }; // that getentropy gives at once
    for (size_t done = 0; done < count; done += MOST) {
        size_t size = count - done < MOST ? count - done : MOST;
        if (getentropy((char *)bytes + done, size)) return -4307;
    }
    return 0;
}

// ---- The Mach kernel ----

// Says that nothing is mapped at the address or after it.
EXPORT int vm_region_64(unsigned task, uint64_t *address, uint64_t *size, int kind, void *info,
                        unsigned *count, unsigned *object) {
    (void)task, (void)address, (void)size, (void)kind, (void)info, (void)count, (void)object;
    return 1; // KERN_INVALID_ADDRESS
}

// ---- Programs that make code ----

// After writing code: the processor must not run old instructions from there.
EXPORT void sys_icache_invalidate(void *start, size_t size) {
    enum { LINE = 64 }; // as CTR_EL0 says
    uintptr_t address = (uintptr_t)start & ~(uintptr_t)(LINE - 1), end = (uintptr_t)start + size;
    __asm__ volatile("dsb ish");
    for (; address < end; address += LINE) __asm__ volatile("ic ivau, %0" ::"r"(address));
    __asm__ volatile("dsb ish\n isb");
}
// Everything here reads the same memory, so there is nothing to write back.
EXPORT void sys_dcache_flush(void *start, size_t size) {
    (void)start;
    (void)size;
}
// On a Mac a thread switches such memory between writing and running. Here it
// allows both at once.
EXPORT int pthread_jit_write_protect_supported_np(void) { return 1; }
EXPORT void pthread_jit_write_protect_np(int enabled) { (void)enabled; }

// ---- Copying files (copyfile.h) ----

// Only the contents, which is what libc++ asks for.
enum { COPYFILE_DATA = 8 };
struct copyfile_state {
    int unused;
};
EXPORT struct copyfile_state *copyfile_state_alloc(void) {
    return calloc(1, sizeof(struct copyfile_state));
}
EXPORT int copyfile_state_free(struct copyfile_state *state) {
    free(state);
    return 0;
}
EXPORT int fcopyfile(int from, int to, struct copyfile_state *state, unsigned flags) {
    (void)state;
    if (flags != COPYFILE_DATA) {
        errno = ENOTSUP;
        return -1;
    }
    enum { PIECE = 65536 };
    char *data = malloc(PIECE);
    if (!data) return -1;
    ssize_t size;
    while ((size = read(from, data, PIECE)) > 0) {
        for (ssize_t done = 0, written; done < size; done += written) {
            if ((written = write(to, data + done, (size_t)(size - done))) >= 0) continue;
            free(data);
            return -1;
        }
    }
    free(data);
    return size < 0 ? -1 : 0;
}

enum { KERN_INVALID_ARGUMENT = 4, KERN_FAILURE = 5, KERN_INVALID_HOST = 22 };

// Read one of Linux's lists of sizes, with lines such as "MemFree:  1234 kB".
struct sizes {
    char text[8192];
};
static _Bool read_sizes(struct sizes *sizes, const char *path) {
    size_t size = 0;
    ssize_t got = -1;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    while (size < sizeof sizes->text - 1 && (got = read(fd, sizes->text + size, sizeof sizes->text - 1 - size)) > 0) size += (size_t)got;
    close(fd);
    sizes->text[size] = 0;
    return got >= 0 && size;
}
// In bytes, or 0 if the list does not have it.
static uint64_t size_of(const struct sizes *sizes, const char *name) {
    const size_t length = strlen(name);
    for (const char *line = sizes->text; line; line = strchr(line, '\n')) {
        line += *line == '\n';
        if (!strncmp(line, name, length) && line[length] == ':') return strtoul(line + length + 1, NULL, 10) * 1024;
    }
    return 0;
}

// xnu's mach/task_info.h, up to its revision 1. The ledgers of the later ones have nothing like them on Linux, so *count
// tells that they are not there, as an older macOS does.
struct task_vm_info {
    uint64_t virtual_size;
    int region_count, page_size;
    uint64_t resident_size, most_resident_size;
    uint64_t device, most_device, internal, most_internal, external, most_external, reusable, most_reusable;
    uint64_t volatile_mapped, volatile_resident, volatile_virtual;
    uint64_t compressed, most_compressed, all_compressed;
    uint64_t footprint; // since revision 1
};
static int task_memory(struct task_vm_info *info, unsigned *count) {
    enum { REVISION_0 = offsetof(struct task_vm_info, footprint) / sizeof(int), REVISION_1 = sizeof *info / sizeof(int) };
    struct sizes status;
    if (*count < REVISION_0) return KERN_INVALID_ARGUMENT;
    if (!read_sizes(&status, "/proc/self/status")) return KERN_FAILURE;
    // What the program wrote itself, in memory and in swap. Linux does not keep the most of these.
    const uint64_t internal = size_of(&status, "RssAnon"), compressed = size_of(&status, "VmSwap");
    const uint64_t external = size_of(&status, "RssFile") + size_of(&status, "RssShmem");
    const struct task_vm_info all = {
        .virtual_size = size_of(&status, "VmSize"),
        .page_size = PAGE,
        .resident_size = size_of(&status, "VmRSS"),
        .most_resident_size = size_of(&status, "VmHWM"),
        .internal = internal,
        .most_internal = internal,
        .external = external,
        .most_external = external,
        .compressed = compressed,
        .most_compressed = compressed,
        .footprint = internal + compressed,
    };
    *count = *count < REVISION_1 ? REVISION_0 : REVISION_1;
    memcpy(info, &all, *count * sizeof(int));
    return 0;
}

// The memory of the computer in pages: xnu's mach/vm_statistics.h, and osfmk/kern/host.c for the sizes that it takes. How
// often something happened since the start is not there and stays 0.
struct vm_statistics {
    unsigned free, active, inactive, wired;
    unsigned events[8];
    unsigned purgeable, purges; // since revision 1
    unsigned speculative; // since revision 2
};
struct vm_statistics64 {
    unsigned free, active, inactive, wired;
    uint64_t events[9];
    unsigned purgeable, speculative;
    uint64_t compressor_events[4]; // since revision 1
    unsigned compressor, throttled, external, internal;
    uint64_t in_compressor;
    uint64_t swapped; // since revision 2
};
static _Bool host_memory(struct vm_statistics64 *result) {
    struct sizes memory;
    if (!read_sizes(&memory, "/proc/meminfo")) return 0;
#define PAGES(name) (size_of(&memory, name) / PAGE)
    const uint64_t total = PAGES("MemTotal"), free = PAGES("MemFree"), active = PAGES("Active"), inactive = PAGES("Inactive");
    const uint64_t others = free + active + inactive;
    *result = (struct vm_statistics64){
        .free = (unsigned)free,
        .active = (unsigned)active,
        .inactive = (unsigned)inactive,
        .wired = (unsigned)(total > others ? total - others : 0),
        // Files that are in memory, which Linux gives up when a program needs the room.
        .external = (unsigned)(PAGES("Active(file)") + PAGES("Inactive(file)")),
        .internal = (unsigned)PAGES("AnonPages"),
        .swapped = PAGES("SwapTotal") - PAGES("SwapFree"),
    };
#undef PAGES
    return total != 0;
}
unsigned mach_host_self(void);
enum { HOST_VM_INFO = 2, HOST_VM_INFO64 = 4 };
EXPORT int host_statistics(unsigned host, int kind, void *info, unsigned *count) {
    enum {
        REVISION_0 = offsetof(struct vm_statistics, purgeable) / sizeof(int),
        REVISION_1 = offsetof(struct vm_statistics, speculative) / sizeof(int),
        REVISION_2 = sizeof(struct vm_statistics) / sizeof(int),
    };
    struct vm_statistics64 memory;
    if (host != mach_host_self()) return KERN_INVALID_HOST;
    if (kind != HOST_VM_INFO) return KERN_INVALID_ARGUMENT;
    if (*count < REVISION_0 || !host_memory(&memory)) return KERN_FAILURE;
    const struct vm_statistics all = {.free = memory.free, .active = memory.active, .inactive = memory.inactive, .wired = memory.wired};
    *count = *count >= REVISION_2 ? REVISION_2 : *count >= REVISION_1 ? REVISION_1 : REVISION_0;
    memcpy(info, &all, *count * sizeof(int));
    return 0;
}
EXPORT int host_statistics64(unsigned host, int kind, void *info, unsigned *count) {
    enum {
        REVISION_0 = offsetof(struct vm_statistics64, compressor_events) / sizeof(int),
        REVISION_1 = offsetof(struct vm_statistics64, swapped) / sizeof(int),
        REVISION_2 = sizeof(struct vm_statistics64) / sizeof(int),
    };
    struct vm_statistics64 memory;
    if (kind != HOST_VM_INFO64) return host_statistics(host, kind, info, count);
    if (host != mach_host_self()) return KERN_INVALID_HOST;
    if (*count < REVISION_0 || !host_memory(&memory)) return KERN_FAILURE;
    *count = *count >= REVISION_2 ? REVISION_2 : *count >= REVISION_1 ? REVISION_1 : REVISION_0;
    memcpy(info, &memory, *count * sizeof(int));
    return 0;
}

// What Linux knows of it: pages, and the time of the CPUs. The layout is that of xnu's
// mach/task_info.h. The other kinds are missing.
struct task_basic_info {
    uint64_t virtual_size, resident_size, most_resident_size;
    int user_time[2], system_time[2]; // seconds and microseconds
    int policy, suspend_count;
};
EXPORT int task_info(unsigned task, unsigned kind, struct task_basic_info *info, unsigned *count) {
    enum { MACH_TASK_BASIC_INFO = 20, TASK_VM_INFO = 22, SIZE = sizeof *info / sizeof(int), POLICY_TIMESHARE = 1 };
    enum { HOST_PAGE = 4096 };
    if (task == mach_task_self_ && kind == TASK_VM_INFO) return task_memory((struct task_vm_info *)info, count);
    if (task != mach_task_self_ || kind != MACH_TASK_BASIC_INFO || *count < SIZE) return KERN_INVALID_ARGUMENT;
    struct {
        long user[2], system[2]; // a timeval each
        long most_resident_size, others[13];
    } usage = {0};
    getrusage(0, &usage);
    char text[128] = "";
    int fd = open("/proc/self/statm", O_RDONLY);
    if (fd >= 0) {
        if (read(fd, text, sizeof text - 1) < 0) text[0] = 0;
        close(fd);
    }
    char *rest;
    uint64_t pages = strtoul(text, &rest, 10), resident = strtoul(rest, NULL, 10);
    *info = (struct task_basic_info){
        pages * HOST_PAGE, resident * HOST_PAGE, (uint64_t)usage.most_resident_size,
        {(int)usage.user[0], (int)usage.user[1]}, {(int)usage.system[0], (int)usage.system[1]},
        POLICY_TIMESHARE, 0,
    };
    *count = SIZE;
    return 0;
}
