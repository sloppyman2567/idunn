#pragma once
#include <objc/runtime.h>
#include <malloc/malloc.h>
struct _objc_cache;
OBJC_EXPORT struct _objc_cache _objc_empty_cache;
OBJC_EXPORT Class objc_readClassPair(Class cls, const struct objc_image_info *info);
OBJC_EXPORT id objc_retain(id object), objc_autorelease(id object), objc_retainAutoreleasedReturnValue(id object), _objc_rootAutorelease(id object);
OBJC_EXPORT void objc_release(id object);
OBJC_EXPORT id objc_loadWeakRetained(id *place);
OBJC_EXPORT void objc_destroyWeak(id *place), objc_copyWeak(id *to, id *from), objc_moveWeak(id *to, id *from);
OBJC_EXPORT id objc_allocWithZone(Class cls);
OBJC_EXPORT void objc_addLoadImageFunc(void (*function)(const struct mach_header *header));
