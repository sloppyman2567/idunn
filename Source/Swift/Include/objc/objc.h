#pragma once
#include <stdbool.h>
#include <_types.h>
#include <stdint.h>
#ifdef __cplusplus
#define OBJC_EXTERN_C extern "C"
#else
#define OBJC_EXTERN_C extern
#endif
#define OBJC_EXPORT OBJC_EXTERN_C
#define OBJC_ROOT_CLASS __attribute__((objc_root_class))
#define OBJC_AVAILABLE(...)
typedef struct objc_class *Class;
struct objc_object { Class isa; };
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef void (*IMP)(void);
typedef bool BOOL;
#define YES true
#define NO false
#ifdef __cplusplus
#define Nil nullptr
#define nil nullptr
#else
#define Nil ((void *)0)
#define nil ((void *)0)
#endif
OBJC_EXPORT const char *sel_getName(SEL selector);
OBJC_EXPORT SEL sel_registerName(const char *name);
OBJC_EXPORT const char *object_getClassName(id object);
#define __OSX_AVAILABLE_STARTING(...)
#define __OSX_AVAILABLE(...)
#define __IOS_AVAILABLE(...)
#define __TVOS_AVAILABLE(...)
#define __WATCHOS_AVAILABLE(...)
