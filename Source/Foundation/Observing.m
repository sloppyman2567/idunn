// Observing the values of other objects, as Apple's Key-Value Observing Programming Guide
// describes it. An observed object gets a class of its own, whose setters tell the observers.
#include "Frame.h"

@interface NSObject (Observed)
- (BOOL)idunnIsObserved; // only the class of an observed object has it
@end

typedef const struct objc_method *Method;
typedef struct {
    unsigned word;
} os_unfair_lock;
void os_unfair_lock_lock(os_unfair_lock *lock);
void os_unfair_lock_unlock(os_unfair_lock *lock);
id objc_getAssociatedObject(id object, const void *key);
void objc_setAssociatedObject(id object, const void *key, id value, uintptr_t policy);
Class objc_allocateClassPair(Class super, const char *name, size_t extra);
void objc_registerClassPair(Class class);
Class class_getSuperclass(Class class);
Class object_setClass(id object, Class class);
Method class_getInstanceMethod(Class class, SEL name);
Method class_getClassMethod(Class class, SEL name);
const char *method_getTypeEncoding(Method method);
IMP class_getMethodImplementation(Class class, SEL name);
BOOL class_addMethod(Class class, SEL name, IMP code, const char *types);

NSString *const NSKeyValueChangeKindKey = @"kind", *const NSKeyValueChangeNewKey = @"new", *const NSKeyValueChangeOldKey = @"old";
NSString *const NSKeyValueChangeIndexesKey = @"indexes", *const NSKeyValueChangeNotificationIsPriorKey = @"notificationIsPrior";

// Guards the lists of watches and the table of setters. No code of the program runs under it.
static os_unfair_lock lock;

// ---- Who observes what ----

@class IdunnPathObservation;
// One key of one object on the way of a key path. An observation of "a.b" watches `a` of the
// object and `b` of its value, and also the keys that these depend on.
@interface IdunnWatch : NSObject {
    @public
    __unsafe_unretained id object;
    IdunnPathObservation *observation;
    NSString *key, *rest;
    IdunnWatch *next;
    NSMutableArray *others;
    BOOL leads_to_value; // and not to something that it depends on
}
@end
@implementation IdunnWatch
@end

@interface IdunnPathObservation : NSObject {
    @public
    __unsafe_unretained id object;
    __weak id observer; // Apple's is not weak and calls an observer that is gone
    void *observer_address, *context;
    NSString *path;
    NSUInteger options;
    IdunnWatch *first;
}
@end
@implementation IdunnPathObservation
@end

static const char OBSERVERS;
static void detach(IdunnWatch *watch);

// Belongs to an object as long as it lives.
@interface IdunnObservers : NSObject {
    @public
    NSMutableDictionary *watches; // for each key, an array
    NSMutableArray *observations;
}
@end
@implementation IdunnObservers
- (void)dealloc {
    // Observations of other objects can go through this one.
    for (NSString *key in watches) {
        for (IdunnWatch *watch in watches[key]) watch->object = nil;
    }
    for (IdunnPathObservation *observation in observations) detach(observation->first);
}
@end

static IdunnObservers *observers_of(id object, BOOL makes) {
    IdunnObservers *observers = objc_getAssociatedObject(object, &OBSERVERS);
    if (observers || !makes) return observers;
    IdunnObservers *new = [IdunnObservers new];
    new->watches = [NSMutableDictionary dictionary];
    new->observations = [NSMutableArray array];
    os_unfair_lock_lock(&lock);
    observers = objc_getAssociatedObject(object, &OBSERVERS);
    enum { RETAIN = 01401 };
    if (!observers) objc_setAssociatedObject(object, &OBSERVERS, observers = new, RETAIN);
    os_unfair_lock_unlock(&lock);
    return observers;
}

static void notify_from_setters(id object, NSString *key);

