// NSKeyedUnarchiver. Archives can come from anywhere, so every type and number in them is
// checked. See Archiver.m for the layout.
#include "Archive.h"

@implementation NSKeyedUnarchiver {
    NSArray *objects;
    NSMutableArray *scopes, *allowed;
    NSMutableDictionary *decoded; // the objects that are ready, by number
    NSMutableDictionary *found;   // classes, by number
    NSMutableDictionary *names;
    BOOL is_strict; // the next object has to be of an allowed class, even a plain one
    BOOL has_started, is_finished;
}
@synthesize requiresSecureCoding = _requiresSecureCoding, decodingFailurePolicy = _decodingFailurePolicy;
static NSMutableDictionary *all_names; // for every unarchiver

// Returns NO if this is no archive.
- (BOOL)read:(NSData *)data {
    NSDictionary *archive = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
    if (![archive isKindOfClass:[NSDictionary class]]) return NO;
    NSNumber *version = archive[@"$version"];
    NSDictionary *top = archive[@"$top"];
    objects = archive[@"$objects"];
    BOOL is_archive = [version isKindOfClass:[NSNumber class]] && version.longLongValue == IDUNN_ARCHIVE_VERSION &&
                      [top isKindOfClass:[NSDictionary class]] && [objects isKindOfClass:[NSArray class]];
    if (!is_archive) return NO;
    allowed = [NSMutableArray array];
    decoded = [NSMutableDictionary dictionary];
    found = [NSMutableDictionary dictionary];
    names = [NSMutableDictionary dictionary];
    scopes = [NSMutableArray array];
    [self open:top];
    return YES;
}
- (void)open:(NSDictionary *)values {
    IdunnScope *scope = [IdunnScope new];
    scope->values = (NSMutableDictionary *)values; // only read
    [scopes addObject:scope];
}
- (instancetype)initForReadingFromData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _requiresSecureCoding = YES;
    _decodingFailurePolicy = NSDecodingFailurePolicySetErrorAndReturn;
    if ([self read:data]) return self;
    NSDictionary *info = @{NSDebugDescriptionErrorKey : @"The data is no archive."};
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSCoderReadCorruptError userInfo:info];
    return nil;
}
- (instancetype)initForReadingWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    if (![self read:data]) [NSException raise:NSInvalidArgumentException format:@"the data is no archive"];
    return self;
}
- (BOOL)allowsKeyedCoding {
    return YES;
}
- (void)setRequiresSecureCoding:(BOOL)is_secure {
    // An object must not turn it off for those in it.
    if (_requiresSecureCoding && !is_secure && has_started) {
        [NSException raise:NSInvalidUnarchiveOperationException format:@"secure coding stays on"];
    }
    _requiresSecureCoding = is_secure;
}
- (NSSet *)allowedClasses {
    return allowed.lastObject;
}

// ---- Classes ----

+ (void)setClass:(Class)class forClassName:(NSString *)name {
    @synchronized([NSKeyedUnarchiver class]) {
        if (!all_names) all_names = [NSMutableDictionary dictionary];
        all_names[name] = class;
    }
}
+ (Class)classForClassName:(NSString *)name {
    @synchronized([NSKeyedUnarchiver class]) {
        return all_names[name];
    }
}
- (void)setClass:(Class)class forClassName:(NSString *)name {
    names[name] = class;
}
- (Class)classForClassName:(NSString *)name {
    return names[name];
}
- (id)objectAt:(IdunnReference *)reference {
    return [reference isKindOfClass:[IdunnReference class]] && reference.number < objects.count ? objects[reference.number] : nil;
}
static NSArray *texts_in(id list) {
    NSMutableArray *result = [NSMutableArray array];
    for (id text in [list isKindOfClass:[NSArray class]] ? list : @[]) {
        if ([text isKindOfClass:[NSString class]]) [result addObject:text];
    }
    return result;
}
- (Class)classAt:(IdunnReference *)reference {
    NSDictionary *entry = [self objectAt:reference];
    NSString *name = [entry isKindOfClass:[NSDictionary class]] ? entry[@"$classname"] : nil;
    if (![name isKindOfClass:[NSString class]]) {
        [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"an object has no class"];
        return nil;
    }
    Class class = found[@(reference.number)];
    if (class) return class;
    class = [self classForClassName:name];
    if (!class) class = [NSKeyedUnarchiver classForClassName:name];
    if (!class) class = NSClassFromString(name);
    for (NSString *hint in class ? @[] : texts_in(entry[@"$classhints"])) {
        if ((class = NSClassFromString(hint))) break;
    }
    id<NSKeyedUnarchiverDelegate> delegate = self.delegate;
    if (!class && [delegate respondsToSelector:@selector(unarchiver:cannotDecodeObjectOfClassName:originalClasses:)]) {
        class = [delegate unarchiver:self cannotDecodeObjectOfClassName:name originalClasses:texts_in(entry[@"$classes"])];
    }
    if (!class) {
        [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"there is no class named %@", name];
        return nil;
    }
    class = [class classForKeyedUnarchiver];
    found[@(reference.number)] = class;
    return class;
}

