// Parts of paths, the current folder, temporary files, and the program's name.
#include "LibSystem.h"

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

// Without a buffer, the result comes from malloc and has at least `size` bytes.
EXPORT char *getcwd(char *buffer, size_t size) {
    if (buffer && !size) {
        errno = EINVAL;
        return NULL;
    }
    char path[PATH_SIZE];
    int fd = open(".", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    int result = fcntl(fd, F_GETPATH, path), error = errno;
    close(fd);
    errno = error;
    // A folder that is gone still has a name, but nothing is there.
    if (result == -1 || access(path, 0)) return NULL;
    size_t needed = strlen(path) + 1;
    if (!buffer) {
        buffer = malloc(needed > size ? needed : size);
        if (!buffer) return NULL;
    } else if (needed > size) {
        errno = ERANGE;
        return NULL;
    }
    return memcpy(buffer, path, needed);
}

// Follow every link in a path. Without a buffer, the result comes from malloc.
EXPORT char *realpath(const char *restrict path, char *restrict result) {
    enum { MOST_LINKS = 32 };
    char done[PATH_SIZE] = "", rest[PATH_SIZE], link[PATH_SIZE];
    size_t size = 0; // of `done`, which has no slash at the end
    int links = 0;
    if (!path) {
        errno = EINVAL;
        return NULL;
    }
    if (!*path) {
        errno = ENOENT;
        return NULL;
    }
    if (!copy_part(rest, path, strlen(path))) return NULL;
    if (*path != '/') {
        if (!getcwd(done, sizeof done)) return NULL;
        size = strlen(done);
        if (size == 1) size = 0;
    }
    for (char *at = rest; *at;) {
        size_t part = 0;
        while (at[part] && at[part] != '/') part++;
        char *next = at + part;
        int is_folder = *next == '/';
        while (*next == '/') next++;
        if (part == 2 && at[0] == '.' && at[1] == '.') {
            while (size && done[--size] != '/') {}
        } else if (part && !(part == 1 && at[0] == '.')) {
            if (size + part + 1 >= PATH_SIZE) {
                errno = ENAMETOOLONG;
                return NULL;
            }
            size_t before = size;
            done[size++] = '/';
            memcpy(done + size, at, part);
            size += part;
            done[size] = 0;
            ssize_t length = readlink(done, link, sizeof link - 1);
            if (length < 0 && errno != EINVAL) return NULL; // EINVAL: not a link
            if (length < 0 && is_folder) {
                // Something has to be below it, or at least could be.
                if (size + 2 >= PATH_SIZE) {
                    errno = ENAMETOOLONG;
                    return NULL;
                }
                memcpy(done + size, "/.", 3);
                if (access(done, 0)) return NULL;
            }
            if (length >= 0) {
                size_t left = strlen(next);
                if (++links > MOST_LINKS || (size_t)length + left + 2 > PATH_SIZE) {
                    errno = links > MOST_LINKS ? ELOOP : ENAMETOOLONG;
                    return NULL;
                }
                // Go on with the link's text and then what is left.
                link[length] = 0;
                if (is_folder) link[length++] = '/';
                memmove(rest + length, next, left + 1);
                memcpy(rest, link, (size_t)length);
                size = *rest == '/' ? 0 : before;
                at = rest;
                continue;
            }
        }
        at = next;
    }
    if (!size) done[size++] = '/';
    done[size] = 0;
    return result ? memcpy(result, done, size + 1) : strdup(done);
}
EXPORT char *realpath_extension(const char *restrict path, char *restrict result)
    __asm__("_realpath$DARWIN_EXTSN");
char *realpath_extension(const char *restrict path, char *restrict result) {
    return realpath(path, result);
}

// Replace the X's before the last `suffix` characters so that the name is new,
// and create it: a folder if `flags` is -1, or else a file. Returns -1, 0 for a
// folder, or a descriptor.
int make_temporary(char *path, size_t suffix, int flags) {
    static const char letters[] = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    size_t size = strlen(path), start;
    if (suffix > size) {
        errno = EINVAL;
        return -1;
    }
    for (start = size - suffix; start && path[start - 1] == 'X';) start--;
    for (int tries = 0; tries < 1000; tries++) {
        for (size_t i = start; i < size - suffix; i++) path[i] = letters[arc4random_uniform(62)];
        int result = flags == -1 ? mkdir(path, 0700) : open(path, O_RDWR | O_CREAT | O_EXCL | flags, 0600);
        if (result >= 0 || errno != EEXIST || start == size - suffix) return result;
    }
    return -1;
}
EXPORT int mkstemp(char *path) { return make_temporary(path, 0, 0); }
EXPORT int mkostemp(char *path, int flags) { return make_temporary(path, 0, flags); }
EXPORT int mkstemps(char *path, int suffix) { return make_temporary(path, (size_t)suffix, 0); }
EXPORT int mkostemps(char *path, int suffix, int flags) {
    return make_temporary(path, (size_t)suffix, flags);
}
EXPORT char *mkdtemp(char *path) { return make_temporary(path, 0, -1) < 0 ? NULL : path; }

EXPORT const char *__progname = "";
EXPORT const char *getprogname(void) { return __progname; }
EXPORT void setprogname(const char *name) {
    const char *slash = strrchr(name, '/');
    __progname = slash ? slash + 1 : name;
}
