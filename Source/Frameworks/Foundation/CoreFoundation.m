// The first functions of CoreFoundation. Its objects are those of Foundation, as
// on macOS, so these only send messages.
#include "Foundation.h"

EXPORT const void *CFRetain(const void *object) { return (__bridge_retained const void *)(__bridge id)object; }
EXPORT void CFRelease(const void *object) { (void)(__bridge_transfer id)object; }

// Type IDs are opaque. Use the public class for the whole family, including
// mutable and private subclasses. Booleans are separate from other numbers. The types of
// other frameworks have one class each, whose address is their ID.
#define BRIDGED_TYPES(X) \
    X(String) X(Number) X(Array) X(Dictionary) X(Set) X(Data) X(Date) \
    X(URL) X(UUID) X(Error) X(Null) X(CharacterSet) X(Locale)

#define TYPE_ID(name) \
    EXPORT NSUInteger CF##name##GetTypeID(void) { return (NSUInteger)(__bridge void *)[NS##name class]; }
BRIDGED_TYPES(TYPE_ID)
#undef TYPE_ID

EXPORT NSUInteger CFBooleanGetTypeID(void) {
    return (NSUInteger)(__bridge void *)object_getClass(@YES);
}
EXPORT NSUInteger CFGetTypeID(id object) {
    extern const void *const kCFBooleanTrue, *const kCFBooleanFalse;
    const void *value = (__bridge const void *)object;
    if (value == kCFBooleanTrue || value == kCFBooleanFalse) return CFBooleanGetTypeID();
#define MATCH(name) if ([object isKindOfClass:[NS##name class]]) return CF##name##GetTypeID();
    BRIDGED_TYPES(MATCH)
#undef MATCH
    return (NSUInteger)(__bridge void *)object_getClass(object);
}
#undef BRIDGED_TYPES

EXPORT NSInteger CFArrayGetCount(NSArray *array) { return (NSInteger)array.count; }
EXPORT const void *CFArrayGetValueAtIndex(NSArray *array, NSInteger index) {
    return (__bridge const void *)array[(NSUInteger)index];
}

EXPORT NSInteger CFStringGetLength(NSString *string) { return (NSInteger)string.length; }
// CoreFoundation has its own numbers for encodings.
static NSStringEncoding known_encoding(unsigned encoding) {
    switch (encoding) {
    case 0: return NSASCIIStringEncoding; // Mac Roman, of which only this half is there
    case 0x201: return NSISOLatin1StringEncoding;
    case 0x600: return NSASCIIStringEncoding;
    case 0x8000100: return NSUTF8StringEncoding;
    case 0x100: return NSUnicodeStringEncoding;
    case 0x10000100: return NSUTF16BigEndianStringEncoding;
    case 0x14000100: return NSUTF16LittleEndianStringEncoding;
    }
    return 0;
}
EXPORT BOOL CFStringGetCString(NSString *string, char *text, NSInteger size, unsigned encoding) {
    NSStringEncoding known = known_encoding(encoding);
    NSData *data = known ? [string dataUsingEncoding:known] : nil;
    if (!data || size <= 0 || data.length >= (NSUInteger)size) return NO;
    memcpy(text, data.bytes, data.length);
    text[data.length] = 0;
    return YES;
}
typedef struct { NSInteger location, length; } CFRange;
EXPORT NSInteger CFStringGetBytes(NSString *string, CFRange range, unsigned encoding, unsigned char replacement,
                                  BOOL external, unsigned char *buffer, NSInteger size, NSInteger *used) {
    enum { WITH_MARK = 2 }; // NSStringEncodingConversionExternalRepresentation
    NSStringEncoding known = known_encoding(encoding);
    NSUInteger at = (NSUInteger)range.location, end = at + (NSUInteger)range.length, count = 0, limit = (NSUInteger)size;
    while (known && at < end) {
        NSUInteger added = 0;
        NSRange rest;
        [string getBytes:buffer ? buffer + count : NULL maxLength:limit - count usedLength:&added encoding:known
                 options:external && !count ? WITH_MARK : 0 range:NSMakeRange(at, end - at) remainingRange:&rest];
        count += added;
        at = rest.location;
        if (at == end || !replacement || (buffer && count == limit)) break;
        // It stopped at a character that does not fit, or that the encoding lacks.
        NSUInteger length = [string characterAtIndex:at] >> 10 == 0xd800 >> 10 && at + 1 < end ? 2 : 1;
        if ([[string substringWithRange:NSMakeRange(at, length)] dataUsingEncoding:known]) break;
        if (buffer) buffer[count] = replacement;
        count++;
        at += length;
    }
    if (used) *used = (NSInteger)count;
    return (NSInteger)at - range.location;
}
EXPORT NSInteger CFStringGetMaximumSizeForEncoding(NSInteger length, unsigned encoding) {
    NSInteger each = 1;
    if (known_encoding(encoding) == NSUTF8StringEncoding) each = 3; // a UTF-16 unit
    if ((encoding & 0xfff) == 0x100 && known_encoding(encoding) != NSUTF8StringEncoding) each = 2;
    return length > __LONG_MAX__ / each ? -1 : length * each;
}

