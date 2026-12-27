// Parts of paths, and the program's name.
#include "LibSystem.h"

#define PATH_SIZE 1024

static char *copy_part(char *to, const char *from, size_t size) {
    if (size >= PATH_SIZE) {
        errno = ENAMETOOLONG;
        return NULL;
    }
    memcpy(to, from, size);
    to[size] = 0;
    return to;
}

static size_t without_slashes(const char *path, size_t size) {
    while (size > 1 && path[size - 1] == '/') size--;
    return size;
}

// Like macOS's, these leave the path alone and return a buffer of their own.
EXPORT char *dirname_r(const char *path, char *buffer) {
    if (!path || !*path) return copy_part(buffer, ".", 1);
    size_t size = without_slashes(path, strlen(path));
    while (size && path[size - 1] != '/') size--;
    if (!size) return copy_part(buffer, ".", 1);
    return copy_part(buffer, path, without_slashes(path, size));
}
EXPORT char *basename_r(const char *path, char *buffer) {
    if (!path || !*path) return copy_part(buffer, ".", 1);
    size_t size = without_slashes(path, strlen(path));
    if (size == 1 && *path == '/') return copy_part(buffer, "/", 1);
    size_t start = size;
    while (start && path[start - 1] != '/') start--;
    return copy_part(buffer, path + start, size - start);
}
EXPORT char *dirname(char *path) {
    static char buffer[PATH_SIZE];
    return dirname_r(path, buffer);
}
EXPORT char *basename(char *path) {
    static char buffer[PATH_SIZE];
    return basename_r(path, buffer);
}

EXPORT const char *__progname = "";
EXPORT const char *getprogname(void) { return __progname; }
EXPORT void setprogname(const char *name) {
    const char *slash = strrchr(name, '/');
    __progname = slash ? slash + 1 : name;
}
