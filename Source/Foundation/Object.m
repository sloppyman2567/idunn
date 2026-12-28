// What Foundation adds to NSObject, autorelease pools, the process, and the
// functions without a class.
#include "Foundation.h"

typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
BOOL class_addMethod(Class class, SEL name, IMP code, const char *types);
Method class_getInstanceMethod(Class class, SEL name);
IMP method_getImplementation(Method method);
char *method_copyReturnType(Method method);
Ivar class_getInstanceVariable(Class class, const char *name);
const char *ivar_getTypeEncoding(Ivar ivar);
ptrdiff_t ivar_getOffset(Ivar ivar);
id object_getIvar(id object, Ivar ivar);
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);
void objc_setUncaughtExceptionHandler(void (*handler)(id));
void objc_setEnumerationMutationHandler(void (*handler)(id));
void objc_setForwardHandler(void *handler, void *for_structures);
BOOL object_isClass(id object);
int ***_NSGetArgv(void);
int *_NSGetArgc(void);
char ***_NSGetEnviron(void);
int getpid(void);
long write(int fd, const void *buffer, size_t size);
typedef struct {
    unsigned word;
} os_unfair_lock;
void os_unfair_lock_lock(os_unfair_lock *lock);
void os_unfair_lock_unlock(os_unfair_lock *lock);
int pthread_once(void *once, void (*function)(void));

// ---- Memory ----

void *idunn_allocate(size_t size) {
    void *memory = calloc(1, size ? size : 1);
    if (!memory) abort();
    return memory;
}
void *idunn_grow(void *memory, size_t size) {
    memory = realloc(memory, size);
    if (!memory) abort();
    return memory;
}

// The block must not come here again with another `once`.
void idunn_once(long *once, void (^block)(void)) {
    static os_unfair_lock lock;
    if (__atomic_load_n(once, __ATOMIC_ACQUIRE)) return;
    os_unfair_lock_lock(&lock);
    if (!*once) {
        block();
        __atomic_store_n(once, 1, __ATOMIC_RELEASE);
    }
    os_unfair_lock_unlock(&lock);
}

// ARC does not let a class define these methods. With `id` it would also retain
// the result, which calls `keep` again.
static void *keep(void *self, SEL name) { return self; }
static void ignore(void *self, SEL name) {}
void idunn_never_free(Class class) {
    class_addMethod(class, sel_registerName("retain"), (IMP)keep, "@16@0:8");
    class_addMethod(class, sel_registerName("autorelease"), (IMP)keep, "@16@0:8");
    class_addMethod(class, sel_registerName("release"), (IMP)ignore, "v16@0:8");
}

// ---- NSObject ----

static void not_recognized(id object, SEL selector) {
    BOOL is_class = object_isClass(object);
    [NSException raise:NSInvalidArgumentException
                format:@"%c[%s %s]: unrecognized selector sent to %s %p", is_class ? '+' : '-',
                       class_getName(is_class ? (Class)object : object_getClass(object)),
                       sel_getName(selector), is_class ? "class" : "instance", (__bridge void *)object];
}

// These replace the ones in libobjc, which does not know strings.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
@implementation NSObject (Foundation)
- (NSString *)description {
    return [NSString stringWithFormat:@"<%s: %p>", class_getName([self class]), (__bridge void *)self];
}
+ (NSString *)description {
    return NSStringFromClass(self);
}
- (void)doesNotRecognizeSelector:(SEL)selector {
    not_recognized(self, selector);
}
+ (void)doesNotRecognizeSelector:(SEL)selector {
    not_recognized(self, selector);
}
@end
#pragma clang diagnostic pop

