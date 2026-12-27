// Messages for errno values, indexed by value (sys/errno.h), and the functions
// of <err.h> that print them.
#include "LibSystem.h"

static const char *const messages[] = {
    "Undefined error: 0",
    "Operation not permitted", // 1
    "No such file or directory", // 2
    "No such process", // 3
    "Interrupted system call", // 4
    "Input/output error", // 5
    "Device not configured", // 6
    "Argument list too long", // 7
    "Exec format error", // 8
    "Bad file descriptor", // 9
    "No child processes", // 10
    "Resource deadlock avoided", // 11
    "Cannot allocate memory", // 12
    "Permission denied", // 13
    "Bad address", // 14
    "Block device required", // 15
    "Resource busy", // 16
    "File exists", // 17
    "Cross-device link", // 18
    "Operation not supported by device", // 19
    "Not a directory", // 20
    "Is a directory", // 21
    "Invalid argument", // 22
    "Too many open files in system", // 23
    "Too many open files", // 24
    "Inappropriate ioctl for device", // 25
    "Text file busy", // 26
    "File too large", // 27
    "No space left on device", // 28
    "Illegal seek", // 29
    "Read-only file system", // 30
    "Too many links", // 31
    "Broken pipe", // 32
    "Numerical argument out of domain", // 33
    "Result too large", // 34
    "Resource temporarily unavailable", // 35
    "Operation now in progress", // 36
    "Operation already in progress", // 37
    "Socket operation on non-socket", // 38
    "Destination address required", // 39
    "Message too long", // 40
    "Protocol wrong type for socket", // 41
    "Protocol not available", // 42
    "Protocol not supported", // 43
    "Socket type not supported", // 44
    "Operation not supported", // 45
    "Protocol family not supported", // 46
    "Address family not supported by protocol family", // 47
    "Address already in use", // 48
    "Can't assign requested address", // 49
    "Network is down", // 50
    "Network is unreachable", // 51
    "Network dropped connection on reset", // 52
    "Software caused connection abort", // 53
    "Connection reset by peer", // 54
    "No buffer space available", // 55
    "Socket is already connected", // 56
    "Socket is not connected", // 57
    "Can't send after socket shutdown", // 58
    "Too many references: can't splice", // 59
    "Operation timed out", // 60
    "Connection refused", // 61
    "Too many levels of symbolic links", // 62
    "File name too long", // 63
    "Host is down", // 64
    "No route to host", // 65
    "Directory not empty", // 66
    "Too many processes", // 67
    "Too many users", // 68
    "Disc quota exceeded", // 69
    "Stale NFS file handle", // 70
    "Too many levels of remote in path", // 71
    "RPC struct is bad", // 72
    "RPC version wrong", // 73
    "RPC prog. not avail", // 74
    "Program version wrong", // 75
    "Bad procedure for program", // 76
    "No locks available", // 77
    "Function not implemented", // 78
    "Inappropriate file type or format", // 79
    "Authentication error", // 80
    "Need authenticator", // 81
    "Device power is off", // 82
    "Device error, e.g. paper out", // 83
    "Value too large to be stored in data type", // 84
    "Bad executable", // 85
    "Bad CPU type in executable", // 86
    "Shared library version mismatch", // 87
    "Malformed Macho file", // 88
    "Operation canceled", // 89
    "Identifier removed", // 90
    "No message of desired type", // 91
    "Illegal byte sequence", // 92
    "Attribute not found", // 93
    "Bad message", // 94
    "EMULTIHOP (Reserved)", // 95
    "No message available on STREAM", // 96
    "ENOLINK (Reserved)", // 97
    "No STREAM resources", // 98
    "Not a STREAM", // 99
    "Protocol error", // 100
    "STREAM ioctl timeout", // 101
    "Operation not supported on socket", // 102
    "No such policy registered", // 103
    "State not recoverable", // 104
    "Previous owner died", // 105
    "Interface output queue is full", // 106
    "Capabilities insufficient", // 107
};

#define MESSAGE_COUNT (int)(sizeof messages / sizeof messages[0])

int snprintf(char *restrict text, size_t size, const char *restrict pattern, ...);

EXPORT int strerror_r(int error, char *text, size_t size) {
    int known = error >= 0 && error < MESSAGE_COUNT;
    int length = known ? snprintf(text, size, "%s", messages[error])
                       : snprintf(text, size, "Unknown error: %d", error);
    if ((size_t)length >= size) return ERANGE;
    return known ? 0 : EINVAL;
}

EXPORT char *strerror(int error) {
    static char text[64];
    strerror_r(error, text, sizeof text);
    return text;
}

// ---- <err.h> ----

static void complain(int has_error, int error, const char *pattern, va_list arguments) {
    fprintf(__stderrp, "%s: ", getprogname());
    if (pattern) vfprintf(__stderrp, pattern, arguments);
    if (has_error) fprintf(__stderrp, "%s%s", pattern ? ": " : "", strerror(error));
    fprintf(__stderrp, "\n");
}
EXPORT void vwarn(const char *pattern, va_list arguments) { complain(1, errno, pattern, arguments); }
EXPORT void vwarnc(int error, const char *pattern, va_list arguments) {
    complain(1, error, pattern, arguments);
}
EXPORT void vwarnx(const char *pattern, va_list arguments) { complain(0, 0, pattern, arguments); }
EXPORT NORETURN void verr(int status, const char *pattern, va_list arguments) {
    complain(1, errno, pattern, arguments);
    exit(status);
}
EXPORT NORETURN void verrc(int status, int error, const char *pattern, va_list arguments) {
    complain(1, error, pattern, arguments);
    exit(status);
}
EXPORT NORETURN void verrx(int status, const char *pattern, va_list arguments) {
    complain(0, 0, pattern, arguments);
    exit(status);
}
#define PASS_ON(call)                                                                              \
    {                                                                                              \
        va_list arguments;                                                                         \
        va_start(arguments, pattern);                                                              \
        call;                                                                                      \
        va_end(arguments);                                                                         \
    }
EXPORT void warn(const char *pattern, ...) PASS_ON(vwarn(pattern, arguments))
EXPORT void warnc(int error, const char *pattern, ...) PASS_ON(vwarnc(error, pattern, arguments))
EXPORT void warnx(const char *pattern, ...) PASS_ON(vwarnx(pattern, arguments))
EXPORT NORETURN void err(int status, const char *pattern, ...) PASS_ON(verr(status, pattern, arguments))
EXPORT NORETURN void errc(int status, int error, const char *pattern, ...)
    PASS_ON(verrc(status, error, pattern, arguments))
EXPORT NORETURN void errx(int status, const char *pattern, ...) PASS_ON(verrx(status, pattern, arguments))
