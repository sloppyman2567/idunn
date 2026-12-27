#pragma once
#include <fcntl.h>
__BEGIN_DECLS
// Only called for files that iOS protects. Idunn does not have that.
__attribute__((weak_import)) int open_dprotected_np(const char *path, int flags, int protection, int options, ...);
__END_DECLS
