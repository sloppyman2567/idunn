// The methods of strings that depend on a language. There is only one here: without
// any rules of its own.
#include "Text.h"

@implementation NSString (Localized)
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options range:(NSRange)range locale:(id)locale {
    return [self rangeOfString:part options:options range:range];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options {
    return [self rangeOfCharacterFromSet:set options:options range:NSMakeRange(0, self.length)];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options range:(NSRange)range {
    OPEN(self, text);
    if (range.location > text.length || range.length > text.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, text.length);
    }
    NSUInteger count = options & NSAnchoredSearch && range.length ? 1 : range.length;
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger at = options & NSBackwardsSearch ? range.location + range.length - 1 - i : range.location + i;
        if ([set characterIsMember:idunn_unit(&text, at)]) return NSMakeRange(at, 1);
    }
    return NSMakeRange(NSNotFound, 0);
}
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range {
    BOOL is_whole = !range.location && range.length == self.length;
    return [is_whole ? self : [self substringWithRange:range] compare:other options:options];
}
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range locale:(id)locale {
    return [self compare:other options:options range:range];
}
- (NSComparisonResult)localizedCompare:(NSString *)other {
    return [self compare:other];
}
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)other {
    return [self caseInsensitiveCompare:other];
}
- (NSComparisonResult)localizedStandardCompare:(NSString *)other {
    return [self compare:other options:NSCaseInsensitiveSearch | NSNumericSearch];
}
- (NSRange)localizedStandardRangeOfString:(NSString *)part {
    return [self rangeOfString:part options:NSCaseInsensitiveSearch];
}
- (BOOL)localizedStandardContainsString:(NSString *)part {
    return [self localizedStandardRangeOfString:part].location != NSNotFound;
}
- (BOOL)localizedCaseInsensitiveContainsString:(NSString *)part {
    return [self localizedStandardContainsString:part];
}

- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old
                                        withString:(NSString *)new
                                           options:(NSStringCompareOptions)options
                                             range:(NSRange)range {
    NSMutableString *result = [self mutableCopy];
    [result replaceOccurrencesOfString:old withString:new options:options range:range];
    return [result copy];
}
- (NSString *)stringByReplacingCharactersInRange:(NSRange)range withString:(NSString *)string {
    NSMutableString *result = [self mutableCopy];
    [result replaceCharactersInRange:range withString:string];
    return [result copy];
}
- (NSString *)commonPrefixWithString:(NSString *)other options:(NSStringCompareOptions)options {
    OPEN(self, left);
    OPEN(other, right);
    NSUInteger i = 0;
    for (; i < left.length && i < right.length; i++) {
        unichar a = idunn_unit(&left, i), b = idunn_unit(&right, i);
        if (options & NSCaseInsensitiveSearch) a = idunn_lower(a), b = idunn_lower(b);
        if (a != b) break;
    }
    return [self substringToIndex:i];
}

// The first letter of each word large, and the others small.
- (NSString *)capitalizedString {
    OPEN(self, text);
    struct units out = {0};
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    BOOL in_word = NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar unit = idunn_unit(&text, i);
        BOOL is_letter = [letters characterIsMember:unit];
        idunn_append(&out, in_word ? idunn_lower(unit) : idunn_upper(unit));
        in_word = is_letter || (in_word && (unit == '\'' || unit == 0x2019));
    }
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}
#define WITHOUT_LANGUAGE(name, localized, with_locale)                                             \
    -(NSString *)localized { return self.name; }                                                   \
    -(NSString *)with_locale : (id)locale { return self.name; }
WITHOUT_LANGUAGE(lowercaseString, localizedLowercaseString, lowercaseStringWithLocale)
WITHOUT_LANGUAGE(uppercaseString, localizedUppercaseString, uppercaseStringWithLocale)
WITHOUT_LANGUAGE(capitalizedString, localizedCapitalizedString, capitalizedStringWithLocale)
- (instancetype)initWithFormat:(NSString *)format locale:(id)locale arguments:(va_list)arguments {
    return [self initWithFormat:format arguments:arguments];
}
- (instancetype)initWithFormat:(NSString *)format locale:(id)locale, ... {
    va_list arguments;
    va_start(arguments, locale);
    self = [self initWithFormat:format arguments:arguments];
    va_end(arguments);
    return self;
}

// ---- Lines ----

- (void)getLineStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contents forRange:(NSRange)range {
    OPEN(self, text);
    if (range.location > text.length || range.length > text.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, text.length);
    }
    NSCharacterSet *newlines = [NSCharacterSet newlineCharacterSet];
#define ENDS_LINE(at)                                                                              \
    ([newlines characterIsMember:idunn_unit(&text, at)] &&                                         \
     !(idunn_unit(&text, at) == '\r' && (at) + 1 < text.length && idunn_unit(&text, (at) + 1) == '\n'))
    NSUInteger first = range.location, last = range.location + range.length;
    while (first && !ENDS_LINE(first - 1)) first--;
    if (last > first && ENDS_LINE(last - 1) && range.length) last--;
    while (last < text.length && !ENDS_LINE(last)) last++;
    NSUInteger inner = last;
    if (inner > first && inner < text.length && idunn_unit(&text, inner) == '\n' && idunn_unit(&text, inner - 1) == '\r') inner--;
    if (start) *start = first;
    if (end) *end = last < text.length ? last + 1 : last;
    if (contents) *contents = inner;
}
- (void)getParagraphStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contents forRange:(NSRange)range {
    [self getLineStart:start end:end contentsEnd:contents forRange:range];
}
- (NSRange)lineRangeForRange:(NSRange)range {
    NSUInteger start, end;
    [self getLineStart:&start end:&end contentsEnd:NULL forRange:range];
    return NSMakeRange(start, end - start);
}
- (NSRange)paragraphRangeForRange:(NSRange)range {
    return [self lineRangeForRange:range];
}
- (void)enumerateLinesUsingBlock:(void (^)(NSString *line, BOOL *stop))block {
    NSUInteger length = self.length, at = 0;
    BOOL stop = NO;
    while (at < length && !stop) {
        NSUInteger end, contents;
        [self getLineStart:NULL end:&end contentsEnd:&contents forRange:NSMakeRange(at, 0)];
        block([self substringWithRange:NSMakeRange(at, contents - at)], &stop);
        at = end;
    }
}
@end