@implementation NSObject (NSKeyValueCoding)
// The number or object in a result or variable with this type.
#define BOX(letter, type, name)                                                                    \
    case letter: return [NSNumber numberWith##name:*(const type *)value]
static id box(const char *types, const void *value) {
    switch (*types) {
        BOX('B', BOOL, Bool);
        BOX('c', char, Char);
        BOX('C', unsigned char, UnsignedChar);
        BOX('s', short, Short);
        BOX('S', unsigned short, UnsignedShort);
        BOX('i', int, Int);
        BOX('I', unsigned, UnsignedInt);
        BOX('l', int, Int);
        BOX('q', long long, LongLong);
        BOX('L', unsigned, UnsignedInt);
        BOX('Q', unsigned long long, UnsignedLongLong);
        BOX('f', float, Float);
        BOX('d', double, Double);
    }
    return nil;
}

static id call_getter(id object, SEL selector, const char *types) {
    if (*types == '@' || *types == '#') return ((id(*)(id, SEL))objc_msgSend)(object, selector);
    if (*types == 'f') {
        float value = ((float (*)(id, SEL))objc_msgSend)(object, selector);
        return box(types, &value);
    }
    if (*types == 'd') {
        double value = ((double (*)(id, SEL))objc_msgSend)(object, selector);
        return box(types, &value);
    }
    // Every other number is in the low bytes of x0.
    unsigned long long value = ((unsigned long long (*)(id, SEL))objc_msgSend)(object, selector);
    return box(types, &value);
}

// A method `key`, `getKey` or `isKey`, or else a variable `_key`, `_isKey`,
// `key` or `isKey`.
- (id)valueForKey:(NSString *)key {
    if (!key.length) return [self valueForUndefinedKey:key];
    unichar first = [key characterAtIndex:0];
    if (first >= 'a' && first <= 'z') first -= 32;
    NSString *large = [NSString stringWithFormat:@"%C%@", first, [key substringFromIndex:1]];
    NSString *getters[] = {[@"get" stringByAppendingString:large], key, [@"is" stringByAppendingString:large]};
    for (int i = 0; i < 3; i++) {
        SEL selector = sel_registerName(getters[i].UTF8String);
        Method method = class_getInstanceMethod(object_getClass(self), selector);
        if (!method) continue;
        char *types = method_copyReturnType(method);
        BOOL has_value = types && *types && *types != 'v';
        id value = has_value ? call_getter(self, selector, types) : nil;
        free(types);
        if (has_value) return value;
    }
    NSString *variables[] = {[@"_" stringByAppendingString:key], [@"_is" stringByAppendingString:large], key,
                             [@"is" stringByAppendingString:large]};
    for (int i = 0; i < 4; i++) {
        Ivar ivar = class_getInstanceVariable(object_getClass(self), variables[i].UTF8String);
        if (!ivar) continue;
        const char *types = ivar_getTypeEncoding(ivar);
        if (*types == '@') return object_getIvar(self, ivar);
        return box(types, (const char *)(__bridge void *)self + ivar_getOffset(ivar));
    }
    return [self valueForUndefinedKey:key];
}
- (id)valueForKeyPath:(NSString *)path {
    id value = self;
    for (NSString *key in [path componentsSeparatedByString:@"."]) value = [value valueForKey:key];
    return value;
}
- (id)valueForUndefinedKey:(NSString *)key {
    [NSException raise:@"NSUnknownKeyException"
                format:@"[%@ valueForUndefinedKey:]: this class has no value for the key %@.", self, key];
    return nil;
}
@end

// ---- Messages that nobody understands ----

@protocol Forwarding
- (id)forwardingTargetForSelector:(SEL)selector;
@end

// With --stub-missing, Source/Process.rs names the method and returns 1.
static BOOL is_left_out(id object, SEL selector) {
    Class class = object_getClass(object);
    register const void *x0 __asm__("x0") = (__bridge const void *)class;
    register const char *x1 __asm__("x1") = sel_getName(selector);
    register const char *x2 __asm__("x2") = class_getName(class);
    register long x3 __asm__("x3") = object_isClass(object);
    __asm__ volatile("svc #0x52" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3) : "memory", "cc");
    return x0 != NULL;
}

