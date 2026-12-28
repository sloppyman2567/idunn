// NSScanner. Where Apple's pages leave a case open, it does what the tests of
// swift-corelibs-foundation expect: spaces can follow the sign of a whole number, and
// "0x" without a digit after it is a zero.
#include "Text.h"

double strtod(const char *text, char **end);

@implementation NSScanner {
    NSUInteger at;
}
+ (instancetype)scannerWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}
+ (id)localizedScannerWithString:(NSString *)string {
    NSScanner *scanner = [self scannerWithString:string];
    scanner.locale = [NSLocale currentLocale];
    return scanner;
}
- (instancetype)initWithString:(NSString *)string {
    if (!string) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    if ((self = [super init])) {
        _string = [string copy];
        _charactersToBeSkipped = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    }
    return self;
}
- (id)copyWithZone:(void *)zone {
    NSScanner *copy = [[[self class] alloc] initWithString:_string];
    copy->at = at;
    copy->_charactersToBeSkipped = _charactersToBeSkipped;
    copy->_caseSensitive = _caseSensitive;
    copy->_locale = _locale;
    return copy;
}
- (NSUInteger)scanLocation {
    return at;
}
- (void)setScanLocation:(NSUInteger)location {
    if (location > _string.length) [NSException raise:NSRangeException format:@"%lu is beyond the end of the string", location];
    at = location;
}

// Where the next thing starts.
- (NSUInteger)skip:(const struct text *)text from:(NSUInteger)start {
    while (_charactersToBeSkipped && start < text->length && [_charactersToBeSkipped characterIsMember:idunn_unit(text, start)]) start++;
    return start;
}
- (BOOL)isAtEnd {
    OPEN(_string, text);
    return [self skip:&text from:at] == text.length;
}
// The text from `start` to `end` was found.
- (BOOL)found:(NSString **)result from:(NSUInteger)start to:(NSUInteger)end {
    if (start == end) return NO;
    if (result) *result = [_string substringWithRange:NSMakeRange(start, end - start)];
    at = end;
    return YES;
}

- (BOOL)scanString:(NSString *)string intoString:(NSString **)result {
    OPEN(_string, text);
    NSUInteger start = [self skip:&text from:at];
    NSRange rest = NSMakeRange(start, text.length - start);
    NSUInteger options = NSAnchoredSearch | (_caseSensitive ? 0 : NSCaseInsensitiveSearch);
    NSRange found = string.length ? [_string rangeOfString:string options:options range:rest] : NSMakeRange(NSNotFound, 0);
    return found.location != NSNotFound && [self found:result from:start to:NSMaxRange(found)];
}
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString **)result {
    OPEN(_string, text);
    NSUInteger start = [self skip:&text from:at];
    NSRange rest = NSMakeRange(start, text.length - start);
    NSRange found = [_string rangeOfString:string options:_caseSensitive ? 0 : NSCaseInsensitiveSearch range:rest];
    return [self found:result from:start to:found.location == NSNotFound ? text.length : found.location];
}
- (BOOL)scan:(NSCharacterSet *)set isMember:(BOOL)is_member intoString:(NSString **)result {
    OPEN(_string, text);
    NSUInteger start = [self skip:&text from:at], end = start;
    while (end < text.length && [set characterIsMember:idunn_unit(&text, end)] == is_member) end++;
    return [self found:result from:start to:end];
}
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
    return [self scan:set isMember:YES intoString:result];
}
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
    return [self scan:set isMember:NO intoString:result];
}

// ---- Numbers ----

