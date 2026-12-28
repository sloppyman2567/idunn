// NSObject, the classes of protocols, and what blocks understand.
#include "Runtime.h"

void *_Block_copy(const void *block);
void _Block_release(const void *block);
BOOL _Block_tryRetain(const void *block);
BOOL _Block_isDeallocating(const void *block);
extern struct objc_class _NSConcreteStackBlock;

// The public functions that these methods are made of.
BOOL class_respondsToSelector(Class class, SEL name);
BOOL class_conformsToProtocol(Class class, Protocol *protocol);
IMP class_getMethodImplementation(Class class, SEL name);
BOOL protocol_conformsToProtocol(Protocol *protocol, Protocol *other);
BOOL protocol_isEqual(Protocol *left, Protocol *right);
const char *protocol_getName(Protocol *protocol);

@protocol NSObject
- (BOOL)isEqual:(id)object;
- (unsigned long)hash;
- (Class)superclass;
- (Class)class;
- (id)self;
- (id)performSelector:(SEL)selector;
- (id)performSelector:(SEL)selector withObject:(id)object;
- (id)performSelector:(SEL)selector withObject:(id)first withObject:(id)second;
- (BOOL)isProxy;
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)isMemberOfClass:(Class)class;
- (BOOL)conformsToProtocol:(Protocol *)protocol;
- (BOOL)respondsToSelector:(SEL)selector;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (unsigned long)retainCount;
- (void *)zone;
- (id)description;
@optional
- (id)debugDescription;
@end

@protocol Copying
- (id)copyWithZone:(void *)zone;
- (id)mutableCopyWithZone:(void *)zone;
@end

EXPORT __attribute__((objc_root_class)) @interface NSObject <NSObject> {
    Class isa;
}
- (void)doesNotRecognizeSelector:(SEL)selector;
@end

static BOOL conforms(Class class, Protocol *protocol) {
    for (; class; class = class->superclass) {
        if (class_conformsToProtocol(class, protocol)) return 1;
    }
    return 0;
}

void send_initialize(Class class, IMP code) {
    @try {
        ((void (*)(id, SEL))code)((id)class, selectors.initialize);
    } @finally {
        initialize_done(class);
    }
}

static id perform(id object, SEL selector) { return SENDER(id)(object, selector); }

@implementation NSObject
+ (void)load {
}
+ (void)initialize {
}

+ (id)new {
    return objc_alloc_init(self);
}
+ (id)alloc {
    return create_instance(self, 0, NULL);
}
+ (id)allocWithZone:(void *)zone {
    (void)zone;
    return create_instance(self, 0, NULL);
}
- (id)init {
    return self;
}
+ (id)init {
    return (id)self;
}
- (void)dealloc {
    object_dispose(self);
}
- (void)finalize {
}
- (id)copy {
    return [(id<Copying>)self copyWithZone:NULL];
}
- (id)mutableCopy {
    return [(id<Copying>)self mutableCopyWithZone:NULL];
}

- (Class)class {
    return class_of(self);
}
- (Class)superclass {
    return class_of(self)->superclass;
}
- (id)self {
    return self;
}
- (BOOL)isProxy {
    return 0;
}
- (BOOL)isEqual:(id)object {
    return object == self;
}
- (unsigned long)hash {
    return (unsigned long)self;
}
- (BOOL)isKindOfClass:(Class)class {
    return is_subclass(class_of(self), class);
}
- (BOOL)isMemberOfClass:(Class)class {
    return class_of(self) == class;
}
- (BOOL)respondsToSelector:(SEL)selector {
    return class_respondsToSelector(class_of(self), selector);
}
- (BOOL)conformsToProtocol:(Protocol *)protocol {
    return conforms(class_of(self), protocol);
}
- (id)performSelector:(SEL)selector {
    return perform(self, selector);
}
- (id)performSelector:(SEL)selector withObject:(id)object {
    return SENDER(id, id)(self, selector, object);
}
- (id)performSelector:(SEL)selector withObject:(id)first withObject:(id)second {
    return SENDER(id, id, id)(self, selector, first, second);
}
- (IMP)methodForSelector:(SEL)selector {
    return class_getMethodImplementation(class_of(self), selector);
}
- (void)doesNotRecognizeSelector:(SEL)selector {
    fatal("-[%s %s]: unrecognized selector sent to %p", class_getName(class_of(self)),
          sel_getName(selector), (void *)self);
}

- (id)retain {
    return root_retain(self);
}
- (oneway void)release {
    root_release(self);
}
- (id)autorelease {
    return root_autorelease(self);
}
- (unsigned long)retainCount {
    return root_retain_count(self);
}
- (BOOL)allowsWeakReference {
    return !root_is_deallocating(self);
}
- (BOOL)retainWeakReference {
    return root_try_retain(self);
}
- (void *)zone {
    return NULL;
}

// Foundation knows strings and replaces these.
- (id)description {
    return NULL;
}
- (id)debugDescription {
    return [self description];
}
+ (id)description {
    return NULL;
}
+ (id)debugDescription {
    return [self description];
}

