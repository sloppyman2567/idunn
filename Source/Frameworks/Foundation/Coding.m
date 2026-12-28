// How Foundation's own objects go into archives. The keys are those in archives that a Mac
// wrote, and in swift-corelibs-foundation.
#include "Archive.h"

@implementation NSObject (NSCoderMethods)
- (Class)classForCoder {
    return [self class];
}
- (Class)classForArchiver {
    return self.classForCoder;
}
- (Class)classForKeyedArchiver {
    return self.classForCoder;
}
- (id)replacementObjectForCoder:(NSCoder *)coder {
    return self;
}
- (id)replacementObjectForArchiver:(NSCoder *)coder {
    return [self replacementObjectForCoder:coder];
}
- (id)replacementObjectForKeyedArchiver:(NSKeyedArchiver *)archiver {
    return [self replacementObjectForCoder:archiver];
}
- (id)awakeAfterUsingCoder:(NSCoder *)coder {
    return self;
}
+ (NSArray *)classFallbacksForKeyedArchiver {
    return @[];
}
+ (Class)classForKeyedUnarchiver {
    return self;
}
@end

#define SECURE                                                                                                         \
    +(BOOL)supportsSecureCoding {                                                                                      \
        return YES;                                                                                                    \
    }
// The classes behind a family are private, so an archive names the public one.
#define FAMILY(name, Changeable)                                                                                       \
    -(Class)classForCoder {                                                                                            \
        return [self isKindOfClass:[Changeable class]] ? [Changeable class] : [name class];                            \
    }                                                                                                                  \
    SECURE

static id corrupt(NSCoder *coder, Class class) {
    [coder idunnFail:NSCoderReadCorruptError exception:NSInvalidUnarchiveOperationException format:@"the values for %@ are wrong", class];
    return nil;
}
// A value in the object, if it has this class.
static id value_of(NSCoder *coder, NSString *key, Class class) {
    id value = [coder idunnValueForKey:key];
    return [value isKindOfClass:class] ? value : nil;
}
static id text_of(NSCoder *coder, NSString *key) { return [coder decodeObjectOfClass:[NSString class] forKey:key]; }

// ---- Values ----

@implementation NSString (Coding)
FAMILY(NSString, NSMutableString)
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder idunnSetValue:[NSString stringWithString:self] forKey:@"NS.string"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *text = value_of(coder, @"NS.string", [NSString class]);
    NSData *bytes = text ? nil : value_of(coder, @"NS.bytes", [NSData class]);
    if (bytes) text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    return text ? [self initWithString:text] : corrupt(coder, [NSString class]);
}
@end

@implementation NSData (Coding)
FAMILY(NSData, NSMutableData)
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder idunnSetValue:[NSData dataWithData:self] forKey:@"NS.data"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSData *data = value_of(coder, @"NS.data", [NSData class]);
    if (!data) data = value_of(coder, @"NS.bytes", [NSData class]);
    return data ? [self initWithData:data] : corrupt(coder, [NSData class]);
}
@end

@implementation NSDate (Coding)
SECURE
- (Class)classForCoder {
    return [NSDate class];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeDouble:self.timeIntervalSinceReferenceDate forKey:@"NS.time"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithTimeIntervalSinceReferenceDate:[coder decodeDoubleForKey:@"NS.time"]];
}
@end

