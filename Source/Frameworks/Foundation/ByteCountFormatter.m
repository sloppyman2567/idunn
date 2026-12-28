// NSByteCountFormatter, for English. The results are those in the tests of
// swift-corelibs-foundation.
#include "Formats.h"

double floor(double value);
double fabs(double value);

enum { BYTES, KB, MB, UNITS = 9 };
static NSString *const names[UNITS] = {@"bytes", @"KB", @"MB", @"GB", @"TB", @"PB", @"EB", @"ZB", @"YB"};

@implementation NSByteCountFormatter
- (instancetype)init {
    if ((self = [super init])) _allowsNonnumericFormatting = _includesUnit = _includesCount = _adaptive = YES;
    return self;
}
- (id)copyWithZone:(void *)zone {
    NSByteCountFormatter *copy = [[self class] new];
    copy.allowedUnits = _allowedUnits;
    copy.countStyle = _countStyle;
    copy.allowsNonnumericFormatting = _allowsNonnumericFormatting;
    copy.includesUnit = _includesUnit;
    copy.includesCount = _includesCount;
    copy.includesActualByteCount = _includesActualByteCount;
    copy.adaptive = _adaptive;
    copy.zeroPadsFractionDigits = _zeroPadsFractionDigits;
    copy.formattingContext = _formattingContext;
    return copy;
}
+ (NSString *)stringFromByteCount:(long long)count countStyle:(NSByteCountFormatterCountStyle)style {
    NSByteCountFormatter *formatter = [self new];
    formatter.countStyle = style;
    return [formatter stringFromByteCount:count];
}

- (NSString *)textFor:(double)value unit:(int)unit {
    NSNumberFormatter *formatter = [NSNumberFormatter new];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    double size = fabs(value);
    if (_adaptive) {
        NSUInteger places = unit == KB ? 0 : unit == MB ? 1 : 2;
        formatter.maximumFractionDigits = places;
        if (_zeroPadsFractionDigits) formatter.minimumFractionDigits = places;
        if (value < 0 && places == 2) value = -floor(size * 100 + 0.5) / 100;
    } else if (size >= (_zeroPadsFractionDigits ? 100 : 1000)) {
        formatter.maximumFractionDigits = 0;
    } else {
        formatter.usesSignificantDigits = YES;
        formatter.maximumSignificantDigits = 3;
        formatter.minimumSignificantDigits = _zeroPadsFractionDigits ? 3 : 1;
    }
    return [formatter stringFromNumber:@(value)];
}
- (NSString *)stringFromByteCount:(long long)count {
    double step = _countStyle == NSByteCountFormatterCountStyleMemory || _countStyle == NSByteCountFormatterCountStyleBinary ? 1024 : 1000;
    double value = (double)count, divisor = 1;
    // The largest unit that is not too large, or else the smallest that is allowed.
    NSUInteger allowed = _allowedUnits ? _allowedUnits : NSByteCountFormatterUseAll;
    int unit = -1;
    double size = 1;
    for (int i = BYTES; i < UNITS; i++, size *= step) {
        NSUInteger flag = i == UNITS - 1 ? NSByteCountFormatterUseYBOrHigher : 1u << i;
        if (!(allowed & flag) || (unit >= 0 && fabs(value) < size)) continue;
        unit = i;
        divisor = size;
    }
    if (unit < 0) unit = BYTES;
    NSString *bytes = count == 1 || count == -1 ? @"byte" : @"bytes", *name = unit == BYTES ? bytes : names[unit];
    if (!_includesCount) return _includesUnit ? name : @"";
    if (!count && _allowsNonnumericFormatting && _includesUnit) return @"Zero KB";
    NSString *exact = [NSNumberFormatter localizedStringFromNumber:@(count) numberStyle:NSNumberFormatterDecimalStyle];
    NSString *text = unit == BYTES ? exact : [self textFor:value / divisor unit:unit];
    if (!_includesUnit) return text;
    if (_includesActualByteCount && unit != BYTES) return [NSString stringWithFormat:@"%@ %@ (%@ %@)", text, name, exact, bytes];
    return [NSString stringWithFormat:@"%@ %@", text, name];
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:[NSNumber class]] ? [self stringFromByteCount:[object longLongValue]] : nil;
}
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error {
    return NO; // text is not read
}
@end
