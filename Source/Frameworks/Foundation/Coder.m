// NSCoder. A program's own coder answers the methods that it needs.
#include "Archive.h"

NSString *const NSInvalidArchiveOperationException = @"NSInvalidArchiveOperationException";
NSString *const NSInvalidUnarchiveOperationException = @"NSInvalidUnarchiveOperationException";

@implementation IdunnScope
- (instancetype)init {
    if ((self = [super init])) values = [NSMutableDictionary dictionary];
    return self;
}
@end

@implementation NSCoder {
    NSError *failure;
}
static __attribute__((noreturn)) void missing(NSCoder *coder, SEL selector) {
    [NSException raise:NSInvalidArgumentException format:@"-[%@ %@] is not there", [coder class], NSStringFromSelector(selector)];
    __builtin_unreachable();
}
#define ENCODE(selector, ...)                                                                                          \
    -(void)selector __VA_ARGS__ {                                                                                      \
        missing(self, _cmd);                                                                                          \
    }
#define DECODE(type, selector, ...)                                                                                    \
    -(type)selector __VA_ARGS__ {                                                                                      \
        missing(self, _cmd);                                                                                          \
    }
ENCODE(encodeObject, : (id)object)
ENCODE(encodeObject, : (id)object forKey : (NSString *)key)
ENCODE(encodeConditionalObject, : (id)object forKey : (NSString *)key)
ENCODE(encodeValueOfObjCType, : (const char *)type at : (const void *)value)
ENCODE(encodeBool, : (BOOL)value forKey : (NSString *)key)
ENCODE(encodeInt32, : (int)value forKey : (NSString *)key)
ENCODE(encodeInt64, : (long long)value forKey : (NSString *)key)
ENCODE(encodeFloat, : (float)value forKey : (NSString *)key)
ENCODE(encodeDouble, : (double)value forKey : (NSString *)key)
ENCODE(encodeBytes, : (const unsigned char *)bytes length : (NSUInteger)length forKey : (NSString *)key)
DECODE(id, decodeObject)
DECODE(id, decodeObjectForKey, : (NSString *)key)
DECODE(BOOL, containsValueForKey, : (NSString *)key)
DECODE(BOOL, decodeBoolForKey, : (NSString *)key)
DECODE(int, decodeInt32ForKey, : (NSString *)key)
DECODE(long long, decodeInt64ForKey, : (NSString *)key)
DECODE(float, decodeFloatForKey, : (NSString *)key)
DECODE(double, decodeDoubleForKey, : (NSString *)key)
DECODE(const unsigned char *, decodeBytesForKey, : (NSString *)key returnedLength : (NSUInteger *)length)
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value {
    missing(self, _cmd);
}
#undef ENCODE
#undef DECODE

// These lead to the ones above.
- (void)encodeRootObject:(id)object {
    [self encodeObject:object];
}
- (void)encodeConditionalObject:(id)object {
    [self encodeObject:object];
}
- (void)encodeInt:(int)value forKey:(NSString *)key {
    [self encodeInt32:value forKey:key];
}
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key {
    [self encodeInt64:value forKey:key];
}
- (int)decodeIntForKey:(NSString *)key {
    return [self decodeInt32ForKey:key];
}
- (NSInteger)decodeIntegerForKey:(NSString *)key {
    return [self decodeInt64ForKey:key];
}
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key {
    return [self decodeObjectForKey:key];
}
- (id)decodeObjectOfClass:(Class)class forKey:(NSString *)key {
    return [self decodeObjectOfClasses:class ? [NSSet setWithObject:class] : nil forKey:key];
}
- (id)decodePropertyListForKey:(NSString *)key {
    NSArray *classes = @[ [NSArray class], [NSDictionary class], [NSString class], [NSData class], [NSDate class], [NSNumber class] ];
    return [self decodeObjectOfClasses:[NSSet setWithArray:classes] forKey:key];
}
// The top level gives a mistake to the caller, whatever the policy is.
- (id)idunnTopLevel:(NSError **)error decode:(id (^)(void))decode {
    NSError *reason = nil;
    id result = nil;
    @try {
        result = decode();
        reason = self.error;
    } @catch (NSException *exception) {
        reason = [NSError errorWithDomain:NSCocoaErrorDomain
                                     code:NSCoderReadCorruptError
                                 userInfo:@{NSDebugDescriptionErrorKey : exception.reason ? exception.reason : exception.name}];
    }
    if (reason && error) *error = reason;
    return reason ? nil : result;
}
- (id)decodeTopLevelObjectAndReturnError:(NSError **)error {
    return [self idunnTopLevel:error decode:^{ return [self decodeObject]; }];
}
- (id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)error {
    return [self idunnTopLevel:error decode:^{ return [self decodeObjectForKey:key]; }];
}
- (id)decodeTopLevelObjectOfClass:(Class)class forKey:(NSString *)key error:(NSError **)error {
    return [self idunnTopLevel:error decode:^{ return [self decodeObjectOfClass:class forKey:key]; }];
}
- (id)decodeTopLevelObjectOfClasses:(NSSet *)classes forKey:(NSString *)key error:(NSError **)error {
    return [self idunnTopLevel:error decode:^{ return [self decodeObjectOfClasses:classes forKey:key]; }];
}

- (unsigned)systemVersion {
    return 2000; // as in NSKeyedArchiver.swift of swift-corelibs-foundation
}
- (BOOL)allowsKeyedCoding {
    return NO;
}
- (BOOL)requiresSecureCoding {
    return NO;
}
- (NSSet *)allowedClasses {
    return nil;
}
- (NSDecodingFailurePolicy)decodingFailurePolicy {
    return NSDecodingFailurePolicyRaiseException;
}
- (NSError *)error {
    return failure;
}
- (void)failWithError:(NSError *)error {
    if (self.decodingFailurePolicy == NSDecodingFailurePolicyRaiseException) {
        NSString *reason = error.userInfo[NSDebugDescriptionErrorKey];
        [NSException raise:NSInvalidUnarchiveOperationException format:@"%@", reason ? reason : error.localizedDescription];
    }
    if (!failure) failure = error; // the first one counts
}
- (void)idunnFail:(NSInteger)code exception:(NSString *)name format:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    NSString *reason = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    if (self.decodingFailurePolicy == NSDecodingFailurePolicyRaiseException) [NSException raise:name format:@"%@", reason];
    [self failWithError:[NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSDebugDescriptionErrorKey : reason}]];
}

// A coder that is no archive has no place for values, so they are objects there.
- (void)idunnSetValue:(id)value forKey:(NSString *)key {
    [self encodeObject:value forKey:key];
}
- (id)idunnValueForKey:(NSString *)key {
    return [self decodeObjectForKey:key];
}
- (void)idunnEncodeObjects:(NSArray *)objects forKey:(NSString *)key {
    NSUInteger index = 0;
    for (id object in objects) [self encodeObject:object forKey:[key stringByAppendingFormat:@".%lu", index++]];
}
- (NSArray *)idunnDecodeObjectsForKey:(NSString *)key {
    NSMutableArray *result = [NSMutableArray array];
    for (id object; (object = [self decodeObjectForKey:[key stringByAppendingFormat:@".%lu", result.count]]);) [result addObject:object];
    return self.error ? nil : result;
}
@end
