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