#define RETAINED(object) (__bridge_retained const void *)(object)
EXPORT unsigned long CFStringConvertEncodingToNSStringEncoding(unsigned encoding) {
    NSStringEncoding known = known_encoding(encoding);
    enum { ROMAN = 0, NS_ROMAN = 30, NS_MASK = 0x80000000 }; // CFStringUtilities.c
    return encoding == ROMAN ? NS_ROMAN : known ? known : NS_MASK | encoding;
}
EXPORT unsigned CFStringConvertIANACharSetNameToEncoding(NSString *name) {
    static const struct { const char *name; unsigned encoding; } names[] = {
        {"utf-8", 0x8000100},      {"us-ascii", 0x600},       {"iso-8859-1", 0x201},
        {"utf-16", 0x100},         {"utf-16be", 0x10000100},  {"utf-16le", 0x14000100},
    };
    const char *asked = name.lowercaseString.UTF8String;
    for (size_t i = 0; asked && i < sizeof names / sizeof *names; i++) {
        if (!strcmp(asked, names[i].name)) return names[i].encoding;
    }
    return 0xffffffff; // kCFStringEncodingInvalidId
}
EXPORT const void *CFStringCreateMutable(const void *allocator, NSInteger most) { return RETAINED([NSMutableString string]); }
EXPORT const void *CFStringCreateCopy(const void *allocator, NSString *string) { return RETAINED([string copy]); }
EXPORT const void *CFStringCreateMutableCopy(const void *allocator, NSInteger most, NSString *string) {
    return string ? RETAINED([string mutableCopy]) : NULL;
}
EXPORT const void *CFStringCreateWithSubstring(const void *allocator, NSString *string, CFRange range) {
    return RETAINED([string substringWithRange:NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length)]);
}
EXPORT const void *CFStringCreateWithCharacters(const void *allocator, const unichar *units, NSInteger count) {
    return RETAINED([NSString stringWithCharacters:units length:(NSUInteger)count]);
}
EXPORT const void *CFStringCreateWithCString(const void *allocator, const char *text, unsigned encoding) {
    NSStringEncoding known = known_encoding(encoding);
    return text && known ? RETAINED([[NSString alloc] initWithBytes:text length:strlen(text) encoding:known]) : NULL;
}
EXPORT const void *CFStringCreateWithFormat(const void *allocator, NSDictionary *options, NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *result = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    return RETAINED(result);
}
EXPORT void CFStringAppend(NSMutableString *string, NSString *added) { [string appendString:added]; }
EXPORT void CFStringUppercase(NSMutableString *string, NSLocale *locale) { [string setString:[string uppercaseStringWithLocale:locale]]; }
EXPORT void CFStringLowercase(NSMutableString *string, NSLocale *locale) { [string setString:[string lowercaseStringWithLocale:locale]]; }
EXPORT void CFStringCapitalize(NSMutableString *string, NSLocale *locale) { [string setString:[string capitalizedStringWithLocale:locale]]; }
EXPORT void CFStringAppendFormat(NSMutableString *string, NSDictionary *options, NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    [string appendString:[[NSString alloc] initWithFormat:format arguments:arguments]];
    va_end(arguments);
}
EXPORT unichar CFStringGetCharacterAtIndex(NSString *string, NSInteger index) { return [string characterAtIndex:(NSUInteger)index]; }
EXPORT BOOL CFStringHasPrefix(NSString *string, NSString *prefix) { return [string hasPrefix:prefix]; }
// Programs have to expect NULL here, and then copy the text (CFString.h).
EXPORT const char *CFStringGetCStringPtr(NSString *string, unsigned encoding) { return NULL; }