static IdunnWatch *attach(id object, NSString *path, IdunnPathObservation *observation, BOOL leads_to_value, NSMutableSet *seen) {
    IdunnWatch *watch = [IdunnWatch new];
    NSRange dot = [path rangeOfString:@"."];
    watch->object = object;
    watch->observation = observation;
    watch->key = dot.length ? [path substringToIndex:dot.location] : [path copy];
    watch->rest = dot.length ? [path substringFromIndex:NSMaxRange(dot)] : nil;
    watch->leads_to_value = leads_to_value;
    watch->others = [NSMutableArray array];
    notify_from_setters(object, watch->key);
    IdunnObservers *observers = observers_of(object, YES);
    os_unfair_lock_lock(&lock);
    NSMutableArray *watches = observers->watches[watch->key];
    if (!watches) observers->watches[watch->key] = watches = [NSMutableArray array];
    [watches addObject:watch];
    os_unfair_lock_unlock(&lock);

    if (watch->rest) {
        id value = [object valueForKey:watch->key];
        if (value) watch->next = attach(value, watch->rest, observation, leads_to_value, [NSMutableSet set]);
    }
    [seen addObject:watch->key];
    for (NSString *other in [[object class] keyPathsForValuesAffectingValueForKey:watch->key]) {
        if (![seen containsObject:other]) [watch->others addObject:attach(object, other, observation, NO, seen)];
    }
    return watch;
}
static void detach(IdunnWatch *watch) {
    if (!watch) return;
    IdunnObservers *observers = watch->object ? observers_of(watch->object, NO) : nil;
    os_unfair_lock_lock(&lock);
    if (observers) [observers->watches[watch->key] removeObjectIdenticalTo:watch];
    IdunnWatch *next = watch->next;
    NSArray *others = watch->others;
    __attribute__((objc_precise_lifetime)) IdunnPathObservation *observation = watch->observation; // it must not go under the lock
    watch->next = nil;
    watch->others = nil;
    watch->observation = nil;
    watch->object = nil;
    os_unfair_lock_unlock(&lock);
    detach(next);
    for (IdunnWatch *other in others) detach(other);
}

// ---- Telling them ----

// What willChange... leaves for the didChange... of the same thread.
@interface IdunnChange : NSObject {
    @public
    __unsafe_unretained id object;
    NSString *key;
    NSUInteger kind;
    NSIndexSet *indexes;
    NSArray *watches;
    NSMutableDictionary *old; // the values before, by the number of the watch
}
@end
@implementation IdunnChange
@end

static id or_null(id value) { return value ? value : [NSNull null]; }

static void tell(IdunnPathObservation *observation, NSUInteger kind, NSIndexSet *indexes, id old, id new, BOOL is_prior) {
    NSMutableDictionary *change = [NSMutableDictionary dictionary];
    change[NSKeyValueChangeKindKey] = @(kind);
    if (indexes) change[NSKeyValueChangeIndexesKey] = indexes;
    if (old) change[NSKeyValueChangeOldKey] = old;
    if (new) change[NSKeyValueChangeNewKey] = new;
    if (is_prior) change[NSKeyValueChangeNotificationIsPriorKey] = @YES;
    [observation->observer observeValueForKeyPath:observation->path ofObject:observation->object change:change context:observation->context];
}

static NSMutableArray *changes_of_thread(void) {
    NSMutableDictionary *thread = [NSThread currentThread].threadDictionary;
    NSMutableArray *changes = thread[@"IdunnChanges"];
    if (!changes) thread[@"IdunnChanges"] = changes = [NSMutableArray array];
    return changes;
}

static void will_change(id object, NSString *key, NSUInteger kind, NSIndexSet *indexes) {
    IdunnObservers *observers = observers_of(object, NO);
    if (!observers || !key) return;
    os_unfair_lock_lock(&lock);
    NSArray *watches = [observers->watches[key] copy];
    os_unfair_lock_unlock(&lock);
    if (!watches.count) return;
    IdunnChange *change = [IdunnChange new];
    change->object = object;
    change->key = key;
    change->kind = kind;
    change->indexes = [indexes copy];
    change->watches = watches;
    change->old = [NSMutableDictionary dictionary];
    [changes_of_thread() addObject:change];
    for (NSUInteger i = 0; i < watches.count; i++) {
        IdunnWatch *watch = watches[i];
        IdunnPathObservation *observation = watch->observation;
        if (!observation) continue;
        // Only at the end of the path is it known which objects of a collection change.
        BOOL has_parts = indexes && watch->leads_to_value && !watch->rest;
        id old = nil;
        if (observation->options & NSKeyValueObservingOptionOld && !(has_parts && kind == NSKeyValueChangeInsertion)) {
            old = [observation->object valueForKeyPath:observation->path];
            old = has_parts ? [old objectsAtIndexes:indexes] : or_null(old);
            change->old[@(i)] = old;
        }
        if (observation->options & NSKeyValueObservingOptionPrior) {
            tell(observation, has_parts ? kind : NSKeyValueChangeSetting, has_parts ? indexes : nil, old, nil, YES);
        }
    }
}

