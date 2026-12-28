#pragma once
#include <_types.h>
#define DT_UNKNOWN 0
#define DT_FIFO 1
#define DT_CHR 2
#define DT_DIR 4
#define DT_BLK 6
#define DT_REG 8
#define DT_LNK 10
#define DT_SOCK 12
typedef struct {
    int __dd_fd;
} DIR; // without a name of its own
struct dirent {
    ino_t d_ino;
    uint64_t d_seekoff;
    uint16_t d_reclen, d_namlen;
    uint8_t d_type;
    char d_name[1024];
};
__BEGIN_DECLS
DIR *opendir(const char *path), *fdopendir(int fd);
struct dirent *readdir(DIR *folder);
int closedir(DIR *folder);
__END_DECLS
