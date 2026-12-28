// Idunn's Foundation: strings, collections, values, errors, URLs, files and
// property lists. Expected values are those of Apple's documentation and, for
// URLs, of RFC 3986. The first argument is an empty folder to work in.
// Returns 42, or 1 after printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
long getxattr(const char *path, const char *name, void *value, size_t size, unsigned position, int options);
int setxattr(const char *path, const char *name, const void *value, size_t size, unsigned position, int options);
long listxattr(const char *path, char *names, size_t size, int options);
int removexattr(const char *path, const char *name, int options);
long fgetxattr(int fd, const char *name, void *value, size_t size, unsigned position, int options);
int open(const char *path, int flags, ...);
int close(int fd);
char *getcwd(char *buffer, size_t size);
void *dlopen(const char *path, int mode);
void *dlsym(void *library, const char *name);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)
#define CHECK_TEXT(value, expected)                                                                \
    do {                                                                                           \
        NSString *got = value;                                                                     \
        if (![got isEqualToString:expected]) {                                                     \
            printf("line %d: %s\n", __LINE__, got ? got.UTF8String : "nil");                       \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)
// The name of the exception that `statement` throws.
#define THROWN(statement)                                                                          \
    ({                                                                                             \
        NSString *name = nil;                                                                      \
        @try {                                                                                     \
            statement;                                                                             \
        } @catch (NSException * exception) {                                                       \
            name = exception.name;                                                                 \
        }                                                                                          \
        name;                                                                                      \
    })

NSUInteger CFGetTypeID(id object), CFStringGetTypeID(void), CFNumberGetTypeID(void), CFBooleanGetTypeID(void);
NSUInteger CFStringHashNSString(NSString *string);
NSUInteger CFStringHashCString(const unsigned char *bytes, NSInteger length);

typedef struct { unsigned char bytes[16]; } CFUUIDBytes;
id CFUUIDCreate(void *) __attribute__((ns_returns_retained)), CFUUIDCreateFromUUIDBytes(void *, CFUUIDBytes) __attribute__((ns_returns_retained));
id CFUUIDCreateFromString(void *, NSString *) __attribute__((ns_returns_retained)), CFUUIDCreateString(void *, id) __attribute__((ns_returns_retained));
CFUUIDBytes CFUUIDGetUUIDBytes(id);
typedef struct { NSInteger location, length; } CFRange;
NSInteger CFStringGetBytes(NSString *, CFRange, unsigned, unsigned char, BOOL, unsigned char *, NSInteger, NSInteger *);
NSInteger CFStringGetMaximumSizeForEncoding(NSInteger, unsigned);
id CFLocaleGetValue(NSLocale *, NSString *), CFLocaleGetIdentifier(NSLocale *);
extern NSString *const kCFLocaleCountryCode, *const kCFBundleVersionKey, *const kCFBundleIdentifierKey;

static BOOL check_locales(void) {
    enum { ROMAN = 0, ASCII = 0x600, UTF8 = 0x8000100, UTF16 = 0x100 };
    NSLocale *locale = [NSLocale localeWithLocaleIdentifier:@"zh-hant_tw"];
    CHECK_TEXT(locale.localeIdentifier, @"zh_Hant_TW");
    CHECK_TEXT(CFLocaleGetIdentifier(locale), @"zh_Hant_TW");
    CHECK_TEXT(locale.scriptCode, @"Hant");
    CHECK_TEXT(CFLocaleGetValue(locale, kCFLocaleCountryCode), @"TW");
    CHECK_TEXT([locale objectForKey:NSLocaleLanguageCode], @"zh");
    CHECK([locale isEqual:[[NSLocale alloc] initWithLocaleIdentifier:@"zh_Hant_TW@calendar=buddhist"]] && !locale.currencyCode);
    locale = [NSLocale localeWithLocaleIdentifier:@"es_419"];
    CHECK([locale.countryCode isEqualToString:@"419"] && !locale.scriptCode && !locale.variantCode);
    CHECK([NSLocale currentLocale].languageCode.length && [NSLocale preferredLanguages].count);

    CHECK_TEXT(kCFBundleVersionKey, @"CFBundleVersion");
    CHECK_TEXT(kCFBundleIdentifierKey, @"CFBundleIdentifier");
    unsigned char bytes[8] = "#######";
    NSInteger used = -1;
    CHECK(CFStringGetBytes(@"en", (CFRange){0, 2}, ROMAN, 0, NO, NULL, 0, &used) == 2 && used == 2);
    CHECK(CFStringGetBytes(@"abcdef", (CFRange){1, 5}, ASCII, 0, NO, bytes, 3, &used) == 3 && used == 3 && !memcmp(bytes, "bcd#", 4));
    // It stops at what the encoding does not have, or puts another character there.
    CHECK(CFStringGetBytes(@"aé😀b", (CFRange){0, 5}, ASCII, 0, NO, bytes, 7, &used) == 1 && used == 1);
    CHECK(CFStringGetBytes(@"aé😀b", (CFRange){0, 5}, ASCII, '-', NO, bytes, 7, &used) == 5 && used == 4 && !memcmp(bytes, "a--b#", 5));
    CHECK(CFStringGetBytes(@"é😀", (CFRange){0, 3}, UTF8, '-', NO, bytes, 5, &used) == 1 && used == 2);
    CHECK(CFStringGetMaximumSizeForEncoding(5, UTF8) == 15 && CFStringGetMaximumSizeForEncoding(5, UTF16) == 10);
    CHECK(CFStringGetMaximumSizeForEncoding(5, ROMAN) == 5 && CFStringGetMaximumSizeForEncoding(__LONG_MAX__, UTF8) == -1);
    return YES;
}

#define NEW __attribute__((ns_returns_retained))
NSMutableData *CFDataCreateMutable(const void *, NSInteger) NEW;
NSData *CFDataCreateWithBytesNoCopy(const void *, const void *, NSInteger, const void *) NEW;
NSInteger CFDataGetLength(NSData *);
unsigned char *CFDataGetMutableBytePtr(NSMutableData *);
const unsigned char *CFDataGetBytePtr(NSData *);
void CFDataSetLength(NSMutableData *, NSInteger);
NSNumber *CFNumberCreate(const void *, NSInteger, const void *) NEW;
BOOL CFNumberGetValue(NSNumber *, NSInteger, void *), CFNumberIsFloatType(NSNumber *);
struct callbacks;
extern const struct callbacks kCFTypeArrayCallBacks, kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks;
NSArray *CFArrayCreate(const void *, const void **, NSInteger, const struct callbacks *) NEW;
NSMutableArray *CFArrayCreateMutable(const void *, NSInteger, const struct callbacks *) NEW;
void CFArrayAppendValue(NSMutableArray *, id), CFArrayApplyFunction(NSArray *, CFRange, void (*)(const void *, void *), void *);
NSDictionary *CFDictionaryCreate(const void *, const void **, const void **, NSInteger, const struct callbacks *, const struct callbacks *) NEW;
NSMutableDictionary *CFDictionaryCreateMutable(const void *, NSInteger, const struct callbacks *, const struct callbacks *) NEW;
NSInteger CFDictionaryGetCount(NSDictionary *);
const void *CFDictionaryGetValue(NSDictionary *, id);
BOOL CFDictionaryContainsKey(NSDictionary *, id), CFDictionaryGetValueIfPresent(NSDictionary *, id, const void **);
void CFDictionarySetValue(NSMutableDictionary *, id, id);
void CFDictionaryApplyFunction(NSDictionary *, void (*)(const void *, const void *, void *), void *);
NSMutableString *CFStringCreateMutable(const void *, NSInteger) NEW, *CFStringCreateMutableCopy(const void *, NSInteger, NSString *) NEW;
NSLocale *CFLocaleGetSystem(void);
void CFStringUppercase(NSMutableString *, NSLocale *), CFStringLowercase(NSMutableString *, NSLocale *), CFStringCapitalize(NSMutableString *, NSLocale *);
NSString *CFStringCreateWithFormat(const void *, NSDictionary *, NSString *, ...) NEW;
NSString *CFStringCreateWithCString(const void *, const char *, unsigned) NEW;
NSString *CFStringCreateWithCharacters(const void *, const unichar *, NSInteger) NEW;
NSString *CFStringCreateWithSubstring(const void *, NSString *, CFRange) NEW;
NSString *CFStringCreateWithBytesNoCopy(const void *, const void *, NSInteger, unsigned, BOOL, const void *) NEW;
void CFStringAppend(NSMutableString *, NSString *), CFStringAppendFormat(NSMutableString *, NSDictionary *, NSString *, ...);
unsigned long CFStringConvertEncodingToNSStringEncoding(unsigned);
unsigned CFStringConvertIANACharSetNameToEncoding(NSString *);
const void *CFAllocatorGetDefault(void);
extern const void *const kCFAllocatorNull, *const kCFAllocatorSystemDefault;

static void add_to(const void *value, void *sum) { *(int *)sum += [(__bridge NSNumber *)value intValue]; }
static void add_entry(const void *key, const void *value, void *sum) { add_to(value, sum); }

static BOOL check_core_functions(void) {
    NSMutableData *data = CFDataCreateMutable(NULL, 0);
    CFDataSetLength(data, 3);
    CFDataGetMutableBytePtr(data)[1] = 7;
    CFDataSetLength(data, 5);
    CHECK(CFDataGetLength(data) == 5 && !memcmp(CFDataGetBytePtr(data), "\0\7\0\0\0", 5));
    static const char bytes[] = "abc";
    CHECK(CFDataGetBytePtr(CFDataCreateWithBytesNoCopy(NULL, bytes, 3, kCFAllocatorNull)) == (const void *)bytes);
    // A copy has its own bytes if these are the program's, which can change or free them.
    char lent[] = "abc";
    NSData *borrowed = CFDataCreateWithBytesNoCopy(NULL, lent, 3, kCFAllocatorNull), *kept = [borrowed copy];
    lent[0] = 'x';
    CHECK([kept isEqual:[NSData dataWithBytes:"abc" length:3]] && *(const char *)borrowed.bytes == 'x');
    CHECK([CFDataCreateWithBytesNoCopy(NULL, strdup("abc"), 3, NULL) isEqual:[NSData dataWithBytes:"abc" length:3]]);

    enum { INT8 = 1, INT16 = 2, INT32 = 3, INT64 = 4, FLOAT = 12, DOUBLE = 13, CF_INDEX = 14 };
    signed char small = 0;
    int whole = 0;
    long large = 0;
    float half = 0;
    CHECK(CFNumberGetValue(@-5, INT8, &small) && small == -5 && !CFNumberGetValue(@300, INT8, &small) && small == 44);
    CHECK(CFNumberGetValue(@200, INT8, &small) && small == -56); // CFNumber.c lets numbers without a sign through
    CHECK(!CFNumberGetValue(@2.5, INT32, &whole) && whole == 2 && !CFNumberGetValue(@(1l << 32), INT32, &whole) && whole == 0);
    CHECK(CFNumberGetValue(@(~0ull), INT64, &large) && large == -1 && CFNumberGetValue(@2.5, FLOAT, &half) && half == 2.5f);
    CHECK(!CFNumberGetValue(@0.1, FLOAT, &half) && half == 0.1f && !CFNumberGetValue(@1, 17, &large));
    CHECK(CFNumberIsFloatType(@1.0) && CFNumberIsFloatType(@1.0f) && !CFNumberIsFloatType(@1) && !CFNumberIsFloatType(@YES));
    CHECK([CFNumberCreate(NULL, CF_INDEX, &(long){1l << 40}) isEqual:@(1l << 40)] && [CFNumberCreate(NULL, DOUBLE, &(double){0.5}) isEqual:@0.5]);
    CHECK(!CFNumberCreate(NULL, 0, &large));

    const void *values[] = {(__bridge const void *)@1, (__bridge const void *)@2}, *found = NULL;
    const void *keys[] = {(__bridge const void *)@"a", (__bridge const void *)@"b"};
    int sum = 0;
    NSMutableArray *list = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFArrayAppendValue(list, @3);
    CFArrayApplyFunction(CFArrayCreate(NULL, values, 2, &kCFTypeArrayCallBacks), (CFRange){1, 1}, add_to, &sum);
    CHECK([list isEqual:@[ @3 ]] && sum == 2 && !CFArrayCreate(NULL, values, 2, NULL)); // numbers instead of objects are not there
    NSDictionary *both = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionaryApplyFunction(both, add_entry, &sum);
    CHECK([both isEqual:@{@"a" : @1, @"b" : @2}] && sum == 5 && CFDictionaryGetCount(both) == 2);
    CHECK(CFDictionaryGetValue(both, @"b") == values[1] && !CFDictionaryGetValue(both, @"c") && !CFDictionaryContainsKey(both, @"c"));
    CHECK(CFDictionaryGetValueIfPresent(both, @"a", &found) && found == values[0] && !CFDictionaryGetValueIfPresent(both, @"c", &found));
    NSMutableDictionary *more = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(more, @"a", @1);
    CFDictionarySetValue(more, @"a", @2);
    CHECK([more isEqual:@{@"a" : @2}] && !CFDictionaryCreateMutable(NULL, 0, NULL, NULL));

    enum { MAC_ROMAN = 0, LATIN = 0x201, WITH_UTF8 = 0x8000100, WINDOWS = 0x500 };
    NSString *before = @"a caf\u00e9/";
    NSMutableString *copy = CFStringCreateMutableCopy(NULL, 0, before);
    CFStringUppercase(copy, CFLocaleGetSystem());
    CHECK_TEXT(copy, @"A CAF\u00c9/");
    CFStringLowercase(copy, CFLocaleGetSystem());
    CHECK_TEXT(copy, @"a caf\u00e9/");
    CFStringCapitalize(copy, CFLocaleGetSystem());
    CHECK_TEXT(copy, @"A Caf\u00e9/");
    CHECK_TEXT(before, @"a caf\u00e9/");
    CHECK(CFLocaleGetSystem() == CFLocaleGetSystem() && !CFLocaleGetSystem().localeIdentifier.length);

    NSMutableString *text = CFStringCreateMutable(NULL, 0);
    CFStringAppend(text, @"a");
    CFStringAppendFormat(text, nil, @"%d%@", 1, @"b");
    CHECK_TEXT(text, @"a1b");
    CHECK_TEXT(CFStringCreateWithFormat(NULL, nil, @"%@-%.1f", @"x", 0.5), @"x-0.5");
    CHECK_TEXT(CFStringCreateWithCString(NULL, "\xe9", LATIN), @"é");
    CHECK(!CFStringCreateWithCString(NULL, "\xe9", WITH_UTF8) && !CFStringCreateWithCString(NULL, "a", WINDOWS));
    CHECK_TEXT(CFStringCreateWithCharacters(NULL, u"abc", 2), @"ab");
    CHECK_TEXT(CFStringCreateWithSubstring(NULL, @"abcd", (CFRange){1, 2}), @"bc");
    CHECK_TEXT(CFStringCreateWithBytesNoCopy(NULL, strdup("abc"), 2, WITH_UTF8, NO, NULL), @"ab");
    CHECK(CFStringConvertEncodingToNSStringEncoding(MAC_ROMAN) == 30 && CFStringConvertEncodingToNSStringEncoding(WITH_UTF8) == NSUTF8StringEncoding);
    CHECK(CFStringConvertIANACharSetNameToEncoding(@"UTF-8") == WITH_UTF8 && CFStringConvertIANACharSetNameToEncoding(@"none") == ~0u);
    CHECK(CFAllocatorGetDefault() == kCFAllocatorSystemDefault);
    return YES;
}

static BOOL check_bridges(void) {
    CHECK(CFGetTypeID([@"text" mutableCopy]) == CFStringGetTypeID());
    CHECK(CFGetTypeID(@1) == CFNumberGetTypeID() && CFGetTypeID(@YES) == CFBooleanGetTypeID());
    CHECK(CFBooleanGetTypeID() != CFNumberGetTypeID());
    // Swift 6.4.4 CoreFoundation, CFStringHashCharacters.
    CHECK(@"é中😀".hash == 0x5030fdcc7ul);
    CHECK(CFStringHashCString((const unsigned char *)"a\0b", 3) == 0x1ec129f6ul);
    NSMutableString *long_text = [NSMutableString string];
    for (int i = 0; i < 11; i++) [long_text appendString:@"0123456789"];
    CHECK(long_text.hash == 0x35283f3947f0901eul && CFStringHashNSString(long_text) == long_text.hash);
    CHECK(CFStringHashCString((const unsigned char *)long_text.UTF8String, 110) == long_text.hash);

    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(ab)\\d{2}" options:1 error:&error];
    CHECK(regex && !error && regex.numberOfCaptureGroups == 1);
    NSString *text = @"😀Ab12 ab34";
    CHECK([regex numberOfMatchesInString:text options:0 range:NSMakeRange(0, text.length)] == 2);
    CHECK([regex numberOfMatchesInString:text options:4 range:NSMakeRange(0, text.length)] == 0);
    CHECK(NSEqualRanges([regex rangeOfFirstMatchInString:text options:4 range:NSMakeRange(2, 4)], NSMakeRange(2, 4)));
    CHECK([regex rangeOfFirstMatchInString:text options:0 range:NSMakeRange(0, 2)].location == NSNotFound);
    CHECK(![[NSRegularExpression alloc] initWithPattern:@"(" options:0 error:&error] && error);

    NSURL *url = [NSURL URLWithString:@"https://example.org/"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:2 timeoutInterval:15];
    CHECK(request.cachePolicy == 2 && request.timeoutInterval == 15 && [request.HTTPMethod isEqual:@"GET"]);
    [request setValue:@"one" forHTTPHeaderField:@"Test"];
    NSMutableURLRequest *other = [request copy];
    CHECK([other isKindOfClass:[NSMutableURLRequest class]] && other != request);
    [other addValue:@"two" forHTTPHeaderField:@"TEST"];
    CHECK_TEXT([other valueForHTTPHeaderField:@"test"], @"one,two");
    CHECK_TEXT([request valueForHTTPHeaderField:@"test"], @"one");
    [other setValue:nil forHTTPHeaderField:@"test"];
    CHECK(![other valueForHTTPHeaderField:@"Test"]);
    NSProcessInfo *info = [NSProcessInfo processInfo];
    CHECK(info.physicalMemory && info.activeProcessorCount && info.systemUptime > 0);
    CHECK(info.thermalState == 0 && !info.lowPowerModeEnabled && NSProcessInfoThermalStateDidChangeNotification.length);
    NSOperatingSystemVersion own = info.operatingSystemVersion;
    CHECK(own.majorVersion == 14 && own.minorVersion == 0 && [info.operatingSystemVersionString hasPrefix:@"Version 14.0 (Build "]);
    CHECK([info isOperatingSystemAtLeastVersion:own] && [info isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){13, 9, 9}]);
    CHECK(![info isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){14, 0, 1}]);
    CHECK_TEXT([NSString pathWithComponents:@"/a/b/".pathComponents], @"/a/b/");
    NSMutableData *zero = [NSMutableData dataWithLength:4];
    CHECK(zero.length == 4 && !memcmp(zero.bytes, "\0\0\0\0", 4));
    return YES;
}

