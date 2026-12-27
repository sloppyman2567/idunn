#pragma once
#include <objc/objc.h>
#ifdef __OBJC__
@class NSString, NSCoder; @class NSMethodSignature, NSInvocation, Protocol;
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef struct _NSZone NSZone;
@protocol NSCopying
- (id)copyWithZone:(NSZone *)zone;
@end
@protocol NSObject
- (BOOL)isEqual:(id)object;
@property(readonly) NSUInteger hash;
@property(readonly) Class superclass;
- (Class)class;
- (id)self;
- (id)performSelector:(SEL)selector;
- (id)performSelector:(SEL)selector withObject:(id)object;
- (id)performSelector:(SEL)selector withObject:(id)object withObject:(id)other;
- (BOOL)isProxy;
- (BOOL)isKindOfClass:(Class)cls;
- (BOOL)isMemberOfClass:(Class)cls;
- (BOOL)conformsToProtocol:(Protocol *)protocol;
- (BOOL)respondsToSelector:(SEL)selector;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (NSUInteger)retainCount;
- (NSZone *)zone;
@property(readonly, copy) NSString *description;
@property(readonly, copy) NSString *debugDescription;
@end
__attribute__((objc_root_class)) OBJC_EXPORT @interface NSObject <NSObject> {
    Class isa;
}
+ (void)load;
+ (void)initialize;
- (id)init;
+ (id)new;
+ (id)alloc;
+ (id)allocWithZone:(NSZone *)zone;
- (void)dealloc;
- (id)copy;
+ (Class)class;
+ (Class)superclass;
+ (BOOL)instancesRespondToSelector:(SEL)selector;
- (void)doesNotRecognizeSelector:(SEL)selector;
@end
OBJC_EXPORT @interface NSString : NSObject
@property(readonly, copy) NSString *decomposedStringWithCanonicalMapping;
@property(readonly) const char *UTF8String;
@end
OBJC_EXPORT @interface NSDictionary : NSObject
@end
OBJC_EXPORT @interface NSError : NSObject
- (id)initWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info;
@property(readonly, copy) NSString *domain;
@property(readonly) NSInteger code;
@property(readonly, copy) NSDictionary *userInfo;
@end
#endif
