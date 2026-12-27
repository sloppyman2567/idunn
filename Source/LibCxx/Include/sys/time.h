#pragma once
#include <_types.h>
__BEGIN_DECLS
int gettimeofday(struct timeval *time, void *zone), utimes(const char *path, const struct timeval times[2]);
__END_DECLS