static BOOL check_strings(void) {
    CHECK_TEXT(([NSString stringWithFormat:@"%d|%5.2f|%-4s|%@|%x|%lu|%c|%%", -3, 3.14159, "ab", @"é", 255, 1ul << 40, 'z']),
               @"-3| 3.14|ab  |é|ff|1099511627776|z|%");
    CHECK_TEXT(([NSString stringWithFormat:@"%2$@ %1$@ %3$*4$d", @"a", @"b", 7, 3]), @"b a   7");
    CHECK_TEXT(([NSString stringWithFormat:@"%5@|%-5@|%.2@|%@", @"ab", @"ab", @"abc", nil]), @"   ab|ab   |ab|(null)");
    CHECK_TEXT(([NSString stringWithFormat:@"%hhd %hu %lld %C %S", 257, 65537, -5ll, (unichar)0x20ac, (const unichar[]){'h', 'i', 0}]),
               @"1 1 -5 € hi");

    NSString *smile = @"a😀é";
    CHECK(smile.length == 4 && [smile characterAtIndex:1] == 0xd83d && strlen(smile.UTF8String) == 7);
    CHECK_TEXT([NSString stringWithUTF8String:smile.UTF8String], smile);
    CHECK_TEXT([NSString stringWithCString:"\xe9" encoding:NSISOLatin1StringEncoding], @"é");
    CHECK(![NSString stringWithUTF8String:"\xc0\x80"] && ![NSString stringWithUTF8String:"\xed\xa0\x80"]);
    CHECK(![smile dataUsingEncoding:NSISOLatin1StringEncoding] && [@"é" dataUsingEncoding:NSISOLatin1StringEncoding].length == 1);
    NSData *wide = [smile dataUsingEncoding:NSUTF16BigEndianStringEncoding];
    CHECK(wide.length == 8);
    CHECK_TEXT([[NSString alloc] initWithData:wide encoding:NSUTF16BigEndianStringEncoding], smile);
    // Equal strings of different classes need the same hash.
    NSMutableString *built = [NSMutableString stringWithString:@"ab"];
    [built appendString:@"c"];
    CHECK([built isEqual:@"abc"] && built.hash == @"abc".hash && [built copy] != built);

    CHECK([@"a" compare:@"b"] == NSOrderedAscending && [@"b" compare:@"B"] == NSOrderedDescending);
    CHECK([@"ÄRGER" caseInsensitiveCompare:@"ärger"] == NSOrderedSame);
    CHECK([@"file10" compare:@"file9" options:NSNumericSearch] == NSOrderedDescending);
    CHECK([@"abcabc" rangeOfString:@"bc"].location == 1);
    CHECK([@"abcabc" rangeOfString:@"BC" options:NSBackwardsSearch | NSCaseInsensitiveSearch].location == 4);
    CHECK([@"abc" rangeOfString:@""].location == NSNotFound && [@"abc" hasSuffix:@"bc"] && ![@"abc" hasPrefix:@"b"]);
    CHECK_TEXT([[@",a,,b" componentsSeparatedByString:@","] componentsJoinedByString:@"|"], @"|a||b");
    CHECK_TEXT([@" \n a b\t" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], @"a b");
    CHECK_TEXT([@"aXbX" stringByReplacingOccurrencesOfString:@"X" withString:@"XX"], @"aXXbXX");
    CHECK_TEXT([@"ab" stringByPaddingToLength:7 withString:@"123" startingAtIndex:1], @"ab23123");
    CHECK_TEXT([@"Straße ÉΩЖ" lowercaseString], @"straße éωж");
    CHECK([@" -12x" integerValue] == -12 && [@"99999999999" intValue] == __INT_MAX__ && [@"-9223372036854775808" longLongValue] == -__LONG_LONG_MAX__ - 1);
    CHECK([@"1.5e3x" doubleValue] == 1500 && [@" +0yes" boolValue] && ![@"no" boolValue]);
    [built replaceCharactersInRange:NSMakeRange(1, 1) withString:built];
    CHECK_TEXT(built, @"aabcc");
    CHECK([built replaceOccurrencesOfString:@"a" withString:@"" options:0 range:NSMakeRange(0, 5)] == 2);
    CHECK_TEXT(built, @"bcc");
    CHECK_TEXT(THROWN([@"abc" substringFromIndex:4]), NSRangeException);
    CHECK_TEXT(THROWN([@"abc" substringWithRange:NSMakeRange(1, NSNotFound)]), NSRangeException);

    static NSString *const paths[][5] = { // path, last part, without it, extension, without it
        {@"/tmp/a.txt", @"a.txt", @"/tmp", @"txt", @"/tmp/a"},
        {@"/tmp/scratch/", @"scratch", @"/tmp", @"", @"/tmp/scratch"},
        {@"/", @"/", @"/", @"", @"/"},
        {@"a", @"a", @"", @"", @"a"},
        {@"/a.tar.gz", @"a.tar.gz", @"/", @"gz", @"/a.tar"},
        {@".bashrc", @".bashrc", @"", @"", @".bashrc"},
        {@"", @"", @"", @"", @""},
    };
    for (size_t i = 0; i < sizeof paths / sizeof *paths; i++) {
        CHECK_TEXT(paths[i][0].lastPathComponent, paths[i][1]);
        CHECK_TEXT(paths[i][0].stringByDeletingLastPathComponent, paths[i][2]);
        CHECK_TEXT(paths[i][0].pathExtension, paths[i][3]);
        CHECK_TEXT(paths[i][0].stringByDeletingPathExtension, paths[i][4]);
    }
    CHECK_TEXT([@"/tmp/" stringByAppendingPathComponent:@"/a/"], @"/tmp/a");
    CHECK_TEXT([@"/" stringByAppendingPathComponent:@"a"], @"/a");
    CHECK_TEXT([[@"/a//b" pathComponents] componentsJoinedByString:@"|"], @"/|a|b");
    return YES;
}

