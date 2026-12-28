#pragma once
#include <_types.h>
typedef struct _malloc_zone_t malloc_zone_t;
__BEGIN_DECLS
size_t malloc_size(const void *pointer), malloc_good_size(size_t size);
malloc_zone_t *malloc_default_zone(void), *malloc_zone_from_ptr(const void *pointer);
__END_DECLS