static void did_change(id object, NSString *key) {
    if (!key || !observers_of(object, NO)) return;
    NSMutableArray *changes = changes_of_thread();
    IdunnChange *change = nil;
    for (NSUInteger i = changes.count; i && !change; i--) {
        IdunnChange *last = changes[i - 1];
        if (last->object != object || ![last->key isEqual:key]) continue;
        change = last;
        [changes removeObjectAtIndex:i - 1];
    }
    if (!change) return;
    for (NSUInteger i = 0; i < change->watches.count; i++) {
        IdunnWatch *watch = change->watches[i];
        IdunnPathObservation *observation = watch->observation;
        if (!observation) continue; // removed meanwhile
        if (watch->rest) { // go on in the new object
            IdunnWatch *before = watch->next;
            watch->next = nil;
            detach(before);
            id value = [object valueForKey:key];
            if (value) watch->next = attach(value, watch->rest, observation, watch->leads_to_value, [NSMutableSet set]);
        }
        BOOL has_parts = change->indexes && watch->leads_to_value && !watch->rest;
        id new = nil;
        if (observation->options & NSKeyValueObservingOptionNew && !(has_parts && change->kind == NSKeyValueChangeRemoval)) {
            new = [observation->object valueForKeyPath:observation->path];
            new = has_parts ? [new objectsAtIndexes:change->indexes] : or_null(new);
        }
        tell(observation, has_parts ? change->kind : NSKeyValueChangeSetting, has_parts ? change->indexes : nil, change->old[@(i)], new, NO);
    }
}

// ---- The class of an observed object ----

struct setter {
    enum { WHOLE, ONE_AT_X2, ONE_AT_X3, MANY_AT_X2, MANY_AT_X3 } place; // of the changed indexes
    NSUInteger kind;
};
@interface IdunnSetter : NSObject {
    @public
    NSString *key;
    struct setter setter;
}
@end
@implementation IdunnSetter
@end

static NSMutableDictionary *classes; // of observed objects, by the address of the class before
static NSMutableDictionary *setters; // by class and selector

static NSString *setter_name(Class class, SEL selector) { return [NSString stringWithFormat:@"%p %s", (__bridge void *)class, sel_getName(selector)]; }

static Class class_before(id self, SEL name) { return class_getSuperclass(object_getClass(self)); }
static BOOL is_observed(id self, SEL name) { return YES; }

// Before and after the setter of the class before. Returns that.
__attribute__((used)) static IMP will_set(struct frame *frame) __asm__("_idunn_will_set");
__attribute__((used)) static void did_set(struct frame *frame) __asm__("_idunn_did_set");
static IdunnSetter *find_setter(struct frame *frame, NSIndexSet **indexes) {
    __unsafe_unretained id object = (__bridge id)(void *)frame->integers[0];
    // A program can have made a subclass of this class again.
    IdunnSetter *setter = nil;
    os_unfair_lock_lock(&lock);
    for (Class class = object_getClass(object); class && !setter; class = class_getSuperclass(class)) setter = setters[setter_name(class, (SEL)frame->integers[1])];
    os_unfair_lock_unlock(&lock);
    switch (setter->setter.place) {
    case WHOLE: *indexes = nil; break;
    case ONE_AT_X2: *indexes = [NSIndexSet indexSetWithIndex:frame->integers[2]]; break;
    case ONE_AT_X3: *indexes = [NSIndexSet indexSetWithIndex:frame->integers[3]]; break;
    case MANY_AT_X2: *indexes = (__bridge id)(void *)frame->integers[2]; break;
    case MANY_AT_X3: *indexes = (__bridge id)(void *)frame->integers[3]; break;
    }
    return setter;
}
static IMP will_set(struct frame *frame) {
    __unsafe_unretained id object = (__bridge id)(void *)frame->integers[0];
    SEL selector = (SEL)frame->integers[1];
    NSIndexSet *indexes;
    IdunnSetter *setter = find_setter(frame, &indexes);
    if (indexes) [object willChange:setter->setter.kind valuesAtIndexes:indexes forKey:setter->key];
    else [object willChangeValueForKey:setter->key];
    Class class = object_getClass(object);
    while (!class_getInstanceMethod(class, @selector(idunnIsObserved)) || class_getInstanceMethod(class_getSuperclass(class), @selector(idunnIsObserved))) {
        class = class_getSuperclass(class);
    }
    return class_getMethodImplementation(class_getSuperclass(class), selector);
}
static void did_set(struct frame *frame) {
    __unsafe_unretained id object = (__bridge id)(void *)frame->integers[0];
    NSIndexSet *indexes;
    IdunnSetter *setter = find_setter(frame, &indexes);
    if (indexes) [object didChange:setter->setter.kind valuesAtIndexes:indexes forKey:setter->key];
    else [object didChangeValueForKey:setter->key];
}
// Takes the place of any setter. One or two arguments are always in registers.
__attribute__((naked)) static void set_and_tell(void) {
    __asm__(SAVE_FRAME
            "mov x0, sp\n\t"
            "bl _idunn_will_set\n\t"
            "mov x17, x0\n\t"
            LOAD_FRAME
            "blr x17\n\t"
            "mov x0, sp\n\t"
            "bl _idunn_did_set\n\t"
            "mov sp, x29\n\t"
            "ldp x29, x30, [sp], #16\n\t"
            "ret");
}

