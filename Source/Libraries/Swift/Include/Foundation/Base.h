// The words that Foundation's declarations are made of.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <TargetConditionals.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <math.h>
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define FOUNDATION_EXPORT OBJC_EXPORT
#define NS_INLINE static inline
#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#define NS_RETURNS_RETAINED __attribute__((ns_returns_retained))
#define NS_RETURNS_INNER_POINTER __attribute__((objc_returns_inner_pointer))
#define NS_RELEASES_ARGUMENT __attribute__((ns_consumed))
#define NS_FORMAT_FUNCTION(a, b)
#define NS_REQUIRES_NIL_TERMINATION __attribute__((sentinel))
#define NS_DESIGNATED_INITIALIZER
#define NS_NOESCAPE __attribute__((noescape))
#define NS_ENUM(type, name) CF_ENUM(type, name)
#define NS_OPTIONS(type, name) CF_OPTIONS(type, name)
#define NS_ERROR_ENUM(domain, name)                                                                                    \
    enum __attribute__((ns_error_domain(domain))) name : NSInteger name;                                               \
    enum name : NSInteger
#define NS_SWIFT_NAME(name) __attribute__((swift_name(#name)))
#define NS_REFINED_FOR_SWIFT __attribute__((swift_private))
#define NS_SWIFT_UNAVAILABLE(text) __attribute__((availability(swift, unavailable, message = text)))
#define NS_SWIFT_NOTHROW __attribute__((swift_error(none)))
#define NS_STRING_ENUM __attribute__((swift_newtype(enum)))
#define NS_TYPED_ENUM __attribute__((swift_newtype(struct)))
#define NS_EXTENSIBLE_STRING_ENUM __attribute__((swift_newtype(struct)))
// The value type that Swift shows instead of the class.
#define BRIDGED_TO(name) __attribute__((swift_bridge(name)))
// Not in Idunn's Foundation yet. The class is null then.
#define MISSING __attribute__((weak_import))

typedef unsigned short unichar;
typedef double NSTimeInterval;
typedef CGPoint NSPoint;
typedef CGSize NSSize;
typedef CGRect NSRect;
typedef NSPoint *NSPointArray, *NSPointPointer;
typedef struct _NSRange {
    NSUInteger location, length;
} NSRange;
typedef NSRange *NSRangePointer;
typedef NS_ENUM(NSInteger, NSComparisonResult){NSOrderedAscending = -1L, NSOrderedSame, NSOrderedDescending};
typedef NS_ENUM(NSInteger, NSQualityOfService){
    NSQualityOfServiceUserInteractive = 0x21, NSQualityOfServiceUserInitiated = 0x19, NSQualityOfServiceUtility = 0x11,
    NSQualityOfServiceBackground = 0x09, NSQualityOfServiceDefault = -1};
typedef NS_OPTIONS(NSUInteger, NSEnumerationOptions){NSEnumerationConcurrent = 1, NSEnumerationReverse = 2};
typedef NS_OPTIONS(NSUInteger, NSSortOptions){NSSortConcurrent = 1, NSSortStable = 16};
typedef NS_ENUM(NSUInteger, NSRectEdge){NSRectEdgeMinX, NSRectEdgeMinY, NSRectEdgeMaxX, NSRectEdgeMaxY,
                                        NSMinXEdge = 0, NSMinYEdge, NSMaxXEdge, NSMaxYEdge};
static const NSInteger NSNotFound = __LONG_MAX__;
NS_INLINE NSRange NSMakeRange(NSUInteger location, NSUInteger length) { return (NSRange){location, length}; }

NS_ASSUME_NONNULL_BEGIN
@class NSArray<ObjectType>, NSDictionary<KeyType, ObjectType>, NSSet<ObjectType>, NSEnumerator<ObjectType>;
@class NSString, NSData, NSDate, NSError, NSURL, NSCharacterSet, NSCoder, NSLocale, NSCalendar, NSTimeZone, NSUndoManager;
typedef NSComparisonResult (^NSComparator)(id left, id right);

@protocol NSMutableCopying
- (id)mutableCopyWithZone:(nullable NSZone *)zone;
@end
@protocol NSCoding
- (void)encodeWithCoder:(NSCoder *)coder;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end
@protocol NSSecureCoding <NSCoding>
@property(class, readonly) BOOL supportsSecureCoding;
@end
@interface NSObject (NSCoderMethods)
@property(class, readonly) NSInteger version;
@property(readonly) Class classForCoder;
@end

FOUNDATION_EXPORT double NSFoundationVersionNumber;
#define NSFoundationVersionNumber10_11_Max 1299
FOUNDATION_EXPORT NSString *NSStringFromSelector(SEL selector);
FOUNDATION_EXPORT SEL NSSelectorFromString(NSString *name);
FOUNDATION_EXPORT NSString *NSStringFromClass(Class type);
FOUNDATION_EXPORT Class _Nullable NSClassFromString(NSString *name);
FOUNDATION_EXPORT const char *NSGetSizeAndAlignment(const char *type, NSUInteger *_Nullable size,
                                                    NSUInteger *_Nullable alignment);
FOUNDATION_EXPORT void NSLogv(NSString *format, va_list arguments);
FOUNDATION_EXPORT NSUInteger NSPageSize(void), NSRoundUpToMultipleOfPageSize(NSUInteger size),
    NSRoundDownToMultipleOfPageSize(NSUInteger size);
FOUNDATION_EXPORT void NSCopyMemoryPages(const void *from, void *to, NSUInteger size);
NS_ASSUME_NONNULL_END
