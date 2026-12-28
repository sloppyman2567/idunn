#pragma once
#include <objc/objc.h>
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef struct objc_property *objc_property_t;
struct objc_class { Class isa; Class superclass; void *cache[2]; uintptr_t data; };
#ifdef __OBJC__
@class Protocol;
#else
typedef struct objc_object Protocol;
#endif
enum __attribute__((enum_extensibility(open))) objc_AssociationPolicy : uintptr_t {
    OBJC_ASSOCIATION_ASSIGN __attribute__((swift_name("OBJC_ASSOCIATION_ASSIGN"))) = 0,
    OBJC_ASSOCIATION_RETAIN_NONATOMIC __attribute__((swift_name("OBJC_ASSOCIATION_RETAIN_NONATOMIC"))) = 1,
    OBJC_ASSOCIATION_COPY_NONATOMIC __attribute__((swift_name("OBJC_ASSOCIATION_COPY_NONATOMIC"))) = 3,
    OBJC_ASSOCIATION_RETAIN __attribute__((swift_name("OBJC_ASSOCIATION_RETAIN"))) = 01401,
    OBJC_ASSOCIATION_COPY __attribute__((swift_name("OBJC_ASSOCIATION_COPY"))) = 01403
};
typedef enum objc_AssociationPolicy objc_AssociationPolicy;
struct objc_method_description { SEL name; char *types; };
typedef BOOL (*objc_hook_getImageName)(Class cls, const char **name);
typedef BOOL (*objc_hook_getClass)(const char *name, Class *cls);
OBJC_EXPORT Class object_getClass(id object), object_setClass(id object, Class cls);
OBJC_EXPORT BOOL object_isClass(id object);
OBJC_EXPORT id object_dispose(id object);
OBJC_EXPORT Class objc_getClass(const char *name), objc_lookUpClass(const char *name), objc_getMetaClass(const char *name), objc_getRequiredClass(const char *name);
OBJC_EXPORT const char *class_getName(Class cls), *class_getImageName(Class cls);
OBJC_EXPORT BOOL class_isMetaClass(Class cls), class_respondsToSelector(Class cls, SEL selector), class_conformsToProtocol(Class cls, Protocol *protocol);
OBJC_EXPORT Class class_getSuperclass(Class cls), class_setSuperclass(Class cls, Class superclass);
OBJC_EXPORT size_t class_getInstanceSize(Class cls);
OBJC_EXPORT id class_createInstance(Class cls, size_t extra);
OBJC_EXPORT Method class_getInstanceMethod(Class cls, SEL name), class_getClassMethod(Class cls, SEL name);
OBJC_EXPORT IMP class_getMethodImplementation(Class cls, SEL name), class_replaceMethod(Class cls, SEL name, IMP code, const char *types);
OBJC_EXPORT BOOL class_addMethod(Class cls, SEL name, IMP code, const char *types), class_addProtocol(Class cls, Protocol *protocol);
OBJC_EXPORT Ivar *class_copyIvarList(Class cls, unsigned *count);
OBJC_EXPORT ptrdiff_t ivar_getOffset(Ivar ivar);
OBJC_EXPORT IMP method_getImplementation(Method method), method_setImplementation(Method method, IMP code);
OBJC_EXPORT const char *method_getTypeEncoding(Method method);
OBJC_EXPORT void method_exchangeImplementations(Method first, Method second);
OBJC_EXPORT Protocol *objc_getProtocol(const char *name), *objc_allocateProtocol(const char *name);
OBJC_EXPORT const char *protocol_getName(Protocol *protocol);
OBJC_EXPORT BOOL protocol_conformsToProtocol(Protocol *protocol, Protocol *other);
OBJC_EXPORT void protocol_addProtocol(Protocol *protocol, Protocol *other), protocol_addMethodDescription(Protocol *protocol, SEL name, const char *types, BOOL required, BOOL instance), objc_registerProtocol(Protocol *protocol);
OBJC_EXPORT void objc_registerClassPair(Class cls);
OBJC_EXPORT Class objc_allocateClassPair(Class superclass, const char *name, size_t extra);
OBJC_EXPORT void objc_setHook_getImageName(objc_hook_getImageName hook, objc_hook_getImageName *old);
OBJC_EXPORT void objc_setHook_getClass(objc_hook_getClass hook, objc_hook_getClass *old);
OBJC_EXPORT id objc_getAssociatedObject(id object, const void *key);
OBJC_EXPORT void objc_setAssociatedObject(id object, const void *key, id value, objc_AssociationPolicy policy);
#define OBJC_GETCLASSHOOK_DEFINED 1
#define OBJC_MAX_CLASS_SIZE (32 * sizeof(void *))
OBJC_EXPORT id objc_initWeak(id *place, id object), objc_storeWeak(id *place, id object), objc_loadWeak(id *place);
OBJC_EXPORT void *objc_destructInstance(id object);
OBJC_EXPORT id objc_constructInstance(Class cls, void *bytes);
typedef const char *(*objc_hook_lazyClassNamer)(Class cls);
OBJC_EXPORT void objc_setHook_lazyClassNamer(objc_hook_lazyClassNamer hook, objc_hook_lazyClassNamer *old);
OBJC_EXPORT Class _objc_realizeClassFromSwift(Class cls, void *previously);
