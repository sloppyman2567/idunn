// NSNull, NSValue, NSNumber and NSDate.
#include "../QuartzCore/Geometry.h"
#include "Foundation.h"

// There is only one, and programs compare its address.
struct nothing {};
CONSTANT_OBJECT(__kCFNull, NSNull, struct nothing, {});
EXPORT const void *const kCFNull = &__kCFNull;
@implementation NSNull
+ (void)load {
    idunn_never_free(self);
}
+ (NSNull *)null {
    return (__bridge NSNull *)kCFNull;
}
+ (instancetype)allocWithZone:(void *)zone {
    return (id)[self null];
}
+ (instancetype)alloc {
    return (id)[self null];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSString *)description {
    return @"<null>";
}
@end

// Bytes of any C type, such as a rectangle.
@interface IdunnValue : NSValue {
    NSData *bytes;
    char *type;
}
- (instancetype)initWithBytes:(const void *)value type:(const char *)text;
@end

NSRange NSUnionRange(NSRange left, NSRange right) {
    NSUInteger start = left.location < right.location ? left.location : right.location;
    NSUInteger end = NSMaxRange(left) > NSMaxRange(right) ? NSMaxRange(left) : NSMaxRange(right);
    return NSMakeRange(start, end - start);
}
NSRange NSIntersectionRange(NSRange left, NSRange right) {
    NSRange first = left.location <= right.location ? left : right, second = left.location <= right.location ? right : left;
    if (second.location >= NSMaxRange(first)) { // or an empty one where the other begins
        BOOL is_inside = first.location == second.location && !first.length && second.length;
        return is_inside ? first : NSMakeRange(0, 0);
    }
    NSUInteger end = NSMaxRange(first) < NSMaxRange(second) ? NSMaxRange(first) : NSMaxRange(second);
    return NSMakeRange(second.location, end - second.location);
}
NSString *NSStringFromRange(NSRange range) { return [NSString stringWithFormat:@"{%lu, %lu}", range.location, range.length]; }
// The first two numbers in the text.
NSRange NSRangeFromString(NSString *string) {
    NSUInteger numbers[2] = {0, 0}, at = 0, length = string.length;
    for (int i = 0; i < 2; i++) {
        while (at < length && ([string characterAtIndex:at] < '0' || [string characterAtIndex:at] > '9')) at++;
        for (; at < length && [string characterAtIndex:at] >= '0' && [string characterAtIndex:at] <= '9'; at++) {
            numbers[i] = numbers[i] * 10 + [string characterAtIndex:at] - '0';
        }
    }
    return NSMakeRange(numbers[0], numbers[1]);
}

