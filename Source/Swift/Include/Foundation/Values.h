#pragma once
#include <Foundation/Collections.h>
#include <Foundation/Text.h>
NS_ASSUME_NONNULL_BEGIN

OBJC_EXPORT @interface NSNull : NSObject <NSCopying, NSSecureCoding>
+ (NSNull *)null;
@end
OBJC_EXPORT @interface NSValue : NSObject <NSCopying, NSSecureCoding>
- (void)getValue:(void *)value size:(NSUInteger)size;
@property(readonly) const char *objCType NS_RETURNS_INNER_POINTER;
- (instancetype)initWithBytes:(const void *)value objCType:(const char *)type;
@end
@interface NSValue (Using)
- (void)getValue:(void *)value;
+ (NSValue *)valueWithRange:(NSRange)range;
@property(readonly) NSRange rangeValue;
+ (NSValue *)valueWithNonretainedObject:(nullable id)object;
@property(nullable, readonly) id nonretainedObjectValue;
+ (NSValue *)valueWithPointer:(nullable const void *)pointer;
@property(nullable, readonly) void *pointerValue;
@end
OBJC_EXPORT @interface NSNumber : NSValue
- (NSNumber *)initWithChar:(char)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedChar:(unsigned char)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithShort:(short)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedShort:(unsigned short)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithInt:(int)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedInt:(unsigned)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithLong:(long)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedLong:(unsigned long)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithLongLong:(long long)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedLongLong:(unsigned long long)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithFloat:(float)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithDouble:(double)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithBool:(BOOL)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithInteger:(NSInteger)value NS_SWIFT_NAME(init(value:));
- (NSNumber *)initWithUnsignedInteger:(NSUInteger)value NS_SWIFT_NAME(init(value:));
@property(readonly) char charValue NS_SWIFT_NAME(int8Value);
@property(readonly) unsigned char unsignedCharValue NS_SWIFT_NAME(uint8Value);
@property(readonly) short shortValue NS_SWIFT_NAME(int16Value);
@property(readonly) unsigned short unsignedShortValue NS_SWIFT_NAME(uint16Value);
@property(readonly) int intValue NS_SWIFT_NAME(int32Value);
@property(readonly) unsigned unsignedIntValue NS_SWIFT_NAME(uint32Value);
@property(readonly) long long longLongValue NS_SWIFT_NAME(int64Value);
@property(readonly) unsigned long long unsignedLongLongValue NS_SWIFT_NAME(uint64Value);
@property(readonly) float floatValue;
@property(readonly) double doubleValue;
@property(readonly) BOOL boolValue;
@property(readonly) NSInteger integerValue NS_SWIFT_NAME(intValue);
@property(readonly) NSUInteger unsignedIntegerValue NS_SWIFT_NAME(uintValue);
@property(readonly, copy) NSString *stringValue;
- (NSComparisonResult)compare:(NSNumber *)other;
- (BOOL)isEqualToNumber:(NSNumber *)other;
@end

#define NSDecimalMaxSize 8
typedef NS_ENUM(NSUInteger, NSRoundingMode){NSRoundPlain NS_SWIFT_NAME(plain), NSRoundDown NS_SWIFT_NAME(down), NSRoundUp NS_SWIFT_NAME(up), NSRoundBankers NS_SWIFT_NAME(bankers)};
typedef NS_ENUM(NSUInteger, NSCalculationError){NSCalculationNoError NS_SWIFT_NAME(noError), NSCalculationLossOfPrecision NS_SWIFT_NAME(lossOfPrecision), NSCalculationUnderflow NS_SWIFT_NAME(underflow), NSCalculationOverflow NS_SWIFT_NAME(overflow), NSCalculationDivideByZero NS_SWIFT_NAME(divideByZero)};
typedef struct {
    signed int _exponent : 8;
    unsigned int _length : 4, _isNegative : 1, _isCompact : 1, _reserved : 18;
    unsigned short _mantissa[NSDecimalMaxSize];
} NSDecimal;
FOUNDATION_EXPORT MISSING void NSDecimalCopy(NSDecimal *to, const NSDecimal *from);
FOUNDATION_EXPORT MISSING void NSDecimalCompact(NSDecimal *number);
FOUNDATION_EXPORT MISSING NSComparisonResult NSDecimalCompare(const NSDecimal *left, const NSDecimal *right);
FOUNDATION_EXPORT MISSING void NSDecimalRound(NSDecimal *result, const NSDecimal *number, NSInteger scale, NSRoundingMode mode);
FOUNDATION_EXPORT MISSING NSCalculationError NSDecimalAdd(NSDecimal *result, const NSDecimal *left, const NSDecimal *right, NSRoundingMode mode),
    NSDecimalSubtract(NSDecimal *result, const NSDecimal *left, const NSDecimal *right, NSRoundingMode mode),
    NSDecimalMultiply(NSDecimal *result, const NSDecimal *left, const NSDecimal *right, NSRoundingMode mode),
    NSDecimalDivide(NSDecimal *result, const NSDecimal *left, const NSDecimal *right, NSRoundingMode mode),
    NSDecimalPower(NSDecimal *result, const NSDecimal *number, NSUInteger power, NSRoundingMode mode),
    NSDecimalMultiplyByPowerOf10(NSDecimal *result, const NSDecimal *number, short power, NSRoundingMode mode);
