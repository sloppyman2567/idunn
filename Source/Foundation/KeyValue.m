// Reading and setting values by their names, as "Accessor Search Patterns" and the other parts
// of Apple's Key-Value Coding Programming Guide say.
#include "Foundation.h"

typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
Method class_getInstanceMethod(Class class, SEL name);
const char *method_getTypeEncoding(Method method);
Ivar class_getInstanceVariable(Class class, const char *name);
const char *ivar_getTypeEncoding(Ivar ivar);
ptrdiff_t ivar_getOffset(Ivar ivar);
id object_getIvar(id object, Ivar ivar);
void object_setIvarWithStrongDefault(id object, Ivar ivar, id value);

// ---- Names ----

NSString *idunn_capitalized(NSString *key) {
    if (!key.length) return key;
    unichar first = [key characterAtIndex:0];
    if (first >= 'a' && first <= 'z') first -= 32;
    return [NSString stringWithFormat:@"%C%@", first, [key substringFromIndex:1]];
}
// The method whose name has the key in the place of %@, if the object has it.
static SEL accessor(id object, NSString *pattern, NSString *key) {
    SEL selector = sel_registerName([pattern stringByReplacingOccurrencesOfString:@"%@" withString:key].UTF8String);
    return class_getInstanceMethod(object_getClass(object), selector) ? selector : NULL;
}
static Ivar variable(id object, NSString *key) {
    if (![[object class] accessInstanceVariablesDirectly]) return NULL;
    NSString *large = idunn_capitalized(key);
    NSString *names[] = {[@"_" stringByAppendingString:key], [@"_is" stringByAppendingString:large], key, [@"is" stringByAppendingString:large]};
    for (int i = 0; i < 4; i++) {
        Ivar ivar = class_getInstanceVariable(object_getClass(object), names[i].UTF8String);
        if (ivar) return ivar;
    }
    return NULL;
}
// The type of a variable names its members, which @encode does not.
static NSString *plain_type(const char *types) {
    NSArray *parts = [[NSString stringWithUTF8String:types] componentsSeparatedByString:@"\""];
    NSMutableString *plain = [NSMutableString string];
    for (NSUInteger i = 0; i < parts.count; i += 2) [plain appendString:parts[i]];
    return plain;
}

// ---- Values that are no objects ----

#define NUMBERS(NUMBER)                                                                            \
    NUMBER('B', BOOL, Bool, bool)                                                                  \
    NUMBER('c', char, Char, char)                                                                  \
    NUMBER('C', unsigned char, UnsignedChar, unsignedChar)                                         \
    NUMBER('s', short, Short, short)                                                               \
    NUMBER('S', unsigned short, UnsignedShort, unsignedShort)                                      \
    NUMBER('i', int, Int, int)                                                                     \
    NUMBER('I', unsigned, UnsignedInt, unsignedInt)                                                \
    NUMBER('l', int, Int, int)                                                                     \
    NUMBER('L', unsigned, UnsignedInt, unsignedInt)                                                \
    NUMBER('q', long long, LongLong, longLong)                                                     \
    NUMBER('Q', unsigned long long, UnsignedLongLong, unsignedLongLong)                            \
    NUMBER('f', float, Float, float)                                                               \
    NUMBER('d', double, Double, double)

