// NSProxy, the other root class. What it does not have goes through forwardInvocation:, as for
// any object. That includes isKindOfClass:, respondsToSelector: and conformsToProtocol:, which
// no source says more about.
#include "Foundation.h"

void _objc_rootDealloc(void *object);
void *_objc_rootAlloc(Class class);
void _objc_rootRetain(void), _objc_rootRelease(void), _objc_rootAutorelease(void), _objc_rootRetainCount(void);
void _objc_rootTryRetain(void);
BOOL _objc_rootIsDeallocating(void *object);
BOOL class_addMethod(Class class, SEL name, IMP code, const char *types);
Class class_getSuperclass(Class class);
BOOL class_respondsToSelector(Class class, SEL selector);

static BOOL allows_weak(void *self, SEL name) { return !_objc_rootIsDeallocating(self); }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wprotocol"
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation NSProxy
// ARC does not let a class define these.
+ (void)load {
    static const struct {
        const char *name;
        IMP code;
        const char *types;
    } methods[] = {
        {"retain", (IMP)_objc_rootRetain, "@16@0:8"},
        {"release", (IMP)_objc_rootRelease, "v16@0:8"},
        {"autorelease", (IMP)_objc_rootAutorelease, "@16@0:8"},
        {"retainCount", (IMP)_objc_rootRetainCount, "Q16@0:8"},
        {"retainWeakReference", (IMP)_objc_rootTryRetain, "B16@0:8"},
        {"allowsWeakReference", (IMP)allows_weak, "B16@0:8"},
    };
    for (size_t i = 0; i < sizeof methods / sizeof *methods; i++) {
        class_addMethod(self, sel_registerName(methods[i].name), methods[i].code, methods[i].types);
    }
}
+ (void)initialize {}
+ (id)alloc { return (__bridge_transfer id)_objc_rootAlloc(self); }
+ (id)allocWithZone:(void *)zone { return [self alloc]; }
+ (Class)class { return self; }
+ (Class)superclass { return class_getSuperclass(self); }
+ (NSString *)description { return NSStringFromClass(self); }
+ (BOOL)respondsToSelector:(SEL)selector { return class_respondsToSelector(object_getClass(self), selector); }
- (void)dealloc { _objc_rootDealloc((__bridge void *)self); }
- (Class)class { return object_getClass(self); }
- (Class)superclass { return class_getSuperclass(object_getClass(self)); }
- (instancetype)self { return self; }
- (BOOL)isProxy { return YES; }
- (BOOL)isEqual:(id)object { return self == object; }
- (NSUInteger)hash { return (NSUInteger)(__bridge void *)self >> 4; }
- (NSString *)description {
    return [NSString stringWithFormat:@"<%s: %p>", class_getName(object_getClass(self)), (__bridge void *)self];
}
- (NSString *)debugDescription { return self.description; }

- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    [NSException raise:NSInvalidArgumentException format:@"*** -[NSProxy methodSignatureForSelector:] called!"];
    return nil;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    [NSException raise:NSInvalidArgumentException format:@"*** -[NSProxy forwardInvocation:] called!"];
}
- (void)doesNotRecognizeSelector:(SEL)selector {
    [NSException raise:NSInvalidArgumentException
                format:@"*** -[%s %s]: unrecognized selector", class_getName(object_getClass(self)), sel_getName(selector)];
}
@end
#pragma clang diagnostic pop
