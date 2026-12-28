// The first functions of CoreFoundation. Its objects are those of Foundation, as
// on macOS, so these only send messages.
#include "Foundation.h"

EXPORT const void *CFRetain(const void *object) { return (__bridge_retained const void *)(__bridge id)object; }
EXPORT void CFRelease(const void *object) { (void)(__bridge_transfer id)object; }

// Type IDs are opaque. Use the public class for the whole family, including
// mutable and private subclasses. Booleans are separate from other numbers.
#define BRIDGED_TYPES(X) \
    X(String) X(Number) X(Array) X(Dictionary) X(Set) X(Data) X(Date) \
    X(URL) X(UUID) X(Error) X(Null) X(CharacterSet)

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

EXPORT const void *CFLocaleCopyPreferredLanguages(void) {
    NSArray *languages = idunn_languages();
    return (__bridge_retained const void *)(languages.count ? languages : @[@"en"]);
}

// Nothing is stored, so no key has a value.
EXPORT const void *const kCFPreferencesAnyApplication = (__bridge const void *)@"kCFPreferencesAnyApplication";
EXPORT const void *const kCFPreferencesCurrentApplication = (__bridge const void *)@"kCFPreferencesCurrentApplication";
EXPORT BOOL CFPreferencesGetAppBooleanValue(NSString *key, NSString *application, BOOL *exists) {
    if (exists) *exists = NO;
    return NO;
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
EXPORT const void *const kCFAllocatorSystemDefault; // no allocator is different here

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
