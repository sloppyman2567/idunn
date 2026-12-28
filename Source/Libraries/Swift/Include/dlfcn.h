#pragma once
#include <_types.h>
#define RTLD_LAZY 1
#define RTLD_NOW 2
#define RTLD_LOCAL 4
#define RTLD_GLOBAL 8
#define RTLD_NOLOAD 0x10
#define RTLD_NEXT ((void *)-1)
#define RTLD_DEFAULT ((void *)-2)
#define RTLD_SELF ((void *)-3)
#define RTLD_MAIN_ONLY ((void *)-5)
typedef struct dl_info { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
__BEGIN_DECLS
void *dlopen(const char *path, int mode), *dlsym(void *library, const char *name);
int dladdr(const void *address, Dl_info *info), dlclose(void *library);
char *dlerror(void);
__END_DECLS