typedef struct { unsigned char bytes[16]; } CFUUIDBytes;
EXPORT const void *CFUUIDCreate(const void *allocator) { return (__bridge_retained const void *)[NSUUID UUID]; }
EXPORT const void *CFUUIDCreateFromUUIDBytes(const void *allocator, CFUUIDBytes from) {
    return (__bridge_retained const void *)[[NSUUID alloc] initWithUUIDBytes:from.bytes];
}
EXPORT const void *CFUUIDCreateFromString(const void *allocator, NSString *string) {
    return (__bridge_retained const void *)[[NSUUID alloc] initWithUUIDString:string];
}
EXPORT const void *CFUUIDCreateString(const void *allocator, NSUUID *uuid) {
    return (__bridge_retained const void *)uuid.UUIDString;
}
EXPORT CFUUIDBytes CFUUIDGetUUIDBytes(NSUUID *uuid) {
    CFUUIDBytes result = {0};
    [uuid getUUIDBytes:result.bytes];
    return result;
}

// ---- Bundles ----

#define KEY(name) EXPORT const void *const kCFBundle##name##Key = (__bridge const void *)@"CFBundle" #name;
KEY(Identifier) KEY(Version) KEY(Name) KEY(Executable) KEY(InfoDictionaryVersion) KEY(DevelopmentRegion) KEY(Localizations)
#undef KEY
EXPORT const void *CFBundleGetMainBundle(void) { return (__bridge const void *)[NSBundle mainBundle]; }
EXPORT const void *CFBundleCreate(const void *allocator, NSURL *url) {
    return (__bridge_retained const void *)[NSBundle bundleWithURL:url];
}
EXPORT const void *CFBundleCopyBundleURL(NSBundle *bundle) { return (__bridge_retained const void *)bundle.bundleURL; }
EXPORT const void *CFBundleCopyResourcesDirectoryURL(NSBundle *bundle) { return (__bridge_retained const void *)bundle.resourceURL; }
EXPORT const void *CFBundleCopyExecutableURL(NSBundle *bundle) { return (__bridge_retained const void *)bundle.executableURL; }
EXPORT const void *CFBundleCopyPrivateFrameworksURL(NSBundle *bundle) {
    return (__bridge_retained const void *)bundle.privateFrameworksURL;
}
EXPORT const void *CFBundleGetIdentifier(NSBundle *bundle) { return (__bridge const void *)bundle.bundleIdentifier; }
EXPORT const void *CFBundleGetInfoDictionary(NSBundle *bundle) { return (__bridge const void *)bundle.infoDictionary; }
EXPORT const void *CFBundleGetValueForInfoDictionaryKey(NSBundle *bundle, NSString *key) {
    return (__bridge const void *)[bundle objectForInfoDictionaryKey:key];
}

// Programs ask whether it is at least that of an old version. This is more than all
// that Apple's documentation lists, but not a checked number of macOS 14.
EXPORT const double NSFoundationVersionNumber = 2048, kCFCoreFoundationVersionNumber = 2048;

// A version such as 12.3.4b5 as a number: two digits, two single ones, the stage and the
// build (CFBundle.c). Zero if it does not look like that.
static unsigned version_number(NSString *text) {
    enum { LONGEST = 10, DEVELOPMENT = 0x20, ALPHA = 0x40, BETA = 0x60, RELEASE = 0x80 };
#define DIGIT(c) ((c) >= '0' && (c) <= '9')
    const char *at = text.UTF8String;
    unsigned digits[4] = {0}, stage = RELEASE, build = 0;
    if (!text.length || text.length > LONGEST) return 0;
    if (DIGIT(*at)) digits[1] = (unsigned)(*at++ - '0');
    if (at != text.UTF8String && DIGIT(*at)) {
        digits[0] = digits[1];
        digits[1] = (unsigned)(*at++ - '0');
    }
    for (int i = 2; i < 4 && *at == '.'; i++) {
        at++;
        if (!DIGIT(*at)) break;
        digits[i] = (unsigned)(*at++ - '0');
    }
    switch (*at) {
    case 0: break;
    case 'd': stage = DEVELOPMENT; break;
    case 'a': stage = ALPHA; break;
    case 'b': stage = BETA; break;
    case 'f': break;
    default: return 0;
    }
    if (*at) at++;
    for (int i = 0; i < 3 && DIGIT(*at); i++) build = build * 10 + (unsigned)(*at++ - '0');
    if (*at || build > 0xff) return 0;
    return digits[0] << 28 | digits[1] << 24 | digits[2] << 20 | digits[3] << 16 | stage << 8 | build;
#undef DIGIT
}
EXPORT unsigned CFBundleGetVersionNumber(NSBundle *bundle) {
    id version = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    if ([version isKindOfClass:[NSNumber class]]) return [version unsignedIntValue];
    return [version isKindOfClass:[NSString class]] ? version_number(version) : 0;
}

