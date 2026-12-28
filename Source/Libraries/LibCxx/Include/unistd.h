#pragma once
#include <_types.h>
#define F_OK 0
#define X_OK 1
#define W_OK 2
#define R_OK 4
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
int access(const char *path, int mode), rmdir(const char *path), getpagesize(void), usleep(unsigned microseconds);
int fchown(int fd, uid_t user, gid_t group);
off_t lseek(int fd, off_t offset, int from);
ssize_t pread(int fd, void *data, size_t size, off_t offset), pwrite(int fd, const void *data, size_t size, off_t offset);
pid_t getpid(void);
uid_t geteuid(void);
__END_DECLS
