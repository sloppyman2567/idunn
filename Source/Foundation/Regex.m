// NSRegularExpression and its results. HostRegex.rs owns the ICU patterns. The rules for
// flags, templates and escapes are as in CFRegularExpression.c and NSRegularExpression.swift
// of swift-corelibs-foundation.
#include "Text.h"

enum { COMPILE, RELEASE, MATCHES, GROUP };
enum { REPORT_COMPLETION = 2, OMIT_RESULT = 1 << 13, ONLY_FIRST = 1 << 14 }; // the last two are not public
enum { COMPLETED = 2 };

// The operation gets the text, and `words` has what is in x3 to x8.
static NSRange regex(NSUInteger op, NSUInteger handle, NSString *string, const NSUInteger words[6]) {
    OPEN(string, text);
    unichar *units = NULL;
    if (text.narrow) {
        units = idunn_allocate((text.length + 1) * sizeof *units);
        for (NSUInteger i = 0; i < text.length; i++) units[i] = idunn_unit(&text, i);
    }
    register NSUInteger x0 __asm__("x0") = handle;
    register NSUInteger x1 __asm__("x1") = (NSUInteger)(units ? units : text.wide);
    register NSUInteger x2 __asm__("x2") = text.length;
    register NSUInteger x3 __asm__("x3") = words ? words[0] : 0;
    register NSUInteger x4 __asm__("x4") = words ? words[1] : 0;
    register NSUInteger x5 __asm__("x5") = words ? words[2] : 0;
    register NSUInteger x6 __asm__("x6") = words ? words[3] : 0;
    register NSUInteger x7 __asm__("x7") = words ? words[4] : 0;
    register NSUInteger x8 __asm__("x8") = words ? words[5] : 0;
    register NSUInteger x16 __asm__("x16") = op;
    __asm__ volatile("svc #0x54" : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x6), "r"(x7), "r"(x8), "r"(x16) : "memory", "cc");
    NSRange result = {x0, x1};
    free(units);
    return result;
}

@interface NSRegularExpression ()
- (NSUInteger)idunnGroup:(NSString *)name;
@end

@implementation NSTextCheckingResult {
    NSRange *ranges;
}
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRange *)ranges count:(NSUInteger)count
                                                  regularExpression:(NSRegularExpression *)expression {
    if (!count) [NSException raise:NSInvalidArgumentException format:@"A result needs at least one range"];
    NSTextCheckingResult *result = [self new];
    result->ranges = idunn_allocate(count * sizeof *ranges);
    memcpy(result->ranges, ranges, count * sizeof *ranges);
    result->_numberOfRanges = count;
    result->_regularExpression = expression;
    return result;
}
- (void)dealloc { free(ranges); }
- (id)copyWithZone:(void *)zone { return self; }
- (NSTextCheckingType)resultType { return NSTextCheckingTypeRegularExpression; }
- (NSRange)range { return [self rangeAtIndex:0]; }
- (NSRange)rangeAtIndex:(NSUInteger)index {
    if (index >= _numberOfRanges) {
        [NSException raise:NSRangeException format:@"Range %lu of a result with %lu ranges", index, _numberOfRanges];
    }
    return ranges[index];
}
- (NSRange)rangeWithName:(NSString *)name {
    NSUInteger group = [_regularExpression idunnGroup:name];
    return group < _numberOfRanges ? ranges[group] : NSMakeRange(NSNotFound, 0);
}
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset {
    NSTextCheckingResult *result = [NSTextCheckingResult regularExpressionCheckingResultWithRanges:ranges count:_numberOfRanges
                                                                                regularExpression:_regularExpression];
    for (NSUInteger i = 0; i < _numberOfRanges; i++) {
        NSRange *range = &result->ranges[i];
        if (range->location == NSNotFound) continue;
        if (offset < 0 ? range->location < -(NSUInteger)offset : NSNotFound - range->location <= (NSUInteger)offset) {
            [NSException raise:NSInvalidArgumentException format:@"%ld invalid offset for range {%lu, %lu}", offset, range->location, range->length];
        }
        range->location += (NSUInteger)offset;
    }
    return result;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"%@{%lu, %lu}{%@}", super.description, self.range.location, self.range.length, _regularExpression];
}
@end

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
    NSRange result = regex(COMPILE, 0, _pattern, (NSUInteger[6]){options});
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
    if (handle) regex(RELEASE, handle, nil, NULL);
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (BOOL)isEqual:(id)other {
    return self == other || ([other isKindOfClass:[NSRegularExpression class]] && _options == [other options] && [_pattern isEqual:[other pattern]]);
}
- (NSUInteger)hash { return _pattern.hash; }
- (NSUInteger)idunnGroup:(NSString *)name { return regex(GROUP, handle, name, NULL).location; }

// ---- Matches ----

