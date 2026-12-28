// The first functions of CoreFoundation. Its objects are those of Foundation, as
// on macOS, so these only send messages.
#include "Foundation.h"

EXPORT const void *CFRetain(const void *object) { return (__bridge_retained const void *)(__bridge id)object; }
EXPORT void CFRelease(const void *object) { (void)(__bridge_transfer id)object; }

// Type IDs are opaque. Use the public class for the whole family, including
// mutable and private subclasses. Booleans are separate from other numbers.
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
    return 0;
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
EXPORT const void *CFBundleGetIdentifier(NSBundle *bundle) { return (__bridge const void *)bundle.bundleIdentifier; }
EXPORT const void *CFBundleGetInfoDictionary(NSBundle *bundle) { return (__bridge const void *)bundle.infoDictionary; }
EXPORT const void *CFBundleGetValueForInfoDictionaryKey(NSBundle *bundle, NSString *key) {
    return (__bridge const void *)[bundle objectForInfoDictionaryKey:key];
}

// Programs ask whether it is at least that of an old version. This is more than all
// that Apple's documentation lists, but not a checked number of macOS 14.
EXPORT const double NSFoundationVersionNumber = 2048;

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