// The object for a result or variable of this type.
static id box(const char *types, const void *value) {
    switch (*types) {
#define BOX(letter, type, name, getter)                                                            \
    case letter: return [NSNumber numberWith##name:*(const type *)value];
        NUMBERS(BOX)
#undef BOX
    case '@':
    case '#': return *(const __unsafe_unretained id *)value;
    case '{': return [NSValue valueWithBytes:value objCType:plain_type(types).UTF8String];
    }
    return nil;
}
// The other way round. Returns NO if the value does not fit the type.
static BOOL unbox(const char *types, id object, void *value) {
    switch (*types) {
#define UNBOX(letter, type, name, getter)                                                          \
    case letter: *(type *)value = [object getter##Value]; return YES;
        NUMBERS(UNBOX)
#undef UNBOX
    case '{':
        if (![object isKindOfClass:[NSValue class]] || ![plain_type(types) isEqual:[NSString stringWithUTF8String:[object objCType]]]) return NO;
        [object getValue:value];
        return YES;
    }
    return NO;
}
static void does_not_fit(id object, NSString *key, id value) {
    [NSException raise:NSInvalidArgumentException format:@"The value %@ does not have the type of %@'s %@", value, [object class], key];
}

// ---- Collections behind methods ----

@interface IdunnKeyArray : NSArray {
    @public
    id source;
    SEL count, object, objects;
}
@end
@implementation IdunnKeyArray
- (NSUInteger)count { return ((NSUInteger(*)(id, SEL))objc_msgSend)(source, count); }
- (id)objectAtIndex:(NSUInteger)index {
    if (object) return ((id(*)(id, SEL, NSUInteger))objc_msgSend)(source, object, index);
    return [((NSArray * (*)(id, SEL, NSIndexSet *)) objc_msgSend)(source, objects, [NSIndexSet indexSetWithIndex:index]) firstObject];
}
@end
@interface IdunnKeySet : NSSet {
    @public
    id source;
    SEL count, enumerator, member;
}
@end
@implementation IdunnKeySet
- (NSUInteger)count { return ((NSUInteger(*)(id, SEL))objc_msgSend)(source, count); }
- (id)member:(id)object { return ((id(*)(id, SEL, id))objc_msgSend)(source, member, object); }
- (NSEnumerator *)objectEnumerator { return ((id(*)(id, SEL))objc_msgSend)(source, enumerator); }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    if (!state->state) {
        __autoreleasing NSEnumerator *all = self.objectEnumerator; // the loop uses it until its end
        state->extra[0] = (unsigned long)(__bridge void *)all;
    }
    return [(__bridge NSEnumerator *)(void *)state->extra[0] countByEnumeratingWithState:state objects:buffer count:size];
}
@end

@interface IdunnKeyMutableArray : NSMutableArray {
    @public
    id source;
    NSString *key;
    SEL insert_one, insert_many, remove_one, remove_many, replace_one;
}
@end
@implementation IdunnKeyMutableArray
- (NSArray *)current { return [source valueForKey:key]; }
- (NSUInteger)count { return self.current.count; }
- (id)objectAtIndex:(NSUInteger)index { return [self.current objectAtIndex:index]; }
// Without methods for single objects the property gets a new array each time.
- (void)change:(void (^)(NSMutableArray *array))change {
    NSMutableArray *array = [NSMutableArray arrayWithArray:self.current];
    change(array);
    [source setValue:array forKey:key];
}
- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    if (insert_one) ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(source, insert_one, object, index);
    else if (insert_many) ((void (*)(id, SEL, id, id))objc_msgSend)(source, insert_many, @[ object ], [NSIndexSet indexSetWithIndex:index]);
    else [self change:^(NSMutableArray *array) { [array insertObject:object atIndex:index]; }];
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    if (remove_one) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(source, remove_one, index);
    else if (remove_many) ((void (*)(id, SEL, id))objc_msgSend)(source, remove_many, [NSIndexSet indexSetWithIndex:index]);
    else [self change:^(NSMutableArray *array) { [array removeObjectAtIndex:index]; }];
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    if (replace_one) {
        ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(source, replace_one, index, object);
    } else if (remove_one || remove_many) {
        [self removeObjectAtIndex:index];
        [self insertObject:object atIndex:index];
    } else {
        [self change:^(NSMutableArray *array) { [array replaceObjectAtIndex:index withObject:object]; }];
    }
}
@end

// ---- Reading ----

@implementation NSObject (NSKeyValueCoding)
+ (BOOL)accessInstanceVariablesDirectly { return YES; }

static id call_getter(id object, SEL selector) {
    const char *types = method_getTypeEncoding(class_getInstanceMethod(object_getClass(object), selector));
    while (*types && strchr("rnNoORVA", *types)) types++;
    if (*types == '@' || *types == '#') return ((id(*)(id, SEL))objc_msgSend)(object, selector);
    if (*types == 'f') {
        float value = ((float (*)(id, SEL))objc_msgSend)(object, selector);
        return box(types, &value);
    }
    if (*types == 'd') {
        double value = ((double (*)(id, SEL))objc_msgSend)(object, selector);
        return box(types, &value);
    }
    if (*types == '{') {
        NSMethodSignature *signature = [object methodSignatureForSelector:selector];
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        _Alignas(16) char value[signature.methodReturnLength + 1];
        invocation.selector = selector;
        [invocation invokeWithTarget:object];
        [invocation getReturnValue:value];
        return box(signature.methodReturnType, value);
    }
    // Every other number is in the low bytes of x0.
    unsigned long long value = ((unsigned long long (*)(id, SEL))objc_msgSend)(object, selector);
    return box(types, &value);
}

