// The objects of Grand Central Dispatch and os_log as Objective-C objects. They are made in
// libSystem, which works without this library and counts their users itself.
#include "Runtime.h"

void dispatch_retain(void *object), dispatch_release(void *object);
BOOL idunn_dispatch_try_retain(void *object);
void idunn_use_dispatch_objects(const void *functions);
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);

// NSObject.m has the whole one.
@interface NSObject {
    Class isa;
}
@end
EXPORT @interface OS_object : NSObject
@end
@implementation OS_object
- (id)retain {
    dispatch_retain((void *)self);
    return self;
}
- (oneway void)release {
    dispatch_release((void *)self);
}
- (unsigned long)retainCount {
    return ((const uint32_t *)(const void *)self)[2];
}
- (BOOL)retainWeakReference {
    return idunn_dispatch_try_retain((void *)self);
}
- (BOOL)allowsWeakReference {
    return ((const uint32_t *)(const void *)self)[2] != 0;
}
@end

#define CLASSES(X)                                                                                 \
    X(dispatch_semaphore) X(dispatch_group) X(dispatch_queue) X(dispatch_queue_attr)               \
    X(dispatch_source) X(dispatch_data) X(os_log)
#define X(name) extern struct objc_class name##_class __asm__("_OBJC_CLASS_$_OS_" #name);
CLASSES(X)
#undef X

extern struct objc_class root_class __asm__("_OBJC_CLASS_$_OS_object");

static void destruct(void *object) { objc_destructInstance((id)object); }
static const char *describe(void *object) {
    id text = SENDER(id)((id)object, sel_registerName("description"));
    return text ? SENDER(const char *)(text, sel_registerName("UTF8String")) : NULL;
}

void start_dispatch(void) {
    static struct objc_class metas[7];
    static const struct {
        Class class;
        const char *name;
    } classes[] = {
#define X(name) {&name##_class, "OS_" #name},
        CLASSES(X)
#undef X
    };
    Class super = ready(&root_class);
    lock_runtime();
    for (size_t i = 0; i < sizeof classes / sizeof *classes; i++) {
        make_class(classes[i].class, &metas[i], super, classes[i].name);
        *names_add(&class_names, classes[i].name) = classes[i].class;
        add_ready_class(classes[i].class);
        add_ready_class(&metas[i]);
    }
    unlock_runtime();
    static const struct {
        void (*destruct)(void *);
        void *(*push_pool)(void);
        void (*pop_pool)(void *);
        const char *(*describe)(void *);
    } functions = {destruct, objc_autoreleasePoolPush, objc_autoreleasePoolPop, describe};
    idunn_use_dispatch_objects(&functions);
}
