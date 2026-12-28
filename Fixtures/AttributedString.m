// NSAttributedString and its changeable kind. Returns 42, or 1 after printing the line of
// the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)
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

// "(0,2)red (2,3)- "
static NSString *runs(NSAttributedString *string, NSUInteger options) {
    NSMutableString *result = [NSMutableString string];
    [string enumerateAttribute:@"color" inRange:NSMakeRange(0, string.length) options:options usingBlock:^(id value, NSRange range, BOOL *stop) {
        [result appendFormat:@"(%lu,%lu)%@ ", range.location, range.length, value ? value : @"-"];
    }];
    return result;
}
static NSMutableAttributedString *colored(NSString *text, NSString *color) {
    return [[NSMutableAttributedString alloc] initWithString:text attributes:color ? @{@"color" : color} : nil];
}

// A program's own class that has only what Apple's page asks for.
@interface Shouting : NSMutableAttributedString {
    NSMutableAttributedString *inner;
    @public
    int edits;
}
@end
@implementation Shouting
- (instancetype)init {
    if ((self = [super init])) inner = [NSMutableAttributedString new];
    return self;
}
- (NSString *)string { return inner.string; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range { return [inner attributesAtIndex:index effectiveRange:range]; }
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string { [inner replaceCharactersInRange:range withString:string.uppercaseString], edits++; }
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range { [inner setAttributes:attributes range:range]; }
@end

static BOOL check_reading(void) {
    NSMutableAttributedString *text = colored(@"abcdefgh", nil);
    [text addAttribute:@"color" value:@"red" range:NSMakeRange(2, 4)];
    [text addAttribute:@"size" value:@9 range:NSMakeRange(4, 3)];
    NSRange range;
    CHECK([[text attributesAtIndex:4 effectiveRange:&range] isEqual:@{@"color" : @"red", @"size" : @9}] && NSEqualRanges(range, NSMakeRange(4, 2)));
    CHECK([[text attribute:@"color" atIndex:5 longestEffectiveRange:&range inRange:NSMakeRange(0, 8)] isEqual:@"red"] && NSEqualRanges(range, NSMakeRange(2, 4)));
    CHECK([text attribute:@"color" atIndex:5 longestEffectiveRange:&range inRange:NSMakeRange(3, 4)] && NSEqualRanges(range, NSMakeRange(3, 3)));
    CHECK(![text attribute:@"color" atIndex:0 longestEffectiveRange:&range inRange:NSMakeRange(0, 8)] && NSEqualRanges(range, NSMakeRange(0, 2)));
    CHECK([runs(text, 0) isEqual:@"(0,2)- (2,4)red (6,2)- "] && [runs(text, NSAttributedStringEnumerationReverse) isEqual:@"(6,2)- (2,4)red (0,2)- "]);
    CHECK([runs(text, NSAttributedStringEnumerationLongestEffectiveRangeNotRequired) isEqual:@"(0,2)- (2,2)red (4,2)red (6,1)- (7,1)- "]);
    CHECK([THROWN([text attributesAtIndex:8 effectiveRange:NULL]) isEqual:NSRangeException] && THROWN([colored(@"", nil) attributesAtIndex:0 effectiveRange:NULL]));
    CHECK([THROWN([text setAttributes:nil range:NSMakeRange(7, 2)]) isEqual:NSRangeException] && THROWN([text addAttribute:@"a" value:nil range:range]));
    CHECK([THROWN((void)[[NSAttributedString alloc] initWithString:nil]) isEqual:NSInvalidArgumentException]);

    NSAttributedString *part = [text attributedSubstringFromRange:NSMakeRange(3, 4)];
    CHECK([part.string isEqual:@"defg"] && [runs(part, 0) isEqual:@"(0,3)red (3,1)- "] && [text attributedSubstringFromRange:NSMakeRange(8, 0)].length == 0);
    NSAttributedString *copy = [text copy];
    CHECK([copy isEqual:text] && ![copy isKindOfClass:[NSMutableAttributedString class]] && [copy copy] == copy && [[copy mutableCopy] isEqual:copy]);
    [text removeAttribute:@"size" range:NSMakeRange(4, 1)];
    CHECK(![copy isEqual:text] && ![copy isEqual:@"abcdefgh"] && [copy attribute:@"size" atIndex:4 effectiveRange:NULL]);

    // Changes in a block, as Apple's page has them.
    text = colored(@"aabbcc", @"red");
    [text addAttribute:@"color" value:@"blue" range:NSMakeRange(2, 2)];
    __block int calls = 0;
    [text enumerateAttribute:@"color" inRange:NSMakeRange(0, 6) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
        [text replaceCharactersInRange:range withString:calls++ == 1 ? @"" : @"xyz"];
    }];
    CHECK(calls == 3 && [text.string isEqual:@"xyzxyz"]);
    return YES;
}