// Numbers are values of the property list, except for decimal ones. How a Mac archives
// those is not known here, so that fails.
@implementation NSValue (Coding)
SECURE
enum { RANGE = 4 }; // "NS.special"
- (Class)classForCoder {
    BOOL is_decimal = [self isKindOfClass:[NSDecimalNumber class]];
    return is_decimal ? [NSDecimalNumber class] : [self isKindOfClass:[NSNumber class]] ? [NSNumber class] : [NSValue class];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if ([self isKindOfClass:[NSNumber class]] || strcmp(self.objCType, @encode(NSRange))) {
        [NSException raise:NSInvalidArchiveOperationException format:@"%@ with the type %s cannot be archived", self.classForCoder, self.objCType];
    }
    NSRange range = self.rangeValue;
    [coder encodeInteger:RANGE forKey:@"NS.special"];
    [coder encodeObject:@(range.location) forKey:@"NS.rangeval.location"];
    [coder encodeObject:@(range.length) forKey:@"NS.rangeval.length"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ([coder decodeIntegerForKey:@"NS.special"] != RANGE) return corrupt(coder, [NSValue class]);
    NSNumber *location = [coder decodeObjectOfClass:[NSNumber class] forKey:@"NS.rangeval.location"];
    NSNumber *length = [coder decodeObjectOfClass:[NSNumber class] forKey:@"NS.rangeval.length"];
    return (id)[NSValue valueWithRange:NSMakeRange(location.unsignedIntegerValue, length.unsignedIntegerValue)];
}
@end

@implementation NSNull (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return (id)[NSNull null];
}
@end

@implementation NSUUID (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    unsigned char bytes[16];
    [self getUUIDBytes:bytes];
    [coder encodeBytes:bytes length:sizeof bytes forKey:@"NS.uuidbytes"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSUInteger length;
    const unsigned char *bytes = [coder decodeBytesForKey:@"NS.uuidbytes" returnedLength:&length];
    return length == 16 ? [self initWithUUIDBytes:bytes] : corrupt(coder, [NSUUID class]);
}
@end

@implementation NSURL (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.baseURL forKey:@"NS.base"];
    [coder encodeObject:self.relativeString forKey:@"NS.relative"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSURL *base = [coder decodeObjectOfClass:[NSURL class] forKey:@"NS.base"];
    NSString *text = text_of(coder, @"NS.relative");
    return text ? [self initWithString:text relativeToURL:base] : corrupt(coder, [NSURL class]);
}
@end

@implementation NSError (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.domain forKey:@"NSDomain"];
    [coder encodeInteger:self.code forKey:@"NSCode"];
    [coder encodeObject:self.userInfo.count ? self.userInfo : nil forKey:@"NSUserInfo"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *domain = text_of(coder, @"NSDomain");
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSSet class], [NSURL class], [NSError class], nil];
    NSDictionary *info = [coder decodeObjectOfClasses:classes forKey:@"NSUserInfo"];
    BOOL is_right = domain && (!info || [info isKindOfClass:[NSDictionary class]]);
    return is_right ? [self initWithDomain:domain code:[coder decodeIntegerForKey:@"NSCode"] userInfo:info] : corrupt(coder, [NSError class]);
}
@end

@implementation NSNotification (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.name forKey:@"NS.name"];
    [coder encodeObject:self.object forKey:@"NS.object"];
    [coder encodeObject:self.userInfo forKey:@"NS.userinfo"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *name = text_of(coder, @"NS.name");
    id object = [coder decodeObjectForKey:@"NS.object"];
    NSDictionary *info = [coder decodeObjectOfClass:[NSDictionary class] forKey:@"NS.userinfo"];
    return name ? [self initWithName:name object:object userInfo:info] : corrupt(coder, [NSNotification class]);
}
@end

// ---- Collections ----

@implementation NSArray (Coding)
FAMILY(NSArray, NSMutableArray)
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder idunnEncodeObjects:self forKey:@"NS.objects"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSArray *objects = [coder idunnDecodeObjectsForKey:@"NS.objects"];
    return objects ? [self initWithArray:objects] : nil;
}
@end