static void notify_from_setters(id object, NSString *key) {
    static const struct {
        const char *name;
        struct setter setter;
    } names[] = {
        {"set%@:", {WHOLE, NSKeyValueChangeSetting}},
        {"_set%@:", {WHOLE, NSKeyValueChangeSetting}},
        {"insertObject:in%@AtIndex:", {ONE_AT_X3, NSKeyValueChangeInsertion}},
        {"insert%@:atIndexes:", {MANY_AT_X3, NSKeyValueChangeInsertion}},
        {"removeObjectFrom%@AtIndex:", {ONE_AT_X2, NSKeyValueChangeRemoval}},
        {"remove%@AtIndexes:", {MANY_AT_X2, NSKeyValueChangeRemoval}},
        {"replaceObjectIn%@AtIndex:withObject:", {ONE_AT_X2, NSKeyValueChangeReplacement}},
        {"replace%@AtIndexes:with%@:", {MANY_AT_X2, NSKeyValueChangeReplacement}},
    };
    if ([key hasPrefix:@"@"] || ![[object class] automaticallyNotifiesObserversForKey:key]) return;
    Class before = object_getClass(object);
    NSString *large = idunn_capitalized(key);
    SEL selectors[sizeof names / sizeof *names];
    Method methods[sizeof names / sizeof *names];
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        NSString *name = [[NSString stringWithUTF8String:names[i].name] stringByReplacingOccurrencesOfString:@"%@" withString:large];
        selectors[i] = sel_registerName(name.UTF8String);
        methods[i] = class_getInstanceMethod(before, selectors[i]); // this can run code of the program
    }
    os_unfair_lock_lock(&lock);
    if (!classes) {
        classes = [NSMutableDictionary dictionary];
        setters = [NSMutableDictionary dictionary];
    }
    Class class = before;
    if (!class_getInstanceMethod(before, @selector(idunnIsObserved))) {
        NSValue *address = [NSValue valueWithPointer:(__bridge void *)before];
        class = classes[address];
        if (!class) {
            class = objc_allocateClassPair(before, [NSString stringWithFormat:@"NSKVONotifying_%s", class_getName(before)].UTF8String, 0);
            if (class) {
                class_addMethod(class, @selector(class), (IMP)class_before, "#16@0:8");
                class_addMethod(class, @selector(idunnIsObserved), (IMP)is_observed, "B16@0:8");
                objc_registerClassPair(class);
                classes[address] = class;
            }
        }
        if (class) object_setClass(object, class);
    }
    for (size_t i = 0; class && i < sizeof names / sizeof *names; i++) {
        NSString *known = setter_name(class, selectors[i]);
        if (!methods[i] || setters[known]) continue;
        IdunnSetter *setter = [IdunnSetter new];
        setter->key = [key copy];
        setter->setter = names[i].setter;
        setters[known] = setter;
        class_addMethod(class, selectors[i], (IMP)set_and_tell, method_getTypeEncoding(methods[i]));
    }
    os_unfair_lock_unlock(&lock);
}

// ---- What programs call ----

// A class method whose name has the key in it.
static SEL class_method(Class class, NSString *prefix, NSString *key) {
    SEL selector = sel_registerName([prefix stringByAppendingString:idunn_capitalized(key)].UTF8String);
    return class_getClassMethod(class, selector) ? selector : NULL;
}

