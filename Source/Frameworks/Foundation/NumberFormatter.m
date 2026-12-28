// NSNumberFormatter, for English. Numbers are rounded as decimal digits: the fewest that
// mean the same double, so 2.675 has a five at its end.
#include "Formats.h"
#include "Text.h"

enum { MOST_DIGITS = 800, MOST_PLACES = 340, NO_LIMIT = 2000000000 };

// 0.d1d2d3... times ten to the power of `point`.
struct digits {
    char digit[MOST_DIGITS]; // 0 to 9
    int count, point;
    BOOL is_negative;
};

// Text such as "-12.5e3", which has a digit.
static void read_digits(const char *text, struct digits *out) {
    out->count = out->point = 0;
    out->is_negative = *text == '-';
    BOOL has_point = NO;
    for (text += *text == '-' || *text == '+'; *text && (*text | 32) != 'e'; text++) {
        if (*text == '.') {
            has_point = YES;
            continue;
        }
        if (!out->count && *text == '0') { // no zeros at the start
            out->point -= has_point;
            continue;
        }
        if (out->count < MOST_DIGITS) out->digit[out->count++] = *text - '0';
        out->point += !has_point;
    }
    if (*text) {
        int exponent = 0, sign = text[1] == '-' ? -1 : 1;
        for (text += text[1] == '-' || text[1] == '+' ? 2 : 1; *text && exponent < 100000; text++) exponent = exponent * 10 + *text - '0';
        out->point += sign * exponent;
    }
    while (out->count && !out->digit[out->count - 1]) out->count--;
    if (!out->count) out->point = 0;
}
static void digits_of(NSNumber *number, struct digits *out) {
    char kind = number.objCType[0];
    if ([number isKindOfClass:[NSDecimalNumber class]] || (kind != 'd' && kind != 'f')) {
        read_digits(number.stringValue.UTF8String, out);
        return;
    }
    char text[40];
    double value = number.doubleValue;
    for (int places = 14; places < 17; places++) {
        snprintf(text, sizeof text, "%.*e", places, value);
        if (strtod(text, NULL) == value) break;
    }
    read_digits(text, out);
}
// Keep this many digits.
static void round_digits(struct digits *number, int keep, NSNumberFormatterRoundingMode mode) {
    if (keep >= number->count) return;
    BOOL is_up;
    int next = keep < 0 ? 0 : number->digit[keep]; // the first that goes
    BOOL is_half = next == 5 && number->count == keep + 1, is_odd = keep > 0 && number->digit[keep - 1] % 2;
    switch (mode) {
        case NSNumberFormatterRoundCeiling: is_up = !number->is_negative; break;
        case NSNumberFormatterRoundFloor: is_up = number->is_negative; break;
        case NSNumberFormatterRoundDown: is_up = NO; break;
        case NSNumberFormatterRoundUp: is_up = YES; break;
        case NSNumberFormatterRoundHalfDown: is_up = next >= 5 && !is_half; break;
        case NSNumberFormatterRoundHalfUp: is_up = next >= 5; break;
        default: is_up = is_half ? is_odd : next >= 5; break; // to the even one
    }
    if (keep < 0) { // all of it is far behind the last place, which is at `point - keep`
        number->point -= keep;
        keep = 0;
    }
    number->count = keep;
    if (is_up) {
        while (number->count && number->digit[number->count - 1] == 9) number->count--;
        if (number->count) {
            number->digit[number->count - 1]++;
        } else {
            number->digit[number->count++] = 1;
            number->point++;
        }
    }
    while (number->count && !number->digit[number->count - 1]) number->count--;
    if (!number->count) number->point = 0;
}
static int digit_at(const struct digits *number, int index) { return index >= 0 && index < number->count ? number->digit[index] : 0; }

// What the styles start with, as TestNumberFormatter.swift of swift-corelibs-foundation has it.
static const struct style {
    int most_integers, least_fraction, most_fraction, group;
    BOOL is_money;
} styles[] = {
    [NSNumberFormatterNoStyle] = {42, 0, 0, 0, NO},
    [NSNumberFormatterDecimalStyle] = {NO_LIMIT, 0, 3, 3, NO},
    [NSNumberFormatterCurrencyStyle] = {NO_LIMIT, 2, 2, 3, YES},
    [NSNumberFormatterPercentStyle] = {NO_LIMIT, 0, 0, 3, NO},
    [NSNumberFormatterScientificStyle] = {1, 0, MOST_PLACES, 0, NO},
    [NSNumberFormatterOrdinalStyle] = {NO_LIMIT, 0, 0, 3, NO},
    [NSNumberFormatterCurrencyISOCodeStyle] = {NO_LIMIT, 2, 2, 3, YES},
    [NSNumberFormatterCurrencyAccountingStyle] = {NO_LIMIT, 2, 2, 3, YES},
};

