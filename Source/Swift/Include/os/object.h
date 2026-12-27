#pragma once
#include <objc/objc.h>
#ifdef __OBJC__
#include <objc/NSObject.h>
__attribute__((weak_import)) OBJC_EXPORT @interface OS_object : NSObject
@end
#endif
#define OS_OBJECT_DECL_CLASS(name) typedef struct name##_s *name##_t
OBJC_EXPORT void os_release(void *object);
OBJC_EXPORT void *os_retain(void *object);