// Foundation uses this one before it gives up.
- (id)forwardingTargetForSelector:(SEL)selector {
    (void)selector;
    return NULL;
}
+ (id)forwardingTargetForSelector:(SEL)selector {
    (void)selector;
    return NULL;
}
+ (BOOL)resolveInstanceMethod:(SEL)selector {
    (void)selector;
    return 0;
}
+ (BOOL)resolveClassMethod:(SEL)selector {
    (void)selector;
    return 0;
}

// A class as an object. The instance methods above would also work for most of
// these, because NSObject is above its own metaclass.
+ (Class)class {
    return self;
}
+ (Class)superclass {
    return self->superclass;
}
+ (id)self {
    return (id)self;
}
+ (BOOL)isProxy {
    return 0;
}
+ (BOOL)isEqual:(id)object {
    return object == (id)self;
}
+ (unsigned long)hash {
    return (unsigned long)self;
}
+ (BOOL)isKindOfClass:(Class)class {
    return is_subclass(class_of((id)self), class);
}
+ (BOOL)isMemberOfClass:(Class)class {
    return class_of((id)self) == class;
}
+ (BOOL)isSubclassOfClass:(Class)class {
    return is_subclass(self, class);
}
+ (BOOL)respondsToSelector:(SEL)selector {
    return class_respondsToSelector(class_of((id)self), selector);
}
+ (BOOL)instancesRespondToSelector:(SEL)selector {
    return class_respondsToSelector(self, selector);
}
+ (BOOL)conformsToProtocol:(Protocol *)protocol {
    return conforms(self, protocol);
}
+ (id)performSelector:(SEL)selector {
    return perform((id)self, selector);
}
+ (id)performSelector:(SEL)selector withObject:(id)object {
    return SENDER(id, id)((id)self, selector, object);
}
+ (id)performSelector:(SEL)selector withObject:(id)first withObject:(id)second {
    return SENDER(id, id, id)((id)self, selector, first, second);
}
+ (IMP)methodForSelector:(SEL)selector {
    return class_getMethodImplementation(class_of((id)self), selector);
}
+ (IMP)instanceMethodForSelector:(SEL)selector {
    return class_getMethodImplementation(self, selector);
}
+ (void)doesNotRecognizeSelector:(SEL)selector {
    fatal("+[%s %s]: unrecognized selector sent to %p", class_getName(self),
          sel_getName(selector), (void *)self);
}

// Classes are never freed.
+ (id)retain {
    return (id)self;
}
+ (oneway void)release {
}
+ (id)autorelease {
    return (id)self;
}
+ (unsigned long)retainCount {
    return ULONG_MAX;
}
+ (BOOL)allowsWeakReference {
    return 1;
}
+ (BOOL)retainWeakReference {
    return 1;
}
+ (void *)zone {
    return NULL;
}
+ (void)dealloc {
}
+ (id)copy {
    return (id)self;
}
+ (id)copyWithZone:(void *)zone {
    (void)zone;
    return (id)self;
}
+ (id)mutableCopy {
    return (id)self;
}
+ (id)mutableCopyWithZone:(void *)zone {
    (void)zone;
    return (id)self;
}
@end

// The compiler makes the objects of this class: a struct objc_protocol each.
EXPORT @interface Protocol : NSObject
@end

@implementation Protocol
- (id)retain {
    return self;
}
- (oneway void)release {
}
- (id)autorelease {
    return self;
}
- (unsigned long)retainCount {
    return ULONG_MAX;
}
- (BOOL)allowsWeakReference {
    return 1;
}
- (BOOL)retainWeakReference {
    return 1;
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[Protocol class]] && protocol_isEqual(self, object);
}
- (unsigned long)hash {
    unsigned long hash = 0;
    for (const char *at = protocol_getName(self); *at; at++) hash = hash * 31 + (unsigned char)*at;
    return hash;
}
- (BOOL)conformsTo:(Protocol *)protocol {
    return protocol_conformsToProtocol(self, protocol);
}
- (const char *)name {
    return protocol_getName(self);
}
@end

// Block.c puts the classes of all blocks below this one. Blocks count their
// users themselves.
EXPORT @interface NSBlock : NSObject
@end

@implementation NSBlock
+ (id)alloc {
    return NULL; // only the compiler makes blocks
}
+ (id)allocWithZone:(void *)zone {
    (void)zone;
    return NULL;
}
- (id)copy {
    return _Block_copy(self);
}
- (id)copyWithZone:(void *)zone {
    (void)zone;
    return _Block_copy(self);
}
// Compilers rely on getting the same address back, so a block on the stack is
// not copied here. Releasing one does nothing.
- (id)retain {
    return class_of(self) == (Class)&_NSConcreteStackBlock ? self : _Block_copy(self);
}
- (oneway void)release {
    _Block_release(self);
}
- (unsigned long)retainCount {
    return 1;
}
- (BOOL)allowsWeakReference {
    return !_Block_isDeallocating(self);
}
- (BOOL)retainWeakReference {
    return _Block_tryRetain(self);
}
- (void)invoke {
    ((void (*)(id))((IMP *)self)[2])(self);
}
@end