// Another object that takes the message. Otherwise this throws, or the message
// goes to nil. `sent` is the selector that goes to the result.
__attribute__((used)) static void *choose_target(id object, SEL selector, SEL *sent) __asm__("_idunn_choose_target");
static void *choose_target(id object, SEL selector, SEL *sent) {
    id target = nil;
    if (class_getInstanceMethod(object_getClass(object), @selector(forwardingTargetForSelector:))) {
        target = [(id<Forwarding>)object forwardingTargetForSelector:selector];
    }
    if (!target || target == object) {
        if (is_left_out(object, selector)) {
            // Without its own initializer an object is still one.
            if (object_isClass(object) || strncmp(sel_getName(selector), "init", 4)) return NULL;
            *sent = @selector(self);
            return (__bridge void *)object;
        }
        [object doesNotRecognizeSelector:selector];
    }
    return (__bridge void *)target;
}

// Keeps every argument register, like objc_msgSend.
__attribute__((naked)) static void forward(void) {
    __asm__("stp x29, x30, [sp, #-16]!\n\t"
            "mov x29, sp\n\t"
            ".cfi_def_cfa w29, 16\n\t"
            ".cfi_offset w30, -8\n\t"
            ".cfi_offset w29, -16\n\t"
            "sub sp, sp, #208\n\t"
            "stp x0, x1, [sp]\n\t"
            "stp x2, x3, [sp, #16]\n\t"
            "stp x4, x5, [sp, #32]\n\t"
            "stp x6, x7, [sp, #48]\n\t"
            "str x8, [sp, #64]\n\t"
            "stp q0, q1, [sp, #80]\n\t"
            "stp q2, q3, [sp, #112]\n\t"
            "stp q4, q5, [sp, #144]\n\t"
            "stp q6, q7, [sp, #176]\n\t"
            "add x2, sp, #8\n\t"
            "bl _idunn_choose_target\n\t"
            "ldr x1, [sp, #8]\n\t"
            "ldp x2, x3, [sp, #16]\n\t"
            "ldp x4, x5, [sp, #32]\n\t"
            "ldp x6, x7, [sp, #48]\n\t"
            "ldr x8, [sp, #64]\n\t"
            "ldp q0, q1, [sp, #80]\n\t"
            "ldp q2, q3, [sp, #112]\n\t"
            "ldp q4, q5, [sp, #144]\n\t"
            "ldp q6, q7, [sp, #176]\n\t"
            "mov sp, x29\n\t"
            "ldp x29, x30, [sp], #16\n\t"
            "b _objc_msgSend");
}

static void print_error(NSString *text) {
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    write(2, bytes.bytes, bytes.length);
}

static NSUncaughtExceptionHandler *exception_handler;
NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void) {
    return __atomic_load_n(&exception_handler, __ATOMIC_ACQUIRE);
}
void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *handler) {
    __atomic_store_n(&exception_handler, handler, __ATOMIC_RELEASE);
}

static void uncaught(id object) {
    if ([object isKindOfClass:[NSException class]]) {
        NSUncaughtExceptionHandler *handler = NSGetUncaughtExceptionHandler();
        if (handler) handler(object);
        NSException *exception = object;
        print_error([NSString stringWithFormat:@"*** Terminating app due to uncaught exception '%@', reason: '%@'\n",
                                               exception.name, exception.reason]);
    } else {
        print_error([NSString stringWithFormat:@"*** Terminating app due to uncaught exception of class '%s'\n",
                                               class_getName(object_getClass(object))]);
    }
    abort();
}

static void changed_in_loop(id collection) {
    [NSException raise:NSGenericException
                format:@"*** Collection <%s: %p> was mutated while being enumerated.",
                       class_getName(object_getClass(collection)), (__bridge void *)collection];
}

__attribute__((constructor)) static void start(void) {
    objc_setEnumerationMutationHandler(changed_in_loop);
    objc_setForwardHandler((void *)forward, (void *)forward);
    objc_setUncaughtExceptionHandler(uncaught);
}

// ---- NSAutoreleasePool ----

EXPORT @interface NSAutoreleasePool : NSObject {
    void *pool;
}
@end
@implementation NSAutoreleasePool
- (instancetype)init {
    if ((self = [super init])) pool = objc_autoreleasePoolPush();
    return self;
}
- (void)dealloc {
    if (pool) objc_autoreleasePoolPop(pool);
}
// Ends the pool as `release` does; ARC does not know that this frees it.
- (void)drain {
    ((void (*)(id, SEL))objc_msgSend)(self, sel_registerName("release"));
}
- (void)addObject:(id)object {
    __autoreleasing id added = object;
    (void)added;
}
@end

