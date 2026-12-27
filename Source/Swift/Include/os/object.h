#pragma once
#include <objc/objc.h>
#define OS_OBJECT_DECL_CLASS(name) typedef struct name##_s *name##_t
OBJC_EXPORT void os_release(void *object);
OBJC_EXPORT void *os_retain(void *object);