@implementation NSObject (NSKeyValueObserving)
- (void)addObserver:(id)observer forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options context:(void *)context {
    if (!observer || !path) return;
    IdunnPathObservation *observation = [IdunnPathObservation new];
    observation->object = self;
    observation->observer = observer;
    observation->observer_address = (__bridge void *)observer;
    observation->context = context;
    observation->path = [path copy];
    observation->options = options;
    observation->first = attach(self, path, observation, YES, [NSMutableSet set]);
    IdunnObservers *observers = observers_of(self, YES);
    os_unfair_lock_lock(&lock);
    [observers->observations addObject:observation];
    os_unfair_lock_unlock(&lock);
    if (options & NSKeyValueObservingOptionInitial) {
        tell(observation, NSKeyValueChangeSetting, nil, nil, options & NSKeyValueObservingOptionNew ? or_null([self valueForKeyPath:path]) : nil, NO);
    }
}

// The newest one goes first.
static void remove_observer(id object, void *observer, NSString *path, BOOL has_context, void *context) {
    IdunnObservers *observers = observers_of(object, NO);
    IdunnPathObservation *found = nil;
    os_unfair_lock_lock(&lock);
    for (NSUInteger i = observers ? observers->observations.count : 0; i && !found; i--) {
        IdunnPathObservation *observation = observers->observations[i - 1];
        if (observation->observer_address != observer || ![observation->path isEqual:path]) continue;
        if (has_context && observation->context != context) continue;
        found = observation;
        [observers->observations removeObjectAtIndex:i - 1];
    }
    os_unfair_lock_unlock(&lock);
    if (!found) {
        [NSException raise:NSRangeException format:@"Cannot remove an observer <%p> for the key path \"%@\" from <%@ %p> because it is not registered as an observer.",
                                                   observer, path, [object class], (__bridge void *)object];
    }
    detach(found->first);
    found->first = nil;
}
// An observer often removes itself while it is being deallocated.
- (void)removeObserver:(__unsafe_unretained id)observer forKeyPath:(NSString *)path {
    remove_observer(self, (__bridge void *)observer, path, NO, NULL);
}
- (void)removeObserver:(__unsafe_unretained id)observer forKeyPath:(NSString *)path context:(void *)context {
    remove_observer(self, (__bridge void *)observer, path, YES, context);
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    [NSException raise:NSInternalInconsistencyException
                format:@"%@: An -observeValueForKeyPath:ofObject:change:context: message was received but not handled.\nKey path: %@\nObserved object: %@", self, path, object];
}

- (void)willChangeValueForKey:(NSString *)key { will_change(self, key, NSKeyValueChangeSetting, nil); }
- (void)didChangeValueForKey:(NSString *)key { did_change(self, key); }
- (void)willChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key { will_change(self, key, kind, indexes); }
- (void)didChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key { did_change(self, key); }

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    SEL selector = class_method(self, @"automaticallyNotifiesObserversOf", key);
    return !selector || ((BOOL(*)(id, SEL))objc_msgSend)(self, selector);
}
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
    SEL selector = class_method(self, @"keyPathsForValuesAffecting", key);
    return selector ? ((id(*)(id, SEL))objc_msgSend)(self, selector) : [NSSet set];
}
@end

// Apple's pages say that these are not observable, only the objects in them.
#define NOT_OBSERVABLE                                                                             \
    -(void)addObserver : (id)observer forKeyPath : (NSString *)path options : (NSKeyValueObservingOptions)options context : (void *)context { \
        [NSException raise:NSInvalidArgumentException format:@"[<%s %p> addObserver:forKeyPath:options:context:] is not supported. Key path: %@", \
                                                             class_getName(object_getClass(self)), (__bridge void *)self, path]; \
    }
@implementation NSArray (Observing)
NOT_OBSERVABLE
- (void)addObserver:(id)observer toObjectsAtIndexes:(NSIndexSet *)indexes forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options
            context:(void *)context {
    for (id object in [self objectsAtIndexes:indexes]) [object addObserver:observer forKeyPath:path options:options context:context];
}
- (void)removeObserver:(__unsafe_unretained id)observer fromObjectsAtIndexes:(NSIndexSet *)indexes forKeyPath:(NSString *)path {
    for (id object in [self objectsAtIndexes:indexes]) [object removeObserver:observer forKeyPath:path];
}
- (void)removeObserver:(__unsafe_unretained id)observer fromObjectsAtIndexes:(NSIndexSet *)indexes forKeyPath:(NSString *)path context:(void *)context {
    for (id object in [self objectsAtIndexes:indexes]) [object removeObserver:observer forKeyPath:path context:context];
}
@end
@implementation NSSet (Observing)
NOT_OBSERVABLE
@end
@implementation NSOrderedSet (Observing)
NOT_OBSERVABLE
@end
