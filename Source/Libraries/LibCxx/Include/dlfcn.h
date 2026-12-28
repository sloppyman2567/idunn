#pragma once
#include <_types.h>
#define RTLD_NOLOAD 0x10
__BEGIN_DECLS
void *dlopen(const char *path, int mode), *dlsym(void *library, const char *name);
__END_DECLS