@implementation NSDictionary (Coding)
FAMILY(NSDictionary, NSMutableDictionary)
- (void)encodeWithCoder:(NSCoder *)coder {
    NSArray *keys = self.allKeys;
    NSMutableArray *objects = [NSMutableArray array];
    for (id key in keys) [objects addObject:[self objectForKey:key]];
    [coder idunnEncodeObjects:keys forKey:@"NS.keys"];
    [coder idunnEncodeObjects:objects forKey:@"NS.objects"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSArray *keys = [coder idunnDecodeObjectsForKey:@"NS.keys"], *objects = [coder idunnDecodeObjectsForKey:@"NS.objects"];
    if (!keys || !objects) return nil;
    return keys.count == objects.count ? [self initWithObjects:objects forKeys:keys] : corrupt(coder, [NSDictionary class]);
}
@end

@implementation NSSet (Coding)
SECURE
enum { MOST_TIMES = 1 << 24 }; // each takes a step
- (Class)classForCoder {
    BOOL has_counts = [self isKindOfClass:[NSCountedSet class]];
    return has_counts ? [NSCountedSet class] : [self isKindOfClass:[NSMutableSet class]] ? [NSMutableSet class] : [NSSet class];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (![self isKindOfClass:[NSCountedSet class]]) {
        [coder idunnEncodeObjects:self.allObjects forKey:@"NS.objects"];
        return;
    }
    NSUInteger index = 0;
    [coder encodeInteger:(NSInteger)self.count forKey:@"NS.count"];
    for (id object in self) {
        [coder encodeObject:object forKey:[NSString stringWithFormat:@"NS.object%lu", index]];
        [coder encodeInteger:(NSInteger)[(NSCountedSet *)self countForObject:object] forKey:[NSString stringWithFormat:@"NS.count%lu", index++]];
    }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (![self isKindOfClass:[NSCountedSet class]]) {
        NSArray *objects = [coder idunnDecodeObjectsForKey:@"NS.objects"];
        return objects ? [self initWithArray:objects] : nil;
    }
    if (!(self = [self init])) return nil;
    NSInteger count = [coder decodeIntegerForKey:@"NS.count"];
    for (NSInteger i = 0; i < count; i++) {
        id object = [coder decodeObjectForKey:[NSString stringWithFormat:@"NS.object%ld", i]];
        NSInteger times = [coder decodeIntegerForKey:[NSString stringWithFormat:@"NS.count%ld", i]];
        if (!object || times < 1 || times > MOST_TIMES) return corrupt(coder, [NSCountedSet class]);
        while (times--) [(NSCountedSet *)self addObject:object];
    }
    return self;
}
@end

@implementation NSOrderedSet (Coding)
FAMILY(NSOrderedSet, NSMutableOrderedSet)
- (void)encodeWithCoder:(NSCoder *)coder {
    NSUInteger index = 0;
    for (id object in self) [coder encodeObject:object forKey:[NSString stringWithFormat:@"NS.object.%lu", index++]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSMutableArray *objects = [NSMutableArray array];
    for (NSString *key; [coder containsValueForKey:key = [NSString stringWithFormat:@"NS.object.%lu", objects.count]];) {
        id object = [coder decodeObjectForKey:key];
        if (!object) return corrupt(coder, [NSOrderedSet class]);
        [objects addObject:object];
    }
    return [self initWithArray:objects];
}
@end

// Several numbers in a row, seven bits in each byte and the lowest first. The eighth bit
// says that more follow.
static void pack(NSMutableData *data, NSUInteger value) {
    do {
        unsigned char byte = (unsigned char)((value & 127) | (value > 127 ? 128 : 0));
        [data appendBytes:&byte length:1];
        value >>= 7;
    } while (value);
}
// Returns the numbers, or NULL if there are not `count`.
static NSUInteger *unpack(NSData *data, NSUInteger count) {
    const unsigned char *bytes = data.bytes;
    if (!count || count > data.length) return NULL;
    NSUInteger *values = idunn_allocate(count * sizeof *values), found = 0, value = 0, at = 0;
    for (int shift = 0; at < data.length && found < count && shift < 64; at++) {
        value |= (NSUInteger)(bytes[at] & 127) << shift;
        shift += 7;
        if (bytes[at] & 128) continue;
        values[found++] = value;
        value = 0;
        shift = 0;
    }
    if (found == count && at == data.length) return values;
    free(values);
    return NULL;
}

@implementation NSIndexSet (Coding)
FAMILY(NSIndexSet, NSMutableIndexSet)
- (void)encodeWithCoder:(NSCoder *)coder {
    __block NSInteger count = 0;
    __block NSRange only = {0, 0};
    NSMutableData *data = [NSMutableData data];
    [self enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        count++;
        only = range;
        pack(data, range.location);
        pack(data, range.length);
    }];
    [coder encodeInteger:count forKey:@"NSRangeCount"];
    if (count == 1) {
        [coder encodeInteger:(NSInteger)only.location forKey:@"NSLocation"];
        [coder encodeInteger:(NSInteger)only.length forKey:@"NSLength"];
    } else if (count) {
        [coder encodeObject:data forKey:@"NSRangeData"];
    }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSInteger count = [coder decodeIntegerForKey:@"NSRangeCount"];
    NSMutableIndexSet *result = [NSMutableIndexSet indexSet];
    NSUInteger one[2] = {0, 0}, *numbers = one;
    if (count == 1) {
        one[0] = (NSUInteger)[coder decodeIntegerForKey:@"NSLocation"];
        one[1] = (NSUInteger)[coder decodeIntegerForKey:@"NSLength"];
    } else if (count) {
        NSData *data = [coder decodeObjectOfClass:[NSData class] forKey:@"NSRangeData"];
        numbers = count > 0 && count < __LONG_MAX__ / 2 ? unpack(data, 2 * (NSUInteger)count) : NULL;
    }
    BOOL is_right = numbers != NULL;
    for (NSInteger i = 0; is_right && i < count; i++) {
        NSRange range = {numbers[2 * i], numbers[2 * i + 1]};
        is_right = range.location < NSNotFound && range.length <= NSNotFound - range.location;
        if (is_right) [result addIndexesInRange:range];
    }
    if (numbers != one) free(numbers);
    return is_right ? [self initWithIndexSet:result] : corrupt(coder, [NSIndexSet class]);
}
@end

@implementation NSIndexPath (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:(NSInteger)self.length forKey:@"NSIndexPathLength"];
    if (self.length == 1) {
        [coder encodeInteger:(NSInteger)[self indexAtPosition:0] forKey:@"NSIndexPathValue"];
    } else if (self.length) {
        NSMutableData *data = [NSMutableData data];
        for (NSUInteger i = 0; i < self.length; i++) pack(data, [self indexAtPosition:i]);
        [coder encodeObject:data forKey:@"NSIndexPathData"];
    }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSInteger length = [coder decodeIntegerForKey:@"NSIndexPathLength"];
    if (!length) return [self initWithIndexes:NULL length:0];
    if (length == 1) return [self initWithIndex:(NSUInteger)[coder decodeIntegerForKey:@"NSIndexPathValue"]];
    NSData *data = [coder decodeObjectOfClass:[NSData class] forKey:@"NSIndexPathData"];
    NSUInteger *indexes = length > 0 ? unpack(data, (NSUInteger)length) : NULL;
    if (!indexes) return corrupt(coder, [NSIndexPath class]);
    self = [self initWithIndexes:indexes length:(NSUInteger)length];
    free(indexes);
    return self;
}
@end