- (void)enumerateMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range
                      usingBlock:(void (^)(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop))block {
    NSUInteger length = string.length;
    if (range.location > length || range.length > length - range.location) {
        [NSException raise:NSRangeException format:@"Regular expression range outside string"];
    }
    NSUInteger ranges = _numberOfCaptureGroups + 1, size = 2 * ranges + 1, count, room = options & ONLY_FIRST ? 1 : 16;
    NSUInteger *found = NULL, flags;
    do {
        found = idunn_allocate(room * size * sizeof *found);
        NSRange result = regex(MATCHES, handle, string, (NSUInteger[6]){options, range.location, range.length, (NSUInteger)found,
                                                                        room * size, options & ONLY_FIRST ? 1 : 0});
        count = result.location;
        flags = result.length;
        if (count <= room) break;
        free(found);
        room = count;
    } while (YES);
    BOOL stop = NO;
    @try {
        for (NSUInteger i = 0; i < count && !stop; i++) {
            const NSUInteger *match = found + i * size;
            _Static_assert(sizeof(NSRange) == 2 * sizeof *match, "a match has its ranges as pairs of words");
            NSTextCheckingResult *result = nil;
            if (!(options & OMIT_RESULT)) {
                result = [NSTextCheckingResult regularExpressionCheckingResultWithRanges:(NSRange *)match count:ranges regularExpression:self];
            }
            block(result, match[size - 1], &stop);
        }
    } @finally {
        free(found);
    }
    if (!stop && options & REPORT_COMPLETION) block(nil, flags | COMPLETED, &stop);
}
// Only matches count, and not the calls that report on the search.
enum { REPORTS = 3 };
- (NSArray *)matchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    NSMutableArray *matches = [NSMutableArray array];
    [self enumerateMatchesInString:string options:options & ~(NSUInteger)REPORTS range:range
                        usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
                            if (result) [matches addObject:result];
                        }];
    return matches;
}
- (NSUInteger)numberOfMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    __block NSUInteger count = 0;
    [self enumerateMatchesInString:string options:(options & ~(NSUInteger)REPORTS) | OMIT_RESULT range:range
                        usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) { count++; }];
    return count;
}
- (NSTextCheckingResult *)firstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    __block NSTextCheckingResult *first = nil;
    [self enumerateMatchesInString:string options:(options & ~(NSUInteger)REPORTS) | ONLY_FIRST range:range
                        usingBlock:^(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
                            first = result;
                            *stop = YES;
                        }];
    return first;
}
- (NSRange)rangeOfFirstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    NSTextCheckingResult *first = [self firstMatchInString:string options:options range:range];
    return first ? first.range : NSMakeRange(NSNotFound, 0);
}

// ---- Replacing ----

- (NSString *)replacementStringForResult:(NSTextCheckingResult *)result inString:(NSString *)string offset:(NSInteger)offset
                                template:(NSString *)template {
    // $12 is group 12 only if there are that many, and else group 1 and a 2.
    NSUInteger groups = result.numberOfRanges, most_digits = 1;
    for (NSUInteger power = 10; power < groups && most_digits < 20; power *= 10) most_digits++;
    struct units out = {0};
    OPEN(template, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        if (c == '\\') {
            if (++i < text.length) idunn_append(&out, idunn_unit(&text, i));
            continue;
        }
        NSUInteger group = 0, digits = 0;
        while (c == '$' && digits < most_digits && i + digits + 1 < text.length) {
            unichar digit = idunn_unit(&text, i + digits + 1);
            if (digit < '0' || digit > '9') break;
            group = group * 10 + digit - '0';
            digits++;
        }
        if (!digits) {
            idunn_append(&out, c);
            continue;
        }
        i += digits;
        NSRange range = group < groups ? [result rangeAtIndex:group] : NSMakeRange(NSNotFound, 0);
        if (range.location == NSNotFound) continue;
        range.location += (NSUInteger)offset;
        idunn_append_string(&out, [string substringWithRange:range]);
    }
    NSString *replacement = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return replacement;
}
- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range
                                  withTemplate:(NSString *)template {
    NSMutableString *result = [NSMutableString string];
    NSUInteger done = 0;
    for (NSTextCheckingResult *match in [self matchesInString:string options:options range:range]) {
        [result appendString:[string substringWithRange:NSMakeRange(done, match.range.location - done)]];
        [result appendString:[self replacementStringForResult:match inString:string offset:0 template:template]];
        done = NSMaxRange(match.range);
    }
    [result appendString:[string substringFromIndex:done]];
    return [result copy];
}
- (NSUInteger)replaceMatchesInString:(NSMutableString *)string options:(NSUInteger)options range:(NSRange)range
                        withTemplate:(NSString *)template {
    NSString *before = [string copy];
    NSArray *matches = [self matchesInString:before options:options range:range];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        [string replaceCharactersInRange:match.range withString:[self replacementStringForResult:match inString:before offset:0 template:template]];
    }
    return matches.count;
}
+ (NSString *)escapedPatternForString:(NSString *)string {
    struct units out = {0};
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        if (c && c < 0x80 && strchr("*?+[(){}^$|\\./", c)) idunn_append(&out, '\\');
        idunn_append(&out, c);
    }
    NSString *escaped = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return escaped;
}
+ (NSString *)escapedTemplateForString:(NSString *)string {
    return [self escapedPatternForString:string];
}
@end