static int alive;
@interface Counted : NSObject <NSCopying>
@property(copy) NSString *name;
@property int size;
@end
@implementation Counted {
    @public
    double _weight;
}
- (instancetype)init {
    if ((self = [super init])) alive++;
    return self;
}
- (void)dealloc {
    alive--;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@interface Forwarder : NSObject
@property(strong) id target;
@end
@implementation Forwarder
- (id)forwardingTargetForSelector:(SEL)selector {
    return self.target;
}
@end

static BOOL check_collections(void) {
    @autoreleasepool {
        NSMutableArray *array = [NSMutableArray array];
        NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
        NSMutableSet *set = [NSMutableSet set];
        for (int i = 0; i < 100; i++) {
            Counted *item = [Counted new];
            [array insertObject:item atIndex:(NSUInteger)i / 2];
            dictionary[item] = [Counted new];
            [set addObject:item];
        }
        CHECK(alive == 200 && array.count == 100 && dictionary.count == 100 && set.count == 100);
        for (int i = 0; i < 50; i++) {
            [dictionary removeObjectForKey:array[0]];
            [set removeObject:array[0]];
            [array removeObjectAtIndex:0];
        }
        for (id item in array) CHECK(dictionary[item] && [set containsObject:item]);
        [array sortUsingComparator:^(id left, id right) {
            return left < right ? NSOrderedAscending : NSOrderedDescending;
        }];
        for (NSUInteger i = 1; i < array.count; i++) CHECK(array[i - 1] < array[i]);
        NSArray *copy = [array copy];
        [array removeAllObjects];
        CHECK(copy.count == 50 && array.count == 0);
    }
    CHECK(alive == 0);

    // Many keys, of which some are removed, still all lead to their values.
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    for (int i = 0; i < 2000; i++) numbers[@(i)] = [NSString stringWithFormat:@"%d", i];
    for (int i = 0; i < 2000; i += 3) [numbers removeObjectForKey:@(i)];
    for (int i = 0; i < 2000; i++) {
        NSString *value = numbers[@(i)];
        CHECK(i % 3 ? value.intValue == i : !value);
    }
    CHECK([numbers isEqual:[numbers mutableCopy]] && numbers.count == 1333);

    CHECK(@[].count == 0 && @{}.count == 0 && [@[] isEqual:[NSMutableArray array]]);
    // What older compilers make of the same literals.
    extern NSArray *const __NSArray0__;
    extern NSDictionary *const __NSDictionary0__;
    CHECK(__NSArray0__ == @[] && __NSDictionary0__ == @{});
    CHECK([__NSArray0__ mutableCopy] != nil && [[__NSDictionary0__ mutableCopy] isKindOfClass:[NSMutableDictionary class]]);
    NSArray *sorted = [@[ @"b", @"c", @"a" ] sortedArrayUsingSelector:@selector(compare:)];
    CHECK_TEXT([sorted componentsJoinedByString:@""], @"abc");
    CHECK_TEXT((@[ @1, @[ @"x" ] ].description), @"(\n    1,\n    (\n        x\n    )\n)");
    CHECK_TEXT((@{@"b" : @2, @"a" : @YES}.description), @"{\n    a = 1;\n    b = 2;\n}");
    NSMutableArray *changing = [NSMutableArray arrayWithObjects:@1, @2, @3, nil];
    CHECK(THROWN(for (id item in changing) [changing addObject:item]));
    CHECK_TEXT(THROWN([changing objectAtIndex:9]), NSRangeException);
    CHECK_TEXT(THROWN([changing addObject:nil]), NSInvalidArgumentException);
    CHECK([[NSSet setWithArray:@[ @1, @1.0, @2 ]] count] == 2);

    Counted *item = [Counted new];
    item.name = @"box";
    item.size = 3;
    item->_weight = 1.5;
    CHECK_TEXT([item valueForKey:@"name"], @"box");
    CHECK([[item valueForKey:@"size"] isEqual:@3] && [[item valueForKey:@"weight"] isEqual:@1.5]);
    CHECK([[@{@"a" : @[ item ]} valueForKeyPath:@"a.size"] isEqual:@[ @3 ]]);
    CHECK_TEXT(THROWN([item valueForKey:@"nothing"]), @"NSUnknownKeyException");
    Forwarder *forwarder = [Forwarder new];
    forwarder.target = @"text";
    CHECK([(id)forwarder length] == 4);
    forwarder.target = nil;
    CHECK_TEXT(THROWN([(id)forwarder length]), NSInvalidArgumentException);
    return YES;
}

static BOOL check_values(void) {
    id yes = @YES, no = @NO, none = @{};
    CHECK(yes == [NSNumber numberWithBool:YES] && no != yes && [yes isEqual:@1] && [none copy] == none);
    CHECK([@1 isEqual:@1.0] && [@1 hash] == [@1.0 hash] && [@(1ull << 63) compare:@-1] == NSOrderedDescending);
    CHECK([@(1ull << 63) isEqual:@0x1p63] && @(1ull << 63).hash == [@0x1p63 hash]);
    CHECK(strcmp(@YES.objCType, "c") == 0 && strcmp([@1 objCType], "i") == 0 && strcmp([@1.5f objCType], "f") == 0);
    CHECK_TEXT([@0.1 stringValue], @"0.1");
    CHECK_TEXT([@0.1f stringValue], @"0.1");
    CHECK_TEXT(@(~0ull).stringValue, @"18446744073709551615");
    extern const void *const kCFNull;
    CHECK([NSNull null] == [[NSNull null] copy] && [NSNull null] == [[NSNull alloc] init] && [NSNull null] == [NSNull new]);
    CHECK([NSNull null] == (__bridge id)kCFNull && CFGetTypeID([NSNull null]) == CFGetTypeID([NSNull new]));
    CHECK_TEXT([NSDate dateWithTimeIntervalSinceReferenceDate:0].description, @"2001-01-01 00:00:00 +0000");
    CHECK_TEXT([NSDate dateWithTimeIntervalSince1970:951782399.5].description, @"2000-02-28 23:59:59 +0000");
    CHECK_TEXT([NSDate dateWithTimeIntervalSince1970:-1].description, @"1969-12-31 23:59:59 +0000");
    CHECK([NSDate date].timeIntervalSince1970 > 1.7e9);

    NSMutableData *data = [NSMutableData data];
    for (int i = 0; i < 5; i++) [data appendData:data.length ? data : [NSData dataWithBytes:"ab" length:2]];
    CHECK(data.length == 32 && memcmp(data.bytes, "abababab", 8) == 0);
    [data setLength:1];
    [data setLength:3];
    CHECK([data isEqual:[NSData dataWithBytes:"a\0\0" length:3]]);
    CHECK_TEXT(THROWN([data subdataWithRange:NSMakeRange(2, 2)]), NSRangeException);
    [data replaceBytesInRange:NSMakeRange(1, 1) withBytes:"xyz" length:3];
    CHECK([data isEqual:[NSData dataWithBytes:"axyz\0" length:5]]);
    [data replaceBytesInRange:NSMakeRange(0, 4) withBytes:NULL length:0];
    CHECK(data.length == 1);

    static NSString *const decimals[][2] = {
        {@"0.10", @"0.1"}, {@"-12.50e1", @"-125"}, {@"5e-3", @"0.005"}, {@"-0", @"0"}, {@"x", @"NaN"},
        {@"12345678901234567890.123456789", @"12345678901234567890.123456789"},
    };
    for (size_t i = 0; i < sizeof decimals / sizeof *decimals; i++) {
        CHECK_TEXT([NSDecimalNumber decimalNumberWithString:decimals[i][0]].stringValue, decimals[i][1]);
    }
    CHECK([[NSDecimalNumber decimalNumberWithString:@"2.5"] isEqual:[NSNumber numberWithDouble:2.5]]);

    NSCache *cache = [NSCache new];
    cache.countLimit = 3;
    for (int i = 0; i < 10; i++) [cache setObject:@(i) forKey:@(i)];
    NSUInteger kept = 0;
    for (int i = 0; i < 10; i++) kept += [cache objectForKey:@(i)] != nil;
    CHECK(kept == 3 && [[cache objectForKey:@9] isEqual:@9]);
    return YES;
}

static BOOL check_urls(void) {
    // RFC 3986, 5.4. Only its strict results.
    static NSString *const examples[][2] = {
        {@"g:h", @"g:h"}, {@"g", @"http://a/b/c/g"}, {@"./g", @"http://a/b/c/g"}, {@"g/", @"http://a/b/c/g/"},
        {@"/g", @"http://a/g"}, {@"//g", @"http://g"}, {@"?y", @"http://a/b/c/d;p?y"}, {@"g?y", @"http://a/b/c/g?y"},
        {@"#s", @"http://a/b/c/d;p?q#s"}, {@"g#s", @"http://a/b/c/g#s"}, {@"g?y#s", @"http://a/b/c/g?y#s"},
        {@";x", @"http://a/b/c/;x"}, {@"g;x?y#s", @"http://a/b/c/g;x?y#s"}, {@"", @"http://a/b/c/d;p?q"},
        {@".", @"http://a/b/c/"}, {@"./", @"http://a/b/c/"}, {@"..", @"http://a/b/"}, {@"../", @"http://a/b/"},
        {@"../g", @"http://a/b/g"}, {@"../..", @"http://a/"}, {@"../../", @"http://a/"}, {@"../../g", @"http://a/g"},
        {@"../../../g", @"http://a/g"}, {@"/./g", @"http://a/g"}, {@"/../g", @"http://a/g"}, {@"g.", @"http://a/b/c/g."},
        {@"..g", @"http://a/b/c/..g"}, {@"./../g", @"http://a/b/g"}, {@"./g/.", @"http://a/b/c/g/"},
        {@"g/../h", @"http://a/b/c/h"}, {@"g;x=1/../y", @"http://a/b/c/y"}, {@"g?y/../x", @"http://a/b/c/g?y/../x"},
        {@"g#s/../x", @"http://a/b/c/g#s/../x"},
    };
    NSURL *base = [NSURL URLWithString:@"http://a/b/c/d;p?q"];
    for (size_t i = 0; i < sizeof examples / sizeof *examples; i++) {
        CHECK_TEXT([NSURL URLWithString:examples[i][0] relativeToURL:base].absoluteString, examples[i][1]);
    }
    NSURL *marked = [NSURL URLWithString:@"http://a/b?q#old"];
    CHECK_TEXT([NSURL URLWithString:@"" relativeToURL:marked].absoluteString, @"http://a/b?q");
    NSURL *folder = [NSURL fileURLWithPath:@"/no such folder" isDirectory:YES];
    CHECK_TEXT([NSURL fileURLWithPath:@"a file" relativeToURL:folder].path, @"/no such folder/a file");
    CHECK_TEXT([NSURL fileURLWithPath:@"b" isDirectory:YES relativeToURL:folder].absoluteString, @"file:///no%20such%20folder/b/");
    CHECK_TEXT([NSURL URLWithString:@"#new" relativeToURL:marked].absoluteString, @"http://a/b?q#new");
    NSURL *file = [NSURL fileURLWithPath:@"/tmp/a b%é" isDirectory:NO];
    CHECK_TEXT(file.absoluteString, @"file:///tmp/a%20b%25%C3%A9");
    CHECK_TEXT(file.path, @"/tmp/a b%é");
    CHECK(file.isFileURL && !base.isFileURL && ![NSURL URLWithString:@"a b"]);
    CHECK_TEXT(base.host, @"a");
    CHECK_TEXT([NSURL URLWithString:@"http://x.org/a/b.c"].pathExtension, @"c");
    CHECK_TEXT([NSURL fileURLWithPath:@"a:b" isDirectory:NO].path.lastPathComponent, @"a:b");
    return YES;
}

static BOOL check_files(NSString *folder) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSError *error = nil;
    CHECK([files changeCurrentDirectoryPath:folder]);
    CHECK([files createDirectoryAtURL:[NSURL fileURLWithPath:@"one/two"] withIntermediateDirectories:YES attributes:nil error:&error]);
    CHECK([files fileExistsAtPath:@"one/two"] && [files removeItemAtPath:@"one" error:&error]);
    CHECK([files URLForDirectory:13 inDomain:1 appropriateForURL:nil create:NO error:&error].isFileURL);
    CHECK_TEXT(files.currentDirectoryPath, folder);
    char small[2], *path = getcwd(NULL, 0);
    CHECK(path && strcmp(path, folder.UTF8String) == 0 && !getcwd(small, sizeof small) && errno == 34);
    free(path);

    CHECK(![files createDirectoryAtPath:@"x/y/z" withIntermediateDirectories:NO attributes:nil error:&error]);
    CHECK(error.code == NSFileNoSuchFileError && [error.domain isEqual:NSCocoaErrorDomain]);
    CHECK([files createDirectoryAtPath:@"x/y/z" withIntermediateDirectories:YES attributes:nil error:&error]);
    CHECK([files createDirectoryAtPath:@"x/y/z" withIntermediateDirectories:YES attributes:nil error:&error]);
    NSData *data = [@"hello" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([data writeToFile:@"x/a" atomically:YES] && [data writeToFile:@"x/y/b" atomically:NO]);
    CHECK([[files contentsAtPath:@"x/a"] isEqual:data] && [files contentsOfDirectoryAtPath:@"x" error:NULL].count == 2);
    CHECK(![NSData dataWithContentsOfFile:@"x/none" options:0 error:&error] && error.code == NSFileReadNoSuchFileError);
    CHECK_TEXT(error.localizedDescription, @"The file “none” couldn’t be opened because there is no such file.");
    NSFileHandle *handle = [NSFileHandle fileHandleForUpdatingAtPath:@"x/a"];
    [handle seekToEndOfFile];
    [handle writeData:data];
    [handle seekToFileOffset:3];
    CHECK([[handle readDataOfLength:4] isEqual:[NSData dataWithBytes:"lohe" length:4]] && handle.offsetInFile == 7);
    CHECK([handle readDataToEndOfFile].length == 3 && handle.availableData.length == 0);
    [handle closeFile];
    CHECK_TEXT(THROWN([handle writeData:data]), NSFileHandleOperationException);
    CHECK(![NSFileHandle fileHandleForReadingAtPath:@"x/none"] && [files isReadableFileAtPath:@"x/a"]);
    NSUInteger found = 0;
    for (NSURL *url in [files enumeratorAtURL:[NSURL fileURLWithPath:@"x"] includingPropertiesForKeys:nil options:0 errorHandler:nil]) {
        found++;
        NSNumber *is_folder = nil;
        CHECK([url getResourceValue:&is_folder forKey:NSURLIsDirectoryKey error:&error]);
        CHECK(is_folder.boolValue == (url.lastPathComponent.length == 1 && [@"yz" containsString:url.lastPathComponent]));
    }
    CHECK(found == 4);

    // Not every file system has extended attributes: tmpfs only from Linux 6.6.
    if (setxattr("x/a", "one", "123", 3, 0, 0) == 0) {
        char value[8] = {0};
        int fd = open("x/a", 0);
        CHECK(getxattr("x/a", "one", value, sizeof value, 0, 0) == 3 && strcmp(value, "123") == 0);
        CHECK(getxattr("x/a", "one", NULL, 0, 0, 0) == 3 && fgetxattr(fd, "one", value, 0, 0, 0) == 3);
        CHECK(getxattr("x/a", "one", value, 2, 0, 0) == -1 && errno == 34);
        CHECK(getxattr("x/a", "two", value, 8, 0, 0) == -1 && errno == 93);
        CHECK(fgetxattr(fd, "one", value, 8, 0, 1) == -1 && errno == 22);
        CHECK(setxattr("x/a", "one", "4", 1, 0, 2) == -1 && errno == 17);
        CHECK(setxattr("x/a", "two", "4", 1, 0, 4) == -1 && errno == 93);
        CHECK(listxattr("x/a", value, sizeof value, 0) == 4 && strcmp(value, "one") == 0);
        CHECK(removexattr("x/a", "one", 0) == 0 && listxattr("x/a", NULL, 0, 0) == 0);
        close(fd);

        NSURL *url = [NSURL fileURLWithPath:@"x/a"];
        NSArray *tags = nil, *wanted = @[ @"Red", @"Größe", @"my own" ];
        CHECK([url getResourceValue:&tags forKey:NSURLTagNamesKey error:&error] && !tags);
        CHECK([url setResourceValue:wanted forKey:NSURLTagNamesKey error:&error]);
        CHECK([url getResourceValue:&tags forKey:NSURLTagNamesKey error:&error] && [tags isEqual:wanted]);
        CHECK([url setResourceValue:@[] forKey:NSURLTagNamesKey error:&error]);
        CHECK([url getResourceValue:&tags forKey:NSURLTagNamesKey error:&error] && !tags);
    } else {
        CHECK(errno == 45);
    }
    CHECK([files removeItemAtPath:@"x" error:&error] && ![files fileExistsAtPath:@"x"]);
    return YES;
}

static id read_list(NSData *data) {
    return [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
}

static BOOL check_property_lists(void) {
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 300; i++) [many addObject:@(i)]; // needs two bytes for each reference
    NSDictionary *list = @{
        @"text" : @"a <b> & \"c\"", @"wide" : @"日本😀", @"yes" : @YES, @"no" : @NO, @"negative" : @-5,
        @"large" : @(~0ull), @"small" : @(-__LONG_LONG_MAX__ - 1), @"real" : @0.1, @"empty" : @[], @"none" : @{},
        @"data" : [NSData dataWithBytes:"\0\1\xff\x80" length:4], @"many" : many,
        @"date" : [NSDate dateWithTimeIntervalSinceReferenceDate:86400], @"nested" : @[ @{@"" : @""} ],
    };
    NSPropertyListFormat formats[] = {NSPropertyListXMLFormat_v1_0, NSPropertyListBinaryFormat_v1_0}, found = 0;
    for (int i = 0; i < 2; i++) {
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:list format:formats[i] options:0 error:NULL];
        id result = [NSPropertyListSerialization propertyListWithData:data options:0 format:&found error:NULL];
        CHECK(data && found == formats[i] && [result isEqual:list]);
        CHECK([data writeToFile:@"test.plist" atomically:NO]);
        CHECK([[NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:@"test.plist"]] isEqual:list]);
        id yes = @YES, no = @NO;
        CHECK([result objectForKey:@"yes"] == yes && [result objectForKey:@"no"] == no);
    }
    NSError *error = nil;
    CHECK(![NSPropertyListSerialization dataWithPropertyList:@[ [NSNull null] ] format:formats[0] options:0 error:&error] && error);

    // Damaged files give nil or another list, and never a crash.
    NSDictionary *short_list = @{@"a" : @[ @1, @"b", @YES ], @"é" : [NSData dataWithBytes:"xyz" length:3], @"d" : @2.5};
    for (int i = 0; i < 2; i++) {
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:short_list format:formats[i] options:0 error:NULL];
        for (NSUInteger at = 0; at < data.length; at++) {
            @autoreleasepool {
                read_list([data subdataWithRange:NSMakeRange(0, at)]);
                static const unsigned char changes[] = {0x01, 0x10, 0x80, 0xff};
                for (int j = 0; j < 4; j++) {
                    NSMutableData *damaged = [data mutableCopy];
                    ((unsigned char *)damaged.mutableBytes)[at] ^= changes[j];
                    [read_list(damaged) description];
                }
            }
        }
    }
    // An array that contains itself.
    static const char loop[] = "bplist00\xa1\0\x08\0\0\0\0\0\0\1\1\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\x0a";
    CHECK(sizeof loop - 1 == 43 && !read_list([NSData dataWithBytes:loop length:43]));
    return YES;
}

@interface Listener : NSObject {
    @public
    int heard, timed, called;
    BOOL was_main;
    NSString *last;
}
@end
@implementation Listener
- (void)hear:(NSNotification *)notification {
    heard++;
    last = notification.userInfo[@"text"];
}
- (void)tick:(NSTimer *)timer {
    if (++timed == [timer.userInfo intValue]) [timer invalidate];
}
- (void)call:(NSNumber *)number {
    called += number.intValue;
    was_main = [NSThread isMainThread];
}
- (void)work:(NSNumber *)number {
    // Waits until the main thread has done it.
    [self performSelectorOnMainThread:@selector(call:) withObject:number waitUntilDone:YES];
    if (called == number.intValue && was_main && ![NSThread isMainThread]) heard = 100;
}
@end

