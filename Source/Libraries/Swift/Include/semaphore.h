#pragma once
#include <_types.h>
typedef int sem_t;
#define SEM_FAILED ((sem_t *)-1)
__BEGIN_DECLS
// Idunn has no named semaphores yet.
__attribute__((weak_import)) sem_t *sem_open(const char *name, int flags, ...);
__END_DECLS
