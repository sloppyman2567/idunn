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

// There are no ports, so these only let programs go on that ask in passing.
EXPORT unsigned mach_task_self_ = 0x103;
EXPORT int mach_port_deallocate(unsigned task, unsigned port) {
    (void)task;
    (void)port;
    return 0;
}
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

// What Linux knows of it: pages, and the time of the CPUs. The layout is that of xnu's
// mach/task_info.h. The other kinds are missing.
struct task_basic_info {
    uint64_t virtual_size, resident_size, most_resident_size;
    int user_time[2], system_time[2]; // seconds and microseconds
    int policy, suspend_count;
};
EXPORT int task_info(unsigned task, unsigned kind, struct task_basic_info *info, unsigned *count) {
    enum { MACH_TASK_BASIC_INFO = 20, SIZE = sizeof *info / sizeof(int), POLICY_TIMESHARE = 1 };
    enum { KERN_INVALID_ARGUMENT = 4, HOST_PAGE = 4096 };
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
