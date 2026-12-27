#pragma once
#include <objc/runtime.h>
struct objc_super { id receiver; Class super_class; };
OBJC_EXPORT void objc_msgSend(void), objc_msgSendSuper(void);