static BOOL check_notifications(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    Listener *listener = [Listener new], *other = [Listener new];
    __block int blocks = 0;
    [center addObserver:listener selector:@selector(hear:) name:@"news" object:nil];
    [center addObserver:other selector:@selector(hear:) name:@"news" object:listener];
    id token = [center addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *notification) { blocks++; }];
    [center postNotificationName:@"news" object:nil userInfo:@{@"text": @"hello"}];
    [center postNotificationName:@"news" object:listener];
    [center postNotificationName:@"weather" object:nil];
    CHECK(listener->heard == 2 && other->heard == 1 && blocks == 3 && !listener->last);
    [center removeObserver:token];
    [center removeObserver:listener name:@"weather" object:nil];
    [center postNotificationName:@"news" object:other userInfo:@{@"text": @"again"}];
    CHECK(listener->heard == 3 && other->heard == 1 && blocks == 3);
    CHECK_TEXT(listener->last, @"again");
    // A center does not keep its observers.
    __weak Listener *gone = other;
    other = nil;
    CHECK(!gone);
    [center removeObserver:listener];
    [center postNotificationName:@"news" object:nil];
    CHECK(listener->heard == 3);
    return YES;
}

static BOOL check_run_loop(void) {
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    CHECK(loop == [NSRunLoop mainRunLoop] && [NSThread isMainThread] && [NSThread currentThread] == [NSThread mainThread]);
    Listener *listener = [Listener new];
    __block int fast = 0, order = 0, later = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.01 target:listener selector:@selector(tick:) userInfo:@4 repeats:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.005 repeats:YES block:^(NSTimer *own) {
        if (++fast == 3) [own invalidate];
    }];
    NSTimer *hidden = [NSTimer timerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *own) { order = -1; }];
    [loop addTimer:hidden forMode:@"another mode"];
    [listener performSelector:@selector(call:) withObject:@1 afterDelay:0.02];
    [listener performSelector:@selector(call:) withObject:@10 afterDelay:0.02];
    [NSObject cancelPreviousPerformRequestsWithTarget:listener selector:@selector(call:) object:@10];
    [loop performBlock:^{ later = 1; }];
    NSDate *start = [NSDate date];
    [loop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    NSTimeInterval passed = -start.timeIntervalSinceNow;
    CHECK(passed >= 0.1 && passed < 2);
    CHECK(listener->timed == 4 && !timer.valid && fast == 3 && listener->called == 1 && later == 1 && order == 0);
    CHECK(hidden.valid && [loop runMode:@"another mode" beforeDate:[NSDate date]] && order == -1 && !hidden.valid);

    // Another thread wakes the loop long before its limit.
    listener->called = 0;
    [NSThread detachNewThreadSelector:@selector(work:) toTarget:listener withObject:@5];
    start = [NSDate date];
    while (listener->heard != 100 && -start.timeIntervalSinceNow < 10) {
        [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:5]];
        if (listener->called) [NSThread sleepForTimeInterval:0.01];
    }
    CHECK(listener->heard == 100 && -start.timeIntervalSinceNow < 4);

    // A thread's own loop ends when nothing is left to do.
    __block int own = 0;
    __block BOOL ended = NO;
    [NSThread detachNewThreadWithBlock:^{
        [NSTimer scheduledTimerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *once) { own = 7; }];
        if ([NSRunLoop currentRunLoop] != loop) [[NSRunLoop currentRunLoop] run];
        ended = YES;
    }];
    for (int i = 0; i < 2000 && !ended; i++) [NSThread sleepForTimeInterval:0.001];
    CHECK(ended && own == 7);
    return YES;
}

NSRunLoop *CFRunLoopGetMain(void);
extern NSString *const kCFRunLoopCommonModes;
int CFRunLoopRunInMode(NSString *, double, BOOL);
BOOL CFRunLoopContainsTimer(NSRunLoop *, NSTimer *, NSString *);
NSArray *CFRunLoopCopyAllModes(NSRunLoop *) NEW;
id CFRunLoopObserverCreateWithHandler(const void *, unsigned long, BOOL, long, void (^)(id, unsigned long)) NEW;
void CFRunLoopAddObserver(NSRunLoop *, id, NSString *), CFRunLoopObserverInvalidate(id);
static BOOL check_observers(void) {
    // Of what CFRunLoop.h numbers: entry 1, before timers 2 and sources 4, before waiting 32, after it 64, exit 128.
    NSRunLoop *loop = CFRunLoopGetMain();
    NSMutableArray *heard = [NSMutableArray array];
    __block int first = 0, once = 0;
    id late = CFRunLoopObserverCreateWithHandler(NULL, 0xfffffff, YES, 5, ^(id own, unsigned long activity) { [heard addObject:@(activity)]; });
    id early = CFRunLoopObserverCreateWithHandler(NULL, 1, YES, -5, ^(id own, unsigned long activity) { first = heard.count == 0; });
    id single = CFRunLoopObserverCreateWithHandler(NULL, 2, NO, 0, ^(id own, unsigned long activity) { once++; });
    CFRunLoopAddObserver(loop, late, @"observed");
    CFRunLoopAddObserver(loop, late, @"observed");
    CFRunLoopAddObserver(loop, early, @"observed");
    CFRunLoopAddObserver(loop, single, kCFRunLoopCommonModes);
    CHECK([loop runMode:@"observed" beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]] && first == 1 && once == 0);
    CHECK([heard isEqual:@[ @1, @2, @4, @32, @64, @128 ]]);
    CHECK([CFRunLoopCopyAllModes(loop) containsObject:@"observed"] && [CFRunLoopCopyAllModes(loop) containsObject:NSDefaultRunLoopMode]);
    CFRunLoopRunInMode(NSDefaultRunLoopMode, 0, NO);
    CFRunLoopRunInMode(NSDefaultRunLoopMode, 0, NO);
    CHECK(once == 1 && heard.count == 6); // the other mode is not told
    [heard removeAllObjects];
    CFRunLoopRunInMode(@"observed", 0, NO);
    CHECK([heard.firstObject isEqual:@1] && [heard.lastObject isEqual:@128] && ![heard containsObject:@32]); // it did not wait
    CFRunLoopObserverInvalidate(late);
    CFRunLoopObserverInvalidate(early);
    [heard removeAllObjects];
    CFRunLoopRunInMode(@"observed", 0, NO);
    CHECK(!heard.count && ![CFRunLoopCopyAllModes(loop) containsObject:@"observed"]);

    NSTimer *timer = [NSTimer timerWithTimeInterval:100 repeats:NO block:^(NSTimer *own) {}];
    CHECK(!CFRunLoopContainsTimer(loop, timer, NSDefaultRunLoopMode));
    [loop addTimer:timer forMode:kCFRunLoopCommonModes];
    CHECK(CFRunLoopContainsTimer(loop, timer, NSDefaultRunLoopMode) && CFRunLoopContainsTimer(loop, timer, kCFRunLoopCommonModes));
    CHECK(!CFRunLoopContainsTimer(loop, timer, @"observed"));
    [timer invalidate];
    CHECK(!CFRunLoopContainsTimer(loop, timer, NSDefaultRunLoopMode));
    return YES;
}

NSInputStream *CFReadStreamCreateWithFile(const void *, NSURL *) NEW;
BOOL CFReadStreamOpen(NSInputStream *), CFReadStreamHasBytesAvailable(NSInputStream *);
void CFReadStreamClose(NSInputStream *);
NSInteger CFReadStreamGetStatus(NSInputStream *), CFReadStreamRead(NSInputStream *, unsigned char *, NSInteger);
NSError *CFReadStreamCopyError(NSInputStream *) NEW;
NSURL *CFURLCreateWithFileSystemPath(const void *, NSString *, NSInteger, BOOL) NEW;
BOOL CFURLCanBeDecomposed(NSURL *), CFURLGetFileSystemRepresentation(NSURL *, BOOL, char *, NSInteger);
static BOOL check_streams(NSString *folder) {
    NSString *path = [folder stringByAppendingPathComponent:@"stream"];
    CHECK([[@"0123456789" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO]);
    unsigned char bytes[8];
    NSURL *url = CFURLCreateWithFileSystemPath(NULL, path, 0, NO);
    NSInputStream *stream = CFReadStreamCreateWithFile(NULL, url);
    CHECK(CFReadStreamGetStatus(stream) == NSStreamStatusNotOpen && CFReadStreamRead(stream, bytes, 8) == -1 && !CFReadStreamHasBytesAvailable(stream));
    CHECK(CFReadStreamOpen(stream) && !CFReadStreamOpen(stream) && CFReadStreamHasBytesAvailable(stream));
    CHECK(CFReadStreamRead(stream, bytes, 8) == 8 && !memcmp(bytes, "01234567", 8) && CFReadStreamRead(stream, bytes, 8) == 2 && bytes[1] == '9');
    CHECK(stream.streamStatus == NSStreamStatusOpen && CFReadStreamRead(stream, bytes, 8) == 0 && stream.streamStatus == NSStreamStatusAtEnd);
    CHECK(CFReadStreamRead(stream, bytes, 8) == 0 && !CFReadStreamCopyError(stream));
    CFReadStreamClose(stream);
    CHECK(CFReadStreamGetStatus(stream) == NSStreamStatusClosed && CFReadStreamRead(stream, bytes, 8) == -1 && !CFReadStreamOpen(stream));

    stream = [NSInputStream inputStreamWithFileAtPath:@"/none/file"];
    CHECK(!CFReadStreamOpen(stream) && stream.streamStatus == NSStreamStatusError && [stream read:bytes maxLength:1] == -1);
    CHECK([stream.streamError.domain isEqual:NSPOSIXErrorDomain] && CFReadStreamCopyError(stream).code == 2);
    CHECK(!CFReadStreamCreateWithFile(NULL, [NSURL URLWithString:@"https://example.org/"]));

    stream = [NSInputStream inputStreamWithData:[NSData dataWithBytes:"abc" length:3]];
    unsigned char *inside = NULL;
    NSUInteger length = 0;
    [stream open];
    CHECK([stream read:bytes maxLength:1] == 1 && [stream getBuffer:&inside length:&length] && length == 2 && *inside == 'b');
    CHECK([stream read:bytes maxLength:8] == 2 && stream.streamStatus == NSStreamStatusAtEnd && !stream.hasBytesAvailable);

    char text[1024];
    CHECK(CFURLGetFileSystemRepresentation(url, YES, text, sizeof text) && [@(text) isEqual:path]);
    CHECK(!CFURLGetFileSystemRepresentation(url, YES, text, (NSInteger)strlen(text)) && !CFURLCreateWithFileSystemPath(NULL, @"", 0, NO));
    CHECK(CFURLCanBeDecomposed(url) && CFURLCanBeDecomposed([NSURL URLWithString:@"one/two"]) && !CFURLCanBeDecomposed([NSURL URLWithString:@"mailto:a@b.c"]));
    return YES;
}

NSNotificationCenter *CFNotificationCenterGetLocalCenter(void);
typedef void (*HeardFunction)(NSNotificationCenter *, void *, NSString *, const void *, NSDictionary *);
void CFNotificationCenterAddObserver(NSNotificationCenter *, void *, HeardFunction, NSString *, const void *, long);
NSDictionary *_NSDictionaryOfVariableBindings(NSString *, id, ...);
unsigned CFBundleGetVersionNumber(NSBundle *);
const void *CFBundleCreate(const void *, NSURL *), *CFBundleCopyBundleURL(NSBundle *), *CFBundleCopyExecutableURL(NSBundle *);
const void *CFBundleCopyResourcesDirectoryURL(NSBundle *), *CFBundleCopyPrivateFrameworksURL(NSBundle *);
void *CFBundleGetDataPointerForName(NSBundle *, NSString *);
static void hear(NSNotificationCenter *center, void *observer, NSString *name, const void *object, NSDictionary *info) {
    *(int *)observer += [name isEqual:@"Heard"] && center == [NSNotificationCenter defaultCenter] ? [info[@"count"] intValue] : -100;
}
static BOOL check_small_functions(NSString *folder) {
    int count = 0;
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), &count, hear, @"Heard", (__bridge const void *)folder, 4);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"Heard" object:folder userInfo:@{@"count" : @3}];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"Heard" object:nil userInfo:@{@"count" : @5}];
    CHECK(count == 3);
    CHECK([_NSDictionaryOfVariableBindings(@"one, two", @1, @2) isEqual:@{@"one" : @1, @"two" : @2}]);
    CHECK([_NSDictionaryOfVariableBindings(@"one,two,three", @1, @1, @1) isEqual:@{@"one" : @1, @"two" : @1, @"three" : @1}]);

    // The digits, the stage and the build, as in CFBundle.c.
    NSDictionary *versions = @{@"1" : @0x01008000u, @"12.3.4" : @0x12348000u, @"1.2b3" : @0x01206003u, @"10.0.1d255" : @0x100120ffu,
                               @"1.2f3" : @0x01208003u, @".5" : @0x00508000u, @"1.10" : @0u, @"1.2b256" : @0u, @"one" : @0u, @"1.2.3.4" : @0u};
    int number = 0;
    for (NSString *version in versions) {
        NSString *bundle = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"Version%d.bundle", number++]];
        [[NSFileManager defaultManager] createDirectoryAtPath:bundle withIntermediateDirectories:YES attributes:nil error:NULL];
        CHECK([@{@"CFBundleVersion" : version} writeToFile:[bundle stringByAppendingPathComponent:@"Info.plist"] atomically:NO]);
        unsigned found = CFBundleGetVersionNumber([NSBundle bundleWithPath:bundle]);
        if (found != [versions[version] unsignedIntValue]) printf("%s gives %x\n", version.UTF8String, found);
        CHECK(found == [versions[version] unsignedIntValue]);
    }
    CHECK(!CFBundleGetDataPointerForName([NSBundle mainBundle], @"no such name"));
    // Where the parts of an application are.
    NSURL *place = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Version0.bundle"]];
    NSBundle *created = (__bridge_transfer id)CFBundleCreate(NULL, place);
    CHECK_TEXT([(NSURL *)(__bridge_transfer id)CFBundleCopyResourcesDirectoryURL(created) path], created.resourcePath);
    CHECK_TEXT([(NSURL *)(__bridge_transfer id)CFBundleCopyBundleURL(created) path], created.bundlePath);
    CHECK_TEXT([(NSURL *)(__bridge_transfer id)CFBundleCopyPrivateFrameworksURL(created) path], created.privateFrameworksPath);
    CHECK_TEXT([(NSURL *)(__bridge_transfer id)CFBundleCopyExecutableURL([NSBundle mainBundle]) path], [NSBundle mainBundle].executablePath);
    CHECK(!CFBundleCreate(NULL, [place URLByAppendingPathComponent:@"not there"]));
    return YES;
}