// ---- NSProcessInfo ----

int sysctlbyname(const char *name, void *old, size_t *size, void *value, size_t length);
int os_system_version_get_current_version(unsigned parts[3]);
unsigned long long clock_gettime_nsec_np(int clock);
enum { CLOCK_UPTIME_RAW = 8 };
static NSUInteger system_number(const char *name) {
    NSUInteger value = 0;
    size_t size = sizeof value;
    return sysctlbyname(name, &value, &size, NULL, 0) ? 0 : value;
}

@implementation NSProcessInfo
+ (NSProcessInfo *)processInfo {
    static NSProcessInfo *info;
    static long once;
    idunn_once(&once, ^{
        info = [self new];
    });
    return info;
}
- (NSArray *)arguments {
    NSMutableArray *arguments = [NSMutableArray array];
    char **texts = *(char ***)_NSGetArgv();
    for (int i = 0; i < *_NSGetArgc(); i++) {
        NSString *text = [NSString stringWithUTF8String:texts[i]];
        [arguments addObject:text ? text : @""];
    }
    return arguments;
}
- (NSString *)processName {
    return [self.arguments.firstObject lastPathComponent];
}
- (NSUInteger)processorCount { return system_number("hw.ncpu"); }
- (NSUInteger)activeProcessorCount { return system_number("hw.activecpu"); }
- (unsigned long long)physicalMemory { return system_number("hw.memsize"); }
- (BOOL)isMacCatalystApp { return NO; }
- (NSOperatingSystemVersion)operatingSystemVersion {
    unsigned parts[3];
    os_system_version_get_current_version(parts);
    return (NSOperatingSystemVersion){parts[0], parts[1], parts[2]};
}
- (NSString *)operatingSystemVersionString {
    char build[32] = "";
    size_t size = sizeof build;
    sysctlbyname("kern.osversion", build, &size, NULL, 0);
    NSOperatingSystemVersion own = self.operatingSystemVersion;
    return [NSString stringWithFormat:@"Version %ld.%ld (Build %s)", own.majorVersion, own.minorVersion, build];
}
- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)version {
    NSOperatingSystemVersion own = self.operatingSystemVersion;
    if (own.majorVersion != version.majorVersion) return own.majorVersion > version.majorVersion;
    if (own.minorVersion != version.minorVersion) return own.minorVersion > version.minorVersion;
    return own.patchVersion >= version.patchVersion;
}
- (double)systemUptime { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
- (int)processIdentifier {
    return getpid();
}
- (NSDictionary *)environment {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (char **entry = *_NSGetEnviron(); entry && *entry; entry++) {
        NSString *text = [NSString stringWithUTF8String:*entry];
        NSRange equals = text ? [text rangeOfString:@"="] : NSMakeRange(NSNotFound, 0);
        if (equals.location == NSNotFound) continue;
        result[[text substringToIndex:equals.location]] = [text substringFromIndex:equals.location + 1];
    }
    return result;
}
@end

// ---- Functions ----

void NSLogv(NSString *format, va_list arguments) {
    NSString *text = [[NSString alloc] initWithFormat:format arguments:arguments];
    NSProcessInfo *process = [NSProcessInfo processInfo];
    NSString *date = [[[NSDate date] description] substringToIndex:19]; // in UTC
    print_error([NSString stringWithFormat:@"%@ %@[%d] %@\n", date, process.processName,
                                           process.processIdentifier, text]);
}
void NSLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSLogv(format, arguments);
    va_end(arguments);
}

NSString *NSStringFromClass(Class class) {
    return class ? [NSString stringWithUTF8String:class_getName(class)] : nil;
}
NSString *NSStringFromSelector(SEL selector) {
    return selector ? [NSString stringWithUTF8String:sel_getName(selector)] : nil;
}
Class NSClassFromString(NSString *name) { return name ? objc_lookUpClass(name.UTF8String) : Nil; }
SEL NSSelectorFromString(NSString *name) { return name ? sel_registerName(name.UTF8String) : NULL; }
