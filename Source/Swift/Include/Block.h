#pragma once
#include <_types.h>
__BEGIN_DECLS
void *_Block_copy(const void *block);
void _Block_release(const void *block);
__END_DECLS
#define Block_copy(...) ((__typeof__(__VA_ARGS__))_Block_copy((const void *)(__VA_ARGS__)))
#define Block_release(...) _Block_release((const void *)(__VA_ARGS__))