EXPORT const void *CFNotificationCenterGetLocalCenter(void) { return (__bridge const void *)[NSNotificationCenter defaultCenter]; }
// Programs do not reach each other here. Only what Idunn itself tells comes through it.
EXPORT const void *CFNotificationCenterGetDistributedCenter(void) {
    static NSNotificationCenter *center;
    @synchronized([NSNotificationCenter class]) {
        if (!center) center = [NSNotificationCenter new];
        return (__bridge const void *)center;
    }
}

// An observer of CFNotificationCenter is only an address, which these belong to.
@interface IdunnObserver : NSObject {
    @package
    NSNotificationCenter *center;
    const void *observer, *object;
    NSString *name;
    id token;
}
@end
@implementation IdunnObserver
@end
static NSMutableArray *observers(void) {
    static NSMutableArray *all;
    if (!all) all = [NSMutableArray array];
    return all;
}
EXPORT void CFNotificationCenterAddObserver(NSNotificationCenter *center, const void *observer,
                                            void (*call)(NSNotificationCenter *center, const void *observer, NSString *name,
                                                         const void *object, NSDictionary *info),
                                            NSString *name, const void *object, long suspended) {
    if (!center) return;
    IdunnObserver *new = [IdunnObserver new];
    new->center = center;
    new->observer = observer;
    new->object = object;
    new->name = [name copy];
    __unsafe_unretained NSNotificationCenter *from = center; // it has the block
    new->token = [center addObserverForName:name
                                     object:(__bridge id)object
                                      queue:nil
                                 usingBlock:^(NSNotification *notification) {
                                     call(from, observer, notification.name, (__bridge const void *)notification.object, notification.userInfo);
                                 }];
    @synchronized([IdunnObserver class]) {
        [observers() addObject:new];
    }
}
// Without a name or an object, those with any (this function's page).
EXPORT void CFNotificationCenterRemoveObserver(NSNotificationCenter *center, const void *observer, NSString *name, const void *object) {
    @synchronized([IdunnObserver class]) {
        NSMutableArray *all = observers();
        for (NSUInteger i = all.count; i-- > 0;) {
            IdunnObserver *old = all[i];
            if (old->center != center || old->observer != observer) continue;
            if ((name && ![name isEqual:old->name]) || (object && object != old->object)) continue;
            [center removeObserver:old->token];
            [all removeObjectAtIndex:i];
        }
    }
}
EXPORT void CFNotificationCenterRemoveEveryObserver(NSNotificationCenter *center, const void *observer) {
    CFNotificationCenterRemoveObserver(center, observer, nil, NULL);
}

// For the macro NSDictionaryOfVariableBindings, which passes the names of variables and their values.
EXPORT NSDictionary *_NSDictionaryOfVariableBindings(NSString *names, id first, ...) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    va_list values;
    va_start(values, first);
    NSArray *parts = [names componentsSeparatedByString:@","];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *name = [parts[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [result setObject:i ? va_arg(values, id) : first forKey:name];
    }
    va_end(values);
    return result;
}