// ---- Dates and languages ----

@implementation NSLocale (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.localeIdentifier forKey:@"NS.identifier"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *identifier = text_of(coder, @"NS.identifier");
    return identifier ? [self initWithLocaleIdentifier:identifier] : corrupt(coder, [NSLocale class]);
}
@end

@implementation NSTimeZone (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.name forKey:@"NS.name"];
    [coder encodeObject:self.data forKey:@"NS.data"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *name = text_of(coder, @"NS.name");
    return name ? [self initWithName:name] : corrupt(coder, [NSTimeZone class]);
}
@end

@implementation NSCalendar (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.calendarIdentifier forKey:@"NS.identifier"];
    [coder encodeObject:self.timeZone forKey:@"NS.timezone"];
    [coder encodeObject:self.locale forKey:@"NS.locale"];
    [coder encodeInteger:(NSInteger)self.firstWeekday forKey:@"NS.firstwkdy"];
    [coder encodeInteger:(NSInteger)self.minimumDaysInFirstWeek forKey:@"NS.mindays"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *identifier = text_of(coder, @"NS.identifier");
    if (!identifier || !(self = [self initWithCalendarIdentifier:identifier])) return corrupt(coder, [NSCalendar class]);
    self.timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timezone"];
    self.locale = [coder decodeObjectOfClass:[NSLocale class] forKey:@"NS.locale"];
    self.firstWeekday = (NSUInteger)[coder decodeIntegerForKey:@"NS.firstwkdy"];
    self.minimumDaysInFirstWeek = (NSUInteger)[coder decodeIntegerForKey:@"NS.mindays"];
    return self;
}
@end