static NSString *hexadecimal(NSData *data) {
    NSMutableString *text = [NSMutableString string];
    for (NSUInteger i = 0; i < data.length; i++) [text appendFormat:@"%02x", ((const unsigned char *)data.bytes)[i]];
    return text;
}
// Has only the basic methods, and no initializer of its superclass but `init`.
@interface OwnData : NSMutableData
@end
@implementation OwnData {
    char own[64];
    NSUInteger used;
}
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length {
    [NSException raise:NSGenericException format:@"nobody may call this"];
    return nil;
}
- (NSUInteger)length {
    return used;
}
- (const void *)bytes {
    return own;
}
- (void *)mutableBytes {
    return own;
}
- (void)setLength:(NSUInteger)length {
    if (length > used) memset(own + used, 0, length - used);
    used = length;
}
@end

static BOOL check_bytes(NSString *folder) {
    // The examples of RFC 4648.
    const char *examples[][2] = {{"", ""}, {"f", "Zg=="}, {"fo", "Zm8="}, {"foo", "Zm9v"}, {"foob", "Zm9vYg=="}, {"fooba", "Zm9vYmE="}, {"foobar", "Zm9vYmFy"}};
    for (int i = 0; i < 7; i++) {
        NSData *plain = [NSData dataWithBytes:examples[i][0] length:strlen(examples[i][0])];
        NSString *encoded = [NSString stringWithUTF8String:examples[i][1]];
        CHECK([[plain base64EncodedStringWithOptions:0] isEqualToString:encoded]);
        CHECK([[[NSData alloc] initWithBase64EncodedString:encoded options:0] isEqual:plain]);
    }
    CHECK(![[NSData alloc] initWithBase64EncodedString:@"Zg=" options:0] && ![[NSData alloc] initWithBase64EncodedString:@"Zm 9v" options:0]);
    CHECK([[NSData alloc] initWithBase64EncodedString:@"Zm 9v\n" options:NSDataBase64DecodingIgnoreUnknownCharacters].length == 3);
    NSData *long_data = [NSMutableData new];
    [(NSMutableData *)long_data setLength:49];
    NSString *lines = [long_data base64EncodedStringWithOptions:NSDataBase64Encoding64CharacterLineLength | NSDataBase64EncodingEndLineWithLineFeed];
    CHECK(lines.length == 69 && [lines characterAtIndex:64] == '\n');

    OwnData *own = [[OwnData alloc] init];
    [own appendBytes:"hello" length:5];
    [own replaceBytesInRange:NSMakeRange(1, 3) withBytes:"E" length:1];
    [own replaceBytesInRange:NSMakeRange(0, 1) withBytes:"JJJ" length:3];
    CHECK([own isEqual:[@"JJJEo" dataUsingEncoding:NSASCIIStringEncoding]]);

    __block int freed = 0;
    static char memory[4] = "abc";
    @autoreleasepool {
        NSData *data = [[NSData alloc] initWithBytesNoCopy:memory length:4 deallocator:^(void *bytes, NSUInteger length) {
            freed += bytes == memory && length == 4;
        }];
        CHECK(data.bytes == memory && !freed);
        CHECK([[NSMutableData alloc] initWithData:data].mutableBytes != memory);
    }
    CHECK(freed == 1);
    // Apple: if no string can be made, the caller still has the bytes.
    char *owned = strdup("caf\xc3\xa9\xff");
    CHECK(![[NSString alloc] initWithBytesNoCopy:owned length:6 encoding:NSUTF8StringEncoding freeWhenDone:YES] && owned[0] == 'c');
    CHECK([[[NSString alloc] initWithBytesNoCopy:owned length:5 encoding:NSUTF8StringEncoding freeWhenDone:YES] isEqualToString:@"café"]);
    NSData *text = [@"abcabc" dataUsingEncoding:NSASCIIStringEncoding], *part = [@"bc" dataUsingEncoding:NSASCIIStringEncoding];
    CHECK([text rangeOfData:part options:0 range:NSMakeRange(0, 6)].location == 1);
    CHECK([text rangeOfData:part options:NSDataSearchBackwards range:NSMakeRange(0, 6)].location == 4);
    CHECK([text rangeOfData:part options:NSDataSearchAnchored range:NSMakeRange(0, 6)].location == NSNotFound);
    CHECK([text rangeOfData:part options:NSDataSearchAnchored range:NSMakeRange(4, 2)].location == 4);

    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:@"e621e1f8-C36C-495A-93FC-0C247A3E6E5F"], *other = [NSUUID UUID];
    CHECK([uuid.UUIDString isEqualToString:@"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"] && ![uuid isEqual:other]);
    CHECK([other.UUIDString characterAtIndex:14] == '4' && [[[NSUUID alloc] initWithUUIDString:other.UUIDString] isEqual:other]);
    CHECK(![[NSUUID alloc] initWithUUIDString:@"E621E1F8-C36C-495A-93FC-0C247A3E6E5"] && ![[NSUUID alloc] initWithUUIDString:@"E621E1F8+C36C-495A-93FC-0C247A3E6E5F"]);
    CFUUIDBytes bytes = CFUUIDGetUUIDBytes(uuid);
    CHECK(bytes.bytes[0] == 0xe6 && bytes.bytes[15] == 0x5f && [CFUUIDCreateFromUUIDBytes(NULL, bytes) isEqual:uuid]);
    CHECK([CFUUIDCreateString(NULL, CFUUIDCreateFromString(NULL, uuid.UUIDString)) isEqual:uuid.UUIDString]);
    CHECK(![CFUUIDCreate(NULL) isEqual:CFUUIDCreate(NULL)]);

    // Files: only a new one, and a text that does not fit.
    NSString *path = [folder stringByAppendingPathComponent:@"bytes"];
    NSError *error = nil;
    CHECK([text writeToFile:path options:NSDataWritingWithoutOverwriting error:&error]);
    CHECK(![part writeToFile:path options:NSDataWritingWithoutOverwriting error:&error] && error.code == NSFileWriteFileExistsError);
    CHECK([[[NSString alloc] initWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"abcabc"]);
    CHECK(![@"é中" writeToFile:path atomically:YES encoding:NSISOLatin1StringEncoding error:&error] && error.code == NSFileWriteInapplicableStringEncodingError);
    CHECK([[[NSData alloc] initWithContentsOfFile:path] isEqual:text]);
    CHECK([hexadecimal([@"é中" dataUsingEncoding:NSISOLatin1StringEncoding allowLossyConversion:YES]) isEqualToString:@"e93f"]);
    return YES;
}

static BOOL check_characters(void) {
    NSCharacterSet *hats = [NSCharacterSet characterSetWithCharactersInString:@"a\U0001F920"];
    CHECK([hats longCharacterIsMember:0x1f920] && ![hats longCharacterIsMember:0xf920] && [hats hasMemberInPlane:1] && ![hats hasMemberInPlane:2]);
    CHECK([hats.invertedSet longCharacterIsMember:0x10ffff] && ![hats.invertedSet characterIsMember:'a'] && [hats.invertedSet.invertedSet isEqual:hats]);
    CHECK(hats.bitmapRepresentation.length == 2 * 8192 + 1);
    CHECK([[NSCharacterSet characterSetWithBitmapRepresentation:hats.bitmapRepresentation] isEqual:hats]);
    NSMutableCharacterSet *set = [[NSCharacterSet decimalDigitCharacterSet] mutableCopy];
    [set addCharactersInString:@"xyz"];
    [set removeCharactersInRange:NSMakeRange('5', 5)];
    CHECK([set characterIsMember:'4'] && ![set characterIsMember:'5'] && [set characterIsMember:'y'] && [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:'5']);
    [set invert];
    [set addCharactersInString:@"4"];
    CHECK([set characterIsMember:'4'] && ![set characterIsMember:'y'] && [set characterIsMember:'5']);
    [set formIntersectionWithCharacterSet:[NSCharacterSet alphanumericCharacterSet]];
    CHECK([set characterIsMember:'q'] && ![set characterIsMember:'-'] && ![set characterIsMember:'x']);
    [set formUnionWithCharacterSet:hats];
    CHECK([set isSupersetOfSet:hats] && ![hats isSupersetOfSet:set]);

    NSString *plain = @"a b/ü?100%";
    NSString *escaped = [plain stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
    CHECK([escaped isEqualToString:@"a%20b/%C3%BC%3F100%25"] && [escaped.stringByRemovingPercentEncoding isEqualToString:plain]);
    CHECK(!@"100%".stringByRemovingPercentEncoding && !@"%ff".stringByRemovingPercentEncoding);
    CHECK([@"hello wORLD, it's me" .capitalizedString isEqualToString:@"Hello World, It's Me"]);
    NSMutableArray *lines = [NSMutableArray array];
    [@"one\r\ntwo\n\nfour" enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) { [lines addObject:line]; }];
    CHECK([lines isEqual:@[ @"one", @"two", @"", @"four" ]]);
    CHECK(NSEqualRanges([@"one\ntwo\nsix" lineRangeForRange:NSMakeRange(5, 1)], NSMakeRange(4, 4)));
    char bytes[8];
    NSUInteger used;
    NSRange rest;
    // Only whole characters: the last one needs three bytes, and two are left.
    CHECK([@"abc中" getBytes:bytes maxLength:5 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, 4) remainingRange:&rest]);
    CHECK(used == 3 && rest.location == 3 && rest.length == 1 && !memcmp(bytes, "abc", 3));
    // Nor half of one that has two units, not even with a stand-in for what does not fit.
    CHECK([@"ab\U0001F920" getBytes:bytes maxLength:5 usedLength:&used encoding:NSUTF8StringEncoding options:1 range:NSMakeRange(0, 4) remainingRange:&rest]);
    CHECK(used == 2 && rest.location == 2 && rest.length == 2);
    CHECK(![@"\U0001F920" getBytes:bytes maxLength:3 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, 2) remainingRange:&rest] && !used);
    NSString *twice = [@"" stringByPaddingToLength:3000 withString:@"xy" startingAtIndex:0];
    CHECK([twice getBytes:NULL maxLength:0 usedLength:&used encoding:NSUnicodeStringEncoding options:2 range:NSMakeRange(0, 3000) remainingRange:NULL] && used == 6002);
    return YES;
}

// Most cases are from TestScanner.swift and TestURLComponents.swift in
// swift-corelibs-foundation, the limits from Apple's pages.
static BOOL check_scanner(void) {
    double real;
    int small;
    long long large;
    unsigned hex;
    unsigned long long wide;
    NSString *text = nil;
    NSScanner *scanner = [NSScanner scannerWithString:@" 3.14   -89.1 0.0 -4.E-4 100.99  "];
    CHECK([scanner scanDouble:&real] && real == 3.14 && [scanner scanDouble:&real] && real == -89.1);
    CHECK([scanner scanDouble:&real] && real == 0 && [scanner scanDouble:&real] && real == -4e-4);
    CHECK([scanner scanInt:&small] && small == 100 && [scanner scanDouble:&real] && real == 0.99 && scanner.isAtEnd);
    scanner = [NSScanner scannerWithString:@"0.5 bla 0. .1 . 1e2 e+3 1e+x"];
    CHECK([scanner scanDouble:&real] && real == 0.5 && ![scanner scanDouble:&real] && scanner.scanLocation == 3);
    CHECK([scanner scanString:@"BLA" intoString:&text] && [text isEqualToString:@"bla"]);
    CHECK([scanner scanDouble:&real] && real == 0 && [scanner scanDouble:&real] && real == 0.1 && ![scanner scanDouble:&real]);
    CHECK([scanner scanString:@"." intoString:NULL] && [scanner scanDouble:&real] && real == 100 && ![scanner scanDouble:NULL]);
    CHECK([scanner scanString:@"e+3" intoString:NULL] && [scanner scanDouble:&real] && real == 1 && [scanner scanString:@"e+x" intoString:NULL]);
    scanner = [NSScanner scannerWithString:@" 9 0xF 0x00098 0x980000000 0x980000000 acdcg0XACDCg0xg fFfffffE"];
    CHECK([scanner scanHexInt:&hex] && hex == 9 && [scanner scanHexInt:&hex] && hex == 15 && [scanner scanHexInt:&hex] && hex == 0x98);
    CHECK([scanner scanHexInt:&hex] && hex == ~0u && [scanner scanHexLongLong:&wide] && wide == 0x980000000);
    CHECK([scanner scanHexInt:&hex] && hex == 0xacdc && [scanner scanString:@"g" intoString:NULL] && [scanner scanHexInt:&hex] && hex == 0xacdc);
    CHECK([scanner scanString:@"g" intoString:NULL] && [scanner scanHexInt:&hex] && !hex && [scanner scanString:@"xg" intoString:NULL]);
    CHECK([scanner scanHexLongLong:&wide] && wide == 0xfffffffe && scanner.isAtEnd && ![scanner scanHexInt:&hex]);
    scanner = [NSScanner scannerWithString:@"2147483647 -2147483648 21474836470 -99999999999999999999 9223372036854775807 - 42 +7"];
    CHECK([scanner scanInt:&small] && small == INT32_MAX && [scanner scanInt:&small] && small == INT32_MIN && [scanner scanInt:&small] && small == INT32_MAX);
    CHECK([scanner scanLongLong:&large] && large == INT64_MIN && [scanner scanLongLong:&large] && large == INT64_MAX);
    CHECK([scanner scanInt:&small] && small == -42 && [scanner scanUnsignedLongLong:&wide] && wide == 7);

    scanner = [NSScanner scannerWithString:@"  key = some value; End"];
    CHECK([scanner scanUpToString:@"=" intoString:&text] && [text isEqualToString:@"key "] && ![scanner scanUpToString:@"=" intoString:&text]);
    CHECK([scanner scanString:@"=" intoString:NULL] && [scanner scanUpToCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@";,"] intoString:&text]);
    CHECK([text isEqualToString:@"some value"] && [scanner scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@";"] intoString:&text]);
    scanner.caseSensitive = YES;
    CHECK(![scanner scanString:@"end" intoString:NULL] && [scanner scanUpToString:@"end" intoString:&text] && [text isEqualToString:@"End"] && scanner.isAtEnd);
    CHECK([THROWN(scanner.scanLocation = 99) isEqualToString:NSRangeException]);
    scanner.scanLocation = 0;
    scanner.charactersToBeSkipped = nil;
    return ![scanner scanString:@"key" intoString:NULL];
}