static int digit_of(unichar c) {
    return c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : 16;
}
// A whole number without its sign. More than 64 bits become the largest number.
- (BOOL)scanWhole:(unsigned long long *)value negative:(BOOL *)is_negative base:(int)base {
    OPEN(_string, text);
    NSUInteger i = [self skip:&text from:at];
    BOOL overflows = NO;
    *value = 0;
    *is_negative = NO;
    if (base == 10 && i < text.length && (idunn_unit(&text, i) == '-' || idunn_unit(&text, i) == '+')) {
        *is_negative = idunn_unit(&text, i) == '-';
        i = [self skip:&text from:i + 1];
    }
    BOOL has_prefix = base == 16 && i + 2 < text.length && idunn_unit(&text, i) == '0' && (idunn_unit(&text, i + 1) | 32) == 'x';
    if (has_prefix && digit_of(idunn_unit(&text, i + 2)) < 16) i += 2;
    NSUInteger start = i;
    for (int digit; i < text.length && (digit = digit_of(idunn_unit(&text, i))) < base; i++) {
        overflows |= __builtin_mul_overflow(*value, (unsigned long long)base, value);
        overflows |= __builtin_add_overflow(*value, (unsigned long long)digit, value);
    }
    if (i == start) return NO;
    if (overflows) *value = ~0ull;
    at = i;
    return YES;
}
- (BOOL)scanSigned:(long long *)result limit:(unsigned long long)limit {
    unsigned long long value;
    BOOL is_negative;
    if (![self scanWhole:&value negative:&is_negative base:10]) return NO;
    if (value > limit + is_negative) value = limit + is_negative;
    *result = (long long)(is_negative ? -value : value);
    return YES;
}
- (BOOL)scanInt:(int *)result {
    long long value;
    if (![self scanSigned:&value limit:__INT_MAX__]) return NO;
    if (result) *result = (int)value;
    return YES;
}
- (BOOL)scanInteger:(NSInteger *)result {
    return [self scanLongLong:(long long *)result];
}
- (BOOL)scanLongLong:(long long *)result {
    long long value;
    if (![self scanSigned:&value limit:__LONG_LONG_MAX__]) return NO;
    if (result) *result = value;
    return YES;
}
// Apple does not say what a minus does here. This is the negative number's own bits.
- (BOOL)scanUnsignedLongLong:(unsigned long long *)result {
    unsigned long long value;
    BOOL is_negative;
    if (![self scanWhole:&value negative:&is_negative base:10]) return NO;
    if (result) *result = is_negative && value != ~0ull ? -value : value;
    return YES;
}
- (BOOL)scanHexInt:(unsigned *)result {
    unsigned long long value;
    if (![self scanHexLongLong:&value]) return NO;
    if (result) *result = value > ~0u ? ~0u : (unsigned)value;
    return YES;
}
- (BOOL)scanHexLongLong:(unsigned long long *)result {
    unsigned long long value;
    BOOL is_negative;
    if (![self scanWhole:&value negative:&is_negative base:16]) return NO;
    if (result) *result = value;
    return YES;
}
- (BOOL)scanDouble:(double *)result {
    OPEN(_string, text);
    NSUInteger start = [self skip:&text from:at], i = start, digits = 0;
    NSString *separator = [_locale objectForKey:NSLocaleDecimalSeparator]; // it can be a dictionary
    unichar point = separator.length ? [separator characterAtIndex:0] : '.';
#define UNIT(index) ((index) < text.length ? idunn_unit(&text, index) : 0)
#define IS_DIGIT(index) (UNIT(index) >= '0' && UNIT(index) <= '9')
    if (UNIT(i) == '-' || UNIT(i) == '+') i++;
    for (; IS_DIGIT(i); i++) digits++;
    NSUInteger point_at = UNIT(i) == point ? i++ : NSNotFound;
    for (; point_at != NSNotFound && IS_DIGIT(i); i++) digits++;
    if (!digits) return NO;
    if ((UNIT(i) | 32) == 'e') {
        NSUInteger exponent = i + 1;
        if (UNIT(exponent) == '-' || UNIT(exponent) == '+') exponent++;
        if (IS_DIGIT(exponent)) {
            for (i = exponent; IS_DIGIT(i);) i++;
        }
    }
#undef IS_DIGIT
#undef UNIT
    char *number = idunn_allocate(i - start + 1);
    for (NSUInteger n = start; n < i; n++) number[n - start] = n == point_at ? '.' : (char)idunn_unit(&text, n);
    number[i - start] = 0;
    if (result) *result = strtod(number, NULL);
    free(number);
    at = i;
    return YES;
}
- (BOOL)scanFloat:(float *)result {
    double value;
    if (![self scanDouble:&value]) return NO;
    if (result) *result = (float)value;
    return YES;
}
@end
