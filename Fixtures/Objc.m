// Objective-C with ARC: messages, classes, categories, protocols, properties,
// blocks, weak references, and the functions of objc/runtime.h.
// Returns 42, or the number of the check that failed.
//
// With -DREAL_HEADERS it uses the system's headers, like Fixtures/Threads.c.
#ifdef REAL_HEADERS
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#else
typedef _Bool BOOL;
typedef unsigned long size_t;
typedef unsigned long NSUInteger;
typedef struct thread *pthread_t;
typedef void (*IMP)(void);
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef struct objc_property *objc_property_t;
#define nil ((id)0)
#define Nil ((Class)0)
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define NULL ((void *)0)
@class Protocol;
@protocol NSObject
- (BOOL)isEqual:(id)object;
- (Class)class;
- (id)performSelector:(SEL)selector withObject:(id)object;
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)isMemberOfClass:(Class)class;
- (BOOL)respondsToSelector:(SEL)selector;
- (BOOL)conformsToProtocol:(Protocol *)protocol;
@end
__attribute__((objc_root_class)) @interface NSObject <NSObject> {
    Class isa; // the compiler puts a subclass's variables after it
}
+ (void)load;
+ (void)initialize;
+ (instancetype)new;
+ (instancetype)alloc;
- (instancetype)init;
- (void)dealloc;
- (id)copy;
+ (Class)class;
+ (Class)superclass;
+ (BOOL)resolveInstanceMethod:(SEL)selector;
+ (BOOL)instancesRespondToSelector:(SEL)selector;
@end
void *malloc(size_t size);
void free(void *pointer);
int strcmp(const char *left, const char *right);
void *memset(void *to, int value, size_t size);
int pthread_create(pthread_t *thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(pthread_t thread, void **result);
SEL sel_registerName(const char *name);
const char *sel_getName(SEL selector);
Class objc_getClass(const char *name);
Class object_getClass(id object);
Class object_setClass(id object, Class class);
const char *class_getName(Class class);
Class class_getSuperclass(Class class);
size_t class_getInstanceSize(Class class);
Method class_getInstanceMethod(Class class, SEL name);
Method class_getClassMethod(Class class, SEL name);
BOOL class_addMethod(Class class, SEL name, IMP code, const char *types);
IMP class_replaceMethod(Class class, SEL name, IMP code, const char *types);
IMP method_getImplementation(Method method);
IMP method_setImplementation(Method method, IMP code);
void method_exchangeImplementations(Method left, Method right);
unsigned method_getNumberOfArguments(Method method);
char *method_copyReturnType(Method method);
char *method_copyArgumentType(Method method, unsigned index);
Method *class_copyMethodList(Class class, unsigned *count);
Ivar *class_copyIvarList(Class class, unsigned *count);
Ivar class_getInstanceVariable(Class class, const char *name);
long ivar_getOffset(Ivar ivar);
void object_setIvar(id object, Ivar ivar, id value);
const char *ivar_getName(Ivar ivar);
objc_property_t class_getProperty(Class class, const char *name);
const char *property_getAttributes(objc_property_t property);
char *property_copyAttributeValue(objc_property_t property, const char *name);
Class objc_allocateClassPair(Class super, const char *name, size_t extra);
void objc_registerClassPair(Class class);
void objc_disposeClassPair(Class class);
BOOL class_addIvar(Class class, const char *name, size_t size, unsigned char alignment, const char *types);
Protocol *objc_getProtocol(const char *name);
BOOL protocol_isEqual(Protocol *left, Protocol *right);
void objc_setAssociatedObject(id object, const void *key, id value, unsigned long policy);
id objc_getAssociatedObject(id object, const void *key);
IMP imp_implementationWithBlock(id block);
BOOL imp_removeBlock(IMP code);
#define OBJC_ASSOCIATION_RETAIN_NONATOMIC 1
#endif

#define CHECK(number, condition)                                                                   \
    do {                                                                                           \
        if (!(condition)) return number;                                                           \
    } while (0)

static volatile char order[32]; // what ran before main, in order
static volatile int order_size;
static int alive, initialized, deallocated;

typedef struct {
    double x, y, z, w, v;
} Large;
typedef struct {
    float x, y, z, w;
} Vector;

@protocol Named
- (const char *)name;
@optional
- (int)age;
@end
@protocol Speaker <Named>
- (int)speak:(int)times;
@property(readonly) int volume;
@end

@interface Animal : NSObject <Speaker> {
    int legs;
    char small;
}
@property(nonatomic, strong) id friend;
@property(strong) id other;
@property(copy) id (^maker)(id);
@property(weak) id owner;
@property(nonatomic) Large size;
@property Vector place;
@property(class, readonly) int kinds;
+ (instancetype)animalWithLegs:(int)count;
- (int)legs;
- (int)keep:(int (^)(void))block;
- (float)mix:(int)a with:(float)b with:(double)c with:(long)d with:(char)e with:(id)f with:(long)g
        with:(long)h with:(long)i with:(float)j;
@end

@interface Dog : Animal
@end
@interface Dog (Tricks)
- (int)trick;
@end
@interface Animal (Dynamic)
- (int)addedLater:(int)value;
- (int)neverAdded;
@end

@implementation Animal
+ (void)load {
    order[order_size++] = 'A';
}
+ (void)initialize {
    if (self == [Animal class]) initialized++;
}
+ (int)kinds {
    return 7;
}
+ (instancetype)animalWithLegs:(int)count {
    Animal *animal = [[self alloc] init];
    animal->legs = count;
    return animal;
}
- (instancetype)init {
    self = [super init];
    if (self) __atomic_add_fetch(&alive, 1, __ATOMIC_RELAXED);
    return self;
}
- (void)dealloc {
    __atomic_sub_fetch(&alive, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&deallocated, 1, __ATOMIC_RELAXED);
}
- (const char *)name {
    return "animal";
}
- (int)speak:(int)times {
    return times * 10;
}
- (int)volume {
    return 3;
}
- (int)legs {
    return legs;
}
- (float)mix:(int)a with:(float)b with:(double)c with:(long)d with:(char)e with:(id)f with:(long)g
        with:(long)h with:(long)i with:(float)j {
    return a + b + (float)c + d + e + (f == self) + g + h + i + j;
}
static int added(id self, SEL name, int value) { return value + 1; }
+ (BOOL)resolveInstanceMethod:(SEL)selector {
    if (selector != @selector(addedLater:)) return [super resolveInstanceMethod:selector];
    return class_addMethod(self, selector, (IMP)added, "i20@0:8i16");
}
- (int)keep:(int (^)(void))block {
    int (^outer)(void) = ^{
        return block() + 1;
    };
    return outer();
}
- (id)copyWithZone:(void *)zone {
    return [[self class] animalWithLegs:legs + 100];
}
@end

@implementation Dog
+ (void)load {
    order[order_size++] = 'D';
}
- (const char *)name {
    return "dog";
}
- (int)speak:(int)times {
    return [super speak:times] + 1;
}
- (int)trick {
    return 1;
}
@end

@implementation Dog (Tricks)
+ (void)load {
    order[order_size++] = 'T';
}
- (int)trick {
    return 2;
}
@end

__attribute__((constructor)) static void start(void) { order[order_size++] = 'c'; }

static int check_messages(void) {
    CHECK(1, strcmp((const char *)order, "ADTc") == 0);
    CHECK(2, initialized == 0);
    @autoreleasepool {
        Dog *dog = [Dog animalWithLegs:4];
        CHECK(3, initialized == 1 && alive == 1 && [dog legs] == 4);
        CHECK(4, [dog speak:2] == 21 && [dog trick] == 2);
        CHECK(5, strcmp([dog name], "dog") == 0 && Animal.kinds == 7);
        CHECK(6, [dog mix:1 with:2 with:3 with:4 with:5 with:dog with:6 with:7 with:8 with:9] == 46);
        Dog *none = nil;
        dog.size = (Large){1, 2, 3, 4, 5};
        dog.place = (Vector){6, 7, 8, 9};
        CHECK(7, dog.size.v == 5 && dog.place.w == 9 && dog.place.x == 6);
        CHECK(8, none.size.x == 0 && none.place.w == 0 && [none legs] == 0 && ![none friend]);
        CHECK(9, [dog addedLater:4] == 5 && [dog addedLater:5] == 6);
        CHECK(10, ![dog respondsToSelector:@selector(neverAdded)]);
        CHECK(11, [dog respondsToSelector:@selector(trick)]);
        CHECK(12, [Dog instancesRespondToSelector:@selector(legs)]);
        CHECK(13, [dog isKindOfClass:[Animal class]] && ![dog isMemberOfClass:[Animal class]]);
        CHECK(14, [Dog superclass] == [Animal class] && [dog class] == [Dog class]);
        CHECK(15, [dog conformsToProtocol:@protocol(Named)]);
        CHECK(16, ![[NSObject new] conformsToProtocol:@protocol(Named)]);
        CHECK(17, [dog isEqual:dog] && ![dog isEqual:nil]);
    }
    CHECK(18, alive == 0 && deallocated == 1);
    return 0;
}

static id identity(id object) { return object; }

static int check_memory(void) {
    __weak id weak;
    @autoreleasepool {
        Animal *left = [Animal animalWithLegs:1], *right = [Animal animalWithLegs:2];
        left.friend = right;
        left.other = right;
        right.owner = left;
        weak = right;
        right = nil;
        CHECK(20, weak == left.friend && ((Animal *)weak).owner == left);
        left.friend = nil;
        CHECK(21, weak != nil && left.other == weak);
        left.other = nil;
        CHECK(22, alive == 2 || alive == 1);
    }
    CHECK(23, weak == nil && alive == 0);
    // A copied weak reference in a block, and one that moves.
    Animal *animal = [Animal new];
    __weak Animal *reference = animal;
    int (^block)(void) = ^{
        return reference ? 1 : 0;
    };
    CHECK(24, block() == 1);
    animal = nil;
    CHECK(25, block() == 0 && alive == 0);
    // Objects that are returned do not fill the pool of a long loop. That needs
    // a compiler that ends methods with a jump.
    @autoreleasepool {
        for (int i = 0; i < 1000; i++) {
            Animal *next = [Animal animalWithLegs:i];
            CHECK(26, identity(next) == next);
#ifdef __OPTIMIZE__
            CHECK(27, alive <= 2);
#endif
        }
    }
    CHECK(28, alive == 0);
    // More users than fit into the isa.
    enum { MANY = 100000 };
    animal = [Animal new];
    __strong id *many = (__strong id *)malloc(MANY * sizeof *many);
    memset((void *)many, 0, MANY * sizeof *many);
    for (int i = 0; i < MANY; i++) many[i] = animal;
    animal = nil;
    CHECK(29, alive == 1);
    for (int i = 0; i < MANY; i++) {
        CHECK(30, alive == 1);
        many[i] = nil;
    }
    CHECK(31, alive == 0);
    free((void *)many);
    // Associated values end with their object.
    static char key, other_key;
    animal = [Animal new];
    @autoreleasepool {
        objc_setAssociatedObject(animal, &key, [Animal new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(animal, &other_key, animal.class, 0);
        CHECK(32, alive == 2 && [objc_getAssociatedObject(animal, &key) legs] == 0);
        CHECK(33, objc_getAssociatedObject(animal, &other_key) == [Animal class]);
    }
    animal = nil;
    CHECK(34, alive == 0);
    Animal *copy;
    @autoreleasepool {
        copy = [[Animal animalWithLegs:1] copy];
    }
    CHECK(35, [copy legs] == 101 && alive == 1);
    return 0;
}

static int check_blocks(void) {
    @autoreleasepool {
        __block int count = 0;
        Animal *animal = [Animal animalWithLegs:3];
        id (^add)(id) = ^(id object) {
            count += [animal legs];
            return object;
        };
        animal.maker = add;
        CHECK(40, animal.maker(animal) == animal && count == 3);
        CHECK(41, [(id)add isKindOfClass:objc_getClass("NSBlock")]);
        id copy = [(id)add copy];
        CHECK(42, copy == (id)add && ((id(^)(id))copy)(nil) == nil && count == 6);
        animal.maker = nil; // it holds the animal
        int (^global)(void) = ^{
            return 5;
        };
        CHECK(43, [(id)global copy] == (id)global && global() == 5);
        // A block that keeps another block.
        int (^outer)(void) = ^{
            return global() + (add(animal) ? 1 : 0);
        };
        CHECK(44, outer() == 6 && count == 9);
        __weak id weak_block = outer;
        CHECK(45, weak_block != nil);
        // Retaining a block on the stack gives the same address.
        for (int i = 0; i < 3; i++) [animal keep:^{ return [animal legs]; }];
    }
    CHECK(46, alive == 0);
    return 0;
}

static int check_runtime(void) {
    CHECK(50, sel_registerName("legs") == @selector(legs));
    CHECK(51, strcmp(sel_getName(@selector(speak:)), "speak:") == 0);
    CHECK(52, objc_getClass("Dog") == [Dog class] && objc_getClass("Cat") == Nil);
    CHECK(53, strcmp(class_getName([Dog class]), "Dog") == 0);
    Class meta = object_getClass([Dog class]);
    CHECK(54, meta != [Dog class] && object_getClass(meta) == object_getClass([NSObject class]));
    CHECK(55, class_getSuperclass(object_getClass([NSObject class])) == [NSObject class]);
    CHECK(56, protocol_isEqual(objc_getProtocol("Named"), @protocol(Named)));

    Method speak = class_getInstanceMethod([Dog class], @selector(speak:));
    CHECK(57, method_getNumberOfArguments(speak) == 3);
    char *type = method_copyReturnType(speak);
    CHECK(58, strcmp(type, "i") == 0);
    free(type);
    type = method_copyArgumentType(speak, 1);
    CHECK(59, strcmp(type, ":") == 0 && !method_copyArgumentType(speak, 3));
    free(type);
    unsigned count;
    Method *methods = class_copyMethodList([Dog class], &count);
    CHECK(60, count == 5 && !methods[5]); // name, speak:, trick twice, addedLater:
    free(methods);
    Ivar *ivars = class_copyIvarList([Animal class], &count);
    CHECK(61, count == 8 && strcmp(ivar_getName(ivars[0]), "legs") == 0);
    CHECK(62, ivar_getOffset(ivars[0]) == 8);
    free(ivars);
    objc_property_t maker = class_getProperty([Dog class], "maker");
    CHECK(63, strcmp(property_getAttributes(maker), "T@?,C,V_maker") == 0);
    char *variable = property_copyAttributeValue(maker, "V");
    CHECK(64, strcmp(variable, "_maker") == 0 && !property_copyAttributeValue(maker, "N"));
    free(variable);

    // Exchange two methods that are in caches already.
    Animal *animal = [Animal new];
    Dog *dog = [Dog new];
    CHECK(65, [animal volume] == 3 && [dog volume] == 3 && [dog legs] == 0);
    Method volume = class_getInstanceMethod([Animal class], @selector(volume));
    Method legs = class_getInstanceMethod([Animal class], @selector(legs));
    method_exchangeImplementations(volume, legs);
    CHECK(66, [animal volume] == 0 && [dog volume] == 0 && [dog legs] == 3);
    method_exchangeImplementations(volume, legs);
    CHECK(67, [animal volume] == 3 && [dog legs] == 0);
    __block int calls = 0;
    IMP old = method_getImplementation(volume);
    IMP code = imp_implementationWithBlock(^(id self, int unused) {
        calls++;
        return self == dog ? 11 : 12;
    });
    CHECK(68, method_setImplementation(volume, code) == old);
    CHECK(69, [dog volume] == 11 && [animal volume] == 12 && calls == 2);
    method_setImplementation(volume, old);
    CHECK(70, imp_removeBlock(code) && [dog volume] == 3);

    // Variables that are set by name are kept as the class declares them.
    Animal *value = [Animal new];
    int before = alive;
    object_setIvar(animal, class_getInstanceVariable([Animal class], "_friend"), value);
    object_setIvar(animal, class_getInstanceVariable([Animal class], "_owner"), value);
    value = nil;
    @autoreleasepool {
        CHECK(36, alive == before && animal.friend && animal.owner == animal.friend);
    }
    animal.friend = nil;
    CHECK(37, alive == before - 1 && !animal.owner);

    // A class made at run time.
    Class class = objc_allocateClassPair([Dog class], "Puppy", 0);
    CHECK(71, class && class_addIvar(class, "toy", sizeof(double), 3, "d"));
    CHECK(72, class_addMethod(class, @selector(trick), (IMP)added, "i16@0:8"));
    objc_registerClassPair(class);
    CHECK(73, objc_getClass("Puppy") == class && !objc_allocateClassPair(Nil, "Puppy", 0));
    CHECK(74, class_getInstanceSize(class) == class_getInstanceSize([Dog class]) + 8);
    Ivar toy = class_getInstanceVariable(class, "toy");
    CHECK(75, ivar_getOffset(toy) == (long)class_getInstanceSize([Dog class]));
    @autoreleasepool {
        id puppy = [[class alloc] init];
        CHECK(76, [puppy speak:1] == 11 && [puppy isKindOfClass:[Animal class]]);
        // Compiled code retains without a message, unless a class wants one.
        static int retains;
        SEL names[] = {sel_registerName("retain"), sel_registerName("release")};
        for (int i = 0; i < 2; i++) {
            SEL name = names[i];
            Method method = class_getInstanceMethod([NSObject class], name);
            void *(*original)(void *, SEL) = (void *(*)(void *, SEL))method_getImplementation(method);
            class_addMethod(class, name, imp_implementationWithBlock(^(void *self) {
                retains++;
                return original(self, name);
            }), "@16@0:8");
        }
        id same = puppy;
        CHECK(79, same == puppy && retains > 0 && alive == 3);
        object_setClass(dog, class);
        CHECK(77, [dog class] == class && [dog speak:3] == 31);
        object_setClass(dog, [Dog class]);
    }
    objc_disposeClassPair(class);
    CHECK(78, !objc_getClass("Puppy"));
    return 0;
}

@interface Slow : NSObject
+ (int)value;
@end
static int slow_value;
@implementation Slow
+ (void)initialize {
    for (volatile int i = 0; i < 2000000; i++) {}
    slow_value = 9;
}
+ (int)value {
    return slow_value;
}
@end

enum { THREADS = 4, ROUNDS = 5000 };
static Animal *shared;
static __weak Animal *shared_weak;
static id lock_object;
static int guarded;

static void *work(void *argument) {
    if ([Slow value] != 9) return (void *)1; // every thread waits for +initialize
    for (int i = 0; i < ROUNDS; i++) {
        @autoreleasepool {
            Animal *own = shared.other; // an atomic property that others change
            if ([own legs] < 0) return (void *)2;
            shared.other = [Animal animalWithLegs:i];
            Animal *strong = shared_weak;
            if (strong && [strong legs] != 77) return (void *)3;
            @synchronized(lock_object) {
                @synchronized(lock_object) {
                    guarded++;
                }
            }
        }
    }
    return NULL;
}

static int check_threads(void) {
    shared = [Animal new];
    shared.other = [Animal new];
    lock_object = [NSObject new];
    Animal *target = [Animal animalWithLegs:77];
    shared_weak = target;
    pthread_t threads[THREADS];
    for (int i = 0; i < THREADS; i++) CHECK(80, pthread_create(&threads[i], NULL, work, NULL) == 0);
    for (int i = 0; i < ROUNDS; i++) { // weak references race with the end of their object
        @autoreleasepool {
            target = [Animal animalWithLegs:77];
            shared_weak = target;
        }
    }
    target = nil;
    for (int i = 0; i < THREADS; i++) {
        void *result;
        CHECK(81, pthread_join(threads[i], &result) == 0);
        CHECK(82 + (int)(long)result, result == NULL);
    }
    CHECK(86, guarded == THREADS * ROUNDS && !shared_weak);
    shared = nil;
    CHECK(87, alive == 0);
    return 0;
}

int main(int count, char **arguments) {
    if (count > 1) { // ends the program
        [[Dog new] neverAdded];
        return 1;
    }
    int (*const checks[])(void) = {check_messages, check_memory, check_blocks, check_runtime,
                                   check_threads};
    for (unsigned i = 0; i < sizeof checks / sizeof *checks; i++) {
        int result = checks[i]();
        if (result) return result;
    }
    return 42;
}
