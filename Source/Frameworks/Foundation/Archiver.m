// NSKeyedArchiver. An archive is a property list: `$objects` has every object once, and
// objects hold numbers of others. Archives that a Mac wrote show the layout; they are
// among the tests of swift-corelibs-foundation.
#include "Archive.h"

NSString *const NSKeyedArchiveRootObjectKey = @"root";

@implementation NSKeyedArchiver {
    NSMutableData *target;
    NSMutableArray *objects, *scopes;
    NSMapTable *numbers;                  // of objects, by address
    NSMapTable *replacements;             // what to write instead of an object
    NSMutableIndexSet *written;           // the others only have a number yet
    NSMutableDictionary *texts, *classes; // numbers of equal texts, and of classes
    NSMutableDictionary *names;
    BOOL is_finished;
}
@synthesize requiresSecureCoding = _requiresSecureCoding, outputFormat = _outputFormat;
static NSMutableDictionary *all_names; // for every archiver

- (instancetype)initForWritingWithMutableData:(NSMutableData *)data {
    if (!data) [NSException raise:NSInvalidArgumentException format:@"the data is nil"];
    if (!(self = [super init])) return nil;
    target = data;
    _outputFormat = NSPropertyListBinaryFormat_v1_0;
    objects = [NSMutableArray arrayWithObject:@"$null"];
    scopes = [NSMutableArray arrayWithObject:[IdunnScope new]];
    numbers = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:0 capacity:0];
    replacements = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:0 capacity:0];
    written = [NSMutableIndexSet new];
    texts = [NSMutableDictionary dictionary];
    classes = [NSMutableDictionary dictionary];
    names = [NSMutableDictionary dictionary];
    return self;
}
- (instancetype)init {
    return [self initForWritingWithMutableData:[NSMutableData data]];
}
- (instancetype)initRequiringSecureCoding:(BOOL)is_secure {
    if ((self = [self init])) _requiresSecureCoding = is_secure;
    return self;
}
- (BOOL)allowsKeyedCoding {
    return YES;
}
- (void)setOutputFormat:(NSPropertyListFormat)format {
    if (format != NSPropertyListBinaryFormat_v1_0 && format != NSPropertyListXMLFormat_v1_0) {
        [NSException raise:NSInvalidArgumentException format:@"the format %lu cannot be written", (unsigned long)format];
    }
    _outputFormat = format;
}

// ---- Names of classes ----

+ (void)setClassName:(NSString *)name forClass:(Class)class {
    @synchronized([NSKeyedArchiver class]) {
        if (!all_names) all_names = [NSMutableDictionary dictionary];
        all_names[NSStringFromClass(class)] = name;
    }
}
+ (NSString *)classNameForClass:(Class)class {
    @synchronized([NSKeyedArchiver class]) {
        return all_names[NSStringFromClass(class)];
    }
}
- (void)setClassName:(NSString *)name forClass:(Class)class {
    names[NSStringFromClass(class)] = name;
}
- (NSString *)classNameForClass:(Class)class {
    return names[NSStringFromClass(class)];
}
- (IdunnReference *)referenceToClass:(Class)class {
    NSString *name = NSStringFromClass(class), *other = [self classNameForClass:class];
    if (classes[name]) return classes[name];
    if (!other) other = [NSKeyedArchiver classNameForClass:class];
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"$classname"] = other ? other : name;
    if (!other || [other isEqualToString:name]) {
        NSMutableArray *line = [NSMutableArray array];
        for (Class at = class; at; at = [at superclass]) [line addObject:NSStringFromClass(at)];
        entry[@"$classes"] = line;
        NSArray *hints = [class classFallbacksForKeyedArchiver];
        if (hints.count) entry[@"$classhints"] = hints;
    }
    [objects addObject:entry];
    return classes[name] = [IdunnReference referenceWithNumber:(unsigned)objects.count - 1];
}

// ---- Objects ----

// The object may be replaced once by itself and once by the delegate.
- (id)replacementOf:(id)object {
    id result = [replacements objectForKey:object];
    if (result) return result == [NSNull null] && object != result ? nil : result;
    result = [object replacementObjectForKeyedArchiver:self];
    id<NSKeyedArchiverDelegate> delegate = self.delegate;
    if (result && [delegate respondsToSelector:@selector(archiver:willEncodeObject:)]) result = [delegate archiver:self willEncodeObject:result];
    if (result != object && [delegate respondsToSelector:@selector(archiver:willReplaceObject:withObject:)]) {
        [delegate archiver:self willReplaceObject:object withObject:result];
    }
    [replacements setObject:result ? result : [NSNull null] forKey:object];
    return result;
}
- (IdunnReference *)newReference {
    [objects addObject:@"$null"]; // until it is written
    return [IdunnReference referenceWithNumber:(unsigned)objects.count - 1];
}
// An object that is only wanted if something else has it keeps its number, and stands
// for nil if nothing comes.
- (IdunnReference *)referenceTo:(id)object isConditional:(BOOL)is_conditional {
    if (is_finished) [NSException raise:NSInvalidArchiveOperationException format:@"the archive is finished"];
    if (object) object = [self replacementOf:object];
    if (!object) return [IdunnReference referenceWithNumber:0];
    Class class = [object classForKeyedArchiver];
    // These are values of a property list. The text "$null" would mean nil.
    BOOL is_text = class == [NSString class] && ![object isEqualToString:@"$null"];
    BOOL is_plain = is_text || class == [NSNumber class] || class == [NSData class];
    IdunnReference *reference = is_text ? texts[object] : [numbers objectForKey:object];
    if (!reference) {
        reference = [self newReference];
        if (is_text) texts[object] = reference;
        else [numbers setObject:reference forKey:object];
    }
    if (is_conditional || [written containsIndex:reference.number]) return reference;
    [written addIndex:reference.number];
    if (self.requiresSecureCoding && !([class respondsToSelector:@selector(supportsSecureCoding)] && [class supportsSecureCoding])) {
        [NSException raise:NSInvalidArchiveOperationException format:@"%@ has no secure coding", class];
    }
    if (is_plain) {
        objects[reference.number] = [object copy];
    } else {
        if (![object respondsToSelector:@selector(encodeWithCoder:)]) {
            [NSException raise:NSInvalidArgumentException format:@"-[%@ encodeWithCoder:]: unrecognized selector sent to instance %p", class, (__bridge void *)object];
        }
        IdunnScope *scope = [IdunnScope new];
        [scopes addObject:scope];
        [object encodeWithCoder:self];
        scope->values[@"$class"] = [self referenceToClass:class];
        [scopes removeLastObject];
        objects[reference.number] = scope->values;
    }
    id<NSKeyedArchiverDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(archiver:didEncodeObject:)]) [delegate archiver:self didEncodeObject:object];
    return reference;
}

