// What NSURL and NSFileManager share.
#pragma once

#include "Foundation.h"

// macOS's struct stat with 64-bit inode numbers.
struct status {
    int device;
    unsigned short mode, links;
    unsigned long long number;
    unsigned user, group;
    int special;
    long times[8];
    long long size;
    char rest[40];
};
_Static_assert(sizeof(struct status) == 144, "struct stat");
int stat(const char *path, struct status *status);
int lstat(const char *path, struct status *status);
enum { KIND_MASK = 0170000, KIND_DIRECTORY = 0040000, KIND_FILE = 0100000, KIND_LINK = 0120000 };
static inline BOOL is_directory(const struct status *status) {
    return (status->mode & KIND_MASK) == KIND_DIRECTORY;
}
NSString *idunn_current_folder(void);
