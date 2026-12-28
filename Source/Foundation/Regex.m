// NSRegularExpression. HostRegex.rs owns the ICU patterns. The two return
// registers carry either the handle and group count, a count, or a range.
#include "Foundation.h"

enum { COMPILE, RELEASE, COUNT, FIRST };
static NSRange regex(NSUInteger op, NSUInteger handle, NSString *string, NSUInteger options, NSRange range) {
    NSUInteger length = string.length;
    if (range.location > length || range.length > length - range.location) {
        [NSException raise:NSRangeException format:@"Regular expression range outside string"];
    }
    if (length > 32 * 1024 * 1024) return NSMakeRange(op == FIRST ? NSNotFound : 0, 0);
    unichar *units = length ? idunn_allocate(length * sizeof *units) : NULL;
    @try {
        if (length) [string getCharacters:units range:NSMakeRange(0, length)];
        register NSUInteger x0 __asm__("x0") = handle;
        register NSUInteger x1 __asm__("x1") = (NSUInteger)units;
        register NSUInteger x2 __asm__("x2") = length;
        register NSUInteger x3 __asm__("x3") = options;
        register NSUInteger x4 __asm__("x4") = range.location;
        register NSUInteger x5 __asm__("x5") = range.length;
        register NSUInteger x16 __asm__("x16") = op;
        __asm__ volatile("svc #0x54" : "+r"(x0), "+r"(x1)
                         : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16) : "memory", "cc");
        return NSMakeRange(x0, x1);
    } @finally {
        free(units);
    }
}

@implementation NSRegularExpression {
    NSUInteger handle;
}
+ (instancetype)regularExpressionWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error {
    return [[self alloc] initWithPattern:pattern options:options error:error];
}
- (instancetype)initWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _pattern = [pattern copy];
    _options = options;
    NSRange result = regex(COMPILE, 0, _pattern, options, NSMakeRange(0, 0));
    handle = result.location;
    if (!handle) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:2048
                                           userInfo:@{NSLocalizedDescriptionKey : @"Invalid regular expression"}];
        return nil;
    }
    _numberOfCaptureGroups = result.length;
    return self;
}
- (void)dealloc {
    if (handle) regex(RELEASE, handle, nil, 0, NSMakeRange(0, 0));
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSUInteger)numberOfMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    return regex(COUNT, handle, string, options, range).location;
}
- (NSRange)rangeOfFirstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    return regex(FIRST, handle, string, options, range);
}
@end