static BOOL is_one_of(Class class, NSSet *others) {
    for (Class other in others) {
        if ([class isSubclassOfClass:other]) return YES;
    }
    return NO;
}
// Types of property lists may be inside an object though nobody named them. Apple's own
// lets them pass and warns ("allowed unarchiving safe plist type").
- (BOOL)allows:(Class)class strictly:(BOOL)strictly {
    if (!_requiresSecureCoding || is_one_of(class, self.allowedClasses)) return YES;
    NSArray *plain = @[ [NSString class], [NSNumber class], [NSData class], [NSDate class], [NSArray class], [NSDictionary class] ];
    if (!strictly && is_one_of(class, [NSSet setWithArray:plain])) return YES;
    [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"an object is of the class %@, which is not allowed here", class];
    return NO;
}

// ---- Objects ----

- (id)value:(NSString *)key {
    if (is_finished) [NSException raise:NSInvalidUnarchiveOperationException format:@"the unarchiver is finished"];
    has_started = YES;
    IdunnScope *scope = scopes.lastObject;
    return self.error ? nil : scope->values[key];
}
- (id)idunnValueForKey:(NSString *)key {
    if (!key) [NSException raise:NSInvalidArgumentException format:@"the key is nil"];
    return [self value:idunn_archive_key(key)];
}
- (NSString *)nextKey {
    IdunnScope *scope = scopes.lastObject;
    return [NSString stringWithFormat:@"$%lu", scope->next++];
}

- (id)decode:(IdunnReference *)reference {
    BOOL strictly = is_strict;
    is_strict = NO;
    if (!reference || self.error) return nil;
    id entry = [self objectAt:reference];
    if (!entry) {
        [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"%@ is no object of the archive", reference];
        return nil;
    }
    if ([entry isKindOfClass:[NSString class]] && [entry isEqualToString:@"$null"]) return nil;
    NSNumber *number = @(reference.number);
    BOOL is_object = [entry isKindOfClass:[NSDictionary class]];
    Class class = is_object ? [self classAt:entry[@"$class"]] : [entry classForCoder];
    if (!class || ![self allows:class strictly:strictly]) return nil;
    id result = decoded[number];
    if (result) return result;
    result = entry;
    if (is_object) {
        BOOL is_secure = [class respondsToSelector:@selector(supportsSecureCoding)] && [class supportsSecureCoding];
        if (![class instancesRespondToSelector:@selector(initWithCoder:)] || (_requiresSecureCoding && !is_secure)) {
            [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException
                     format:@"the class %@ has no %@coding", class, _requiresSecureCoding ? @"secure " : @""];
            return nil;
        }
        [self open:entry];
        @try {
            result = [class alloc];
            decoded[number] = result; // for objects in it that lead back to it
            result = [result initWithCoder:self];
            result = [result awakeAfterUsingCoder:self];
        } @finally {
            [scopes removeLastObject];
            [decoded removeObjectForKey:number];
        }
        if (self.error) return nil;
    }
    id<NSKeyedUnarchiverDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(unarchiver:didDecodeObject:)]) {
        id other = [delegate unarchiver:self didDecodeObject:result];
        if (other != result && [delegate respondsToSelector:@selector(unarchiver:willReplaceObject:withObject:)]) {
            [delegate unarchiver:self willReplaceObject:result withObject:other];
        }
        result = other;
    }
    if (result) decoded[number] = result;
    return result;
}
- (NSArray *)idunnDecodeObjectsForKey:(NSString *)key {
    NSArray *references = [self idunnValueForKey:key];
    if (!references && !self.error) return @[];
    if (![references isKindOfClass:[NSArray class]]) {
        [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"the value for %@ is no list", key];
        return nil;
    }
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:references.count];
    for (id reference in references) {
        id object = [self decode:reference];
        if (self.error) return nil;
        if (object) [result addObject:object];
    }
    return result;
}
- (id)decodeObjectForKey:(NSString *)key {
    return [self decode:[self idunnValueForKey:key]];
}
- (id)decodeObject {
    return [self decode:[self value:[self nextKey]]];
}
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key {
    IdunnReference *reference = [self idunnValueForKey:key];
    if (!reference) return nil;
    [allowed addObject:classes ? classes : [NSSet set]];
    is_strict = YES;
    @try {
        return [self decode:reference];
    } @finally {
        is_strict = NO;
        [allowed removeLastObject];
    }
}

