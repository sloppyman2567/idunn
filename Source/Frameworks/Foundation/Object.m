// What Foundation adds to NSObject, autorelease pools, the process, and the
// functions without a class.
#include "Foundation.h"

typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
BOOL class_addMethod(Class class, SEL name, IMP code, const char *types);
Method class_getInstanceMethod(Class class, SEL name);
IMP method_getImplementation(Method method);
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

// ---- Exceptions ----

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
    objc_setForwardHandler((void *)idunn_forward, (void *)idunn_forward);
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

NSString *const NSProcessInfoThermalStateDidChangeNotification = @"NSProcessInfoThermalStateDidChangeNotification";
NSString *const NSProcessInfoPowerStateDidChangeNotification = @"NSProcessInfoPowerStateDidChangeNotification";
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
- (BOOL)isLowPowerModeEnabled { return NO; }
// NSProcessInfoThermalStateNominal. The host is not asked how hot it is.
- (NSInteger)thermalState { return 0; }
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
NSString *NSStringFromProtocol(Protocol *protocol) { return protocol ? [NSString stringWithUTF8String:protocol_getName(protocol)] : nil; }
Protocol *NSProtocolFromString(NSString *name) { return name ? objc_getProtocol(name.UTF8String) : nil; }
NSString *NSStringFromSelector(SEL selector) {
    return selector ? [NSString stringWithUTF8String:sel_getName(selector)] : nil;
}
Class NSClassFromString(NSString *name) { return name ? objc_lookUpClass(name.UTF8String) : Nil; }
SEL NSSelectorFromString(NSString *name) { return name ? sel_registerName(name.UTF8String) : NULL; }

// Layout constraints are in Foundation. The view that owns a constraint
// keeps it alive while active and does the layout in UIKit.
@protocol LayoutItem
- (id)superview;
- (void)idunnInstallConstraint:(NSLayoutConstraint *)constraint;
- (void)idunnRemoveConstraint:(NSLayoutConstraint *)constraint;
- (void)setNeedsLayout;
@end

@interface NSLayoutAnchor ()
@property(readonly, weak) id item;
@property(readonly) NSLayoutAttribute attribute;
@end
@interface NSLayoutConstraint ()
- (instancetype)initWithFirst:(NSLayoutAnchor *)first second:(NSLayoutAnchor *)second constant:(double)constant;
@end

@implementation NSLayoutAnchor
- (instancetype)initWithItem:(id)item attribute:(NSLayoutAttribute)attribute {
    if ((self = [super init])) {
        _item = item;
        _attribute = attribute;
    }
    return self;
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintEqualToAnchor:anchor constant:0];
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(double)constant {
    if (!anchor || ![anchor isKindOfClass:self.class]) {
        [NSException raise:NSInvalidArgumentException format:@"Incompatible layout anchors"];
    }
    return [[NSLayoutConstraint alloc] initWithFirst:self second:anchor constant:constant];
}
@end
@implementation NSLayoutXAxisAnchor
@end
@implementation NSLayoutYAxisAnchor
@end
@implementation NSLayoutDimension
- (NSLayoutConstraint *)constraintEqualToConstant:(double)constant {
    return [[NSLayoutConstraint alloc] initWithFirst:self second:nil constant:constant];
}
@end

@implementation NSLayoutConstraint {
    __weak id<LayoutItem> owner;
}
- (instancetype)initWithFirst:(NSLayoutAnchor *)first second:(NSLayoutAnchor *)second constant:(double)constant {
    if ((self = [super init])) {
        _firstItem = first.item;
        _secondItem = second.item;
        _firstAttribute = first.attribute;
        _secondAttribute = second.attribute;
        _constant = constant;
    }
    return self;
}
- (BOOL)isActive { return owner != nil; }
- (void)setActive:(BOOL)active {
    if (self.active == active) return;
    if (!active) {
        [owner idunnRemoveConstraint:self];
        owner = nil;
        return;
    }
    id<LayoutItem> first = _firstItem, second = _secondItem;
    for (id<LayoutItem> a = first; a; a = a.superview) {
        for (id<LayoutItem> b = _secondAttribute ? second : first; b; b = b.superview) {
            if (a != b) continue;
            owner = a;
            [a idunnInstallConstraint:self];
            return;
        }
    }
    [NSException raise:NSInvalidArgumentException format:@"Layout items have no common ancestor"];
}
- (void)setConstant:(double)constant {
    _constant = constant;
    [owner setNeedsLayout];
    [[owner superview] setNeedsLayout];
}
+ (void)activateConstraints:(NSArray *)constraints {
    for (NSLayoutConstraint *constraint in constraints) constraint.active = YES;
}
+ (void)deactivateConstraints:(NSArray *)constraints {
    for (NSLayoutConstraint *constraint in constraints) constraint.active = NO;
}
@end
