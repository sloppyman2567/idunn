#pragma once
#include <_types.h>
#include <stdint.h>
typedef intptr_t dispatch_once_t;
typedef void (*dispatch_function_t)(void *);
__BEGIN_DECLS
void dispatch_once_f(dispatch_once_t *once, void *context, dispatch_function_t function);
void dispatch_once(dispatch_once_t *once, void (^block)(void));
__END_DECLS