@implementation NSValue
- (const char *)objCType {
    [self doesNotRecognizeSelector:_cmd];
    return NULL;
}
- (void)getValue:(void *)value {
    [self doesNotRecognizeSelector:_cmd];
}
+ (NSValue *)valueWithBytes:(const void *)value objCType:(const char *)type {
    return [[IdunnValue alloc] initWithBytes:value type:type];
}
+ (NSValue *)value:(const void *)value withObjCType:(const char *)type {
    return [self valueWithBytes:value objCType:type];
}
+ (NSValue *)valueWithPointer:(const void *)pointer {
    return [self valueWithBytes:&pointer objCType:"^v"];
}
+ (NSValue *)valueWithRange:(NSRange)range {
    return [self valueWithBytes:&range objCType:@encode(NSRange)];
}
- (NSRange)rangeValue {
    NSRange range = {0, 0};
    if (!strcmp(self.objCType, @encode(NSRange))) [self getValue:&range];
    return range;
}
- (instancetype)initWithBytes:(const void *)value objCType:(const char *)type {
    return (id)[NSValue valueWithBytes:value objCType:type];
}
- (void)getValue:(void *)value size:(NSUInteger)size {
    NSUInteger own;
    NSGetSizeAndAlignment(self.objCType, &own, NULL);
    if (size != own) [NSException raise:NSInvalidArgumentException format:@"a value of %lu bytes, not %lu", own, size];
    [self getValue:value];
}
- (void *)pointerValue {
    void *pointer = NULL;
    if (!strcmp(self.objCType, "^v")) [self getValue:&pointer];
    return pointer;
}
+ (NSValue *)valueWithNonretainedObject:(id)object {
    return [self valueWithPointer:(__bridge void *)object];
}
- (id)nonretainedObjectValue {
    return (__bridge id)self.pointerValue;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

// How many bytes a value of an encoded type has, and how it is aligned.
static size_t size_of_type(const char **type, size_t *alignment) {
    char kind = *(*type)++;
    size_t size = 0;
    *alignment = 1;
    if (kind == '{') {
        while (**type != '=' && **type != '}') (*type)++;
        if (**type == '=') (*type)++;
        while (**type != '}') {
            size_t part_alignment, part = size_of_type(type, &part_alignment);
            size = (size + part_alignment - 1) / part_alignment * part_alignment + part;
            if (part_alignment > *alignment) *alignment = part_alignment;
        }
        (*type)++;
        return (size + *alignment - 1) / *alignment * *alignment;
    }
    if (kind == '[') {
        size_t count = 0;
        while (**type >= '0' && **type <= '9') count = count * 10 + (size_t)(*(*type)++ - '0');
        size = count * size_of_type(type, alignment);
        (*type)++;
        return size;
    }
    switch (kind) {
    case 'c': case 'C': case 'B': size = 1; break;
    case 's': case 'S': size = 2; break;
    case 'i': case 'I': case 'f': size = 4; break;
    case '^':
        // What it points to does not matter.
        size_of_type(type, alignment);
        size = 8;
        break;
    case 'v': return 0;
    case 'q': case 'Q': case 'l': case 'L': case 'd': case '*': case '@': case '#': case ':': case '?': size = 8; break;
    default: [NSException raise:NSInvalidArgumentException format:@"a value of type '%c' is not supported", kind];
    }
    *alignment = size;
    return size;
}

@implementation IdunnValue
- (instancetype)initWithBytes:(const void *)value type:(const char *)text {
    if ((self = [super init])) {
        size_t alignment;
        const char *at = text;
        bytes = [NSData dataWithBytes:value length:size_of_type(&at, &alignment)];
        type = strdup(text);
    }
    return self;
}
- (void)dealloc {
    free(type);
}
- (const char *)objCType {
    return type;
}
- (void)getValue:(void *)value {
    memcpy(value, bytes.bytes, bytes.length);
}
- (BOOL)isEqual:(id)other {
    if (![other isKindOfClass:[IdunnValue class]]) return NO;
    IdunnValue *value = other;
    return !strcmp(type, value->type) && [bytes isEqual:value->bytes];
}
- (NSUInteger)hash {
    return bytes.hash;
}
@end

const char *NSGetSizeAndAlignment(const char *type, NSUInteger *size, NSUInteger *alignment) {
    size_t part_alignment, part = size_of_type(&type, &part_alignment);
    if (size) *size = part;
    if (alignment) *alignment = part_alignment;
    return type;
}

// Every number is one of these three. `type` is what it was made from.
struct number {
    enum { SIGNED, UNSIGNED, REAL } kind;
    const char *type;
    union {
        long long whole;
        unsigned long long large; // above LLONG_MAX
        double real;
    } value;
};
@interface NSNumber (Value)
- (struct number)idunnNumber;
@end

@interface IdunnNumber : NSNumber {
    @package
    struct number number;
}
@end
@implementation IdunnNumber
- (struct number)idunnNumber {
    return number;
}
@end

// There are only two booleans, and programs compare their addresses.
@interface IdunnBoolean : IdunnNumber
@end
@implementation IdunnBoolean
+ (void)load {
    idunn_never_free(self);
}
@end
CONSTANT_OBJECT(__kCFBooleanTrue, IdunnBoolean, struct number, {SIGNED, "c", {1}});
CONSTANT_OBJECT(__kCFBooleanFalse, IdunnBoolean, struct number, {SIGNED, "c", {0}});
EXPORT const void *const kCFBooleanTrue = &__kCFBooleanTrue;
EXPORT const void *const kCFBooleanFalse = &__kCFBooleanFalse;

// Newer compilers write constant numbers as objects with these layouts.
#define CONSTANT_NUMBER(name, fields, ...)                                                         \
    EXPORT @interface name : NSNumber fields                                                       \
    @end                                                                                           \
    @implementation name                                                                           \
    +(void)load { idunn_never_free(self); }                                                        \
    -(struct number)idunnNumber { return (struct number)__VA_ARGS__; }                             \
    @end
CONSTANT_NUMBER(NSConstantIntegerNumber, { const char *type; long long value; },
                {*type == 'Q' && value < 0 ? UNSIGNED : SIGNED, type, {.whole = value}})
CONSTANT_NUMBER(NSConstantFloatNumber, { float value; }, {REAL, "f", {.real = value}})
CONSTANT_NUMBER(NSConstantDoubleNumber, { double value; }, {REAL, "d", {.real = value}})

@implementation NSNumber
static NSNumber *with_whole(long long value, const char *type) {
    IdunnNumber *result = [IdunnNumber new];
    result->number = (struct number){SIGNED, type, {.whole = value}};
    return result;
}
static NSNumber *with_large(unsigned long long value, const char *type) {
    IdunnNumber *result = [IdunnNumber new];
    BOOL is_large = value > __LONG_LONG_MAX__;
    result->number = (struct number){is_large ? UNSIGNED : SIGNED, type, {.large = value}};
    return result;
}
static NSNumber *with_real(double value, const char *type) {
    IdunnNumber *result = [IdunnNumber new];
    result->number = (struct number){REAL, type, {.real = value}};
    return result;
}
+ (NSNumber *)numberWithBool:(BOOL)value {
    return (__bridge NSNumber *)(value ? kCFBooleanTrue : kCFBooleanFalse);
}
#define MAKE(name, type, function, encoding)                                                       \
    +(NSNumber *)numberWith##name : (type)value { return function(value, encoding); }
MAKE(Char, char, with_whole, "c")
MAKE(UnsignedChar, unsigned char, with_whole, "s") // as on macOS, the next larger signed type
MAKE(Short, short, with_whole, "s")
MAKE(UnsignedShort, unsigned short, with_whole, "i")
MAKE(Int, int, with_whole, "i")
MAKE(UnsignedInt, unsigned, with_whole, "q")
MAKE(Long, long, with_whole, "q")
MAKE(UnsignedLong, unsigned long, with_large, "Q")
MAKE(LongLong, long long, with_whole, "q")
MAKE(UnsignedLongLong, unsigned long long, with_large, "Q")
MAKE(Integer, NSInteger, with_whole, "q")
MAKE(UnsignedInteger, NSUInteger, with_large, "Q")
MAKE(Float, float, with_real, "f")
MAKE(Double, double, with_real, "d")
#undef MAKE
#define MAKE(name, type)                                                                           \
    -(NSNumber *)initWith##name : (type)value { return [NSNumber numberWith##name:value]; }
MAKE(Bool, BOOL)
MAKE(Char, char)
MAKE(UnsignedChar, unsigned char)
MAKE(Short, short)
MAKE(UnsignedShort, unsigned short)
MAKE(Int, int)
MAKE(UnsignedInt, unsigned)
MAKE(Long, long)
MAKE(UnsignedLong, unsigned long)
MAKE(LongLong, long long)
MAKE(UnsignedLongLong, unsigned long long)
MAKE(Integer, NSInteger)
MAKE(UnsignedInteger, NSUInteger)
MAKE(Float, float)
MAKE(Double, double)
#undef MAKE

- (struct number)idunnNumber {
    [self doesNotRecognizeSelector:_cmd];
    return (struct number){0};
}
- (const char *)objCType {
    return self.idunnNumber.type;
}
- (void)getValue:(void *)to {
#define PUT(type) *(type *)to = (type)[self longLongValue]
    switch (*self.objCType) {
    case 'B':
    case 'c':
    case 'C': PUT(char); break;
    case 's':
    case 'S': PUT(short); break;
    case 'i':
    case 'I': PUT(int); break;
    case 'f': *(float *)to = self.floatValue; break;
    case 'd': *(double *)to = self.doubleValue; break;
    default: PUT(long long); break;
    }
}

- (long long)longLongValue {
    struct number number = self.idunnNumber;
    if (number.kind != REAL) return number.value.whole;
    if (number.value.real != number.value.real) return 0;
    if (number.value.real >= 0x1p63) return __LONG_LONG_MAX__;
    return number.value.real < -0x1p63 ? -__LONG_LONG_MAX__ - 1 : (long long)number.value.real;
}
- (unsigned long long)unsignedLongLongValue {
    struct number number = self.idunnNumber;
    if (number.kind == REAL && number.value.real >= 0x1p63) {
        return number.value.real >= 0x1p64 ? ~0ull : (unsigned long long)number.value.real;
    }
    return (unsigned long long)self.longLongValue;
}
- (double)doubleValue {
    struct number number = self.idunnNumber;
    if (number.kind == REAL) return number.value.real;
    return number.kind == UNSIGNED ? (double)number.value.large : (double)number.value.whole;
}
- (float)floatValue {
    return (float)self.doubleValue;
}
- (BOOL)boolValue {
    struct number number = self.idunnNumber;
    return number.kind == REAL ? number.value.real != 0 : number.value.whole != 0;
}
- (char)charValue {
    return (char)self.longLongValue;
}
- (unsigned char)unsignedCharValue {
    return (unsigned char)self.longLongValue;
}
- (short)shortValue {
    return (short)self.longLongValue;
}
- (unsigned short)unsignedShortValue {
    return (unsigned short)self.longLongValue;
}
- (unsigned long)unsignedLongValue {
    return (unsigned long)self.unsignedLongLongValue;
}
- (int)intValue {
    return (int)self.longLongValue;
}
- (unsigned)unsignedIntValue {
    return (unsigned)self.longLongValue;
}
- (long)longValue {
    return (long)self.longLongValue;
}
- (NSInteger)integerValue {
    return (NSInteger)self.longLongValue;
}
- (NSUInteger)unsignedIntegerValue {
    return (NSUInteger)self.unsignedLongLongValue;
}

- (NSComparisonResult)compare:(NSNumber *)other {
    if (!other) [NSException raise:NSInvalidArgumentException format:@"the number is nil"];
    struct number number = self.idunnNumber, right_number = other.idunnNumber;
    if (number.kind == REAL || right_number.kind == REAL) {
        double left = self.doubleValue, right = other.doubleValue;
        if (left < right) return NSOrderedAscending;
        if (left > right) return NSOrderedDescending;
        // What is not a number equals only its like, and is between the negative numbers and the
        // others. -0.0 is before 0.0, but both equal the integer 0.
        BOOL left_is_number = left == left, right_is_number = right == right;
        BOOL is_left_negative = __builtin_signbit(left), is_right_negative = __builtin_signbit(right);
        if (left_is_number && right_is_number) {
            if (number.kind != right_number.kind || is_left_negative == is_right_negative) return NSOrderedSame;
            return is_left_negative ? NSOrderedAscending : NSOrderedDescending;
        }
        if (!left_is_number && !right_is_number) return NSOrderedSame;
        if (!left_is_number) return is_right_negative ? NSOrderedDescending : NSOrderedAscending;
        return is_left_negative ? NSOrderedAscending : NSOrderedDescending;
    }
    if (number.kind != right_number.kind) {
        return number.kind == UNSIGNED ? NSOrderedDescending : NSOrderedAscending;
    }
    if (number.value.whole == right_number.value.whole) return NSOrderedSame;
    return number.value.whole < right_number.value.whole ? NSOrderedAscending : NSOrderedDescending;
}
- (BOOL)isEqualToNumber:(NSNumber *)other {
    return other && [self compare:other] == NSOrderedSame;
}
- (BOOL)isEqual:(id)object {
    return object == self || ([object isKindOfClass:[NSNumber class]] && [self isEqualToNumber:object]);
}
// 1 and 1.0 are equal, so they need the same hash.
- (NSUInteger)hash {
    struct number number = self.idunnNumber;
    NSUInteger whole = (NSUInteger)self.unsignedLongLongValue;
    BOOL has_part = number.kind == REAL && (double)self.longLongValue != number.value.real &&
                    (double)whole != number.value.real;
    return has_part ? (NSUInteger)number.value.whole : whole;
}
- (NSString *)stringValue {
    struct number number = self.idunnNumber;
    if (number.kind == SIGNED) return [NSString stringWithFormat:@"%lld", number.value.whole];
    if (number.kind == UNSIGNED) return [NSString stringWithFormat:@"%llu", number.value.large];
    // The shortest text that gives the same number again.
    char text[40];
    int most = *number.type == 'f' ? 9 : 17;
    for (int digits = 1; digits <= most; digits++) {
        snprintf(text, sizeof text, "%.*g", digits, number.value.real);
        double read = strtod(text, NULL);
        if (read == number.value.real) break;
        if (*number.type == 'f' && (float)read == (float)number.value.real) break;
    }
    return [NSString stringWithUTF8String:text];
}
- (NSString *)description {
    return self.stringValue;
}
@end

// ---- NSDecimalNumber ----

@implementation NSDecimalNumber {
    unsigned __int128 digits;
    int exponent;
    BOOL negative, invalid;
}
- (instancetype)initWithString:(NSString *)text {
    if (!(self = [super init])) return nil;
    const char *at = text.UTF8String;
    enum { MOST_DIGITS = 38 };
    int count = 0, seen = 0;
    BOOL after_point = NO;
    if (!at) at = "";
    while (*at == ' ') at++;
    negative = *at == '-';
    if (*at == '-' || *at == '+') at++;
    for (; (*at >= '0' && *at <= '9') || (*at == '.' && !after_point); at++) {
        if (*at == '.') {
            after_point = YES;
            continue;
        }
        seen++;
        if (count == MOST_DIGITS) { // the rest is cut off
            exponent += !after_point;
            continue;
        }
        digits = digits * 10 + (unsigned)(*at - '0');
        count += digits != 0;
        exponent -= after_point;
    }
    invalid = !seen;
    if (seen && (*at == 'e' || *at == 'E')) {
        int more = 0, sign = at[1] == '-' ? -1 : 1;
        for (at += at[1] == '-' || at[1] == '+' ? 2 : 1; *at >= '0' && *at <= '9'; at++) {
            if (more < 100000) more = more * 10 + *at - '0';
        }
        exponent += sign * more;
    }
    while (digits && digits % 10 == 0) {
        digits /= 10;
        exponent++;
    }
    if (!digits) {
        exponent = 0;
        negative = NO;
    }
    // Apple's numbers have an exponent between -128 and 127.
    invalid = invalid || exponent < -128 || exponent > 127;
    return self;
}
+ (NSDecimalNumber *)decimalNumberWithString:(NSString *)text {
    return [[self alloc] initWithString:text];
}
+ (NSDecimalNumber *)zero {
    return [self decimalNumberWithString:@"0"];
}
+ (NSDecimalNumber *)one {
    return [self decimalNumberWithString:@"1"];
}
+ (NSDecimalNumber *)notANumber {
    return [self decimalNumberWithString:@""];
}
- (struct number)idunnNumber {
    double value = invalid ? __builtin_nan("") : strtod(self.stringValue.UTF8String, NULL);
    return (struct number){REAL, "d", {.real = value}};
}
- (NSString *)stringValue {
    if (invalid) return @"NaN";
    char text[200], *at = text + sizeof text;
    *--at = 0;
    for (int i = 0; i < exponent; i++) *--at = '0';
    unsigned __int128 rest = digits;
    for (int i = exponent < 0 ? exponent : 0; rest || i <= 0; i++) {
        if (i == 0 && exponent < 0) *--at = '.';
        *--at = (char)('0' + (int)(rest % 10));
        rest /= 10;
    }
    if (negative) *--at = '-';
    return [NSString stringWithUTF8String:at];
}
- (NSComparisonResult)compare:(NSNumber *)other {
    if ([other isKindOfClass:[NSDecimalNumber class]]) {
        NSDecimalNumber *decimal = (NSDecimalNumber *)other;
        BOOL same = digits == decimal->digits && exponent == decimal->exponent &&
                    negative == decimal->negative && invalid == decimal->invalid;
        if (same) return NSOrderedSame;
    }
    return [super compare:other];
}
@end

// ---- NSDate ----

// Seconds from 1970 to the start of 2001, where dates count from.
#define REFERENCE 978307200.0
struct time {
    long seconds, nanoseconds;
};
int clock_gettime(int clock, struct time *time);

@interface NSDate () {
    NSTimeInterval seconds;
}
@end

static NSTimeInterval now(void) {
    struct time time;
    clock_gettime(0, &time);
    return (double)time.seconds - REFERENCE + (double)time.nanoseconds / 1e9;
}

@implementation NSDate
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)value {
    if ((self = [super init])) seconds = value;
    return self;
}
- (instancetype)init {
    return [self initWithTimeIntervalSinceReferenceDate:now()];
}
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)value {
    return [self initWithTimeIntervalSinceReferenceDate:now() + value];
}
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)value {
    return [self initWithTimeIntervalSinceReferenceDate:value - REFERENCE];
}
- (instancetype)initWithTimeInterval:(NSTimeInterval)value sinceDate:(NSDate *)date {
    return [self initWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + value];
}
+ (instancetype)date {
    return [[self alloc] init];
}
+ (NSTimeInterval)timeIntervalSinceReferenceDate {
    return now();
}
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)value {
    return [[self alloc] initWithTimeIntervalSinceReferenceDate:now() + value];
}
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)value {
    return [[self alloc] initWithTimeIntervalSinceReferenceDate:value - REFERENCE];
}
+ (instancetype)dateWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date {
    return [[self alloc] initWithTimeInterval:seconds sinceDate:date];
}
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)value {
    return [[self alloc] initWithTimeIntervalSinceReferenceDate:value];
}
+ (NSDate *)distantFuture {
    return [self dateWithTimeIntervalSinceReferenceDate:63113904000.0];
}
+ (NSDate *)distantPast {
    return [self dateWithTimeIntervalSinceReferenceDate:-63114076800.0];
}
- (NSTimeInterval)timeIntervalSinceReferenceDate {
    return seconds;
}
- (NSTimeInterval)timeIntervalSince1970 {
    return seconds + REFERENCE;
}
- (NSTimeInterval)timeIntervalSinceNow {
    return seconds - now();
}
- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)other {
    return seconds - other.timeIntervalSinceReferenceDate;
}
- (NSComparisonResult)compare:(NSDate *)other {
    double right = other.timeIntervalSinceReferenceDate;
    return seconds < right ? NSOrderedAscending : seconds > right ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[NSDate class]] && [self compare:object] == NSOrderedSame;
}
- (BOOL)isEqualToDate:(NSDate *)other {
    return other && [self compare:other] == NSOrderedSame;
}
// Either one if they are the same, and then it is this one.
- (NSDate *)earlierDate:(NSDate *)other {
    return [self compare:other] == NSOrderedDescending ? other : self;
}
- (NSDate *)laterDate:(NSDate *)other {
    return [self compare:other] == NSOrderedAscending ? other : self;
}
- (instancetype)dateByAddingTimeInterval:(NSTimeInterval)value {
    return [[self class] dateWithTimeIntervalSinceReferenceDate:seconds + value];
}
- (NSUInteger)hash {
    return (NSUInteger)(NSInteger)seconds;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
// "2026-12-27 01:02:03 +0000", as on macOS.
- (NSString *)description {
    long long all = (long long)__builtin_floor(seconds + REFERENCE);
    long long days = all / 86400 - (all % 86400 < 0);
    int rest = (int)(all - days * 86400);
    int year, month, day;
    idunn_civil_date(days, &year, &month, &day);
    return [NSString stringWithFormat:@"%04d-%02d-%02d %02d:%02d:%02d +0000", year, month, day,
                                      rest / 3600, rest / 60 % 60, rest % 60];
}
@end

// Years are counted from March, so that the leap day comes last.
void idunn_civil_date(long long days, int *year, int *month, int *day) {
    days += 719468; // from the year 0 to 1970
    long long era = (days >= 0 ? days : days - 146096) / 146097;
    int in_era = (int)(days - era * 146097);
    int years = (in_era - in_era / 1460 + in_era / 36524 - in_era / 146096) / 365;
    int in_year = in_era - (365 * years + years / 4 - years / 100);
    int from_march = (5 * in_year + 2) / 153;
    *day = in_year - (153 * from_march + 2) / 5 + 1;
    *month = from_march < 10 ? from_march + 3 : from_march - 9;
    *year = (int)(years + era * 400) + (*month <= 2);
}
long long idunn_days(int year, int month, int day) {
    year -= month <= 2;
    long long era = (year >= 0 ? year : year - 399) / 400;
    int years = (int)(year - era * 400);
    int in_year = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1;
    return era * 146097 + years * 365 + years / 4 - years / 100 + in_year - 719468;
}

@implementation NSDateInterval
- (instancetype)init {
    return [self initWithStartDate:[NSDate date] duration:0];
}
- (instancetype)initWithStartDate:(NSDate *)start duration:(NSTimeInterval)duration {
    if (duration < 0) [NSException raise:NSInvalidArgumentException format:@"The duration must not be negative"];
    if (!(self = [super init])) return nil;
    _startDate = [start copy];
    _duration = duration;
    return self;
}
- (instancetype)initWithStartDate:(NSDate *)start endDate:(NSDate *)end {
    return [self initWithStartDate:start duration:[end timeIntervalSinceDate:start]];
}
- (NSDate *)endDate {
    return [_startDate dateByAddingTimeInterval:_duration];
}
- (BOOL)containsDate:(NSDate *)date {
    NSTimeInterval since = [date timeIntervalSinceDate:_startDate];
    return since >= 0 && since <= _duration;
}
- (NSUInteger)hash {
    return _startDate.hash;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSDateInterval class]]) return NO;
    NSDateInterval *other = object;
    return [_startDate isEqual:other.startDate] && _duration == other.duration;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

// ---- Rectangles ----

EXPORT const NSPoint NSZeroPoint;
EXPORT const NSSize NSZeroSize;
EXPORT const NSRect NSZeroRect;
EXPORT BOOL NSPointInRect(NSPoint point, NSRect rect) { return idunn_is_inside(point, rect); }