FOUNDATION_EXPORT MISSING NSString *NSDecimalString(const NSDecimal *number, id _Nullable locale);
OBJC_EXPORT @interface NSDecimalNumber : NSNumber
- (instancetype)initWithDecimal:(NSDecimal)value;
+ (NSDecimalNumber *)decimalNumberWithDecimal:(NSDecimal)value;
@property(readonly) NSDecimal decimalValue;
@property(readonly) double doubleValue;
@end
OBJC_EXPORT MISSING @interface NSScanner : NSObject <NSCopying>
@property(readonly, copy) NSString *string;
@property NSUInteger scanLocation;
@property(nullable, copy) NSCharacterSet *charactersToBeSkipped;
@property BOOL caseSensitive;
@property(nullable, retain) id locale;
- (instancetype)initWithString:(NSString *)string;
@end
@interface NSScanner (Using)
- (BOOL)scanInt:(nullable int *)result NS_SWIFT_NAME(scanInt32(_:));
- (BOOL)scanInteger:(nullable NSInteger *)result NS_SWIFT_NAME(scanInt(_:));
- (BOOL)scanLongLong:(nullable long long *)result NS_SWIFT_NAME(scanInt64(_:));
- (BOOL)scanUnsignedLongLong:(nullable unsigned long long *)result;
- (BOOL)scanFloat:(nullable float *)result;
- (BOOL)scanDouble:(nullable double *)result;
- (BOOL)scanHexInt:(nullable unsigned *)result NS_SWIFT_NAME(scanHexInt32(_:));
- (BOOL)scanHexLongLong:(nullable unsigned long long *)result NS_SWIFT_NAME(scanHexInt64(_:));
- (BOOL)scanHexFloat:(nullable float *)result;
- (BOOL)scanHexDouble:(nullable double *)result;
- (BOOL)scanDecimal:(nullable NSDecimal *)result;
- (BOOL)scanString:(NSString *)string intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString *_Nullable *_Nullable)result;
@property(getter=isAtEnd, readonly) BOOL atEnd;
@end

OBJC_EXPORT BRIDGED_TO("Date") @interface NSDate : NSObject <NSCopying, NSSecureCoding>
@property(readonly) NSTimeInterval timeIntervalSinceReferenceDate;
- (instancetype)init;
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)seconds;
@end
@interface NSDate (Using)
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)seconds;
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)seconds;
- (instancetype)initWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date;
- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)other;
@property(readonly) NSTimeInterval timeIntervalSinceNow, timeIntervalSince1970;
- (NSComparisonResult)compare:(NSDate *)other;
- (BOOL)isEqualToDate:(NSDate *)other;
- (NSString *)descriptionWithLocale:(nullable id)locale NS_SWIFT_NAME(description(with:));
@property(class, readonly) NSTimeInterval timeIntervalSinceReferenceDate;
@property(class, readonly, copy) NSDate *distantFuture, *distantPast;
@end

typedef NS_OPTIONS(NSUInteger, NSDataReadingOptions){NSDataReadingMappedIfSafe = 1, NSDataReadingUncached = 2, NSDataReadingMappedAlways = 8};
typedef NS_OPTIONS(NSUInteger, NSDataWritingOptions){
    NSDataWritingAtomic = 1,
    NSDataWritingWithoutOverwriting = 2,
    NSDataWritingFileProtectionNone = 0x10000000,
    NSDataWritingFileProtectionComplete = 0x20000000,
    NSDataWritingFileProtectionCompleteUnlessOpen = 0x30000000,
    NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication = 0x40000000,
    NSDataWritingFileProtectionMask = 0xf0000000};
typedef NS_OPTIONS(NSUInteger, NSDataSearchOptions){NSDataSearchBackwards = 1, NSDataSearchAnchored = 2};
typedef NS_OPTIONS(NSUInteger, NSDataBase64EncodingOptions){
    NSDataBase64Encoding64CharacterLineLength = 1, NSDataBase64Encoding76CharacterLineLength = 2,
    NSDataBase64EncodingEndLineWithCarriageReturn = 16, NSDataBase64EncodingEndLineWithLineFeed = 32};