static BOOL check_url_components(void) {
    NSURLComponents *parts = [NSURLComponents componentsWithString:@"https://me:a%40b@example.com:8080/foo/b%20r;v=1?feed%20me=1&&=x&y=&z#top"];
    CHECK([parts.scheme isEqualToString:@"https"] && [parts.user isEqualToString:@"me"] && [parts.password isEqualToString:@"a@b"] && parts.port.intValue == 8080);
    CHECK([parts.host isEqualToString:@"example.com"] && [parts.path isEqualToString:@"/foo/b r;v=1"] && [parts.percentEncodedPath isEqualToString:@"/foo/b%20r;v=1"]);
    CHECK_TEXT(parts.string, @"https://me:a%40b@example.com:8080/foo/b%20r;v=1?feed%20me=1&&=x&y=&z#top");
    NSArray *items = parts.queryItems;
    CHECK(items.count == 5 && [items[0] isEqual:[NSURLQueryItem queryItemWithName:@"feed me" value:@"1"]]);
    CHECK([[items[1] name] isEqualToString:@""] && ![items[1] value] && [[items[2] name] isEqualToString:@""] && [[items[2] value] isEqualToString:@"x"]);
    CHECK([[items[3] value] isEqualToString:@""] && ![items[4] value] && [[parts.percentEncodedQueryItems[0] name] isEqualToString:@"feed%20me"]);

    parts = [NSURLComponents componentsWithString:@"https://www.swift.org"];
    NSURL *base = [NSURL URLWithString:@"https://www.example.com"];
    CHECK([parts.path isEqualToString:@""] && !parts.queryItems && !parts.query);
    parts.path = @"/path/to/file with space.html";
    parts.query = @"id=23&search=Foo Bar";
    CHECK_TEXT(parts.string, @"https://www.swift.org/path/to/file%20with%20space.html?id=23&search=Foo%20Bar");
    CHECK_TEXT([parts URLRelativeToURL:base].absoluteString, parts.string);
    parts.queryItems = @[ [NSURLQueryItem queryItemWithName:@"a&b" value:@"c=d e?"], [NSURLQueryItem queryItemWithName:@"f" value:nil] ];
    CHECK_TEXT(parts.URL.query, @"a%26b=c%3Dd%20e?&f");
    NSURLComponents *copy = [parts copy];
    CHECK([copy isEqual:parts] && copy.hash == parts.hash);
    copy.queryItems = @[];
    CHECK(![copy isEqual:parts] && [copy.query isEqualToString:@""] && copy.queryItems.count == 0 && copy.queryItems);
    parts.path = @"path"; // must start with a slash after a host
    CHECK(!parts.string && !parts.URL);
    parts = [NSURLComponents new];
    CHECK_TEXT(parts.URL.absoluteString, @"");
    parts.path = @"path/to/file with space.html";
    CHECK_TEXT([parts URLRelativeToURL:base].absoluteString, @"https://www.example.com/path/to/file%20with%20space.html");
    parts.path = @"//path";
    CHECK(!parts.string);
    CHECK([THROWN(parts.scheme = @"1x") isEqualToString:NSInvalidArgumentException] && THROWN(parts.port = @-1) && THROWN(parts.percentEncodedQuery = @"a b"));

    parts = [NSURLComponents componentsWithString:@"http://[::1]:80/"];
    CHECK([parts.host isEqualToString:@"[::1]"] && parts.port.intValue == 80);
    CHECK(![NSURLComponents componentsWithString:@"http://a:x/"] && ![NSURLComponents componentsWithString:@"http://a/b c"] && ![NSURLComponents componentsWithString:@"/%zz"]);
    CHECK(![NSURL URLWithString:@"http://a/b c" encodingInvalidCharacters:NO] && ![NSURL URLWithString:@"http://a b/" encodingInvalidCharacters:YES]);
    CHECK_TEXT([NSURL URLWithString:@"http://a/b c%20?d%20e" encodingInvalidCharacters:YES].absoluteString, @"http://a/b%20c%2520?d%20e");
    return YES;
}

// Most cases are from TestNumberFormatter.swift in swift-corelibs-foundation.
static NSNumberFormatter *numbers(NSNumberFormatterStyle style) {
    NSNumberFormatter *result = [NSNumberFormatter new];
    result.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
    result.numberStyle = style;
    return result;
}
static BOOL check_number_formats(void) {
    struct {
        NSNumberFormatterStyle style;
        double value;
        __unsafe_unretained NSString *text;
    } cases[] = {{NSNumberFormatterNoStyle, 1234.5, @"1234"},          {NSNumberFormatterNoStyle, 1235.5, @"1236"},
                 {NSNumberFormatterDecimalStyle, 1234567.8915, @"1,234,567.892"}, {NSNumberFormatterDecimalStyle, 0, @"0"},
                 {NSNumberFormatterDecimalStyle, -0.0625, @"-0.062"},  {NSNumberFormatterDecimalStyle, 0.9996, @"1"},
                 {NSNumberFormatterDecimalStyle, 1e-300, @"0"},        {NSNumberFormatterDecimalStyle, 1e21, @"1,000,000,000,000,000,000,000"},
                 {NSNumberFormatterCurrencyStyle, 0.001, @"$0.00"},    {NSNumberFormatterCurrencyStyle, -123456.7, @"-$123,456.70"},
                 {NSNumberFormatterCurrencyStyle, 2.675, @"$2.68"},    {NSNumberFormatterCurrencyAccountingStyle, -1.5, @"($1.50)"},
                 {NSNumberFormatterCurrencyISOCodeStyle, 1234567890, @"USD\u00a01,234,567,890.00"},
                 {NSNumberFormatterPercentStyle, 0.01, @"1%"},         {NSNumberFormatterPercentStyle, 1.234, @"123%"},
                 {NSNumberFormatterPercentStyle, 123456.7, @"12,345,670%"},
                 {NSNumberFormatterScientificStyle, 0.01, @"1E-2"},    {NSNumberFormatterScientificStyle, 123456.7, @"1.234567E5"},
                 {NSNumberFormatterScientificStyle, 0, @"0E0"},        {NSNumberFormatterOrdinalStyle, 0.01, @"0th"},
                 {NSNumberFormatterOrdinalStyle, 123.4, @"123rd"},     {NSNumberFormatterOrdinalStyle, 42, @"42nd"},
                 {NSNumberFormatterOrdinalStyle, 111, @"111th"}};
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        CHECK_TEXT([numbers(cases[i].style) stringFromNumber:@(cases[i].value)], cases[i].text);
    }
    CHECK_TEXT([numbers(NSNumberFormatterDecimalStyle) stringFromNumber:@INT64_MIN], @"-9,223,372,036,854,775,808");
    CHECK_TEXT([numbers(NSNumberFormatterDecimalStyle) stringFromNumber:[NSDecimalNumber decimalNumberWithString:@"12345678901234567890.125"]], @"12,345,678,901,234,567,890.125");

    NSNumberFormatter *format = numbers(NSNumberFormatterNoStyle);
    format.minimumIntegerDigits = format.maximumIntegerDigits = 3;
    CHECK_TEXT([format stringFromNumber:@1000], @"000");
    format.numberStyle = NSNumberFormatterDecimalStyle; // what was set stays
    CHECK_TEXT([format stringFromNumber:@0.1], @"000.1");
    format = numbers(NSNumberFormatterCurrencyStyle);
    format.minimumIntegerDigits = 0;
    CHECK_TEXT([format stringFromNumber:@0], @"$.00");
    format.currencyCode = @"GBP";
    format.currencyDecimalSeparator = @"_";
    CHECK_TEXT([format stringFromNumber:@3.02], @"\u00a33_02");
    format = numbers(NSNumberFormatterNoStyle);
    format.minimumFractionDigits = 3;
    format.decimalSeparator = @"-";
    CHECK_TEXT([format stringFromNumber:@42], @"42-000");
    format = numbers(NSNumberFormatterNoStyle);
    format.usesGroupingSeparator = YES;
    format.groupingSeparator = @"_";
    format.groupingSize = 3;
    format.secondaryGroupingSize = 2;
    CHECK_TEXT([format stringFromNumber:@42000000], @"4_20_00_000");
    format = numbers(NSNumberFormatterDecimalStyle);
    format.maximumSignificantDigits = 3;
    CHECK_TEXT([format stringFromNumber:@123456], @"123,000");
    CHECK_TEXT([format stringFromNumber:@0.0012345], @"0.00123");
    static const char *const rounded[] = {"3 -2", "2 -3", "2 -2", "3 -3", "2 -2", "2 -2", "3 -3"}; // 2.5 and -2.5
    for (int mode = NSNumberFormatterRoundCeiling; mode <= NSNumberFormatterRoundHalfUp; mode++) {
        format = numbers(NSNumberFormatterNoStyle);
        format.roundingMode = mode;
        NSString *both = [NSString stringWithFormat:@"%@ %@", [format stringFromNumber:@2.5], [format stringFromNumber:@-2.5]];
        CHECK_TEXT(both, @(rounded[mode]));
    }
    CHECK_TEXT([format stringFromNumber:@(__builtin_nan(""))], @"NaN");
    CHECK_TEXT([format stringFromNumber:@(-__builtin_inf())], @"-\u221e");

    // Reading. Apple's page: spaces at the ends do not count, other characters do.
    format = numbers(NSNumberFormatterDecimalStyle);
    NSNumber *number = [format numberFromString:@" 5 "];
    CHECK(number.intValue == 5 && !strcmp(number.objCType, "q") && [[format numberFromString:@"-1,234.5"] doubleValue] == -1234.5);
    CHECK([[format numberFromString:@"1.5E3"] doubleValue] == 1500 && [[format numberFromString:@"9223372036854775807"] longLongValue] == INT64_MAX);
    CHECK([[format numberFromString:@"-9223372036854775808"] longLongValue] == INT64_MIN && [[format numberFromString:@"9223372036854775808"] doubleValue] == 0x1p63);
    for (NSString *text in @[ @"", @"-", @"5x", @"1 2", @"1.2.3", @"E5", @"1E", @",5", @"abc" ]) CHECK(![format numberFromString:text]);
    CHECK(![format numberFromString:nil] && ![numbers(NSNumberFormatterNoStyle) numberFromString:@"1,234"]);
    CHECK([[numbers(NSNumberFormatterPercentStyle) numberFromString:@"12.5%"] doubleValue] == 0.125 && ![numbers(NSNumberFormatterPercentStyle) numberFromString:@"12"]);
    CHECK([[numbers(NSNumberFormatterCurrencyStyle) numberFromString:@"-$1,000.25"] doubleValue] == -1000.25);
    format.maximum = @10;
    CHECK(![format numberFromString:@"11"] && [format numberFromString:@"10"] && [[format copy] maximum].intValue == 10);
    format.allowsFloats = NO;
    return ![format numberFromString:@"1.5"] && THROWN(format.numberStyle = NSNumberFormatterSpellOutStyle);
}

// Results from the tests of swift-corelibs-foundation.
static BOOL check_byte_counts(void) {
    const struct {
        long long count;
        __unsafe_unretained NSString *file, *memory, *exact;
    } cases[] = {{0, @"Zero KB", @"Zero KB", @"Zero KB"},           {1, @"1 byte", @"1 byte", @"1 byte"},
                 {999, @"999 bytes", @"999 bytes", @"999 bytes"},   {1023, @"1 KB", @"1,023 bytes", @"1.02 KB"},
                 {900000, @"900 KB", @"879 KB", @"900 KB"},         {123456789, @"123.5 MB", @"117.7 MB", @"123 MB"},
                 {-1234567898, @"-1.23 GB", @"-1.15 GB", @"-1.23 GB"}, {12345678987, @"12.35 GB", @"11.5 GB", @"12.3 GB"}};
    NSByteCountFormatter *exact = [NSByteCountFormatter new];
    exact.adaptive = NO;
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        CHECK([[NSByteCountFormatter stringFromByteCount:cases[i].count countStyle:NSByteCountFormatterCountStyleFile] isEqual:cases[i].file]);
        CHECK([[NSByteCountFormatter stringFromByteCount:cases[i].count countStyle:NSByteCountFormatterCountStyleMemory] isEqual:cases[i].memory]);
        CHECK([[exact stringFromByteCount:cases[i].count] isEqual:cases[i].exact]);
    }
    NSByteCountFormatter *some = [NSByteCountFormatter new];
    some.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseGB;
    CHECK([[some stringFromByteCount:550000000] isEqual:@"550,000 KB"] && [[some stringFromByteCount:5500000000] isEqual:@"5.5 GB"]);
    some.includesActualByteCount = YES;
    CHECK([[some stringForObjectValue:@5500] isEqual:@"6 KB (5,500 bytes)"] && ![some stringForObjectValue:@"5"]);
    some.includesUnit = NO;
    CHECK([[some stringFromByteCount:0] isEqual:@"0"]);
    some = [NSKeyedUnarchiver unarchiveObjectWithData:[NSKeyedArchiver archivedDataWithRootObject:some]];
    return !some.includesUnit && some.includesCount && some.allowedUnits == (NSByteCountFormatterUseKB | NSByteCountFormatterUseGB);
}

static BOOL check_url_parts(void) {
    // Programs of newer Xcodes find this class in CFNetwork.
    void *network = dlopen("/System/Library/Frameworks/CFNetwork.framework/CFNetwork", 2);
    CHECK(network && dlsym(network, "OBJC_CLASS_$_NSMutableURLRequest") == (__bridge void *)[NSMutableURLRequest class]);
    NSURL *url = [NSURL URLWithString:@"https://me:secret@example.com:8080/a/b.tar.gz?q=1&r=%20#top"];
    CHECK([url.host isEqualToString:@"example.com"] && url.port.intValue == 8080 && [url.user isEqualToString:@"me"] && [url.password isEqualToString:@"secret"]);
    CHECK([url.query isEqualToString:@"q=1&r=%20"] && [url.fragment isEqualToString:@"top"] && [url.pathComponents isEqual:@[ @"/", @"a", @"b.tar.gz" ]]);
    NSURL *address = [NSURL URLWithString:@"http://[::1]:80/"];
    CHECK([address.host isEqualToString:@"::1"] && address.port.intValue == 80 && !address.query && !address.fragment && !address.user);
    NSURL *file = [NSURL fileURLWithPath:@"/x/y/z.txt" isDirectory:NO];
    CHECK([file.URLByDeletingLastPathComponent.absoluteString isEqualToString:@"file:///x/y/"] && file.URLByDeletingLastPathComponent.hasDirectoryPath);
    CHECK([file.URLByDeletingPathExtension.path isEqualToString:@"/x/y/z"] && !file.hasDirectoryPath);
    CHECK([[file URLByAppendingPathExtension:@"gz"].path isEqualToString:@"/x/y/z.txt.gz"]);
    CHECK([[file URLByAppendingPathComponent:@"q r" isDirectory:YES].absoluteString isEqualToString:@"file:///x/y/z.txt/q%20r/"]);
    CHECK([[NSURL URLWithString:@"http://a/b/../c/./d"].standardizedURL.absoluteString isEqualToString:@"http://a/c/d"]);

    NSError *error = [NSError errorWithDomain:@"Test" code:3 userInfo:nil];
    CHECK(!error.localizedFailureReason);
    [NSError setUserInfoValueProviderForDomain:@"Test" provider:^id(NSError *asked, NSString *key) {
        return [key isEqualToString:NSLocalizedDescriptionKey] ? [NSString stringWithFormat:@"number %ld", asked.code] : nil;
    }];
    CHECK([error.localizedDescription isEqualToString:@"number 3"] && !error.localizedFailureReason);
    CHECK([error isEqual:[NSError errorWithDomain:@"Test" code:3 userInfo:nil]] && ![error isEqual:[NSError errorWithDomain:@"Test" code:4 userInfo:nil]]);

    NSUInteger size, alignment;
    CHECK(*NSGetSizeAndAlignment("{one=cq}i", &size, &alignment) == 'i' && size == 16 && alignment == 8);
    CHECK([[NSNumber alloc] initWithUnsignedLongLong:~0ull].unsignedLongLongValue == ~0ull && [[NSNumber alloc] initWithBool:YES] == @YES);
    CHECK(NSEqualRanges([NSValue valueWithRange:NSMakeRange(3, 4)].rangeValue, NSMakeRange(3, 4)));
    CHECK(__builtin_fabs(NSDate.timeIntervalSinceReferenceDate - [NSDate date].timeIntervalSinceReferenceDate) < 5);
    // An object as a key, by its address: equal text in another object is another key.
    NSMutableString *held = [NSMutableString stringWithString:@"key"], *same = [held mutableCopy];
    __weak id watched;
    @autoreleasepool {
        NSObject *object = [NSObject new];
        watched = object;
        CHECK([NSValue valueWithNonretainedObject:object].nonretainedObjectValue == object);
    }
    CHECK(!watched && ![NSValue valueWithNonretainedObject:nil].nonretainedObjectValue);
    NSDictionary *by_object = @{[NSValue valueWithNonretainedObject:held] : @1};
    CHECK([by_object[[NSValue valueWithNonretainedObject:held]] isEqual:@1] && !by_object[[NSValue valueWithNonretainedObject:same]]);
    NSNumber *none = [NSNumber numberWithDouble:__builtin_nan("")];
    CHECK([none isEqual:[NSNumber numberWithDouble:__builtin_nan("")]] && ![none isEqual:@0] && ![@1.5 isEqual:none]);
    CHECK([none compare:@-1] == NSOrderedDescending && [none compare:@1] == NSOrderedAscending && [@-1.5 compare:none] == NSOrderedAscending);
    CHECK([@-0.0 compare:@0.0] == NSOrderedAscending && [@-0.0 isEqual:@0]);

    NSNotification *note = [NSNotification notificationWithName:@"a" object:url userInfo:@{@"b" : @1}];
    CHECK([note isEqual:[NSNotification notificationWithName:@"a" object:url userInfo:@{@"b" : @1}]]);
    CHECK(![note isEqual:[NSNotification notificationWithName:@"a" object:url userInfo:@{@"b" : @2}]] && ![note isEqual:[NSNotification notificationWithName:@"a" object:url]]);
    return YES;
}