EXPORT NSUInteger CFHash(NSObject *object) { return object.hash; }
EXPORT BOOL CFEqual(NSObject *left, NSObject *right) { return left == right || [left isEqual:right]; }
EXPORT const void *CFCopyDescription(NSObject *object) {
    return (__bridge_retained const void *)(object ? object.description : nil);
}
EXPORT double CFAbsoluteTimeGetCurrent(void) { return [NSDate date].timeIntervalSinceReferenceDate; }
// Memory always comes from malloc, so these are only names. CFBase.h: the default is NULL.
EXPORT const void *const kCFAllocatorDefault = NULL;
#define ALLOCATOR(name) EXPORT const void *const kCFAllocator##name = (__bridge const void *)@"kCFAllocator" #name;
ALLOCATOR(SystemDefault)
ALLOCATOR(Malloc)
ALLOCATOR(MallocZone)
ALLOCATOR(Null)
ALLOCATOR(UseContext)
#undef ALLOCATOR

EXPORT const void *CFAllocatorGetDefault(void) { return kCFAllocatorSystemDefault; }
// Whether memory that the program hands over has to be freed. NULL is the default allocator.
static BOOL frees(const void *allocator) { return allocator != kCFAllocatorNull; }
EXPORT const void *CFStringCreateWithBytesNoCopy(const void *allocator, const unsigned char *bytes, NSInteger size, unsigned encoding,
                                                 BOOL external, const void *deallocator) {
    NSStringEncoding known = known_encoding(encoding);
    NSString *result = known ? [[NSString alloc] initWithBytes:bytes length:(NSUInteger)size encoding:known] : nil;
    if (result && frees(deallocator)) free((void *)bytes);
    return RETAINED(result);
}
EXPORT const double kCFAbsoluteTimeIntervalSince1970 = 978307200;

// ---- Data ----

EXPORT const void *CFDataCreateMutable(const void *allocator, NSInteger most) { return RETAINED([NSMutableData new]); }
EXPORT const void *CFDataCreateWithBytesNoCopy(const void *allocator, const unsigned char *bytes, NSInteger size, const void *deallocator) {
    return RETAINED([[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)size freeWhenDone:frees(deallocator)]);
}
EXPORT const void *CFDataCreateCopy(const void *allocator, NSData *data) { return data ? RETAINED([data copy]) : NULL; }
EXPORT NSInteger CFDataGetLength(NSData *data) { return (NSInteger)data.length; }
EXPORT const void *CFDataGetBytePtr(NSData *data) { return data.bytes; }
EXPORT void *CFDataGetMutableBytePtr(NSMutableData *data) { return data.mutableBytes; }
EXPORT void CFDataSetLength(NSMutableData *data, NSInteger length) { [data setLength:(NSUInteger)length]; }

// ---- Numbers ----

EXPORT BOOL CFNumberIsFloatType(NSNumber *number) { return *number.objCType == 'f' || *number.objCType == 'd'; }
// The types of CFNumber.h. The names of C types come after those with a fixed size.
#define NUMBER_TYPES(X)                                                                                          \
    X(1, int8_t, Char) X(2, int16_t, Short) X(3, int32_t, Int) X(4, int64_t, LongLong) X(5, float, Float)        \
    X(6, double, Double) X(7, char, Char) X(8, short, Short) X(9, int, Int) X(10, long, Long)                    \
    X(11, long long, LongLong) X(12, float, Float) X(13, double, Double) X(14, long, Long) X(15, long, Long)     \
    X(16, double, Double)
EXPORT const void *CFNumberCreate(const void *allocator, NSInteger type, const void *value) {
    switch (type) {
#define CREATE(number, c_type, name) case number: return RETAINED([NSNumber numberWith##name:*(const c_type *)value]);
        NUMBER_TYPES(CREATE)
#undef CREATE
    }
    return NULL;
}
// Stores what fits, and says whether it is still the same number (CFNumber.c).
EXPORT BOOL CFNumberGetValue(NSNumber *number, NSInteger type, void *value) {
    double real = number.doubleValue;
    long long whole = number.longLongValue;
    BOOL is_real = CFNumberIsFloatType(number), is_large = !is_real && whole < 0 && real > 0;
    switch (type) {
#define GET(number, c_type, name)                                                                                \
    case number: {                                                                                               \
        BOOL as_real = is_real || (is_large && (c_type)0.5 != 0);                                                \
        c_type found = !as_real ? (c_type)whole : (c_type)0.5 != 0 ? (c_type)real : (c_type)(long long)real;     \
        if (value) memcpy(value, &found, sizeof found);                                                          \
        if (as_real) return (double)found == real;                                                               \
        /* Small numbers without a sign are let through for old programs. */                                     \
        return (long long)found == whole || (sizeof found < 4 && !(whole >> (8 * sizeof found) % 64));           \
    }
        NUMBER_TYPES(GET)
#undef GET
    }
    return NO;
}

