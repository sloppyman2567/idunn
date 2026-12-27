// Idunn's Foundation: strings, collections, values, errors, URLs, files and
// property lists. Expected values are those of Apple's documentation and, for
// URLs, of RFC 3986. The first argument is an empty folder to work in.
// Returns 42, or 1 after printing the line of the check that failed.
#include "../Source/Foundation/Foundation.h"

int printf(const char *pattern, ...);
long getxattr(const char *path, const char *name, void *value, size_t size, unsigned position, int options);
int setxattr(const char *path, const char *name, const void *value, size_t size, unsigned position, int options);
long listxattr(const char *path, char *names, size_t size, int options);
int removexattr(const char *path, const char *name, int options);
long fgetxattr(int fd, const char *name, void *value, size_t size, unsigned position, int options);
int open(const char *path, int flags, ...);
int close(int fd);
char *getcwd(char *buffer, size_t size);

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
    CHECK([NSNull null] == [[NSNull null] copy]);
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

int main(int count, char **arguments) {
    if (count < 2) { // ends the program
        [NSException raise:NSGenericException format:@"nobody catches number %d", 7];
    }
    @autoreleasepool {
        NSString *folder = [NSProcessInfo processInfo].arguments[1];
        BOOL passed = check_strings() && check_collections() && check_values() && check_urls() &&
                      check_files(folder) && check_property_lists() && check_notifications() && check_run_loop();
        return passed ? 42 : 1;
    }
}