static BOOL holds(NSString *format, id object) { return [[NSPredicate predicateWithFormat:format] evaluateWithObject:object]; }
static id value_of(NSString *format) { return [[NSExpression expressionWithFormat:format] expressionValueWithObject:nil context:nil]; }

// The examples of Apple's Predicate Programming Guide come first.
// The older escapes. The rules are those of CFURL.c.
extern const void *const kCFAllocatorDefault, *const kCFAllocatorMalloc, *const kCFAllocatorNull;
NSString *CFURLCreateStringByAddingPercentEscapes(const void *allocator, NSString *string, NSString *kept, NSString *added, unsigned encoding)
    __attribute__((cf_returns_retained));
NSString *CFURLCreateStringByReplacingPercentEscapes(const void *allocator, NSString *string, NSString *kept) __attribute__((cf_returns_retained));
static BOOL check_old_escapes(NSString *folder) {
    enum { UTF8 = 0x8000100 };
    CHECK([[@"a b/ü%[\U0001f98a]?x=1&y" stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] isEqual:@"a%20b/%C3%BC%25%5B%F0%9F%A6%8A%5D?x=1&y"]);
    CHECK([[@"ü" stringByAddingPercentEscapesUsingEncoding:NSISOLatin1StringEncoding] isEqual:@"%FC"] && ![@"\u4e00" stringByAddingPercentEscapesUsingEncoding:NSISOLatin1StringEncoding]);
    CHECK([CFURLCreateStringByAddingPercentEscapes(kCFAllocatorDefault, @"a#b/c d&", @"#", @"/&", UTF8) isEqual:@"a#b%2Fc%20d%26"]);
    CHECK([[@"%41%C3%BC%2f+" stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] isEqual:@"Aü/+"]);
    CHECK(![@"%4" stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] && ![@"%zz1" stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding]);
    CHECK(![@"%FC" stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding]);
    CHECK([CFURLCreateStringByReplacingPercentEscapes(NULL, @"%41%2F%42", @"/") isEqual:@"A%2FB"] && [CFURLCreateStringByReplacingPercentEscapes(NULL, @"%41", nil) isEqual:@"%41"]);
    CHECK(!kCFAllocatorDefault && kCFAllocatorMalloc && kCFAllocatorNull != kCFAllocatorMalloc);

    NSURL *url = [NSURL fileURLWithPathComponents:@[ @"/", folder, @"old escapes" ]];
    NSError *error = nil;
    CHECK(![NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error] && error.code == NSFileReadNoSuchFileError);
    CHECK(![NSFileHandle fileHandleForReadingFromURL:url error:&error] && error.code == NSFileReadNoSuchFileError);
    CHECK([@"text" writeToURL:url atomically:NO encoding:NSUTF8StringEncoding error:&error]);
    CHECK([[NSString stringWithContentsOfFile:url.path encoding:NSUTF8StringEncoding error:&error] isEqual:@"text"]);
    CHECK([[NSFileHandle fileHandleForReadingFromURL:url error:&error] readDataToEndOfFile].length == 4);
    CHECK([NSStringFromProtocol(@protocol(NSCopying)) isEqual:@"NSCopying"] && NSProtocolFromString(@"NSCopying") == @protocol(NSCopying) && !NSProtocolFromString(@"none"));
    return [[NSDate dateWithTimeInterval:5 sinceDate:[NSDate distantPast]] timeIntervalSinceDate:[NSDate distantPast]] == 5;
}