// ---- Arrays and dictionaries ----

// Collections hold objects here, so only the callbacks for objects can be used. With
// others the program gets NULL, as when a collection cannot be made.
static const void *retain_value(const void *allocator, const void *value) { return CFRetain(value); }
static void release_value(const void *allocator, const void *value) { CFRelease(value); }
struct callbacks {
    NSInteger version;
    const void *(*retain)(const void *allocator, const void *value);
    void (*release)(const void *allocator, const void *value);
    const void *(*describe)(NSObject *value);
    BOOL (*equal)(NSObject *left, NSObject *right);
};
struct key_callbacks {
    struct callbacks value;
    NSUInteger (*hash)(NSObject *value);
};
#define FOR_OBJECTS {0, retain_value, release_value, CFCopyDescription, CFEqual}
EXPORT const struct callbacks kCFTypeArrayCallBacks = FOR_OBJECTS, kCFTypeDictionaryValueCallBacks = FOR_OBJECTS;
EXPORT const struct key_callbacks kCFTypeDictionaryKeyCallBacks = {FOR_OBJECTS, CFHash};
// Those for keys begin with the same fields.
static BOOL are_objects(const struct callbacks *callbacks) {
    return callbacks && callbacks->retain == retain_value && callbacks->release == release_value && callbacks->equal == CFEqual;
}

EXPORT const void *CFArrayCreate(const void *allocator, const void **values, NSInteger count, const struct callbacks *callbacks) {
    if (!are_objects(callbacks)) return NULL;
    return RETAINED([NSArray arrayWithObjects:(const id *)(const void *)values count:(NSUInteger)count]);
}
EXPORT const void *CFArrayCreateMutable(const void *allocator, NSInteger most, const struct callbacks *callbacks) {
    return are_objects(callbacks) ? RETAINED([NSMutableArray array]) : NULL;
}
EXPORT void CFArrayAppendValue(NSMutableArray *array, const void *value) { [array addObject:(__bridge id)value]; }
EXPORT void CFArrayApplyFunction(NSArray *array, CFRange range, void (*call)(const void *value, void *context), void *context) {
    for (NSInteger i = 0; i < range.length; i++) call(CFArrayGetValueAtIndex(array, range.location + i), context);
}

EXPORT const void *CFDictionaryCreate(const void *allocator, const void **keys, const void **values, NSInteger count,
                                      const struct key_callbacks *for_keys, const struct callbacks *for_values) {
    if (!are_objects((const struct callbacks *)for_keys) || !are_objects(for_values)) return NULL;
    return RETAINED([NSDictionary dictionaryWithObjects:(const id *)(const void *)values
                                                forKeys:(const id *)(const void *)keys
                                                  count:(NSUInteger)count]);
}
EXPORT const void *CFDictionaryCreateMutable(const void *allocator, NSInteger most, const struct key_callbacks *for_keys,
                                             const struct callbacks *for_values) {
    return are_objects((const struct callbacks *)for_keys) && are_objects(for_values) ? RETAINED([NSMutableDictionary dictionary]) : NULL;
}
EXPORT NSInteger CFDictionaryGetCount(NSDictionary *dictionary) { return (NSInteger)dictionary.count; }
EXPORT const void *CFDictionaryGetValue(NSDictionary *dictionary, const void *key) {
    return key ? (__bridge const void *)[dictionary objectForKey:(__bridge id)key] : NULL;
}
EXPORT BOOL CFDictionaryContainsKey(NSDictionary *dictionary, const void *key) { return CFDictionaryGetValue(dictionary, key) != NULL; }
EXPORT BOOL CFDictionaryGetValueIfPresent(NSDictionary *dictionary, const void *key, const void **value) {
    const void *found = CFDictionaryGetValue(dictionary, key);
    if (found && value) *value = found;
    return found != NULL;
}
EXPORT void CFDictionarySetValue(NSMutableDictionary *dictionary, const void *key, const void *value) {
    [dictionary setObject:(__bridge id)value forKey:(__bridge id)key];
}
EXPORT void CFDictionaryApplyFunction(NSDictionary *dictionary, void (*call)(const void *key, const void *value, void *context), void *context) {
    for (id key in dictionary) call((__bridge const void *)key, CFDictionaryGetValue(dictionary, (__bridge const void *)key), context);
}