- (id)valueForKey:(NSString *)key {
    if (!key.length) return [self valueForUndefinedKey:key];
    NSString *large = idunn_capitalized(key);
    NSString *getters[] = {[@"get" stringByAppendingString:large], key, [@"is" stringByAppendingString:large], [@"_" stringByAppendingString:key]};
    for (int i = 0; i < 4; i++) {
        SEL selector = accessor(self, getters[i], key);
        if (selector && *method_getTypeEncoding(class_getInstanceMethod(object_getClass(self), selector)) != 'v') return call_getter(self, selector);
    }
    SEL count = accessor(self, @"countOf%@", large), object = accessor(self, @"objectIn%@AtIndex:", large), objects = accessor(self, @"%@AtIndexes:", key);
    if (count && (object || objects)) {
        IdunnKeyArray *array = [IdunnKeyArray new];
        array->source = self;
        array->count = count;
        array->object = object;
        array->objects = objects;
        return array;
    }
    SEL enumerator = accessor(self, @"enumeratorOf%@", large), member = accessor(self, @"memberOf%@:", large);
    if (count && enumerator && member) {
        IdunnKeySet *set = [IdunnKeySet new];
        set->source = self;
        set->count = count;
        set->enumerator = enumerator;
        set->member = member;
        return set;
    }
    Ivar ivar = variable(self, key);
    if (!ivar) return [self valueForUndefinedKey:key];
    const char *types = ivar_getTypeEncoding(ivar);
    if (*types == '@') return object_getIvar(self, ivar);
    return box(types, (const char *)(__bridge void *)self + ivar_getOffset(ivar));
}
- (id)valueForKeyPath:(NSString *)path {
    NSRange dot = [path rangeOfString:@"."];
    if (!dot.length) return [self valueForKey:path];
    return [[self valueForKey:[path substringToIndex:dot.location]] valueForKeyPath:[path substringFromIndex:NSMaxRange(dot)]];
}
- (id)valueForUndefinedKey:(NSString *)key {
    [NSException raise:NSUndefinedKeyException format:@"[%@ valueForUndefinedKey:]: this class has no value for the key %@.", self, key];
    return nil;
}
- (NSDictionary *)dictionaryWithValuesForKeys:(NSArray *)keys {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = [self valueForKey:key];
        values[key] = value ? value : [NSNull null];
    }
    return [values copy];
}
- (NSMutableArray *)mutableArrayValueForKey:(NSString *)key {
    IdunnKeyMutableArray *array = [IdunnKeyMutableArray new];
    NSString *large = idunn_capitalized(key);
    array->source = self;
    array->key = [key copy];
    SEL insert_one = accessor(self, @"insertObject:in%@AtIndex:", large), insert_many = accessor(self, @"insert%@:atIndexes:", large);
    SEL remove_one = accessor(self, @"removeObjectFrom%@AtIndex:", large), remove_many = accessor(self, @"remove%@AtIndexes:", large);
    if ((insert_one || insert_many) && (remove_one || remove_many)) {
        array->insert_one = insert_one;
        array->insert_many = insert_many;
        array->remove_one = remove_one;
        array->remove_many = remove_many;
        array->replace_one = accessor(self, @"replaceObjectIn%@AtIndex:withObject:", large);
    }
    return array;
}

// ---- Setting ----

- (void)setValue:(id)value forKey:(NSString *)key {
    if (!key.length) return [self setValue:value forUndefinedKey:key];
    NSString *large = idunn_capitalized(key);
    SEL setter = accessor(self, @"set%@:", large);
    if (!setter) setter = accessor(self, @"_set%@:", large);
    if (setter) {
        NSMethodSignature *signature = [self methodSignatureForSelector:setter];
        const char *types = [signature getArgumentTypeAtIndex:2];
        if (*types == '@' || *types == '#') return ((void (*)(id, SEL, id))objc_msgSend)(self, setter, value);
        if (!value) return [self setNilValueForKey:key];
        NSUInteger size = 0;
        NSGetSizeAndAlignment(types, &size, NULL);
        _Alignas(16) char bytes[size + 8];
        if (!unbox(types, value, bytes)) does_not_fit(self, key, value);
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.selector = setter;
        [invocation setArgument:bytes atIndex:2];
        [invocation invokeWithTarget:self];
        return;
    }
    Ivar ivar = variable(self, key);
    if (!ivar) return [self setValue:value forUndefinedKey:key];
    const char *types = ivar_getTypeEncoding(ivar);
    if (*types != '@' && !value) return [self setNilValueForKey:key];
    // Here nobody else tells the observers.
    BOOL tells = [[self class] automaticallyNotifiesObserversForKey:key];
    if (tells) [self willChangeValueForKey:key];
    BOOL fits = YES;
    if (*types == '@') object_setIvarWithStrongDefault(self, ivar, value);
    else fits = unbox(types, value, (char *)(__bridge void *)self + ivar_getOffset(ivar));
    if (tells) [self didChangeValueForKey:key];
    if (!fits) does_not_fit(self, key, value);
}
- (void)setValue:(id)value forKeyPath:(NSString *)path {
    NSRange dot = [path rangeOfString:@"." options:NSBackwardsSearch];
    if (!dot.length) return [self setValue:value forKey:path];
    [[self valueForKeyPath:[path substringToIndex:dot.location]] setValue:value forKey:[path substringFromIndex:NSMaxRange(dot)]];
}
- (void)setValuesForKeysWithDictionary:(NSDictionary *)values {
    for (NSString *key in values) {
        id value = values[key];
        [self setValue:value == [NSNull null] ? nil : value forKey:key];
    }
}
- (void)setNilValueForKey:(NSString *)key {
    [NSException raise:NSInvalidArgumentException format:@"[%@ setNilValueForKey]: could not set nil as the value for the key %@.", self, key];
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
    [NSException raise:NSUndefinedKeyException format:@"[%@ setValue:forUndefinedKey:]: this class has no value for the key %@.", self, key];
}
- (BOOL)validateValue:(id *)value forKey:(NSString *)key error:(NSError **)error {
    SEL selector = accessor(self, @"validate%@:error:", idunn_capitalized(key));
    return !selector || ((BOOL(*)(id, SEL, id *, NSError **))objc_msgSend)(self, selector, value, error);
}
- (BOOL)validateValue:(id *)value forKeyPath:(NSString *)path error:(NSError **)error {
    NSRange dot = [path rangeOfString:@"." options:NSBackwardsSearch];
    if (!dot.length) return [self validateValue:value forKey:path error:error];
    id object = [self valueForKeyPath:[path substringToIndex:dot.location]];
    return [object validateValue:value forKey:[path substringFromIndex:NSMaxRange(dot)] error:error];
}
@end
NSString *const NSUndefinedKeyException = @"NSUnknownKeyException";