// ---- Values ----

- (BOOL)containsValueForKey:(NSString *)key {
    return [self idunnValueForKey:key] != nil;
}
// Whole numbers and others do not turn into each other, as Apple's page says.
- (NSNumber *)numberForKey:(NSString *)key isReal:(BOOL)is_real {
    NSNumber *number = [self idunnValueForKey:key];
    if (!number) return nil;
    BOOL is_number = [number isKindOfClass:[NSNumber class]];
    if (is_number && (*number.objCType == 'd' || *number.objCType == 'f') == is_real) return number;
    [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException
             format:@"the value for %@ is no %@", key, is_real ? @"real number" : @"whole number"];
    return nil;
}
- (BOOL)decodeBoolForKey:(NSString *)key {
    return [self numberForKey:key isReal:NO].boolValue;
}
- (long long)decodeInt64ForKey:(NSString *)key {
    NSNumber *number = [self numberForKey:key isReal:NO];
    if (!number || *number.objCType != 'Q' || number.unsignedLongLongValue <= __LONG_LONG_MAX__) return number.longLongValue;
    [self idunnFail:NSCoderReadCorruptError exception:NSRangeException format:@"the value for %@ is too large", key];
    return 0;
}
- (int)decodeInt32ForKey:(NSString *)key {
    long long value = [self decodeInt64ForKey:key];
    if (value == (int)value) return (int)value;
    [self idunnFail:NSCoderReadCorruptError exception:NSRangeException format:@"the value for %@ is too large", key];
    return 0;
}
- (double)decodeDoubleForKey:(NSString *)key {
    return [self numberForKey:key isReal:YES].doubleValue;
}
- (float)decodeFloatForKey:(NSString *)key {
    return [self numberForKey:key isReal:YES].floatValue;
}
// The bytes live as long as the unarchiver.
- (const unsigned char *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)length {
    NSData *data = [self idunnValueForKey:key];
    if (data && ![data isKindOfClass:[NSData class]]) {
        [self idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"the value for %@ has no bytes", key];
        data = nil;
    }
    if (length) *length = data.length;
    return data.bytes;
}

// ---- The whole ----

- (void)finishDecoding {
    if (is_finished) return;
    id<NSKeyedUnarchiverDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(unarchiverWillFinish:)]) [delegate unarchiverWillFinish:self];
    is_finished = YES;
    if ([delegate respondsToSelector:@selector(unarchiverDidFinish:)]) [delegate unarchiverDidFinish:self];
}
+ (id)unarchivedObjectOfClass:(Class)class fromData:(NSData *)data error:(NSError **)error {
    return [self unarchivedObjectOfClasses:class ? [NSSet setWithObject:class] : nil fromData:data error:error];
}
+ (id)unarchivedObjectOfClasses:(NSSet *)classes fromData:(NSData *)data error:(NSError **)error {
    NSKeyedUnarchiver *unarchiver = [[self alloc] initForReadingFromData:data error:error];
    id result = [unarchiver decodeTopLevelObjectOfClasses:classes forKey:NSKeyedArchiveRootObjectKey error:error];
    [unarchiver finishDecoding];
    return result;
}
+ (id)unarchiveObjectWithData:(NSData *)data {
    NSKeyedUnarchiver *unarchiver = [[self alloc] initForReadingWithData:data];
    id result = [unarchiver decodeObjectForKey:NSKeyedArchiveRootObjectKey];
    [unarchiver finishDecoding];
    return result;
}
+ (id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)error {
    NSKeyedUnarchiver *unarchiver = [[self alloc] initForReadingFromData:data error:error];
    unarchiver.requiresSecureCoding = NO;
    return [unarchiver decodeTopLevelObjectForKey:NSKeyedArchiveRootObjectKey error:error];
}
+ (id)unarchiveObjectWithFile:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [self unarchiveObjectWithData:data] : nil;
}
@end
