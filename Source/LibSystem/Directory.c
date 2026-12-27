// Reading directories.
#include "LibSystem.h"

// The kernel writes records in this layout too, but shorter ones.
struct dirent {
    uint64_t d_ino;
    uint64_t d_seekoff;
    uint16_t d_reclen;
    uint16_t d_namlen;
    uint8_t d_type;
    char d_name[1024];
};

typedef struct {
    int fd;
    long next, end; // unread part of `records`
    char records[8192] __attribute__((aligned(8)));
} DIR;

EXPORT DIR *fdopendir(int fd) {
    DIR *directory = malloc(sizeof *directory);
    if (!directory) return NULL;
    directory->fd = fd;
    directory->next = directory->end = 0;
    // Read now, so that a file that is no directory fails here.
    directory->end = getdirentries64(fd, directory->records, sizeof directory->records);
    if (directory->end < 0) {
        if (errno == EINVAL) errno = ENOTDIR;
        free(directory);
        return NULL;
    }
    return directory;
}

EXPORT DIR *opendir(const char *path) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    DIR *directory = fdopendir(fd);
    if (!directory) {
        int saved = errno;
        close(fd);
        errno = saved;
    }
    return directory;
}

EXPORT struct dirent *readdir(DIR *directory) {
    if (directory->next >= directory->end) {
        directory->next = 0;
        directory->end =
            getdirentries64(directory->fd, directory->records, sizeof directory->records);
        if (directory->end <= 0) {
            directory->end = 0;
            return NULL;
        }
    }
    struct dirent *entry = (struct dirent *)(directory->records + directory->next);
    directory->next += entry->d_reclen;
    return entry;
}

// Copies the entry. At the end of the folder *result is NULL.
EXPORT int readdir_r(DIR *directory, struct dirent *entry, struct dirent **result) {
    int saved = errno;
    errno = 0;
    struct dirent *next = readdir(directory);
    int error = errno;
    errno = saved;
    *result = NULL;
    if (!next) return error;
    memcpy(entry, next, offsetof(struct dirent, d_name) + next->d_namlen + 1);
    *result = entry;
    return 0;
}

EXPORT void rewinddir(DIR *directory) {
    lseek(directory->fd, 0, SEEK_SET);
    directory->next = directory->end = 0;
}

EXPORT int dirfd(DIR *directory) { return directory->fd; }

EXPORT int closedir(DIR *directory) {
    int result = close(directory->fd);
    free(directory);
    return result;
}
