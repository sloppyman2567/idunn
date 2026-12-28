#pragma once
#include <Foundation/Base.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSUInteger NSStringEncoding;
enum : NSStringEncoding {
    NSASCIIStringEncoding = 1,
    NSNEXTSTEPStringEncoding = 2,
    NSJapaneseEUCStringEncoding = 3,
    NSUTF8StringEncoding = 4,
    NSISOLatin1StringEncoding = 5,
    NSSymbolStringEncoding = 6,
    NSNonLossyASCIIStringEncoding = 7,
    NSShiftJISStringEncoding = 8,
    NSISOLatin2StringEncoding = 9,
    NSUnicodeStringEncoding = 10,
    NSWindowsCP1251StringEncoding = 11,
    NSWindowsCP1252StringEncoding = 12,
    NSWindowsCP1253StringEncoding = 13,
    NSWindowsCP1254StringEncoding = 14,
    NSWindowsCP1250StringEncoding = 15,
    NSISO2022JPStringEncoding = 21,
    NSMacOSRomanStringEncoding = 30,
    NSUTF16StringEncoding = NSUnicodeStringEncoding,
    NSUTF16BigEndianStringEncoding = 0x90000100,
    NSUTF16LittleEndianStringEncoding = 0x94000100,
    NSUTF32StringEncoding = 0x8c000100,
    NSUTF32BigEndianStringEncoding = 0x98000100,
    NSUTF32LittleEndianStringEncoding = 0x9c000100
};
typedef NS_OPTIONS(NSUInteger, NSStringCompareOptions){
    NSCaseInsensitiveSearch NS_SWIFT_NAME(caseInsensitive) = 1,
    NSLiteralSearch NS_SWIFT_NAME(literal) = 2,
    NSBackwardsSearch NS_SWIFT_NAME(backwards) = 4,
    NSAnchoredSearch NS_SWIFT_NAME(anchored) = 8,
    NSNumericSearch NS_SWIFT_NAME(numeric) = 64,
    NSDiacriticInsensitiveSearch NS_SWIFT_NAME(diacriticInsensitive) = 128,
    NSWidthInsensitiveSearch NS_SWIFT_NAME(widthInsensitive) = 256,
    NSForcedOrderingSearch NS_SWIFT_NAME(forcedOrdering) = 512,
    NSRegularExpressionSearch NS_SWIFT_NAME(regularExpression) = 1024};
typedef NS_OPTIONS(NSUInteger, NSStringEncodingConversionOptions){NSStringEncodingConversionAllowLossy = 1,
                                                                  NSStringEncodingConversionExternalRepresentation = 2};
typedef NS_OPTIONS(NSUInteger, NSStringEnumerationOptions){
    NSStringEnumerationByLines NS_SWIFT_NAME(byLines) = 0,
    NSStringEnumerationByParagraphs = 1,
    NSStringEnumerationByComposedCharacterSequences = 2,
    NSStringEnumerationByWords = 3,
    NSStringEnumerationBySentences = 4,
    NSStringEnumerationReverse = 1UL << 8,
    NSStringEnumerationSubstringNotRequired = 1UL << 9,
    NSStringEnumerationLocalized = 1UL << 10};
typedef NSString *NSStringTransform NS_TYPED_ENUM;
typedef NSString *NSLinguisticTagScheme NS_EXTENSIBLE_STRING_ENUM;
typedef NSString *NSLinguisticTag NS_EXTENSIBLE_STRING_ENUM;
typedef NS_OPTIONS(NSUInteger, NSLinguisticTaggerOptions){NSLinguisticTaggerOmitWords = 1, NSLinguisticTaggerOmitPunctuation = 2,
                                                          NSLinguisticTaggerOmitWhitespace = 4, NSLinguisticTaggerOmitOther = 8,
                                                          NSLinguisticTaggerJoinNames = 16};
