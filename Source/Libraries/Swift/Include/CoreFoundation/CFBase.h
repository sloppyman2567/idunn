#pragma once
#include <TargetConditionals.h>
#include <assert.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include <objc/objc.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define CF_EXPORT OBJC_EXPORT
#define CF_INLINE static inline
#define CF_BRIDGED(type) __attribute__((objc_bridge(type)))
#ifdef __cplusplus
#define CF_EXTERN_C_BEGIN extern "C" {
#define CF_EXTERN_C_END }
#else
#define CF_EXTERN_C_BEGIN
#define CF_EXTERN_C_END
#endif
#define CF_IMPLICIT_BRIDGING_ENABLED _Pragma("clang arc_cf_code_audited begin")
#define CF_IMPLICIT_BRIDGING_DISABLED _Pragma("clang arc_cf_code_audited end")
// How Swift shows a C enumeration, and an option set.
#define CF_ENUM(type, name)                                                                                            \
    enum __attribute__((enum_extensibility(open))) name : type name;                                                   \
    enum name : type
#define CF_OPTIONS(type, name)                                                                                         \
    enum __attribute__((flag_enum, enum_extensibility(open))) name : type name;                                        \
    enum name : type
#define CF_SWIFT_NAME(name) __attribute__((swift_name(#name)))
#define API_AVAILABLE(...)
#define API_UNAVAILABLE(...)

typedef long CFIndex;
typedef unsigned long CFTypeID, CFOptionFlags, CFHashCode;
typedef unsigned CFStringEncoding;
typedef unsigned char Boolean;
typedef double CFTimeInterval, CFAbsoluteTime;
typedef const void *CFTypeRef;
typedef struct {
    CFIndex location, length;
} CFRange;
typedef const struct CF_BRIDGED(NSString) __CFString *CFStringRef;
typedef const struct CF_BRIDGED(NSDictionary) __CFDictionary *CFDictionaryRef;
typedef const struct CF_BRIDGED(NSArray) __CFArray *CFArrayRef;
typedef const struct CF_BRIDGED(NSNumber) __CFBoolean *CFBooleanRef;
typedef const struct CF_BRIDGED(NSSet) __CFSet *CFSetRef;
typedef const struct CF_BRIDGED(NSData) __CFData *CFDataRef;
typedef const struct CF_BRIDGED(NSURL) __CFURL *CFURLRef;
typedef const struct CF_BRIDGED(NSCharacterSet) __CFCharacterSet *CFCharacterSetRef;
// Swift shows this class as one below the other.
typedef struct __attribute__((objc_bridge_mutable(NSMutableCharacterSet))) __CFCharacterSet *CFMutableCharacterSetRef;
typedef struct CF_BRIDGED(NSError) __CFError *CFErrorRef;
typedef const struct CF_BRIDGED(id) __CFAllocator *CFAllocatorRef;