EXPORT const void *CFErrorCopyDescription(NSError *error) { return RETAINED(error.localizedDescription); }
EXPORT const void *CFErrorGetDomain(NSError *error) { return (__bridge const void *)error.domain; }
EXPORT NSInteger CFErrorGetCode(NSError *error) { return error.code; }
EXPORT const void *CFErrorCopyUserInfo(NSError *error) { return (__bridge_retained const void *)error.userInfo; }

EXPORT void CFSetGetValues(NSSet *set, const void **values) {
    for (id object in set) *values++ = (__bridge const void *)object;
}

EXPORT const void *CFStringCreateWithBytes(const void *allocator, const unsigned char *bytes, NSInteger size,
                                           unsigned encoding, BOOL external) {
    NSStringEncoding known = known_encoding(encoding);
    if (!known) return NULL;
    return (__bridge_retained const void *)[[NSString alloc] initWithBytes:bytes length:(NSUInteger)size encoding:known];
}

EXPORT const void *CFURLCreateStringByAddingPercentEscapes(const void *allocator, NSString *string, NSString *kept, NSString *added,
                                                           unsigned encoding) {
    NSStringEncoding known = known_encoding(encoding);
    return string && known ? (__bridge_retained const void *)idunn_add_escapes(string, kept, added, known) : NULL;
}
EXPORT const void *CFURLCreateStringByReplacingPercentEscapesUsingEncoding(const void *allocator, NSString *string, NSString *kept,
                                                                           unsigned encoding) {
    NSStringEncoding known = known_encoding(encoding);
    if (!string || !known) return NULL;
    return (__bridge_retained const void *)(kept ? idunn_replace_escapes(string, kept, known) : [string copy]);
}
EXPORT const void *CFURLCreateStringByReplacingPercentEscapes(const void *allocator, NSString *string, NSString *kept) {
    return CFURLCreateStringByReplacingPercentEscapesUsingEncoding(allocator, string, kept, 0x8000100);
}

// Whether a URL has the form of RFC 1808 (CFURL.h): after a scheme comes a slash.
EXPORT BOOL CFURLCanBeDecomposed(NSURL *url) { return !url.scheme || [url.absoluteURL.resourceSpecifier hasPrefix:@"/"]; }
EXPORT const void *CFURLCreateWithFileSystemPath(const void *allocator, NSString *path, NSInteger style, BOOL is_directory) {
    enum { POSIX_STYLE };
    return path.length && style == POSIX_STYLE ? RETAINED([NSURL fileURLWithPath:path isDirectory:is_directory]) : NULL;
}
EXPORT BOOL CFURLGetFileSystemRepresentation(NSURL *url, BOOL resolves, unsigned char *buffer, NSInteger size) {
    const char *path = (resolves ? url.path : url.relativePath).fileSystemRepresentation;
    if (!path || size <= 0 || strlen(path) >= (size_t)size) return NO;
    memcpy(buffer, path, strlen(path) + 1);
    return YES;
}

// Memory pages have 16 KB on Apple's processors.
enum { PAGE = 16384 };
EXPORT NSUInteger NSPageSize(void) { return PAGE; }
EXPORT NSUInteger NSRoundDownToMultipleOfPageSize(NSUInteger size) { return size / PAGE * PAGE; }
EXPORT NSUInteger NSRoundUpToMultipleOfPageSize(NSUInteger size) { return (size + PAGE - 1) / PAGE * PAGE; }
EXPORT void NSCopyMemoryPages(const void *from, void *to, NSUInteger size) { memmove(to, from, size); }

// The allowed characters of the parts of a URL, for Swift's library.
#define ALLOWED(part)                                                                              \
    EXPORT const void *_CFURLComponentsGetURL##part##AllowedCharacterSet(void) {                   \
        return (__bridge const void *)[NSCharacterSet URL##part##AllowedCharacterSet];             \
    }
ALLOWED(User)
ALLOWED(Password)
ALLOWED(Host)
ALLOWED(Path)
ALLOWED(Query)
ALLOWED(Fragment)