@implementation NSDateComponents (Coding)
SECURE
static const struct {
    NSCalendarUnit unit;
    __unsafe_unretained NSString *key;
} date_parts[] = {{NSCalendarUnitEra, @"NS.era"},
                  {NSCalendarUnitYear, @"NS.year"},
                  {NSCalendarUnitQuarter, @"NS.quarter"},
                  {NSCalendarUnitMonth, @"NS.month"},
                  {NSCalendarUnitDay, @"NS.day"},
                  {NSCalendarUnitHour, @"NS.hour"},
                  {NSCalendarUnitMinute, @"NS.minute"},
                  {NSCalendarUnitSecond, @"NS.second"},
                  {NSCalendarUnitNanosecond, @"NS.nanosec"},
                  {NSCalendarUnitWeekOfYear, @"NS.weekOfYear"},
                  {NSCalendarUnitWeekOfMonth, @"NS.weekOfMonth"},
                  {NSCalendarUnitYearForWeekOfYear, @"NS.yearForWOY"},
                  {NSCalendarUnitWeekday, @"NS.weekday"},
                  {NSCalendarUnitWeekdayOrdinal, @"NS.weekdayOrdinal"}};
enum { DATE_PARTS = sizeof date_parts / sizeof *date_parts };
- (void)encodeWithCoder:(NSCoder *)coder {
    for (int i = 0; i < DATE_PARTS; i++) [coder encodeInteger:[self valueForComponent:date_parts[i].unit] forKey:date_parts[i].key];
    [coder encodeBool:self.leapMonth forKey:@"NS.isLeapMonth"];
    [coder encodeObject:self.calendar forKey:@"NS.calendar"];
    [coder encodeObject:self.timeZone forKey:@"NS.timezone"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self init])) return nil;
    for (int i = 0; i < DATE_PARTS; i++) {
        if ([coder containsValueForKey:date_parts[i].key]) [self setValue:[coder decodeIntegerForKey:date_parts[i].key] forComponent:date_parts[i].unit];
    }
    self.leapMonth = [coder decodeBoolForKey:@"NS.isLeapMonth"];
    self.calendar = [coder decodeObjectOfClass:[NSCalendar class] forKey:@"NS.calendar"];
    self.timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timezone"];
    return self;
}
@end

@implementation NSISO8601DateFormatter (Coding)
SECURE
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:(NSInteger)self.formatOptions forKey:@"NS.formatOptions"];
    [coder encodeObject:self.timeZone forKey:@"NS.timeZone"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self init])) return nil;
    self.formatOptions = (NSISO8601DateFormatOptions)[coder decodeIntegerForKey:@"NS.formatOptions"];
    self.timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timeZone"];
    return self;
}
@end

