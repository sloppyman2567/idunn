// os_log. Clang packs the values, as it does for programs on macOS. With the argument
// "off" nothing may be enabled. Returns 42, or the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

typedef NSObject *log_t;
log_t os_log_create(const char *subsystem, const char *category) __attribute__((ns_returns_retained));
_Bool os_log_type_enabled(log_t log, uint8_t type);
void _os_log_impl(void *image, log_t log, uint8_t type, const char *format, uint8_t *values, uint32_t size);
void _os_log_error_impl(void *image, log_t log, uint8_t type, const char *format, uint8_t *values, uint32_t size);
extern struct log_s _os_log_default, _os_log_disabled;
#define DEFAULT ((__bridge log_t)(void *)&_os_log_default)
#define DISABLED ((__bridge log_t)(void *)&_os_log_disabled)
enum { INFO = 1, DEBUG = 2, ERROR = 0x10, FAULT = 0x11 };

#define CHECK(condition)                                                                           \
    if (!(condition)) return __LINE__ & 0x7f
#define LOG(function, log, type, format, ...)                                                      \
    ({                                                                                             \
        _Alignas(16) uint8_t values[__builtin_os_log_format_buffer_size(format, ##__VA_ARGS__)];   \
        __builtin_os_log_format(values, format, ##__VA_ARGS__);                                    \
        function(NULL, log, type, format, values, sizeof values);                                  \
    })

int main(int count, char **arguments) {
    @autoreleasepool {
        log_t log = os_log_create("com.example", "first");
        CHECK([log isKindOfClass:objc_lookUpClass("OS_os_log")] && !strcmp(class_getName(object_getClass(DEFAULT)), "OS_os_log"));
        CHECK(!os_log_type_enabled(nil, ERROR) && !os_log_type_enabled(DISABLED, FAULT));
        if (count > 1) {
            CHECK(!os_log_type_enabled(log, 0) && !os_log_type_enabled(log, INFO) && !os_log_type_enabled(DEFAULT, FAULT));
            LOG(_os_log_impl, log, 0, "hidden");
            return 42;
        }
        CHECK(os_log_type_enabled(log, 0) && os_log_type_enabled(log, INFO) && !os_log_type_enabled(log, DEBUG) && os_log_type_enabled(DEFAULT, ERROR));
        LOG(_os_log_impl, log, DEBUG, "hidden");
        LOG(_os_log_impl, DISABLED, ERROR, "hidden");
        LOG(_os_log_impl, log, 0, "plain 100%%");
        LOG(_os_log_impl, log, 0, "%d %5d|%-5d|%05d %+i %.3d %hhd %hd %ld %lld", -1, 42, 42, 42, 7, 5, (signed char)-3, (short)-300, -(1L << 40), 1LL << 62);
        LOG(_os_log_impl, log, INFO, "%u %x %#X %o %hhx %lx %zu", ~0u, ~0u, 0xabc, 8, (unsigned char)255, ~0ul, (size_t)9);
        LOG(_os_log_impl, log, 0, "%*d|%.*f|%8.3f|%g|%e", 6, 12, 2, 3.14159, 2.5, 0.5, 1500.0);
        LOG(_os_log_impl, log, 0, "%{public}s|%{private}10s|%.3s|%.*s|%s", "one", "two", "three", 2, "four", (const char *)NULL);
        LOG(_os_log_impl, log, 0, "%{public}@ %@ %@ %{private, mask.hash}@", @[ @1 ], @"né", (id)nil, @"masked");
        LOG(_os_log_impl, log, 0, "%c %C %S %p %.4P", 'x', 0xe9, L"wide \u00e9", (void *)0x1234, "\x01\x02\xfe\xff");
        errno = 2;
        LOG(_os_log_error_impl, DEFAULT, ERROR, "%{public}s: %m", "open");
        CHECK(errno == 2);
        // Values that are cut off, or that do not fit the text.
        uint8_t values[] = {0, 2, 0, 4, 5, 0, 0, 0, 0, 200, 1};
        _os_log_impl(NULL, log, 0, "%d %d %d", values, sizeof values);
        _os_log_impl(NULL, log, 0, "%d", values, 0);
        _os_log_impl(NULL, log, 0, "% %", values, sizeof values);
        return 42;
    }
}
