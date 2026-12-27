#pragma once
#include_next <pthread.h>
__BEGIN_DECLS
int pthread_main_np(void);
size_t pthread_get_stacksize_np(pthread_t thread);
void *pthread_get_stackaddr_np(pthread_t thread);
__END_DECLS
