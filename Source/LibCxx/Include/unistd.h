#pragma once
#include <_types.h>
#define _SC_NPROCESSORS_ONLN 58
#define _SC_PAGESIZE 29
#define _PC_PATH_MAX 5
__BEGIN_DECLS
int isatty(int fd), close(int fd), fsync(int fd), ftruncate(int fd, off_t size), truncate(const char *path, off_t size);
ssize_t read(int fd, void *data, size_t size), write(int fd, const void *data, size_t size);
int link(const char *from, const char *to), symlink(const char *to, const char *path), unlink(const char *path);
int linkat(int from_folder, const char *from, int to_folder, const char *to, int flags);
int unlinkat(int folder, const char *path, int flags), chdir(const char *path);
ssize_t readlink(const char *path, char *text, size_t size);
char *getcwd(char *path, size_t size);
long sysconf(int name), pathconf(const char *path, int name);
__END_DECLS