OBJC_EXPORT MISSING @interface NSLinguisticTagger : NSObject
@end
OBJC_EXPORT MISSING @interface NSOrthography : NSObject <NSCopying, NSCoding, NSSecureCoding>
@end

OBJC_EXPORT BRIDGED_TO("Swift.String") @interface NSString : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(readonly) NSUInteger length;
- (unichar)characterAtIndex:(NSUInteger)index;
- (instancetype)init;
@end
@interface NSString (Creating)
- (instancetype)initWithCharactersNoCopy:(unichar *)characters length:(NSUInteger)length freeWhenDone:(BOOL)free;
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (nullable instancetype)initWithUTF8String:(const char *)text;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithFormat:(NSString *)format, ...;
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)arguments;
- (instancetype)initWithFormat:(NSString *)format locale:(nullable id)locale, ...;
- (instancetype)initWithFormat:(NSString *)format locale:(nullable id)locale arguments:(va_list)arguments;
- (nullable instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding;
- (nullable instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)size encoding:(NSStringEncoding)encoding;
- (nullable instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)size encoding:(NSStringEncoding)encoding freeWhenDone:(BOOL)free;
- (nullable instancetype)initWithCString:(const char *)text encoding:(NSStringEncoding)encoding;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (nullable instancetype)initWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url usedEncoding:(nullable NSStringEncoding *)encoding error:(NSError **)error;
- (nullable instancetype)initWithContentsOfFile:(NSString *)path usedEncoding:(nullable NSStringEncoding *)encoding error:(NSError **)error;
+ (nullable instancetype)stringWithUTF8String:(const char *)text;
+ (instancetype)localizedStringWithFormat:(NSString *)format, ...;
@end
@interface NSString (Using)
- (void)getCharacters:(unichar *)buffer range:(NSRange)range;
@property(nullable, readonly) const char *UTF8String NS_RETURNS_INNER_POINTER;
@property(readonly) const char *fileSystemRepresentation NS_RETURNS_INNER_POINTER;
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)size;
- (nullable NSData *)dataUsingEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(data(using:));
- (nullable NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy NS_SWIFT_NAME(data(using:allowLossyConversion:));
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(canBeConverted(to:));
- (nullable const char *)cStringUsingEncoding:(NSStringEncoding)encoding NS_RETURNS_INNER_POINTER NS_SWIFT_NAME(cString(using:));
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)size encoding:(NSStringEncoding)encoding;
- (BOOL)getBytes:(nullable void *)buffer maxLength:(NSUInteger)size usedLength:(nullable NSUInteger *)used encoding:(NSStringEncoding)encoding options:(NSStringEncodingConversionOptions)options range:(NSRange)range remainingRange:(nullable NSRangePointer)rest;
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(maximumLengthOfBytes(using:));
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(lengthOfBytes(using:));
@property(class, readonly) const NSStringEncoding *availableStringEncodings;
@property(class, readonly) NSStringEncoding defaultCStringEncoding;
@property(readonly) NSStringEncoding fastestEncoding, smallestEncoding;
+ (NSString *)localizedNameOfStringEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(localizedName(of:));
- (BOOL)isEqualToString:(NSString *)other;
- (NSComparisonResult)compare:(NSString *)other;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range locale:(nullable id)locale;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)other;
- (NSComparisonResult)localizedCompare:(NSString *)other;
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)other;
- (NSComparisonResult)localizedStandardCompare:(NSString *)other;
- (NSString *)commonPrefixWithString:(NSString *)other options:(NSStringCompareOptions)options;
- (BOOL)hasPrefix:(NSString *)prefix;
- (BOOL)hasSuffix:(NSString *)suffix;
- (BOOL)containsString:(NSString *)part;
- (BOOL)localizedCaseInsensitiveContainsString:(NSString *)part;
- (BOOL)localizedStandardContainsString:(NSString *)part;
- (NSRange)localizedStandardRangeOfString:(NSString *)part;
- (NSRange)rangeOfString:(NSString *)part;
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options;
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options range:(NSRange)range locale:(nullable NSLocale *)locale;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index;
- (NSRange)rangeOfComposedCharacterSequencesForRange:(NSRange)range;
- (void)getLineStart:(nullable NSUInteger *)start end:(nullable NSUInteger *)end contentsEnd:(nullable NSUInteger *)contents forRange:(NSRange)range;
- (void)getParagraphStart:(nullable NSUInteger *)start end:(nullable NSUInteger *)end contentsEnd:(nullable NSUInteger *)contents forRange:(NSRange)range;
- (NSRange)lineRangeForRange:(NSRange)range;
- (NSRange)paragraphRangeForRange:(NSRange)range;
- (void)enumerateSubstringsInRange:(NSRange)range options:(NSStringEnumerationOptions)options usingBlock:(void (^)(NSString *_Nullable substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop))block;
- (void)enumerateLinesUsingBlock:(void (^)(NSString *line, BOOL *stop))block;
- (void)enumerateLinguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options orthography:(nullable NSOrthography *)orthography usingBlock:(void (NS_NOESCAPE ^)(NSLinguisticTag _Nullable tag, NSRange tokenRange, NSRange sentenceRange, BOOL *stop))block;
- (NSArray<NSLinguisticTag> *)linguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options orthography:(nullable NSOrthography *)orthography tokenRanges:(NSArray *_Nullable *_Nullable)ranges;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSString *)substringToIndex:(NSUInteger)index;
- (NSString *)substringWithRange:(NSRange)range;
- (NSArray<NSString *> *)componentsSeparatedByString:(NSString *)separator;
- (NSArray<NSString *> *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)set NS_SWIFT_NAME(components(separatedBy:));
- (NSString *)stringByAppendingString:(NSString *)other;
- (NSString *)stringByAppendingFormat:(NSString *)format, ...;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old withString:(NSString *)replacement;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old withString:(NSString *)replacement options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSString *)stringByReplacingCharactersInRange:(NSRange)range withString:(NSString *)replacement;
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set;
- (NSString *)stringByPaddingToLength:(NSUInteger)length withString:(NSString *)padding startingAtIndex:(NSUInteger)index NS_SWIFT_NAME(padding(toLength:withPad:startingAt:));
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)options locale:(nullable NSLocale *)locale;
- (nullable NSString *)stringByApplyingTransform:(NSStringTransform)transform reverse:(BOOL)reverse;
- (nullable NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)characters;
@property(nullable, readonly, copy) NSString *stringByRemovingPercentEncoding;
- (nullable NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(addingPercentEscapes(using:));
- (nullable NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)encoding NS_SWIFT_NAME(replacingPercentEscapes(using:));
@property(readonly, copy) NSString *decomposedStringWithCanonicalMapping, *precomposedStringWithCanonicalMapping;
@property(readonly, copy) NSString *decomposedStringWithCompatibilityMapping, *precomposedStringWithCompatibilityMapping;
@property(readonly, copy) NSString *lowercaseString, *uppercaseString, *capitalizedString;
@property(readonly, copy) NSString *localizedLowercaseString, *localizedUppercaseString, *localizedCapitalizedString;
- (NSString *)lowercaseStringWithLocale:(nullable NSLocale *)locale NS_SWIFT_NAME(lowercased(with:));
- (NSString *)uppercaseStringWithLocale:(nullable NSLocale *)locale NS_SWIFT_NAME(uppercased(with:));
- (NSString *)capitalizedStringWithLocale:(nullable NSLocale *)locale NS_SWIFT_NAME(capitalized(with:));
@property(readonly) int intValue;
@property(readonly) NSInteger integerValue;
@property(readonly) long long longLongValue;
@property(readonly) double doubleValue;
@property(readonly) float floatValue;
@property(readonly) BOOL boolValue;
- (nullable id)propertyList;
- (nullable NSDictionary *)propertyListFromStringsFileFormat;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error;
@property(getter=isAbsolutePath, readonly) BOOL absolutePath;
@property(readonly, copy) NSArray<NSString *> *pathComponents;
@property(readonly, copy) NSString *lastPathComponent, *pathExtension;
@property(readonly, copy) NSString *stringByDeletingLastPathComponent, *stringByDeletingPathExtension;
@property(readonly, copy) NSString *stringByAbbreviatingWithTildeInPath, *stringByExpandingTildeInPath;
@property(readonly, copy) NSString *stringByResolvingSymlinksInPath, *stringByStandardizingPath;
+ (NSString *)pathWithComponents:(NSArray<NSString *> *)components;
- (NSString *)stringByAppendingPathComponent:(NSString *)component;
- (nullable NSString *)stringByAppendingPathExtension:(NSString *)extension;
- (NSArray<NSString *> *)stringsByAppendingPaths:(NSArray<NSString *> *)paths;
- (NSUInteger)completePathIntoString:(NSString *_Nullable *_Nullable)output caseSensitive:(BOOL)flag matchesIntoArray:(NSArray<NSString *> *_Nullable *_Nullable)matches filterTypes:(nullable NSArray<NSString *> *)types;
- (NSString *)variantFittingPresentationWidth:(NSInteger)width;
@end
OBJC_EXPORT @interface NSMutableString : NSString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
- (void)appendString:(NSString *)string;
@end

OBJC_EXPORT BRIDGED_TO("CharacterSet") @interface NSCharacterSet : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(readonly, class, copy) NSCharacterSet *controlCharacterSet, *whitespaceCharacterSet, *whitespaceAndNewlineCharacterSet;
@property(readonly, class, copy) NSCharacterSet *decimalDigitCharacterSet, *letterCharacterSet, *lowercaseLetterCharacterSet;
@property(readonly, class, copy) NSCharacterSet *uppercaseLetterCharacterSet, *nonBaseCharacterSet, *alphanumericCharacterSet;
@property(readonly, class, copy) NSCharacterSet *decomposableCharacterSet, *illegalCharacterSet, *punctuationCharacterSet;
@property(readonly, class, copy) NSCharacterSet *capitalizedLetterCharacterSet, *symbolCharacterSet, *newlineCharacterSet;
@property(readonly, class, copy) NSCharacterSet *URLUserAllowedCharacterSet, *URLPasswordAllowedCharacterSet, *URLHostAllowedCharacterSet;
@property(readonly, class, copy) NSCharacterSet *URLPathAllowedCharacterSet, *URLQueryAllowedCharacterSet, *URLFragmentAllowedCharacterSet;
+ (NSCharacterSet *)characterSetWithRange:(NSRange)range;
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)string;
+ (NSCharacterSet *)characterSetWithBitmapRepresentation:(NSData *)data;
+ (nullable NSCharacterSet *)characterSetWithContentsOfFile:(NSString *)path;
@property(readonly, copy) NSData *bitmapRepresentation;
@property(readonly, copy) NSCharacterSet *invertedSet;
- (BOOL)characterIsMember:(unichar)character;
- (BOOL)longCharacterIsMember:(unsigned)character;
- (BOOL)isSupersetOfSet:(NSCharacterSet *)other;
- (BOOL)hasMemberInPlane:(uint8_t)plane;
@end
OBJC_EXPORT MISSING @interface NSMutableCharacterSet : NSCharacterSet
- (void)addCharactersInRange:(NSRange)range;
- (void)removeCharactersInRange:(NSRange)range;
- (void)addCharactersInString:(NSString *)string;
- (void)removeCharactersInString:(NSString *)string;
- (void)formUnionWithCharacterSet:(NSCharacterSet *)other;
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)other;
- (void)invert;
@end
NS_ASSUME_NONNULL_END
