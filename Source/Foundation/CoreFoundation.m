// The first functions of CoreFoundation. Its objects are those of Foundation, as
// on macOS, so these only send messages.
#include "Foundation.h"

EXPORT const void *CFRetain(const void *object) { return (__bridge_retained const void *)(__bridge id)object; }
EXPORT void CFRelease(const void *object) { (void)(__bridge_transfer id)object; }

EXPORT NSInteger CFArrayGetCount(NSArray *array) { return (NSInteger)array.count; }
EXPORT const void *CFArrayGetValueAtIndex(NSArray *array, NSInteger index) {
    return (__bridge const void *)array[(NSUInteger)index];
}

EXPORT NSInteger CFStringGetLength(NSString *string) { return (NSInteger)string.length; }
// CoreFoundation has its own numbers for encodings.
EXPORT BOOL CFStringGetCString(NSString *string, char *text, NSInteger size, unsigned encoding) {
    enum { LATIN_1 = 0x201, ASCII = 0x600, UTF8 = 0x8000100 };
    NSStringEncoding known = encoding == UTF8 ? NSUTF8StringEncoding : encoding == ASCII ? NSASCIIStringEncoding
                             : encoding == LATIN_1 ? NSISOLatin1StringEncoding : 0;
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