- (void)idunnSetValue:(id)value forKey:(NSString *)key {
    if (is_finished) [NSException raise:NSInvalidArchiveOperationException format:@"the archive is finished"];
    if (!key) [NSException raise:NSInvalidArgumentException format:@"the key is nil"];
    IdunnScope *scope = scopes.lastObject;
    scope->values[idunn_archive_key(key)] = value;
}
- (void)idunnEncodeObjects:(NSArray *)list forKey:(NSString *)key {
    NSMutableArray *references = [NSMutableArray array];
    for (id object in list) [references addObject:[self referenceTo:object isConditional:NO]];
    [self idunnSetValue:references forKey:key];
}
- (void)encodeObject:(id)object forKey:(NSString *)key {
    [self idunnSetValue:[self referenceTo:object isConditional:NO] forKey:key];
}
- (void)encodeConditionalObject:(id)object forKey:(NSString *)key {
    [self idunnSetValue:[self referenceTo:object isConditional:YES] forKey:key];
}
// Values without a key are "$0", "$1" and so on.
- (void)addValue:(id)value {
    IdunnScope *scope = scopes.lastObject;
    scope->values[[NSString stringWithFormat:@"$%lu", scope->next++]] = value;
}
- (void)encodeObject:(id)object {
    [self addValue:[self referenceTo:object isConditional:NO]];
}
- (void)encodeConditionalObject:(id)object {
    [self addValue:[self referenceTo:object isConditional:YES]];
}

#define ENCODE(Name, type)                                                                                             \
    -(void)encode##Name : (type)value forKey : (NSString *)key {                                                       \
        [self idunnSetValue:@(value) forKey:key];                                                                      \
    }
ENCODE(Int32, int)
ENCODE(Int64, long long)
ENCODE(Float, float)
ENCODE(Double, double)
#undef ENCODE
- (void)encodeBool:(BOOL)value forKey:(NSString *)key {
    [self idunnSetValue:[NSNumber numberWithBool:value] forKey:key];
}
- (void)encodeBytes:(const unsigned char *)bytes length:(NSUInteger)length forKey:(NSString *)key {
    [self idunnSetValue:[NSData dataWithBytes:bytes length:length] forKey:key];
}

// ---- The whole ----

- (void)finishEncoding {
    if (is_finished) return;
    id<NSKeyedArchiverDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(archiverWillFinish:)]) [delegate archiverWillFinish:self];
    is_finished = YES;
    IdunnScope *top = scopes.firstObject;
    NSDictionary *archive = @{
        @"$archiver" : NSStringFromClass([self class]),
        @"$version" : @(IDUNN_ARCHIVE_VERSION),
        @"$objects" : objects,
        @"$top" : top->values,
    };
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:archive format:_outputFormat options:0 error:&error];
    if (!data) [NSException raise:NSInvalidArchiveOperationException format:@"%@", error.localizedDescription];
    [target appendData:data];
    if ([delegate respondsToSelector:@selector(archiverDidFinish:)]) [delegate archiverDidFinish:self];
}
- (NSData *)encodedData {
    [self finishEncoding];
    return target;
}
+ (NSData *)archivedDataWithRootObject:(id)object {
    NSKeyedArchiver *archiver = [self new];
    [archiver encodeObject:object forKey:NSKeyedArchiveRootObjectKey];
    return [archiver.encodedData copy];
}
+ (NSData *)archivedDataWithRootObject:(id)object requiringSecureCoding:(BOOL)is_secure error:(NSError **)error {
    NSKeyedArchiver *archiver = [[self alloc] initRequiringSecureCoding:is_secure];
    @try {
        [archiver encodeObject:object forKey:NSKeyedArchiveRootObjectKey];
        return [archiver.encodedData copy];
    } @catch (NSException *exception) {
        NSString *reason = exception.reason ? exception.reason : exception.name;
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSCoderInvalidValueError userInfo:@{NSDebugDescriptionErrorKey : reason}];
        return nil;
    }
}
+ (BOOL)archiveRootObject:(id)object toFile:(NSString *)path {
    return [[self archivedDataWithRootObject:object] writeToFile:path atomically:YES];
}
@end
