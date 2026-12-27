#pragma once
#include <_types.h>
#include <stdint.h>
typedef struct os_unfair_lock_s { uint32_t _os_unfair_lock_opaque; } os_unfair_lock, *os_unfair_lock_t;
#define OS_UNFAIR_LOCK_INIT (os_unfair_lock{0})
__BEGIN_DECLS
void os_unfair_lock_lock(os_unfair_lock_t lock), os_unfair_lock_unlock(os_unfair_lock_t lock);
bool os_unfair_lock_trylock(os_unfair_lock_t lock);
__END_DECLS
