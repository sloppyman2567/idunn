// xnu sys/mount.h, with 64-bit inode numbers.
#pragma once
#include <_types.h>
struct statfs {
    unsigned f_bsize;
    int f_iosize;
    unsigned long long f_blocks, f_bfree, f_bavail, f_files, f_ffree;
    int f_fsid[2];
    uid_t f_owner;
    unsigned f_type, f_flags, f_fssubtype;
    char f_fstypename[16], f_mntonname[1024], f_mntfromname[1024];
    unsigned f_flags_ext, f_reserved[7];
};
int statfs(const char *path, struct statfs *result), fstatfs(int fd, struct statfs *result);