@implementation NSNumberFormatter {
    NSMutableDictionary *settings; // what the program has set, which stays when the style changes
}
- (instancetype)init {
    if ((self = [super init])) {
        settings = [NSMutableDictionary dictionary];
        _formatterBehavior = NSNumberFormatterBehavior10_4;
    }
    return self;
}
- (id)setting:(NSString *)name {
    @synchronized(settings) {
        return settings[name];
    }
}
- (void)set:(NSString *)name to:(id)value {
    @synchronized(settings) {
        settings[name] = value;
    }
}
- (const struct style *)style {
    return &styles[self.numberStyle];
}
- (void)setNumberStyle:(NSNumberFormatterStyle)style {
    BOOL is_there = style == NSNumberFormatterNoStyle || (style < sizeof styles / sizeof *styles && styles[style].most_integers);
    if (!is_there) [NSException raise:NSInvalidArgumentException format:@"the number style %lu is not there", style];
    _numberStyle = style;
}

#define COUNT(name, Name, preset)                                                                                      \
    -(NSUInteger)name {                                                                                                \
        NSNumber *value = [self setting:@ #name];                                                                      \
        return value ? value.unsignedIntegerValue : (NSUInteger)(preset);                                              \
    }                                                                                                                  \
    -(void)set##Name : (NSUInteger)value {                                                                             \
        [self set:@ #name to:@(value)];                                                                                \
    }
#define SWITCH(name, Name, preset)                                                                                     \
    -(BOOL)name {                                                                                                      \
        NSNumber *value = [self setting:@ #name];                                                                      \
        return value ? value.boolValue : (preset);                                                                     \
    }                                                                                                                  \
    -(void)set##Name : (BOOL)value {                                                                                   \
        [self set:@ #name to:@(value)];                                                                                \
    }
#define VALUE(type, name, Name, preset)                                                                                \
    -(type *)name {                                                                                                    \
        type *value = [self setting:@ #name];                                                                          \
        return value ? value : (preset);                                                                               \
    }                                                                                                                  \
    -(void)set##Name : (type *)value {                                                                                 \
        [self set:@ #name to:[value copy]];                                                                            \
    }
- (NSNumberFormatterRoundingMode)roundingMode {
    NSNumber *mode = [self setting:@"roundingMode"];
    return mode ? mode.unsignedIntegerValue : NSNumberFormatterRoundHalfEven;
}
- (void)setRoundingMode:(NSNumberFormatterRoundingMode)mode {
    [self set:@"roundingMode" to:@(mode)];
}
COUNT(minimumIntegerDigits, MinimumIntegerDigits, 1)
COUNT(maximumIntegerDigits, MaximumIntegerDigits, self.style->most_integers)
COUNT(minimumFractionDigits, MinimumFractionDigits, self.style->least_fraction)
// Setting one moves the other if they do not fit, as Apple's page says about digits.
- (NSUInteger)maximumFractionDigits {
    NSNumber *value = [self setting:@"maximumFractionDigits"];
    NSUInteger most = value ? value.unsignedIntegerValue : (NSUInteger)self.style->most_fraction, least = self.minimumFractionDigits;
    return most > least ? most : least;
}
- (void)setMaximumFractionDigits:(NSUInteger)value {
    [self set:@"maximumFractionDigits" to:@(value)];
    if (self.minimumFractionDigits > value) self.minimumFractionDigits = value;
}
COUNT(minimumSignificantDigits, MinimumSignificantDigits, 1)
COUNT(maximumSignificantDigits, MaximumSignificantDigits, 6)
COUNT(groupingSize, GroupingSize, self.style->group)
COUNT(secondaryGroupingSize, SecondaryGroupingSize, 0)
SWITCH(usesGroupingSeparator, UsesGroupingSeparator, self.style->group != 0)
SWITCH(usesSignificantDigits, UsesSignificantDigits, [self setting:@"minimumSignificantDigits"] || [self setting:@"maximumSignificantDigits"])
SWITCH(alwaysShowsDecimalSeparator, AlwaysShowsDecimalSeparator, NO)
SWITCH(generatesDecimalNumbers, GeneratesDecimalNumbers, NO)
SWITCH(allowsFloats, AllowsFloats, YES)
SWITCH(isLenient, Lenient, NO)
VALUE(NSLocale, locale, Locale, [NSLocale currentLocale])
VALUE(NSNumber, multiplier, Multiplier, self.numberStyle == NSNumberFormatterPercentStyle ? @100 : nil)
VALUE(NSNumber, minimum, Minimum, nil)
VALUE(NSNumber, maximum, Maximum, nil)
VALUE(NSString, decimalSeparator, DecimalSeparator, self.locale.decimalSeparator)
VALUE(NSString, currencyDecimalSeparator, CurrencyDecimalSeparator, self.decimalSeparator)
VALUE(NSString, groupingSeparator, GroupingSeparator, self.locale.groupingSeparator)
VALUE(NSString, currencyGroupingSeparator, CurrencyGroupingSeparator, self.groupingSeparator)
VALUE(NSString, percentSymbol, PercentSymbol, @"%")
VALUE(NSString, minusSign, MinusSign, @"-")
VALUE(NSString, plusSign, PlusSign, @"+")
VALUE(NSString, exponentSymbol, ExponentSymbol, @"E")
VALUE(NSString, notANumberSymbol, NotANumberSymbol, @"NaN")
VALUE(NSString, positiveInfinitySymbol, PositiveInfinitySymbol, @"\u221e")
VALUE(NSString, negativeInfinitySymbol, NegativeInfinitySymbol, [self.minusSign stringByAppendingString:@"\u221e"])
VALUE(NSString, zeroSymbol, ZeroSymbol, nil)
VALUE(NSString, nilSymbol, NilSymbol, @"")
VALUE(NSString, internationalCurrencySymbol, InternationalCurrencySymbol, self.currencyCode)

// Of the countries only the largest currencies are here. "XXX" is no currency.
- (NSString *)currencyCode {
    NSString *code = [self setting:@"currencyCode"], *country = self.locale.countryCode;
    if (code) return code;
    NSDictionary *codes = @{@"US" : @"USD", @"GB" : @"GBP", @"JP" : @"JPY", @"CA" : @"CAD", @"AU" : @"AUD", @"IN" : @"INR", @"KR" : @"KRW", @"CN" : @"CNY"};
    BOOL has_euro = country && [@"AT BE CY DE EE ES FI FR GR HR IE IT LT LU LV MT NL PT SI SK" rangeOfString:country].location != NSNotFound;
    if (has_euro) return @"EUR";
    return !country ? @"USD" : codes[country] ? codes[country] : @"XXX";
}
- (void)setCurrencyCode:(NSString *)code {
    [self set:@"currencyCode" to:[code copy]];
}
// As in common/main/en.xml of Unicode's CLDR. Others show their code.
- (NSString *)currencySymbol {
    NSString *symbol = [self setting:@"currencySymbol"], *code = self.currencyCode;
    if (symbol) return symbol;
    NSDictionary *symbols = @{@"USD" : @"$", @"GBP" : @"\u00a3", @"EUR" : @"\u20ac", @"JPY" : @"\u00a5", @"CAD" : @"CA$", @"AUD" : @"A$",
                              @"INR" : @"\u20b9", @"KRW" : @"\u20a9", @"CNY" : @"CN\u00a5", @"XXX" : @"\u00a4"};
    symbol = symbols[code];
    return symbol ? symbol : code;
}
- (void)setCurrencySymbol:(NSString *)symbol {
    [self set:@"currencySymbol" to:[symbol copy]];
}
// A code of letters needs a space before the number.
- (NSString *)moneyPrefix {
    if (!self.style->is_money) return @"";
    NSString *symbol = self.numberStyle == NSNumberFormatterCurrencyISOCodeStyle ? self.internationalCurrencySymbol : self.currencySymbol;
    unichar last = symbol.length ? [symbol characterAtIndex:symbol.length - 1] : 0;
    return (last | 32) >= 'a' && (last | 32) <= 'z' ? [symbol stringByAppendingString:@"\u00a0"] : symbol;
}
- (NSString *)percentSuffix {
    return self.numberStyle == NSNumberFormatterPercentStyle ? self.percentSymbol : @"";
}
- (BOOL)isAccounting {
    return self.numberStyle == NSNumberFormatterCurrencyAccountingStyle;
}
VALUE(NSString, positivePrefix, PositivePrefix, [self moneyPrefix])
VALUE(NSString, positiveSuffix, PositiveSuffix, [self percentSuffix])
VALUE(NSString, negativePrefix, NegativePrefix, [self isAccounting] ? [@"(" stringByAppendingString:[self moneyPrefix]] : [self.minusSign stringByAppendingString:[self moneyPrefix]])
VALUE(NSString, negativeSuffix, NegativeSuffix, [self isAccounting] ? @")" : [self percentSuffix])
#undef COUNT
#undef SWITCH
#undef VALUE

// ---- Writing ----

- (NSString *)stringFromNumber:(NSNumber *)number {
    if (!number) return self.nilSymbol;
    double value = number.doubleValue;
    if (value != value) return self.notANumberSymbol;
    if (__builtin_isinf(value)) return value > 0 ? self.positiveInfinitySymbol : self.negativeInfinitySymbol;
    if (!value && self.zeroSymbol) return self.zeroSymbol;
    struct digits digits;
    NSNumber *multiplier = self.multiplier;
    BOOL is_percent = multiplier && [multiplier isEqualToNumber:@100];
    if (multiplier && !is_percent) number = @(value * multiplier.doubleValue);
    digits_of(number, &digits);
    if (is_percent && digits.count) digits.point += 2;

    int least_integers = (int)MIN(self.minimumIntegerDigits, (NSUInteger)MOST_PLACES), most_integers = (int)MIN(self.maximumIntegerDigits, (NSUInteger)NO_LIMIT);
    int least = (int)MIN(self.minimumFractionDigits, (NSUInteger)MOST_PLACES), most = (int)MIN(self.maximumFractionDigits, (NSUInteger)MOST_PLACES);
    NSNumberFormatterRoundingMode mode = self.roundingMode;
    NSString *exponent = @"";
    if (self.numberStyle == NSNumberFormatterOrdinalStyle) mode = NSNumberFormatterRoundDown; // 1.23 is "1st"
    if (self.numberStyle == NSNumberFormatterScientificStyle) {
        round_digits(&digits, self.usesSignificantDigits ? (int)MIN(self.maximumSignificantDigits, (NSUInteger)MOST_PLACES) : most + 1, mode);
        int power = digits.count ? digits.point - 1 : 0;
        exponent = [NSString stringWithFormat:@"%@%@%d", self.exponentSymbol, power < 0 ? self.minusSign : @"", power < 0 ? -power : power];
        if (digits.count) digits.point = 1;
    } else if (self.usesSignificantDigits) {
        int least_digits = (int)MIN(self.minimumSignificantDigits, (NSUInteger)MOST_PLACES), most_digits = (int)MIN(self.maximumSignificantDigits, (NSUInteger)MOST_PLACES);
        round_digits(&digits, most_digits, mode);
        least = MAX(MAX(least_digits, digits.count) - (digits.count ? digits.point : 1), 0);
        most = MAX(least, MOST_PLACES);
    } else {
        round_digits(&digits, digits.point + most, mode);
    }

    int integers = MAX(digits.point, 0), places = MAX(digits.count - digits.point, 0);
    places = digits.count ? MIN(MAX(places, least), MAX(most, least)) : least;
    int shown = MIN(MAX(integers, least_integers), MAX(most_integers, least_integers));
    if (!shown && !places) shown = 1;
    BOOL is_money = self.style->is_money;
    NSString *group = is_money ? self.currencyGroupingSeparator : self.groupingSeparator;
    NSUInteger first = self.usesGroupingSeparator ? self.groupingSize : 0, second = self.secondaryGroupingSize;
    if (!second) second = first;
    NSMutableString *out = [NSMutableString stringWithString:digits.is_negative ? self.negativePrefix : self.positivePrefix];
    for (int left = shown; left; left--) {
        [out appendFormat:@"%d", digit_at(&digits, digits.point - left)];
        NSUInteger after = (NSUInteger)left - 1;
        if (first && after >= first && (after - first) % second == 0) [out appendString:group];
    }
    if (places || self.alwaysShowsDecimalSeparator) [out appendString:is_money ? self.currencyDecimalSeparator : self.decimalSeparator];
    for (int i = 0; i < places; i++) [out appendFormat:@"%d", digit_at(&digits, digits.point + i)];
    [out appendString:exponent];
    if (self.numberStyle == NSNumberFormatterOrdinalStyle) {
        int ones = digit_at(&digits, digits.point - 1), tens = digit_at(&digits, digits.point - 2);
        [out appendString:tens == 1 || ones > 3 || !ones ? @"th" : ones == 1 ? @"st" : ones == 2 ? @"nd" : @"rd"];
    }
    [out appendString:digits.is_negative ? self.negativeSuffix : self.positiveSuffix];
    return [out copy];
}

// ---- Reading ----

// The text without this at both ends, or nil.
static NSString *between(NSString *text, NSString *start, NSString *end) {
    if (text.length < start.length + end.length) return nil;
    if ((start.length && ![text hasPrefix:start]) || (end.length && ![text hasSuffix:end])) return nil; // empty ones say NO
    return [text substringWithRange:NSMakeRange(start.length, text.length - start.length - end.length)];
}
- (NSNumber *)numberFromString:(NSString *)string {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *text = [string stringByTrimmingCharactersInSet:spaces];
    if (!text.length) return nil;
    if ([text isEqualToString:self.notANumberSymbol]) return @(__builtin_nan(""));
    if ([text isEqualToString:self.positiveInfinitySymbol]) return @(__builtin_inf());
    if ([text isEqualToString:self.negativeInfinitySymbol]) return @(-__builtin_inf());
    if (self.zeroSymbol && [text isEqualToString:self.zeroSymbol]) return @0;
    // The longer start first: a prefix can be empty.
    BOOL is_negative = YES;
    NSString *body = between(text, self.negativePrefix, self.negativeSuffix);
    if (!body) {
        is_negative = NO;
        body = between(text, self.positivePrefix, self.positiveSuffix);
    }
    if (!body && self.isLenient) body = text;
    OPEN(body, units);
    BOOL is_money = self.style->is_money, has_groups = self.usesGroupingSeparator || self.isLenient;
    NSString *points = is_money ? self.currencyDecimalSeparator : self.decimalSeparator;
    NSString *groups = is_money ? self.currencyGroupingSeparator : self.groupingSeparator;
    unichar point = points.length ? [points characterAtIndex:0] : '.', group = groups.length ? [groups characterAtIndex:0] : 0;
    char number[MOST_DIGITS + 2];
    int count = 0, digits = 0;
    BOOL has_point = NO, has_exponent = NO;
    if (is_negative) number[count++] = '-';
    for (NSUInteger i = 0; i < units.length; i++) {
        unichar c = idunn_unit(&units, i);
        if (count >= MOST_DIGITS) return nil;
        if (c >= '0' && c <= '9') {
            number[count++] = (char)c;
            digits++;
        } else if (c == point && !has_point && !has_exponent) {
            number[count++] = '.';
            has_point = YES;
        } else if (has_groups && group && c == group && digits && !has_point && !has_exponent) {
            continue;
        } else if ((c == 'E' || c == 'e') && digits && !has_exponent) {
            number[count++] = 'e';
            has_exponent = YES;
            digits = 0; // the power needs its own
            if (i + 1 < units.length && (idunn_unit(&units, i + 1) == '-' || idunn_unit(&units, i + 1) == '+')) number[count++] = (char)idunn_unit(&units, ++i);
        } else {
            return nil;
        }
    }
    if (!digits) return nil;
    number[count] = 0;
    struct digits value;
    read_digits(number, &value);
    NSNumber *multiplier = self.multiplier, *result;
    long long whole = 0;
    BOOL is_whole = value.count <= value.point && value.point <= 19 && (value.count || !is_negative); // "-0" is a real number
    for (int i = 0; is_whole && i < value.point; i++) {
        is_whole = !__builtin_mul_overflow(whole, 10, &whole) && !__builtin_sub_overflow(whole, digit_at(&value, i), &whole);
    }
    if (is_whole && !is_negative) is_whole = !__builtin_sub_overflow(0, whole, &whole);
    if (self.generatesDecimalNumbers && !multiplier) {
        result = [NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:number]];
    } else if (is_whole && !multiplier) {
        result = @(whole);
    } else {
        double real = strtod(number, NULL);
        if (multiplier.doubleValue) real /= multiplier.doubleValue;
        result = @(real);
    }
    BOOL is_float = has_point || !is_whole;
    if (is_float && !self.allowsFloats) return nil;
    if ((self.minimum && [result compare:self.minimum] == NSOrderedAscending) || (self.maximum && [result compare:self.maximum] == NSOrderedDescending)) return nil;
    return result;
}

+ (NSString *)localizedStringFromNumber:(NSNumber *)number numberStyle:(NSNumberFormatterStyle)style {
    NSNumberFormatter *formatter = [self new];
    formatter.numberStyle = style;
    return [formatter stringFromNumber:number];
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:[NSNumber class]] ? [self stringFromNumber:object] : nil;
}
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error {
    NSNumber *number = string ? [self numberFromString:string] : nil;
    if (number && result) *result = number;
    if (!number && error) *error = [NSString stringWithFormat:@"'%@' is no number", string];
    return number != nil;
}
- (id)copyWithZone:(void *)zone {
    NSNumberFormatter *copy = [[self class] new];
    @synchronized(settings) {
        copy->settings = [settings mutableCopy];
    }
    copy->_numberStyle = _numberStyle;
    copy->_formatterBehavior = _formatterBehavior;
    return copy;
}
@end