// ---- The operators of key paths ----

static id operate(id collection, NSString *path) {
    NSRange dot = [path rangeOfString:@"."];
    NSString *operator = dot.length ? [path substringToIndex:dot.location] : path, *right = dot.length ? [path substringFromIndex:NSMaxRange(dot)] : nil;
    if ([operator isEqual:@"@count"]) return @([collection count]);
    BOOL is_sum = [operator isEqual:@"@sum"], is_max = [operator isEqual:@"@max"];
    BOOL skips = is_sum || is_max || [operator isEqual:@"@avg"] || [operator isEqual:@"@min"];
    BOOL is_union = [operator isEqual:@"@unionOfObjects"], is_distinct = [operator isEqual:@"@distinctUnionOfObjects"];
    NSMutableArray *values = [NSMutableArray array];
    for (id object in skips || is_union || is_distinct ? collection : nil) {
        id value = right ? [object valueForKeyPath:right] : object;
        // The operators that return arrays throw if a value is missing.
        if (!skips || (value && value != [NSNull null])) [values addObject:value];
    }
    if (is_sum || [operator isEqual:@"@avg"]) {
        double sum = 0;
        for (id value in values) sum += [value doubleValue]; // a missing one counts as 0
        NSUInteger count = [collection count];
        return @(is_sum || !count ? sum : sum / (double)count);
    }
    if (is_max || [operator isEqual:@"@min"]) {
        id best = nil;
        for (id value in values) {
            if (!best || [value compare:best] == (is_max ? NSOrderedDescending : NSOrderedAscending)) best = value;
        }
        return best;
    }
    if (is_union) return [values copy];
    if (is_distinct) return [NSSet setWithArray:values].allObjects;
    // The others are for collections of collections.
    BOOL is_plain = [operator isEqual:@"@unionOfArrays"], is_sets = [operator isEqual:@"@distinctUnionOfSets"];
    if (!is_plain && !is_sets && ![operator isEqual:@"@distinctUnionOfArrays"]) return [collection valueForKey:operator];
    NSMutableArray *all = [NSMutableArray array];
    for (id inner in collection) {
        for (id object in inner) {
            [all addObject:right ? [object valueForKeyPath:right] : object];
        }
    }
    return is_plain ? [all copy] : is_sets ? (id)[NSSet setWithArray:all] : [NSSet setWithArray:all].allObjects;
}

#define OPERATORS                                                                                  \
    -(id)valueForKeyPath : (NSString *)path { return [path hasPrefix:@"@"] ? operate(self, path) : [super valueForKeyPath:path]; } \
    -(void)setValue : (id)value forKey : (NSString *)key {                                         \
        for (id object in self) [object setValue:value forKey:key];                                \
    }
@implementation NSArray (KeyValue)
OPERATORS
@end
@implementation NSSet (KeyValue)
OPERATORS
@end
@implementation NSOrderedSet (KeyValue)
OPERATORS
@end