typedef NS_OPTIONS(NSUInteger, NSDataBase64DecodingOptions){NSDataBase64DecodingIgnoreUnknownCharacters = 1};
OBJC_EXPORT BRIDGED_TO("Data") @interface NSData : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(readonly) NSUInteger length;
@property(readonly) const void *bytes NS_RETURNS_INNER_POINTER;
@end
@interface NSData (Using)
- (void)getBytes:(void *)buffer length:(NSUInteger)length;
- (void)getBytes:(void *)buffer range:(NSRange)range;
- (BOOL)isEqualToData:(NSData *)other;
- (NSData *)subdataWithRange:(NSRange)range;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically;
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)options error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)options error:(NSError **)error;
- (NSRange)rangeOfData:(NSData *)data options:(NSDataSearchOptions)options range:(NSRange)range NS_SWIFT_NAME(range(of:options:in:));
- (void)enumerateByteRangesUsingBlock:(void (NS_NOESCAPE ^)(const void *bytes, NSRange range, BOOL *stop))block NS_SWIFT_NAME(enumerateBytes(_:));
- (instancetype)initWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)free;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length deallocator:(nullable void (^)(void *bytes, NSUInteger length))deallocator;
- (nullable instancetype)initWithContentsOfFile:(NSString *)path options:(NSDataReadingOptions)options error:(NSError **)error;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url options:(NSDataReadingOptions)options error:(NSError **)error;
- (nullable instancetype)initWithContentsOfFile:(NSString *)path;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithData:(NSData *)data;
- (nullable instancetype)initWithBase64EncodedString:(NSString *)text options:(NSDataBase64DecodingOptions)options NS_SWIFT_NAME(init(base64Encoded:options:));
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options;
- (nullable instancetype)initWithBase64EncodedData:(NSData *)data options:(NSDataBase64DecodingOptions)options NS_SWIFT_NAME(init(base64Encoded:options:));
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)options;
@end
OBJC_EXPORT @interface NSMutableData : NSData
@property(readonly) void *mutableBytes NS_RETURNS_INNER_POINTER;
@property NSUInteger length;
@end
@interface NSMutableData (Changing)
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length;
- (void)appendData:(NSData *)other;
- (void)increaseLengthBy:(NSUInteger)length;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes;
- (void)resetBytesInRange:(NSRange)range;
- (void)setData:(NSData *)data;
- (void)replaceBytesInRange:(NSRange)range withBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (nullable instancetype)initWithCapacity:(NSUInteger)capacity;
- (nullable instancetype)initWithLength:(NSUInteger)length;
@end

OBJC_EXPORT MISSING BRIDGED_TO("UUID") @interface NSUUID : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init;
- (nullable instancetype)initWithUUIDString:(NSString *)string;
- (instancetype)initWithUUIDBytes:(const unsigned char[_Nullable 16])bytes;
- (void)getUUIDBytes:(unsigned char[_Nonnull 16])bytes;
@property(readonly, copy) NSString *UUIDString;
@end

typedef struct {
    CGFloat m11, m12, m21, m22, tX, tY;
} NSAffineTransformStruct;
OBJC_EXPORT MISSING BRIDGED_TO("AffineTransform") @interface NSAffineTransform : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTransform:(NSAffineTransform *)transform;
- (instancetype)init;
- (void)invert;
@property NSAffineTransformStruct transformStruct;
@end

OBJC_EXPORT MISSING @interface NSUnit : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *symbol;
- (instancetype)initWithSymbol:(NSString *)symbol;
@end
OBJC_EXPORT MISSING @interface NSUnitConverter : NSObject
- (double)baseUnitValueFromValue:(double)value;
- (double)valueFromBaseUnitValue:(double)value;
@end
OBJC_EXPORT MISSING @interface NSUnitConverterLinear : NSUnitConverter <NSSecureCoding>
@property(readonly) double coefficient, constant;
- (instancetype)initWithCoefficient:(double)coefficient constant:(double)constant;
@end
OBJC_EXPORT MISSING @interface NSDimension : NSUnit <NSSecureCoding>
@property(readonly, copy) NSUnitConverter *converter;
- (instancetype)initWithSymbol:(NSString *)symbol converter:(NSUnitConverter *)converter;
+ (instancetype)baseUnit;
@end
OBJC_EXPORT MISSING BRIDGED_TO("Measurement") @interface NSMeasurement<UnitType : NSUnit *> : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) UnitType unit;
@property(readonly) double doubleValue;
- (instancetype)initWithDoubleValue:(double)value unit:(UnitType)unit;
@end
NS_ASSUME_NONNULL_END
