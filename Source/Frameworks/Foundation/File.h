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
    long long size, blocks; // the blocks have 512 bytes each
    int block_size;
    unsigned flags;
    char rest[24];
};
_Static_assert(sizeof(struct status) == 144, "struct stat");
int stat(const char *path, struct status *status);
int lstat(const char *path, struct status *status);
enum { ACCESSED = 0, MODIFIED = 2, CHANGED = 4, CREATED = 6 }; // in `times`, each with nanoseconds
enum {
    KIND_MASK = 0170000,
    KIND_PIPE = 0010000,
    KIND_CHARACTERS = 0020000,
    KIND_DIRECTORY = 0040000,
    KIND_BLOCKS = 0060000,
    KIND_FILE = 0100000,
    KIND_LINK = 0120000,
    KIND_SOCKET = 0140000
};
static inline NSDate *idunn_file_date(const struct status *status, int which) {
    return [NSDate dateWithTimeIntervalSince1970:(double)status->times[which] + (double)status->times[which + 1] * 1e-9];
}
// macOS's struct statfs with 64-bit inode numbers.
struct volume {
    unsigned block_size;
    int best_size;
    unsigned long long blocks, free, available, files, free_files;
    int number[2];
    char rest[2112];
};
_Static_assert(sizeof(struct volume) == 2168, "struct statfs");
int statfs(const char *path, struct volume *volume);
static inline BOOL is_directory(const struct status *status) {
    return (status->mode & KIND_MASK) == KIND_DIRECTORY;
}
NSString *idunn_current_folder(void);
NSDictionary *idunn_attributes(const struct status *status);
// The names in a folder without "." and "..", or nil and errno.
NSArray *idunn_names_in(NSString *path);
// Data.m. Read at most `limit` bytes; nil and errno for an error.
NSData *idunn_read(int fd, NSUInteger limit);
BOOL idunn_write(int fd, const void *bytes, NSUInteger size);
int open(const char *path, int flags, ...);
int close(int fd);