@implementation NSByteCountFormatter (Coding)
SECURE
// Only what is not the default is in the archive.
- (void)encodeWithCoder:(NSCoder *)coder {
    if (self.allowedUnits) [coder encodeInt:(int)self.allowedUnits forKey:@"NSUnits"];
    if (self.countStyle) [coder encodeInt:(int)self.countStyle forKey:@"NSKBSize"];
    if (self.formattingContext) [coder encodeInt:(int)self.formattingContext forKey:@"NSFormattingContext"];
    if (self.zeroPadsFractionDigits) [coder encodeBool:YES forKey:@"NSZeroPad"];
    if (self.includesActualByteCount) [coder encodeBool:YES forKey:@"NSActual"];
    if (!self.allowsNonnumericFormatting) [coder encodeBool:YES forKey:@"NSNoNonnumeric"];
    if (!self.includesUnit) [coder encodeBool:YES forKey:@"NSNoUnit"];
    if (!self.includesCount) [coder encodeBool:YES forKey:@"NSNoCount"];
    if (!self.adaptive) [coder encodeBool:YES forKey:@"NSNoAdaptive"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self init])) return nil;
    self.allowedUnits = (NSByteCountFormatterUnits)[coder decodeIntForKey:@"NSUnits"];
    self.countStyle = (NSByteCountFormatterCountStyle)[coder decodeIntForKey:@"NSKBSize"];
    self.formattingContext = [coder decodeIntForKey:@"NSFormattingContext"];
    self.zeroPadsFractionDigits = [coder decodeBoolForKey:@"NSZeroPad"];
    self.includesActualByteCount = [coder decodeBoolForKey:@"NSActual"];
    self.allowsNonnumericFormatting = ![coder decodeBoolForKey:@"NSNoNonnumeric"];
    self.includesUnit = ![coder decodeBoolForKey:@"NSNoUnit"];
    self.includesCount = ![coder decodeBoolForKey:@"NSNoCount"];
    self.adaptive = ![coder decodeBoolForKey:@"NSNoAdaptive"];
    return self;
}
@end

// ---- Text with attributes ----

@implementation NSAttributedString (Coding)
SECURE
// One dictionary for all of the text, or a list of them, and for each part of the text its
// length and the place in that list.
- (void)encodeWithCoder:(NSCoder *)coder {
    NSUInteger length = self.length;
    [coder encodeObject:self.string forKey:@"NSString"];
    if (!length) return;
    NSMutableArray *list = [NSMutableArray array];
    NSMutableData *parts = [NSMutableData data];
    NSRange range;
    for (NSUInteger at = 0; at < length; at = NSMaxRange(range)) {
        NSDictionary *attributes = [self attributesAtIndex:at longestEffectiveRange:&range inRange:NSMakeRange(0, length)];
        NSUInteger place = [list indexOfObject:attributes];
        if (place == NSNotFound) {
            place = list.count;
            [list addObject:attributes];
        }
        pack(parts, range.length);
        pack(parts, place);
    }
    BOOL is_one = range.length == length;
    [coder encodeObject:is_one ? list[0] : list forKey:@"NSAttributes"];
    if (!is_one) [coder encodeObject:parts forKey:@"NSAttributeInfo"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *text = text_of(coder, @"NSString");
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text ? text : @""];
    if (!result.length) return [self initWithAttributedString:result];
    NSMutableSet *classes = [NSMutableSet setWithObjects:[NSArray class], [NSDictionary class], [NSURL class], nil];
    if (coder.allowedClasses) [classes unionSet:coder.allowedClasses];
    id attributes = [coder decodeObjectOfClasses:classes forKey:@"NSAttributes"];
    NSData *parts = [coder decodeObjectOfClass:[NSData class] forKey:@"NSAttributeInfo"];
    if (!parts) {
        if (![attributes isKindOfClass:[NSDictionary class]]) return corrupt(coder, [NSAttributedString class]);
        return [self initWithString:text attributes:attributes];
    }
    // Every number ends with a byte below 128.
    NSUInteger count = 0, at = 0;
    for (NSUInteger i = 0; i < parts.length; i++) count += ((const unsigned char *)parts.bytes)[i] < 128;
    NSUInteger *numbers = unpack(parts, count);
    BOOL is_right = numbers && count % 2 == 0 && [attributes isKindOfClass:[NSArray class]];
    for (NSUInteger i = 0; is_right && i < count; i += 2) {
        is_right = numbers[i] <= result.length - at && numbers[i + 1] < [attributes count] &&
                   [attributes[numbers[i + 1]] isKindOfClass:[NSDictionary class]];
        if (!is_right) break;
        [result setAttributes:attributes[numbers[i + 1]] range:NSMakeRange(at, numbers[i])];
        at += numbers[i];
    }
    free(numbers);
    return is_right && at == result.length ? [self initWithAttributedString:result] : corrupt(coder, [NSAttributedString class]);
}
@end