static BOOL check_predicates(void) {
    NSPredicate *like = [NSPredicate predicateWithFormat:@"%K like %@", @"firstName", @"Adam"];
    CHECK_TEXT(like.predicateFormat, @"firstName LIKE \"Adam\"");
    CHECK([like evaluateWithObject:@{@"firstName" : @"Adam"}] && ![like evaluateWithObject:@{@"firstName" : @"Eve"}] && ![like evaluateWithObject:@{}]);
    CHECK([[NSPredicate predicateWithFormat:@"%K like '%@'", @"firstName"] evaluateWithObject:@{@"firstName" : @"%@"}]);
    CHECK([[NSPredicate predicateWithFormat:@"SELF like[c] %@", @"prefix*suffix"] evaluateWithObject:@"prefixxxxxxsuffix"]);
    NSPredicate *product = [NSPredicate predicateWithFormat:@"SELF like[c] %@*%@", @"prefix", @"suffix"];
    CHECK_TEXT(THROWN([product evaluateWithObject:@"prefixxxxxxsuffix"]), NSInvalidArgumentException);
    NSString *reason = nil;
    @try {
        [NSPredicate predicateWithFormat:@"SELF like[c] %@*", @"prefix"];
    } @catch (NSException *exception) {
        reason = exception.reason;
    }
    CHECK_TEXT(reason, @"Unable to parse the format string \"SELF like[c] %@*\"");
    NSPredicate *between = [NSPredicate predicateWithFormat:@"attributeName BETWEEN %@", @[ @1, @10 ]];
    CHECK([between evaluateWithObject:@{@"attributeName" : @5}] && [between evaluateWithObject:@{@"attributeName" : @10}] && ![between evaluateWithObject:@{@"attributeName" : @11}]);

    NSPredicate *template = [NSPredicate predicateWithFormat:@"lastName like[c] $LAST_NAME"];
    CHECK_TEXT([template predicateWithSubstitutionVariables:@{@"LAST_NAME" : @"Turner"}].predicateFormat, @"lastName LIKE[c] \"Turner\"");
    CHECK([template evaluateWithObject:@{@"lastName" : @"TURNER"} substitutionVariables:@{@"LAST_NAME" : @"turner"}]);
    CHECK(THROWN([template evaluateWithObject:@{@"lastName" : @"TURNER"}]));
    NSPredicate *date = [[NSPredicate predicateWithFormat:@"date = $DATE"] predicateWithSubstitutionVariables:@{@"DATE" : [NSNull null]}];
    CHECK_TEXT(date.predicateFormat, @"date == <null>");
    CHECK([date evaluateWithObject:@{}] && holds(@"firstName = nil", @{}) && holds(@"firstName = nil", @{@"firstName" : [NSNull null]}));

    NSArray *genes = @[ @"TATACCATGGGCCATCATCATCATCATCATCATCATCATCATCACAG", @"CGGGATCCCTATCAAGGCACCTCTTCG", @"CATGCCATGGATACCAACGAGTCCGAAC", @"CAT", @"CATCATCATGTCT", @"DOG" ];
    CHECK([[genes filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF MATCHES '.*(CAT){3,}(?!CA).*'"]] isEqual:@[ @"CATCATCATGTCT" ]]);
    NSArray *books = @[ @"123456789X", @"987654321x", @"1234567890", @"12345X", @"1234567890X" ], *valid = @[ @"123456789X", @"987654321x", @"1234567890" ];
    CHECK([[books filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF MATCHES '\\\\d{10}|\\\\d{9}[Xx]'"]] isEqual:valid]);
    CHECK_TEXT(THROWN(holds(@"SELF MATCHES '('", @"a")), NSInvalidArgumentException);

    NSArray *staff = @[ @{@"name" : @"Ben", @"age" : @30}, @{@"name" : @"Zoë", @"age" : @17}, @{@"age" : @40} ];
    NSDictionary *team = @{@"staff" : staff, @"size" : @3, @"all" : [NSSet setWithArray:staff]};
    CHECK(holds(@"ANY staff.age < 18", team) && !holds(@"ALL staff.age < 18", team) && !holds(@"NONE staff.age < 18", team) && holds(@"SOME #all.age == 40", team));
    CHECK([[team valueForKeyPath:@"all.name"] isEqual:[NSSet setWithArray:@[ @"Ben", @"Zoë" ]]] && [[team valueForKeyPath:@"all.@count"] isEqual:@3]);
    CHECK(holds(@"SUBQUERY(staff, $x, $x.age > 18 AND $x.name != nil).@count == 1", team) && holds(@"staff.@count = #size", team));
    CHECK(holds(@"staff[FIRST].name = 'Ben' && staff[LAST].age = 40 && staff[SIZE] = 3 && staff[1].age = 17", team));
    CHECK(holds(@"name IN {'Ben', 'Melissa', 'Nick'}", staff[0]) && !holds(@"name IN {'Ben', 'Melissa', 'Nick'}", staff[1]) && holds(@"SELF IN 'team'", @"tea"));
    CHECK([[NSPredicate predicateWithFormat:@"SELF IN %@", @{@"a" : @"b"}] evaluateWithObject:@"b"] && ![[NSPredicate predicateWithFormat:@"SELF IN %@", @{@"a" : @"b"}] evaluateWithObject:@"a"]);
    CHECK(!holds(@"name > 'A'", staff[2]) && !holds(@"name BEGINSWITH 'B'", staff[2]) && holds(@"name BEGINSWITH 'B' AND name ENDSWITH 'n' AND name CONTAINS 'e'", staff[0]));

    CHECK(holds(@"name ==[d] 'Zoe'", staff[1]) && holds(@"name ==[cd] 'ZOE'", staff[1]) && !holds(@"name ==[c] 'ZOE'", staff[1]) && !holds(@"name == 'Zoe'", staff[1]));
    CHECK(holds(@"SELF matches[n] '.lan'", @"Alan") && !holds(@"SELF matches[cn] '.lan'", @"ALAN") && holds(@"SELF matches[cd] '.LAN'", @"élan") && !holds(@"SELF ==[cn] 'A'", @"a"));
    CHECK(holds(@"SELF LIKE 'a?c*'", @"abcdef") && !holds(@"SELF LIKE 'a?c'", @"abcdef") && holds(@"SELF LIKE '*b*f'", @"abcdeff") && holds(@"SELF LIKE '*'", @""));
    CHECK(holds(@"TRUEPREDICATE", nil) && holds(@"not FalsePredicate or falsepredicate", nil) && holds(@"((#size)) = 3 AND (NOT (#size > 3 || #size < 3))", team));
    CHECK(holds(@"SELF == \"\\x41\\u00e9\\102\"", @"AéB") && holds(@"0x1F = 31 AND 0b101 = 5 AND 0o17 = 15 AND 9.2e-5 < 1", nil));
    for (NSString *wrong in @[ @"", @"a", @"a ==", @"== b", @"a == b c", @"(a == b", @"a == 'b", @"a ==[x] b", @"a == ?", @"AND == 1", @"%@", @"a == 0xg", @"nothing(1) == 1" ]) {
        CHECK_TEXT(THROWN([NSPredicate predicateWithFormat:wrong argumentArray:@[]]), NSInvalidArgumentException);
    }
    CHECK([[NSPredicate predicateWithFormat:@"a == %d AND b == %f AND c == %s AND d == %ld", 1, 2.5, "three", 1l << 40] evaluateWithObject:@{@"a" : @1, @"b" : @2.5, @"c" : @"three", @"d" : @(1l << 40)}]);

    // Apple: an AND without parts holds, and an OR does not.
    CHECK([[NSCompoundPredicate andPredicateWithSubpredicates:@[]] evaluateWithObject:nil] && ![[NSCompoundPredicate orPredicateWithSubpredicates:@[]] evaluateWithObject:nil]);
    // As in TestNSPredicate.swift of swift-corelibs-foundation.
    NSPredicate *is_short = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *variables) { return [object length] < 3; }];
    NSArray *texts = @[ @"1", @"12", @"123", @"1234" ], *two = @[ @"1", @"12" ];
    NSMutableArray *changed = [texts mutableCopy];
    NSMutableSet *set = [NSMutableSet setWithArray:texts];
    [changed filterUsingPredicate:is_short];
    [set filterUsingPredicate:is_short];
    CHECK([[texts filteredArrayUsingPredicate:is_short] isEqual:two] && [changed isEqual:two] && [set isEqual:[NSSet setWithArray:two]]);
    CHECK([[[NSSet setWithArray:texts] filteredSetUsingPredicate:is_short] isEqual:set] && [[NSPredicate predicateWithValue:YES] isEqual:[NSPredicate predicateWithValue:YES]]);
    return YES;
}

static BOOL check_expressions(void) {
    // The first two results are NSHipster's, the next Apple's.
    CHECK([value_of(@"4 + 5 - 2**3") intValue] == 1);
    double spread = [value_of(@"stddev({1, 2, 3, 4, 4, 5, 9, 11})") doubleValue];
    CHECK(spread > 3.21859 && spread < 3.2186);
    NSExpression *numbers = [NSExpression expressionForConstantValue:@[ @20, @40 ]];
    CHECK([[[NSExpression expressionForFunction:@"sum:" arguments:@[ numbers ]] expressionValueWithObject:nil context:nil] isEqual:@60]);
    CHECK_TEXT(THROWN([NSExpression expressionForFunction:@"nothing:" arguments:@[ numbers ]]), NSInvalidArgumentException);
    CHECK_TEXT(THROWN(numbers.keyPath), NSInvalidArgumentException);
    // Whole numbers stay whole.
    CHECK([value_of(@"7 / 2") isEqual:@3] && [value_of(@"7.0 / 2") isEqual:@3.5] && [value_of(@"2 + 3 * -4") isEqual:@-10] && [value_of(@"(2 + 3) * 4") isEqual:@20]);
    CHECK([value_of(@"-9223372036854775807 - 1") longLongValue] / -1.0 > 9.2e18 && [value_of(@"(-9223372036854775807 - 1) / -1") doubleValue] > 9.2e18);
    CHECK([value_of(@"max({3, 9, 4})") isEqual:@9] && [value_of(@"average({1, 2, 6})") isEqual:@3] && [value_of(@"median({5, 1, 3})") isEqual:@3] && [value_of(@"mode({1, 2, 2})") isEqual:@[ @2 ]]);
    CHECK([value_of(@"uppercase('abc')") isEqual:@"ABC"] && [value_of(@"abs(-3)") isEqual:@3] && [value_of(@"{1, 'a'}") isEqual:@[ @1, @"a" ]]);
    CHECK_TEXT(THROWN(value_of(@"{1}[4]")), NSRangeException);
    NSExpression *left = [NSExpression expressionForConstantValue:[NSSet setWithArray:@[ @1, @2 ]]], *right = [NSExpression expressionForConstantValue:@[ @2, @3 ]];
    CHECK([[[NSExpression expressionForUnionSet:left with:right] expressionValueWithObject:nil context:nil] count] == 3);
    CHECK([[[NSExpression expressionForMinusSet:left with:right] expressionValueWithObject:nil context:nil] isEqual:[NSSet setWithObject:@1]]);

    // Unicode's chart of normalization for U+1E9B U+0323 (UAX #15, figure 6).
    NSString *text = @"\u1e9b\u0323";
    CHECK_TEXT(text.decomposedStringWithCanonicalMapping, @"\u017f\u0323\u0307");
    CHECK_TEXT(text.precomposedStringWithCanonicalMapping, @"\u1e9b\u0323");
    CHECK_TEXT(text.decomposedStringWithCompatibilityMapping, @"s\u0323\u0307");
    CHECK_TEXT(text.precomposedStringWithCompatibilityMapping, @"\u1e69");
    enum { ALL = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch };
    CHECK_TEXT([@"\uff21\u00c9\u0416\u0306" stringByFoldingWithOptions:ALL locale:nil], @"ae\u0436");
    // One letter that becomes 18, more than there is room for at first.
    NSString *longer = [[@"" stringByPaddingToLength:40 withString:@"\ufdfa" startingAtIndex:0] decomposedStringWithCompatibilityMapping];
    CHECK(longer.length == 720 && [longer hasPrefix:@"\u0635\u0644\u0649 "] && [longer hasSuffix:@"\u0633\u0644\u0645"]);
    // Marks stay on letters of other scripts, and without a letter.
    CHECK_TEXT([@"\u304c\u00e9" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil], @"\u304ce");
    CHECK_TEXT([@"\u0301" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil], @"\u0301");
    return YES;
}

// The rules and most of the texts are from TestNSRegularExpression.swift of swift-corelibs-foundation.
static BOOL check_matches(void) {
    enum { ANCHORED = 4, REPORT_COMPLETION = 2, COMPLETED = 2, HIT_END = 4 };
    NSRegularExpression *twice = [NSRegularExpression regularExpressionWithPattern:@"\\b(?<word>th[a-z]+) \\1\\b(x)?" options:1 error:NULL];
    NSString *text = @"This this is the the way.";
    NSRange all = NSMakeRange(0, text.length);
    NSArray *matches = [twice matchesInString:text options:0 range:all];
    NSTextCheckingResult *second = matches[1];
    CHECK(matches.count == 2 && second.numberOfRanges == 3 && second.resultType == NSTextCheckingTypeRegularExpression);
    CHECK(NSEqualRanges(second.range, NSMakeRange(13, 7)) && NSEqualRanges([second rangeAtIndex:1], NSMakeRange(13, 3)));
    CHECK(NSEqualRanges([second rangeAtIndex:2], NSMakeRange(NSNotFound, 0)) && NSEqualRanges([second rangeWithName:@"word"], NSMakeRange(13, 3)));
    CHECK([second rangeWithName:@"none"].location == NSNotFound && [[second resultByAdjustingRangesWithOffset:-13] rangeAtIndex:1].location == 0);
    CHECK_TEXT(THROWN([second rangeAtIndex:3]), NSRangeException);
    CHECK_TEXT(THROWN([second resultByAdjustingRangesWithOffset:-14]), NSInvalidArgumentException);
    CHECK([twice firstMatchInString:text options:0 range:all].range.location == 0 && ![twice firstMatchInString:text options:0 range:NSMakeRange(1, 9)]);

    CHECK_TEXT([twice stringByReplacingMatchesInString:text options:0 range:all withTemplate:@"*$1*"], @"*This* is *the* way.");
    CHECK_TEXT([twice stringByReplacingMatchesInString:text options:0 range:NSMakeRange(5, 20) withTemplate:@"$10,$2,$,\\$0"], @"This this is the0,,$,$0 way.");
    CHECK_TEXT([NSRegularExpression escapedPatternForString:@"(N/A) 1-2"], @"\\(N\\/A\\) 1-2");
    NSMutableString *changing = [text mutableCopy];
    CHECK([twice replaceMatchesInString:changing options:0 range:all withTemplate:[NSRegularExpression escapedTemplateForString:@"$1"]] == 2);
    CHECK_TEXT(changing, @"$1 is $1 way.");

    // Anchored matches follow one another without a gap, and an empty match is one too.
    NSRegularExpression *digit = [NSRegularExpression regularExpressionWithPattern:@"\\d" options:0 error:NULL];
    CHECK([digit numberOfMatchesInString:@"123a4" options:ANCHORED range:NSMakeRange(0, 5)] == 3);
    NSRegularExpression *empty = [NSRegularExpression regularExpressionWithPattern:@"a*" options:0 error:NULL];
    CHECK([empty numberOfMatchesInString:@"baac" options:0 range:NSMakeRange(0, 4)] == 4);
    __block NSUInteger found = 0, last = 0;
    [digit enumerateMatchesInString:@"1a2" options:REPORT_COMPLETION range:NSMakeRange(0, 3) usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        found += result != nil;
        last = flags;
    }];
    CHECK(found == 2 && last == (COMPLETED | HIT_END));
    [digit enumerateMatchesInString:@"1a2" options:REPORT_COMPLETION range:NSMakeRange(0, 3) usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        found++;
        *stop = YES;
    }];
    CHECK(found == 3);
    [digit enumerateMatchesInString:@"1ab2" options:ANCHORED | REPORT_COMPLETION range:NSMakeRange(0, 4) usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        found += result != nil;
        last = flags;
    }];
    CHECK(found == 4 && last == COMPLETED); // not an internal error
    NSMutableString *many = [NSMutableString string];
    for (int i = 0; i < 100; i++) [many appendString:@"7 "];
    CHECK([digit matchesInString:many options:0 range:NSMakeRange(0, 200)].count == 100);
    CHECK([[@[ @1, @2, @3 ] reverseObjectEnumerator].allObjects isEqual:@[ @3, @2, @1 ]]);
    return YES;
}

static id json(NSString *text, NSUInteger options) {
    return [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:options error:NULL];
}
static NSString *json_text(id object, NSUInteger options) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:object options:options error:NULL] encoding:NSUTF8StringEncoding];
}
// The layout and the numbers are as in TestJSONSerialization.swift of swift-corelibs-foundation.
static BOOL check_json(void) {
    enum { MUTABLE_CONTAINERS = 1, MUTABLE_LEAVES = 2, FRAGMENTS = 4, PRETTY = 1, SORTED = 2, PLAIN_SLASHES = 8 };
    id value = json(@" {\"a\": [1, -2.5e1, true, null, \"\\u00e9\\ud83e\\udd20\\/\\n\"], \"b\": {}, \"a b\": 18446744073709551615} ", 0);
    CHECK([value isEqual:@{@"a" : @[ @1, @-25, @YES, [NSNull null], @"é\U0001F920/\n" ], @"b" : @{}, @"a b" : @(~0ull)}]);
    CHECK(object_getClass(value[@"a"][2]) == object_getClass(@YES) && *[value[@"a"][0] objCType] == 'q');
    CHECK([json(@"[-9223372036854775808]", 0) isEqual:@[ @(-__LONG_LONG_MAX__ - 1) ]] && [[json(@"[0.12345678901234567890123]", 0)[0] stringValue] isEqual:@"0.12345678901234567890123"]);
    CHECK(!json(@"1", 0) && [json(@"1", FRAGMENTS) isEqual:@1] && ![json(@"[]", 0) isKindOfClass:[NSMutableArray class]]);
    NSMutableArray *changing = json(@"[{}, \"a\"]", MUTABLE_CONTAINERS | MUTABLE_LEAVES);
    [changing addObject:@1];
    changing[0][@"key"] = @2;
    [changing[1] appendString:@"b"];
    CHECK([changing isEqual:@[ @{@"key" : @2}, @"ab", @1 ]]);
    NSData *wide = [@"[\"é\"]" dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    CHECK([[NSJSONSerialization JSONObjectWithData:wide options:0 error:NULL] isEqual:@[ @"é" ]]);
    for (NSString *wrong in @[ @"", @"[", @"[1,]", @"{\"a\"}", @"{a:1}", @"[01]", @"[1.]", @"[1e999]", @"[+1]", @"['a']", @"[\"\t\"]", @"[\"\\ud800\"]", @"[\"\\x\"]", @"[tru]", @"[] 1" ]) {
        NSError *error = nil;
        CHECK(![NSJSONSerialization JSONObjectWithData:[wrong dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&error]);
        CHECK([error.domain isEqual:NSCocoaErrorDomain] && error.code == 3840 && error.userInfo[@"NSDebugDescription"]);
    }
    NSString *open = [@"" stringByPaddingToLength:513 withString:@"[" startingAtIndex:0], *close = [@"" stringByPaddingToLength:513 withString:@"]" startingAtIndex:0];
    CHECK(!json([open stringByAppendingString:close], 0) && json([[open substringFromIndex:1] stringByAppendingString:[close substringFromIndex:1]], 0));

    CHECK_TEXT(json_text(@{@"key" : @4}, PRETTY), @"{\n  \"key\" : 4\n}");
    CHECK_TEXT(json_text(@[ @{}, @[ @1, @NO ] ], PRETTY), @"[\n  {\n\n  },\n  [\n    1,\n    false\n  ]\n]");
    CHECK_TEXT(json_text(@{@"b" : @0.1, @"a" : @"/\"\\\x01\n", @"aa" : [NSNull null]}, SORTED), @"{\"a\":\"\\/\\\"\\\\\\u0001\\n\",\"aa\":null,\"b\":0.1}");
    CHECK_TEXT(json_text(@"/é", FRAGMENTS | PLAIN_SLASHES), @"\"/é\"");
    NSNumber *none = [NSNumber numberWithDouble:__builtin_nan("")];
    CHECK([NSJSONSerialization isValidJSONObject:@[ @1 ]] && ![NSJSONSerialization isValidJSONObject:@"a"] && ![NSJSONSerialization isValidJSONObject:@[ none ]]);
    CHECK(![NSJSONSerialization isValidJSONObject:@{@1 : @1}] && ![NSJSONSerialization isValidJSONObject:@[ [NSDate date] ]]);
    CHECK_TEXT(THROWN(json_text(@[ none ], 0)), NSInvalidArgumentException);
    CHECK_TEXT(THROWN(json_text(@"a", 0)), NSInvalidArgumentException);
    return YES;
}

static BOOL check_locks(void) {
    // As test_lockWait in TestNSLock.swift of swift-corelibs-foundation, with less time.
    NSLock *lock = [NSLock new];
    NSCondition *is_taken = [NSCondition new];
    __block BOOL has_lock = NO;
    [NSThread detachNewThreadWithBlock:^{
        [lock lock];
        [is_taken lock];
        has_lock = YES;
        [is_taken signal];
        [is_taken unlock];
        [NSThread sleepForTimeInterval:0.4];
        [lock unlock];
    }];
    [is_taken lock];
    while (!has_lock) [is_taken wait];
    CHECK(![is_taken waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]] && ![is_taken waitUntilDate:[NSDate distantPast]] && ![is_taken tryLock]);
    [is_taken unlock];
    CHECK(![lock tryLock] && ![lock lockBeforeDate:[NSDate date]] && ![lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]);
    NSDate *start = [NSDate date];
    CHECK([lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:20]] && -start.timeIntervalSinceNow < 10);
    [lock unlock];
    CHECK([lock tryLock]);
    [lock unlock];
    lock.name = @"mine";
    CHECK([lock.description hasSuffix:@"'mine'"] && [lock conformsToProtocol:@protocol(NSLocking)]);

    NSRecursiveLock *again = [NSRecursiveLock new];
    [again lock];
    CHECK([again tryLock] && [again lockBeforeDate:[NSDate date]]);
    __block int seen = 0;
    NSConditionLock *stage = [[NSConditionLock alloc] initWithCondition:0];
    [NSThread detachNewThreadWithBlock:^{
        if (![again tryLock]) seen++;
        [stage lockWhenCondition:0];
        [stage unlockWithCondition:1];
    }];
    CHECK(![stage tryLockWhenCondition:7] && ![stage lockWhenCondition:7 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]);
    [stage lockWhenCondition:1];
    CHECK(seen == 1 && stage.condition == 1 && ![stage tryLock]);
    [stage unlock];
    for (int i = 0; i < 3; i++) [again unlock];

    // Many threads count, and all must be seen.
    __block int count = 0;
    enum { THREADS = 6, TIMES = 3000 };
    NSConditionLock *left = [[NSConditionLock alloc] initWithCondition:THREADS];
    for (int i = 0; i < THREADS; i++) {
        [NSThread detachNewThreadWithBlock:^{
            for (int j = 0; j < TIMES; j++) {
                if (j % 3) [lock lock];
                else if (![lock lockBeforeDate:[NSDate distantFuture]]) return;
                count++;
                [lock unlock];
            }
            [left lock];
            [left unlockWithCondition:left.condition - 1];
        }];
    }
    CHECK([left lockWhenCondition:0 beforeDate:[NSDate dateWithTimeIntervalSinceNow:60]] && count == THREADS * TIMES);
    [left unlock];
    // This one is wrong, and Tests/Foundation.rs looks for the message.
    [lock unlock];
    CHECK([lock tryLock]);
    [lock unlock];
    return YES;
}

int main(int count, char **arguments) {
    if (count < 2) { // ends the program
        [NSException raise:NSGenericException format:@"nobody catches number %d", 7];
    }
    @autoreleasepool {
        NSString *folder = [NSProcessInfo processInfo].arguments[1];
        BOOL passed = check_bridges() && check_core_functions() && check_locales() && check_strings() && check_collections() &&
                      check_values() && check_urls() &&
                      check_files(folder) && check_property_lists() && check_notifications() && check_run_loop() && check_observers() &&
                      check_streams(folder) && check_small_functions(folder) &&
                      check_bytes(folder) && check_characters() && check_url_parts() && check_scanner() && check_number_formats() && check_byte_counts() && check_old_escapes(folder) &&
                      check_url_components() && check_predicates() &&
                      check_expressions() && check_matches() && check_json() && check_locks();
        return passed ? 42 : 1;
    }
}