static BOOL check_changes(void) {
    // New text looks like the first letter that it replaces, else like the one before.
    NSMutableAttributedString *text = colored(@"ab", @"red");
    [text appendAttributedString:colored(@"cd", @"blue")];
    CHECK([runs(text, 0) isEqual:@"(0,2)red (2,2)blue "]);
    [text replaceCharactersInRange:NSMakeRange(2, 0) withString:@"x"];
    CHECK([runs(text, 0) isEqual:@"(0,3)red (3,2)blue "]);
    [text replaceCharactersInRange:NSMakeRange(0, 0) withString:@"y"];
    [text replaceCharactersInRange:NSMakeRange(3, 2) withString:@"long"];
    CHECK([text.string isEqual:@"yablongd"] && [runs(text, 0) isEqual:@"(0,7)red (7,1)blue "]);
    [text appendAttributedString:text];
    CHECK([text.string isEqual:@"yablongdyablongd"] && [runs(text, 0) isEqual:@"(0,7)red (7,1)blue (8,7)red (15,1)blue "]);
    [text.mutableString replaceOccurrencesOfString:@"d" withString:@"" options:0 range:NSMakeRange(0, text.length)];
    CHECK([text.string isEqual:@"yablongyablong"] && [runs(text, 0) isEqual:@"(0,14)red "]);
    [text insertAttributedString:colored(@"_", nil) atIndex:1];
    [text setAttributedString:colored(@"new", @"green")];
    CHECK([runs(text, 0) isEqual:@"(0,3)green "] && [text.description isEqual:@"new{\n    color = green;\n}"]);

    Shouting *own = [Shouting new];
    [own appendAttributedString:colored(@"abc", @"red")];
    [own.mutableString appendString:@"d"];
    [own addAttribute:@"size" value:@1 range:NSMakeRange(0, 1)];
    CHECK([own.string isEqual:@"ABCD"] && own.length == 4 && own->edits == 2 && [runs(own, 0) isEqual:@"(0,4)red "] && [[own copy] isEqual:own]);

    // Any changes, next to a color for each letter.
    unsigned random = 1;
    enum { MOST = 400 };
    char letters[MOST + 16], colors[MOST + 16];
    NSUInteger length = 0;
    text = [NSMutableAttributedString new];
    for (int step = 0; step < 5000; step++) {
        random = random * 1103515245 + 12345;
        NSUInteger start = (random >> 8) % (length + 1), size = (random >> 20) % 9, added = (random >> 4) % 8;
        if (size > length - start) size = length - start;
        if (length - size + added > MOST) added = 0;
        NSString *name = [NSString stringWithFormat:@"%c", 'a' + (random >> 16) % 3];
        char color = name.UTF8String[0];
        if (step % 3) {
            [text replaceCharactersInRange:NSMakeRange(start, size) withAttributedString:colored([@"01234567" substringToIndex:added], name)];
            __builtin_memmove(letters + start + added, letters + start + size, length - start - size);
            __builtin_memmove(colors + start + added, colors + start + size, length - start - size);
            __builtin_memcpy(letters + start, "01234567", added);
            __builtin_memset(colors + start, color, added);
            length += added - size;
        } else {
            [text addAttribute:@"color" value:name range:NSMakeRange(start, size)];
            __builtin_memset(colors + start, color, size);
        }
        CHECK(text.length == length && __builtin_memcmp(text.string.UTF8String, letters, length) == 0);
        NSRange range;
        for (NSUInteger at = 0; at < length; at = NSMaxRange(range)) {
            char found = [[text attributesAtIndex:at effectiveRange:&range][@"color"] UTF8String][0];
            CHECK(range.location == at && range.length && NSMaxRange(range) <= length);
            for (NSUInteger i = at; i < NSMaxRange(range); i++) CHECK(colors[i] == found);
        }
    }
    return YES;
}

static BOOL check_archives(void) {
    NSMutableAttributedString *text = colored(@"one two", @"red");
    NSSet *classes = [NSSet setWithObjects:[NSAttributedString class], nil];
    for (int i = 0; i < 3; i++) {
        for (NSAttributedString *string in @[ text, [text copy] ]) {
            NSError *error = nil;
            NSData *data = [NSKeyedArchiver archivedDataWithRootObject:string requiringSecureCoding:YES error:&error];
            NSAttributedString *back = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
            CHECK(!error && [back isEqual:string] && [back class] == [string class]);
        }
        if (i) [text setAttributedString:colored(@"", nil)];
        else [text addAttribute:@"link" value:[NSURL URLWithString:@"https://a.example/"] range:NSMakeRange(4, 3)];
    }

    // Lengths that do not fit the text.
    [text setAttributedString:colored(@"abc", @"red")];
    [text addAttribute:@"color" value:@"blue" range:NSMakeRange(0, 1)];
    NSMutableData *data = [[NSKeyedArchiver archivedDataWithRootObject:text] mutableCopy];
    NSRange info = [data rangeOfData:[NSData dataWithBytes:"\1\0\2\1" length:4] options:0 range:NSMakeRange(0, data.length)];
    CHECK(info.length == 4 && [[NSKeyedUnarchiver unarchiveObjectWithData:data] isEqual:text]);
    ((char *)data.mutableBytes)[info.location + 2] = 3;
    CHECK([THROWN([NSKeyedUnarchiver unarchiveObjectWithData:data]) isEqual:NSInvalidUnarchiveOperationException]);
    return YES;
}

int main(void) {
    @autoreleasepool {
        CHECK(NSEqualRanges(NSUnionRange(NSMakeRange(1, 2), NSMakeRange(7, 1)), NSMakeRange(1, 7)));
        CHECK(NSEqualRanges(NSIntersectionRange(NSMakeRange(1, 4), NSMakeRange(3, 9)), NSMakeRange(3, 2)));
        CHECK(NSEqualRanges(NSIntersectionRange(NSMakeRange(5, 1), NSMakeRange(1, 4)), NSMakeRange(0, 0)));
        CHECK(NSEqualRanges(NSIntersectionRange(NSMakeRange(2, 0), NSMakeRange(1, 4)), NSMakeRange(2, 0)));
        CHECK([NSStringFromRange(NSMakeRange(3, 4)) isEqual:@"{3, 4}"] && NSEqualRanges(NSRangeFromString(@"{3, 4}"), NSMakeRange(3, 4)));
        return check_reading() && check_changes() && check_archives() ? 42 : 1;
    }
}
