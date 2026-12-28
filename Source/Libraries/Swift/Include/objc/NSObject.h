#pragma once
#include <objc/objc.h>
#ifdef __OBJC__
@class NSString, NSCoder; @class NSMethodSignature, NSInvocation, Protocol;
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef struct _NSZone NSZone;
#pragma clang assume_nonnull begin
@protocol NSCopying
- (id)copyWithZone:(nullable NSZone *)zone;
@end
@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
@property(readonly) NSUInteger hash;
@property(nullable, readonly) Class superclass;
- (Class)class;
- (instancetype)self;
- (null_unspecified id)performSelector:(SEL)selector;
- (null_unspecified id)performSelector:(SEL)selector withObject:(nullable id)object;
- (null_unspecified id)performSelector:(SEL)selector withObject:(nullable id)object withObject:(nullable id)other;
- (BOOL)isProxy;
- (BOOL)isKindOfClass:(Class)cls;
- (BOOL)isMemberOfClass:(Class)cls;
- (BOOL)conformsToProtocol:(Protocol *)protocol;
- (BOOL)respondsToSelector:(SEL)selector;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (NSUInteger)retainCount;
- (nullable NSZone *)zone;
@property(readonly, copy) NSString *description;
@property(readonly, copy) NSString *debugDescription;
@end
__attribute__((objc_root_class)) OBJC_EXPORT @interface NSObject <NSObject> {
    Class isa;
}
+ (void)load;
+ (void)initialize;
- (instancetype)init;
+ (instancetype)new;
+ (instancetype)alloc;
+ (instancetype)allocWithZone:(nullable NSZone *)zone;
- (void)dealloc;
- (id)copy;
- (id)mutableCopy;
+ (Class)class;
+ (nullable Class)superclass;
+ (BOOL)instancesRespondToSelector:(SEL)selector;
- (void)doesNotRecognizeSelector:(SEL)selector;
+ (NSString *)description;
@end
#pragma clang assume_nonnull end
#endif
