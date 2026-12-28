// Idunn's Foundation: a small part of Apple's, as ARM64 code in the guest. It
// is our own implementation of the public interface. Names and constants are
// those of Apple's documentation.
//
// The names of functions and methods that only our own files use start with
// `idunn`.
#pragma once

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

#define EXPORT __attribute__((visibility("default")))

typedef _Bool BOOL;
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef unsigned short unichar;
typedef double NSTimeInterval;
typedef void (*IMP)(void);
typedef struct {
    NSUInteger location, length;
} NSRange;
typedef struct {
    unsigned long state;
    __unsafe_unretained id *itemsPtr;
    unsigned long *mutationsPtr;
    unsigned long extra[5];
} NSFastEnumerationState;
typedef enum : NSInteger { NSOrderedAscending = -1, NSOrderedSame, NSOrderedDescending } NSComparisonResult;
typedef NSComparisonResult (^NSComparator)(id left, id right);

#define nil ((id)0)
#define Nil ((Class)0)
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define NSNotFound __LONG_MAX__
#define MIN(left, right) ({ __typeof__(left) a = (left), b = (right); a < b ? a : b; })
#define MAX(left, right) ({ __typeof__(left) a = (left), b = (right); a > b ? a : b; })
static inline NSUInteger NSMaxRange(NSRange range) { return range.location + range.length; }
static inline NSRange NSMakeRange(NSUInteger location, NSUInteger length) {
    return (NSRange){location, length};
}

static inline BOOL NSEqualRanges(NSRange left, NSRange right) {
    return left.location == right.location && left.length == right.length;
}
EXPORT NSRange NSUnionRange(NSRange left, NSRange right);
EXPORT NSRange NSIntersectionRange(NSRange left, NSRange right);

@class NSString, NSArray, NSDictionary, NSData, NSError, NSURL, NSCharacterSet, NSEnumerator, NSSet, Protocol, NSLocale, NSOperationQueue,
    NSPredicate, NSMutableArray;

// ---- Objects ----

@protocol NSObject
- (BOOL)isEqual:(id)object;
@property(readonly) NSUInteger hash;
- (Class)class;
- (Class)superclass;
- (instancetype)self;
- (BOOL)isProxy;
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)isMemberOfClass:(Class)class;
- (BOOL)respondsToSelector:(SEL)selector;
- (BOOL)conformsToProtocol:(Protocol *)protocol;
- (id)performSelector:(SEL)selector;
- (id)performSelector:(SEL)selector withObject:(id)object;
@property(readonly, copy) NSString *description;
@optional
@property(readonly, copy) NSString *debugDescription;
@end

@protocol NSCopying
- (id)copyWithZone:(void *)zone;
@end
@protocol NSMutableCopying
- (id)mutableCopyWithZone:(void *)zone;
@end
@class NSCoder;
@protocol NSCoding
- (void)encodeWithCoder:(NSCoder *)coder;
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
@protocol NSSecureCoding <NSCoding>
@property(class, readonly) BOOL supportsSecureCoding;
@end
@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size;
@end

EXPORT __attribute__((objc_root_class)) @interface NSObject <NSObject> {
    Class isa;
}
+ (void)load;
+ (void)initialize;
+ (instancetype)new;
+ (instancetype)alloc;
+ (instancetype)allocWithZone:(void *)zone;
- (instancetype)init;
- (void)dealloc;
- (id)copy;
- (id)mutableCopy;
+ (Class)class;
+ (Class)superclass;
+ (BOOL)isSubclassOfClass:(Class)class;
+ (BOOL)instancesRespondToSelector:(SEL)selector;
- (id)forwardingTargetForSelector:(SEL)selector;
- (void)doesNotRecognizeSelector:(SEL)selector;
@end

@interface NSObject (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key;
- (id)valueForKeyPath:(NSString *)path;
- (id)valueForUndefinedKey:(NSString *)key;
+ (BOOL)accessInstanceVariablesDirectly;
- (NSDictionary *)dictionaryWithValuesForKeys:(NSArray *)keys;
- (NSMutableArray *)mutableArrayValueForKey:(NSString *)key;
- (void)setValue:(id)value forKey:(NSString *)key;
- (void)setValue:(id)value forKeyPath:(NSString *)path;
- (void)setValue:(id)value forUndefinedKey:(NSString *)key;
- (void)setValuesForKeysWithDictionary:(NSDictionary *)values;
- (void)setNilValueForKey:(NSString *)key;
- (BOOL)validateValue:(id *)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)validateValue:(id *)value forKeyPath:(NSString *)path error:(NSError **)error;
@end
extern EXPORT NSString *const NSUndefinedKeyException;

// ---- Text ----

typedef enum : NSUInteger {
    NSASCIIStringEncoding = 1,
    NSUTF8StringEncoding = 4,
    NSISOLatin1StringEncoding = 5,
    NSUnicodeStringEncoding = 10,
    NSUTF16BigEndianStringEncoding = 0x90000100,
    NSUTF16LittleEndianStringEncoding = 0x94000100,
} NSStringEncoding;
typedef enum : NSUInteger {
    NSCaseInsensitiveSearch = 1,
    NSLiteralSearch = 2,
    NSBackwardsSearch = 4,
    NSAnchoredSearch = 8,
    NSNumericSearch = 64,
    NSDiacriticInsensitiveSearch = 128,
    NSWidthInsensitiveSearch = 256,
} NSStringCompareOptions;

EXPORT @interface NSString : NSObject <NSCopying, NSMutableCopying>
@property(readonly) NSUInteger length;
- (unichar)characterAtIndex:(NSUInteger)index;
@end

@interface NSString (Creating)
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (instancetype)initWithUTF8String:(const char *)text;
- (instancetype)initWithCString:(const char *)text encoding:(NSStringEncoding)encoding;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)size encoding:(NSStringEncoding)encoding;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)size encoding:(NSStringEncoding)encoding freeWhenDone:(BOOL)free;
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding;
- (instancetype)initWithFormat:(NSString *)format, ...;
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)arguments;
+ (instancetype)string;
+ (instancetype)stringWithString:(NSString *)string;
+ (instancetype)stringWithUTF8String:(const char *)text;
+ (instancetype)stringWithCString:(const char *)text encoding:(NSStringEncoding)encoding;
+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length;
+ (instancetype)stringWithFormat:(NSString *)format, ...;
@end

@interface NSString (Using)
- (void)getCharacters:(unichar *)buffer range:(NSRange)range;
@property(readonly) const char *UTF8String;
@property(readonly) const char *fileSystemRepresentation;
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding;
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding;
- (BOOL)isEqualToString:(NSString *)other;
- (NSComparisonResult)compare:(NSString *)other;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)other;
- (BOOL)hasPrefix:(NSString *)prefix;
- (BOOL)hasSuffix:(NSString *)suffix;
- (BOOL)containsString:(NSString *)part;
- (NSRange)rangeOfString:(NSString *)part;
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options;
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSString *)substringToIndex:(NSUInteger)index;
- (NSString *)substringWithRange:(NSRange)range;
- (NSArray *)componentsSeparatedByString:(NSString *)separator;
- (NSArray *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)set;
- (NSString *)stringByAppendingString:(NSString *)other;
- (NSString *)stringByAppendingFormat:(NSString *)format, ...;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old withString:(NSString *)new;
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set;
- (NSString *)stringByPaddingToLength:(NSUInteger)length
                           withString:(NSString *)padding
                      startingAtIndex:(NSUInteger)index;
@property(readonly, copy) NSString *lowercaseString;
@property(readonly, copy) NSString *uppercaseString;
@property(readonly) int intValue;
@property(readonly) NSInteger integerValue;
@property(readonly) long long longLongValue;
@property(readonly) double doubleValue;
@property(readonly) float floatValue;
@property(readonly) BOOL boolValue;
@property(getter=isAbsolutePath, readonly) BOOL absolutePath;
+ (NSString *)pathWithComponents:(NSArray *)components;
@property(readonly, copy) NSArray *pathComponents;
@property(readonly, copy) NSString *lastPathComponent;
@property(readonly, copy) NSString *pathExtension;
@property(readonly, copy) NSString *stringByDeletingLastPathComponent;
@property(readonly, copy) NSString *stringByDeletingPathExtension;
@property(readonly, copy) NSString *stringByExpandingTildeInPath;
@property(readonly, copy) NSString *stringByResolvingSymlinksInPath;
@property(readonly, copy) NSString *stringByStandardizingPath;
- (NSString *)stringByAppendingPathComponent:(NSString *)component;
- (NSString *)stringByAppendingPathExtension:(NSString *)extension;
@end

@interface NSString (Encodings)
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy;
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding;
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding;
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)size encoding:(NSStringEncoding)encoding;
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)encoding;
@property(readonly) NSStringEncoding fastestEncoding, smallestEncoding;
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)characters;
@property(readonly, copy) NSString *stringByRemovingPercentEncoding;
+ (instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)encoding error:(NSError **)error;
+ (instancetype)stringWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)encoding;
- (NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)encoding;
- (instancetype)initWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)size;
@end

// Localized.m. No language has rules of its own here.
@interface NSString (Localized)
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options range:(NSRange)range locale:(id)locale;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range;
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options range:(NSRange)range locale:(id)locale;
- (NSComparisonResult)localizedCompare:(NSString *)other;
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)other;
- (NSComparisonResult)localizedStandardCompare:(NSString *)other;
- (NSRange)localizedStandardRangeOfString:(NSString *)part;
- (BOOL)localizedStandardContainsString:(NSString *)part;
- (BOOL)localizedCaseInsensitiveContainsString:(NSString *)part;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old
                                        withString:(NSString *)new
                                           options:(NSStringCompareOptions)options
                                             range:(NSRange)range;
- (NSString *)stringByReplacingCharactersInRange:(NSRange)range withString:(NSString *)string;
- (NSString *)commonPrefixWithString:(NSString *)other options:(NSStringCompareOptions)options;
@property(readonly, copy) NSString *capitalizedString;
@property(readonly, copy) NSString *localizedLowercaseString, *localizedUppercaseString, *localizedCapitalizedString;
- (NSString *)lowercaseStringWithLocale:(id)locale;
- (NSString *)uppercaseStringWithLocale:(id)locale;
- (NSString *)capitalizedStringWithLocale:(id)locale;
- (instancetype)initWithFormat:(NSString *)format locale:(id)locale arguments:(va_list)arguments;
- (instancetype)initWithFormat:(NSString *)format locale:(id)locale, ...;
- (void)getLineStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contents forRange:(NSRange)range;
- (void)getParagraphStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contents forRange:(NSRange)range;
- (NSRange)lineRangeForRange:(NSRange)range;
- (NSRange)paragraphRangeForRange:(NSRange)range;
- (void)enumerateLinesUsingBlock:(void (^)(NSString *line, BOOL *stop))block;
@end
// Unicode.m
@interface NSString (Unicode)
@property(readonly, copy) NSString *decomposedStringWithCanonicalMapping, *precomposedStringWithCanonicalMapping;
@property(readonly, copy) NSString *decomposedStringWithCompatibilityMapping, *precomposedStringWithCompatibilityMapping;
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)options locale:(NSLocale *)locale;
@end
// SwiftBridge.m
@interface NSString (SwiftBridge)
- (BOOL)getBytes:(void *)buffer
         maxLength:(NSUInteger)size
        usedLength:(NSUInteger *)used
          encoding:(NSStringEncoding)encoding
           options:(NSUInteger)options
             range:(NSRange)range
    remainingRange:(NSRange *)rest;
@end

EXPORT @interface NSMutableString : NSString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
@end
@interface NSMutableString (Changing)
+ (instancetype)stringWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)appendString:(NSString *)string;
- (void)appendFormat:(NSString *)format, ...;
- (void)insertString:(NSString *)string atIndex:(NSUInteger)index;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)setString:(NSString *)string;
- (NSUInteger)replaceOccurrencesOfString:(NSString *)old
                              withString:(NSString *)new
                                 options:(NSStringCompareOptions)options
                                   range:(NSRange)range;
@end

EXPORT @interface NSCharacterSet : NSObject <NSCopying, NSMutableCopying>
+ (NSCharacterSet *)controlCharacterSet;
+ (NSCharacterSet *)whitespaceCharacterSet;
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet;
+ (NSCharacterSet *)newlineCharacterSet;
+ (NSCharacterSet *)decimalDigitCharacterSet;
+ (NSCharacterSet *)letterCharacterSet;
+ (NSCharacterSet *)lowercaseLetterCharacterSet;
+ (NSCharacterSet *)uppercaseLetterCharacterSet;
+ (NSCharacterSet *)capitalizedLetterCharacterSet;
+ (NSCharacterSet *)nonBaseCharacterSet;
+ (NSCharacterSet *)alphanumericCharacterSet;
+ (NSCharacterSet *)decomposableCharacterSet;
+ (NSCharacterSet *)illegalCharacterSet;
+ (NSCharacterSet *)punctuationCharacterSet;
+ (NSCharacterSet *)symbolCharacterSet;
// What a part of a URL can have without a percent sign.
+ (NSCharacterSet *)URLUserAllowedCharacterSet;
+ (NSCharacterSet *)URLPasswordAllowedCharacterSet;
+ (NSCharacterSet *)URLHostAllowedCharacterSet;
+ (NSCharacterSet *)URLPathAllowedCharacterSet;
+ (NSCharacterSet *)URLQueryAllowedCharacterSet;
+ (NSCharacterSet *)URLFragmentAllowedCharacterSet;
+ (instancetype)characterSetWithCharactersInString:(NSString *)string;
+ (instancetype)characterSetWithRange:(NSRange)range;
+ (instancetype)characterSetWithBitmapRepresentation:(NSData *)data;
@property(readonly, copy) NSData *bitmapRepresentation;
@property(readonly, copy) NSCharacterSet *invertedSet;
- (BOOL)characterIsMember:(unichar)character;
- (BOOL)longCharacterIsMember:(unsigned)character;
- (BOOL)hasMemberInPlane:(uint8_t)plane;
- (BOOL)isSupersetOfSet:(NSCharacterSet *)other;
@end
EXPORT @interface NSMutableCharacterSet : NSCharacterSet
- (void)addCharactersInRange:(NSRange)range;
- (void)removeCharactersInRange:(NSRange)range;
- (void)addCharactersInString:(NSString *)string;
- (void)removeCharactersInString:(NSString *)string;
- (void)formUnionWithCharacterSet:(NSCharacterSet *)other;
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)other;
- (void)invert;
@end

@class NSRegularExpression;
typedef enum : uint64_t { NSTextCheckingTypeRegularExpression = 1 << 10 } NSTextCheckingType;
EXPORT @interface NSTextCheckingResult : NSObject <NSCopying>
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRange *)ranges count:(NSUInteger)count
                                                  regularExpression:(NSRegularExpression *)expression;
@property(readonly) NSTextCheckingType resultType;
@property(readonly) NSRange range;
@property(readonly) NSUInteger numberOfRanges;
@property(readonly) NSRegularExpression *regularExpression;
- (NSRange)rangeAtIndex:(NSUInteger)index;
- (NSRange)rangeWithName:(NSString *)name;
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset;
@end
EXPORT @interface NSRegularExpression : NSObject <NSCopying>
+ (instancetype)regularExpressionWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error;
- (instancetype)initWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error;
@property(readonly, copy) NSString *pattern;
@property(readonly) NSUInteger options, numberOfCaptureGroups;
+ (NSString *)escapedPatternForString:(NSString *)string;
+ (NSString *)escapedTemplateForString:(NSString *)string;
- (void)enumerateMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range
                      usingBlock:(void (^)(NSTextCheckingResult *result, NSUInteger flags, BOOL *stop))block;
- (NSArray *)matchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range;
- (NSTextCheckingResult *)firstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range;
- (NSString *)replacementStringForResult:(NSTextCheckingResult *)result inString:(NSString *)string offset:(NSInteger)offset
                                template:(NSString *)template;
- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range
                                  withTemplate:(NSString *)template;
- (NSUInteger)replaceMatchesInString:(NSMutableString *)string options:(NSUInteger)options range:(NSRange)range
                        withTemplate:(NSString *)template;
- (NSUInteger)numberOfMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range;
- (NSRange)rangeOfFirstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range;
@end

// ---- Collections ----

EXPORT @interface NSEnumerator : NSObject <NSFastEnumeration>
- (id)nextObject;
@property(readonly, copy) NSArray *allObjects;
@end

EXPORT @interface NSArray : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property(readonly) NSUInteger count;
- (id)objectAtIndex:(NSUInteger)index;
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count;
@end
@interface NSArray (Using)
+ (instancetype)array;
+ (instancetype)arrayWithObject:(id)object;
+ (instancetype)arrayWithObjects:(const id[])objects count:(NSUInteger)count;
+ (instancetype)arrayWithObjects:(id)first, ...;
+ (instancetype)arrayWithArray:(NSArray *)array;
- (instancetype)initWithArray:(NSArray *)array;
- (instancetype)initWithObjects:(id)first, ...;
- (id)objectAtIndexedSubscript:(NSUInteger)index;
@property(readonly) id firstObject;
@property(readonly) id lastObject;
- (BOOL)containsObject:(id)object;
- (NSUInteger)indexOfObject:(id)object;
- (NSUInteger)indexOfObjectIdenticalTo:(id)object;
- (BOOL)isEqualToArray:(NSArray *)other;
- (NSArray *)arrayByAddingObject:(id)object;
- (NSArray *)arrayByAddingObjectsFromArray:(NSArray *)array;
- (NSArray *)subarrayWithRange:(NSRange)range;
- (NSString *)componentsJoinedByString:(NSString *)separator;
- (NSArray *)sortedArrayUsingSelector:(SEL)selector;
- (NSArray *)sortedArrayUsingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator;
- (void)enumerateObjectsUsingBlock:(void (^)(id object, NSUInteger index, BOOL *stop))block;
- (NSEnumerator *)objectEnumerator;
- (NSEnumerator *)reverseObjectEnumerator;
@end

EXPORT @interface NSMutableArray : NSArray
- (void)insertObject:(id)object atIndex:(NSUInteger)index;
- (void)removeObjectAtIndex:(NSUInteger)index;
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object;
@end
@interface NSMutableArray (Changing)
+ (instancetype)arrayWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)addObject:(id)object;
- (void)addObjectsFromArray:(NSArray *)array;
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index;
- (void)removeObject:(id)object;
- (void)removeObjectIdenticalTo:(id)object;
- (void)removeLastObject;
- (void)removeAllObjects;
- (void)sortUsingSelector:(SEL)selector;
- (void)sortUsingComparator:(NSComparator)comparator;
@end

// Keys in open addressing; `values` is NULL for a set. The strong references
// are counted by the functions in Hash.m.
struct table {
    __strong id *keys, *values;
    NSUInteger *hashes;
    NSUInteger count, capacity;
    unsigned long changes;
};

EXPORT @interface NSDictionary : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property(readonly) NSUInteger count;
- (id)objectForKey:(id)key;
- (NSEnumerator *)keyEnumerator;
- (instancetype)initWithObjects:(const id[])objects
                        forKeys:(const id<NSCopying>[])keys
                          count:(NSUInteger)count;
@end
@interface NSDictionary (Using)
+ (instancetype)dictionary;
+ (instancetype)dictionaryWithObject:(id)object forKey:(id)key;
+ (instancetype)dictionaryWithObjects:(const id[])objects
                              forKeys:(const id<NSCopying>[])keys
                                count:(NSUInteger)count;
+ (instancetype)dictionaryWithObjectsAndKeys:(id)first, ...;
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)url;
+ (instancetype)dictionaryWithContentsOfFile:(NSString *)path;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithContentsOfFile:(NSString *)path;
+ (instancetype)dictionaryWithDictionary:(NSDictionary *)other;
- (instancetype)initWithDictionary:(NSDictionary *)other;
- (id)objectForKeyedSubscript:(id)key;
@property(readonly, copy) NSArray *allKeys;
@property(readonly, copy) NSArray *allValues;
- (BOOL)isEqualToDictionary:(NSDictionary *)other;
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(id key, id object, BOOL *stop))block;
@end
EXPORT @interface NSMutableDictionary : NSDictionary
- (void)setObject:(id)object forKey:(id<NSCopying>)key;
- (void)removeObjectForKey:(id)key;
@end
@interface NSMutableDictionary (Changing)
+ (instancetype)dictionaryWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key;
- (void)setValue:(id)value forKey:(NSString *)key;
- (void)addEntriesFromDictionary:(NSDictionary *)other;
- (void)removeAllObjects;
@end

EXPORT @interface NSSet : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration> {
    @package
    struct table table;
}
@property(readonly) NSUInteger count;
- (id)member:(id)object;
- (NSEnumerator *)objectEnumerator;
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count;
@end
@interface NSSet (Using)
+ (instancetype)set;
+ (instancetype)setWithObject:(id)object;
+ (instancetype)setWithObjects:(id)first, ...;
+ (instancetype)setWithArray:(NSArray *)array;
+ (instancetype)setWithSet:(NSSet *)set;
- (instancetype)initWithArray:(NSArray *)array;
- (instancetype)initWithSet:(NSSet *)set;
@property(readonly, copy) NSArray *allObjects;
- (id)anyObject;
- (BOOL)containsObject:(id)object;
- (BOOL)isEqualToSet:(NSSet *)other;
- (BOOL)isSubsetOfSet:(NSSet *)other;
- (BOOL)intersectsSet:(NSSet *)other;
@end
EXPORT @interface NSMutableSet : NSSet
- (void)addObject:(id)object;
- (void)removeObject:(id)object;
@end
@interface NSMutableSet (Changing)
+ (instancetype)setWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)addObjectsFromArray:(NSArray *)array;
- (void)unionSet:(NSSet *)other;
- (void)minusSet:(NSSet *)other;
- (void)intersectSet:(NSSet *)other;
- (void)removeAllObjects;
@end

// Keeps objects as long as there is room. The keys are not copied.
EXPORT @interface NSCache : NSObject
@property(copy) NSString *name;
@property NSUInteger countLimit; // 0 for none
- (id)objectForKey:(id)key;
- (void)setObject:(id)object forKey:(id)key;
- (void)setObject:(id)object forKey:(id)key cost:(NSUInteger)cost;
- (void)removeObjectForKey:(id)key;
- (void)removeAllObjects;
@end

enum {
    NSPointerFunctionsStrongMemory = 0,
    NSPointerFunctionsOpaqueMemory = 2,
    NSPointerFunctionsWeakMemory = 5,
    NSPointerFunctionsObjectPersonality = 0 << 8,
    NSPointerFunctionsOpaquePersonality = 1 << 8,
    NSPointerFunctionsObjectPointerPersonality = 2 << 8,
    NSPointerFunctionsCopyIn = 1 << 16
};
EXPORT @interface NSMapTable : NSObject <NSCopying, NSFastEnumeration>
+ (instancetype)mapTableWithKeyOptions:(NSUInteger)keys valueOptions:(NSUInteger)values;
+ (instancetype)strongToStrongObjectsMapTable;
+ (instancetype)strongToWeakObjectsMapTable;
+ (instancetype)weakToStrongObjectsMapTable;
+ (instancetype)weakToWeakObjectsMapTable;
- (instancetype)initWithKeyOptions:(NSUInteger)keys valueOptions:(NSUInteger)values capacity:(NSUInteger)capacity;
@property(readonly) NSUInteger count;
- (id)objectForKey:(id)key;
- (void)setObject:(id)object forKey:(id)key;
- (void)removeObjectForKey:(id)key;
- (void)removeAllObjects;
- (NSEnumerator *)keyEnumerator;
- (NSEnumerator *)objectEnumerator;
@end

// Hash.m
id idunn_table_key(const struct table *table, id key); // the equal key that is there
id idunn_table_value(const struct table *table, id key);
void idunn_table_set(struct table *table, id key, id value, BOOL has_values);
void idunn_table_remove(struct table *table, id key);
void idunn_table_clear(struct table *table);
id idunn_table_next(const struct table *table, NSUInteger *position, id *value);
NSUInteger idunn_table_enumerate(struct table *table, NSFastEnumerationState *state,
                                 __unsafe_unretained id *buffer, NSUInteger size);

// ---- Values ----

EXPORT @interface NSNull : NSObject <NSCopying>
+ (NSNull *)null;
@end

EXPORT @interface NSValue : NSObject <NSCopying>
@property(readonly) const char *objCType;
+ (NSValue *)valueWithBytes:(const void *)value objCType:(const char *)type;
+ (NSValue *)value:(const void *)value withObjCType:(const char *)type;
+ (NSValue *)valueWithPointer:(const void *)pointer;
@property(readonly) void *pointerValue;
+ (NSValue *)valueWithNonretainedObject:(id)object;
@property(readonly) id nonretainedObjectValue;
- (void)getValue:(void *)value;
- (void)getValue:(void *)value size:(NSUInteger)size;
+ (NSValue *)valueWithRange:(NSRange)range;
@property(readonly) NSRange rangeValue;
@end
typedef void (^NSDataDeallocator)(void *bytes, NSUInteger length);
extern EXPORT const NSDataDeallocator NSDataDeallocatorVM, NSDataDeallocatorUnmap, NSDataDeallocatorFree, NSDataDeallocatorNone;
EXPORT const char *NSGetSizeAndAlignment(const char *type, NSUInteger *size, NSUInteger *alignment);
EXPORT @interface NSNumber : NSValue
- (NSNumber *)initWithBool:(BOOL)value;
- (NSNumber *)initWithChar:(char)value;
- (NSNumber *)initWithUnsignedChar:(unsigned char)value;
- (NSNumber *)initWithShort:(short)value;
- (NSNumber *)initWithUnsignedShort:(unsigned short)value;
- (NSNumber *)initWithInt:(int)value;
- (NSNumber *)initWithUnsignedInt:(unsigned)value;
- (NSNumber *)initWithLong:(long)value;
- (NSNumber *)initWithUnsignedLong:(unsigned long)value;
- (NSNumber *)initWithLongLong:(long long)value;
- (NSNumber *)initWithUnsignedLongLong:(unsigned long long)value;
- (NSNumber *)initWithInteger:(NSInteger)value;
- (NSNumber *)initWithUnsignedInteger:(NSUInteger)value;
- (NSNumber *)initWithFloat:(float)value;
- (NSNumber *)initWithDouble:(double)value;
+ (NSNumber *)numberWithBool:(BOOL)value;
+ (NSNumber *)numberWithChar:(char)value;
+ (NSNumber *)numberWithUnsignedChar:(unsigned char)value;
+ (NSNumber *)numberWithShort:(short)value;
+ (NSNumber *)numberWithUnsignedShort:(unsigned short)value;
+ (NSNumber *)numberWithInt:(int)value;
+ (NSNumber *)numberWithUnsignedInt:(unsigned)value;
+ (NSNumber *)numberWithLong:(long)value;
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)value;
+ (NSNumber *)numberWithLongLong:(long long)value;
+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)value;
+ (NSNumber *)numberWithInteger:(NSInteger)value;
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)value;
+ (NSNumber *)numberWithFloat:(float)value;
+ (NSNumber *)numberWithDouble:(double)value;
@property(readonly) BOOL boolValue;
@property(readonly) char charValue;
@property(readonly) unsigned char unsignedCharValue;
@property(readonly) short shortValue;
@property(readonly) unsigned short unsignedShortValue;
@property(readonly) unsigned long unsignedLongValue;
@property(readonly) int intValue;
@property(readonly) unsigned unsignedIntValue;
@property(readonly) long longValue;
@property(readonly) long long longLongValue;
@property(readonly) unsigned long long unsignedLongLongValue;
@property(readonly) NSInteger integerValue;
@property(readonly) NSUInteger unsignedIntegerValue;
@property(readonly) float floatValue;
@property(readonly) double doubleValue;
@property(readonly, copy) NSString *stringValue;
- (BOOL)isEqualToNumber:(NSNumber *)other;
- (NSComparisonResult)compare:(NSNumber *)other;
@end

// Up to 38 decimal digits. It can be made, read and compared; there is no
// arithmetic yet, and numbers that differ only after 17 digits compare as equal.
EXPORT @interface NSDecimalNumber : NSNumber
+ (NSDecimalNumber *)decimalNumberWithString:(NSString *)text;
+ (NSDecimalNumber *)zero;
+ (NSDecimalNumber *)one;
+ (NSDecimalNumber *)notANumber;
- (instancetype)initWithString:(NSString *)text;
@end

EXPORT @interface NSDate : NSObject <NSCopying>
+ (instancetype)date;
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)seconds;
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)seconds;
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)seconds;
+ (instancetype)dateWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date;
+ (NSDate *)distantFuture;
+ (NSDate *)distantPast;
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)seconds;
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)seconds;
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)seconds;
- (instancetype)initWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date;
@property(readonly) NSTimeInterval timeIntervalSinceReferenceDate;
@property(class, readonly) NSTimeInterval timeIntervalSinceReferenceDate;
@property(readonly) NSTimeInterval timeIntervalSince1970;
@property(readonly) NSTimeInterval timeIntervalSinceNow;
- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)other;
- (NSComparisonResult)compare:(NSDate *)other;
- (BOOL)isEqualToDate:(NSDate *)other;
- (NSDate *)earlierDate:(NSDate *)other;
- (NSDate *)laterDate:(NSDate *)other;
- (instancetype)dateByAddingTimeInterval:(NSTimeInterval)seconds;
@end

typedef enum : NSUInteger { NSDataSearchBackwards = 1, NSDataSearchAnchored = 2 } NSDataSearchOptions;
typedef enum : NSUInteger { NSDataWritingAtomic = 1, NSDataWritingWithoutOverwriting = 2 } NSDataWritingOptions;
EXPORT @interface NSData : NSObject <NSCopying, NSMutableCopying> {
    @package
    void *memory;
    NSUInteger size, room;
    void (^deallocator)(void *bytes, NSUInteger length); // instead of free
}
@property(readonly) NSUInteger length;
@property(readonly) const void *bytes;
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length;
@end
@interface NSData (Using)
+ (instancetype)data;
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
+ (instancetype)dataWithContentsOfFile:(NSString *)path;
+ (instancetype)dataWithContentsOfURL:(NSURL *)url;
+ (instancetype)dataWithContentsOfFile:(NSString *)path options:(NSUInteger)options error:(NSError **)error;
+ (instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)free;
+ (instancetype)dataWithData:(NSData *)data;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)free;
- (instancetype)initWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)length
                        deallocator:(void (^)(void *bytes, NSUInteger length))deallocator;
- (instancetype)initWithContentsOfFile:(NSString *)path;
- (instancetype)initWithContentsOfFile:(NSString *)path options:(NSUInteger)options error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error;
- (void)getBytes:(void *)buffer length:(NSUInteger)length;
- (void)getBytes:(void *)buffer range:(NSRange)range;
- (NSRange)rangeOfData:(NSData *)part options:(NSDataSearchOptions)options range:(NSRange)range;
- (void)enumerateByteRangesUsingBlock:(void (^)(const void *bytes, NSRange range, BOOL *stop))block;
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)options error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)options error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically;
- (BOOL)isEqualToData:(NSData *)other;
- (NSData *)subdataWithRange:(NSRange)range;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically;
@end
EXPORT @interface NSMutableData : NSData
+ (instancetype)dataWithLength:(NSUInteger)length;
- (instancetype)initWithLength:(NSUInteger)length;
+ (instancetype)dataWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
@property(readonly) void *mutableBytes;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes length:(NSUInteger)length;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes;
- (void)setLength:(NSUInteger)length;
- (void)increaseLengthBy:(NSUInteger)length;
- (void)resetBytesInRange:(NSRange)range;
- (void)setData:(NSData *)data;
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length;
- (void)appendData:(NSData *)data;
@end

// Base64.m, as in RFC 4648.
typedef enum : NSUInteger {
    NSDataBase64Encoding64CharacterLineLength = 1,
    NSDataBase64Encoding76CharacterLineLength = 2,
    NSDataBase64EncodingEndLineWithCarriageReturn = 16,
    NSDataBase64EncodingEndLineWithLineFeed = 32,
} NSDataBase64EncodingOptions;
typedef enum : NSUInteger { NSDataBase64DecodingIgnoreUnknownCharacters = 1 } NSDataBase64DecodingOptions;
@interface NSData (Base64)
- (instancetype)initWithBase64EncodedString:(NSString *)text options:(NSDataBase64DecodingOptions)options;
- (instancetype)initWithBase64EncodedData:(NSData *)data options:(NSDataBase64DecodingOptions)options;
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options;
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)options;
- (NSString *)base64Encoding;
@end

EXPORT @interface NSUUID : NSObject <NSCopying>
+ (instancetype)UUID;
- (instancetype)initWithUUIDString:(NSString *)string;
- (instancetype)initWithUUIDBytes:(const unsigned char *)bytes;
- (void)getUUIDBytes:(unsigned char *)bytes;
@property(readonly, copy) NSString *UUIDString;
@end

// ---- Errors ----

extern EXPORT NSString *const NSCocoaErrorDomain, *const NSPOSIXErrorDomain, *const NSOSStatusErrorDomain;
extern EXPORT NSString *const NSLocalizedDescriptionKey, *const NSFilePathErrorKey,
    *const NSUnderlyingErrorKey, *const NSURLErrorKey, *const NSLocalizedFailureReasonErrorKey,
    *const NSLocalizedRecoverySuggestionErrorKey, *const NSLocalizedRecoveryOptionsErrorKey,
    *const NSRecoveryAttempterErrorKey, *const NSHelpAnchorErrorKey, *const NSStringEncodingErrorKey,
    *const NSDebugDescriptionErrorKey;
enum {
    NSFileNoSuchFileError = 4,
    NSFileReadUnknownError = 256,
    NSFileReadInapplicableStringEncodingError = 261,
    NSFileReadUnsupportedSchemeError = 262,
    NSFileWriteInapplicableStringEncodingError = 517,
    NSFileWriteUnsupportedSchemeError = 518,
    NSFileReadNoPermissionError = 257,
    NSFileReadNoSuchFileError = 260,
    NSFileWriteUnknownError = 512,
    NSFileWriteNoPermissionError = 513,
    NSFileWriteFileExistsError = 516,
    NSFileWriteOutOfSpaceError = 640,
    NSExecutableLoadError = 3587,
    NSPropertyListReadCorruptError = 3840,
    NSPropertyListWriteInvalidError = 3852,
    NSCoderReadCorruptError = 4864,
    NSCoderValueNotFoundError = 4865,
    NSCoderInvalidValueError = 4866,
};
EXPORT @interface NSError : NSObject <NSCopying>
+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info;
- (instancetype)initWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info;
@property(readonly, copy) NSString *domain;
@property(readonly) NSInteger code;
@property(readonly, copy) NSDictionary *userInfo;
@property(readonly, copy) NSString *localizedDescription;
@property(readonly, copy) NSString *localizedFailureReason, *localizedRecoverySuggestion, *helpAnchor;
@property(readonly, copy) NSArray *localizedRecoveryOptions;
@property(readonly, strong) id recoveryAttempter;
// A block that is asked for the values that errors of a domain do not have themselves.
+ (void)setUserInfoValueProviderForDomain:(NSString *)domain provider:(id (^)(NSError *error, NSString *key))provider;
+ (id (^)(NSError *error, NSString *key))userInfoValueProviderForDomain:(NSString *)domain;
@end
// Set *place, if the caller wants it, from errno. Returns NO.
BOOL idunn_file_error(NSError **place, NSString *path, BOOL writing);

extern EXPORT NSString *const NSRangeException, *const NSInvalidArgumentException,
    *const NSGenericException, *const NSInternalInconsistencyException,
    *const NSObjectNotAvailableException, *const NSDestinationInvalidException,
    *const NSFileHandleOperationException;
EXPORT __attribute__((objc_exception)) @interface NSException : NSObject <NSCopying>
+ (NSException *)exceptionWithName:(NSString *)name reason:(NSString *)reason userInfo:(NSDictionary *)info;
- (instancetype)initWithName:(NSString *)name reason:(NSString *)reason userInfo:(NSDictionary *)info;
+ (void)raise:(NSString *)name format:(NSString *)format, ... __attribute__((noreturn));
- (void)raise;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSString *reason;
@property(readonly, copy) NSDictionary *userInfo;
@end
typedef void NSUncaughtExceptionHandler(NSException *exception);
EXPORT NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void);
EXPORT void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *handler);
__attribute__((noreturn)) void idunn_out_of_range(id object, SEL method, NSUInteger index,
                                                  NSUInteger count);

// ---- Files ----

extern EXPORT NSString *const NSURLNameKey, *const NSURLLocalizedNameKey,
    *const NSURLIsRegularFileKey, *const NSURLIsDirectoryKey, *const NSURLIsSymbolicLinkKey,
    *const NSURLIsHiddenKey, *const NSURLCreationDateKey, *const NSURLContentAccessDateKey,
    *const NSURLContentModificationDateKey, *const NSURLAttributeModificationDateKey,
    *const NSURLLinkCountKey, *const NSURLParentDirectoryURLKey,
    *const NSURLPreferredIOBlockSizeKey, *const NSURLIsReadableKey, *const NSURLIsWritableKey,
    *const NSURLIsExecutableKey, *const NSURLIsExcludedFromBackupKey, *const NSURLTagNamesKey,
    *const NSURLFileResourceTypeKey, *const NSURLFileSizeKey, *const NSURLFileAllocatedSizeKey,
    *const NSURLTotalFileSizeKey, *const NSURLTotalFileAllocatedSizeKey,
    *const NSURLVolumeTotalCapacityKey, *const NSURLVolumeAvailableCapacityKey,
    *const NSURLVolumeAvailableCapacityForImportantUsageKey,
    *const NSURLVolumeAvailableCapacityForOpportunisticUsageKey, *const NSURLPathKey;
extern EXPORT NSString *const NSURLFileResourceTypeNamedPipe,
    *const NSURLFileResourceTypeCharacterSpecial, *const NSURLFileResourceTypeDirectory,
    *const NSURLFileResourceTypeBlockSpecial, *const NSURLFileResourceTypeRegular,
    *const NSURLFileResourceTypeSymbolicLink, *const NSURLFileResourceTypeSocket,
    *const NSURLFileResourceTypeUnknown;
EXPORT @interface NSURL : NSObject <NSCopying>
+ (instancetype)fileURLWithPathComponents:(NSArray *)components;
+ (instancetype)fileURLWithPath:(NSString *)path;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)is_directory;
+ (instancetype)fileURLWithPath:(NSString *)path relativeToURL:(NSURL *)base;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)is_directory relativeToURL:(NSURL *)base;
+ (instancetype)URLWithString:(NSString *)text;
+ (instancetype)URLWithString:(NSString *)text relativeToURL:(NSURL *)base;
+ (instancetype)URLWithString:(NSString *)text encodingInvalidCharacters:(BOOL)encodes;
- (instancetype)initWithString:(NSString *)text relativeToURL:(NSURL *)base;
@property(readonly, copy) NSString *relativeString;
@property(readonly, copy) NSString *absoluteString;
@property(readonly, copy) NSURL *baseURL;
@property(readonly, copy) NSURL *absoluteURL;
@property(readonly, copy) NSString *scheme;
@property(readonly, copy) NSString *host;
@property(readonly, copy) NSString *path;
@property(readonly, copy) NSString *relativePath;
@property(readonly, copy) NSString *lastPathComponent;
@property(readonly, copy) NSString *pathExtension;
@property(getter=isFileURL, readonly) BOOL fileURL;
@property(readonly) const char *fileSystemRepresentation;
@property(readonly, copy) NSString *user, *password, *query, *fragment, *resourceSpecifier, *parameterString;
@property(readonly, copy) NSNumber *port;
@property(readonly, copy) NSArray *pathComponents;
@property(readonly, copy) NSData *dataRepresentation;
@property(readonly) BOOL hasDirectoryPath;
@property(readonly, copy) NSURL *standardizedURL, *URLByStandardizingPath, *URLByResolvingSymlinksInPath;
@property(readonly, copy) NSURL *URLByDeletingLastPathComponent, *URLByDeletingPathExtension;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)is_directory;
- (NSURL *)URLByAppendingPathExtension:(NSString *)extension;
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error;
- (BOOL)getResourceValue:(out id *)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)setResourceValue:(id)value forKey:(NSString *)key error:(NSError **)error;
- (NSDictionary *)resourceValuesForKeys:(NSArray *)keys error:(NSError **)error;
- (BOOL)setResourceValues:(NSDictionary *)values error:(NSError **)error;
- (void)removeCachedResourceValueForKey:(NSString *)key;
- (void)removeAllCachedResourceValues;
@end

EXPORT @interface NSURLQueryItem : NSObject <NSCopying>
@property(readonly) NSString *name, *value;
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value;
- (instancetype)initWithName:(NSString *)name value:(NSString *)value;
@end
EXPORT @interface NSURLComponents : NSObject <NSCopying>
@property(copy) NSString *scheme, *user, *password, *host, *path, *query, *fragment;
@property(copy) NSNumber *port;
@property(copy) NSString *percentEncodedUser, *percentEncodedPassword, *percentEncodedHost, *encodedHost;
@property(copy) NSString *percentEncodedPath, *percentEncodedQuery, *percentEncodedFragment;
@property(copy) NSArray *queryItems, *percentEncodedQueryItems;
@property(readonly, copy) NSURL *URL;
@property(readonly, copy) NSString *string;
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolves;
+ (instancetype)componentsWithString:(NSString *)string;
+ (instancetype)componentsWithString:(NSString *)string encodingInvalidCharacters:(BOOL)encodes;
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolves;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string encodingInvalidCharacters:(BOOL)encodes;
- (NSURL *)URLRelativeToURL:(NSURL *)base;
@end

EXPORT @interface NSURLRequest : NSObject <NSCopying, NSMutableCopying>
+ (instancetype)requestWithURL:(NSURL *)url;
+ (instancetype)requestWithURL:(NSURL *)url cachePolicy:(NSUInteger)policy timeoutInterval:(NSTimeInterval)timeout;
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSUInteger)policy timeoutInterval:(NSTimeInterval)timeout;
@property(readonly, copy) NSURL *URL, *mainDocumentURL;
@property(readonly) NSUInteger cachePolicy, networkServiceType;
@property(readonly) NSTimeInterval timeoutInterval;
@property(readonly) BOOL allowsCellularAccess, allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess;
@property(readonly) BOOL HTTPShouldHandleCookies, HTTPShouldUsePipelining, assumesHTTP3Capable;
@property(readonly, copy) NSString *HTTPMethod;
@property(readonly, copy) NSDictionary *allHTTPHeaderFields;
@property(readonly, copy) NSData *HTTPBody;
@property(readonly, strong) id HTTPBodyStream;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
@end
EXPORT @interface NSMutableURLRequest : NSURLRequest
@property(copy) NSURL *URL, *mainDocumentURL;
@property NSUInteger cachePolicy, networkServiceType;
@property NSTimeInterval timeoutInterval;
@property BOOL allowsCellularAccess, allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess;
@property BOOL HTTPShouldHandleCookies, HTTPShouldUsePipelining, assumesHTTP3Capable;
@property(copy) NSString *HTTPMethod;
@property(copy) NSDictionary *allHTTPHeaderFields;
@property(copy) NSData *HTTPBody;
@property(strong) id HTTPBodyStream;
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
@end

typedef enum : NSUInteger {
    NSDirectoryEnumerationSkipsSubdirectoryDescendants = 1,
    NSDirectoryEnumerationSkipsPackageDescendants = 2,
    NSDirectoryEnumerationSkipsHiddenFiles = 4,
} NSDirectoryEnumerationOptions;
extern EXPORT NSString *const NSFileType, *const NSFileSize, *const NSFileModificationDate,
    *const NSFileReferenceCount, *const NSFileDeviceIdentifier, *const NSFileOwnerAccountName,
    *const NSFileGroupOwnerAccountName, *const NSFilePosixPermissions, *const NSFileSystemNumber,
    *const NSFileSystemFileNumber, *const NSFileExtensionHidden, *const NSFileHFSCreatorCode,
    *const NSFileHFSTypeCode, *const NSFileImmutable, *const NSFileAppendOnly,
    *const NSFileCreationDate, *const NSFileOwnerAccountID, *const NSFileGroupOwnerAccountID,
    *const NSFileBusy, *const NSFileSystemSize, *const NSFileSystemFreeSize,
    *const NSFileSystemNodes, *const NSFileSystemFreeNodes, *const NSFileTypeDirectory,
    *const NSFileTypeRegular, *const NSFileTypeSymbolicLink, *const NSFileTypeSocket,
    *const NSFileTypeCharacterSpecial, *const NSFileTypeBlockSpecial, *const NSFileTypeUnknown,
    *const NSFileProtectionKey, *const NSFileProtectionNone, *const NSFileProtectionComplete,
    *const NSFileProtectionCompleteUnlessOpen,
    *const NSFileProtectionCompleteUntilFirstUserAuthentication,
    *const NSFileProtectionCompleteWhenUserInactive;
EXPORT @interface NSDirectoryEnumerator : NSEnumerator
@property(readonly, copy) NSDictionary *fileAttributes, *directoryAttributes;
@property(readonly) NSUInteger level;
- (void)skipDescendants;
- (void)skipDescendents;
@end
@class NSFileManager;
@protocol NSFileManagerDelegate <NSObject>
@optional
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error copyingItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error copyingItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldMoveItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldMoveItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error movingItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error movingItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldLinkItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldLinkItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error linkingItemAtPath:(NSString *)from toPath:(NSString *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error linkingItemAtURL:(NSURL *)from toURL:(NSURL *)to;
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtURL:(NSURL *)url;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error removingItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error removingItemAtURL:(NSURL *)url;
@end
EXPORT @interface NSFileManager : NSObject
@property(weak) id<NSFileManagerDelegate> delegate;
@property(readonly, copy) NSURL *temporaryDirectory, *homeDirectoryForCurrentUser;
+ (NSFileManager *)defaultManager;
@property(readonly, copy) NSString *currentDirectoryPath;
- (BOOL)changeCurrentDirectoryPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)is_directory;
- (BOOL)isReadableFileAtPath:(NSString *)path;
- (BOOL)isWritableFileAtPath:(NSString *)path;
- (BOOL)isExecutableFileAtPath:(NSString *)path;
- (NSData *)contentsAtPath:(NSString *)path;
- (BOOL)createDirectoryAtPath:(NSString *)path
    withIntermediateDirectories:(BOOL)intermediate
                     attributes:(NSDictionary *)attributes
                          error:(NSError **)error;
- (BOOL)isDeletableFileAtPath:(NSString *)path;
- (NSString *)displayNameAtPath:(NSString *)path;
- (NSString *)stringWithFileSystemRepresentation:(const char *)path length:(NSUInteger)length;
- (const char *)fileSystemRepresentationWithPath:(NSString *)path;
- (NSArray *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (NSDirectoryEnumerator *)enumeratorAtURL:(NSURL *)url
                includingPropertiesForKeys:(NSArray *)keys
                                   options:(NSDirectoryEnumerationOptions)options
                              errorHandler:(BOOL (^)(NSURL *url, NSError *error))handler;
- (NSDirectoryEnumerator *)enumeratorAtPath:(NSString *)path;
- (NSArray *)subpathsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (NSArray *)subpathsAtPath:(NSString *)path;
- (NSArray *)contentsOfDirectoryAtURL:(NSURL *)url
           includingPropertiesForKeys:(NSArray *)keys
                              options:(NSDirectoryEnumerationOptions)options
                                error:(NSError **)error;
@end
// FileOperations.m
@interface NSFileManager (Attributes)
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)path error:(NSError **)error;
- (BOOL)setAttributes:(NSDictionary *)attributes ofItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)createFileAtPath:(NSString *)path contents:(NSData *)data attributes:(NSDictionary *)attributes;
@end
@interface NSFileManager (Operations)
- (BOOL)copyItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)moveItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)linkItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)target error:(NSError **)error;
- (NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)contentsEqualAtPath:(NSString *)left andPath:(NSString *)right;
- (BOOL)copyItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (BOOL)moveItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (BOOL)linkItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (BOOL)removeItemAtURL:(NSURL *)url error:(NSError **)error;
- (BOOL)createSymbolicLinkAtURL:(NSURL *)url withDestinationURL:(NSURL *)target error:(NSError **)error;
@end
@interface NSDictionary (NSFileAttributes)
@property(readonly) unsigned long long fileSize;
@property(readonly) NSUInteger filePosixPermissions, fileSystemFileNumber;
@property(readonly) NSInteger fileSystemNumber;
@property(readonly) BOOL fileExtensionHidden, fileIsImmutable, fileIsAppendOnly;
@property(readonly, copy) NSString *fileType, *fileOwnerAccountName, *fileGroupOwnerAccountName;
@property(readonly, copy) NSDate *fileModificationDate, *fileCreationDate;
@property(readonly, copy) NSNumber *fileOwnerAccountID, *fileGroupOwnerAccountID;
@end

EXPORT @interface NSFileHandle : NSObject
+ (instancetype)fileHandleForReadingAtPath:(NSString *)path;
+ (instancetype)fileHandleForWritingAtPath:(NSString *)path;
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)path;
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error;
+ (NSFileHandle *)fileHandleWithStandardInput;
+ (NSFileHandle *)fileHandleWithStandardOutput;
+ (NSFileHandle *)fileHandleWithStandardError;
+ (NSFileHandle *)fileHandleWithNullDevice;
- (instancetype)initWithFileDescriptor:(int)fd;
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)closes;
@property(readonly) int fileDescriptor;
@property(readonly, copy) NSData *availableData;
@property(readonly) unsigned long long offsetInFile;
- (NSData *)readDataToEndOfFile;
- (NSData *)readDataOfLength:(NSUInteger)length;
- (void)writeData:(NSData *)data;
- (unsigned long long)seekToEndOfFile;
- (void)seekToFileOffset:(unsigned long long)offset;
- (void)truncateFileAtOffset:(unsigned long long)offset;
- (void)synchronizeFile;
- (void)closeFile;
@end
EXPORT @interface NSPipe : NSObject
+ (NSPipe *)pipe;
@property(readonly, retain) NSFileHandle *fileHandleForReading, *fileHandleForWriting;
@end

typedef enum : NSInteger {
    NSTaskTerminationReasonExit = 1,
    NSTaskTerminationReasonUncaughtSignal = 2,
} NSTaskTerminationReason;
extern EXPORT NSString *const NSTaskDidTerminateNotification;
EXPORT @interface NSTask : NSObject
+ (NSTask *)launchedTaskWithLaunchPath:(NSString *)path arguments:(NSArray *)arguments;
+ (NSTask *)launchedTaskWithExecutableURL:(NSURL *)url
                                arguments:(NSArray *)arguments
                                    error:(NSError **)error
                       terminationHandler:(void (^)(NSTask *task))handler;
@property(copy) NSURL *executableURL, *currentDirectoryURL;
@property(copy) NSString *launchPath, *currentDirectoryPath;
@property(copy) NSArray *arguments;
@property(copy) NSDictionary *environment;
@property(retain) id standardInput, standardOutput, standardError; // a pipe or a file handle
@property(copy) void (^terminationHandler)(NSTask *task);
@property(readonly, getter=isRunning) BOOL running;
@property(readonly) int processIdentifier, terminationStatus;
@property(readonly) NSTaskTerminationReason terminationReason;
- (void)launch;
- (BOOL)launchAndReturnError:(NSError **)error;
- (void)waitUntilExit;
- (void)interrupt;
- (void)terminate;
- (BOOL)suspend;
- (BOOL)resume;
@end

typedef enum : NSUInteger {
    NSPropertyListXMLFormat_v1_0 = 100,
    NSPropertyListBinaryFormat_v1_0 = 200,
} NSPropertyListFormat;
EXPORT @interface NSPropertyListSerialization : NSObject
+ (NSData *)dataWithPropertyList:(id)list
                          format:(NSPropertyListFormat)format
                         options:(NSUInteger)options
                           error:(NSError **)error;
+ (id)propertyListWithData:(NSData *)data
                   options:(NSUInteger)options
                    format:(NSPropertyListFormat *)format
                     error:(NSError **)error;
@end

// ---- Layout ----

typedef enum : NSInteger {
    NSLayoutAttributeNotAnAttribute, NSLayoutAttributeLeft, NSLayoutAttributeRight,
    NSLayoutAttributeTop, NSLayoutAttributeBottom, NSLayoutAttributeLeading, NSLayoutAttributeTrailing,
    NSLayoutAttributeWidth, NSLayoutAttributeHeight, NSLayoutAttributeCenterX, NSLayoutAttributeCenterY
} NSLayoutAttribute;

EXPORT @interface NSLayoutConstraint : NSObject
@property(readonly, weak) id firstItem, secondItem;
@property(readonly) NSLayoutAttribute firstAttribute, secondAttribute;
@property(nonatomic) double constant;
@property(nonatomic, getter=isActive) BOOL active;
+ (void)activateConstraints:(NSArray *)constraints;
+ (void)deactivateConstraints:(NSArray *)constraints;
@end
EXPORT @interface NSLayoutAnchor : NSObject
- (instancetype)initWithItem:(id)item attribute:(NSLayoutAttribute)attribute;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(double)constant;
@end
EXPORT @interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end
EXPORT @interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end
EXPORT @interface NSLayoutDimension : NSLayoutAnchor
- (NSLayoutConstraint *)constraintEqualToConstant:(double)constant;
@end

// ---- Messages as objects ----

EXPORT @interface NSMethodSignature : NSObject
+ (NSMethodSignature *)signatureWithObjCTypes:(const char *)types;
@property(readonly) NSUInteger numberOfArguments;
- (const char *)getArgumentTypeAtIndex:(NSUInteger)index;
@property(readonly) NSUInteger frameLength;
- (BOOL)isOneway;
@property(readonly) const char *methodReturnType;
@property(readonly) NSUInteger methodReturnLength;
@end

EXPORT @interface NSInvocation : NSObject
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)signature;
@property(readonly, retain) NSMethodSignature *methodSignature;
- (void)retainArguments;
@property(readonly) BOOL argumentsRetained;
@property(assign) id target;
@property SEL selector;
- (void)getReturnValue:(void *)location;
- (void)setReturnValue:(void *)location;
- (void)getArgument:(void *)location atIndex:(NSInteger)index;
- (void)setArgument:(void *)location atIndex:(NSInteger)index;
- (void)invoke;
- (void)invokeWithTarget:(id)target;
- (void)invokeUsingIMP:(IMP)function;
@end

@interface NSObject (Invocations)
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector;
+ (NSMethodSignature *)instanceMethodSignatureForSelector:(SEL)selector;
- (void)forwardInvocation:(NSInvocation *)invocation;
@end

EXPORT __attribute__((objc_root_class)) @interface NSProxy <NSObject> {
    Class isa;
}
+ (id)alloc;
+ (Class)class;
+ (BOOL)respondsToSelector:(SEL)selector;
- (void)dealloc;
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector;
- (void)forwardInvocation:(NSInvocation *)invocation;
@property(readonly, copy) NSString *description, *debugDescription;
@end

// ---- The process ----

typedef struct { NSInteger majorVersion, minorVersion, patchVersion; } NSOperatingSystemVersion;
extern EXPORT NSString *const NSProcessInfoThermalStateDidChangeNotification, *const NSProcessInfoPowerStateDidChangeNotification;
EXPORT @interface NSProcessInfo : NSObject
+ (NSProcessInfo *)processInfo;
@property(readonly) NSOperatingSystemVersion operatingSystemVersion;
@property(readonly, copy) NSString *operatingSystemVersionString;
- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)version;
@property(readonly) double systemUptime;
@property(readonly, copy) NSArray *arguments;
@property(readonly, copy) NSDictionary *environment;
@property(readonly, copy) NSString *processName;
@property(readonly) NSUInteger processorCount, activeProcessorCount;
@property(readonly) unsigned long long physicalMemory;
@property(readonly, getter=isMacCatalystApp) BOOL macCatalystApp;
@property(readonly, getter=isLowPowerModeEnabled) BOOL lowPowerModeEnabled;
@property(readonly) NSInteger thermalState;
@property(readonly) int processIdentifier;
@end

// ---- Bundles ----

EXPORT @interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
+ (NSBundle *)bundleWithPath:(NSString *)path;
+ (NSBundle *)bundleWithURL:(NSURL *)url;
+ (NSBundle *)bundleForClass:(Class)class;
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier;
+ (NSArray *)allBundles;
+ (NSArray *)allFrameworks;
- (instancetype)initWithPath:(NSString *)path;
- (instancetype)initWithURL:(NSURL *)url;
@property(readonly, copy) NSString *bundlePath, *executablePath, *resourcePath, *privateFrameworksPath, *sharedFrameworksPath,
    *builtInPlugInsPath;
@property(readonly, copy) NSURL *bundleURL, *executableURL, *resourceURL, *privateFrameworksURL, *sharedFrameworksURL,
    *builtInPlugInsURL;
@property(readonly, copy) NSString *bundleIdentifier, *developmentLocalization;
@property(readonly, copy) NSDictionary *infoDictionary, *localizedInfoDictionary;
@property(readonly, copy) NSArray *localizations, *preferredLocalizations;
@property(readonly) Class principalClass;
@property(readonly, getter=isLoaded) BOOL loaded;
- (id)objectForInfoDictionaryKey:(NSString *)key;
- (BOOL)load;
- (BOOL)loadAndReturnError:(NSError **)error;
- (BOOL)unload;
- (Class)classNamed:(NSString *)name;
- (NSString *)pathForAuxiliaryExecutable:(NSString *)name;
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)type;
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)type inDirectory:(NSString *)subfolder;
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)type
                  inDirectory:(NSString *)subfolder
              forLocalization:(NSString *)language;
- (NSArray *)pathsForResourcesOfType:(NSString *)type inDirectory:(NSString *)subfolder;
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)extension;
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)extension subdirectory:(NSString *)subfolder;
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table;
@end
NSArray *idunn_languages(void); // the user's, the best one first
extern EXPORT NSString *const NSBundleDidLoadNotification, *const NSLoadedClasses;

// ---- Languages ----

EXPORT @interface NSLocale : NSObject <NSCopying>
@property(class, readonly, copy) NSLocale *currentLocale, *autoupdatingCurrentLocale, *systemLocale;
@property(class, readonly, copy) NSArray *preferredLanguages;
@property(readonly, copy) NSString *localeIdentifier, *languageCode, *scriptCode, *countryCode, *regionCode, *variantCode;
@property(readonly, copy) NSString *decimalSeparator, *groupingSeparator, *currencyCode, *currencySymbol;
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier;
- (instancetype)initWithLocaleIdentifier:(NSString *)identifier;
- (id)objectForKey:(NSString *)key;
- (NSString *)displayNameForKey:(NSString *)key value:(id)value;
+ (NSDictionary *)componentsFromLocaleIdentifier:(NSString *)identifier;
+ (NSString *)localeIdentifierFromComponents:(NSDictionary *)components;
@end
extern EXPORT NSString *const NSLocaleIdentifier, *const NSLocaleLanguageCode, *const NSLocaleScriptCode, *const NSLocaleCountryCode;
extern EXPORT NSString *const NSLocaleVariantCode, *const NSLocaleDecimalSeparator, *const NSLocaleGroupingSeparator;
extern EXPORT NSString *const NSLocaleCurrencySymbol, *const NSLocaleCurrencyCode;

EXPORT @interface NSScanner : NSObject <NSCopying>
@property(readonly, copy) NSString *string;
@property NSUInteger scanLocation;
@property(copy) NSCharacterSet *charactersToBeSkipped;
@property BOOL caseSensitive;
@property(retain) id locale;
@property(getter=isAtEnd, readonly) BOOL atEnd;
+ (instancetype)scannerWithString:(NSString *)string;
+ (id)localizedScannerWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string;
- (BOOL)scanString:(NSString *)string intoString:(NSString **)result;
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString **)result;
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result;
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result;
- (BOOL)scanInt:(int *)result;
- (BOOL)scanInteger:(NSInteger *)result;
- (BOOL)scanLongLong:(long long *)result;
- (BOOL)scanUnsignedLongLong:(unsigned long long *)result;
- (BOOL)scanHexInt:(unsigned *)result;
- (BOOL)scanHexLongLong:(unsigned long long *)result;
- (BOOL)scanFloat:(float *)result;
- (BOOL)scanDouble:(double *)result;
@end

// ---- Dates as people read them ----

typedef enum : NSInteger {
    NSTimeZoneNameStyleStandard,
    NSTimeZoneNameStyleShortStandard,
    NSTimeZoneNameStyleDaylightSaving,
    NSTimeZoneNameStyleShortDaylightSaving,
    NSTimeZoneNameStyleGeneric,
    NSTimeZoneNameStyleShortGeneric
} NSTimeZoneNameStyle;
EXPORT @interface NSTimeZone : NSObject <NSCopying>
@property(class, readonly, copy) NSTimeZone *systemTimeZone, *localTimeZone;
@property(class, copy) NSTimeZone *defaultTimeZone;
@property(class, readonly, copy) NSArray *knownTimeZoneNames;
@property(class, copy) NSDictionary *abbreviationDictionary;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSData *data;
@property(readonly) NSInteger secondsFromGMT;
@property(readonly, copy) NSString *abbreviation;
@property(getter=isDaylightSavingTime, readonly) BOOL daylightSavingTime;
@property(readonly) NSTimeInterval daylightSavingTimeOffset;
@property(readonly, copy) NSDate *nextDaylightSavingTimeTransition;
+ (void)resetSystemTimeZone;
+ (instancetype)timeZoneWithName:(NSString *)name;
+ (instancetype)timeZoneWithName:(NSString *)name data:(NSData *)data;
+ (instancetype)timeZoneForSecondsFromGMT:(NSInteger)seconds;
+ (instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation;
- (instancetype)initWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name data:(NSData *)data;
- (NSInteger)secondsFromGMTForDate:(NSDate *)date;
- (NSString *)abbreviationForDate:(NSDate *)date;
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)date;
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)date;
- (NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)date;
- (NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(NSLocale *)locale;
- (BOOL)isEqualToTimeZone:(NSTimeZone *)other;
@end

typedef enum : NSUInteger {
    NSCalendarUnitEra = 1 << 1,
    NSCalendarUnitYear = 1 << 2,
    NSCalendarUnitMonth = 1 << 3,
    NSCalendarUnitDay = 1 << 4,
    NSCalendarUnitHour = 1 << 5,
    NSCalendarUnitMinute = 1 << 6,
    NSCalendarUnitSecond = 1 << 7,
    NSCalendarUnitWeekday = 1 << 9,
    NSCalendarUnitWeekdayOrdinal = 1 << 10,
    NSCalendarUnitQuarter = 1 << 11,
    NSCalendarUnitWeekOfMonth = 1 << 12,
    NSCalendarUnitWeekOfYear = 1 << 13,
    NSCalendarUnitYearForWeekOfYear = 1 << 14,
    NSCalendarUnitNanosecond = 1 << 15,
    NSCalendarUnitCalendar = 1 << 20,
    NSCalendarUnitTimeZone = 1 << 21
} NSCalendarUnit;
typedef enum : NSUInteger { NSCalendarWrapComponents = 1 } NSCalendarOptions;
enum : NSInteger { NSDateComponentUndefined = __LONG_MAX__ };
extern EXPORT NSString *const NSCalendarIdentifierGregorian, *const NSCalendarIdentifierISO8601;
extern EXPORT NSString *const NSCalendarIdentifierBuddhist, *const NSCalendarIdentifierChinese, *const NSCalendarIdentifierCoptic,
    *const NSCalendarIdentifierEthiopicAmeteAlem, *const NSCalendarIdentifierEthiopicAmeteMihret, *const NSCalendarIdentifierHebrew,
    *const NSCalendarIdentifierIndian, *const NSCalendarIdentifierIslamic, *const NSCalendarIdentifierIslamicCivil,
    *const NSCalendarIdentifierIslamicTabular, *const NSCalendarIdentifierIslamicUmmAlQura, *const NSCalendarIdentifierJapanese,
    *const NSCalendarIdentifierPersian, *const NSCalendarIdentifierRepublicOfChina;
@class NSCalendar;
EXPORT @interface NSDateComponents : NSObject <NSCopying>
@property(copy) NSCalendar *calendar;
@property(copy) NSTimeZone *timeZone;
@property NSInteger era, year, month, day, hour, minute, second, nanosecond, weekday, weekdayOrdinal, quarter;
@property NSInteger weekOfMonth, weekOfYear, yearForWeekOfYear;
@property(getter=isLeapMonth) BOOL leapMonth;
@property(readonly, copy) NSDate *date;
@property(getter=isValidDate, readonly) BOOL validDate;
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar;
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit;
- (NSInteger)valueForComponent:(NSCalendarUnit)unit;
@end
EXPORT @interface NSCalendar : NSObject <NSCopying>
@property(class, readonly, copy) NSCalendar *currentCalendar, *autoupdatingCurrentCalendar;
@property(readonly, copy) NSString *calendarIdentifier;
@property(copy) NSLocale *locale;
@property(copy) NSTimeZone *timeZone;
@property(nonatomic) NSUInteger firstWeekday, minimumDaysInFirstWeek;
@property(readonly, copy) NSArray *eraSymbols, *longEraSymbols, *monthSymbols, *shortMonthSymbols, *veryShortMonthSymbols;
@property(readonly, copy) NSArray *standaloneMonthSymbols, *shortStandaloneMonthSymbols, *veryShortStandaloneMonthSymbols;
@property(readonly, copy) NSArray *weekdaySymbols, *shortWeekdaySymbols, *veryShortWeekdaySymbols;
@property(readonly, copy) NSArray *standaloneWeekdaySymbols, *shortStandaloneWeekdaySymbols, *veryShortStandaloneWeekdaySymbols;
@property(readonly, copy) NSArray *quarterSymbols, *shortQuarterSymbols, *standaloneQuarterSymbols, *shortStandaloneQuarterSymbols;
@property(readonly, copy) NSString *AMSymbol, *PMSymbol;
+ (id)calendarWithIdentifier:(NSString *)identifier;
- (id)initWithCalendarIdentifier:(NSString *)identifier;
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)date;
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)zone fromDate:(NSDate *)date;
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date;
- (NSDate *)dateFromComponents:(NSDateComponents *)components;
- (NSDate *)dateWithEra:(NSInteger)era
                   year:(NSInteger)year
                  month:(NSInteger)month
                    day:(NSInteger)day
                   hour:(NSInteger)hour
                 minute:(NSInteger)minute
                 second:(NSInteger)second
             nanosecond:(NSInteger)nanosecond;
- (NSDate *)dateByAddingComponents:(NSDateComponents *)components toDate:(NSDate *)date options:(NSCalendarOptions)options;
- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSCalendarOptions)options;
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)start toDate:(NSDate *)end options:(NSCalendarOptions)options;
- (NSDateComponents *)components:(NSCalendarUnit)units
              fromDateComponents:(NSDateComponents *)start
                toDateComponents:(NSDateComponents *)end
                         options:(NSCalendarOptions)options;
- (BOOL)rangeOfUnit:(NSCalendarUnit)unit startDate:(NSDate **)start interval:(NSTimeInterval *)interval forDate:(NSDate *)date;
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (NSDate *)startOfDayForDate:(NSDate *)date;
- (NSComparisonResult)compareDate:(NSDate *)date toDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date equalToDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date inSameDayAsDate:(NSDate *)other;
- (BOOL)isDateInToday:(NSDate *)date;
- (BOOL)isDateInYesterday:(NSDate *)date;
- (BOOL)isDateInTomorrow:(NSDate *)date;
- (NSDate *)dateBySettingHour:(NSInteger)hour minute:(NSInteger)minute second:(NSInteger)second ofDate:(NSDate *)date options:(NSCalendarOptions)options;
@end

EXPORT @interface NSFormatter : NSObject <NSCopying>
- (NSString *)stringForObjectValue:(id)object;
- (NSString *)editingStringForObjectValue:(id)object;
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error;
@end
typedef enum : NSUInteger {
    NSDateFormatterNoStyle,
    NSDateFormatterShortStyle,
    NSDateFormatterMediumStyle,
    NSDateFormatterLongStyle,
    NSDateFormatterFullStyle
} NSDateFormatterStyle;
typedef enum : NSUInteger { NSDateFormatterBehavior10_4 = 1040 } NSDateFormatterBehavior;
EXPORT @interface NSDateFormatter : NSFormatter
@property(copy) NSString *dateFormat;
@property(nonatomic) NSDateFormatterStyle dateStyle, timeStyle;
@property(copy) NSLocale *locale;
@property(copy) NSTimeZone *timeZone;
@property(copy) NSCalendar *calendar;
@property(copy) NSDate *twoDigitStartDate, *defaultDate;
@property(getter=isLenient) BOOL lenient;
@property NSDateFormatterBehavior formatterBehavior;
@property(copy) NSString *AMSymbol, *PMSymbol;
@property(readonly, copy) NSArray *eraSymbols, *longEraSymbols, *monthSymbols, *shortMonthSymbols, *veryShortMonthSymbols;
@property(readonly, copy) NSArray *standaloneMonthSymbols, *shortStandaloneMonthSymbols, *veryShortStandaloneMonthSymbols;
@property(readonly, copy) NSArray *weekdaySymbols, *shortWeekdaySymbols, *veryShortWeekdaySymbols;
@property(readonly, copy) NSArray *standaloneWeekdaySymbols, *shortStandaloneWeekdaySymbols, *veryShortStandaloneWeekdaySymbols;
@property(readonly, copy) NSArray *quarterSymbols, *shortQuarterSymbols, *standaloneQuarterSymbols, *shortStandaloneQuarterSymbols;
- (NSString *)stringFromDate:(NSDate *)date;
- (NSDate *)dateFromString:(NSString *)string;
+ (NSString *)localizedStringFromDate:(NSDate *)date dateStyle:(NSDateFormatterStyle)date_style timeStyle:(NSDateFormatterStyle)time_style;
@end
typedef enum : NSUInteger {
    NSISO8601DateFormatWithYear = 1 << 0,
    NSISO8601DateFormatWithMonth = 1 << 1,
    NSISO8601DateFormatWithWeekOfYear = 1 << 2,
    NSISO8601DateFormatWithDay = 1 << 4,
    NSISO8601DateFormatWithTime = 1 << 5,
    NSISO8601DateFormatWithTimeZone = 1 << 6,
    NSISO8601DateFormatWithSpaceBetweenDateAndTime = 1 << 7,
    NSISO8601DateFormatWithDashSeparatorInDate = 1 << 8,
    NSISO8601DateFormatWithColonSeparatorInTime = 1 << 9,
    NSISO8601DateFormatWithColonSeparatorInTimeZone = 1 << 10,
    NSISO8601DateFormatWithFractionalSeconds = 1 << 11,
    NSISO8601DateFormatWithFullDate = 0x113,
    NSISO8601DateFormatWithFullTime = 0x660,
    NSISO8601DateFormatWithInternetDateTime = 0x773
} NSISO8601DateFormatOptions;
EXPORT @interface NSISO8601DateFormatter : NSFormatter
@property(copy) NSTimeZone *timeZone;
@property NSISO8601DateFormatOptions formatOptions;
- (NSString *)stringFromDate:(NSDate *)date;
- (NSDate *)dateFromString:(NSString *)string;
+ (NSString *)stringFromDate:(NSDate *)date timeZone:(NSTimeZone *)zone formatOptions:(NSISO8601DateFormatOptions)options;
@end

typedef enum : NSUInteger {
    NSNumberFormatterNoStyle = 0,
    NSNumberFormatterDecimalStyle = 1,
    NSNumberFormatterCurrencyStyle = 2,
    NSNumberFormatterPercentStyle = 3,
    NSNumberFormatterScientificStyle = 4,
    NSNumberFormatterSpellOutStyle = 5,
    NSNumberFormatterOrdinalStyle = 6,
    NSNumberFormatterCurrencyISOCodeStyle = 8,
    NSNumberFormatterCurrencyPluralStyle = 9,
    NSNumberFormatterCurrencyAccountingStyle = 10
} NSNumberFormatterStyle;
typedef enum : NSUInteger {
    NSNumberFormatterRoundCeiling,
    NSNumberFormatterRoundFloor,
    NSNumberFormatterRoundDown,
    NSNumberFormatterRoundUp,
    NSNumberFormatterRoundHalfEven,
    NSNumberFormatterRoundHalfDown,
    NSNumberFormatterRoundHalfUp
} NSNumberFormatterRoundingMode;
typedef enum : NSUInteger { NSNumberFormatterBehavior10_4 = 1040 } NSNumberFormatterBehavior;
EXPORT @interface NSNumberFormatter : NSFormatter
@property(nonatomic) NSNumberFormatterStyle numberStyle;
@property NSNumberFormatterBehavior formatterBehavior;
@property(copy) NSLocale *locale;
@property NSUInteger minimumIntegerDigits, maximumIntegerDigits, minimumFractionDigits, maximumFractionDigits;
@property NSUInteger minimumSignificantDigits, maximumSignificantDigits, groupingSize, secondaryGroupingSize;
@property NSNumberFormatterRoundingMode roundingMode;
@property BOOL usesGroupingSeparator, usesSignificantDigits, alwaysShowsDecimalSeparator, generatesDecimalNumbers, allowsFloats;
@property(getter=isLenient) BOOL lenient;
@property(copy) NSNumber *multiplier, *minimum, *maximum;
@property(copy) NSString *decimalSeparator, *groupingSeparator, *currencyDecimalSeparator, *currencyGroupingSeparator;
@property(copy) NSString *percentSymbol, *minusSign, *plusSign, *exponentSymbol, *zeroSymbol, *nilSymbol;
@property(copy) NSString *notANumberSymbol, *positiveInfinitySymbol, *negativeInfinitySymbol;
@property(copy) NSString *currencyCode, *currencySymbol, *internationalCurrencySymbol;
@property(copy) NSString *positivePrefix, *positiveSuffix, *negativePrefix, *negativeSuffix;
- (NSString *)stringFromNumber:(NSNumber *)number;
- (NSNumber *)numberFromString:(NSString *)string;
+ (NSString *)localizedStringFromNumber:(NSNumber *)number numberStyle:(NSNumberFormatterStyle)style;
@end

typedef enum : NSUInteger {
    NSByteCountFormatterUseDefault = 0,
    NSByteCountFormatterUseBytes = 1 << 0,
    NSByteCountFormatterUseKB = 1 << 1,
    NSByteCountFormatterUseMB = 1 << 2,
    NSByteCountFormatterUseGB = 1 << 3,
    NSByteCountFormatterUseTB = 1 << 4,
    NSByteCountFormatterUsePB = 1 << 5,
    NSByteCountFormatterUseEB = 1 << 6,
    NSByteCountFormatterUseZB = 1 << 7,
    NSByteCountFormatterUseYBOrHigher = 0xff << 8,
    NSByteCountFormatterUseAll = 0xffff
} NSByteCountFormatterUnits;
typedef enum : NSInteger {
    NSByteCountFormatterCountStyleFile,
    NSByteCountFormatterCountStyleMemory,
    NSByteCountFormatterCountStyleDecimal,
    NSByteCountFormatterCountStyleBinary
} NSByteCountFormatterCountStyle;
EXPORT @interface NSByteCountFormatter : NSFormatter
+ (NSString *)stringFromByteCount:(long long)count countStyle:(NSByteCountFormatterCountStyle)style;
- (NSString *)stringFromByteCount:(long long)count;
@property NSByteCountFormatterUnits allowedUnits;
@property NSByteCountFormatterCountStyle countStyle;
@property BOOL allowsNonnumericFormatting, includesUnit, includesCount, includesActualByteCount, zeroPadsFractionDigits;
@property(getter=isAdaptive) BOOL adaptive;
@property NSInteger formattingContext;
@end

// ---- Text with attributes ----

typedef enum : NSUInteger {
    NSAttributedStringEnumerationReverse = 1 << 1,
    NSAttributedStringEnumerationLongestEffectiveRangeNotRequired = 1 << 20
} NSAttributedStringEnumerationOptions;
EXPORT @interface NSAttributedString : NSObject <NSCopying, NSMutableCopying>
@property(readonly, copy) NSString *string;
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range;
@property(readonly) NSUInteger length;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary *)attributes;
- (instancetype)initWithAttributedString:(NSAttributedString *)other;
- (id)attribute:(NSString *)name atIndex:(NSUInteger)index effectiveRange:(NSRange *)range;
- (NSDictionary *)attributesAtIndex:(NSUInteger)index longestEffectiveRange:(NSRange *)range inRange:(NSRange)limit;
- (id)attribute:(NSString *)name atIndex:(NSUInteger)index longestEffectiveRange:(NSRange *)range inRange:(NSRange)limit;
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range;
- (BOOL)isEqualToAttributedString:(NSAttributedString *)other;
- (void)enumerateAttributesInRange:(NSRange)range
                           options:(NSAttributedStringEnumerationOptions)options
                        usingBlock:(void (^)(NSDictionary *attributes, NSRange range, BOOL *stop))block;
- (void)enumerateAttribute:(NSString *)name
                   inRange:(NSRange)range
                   options:(NSAttributedStringEnumerationOptions)options
                usingBlock:(void (^)(id value, NSRange range, BOOL *stop))block;
@end
EXPORT @interface NSMutableAttributedString : NSAttributedString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range;
@property(readonly, retain) NSMutableString *mutableString;
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range;
- (void)addAttributes:(NSDictionary *)attributes range:(NSRange)range;
- (void)removeAttribute:(NSString *)name range:(NSRange)range;
- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)string;
- (void)insertAttributedString:(NSAttributedString *)string atIndex:(NSUInteger)index;
- (void)appendAttributedString:(NSAttributedString *)string;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)setAttributedString:(NSAttributedString *)string;
- (void)beginEditing;
- (void)endEditing;
@end

// ---- Notifications ----

EXPORT @interface NSNotification : NSObject <NSCopying>
@property(readonly, copy) NSString *name;
@property(readonly, retain) id object;
@property(readonly, copy) NSDictionary *userInfo;
+ (instancetype)notificationWithName:(NSString *)name object:(id)object;
+ (instancetype)notificationWithName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info;
- (instancetype)initWithName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info;
@end
EXPORT @interface NSNotificationCenter : NSObject
+ (NSNotificationCenter *)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)selector name:(NSString *)name object:(id)object;
- (id)addObserverForName:(NSString *)name object:(id)object queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *notification))block;
- (void)removeObserver:(id)observer;
- (void)removeObserver:(id)observer name:(NSString *)name object:(id)object;
- (void)postNotification:(NSNotification *)notification;
- (void)postNotificationName:(NSString *)name object:(id)object;
- (void)postNotificationName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info;
@end

// ---- Streams ----

typedef enum : NSUInteger {
    NSStreamStatusNotOpen,
    NSStreamStatusOpening,
    NSStreamStatusOpen,
    NSStreamStatusReading,
    NSStreamStatusWriting,
    NSStreamStatusAtEnd,
    NSStreamStatusClosed,
    NSStreamStatusError
} NSStreamStatus;
EXPORT @interface NSStream : NSObject
@property(readonly) NSStreamStatus streamStatus;
@property(readonly, copy) NSError *streamError;
- (void)open;
- (void)close;
@end
EXPORT @interface NSInputStream : NSStream
@property(readonly) BOOL hasBytesAvailable;
+ (instancetype)inputStreamWithData:(NSData *)data;
+ (instancetype)inputStreamWithFileAtPath:(NSString *)path;
+ (instancetype)inputStreamWithURL:(NSURL *)url;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithFileAtPath:(NSString *)path;
- (instancetype)initWithURL:(NSURL *)url;
- (NSInteger)read:(unsigned char *)buffer maxLength:(NSUInteger)length;
- (BOOL)getBuffer:(unsigned char **)buffer length:(NSUInteger *)length;
@end

// ---- JSON ----

EXPORT @interface NSJSONSerialization : NSObject
+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)options error:(NSError **)error;
+ (NSData *)dataWithJSONObject:(id)object options:(NSUInteger)options error:(NSError **)error;
+ (BOOL)isValidJSONObject:(id)object;
@end

// ---- XML ----

extern EXPORT NSString *const NSXMLParserErrorDomain;
// Those that ours gives, with the numbers of libxml2's xmlerror.h.
typedef enum : NSInteger {
    NSXMLParserDocumentStartError = 3,
    NSXMLParserEmptyDocumentError = 4,
    NSXMLParserPrematureDocumentEndError = 5,
    NSXMLParserInvalidHexCharacterRefError = 6,
    NSXMLParserInvalidDecimalCharacterRefError = 7,
    NSXMLParserInvalidCharacterRefError = 8,
    NSXMLParserInvalidCharacterError = 9,
    NSXMLParserCharacterRefAtEOFError = 10,
    NSXMLParserEntityReferenceWithoutNameError = 22,
    NSXMLParserEntityReferenceMissingSemiError = 23,
    NSXMLParserParsedEntityRefNoNameError = 24,
    NSXMLParserParsedEntityRefMissingSemiError = 25,
    NSXMLParserUndeclaredEntityError = 26,
    NSXMLParserUnparsedEntityError = 28,
    NSXMLParserEntityIsExternalError = 29,
    NSXMLParserEncodingNotSupportedError = 32,
    NSXMLParserEntityNotFinishedError = 37,
    NSXMLParserLessThanSymbolInAttributeError = 38,
    NSXMLParserAttributeNotStartedError = 39,
    NSXMLParserAttributeNotFinishedError = 40,
    NSXMLParserAttributeHasNoValueError = 41,
    NSXMLParserAttributeRedefinedError = 42,
    NSXMLParserLiteralNotStartedError = 43,
    NSXMLParserLiteralNotFinishedError = 44,
    NSXMLParserCommentNotFinishedError = 45,
    NSXMLParserProcessingInstructionNotStartedError = 46,
    NSXMLParserProcessingInstructionNotFinishedError = 47,
    NSXMLParserNotationNotStartedError = 48,
    NSXMLParserNotationNotFinishedError = 49,
    NSXMLParserAttributeListNotStartedError = 50,
    NSXMLParserAttributeListNotFinishedError = 51,
    NSXMLParserMixedContentDeclNotFinishedError = 53,
    NSXMLParserElementContentDeclNotStartedError = 54,
    NSXMLParserElementContentDeclNotFinishedError = 55,
    NSXMLParserXMLDeclNotStartedError = 56,
    NSXMLParserXMLDeclNotFinishedError = 57,
    NSXMLParserDOCTYPEDeclNotFinishedError = 61,
    NSXMLParserMisplacedCDATAEndStringError = 62,
    NSXMLParserCDATANotFinishedError = 63,
    NSXMLParserMisplacedXMLDeclarationError = 64,
    NSXMLParserSpaceRequiredError = 65,
    NSXMLParserSeparatorRequiredError = 66,
    NSXMLParserNMTOKENRequiredError = 67,
    NSXMLParserNameRequiredError = 68,
    NSXMLParserURIRequiredError = 70,
    NSXMLParserPublicIdentifierRequiredError = 71,
    NSXMLParserGTRequiredError = 73,
    NSXMLParserTagNameMismatchError = 76,
    NSXMLParserUnfinishedTagError = 77,
    NSXMLParserStandaloneValueError = 78,
    NSXMLParserInvalidEncodingNameError = 79,
    NSXMLParserCommentContainsDoubleHyphenError = 80,
    NSXMLParserInvalidEncodingError = 81,
    NSXMLParserEntityValueRequiredError = 84,
    NSXMLParserNotWellBalancedError = 85,
    NSXMLParserExtraContentError = 86,
    NSXMLParserParsedEntityRefInInternalError = 88,
    NSXMLParserEntityRefLoopError = 89,
    NSXMLParserDelegateAbortedParseError = 512
} NSXMLParserError;
typedef enum : NSUInteger {
    NSXMLParserResolveExternalEntitiesNever,
    NSXMLParserResolveExternalEntitiesNoNetwork,
    NSXMLParserResolveExternalEntitiesSameOriginOnly,
    NSXMLParserResolveExternalEntitiesAlways
} NSXMLParserExternalEntityResolvingPolicy;
@class NSXMLParser;
@protocol NSXMLParserDelegate <NSObject>
@optional
- (void)parserDidStartDocument:(NSXMLParser *)parser;
- (void)parserDidEndDocument:(NSXMLParser *)parser;
- (void)parser:(NSXMLParser *)parser foundNotationDeclarationWithName:(NSString *)name publicID:(NSString *)public_id systemID:(NSString *)system_id;
- (void)parser:(NSXMLParser *)parser
    foundUnparsedEntityDeclarationWithName:(NSString *)name
                                  publicID:(NSString *)public_id
                                  systemID:(NSString *)system_id
                              notationName:(NSString *)notation;
- (void)parser:(NSXMLParser *)parser
    foundAttributeDeclarationWithName:(NSString *)name
                           forElement:(NSString *)element
                                 type:(NSString *)type
                         defaultValue:(NSString *)value;
- (void)parser:(NSXMLParser *)parser foundElementDeclarationWithName:(NSString *)name model:(NSString *)model;
- (void)parser:(NSXMLParser *)parser foundInternalEntityDeclarationWithName:(NSString *)name value:(NSString *)value;
- (void)parser:(NSXMLParser *)parser foundExternalEntityDeclarationWithName:(NSString *)name publicID:(NSString *)public_id systemID:(NSString *)system_id;
- (void)parser:(NSXMLParser *)parser
    didStartElement:(NSString *)name
       namespaceURI:(NSString *)address
      qualifiedName:(NSString *)qualified
         attributes:(NSDictionary *)attributes;
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)address qualifiedName:(NSString *)qualified;
- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)address;
- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix;
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string;
- (void)parser:(NSXMLParser *)parser foundIgnorableWhitespace:(NSString *)string;
- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(NSString *)data;
- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment;
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)block;
- (NSData *)parser:(NSXMLParser *)parser resolveExternalEntityName:(NSString *)name systemID:(NSString *)system_id;
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)error;
- (void)parser:(NSXMLParser *)parser validationErrorOccurred:(NSError *)error;
@end
EXPORT @interface NSXMLParser : NSObject
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithData:(NSData *)data;
@property(weak) id<NSXMLParserDelegate> delegate;
@property BOOL shouldProcessNamespaces, shouldReportNamespacePrefixes, shouldResolveExternalEntities;
@property NSXMLParserExternalEntityResolvingPolicy externalEntityResolvingPolicy;
@property(copy) NSSet *allowedExternalEntityURLs;
- (BOOL)parse;
- (void)abortParsing;
@property(readonly, copy) NSError *parserError;
@property(readonly, copy) NSString *publicID, *systemID;
@property(readonly) NSInteger lineNumber, columnNumber;
@end

// ---- Indexes ----

EXPORT @interface NSIndexSet : NSObject <NSCopying, NSMutableCopying>
@property(readonly) NSUInteger count, firstIndex, lastIndex;
+ (instancetype)indexSet;
+ (instancetype)indexSetWithIndex:(NSUInteger)index;
+ (instancetype)indexSetWithIndexesInRange:(NSRange)range;
- (instancetype)initWithIndex:(NSUInteger)index;
- (instancetype)initWithIndexesInRange:(NSRange)range;
- (instancetype)initWithIndexSet:(NSIndexSet *)other;
- (BOOL)isEqualToIndexSet:(NSIndexSet *)other;
- (NSUInteger)countOfIndexesInRange:(NSRange)range;
- (NSUInteger)indexGreaterThanOrEqualToIndex:(NSUInteger)index;
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)index;
- (NSUInteger)indexLessThanOrEqualToIndex:(NSUInteger)index;
- (NSUInteger)indexLessThanIndex:(NSUInteger)index;
- (BOOL)containsIndex:(NSUInteger)index;
- (BOOL)containsIndexesInRange:(NSRange)range;
- (BOOL)containsIndexes:(NSIndexSet *)other;
- (BOOL)intersectsIndexesInRange:(NSRange)range;
- (NSUInteger)getIndexes:(NSUInteger *)buffer maxCount:(NSUInteger)size inIndexRange:(NSRange *)range;
- (void)enumerateRangesInRange:(NSRange)range options:(NSUInteger)options usingBlock:(void (^)(NSRange range, BOOL *stop))block;
- (void)enumerateRangesWithOptions:(NSUInteger)options usingBlock:(void (^)(NSRange range, BOOL *stop))block;
- (void)enumerateRangesUsingBlock:(void (^)(NSRange range, BOOL *stop))block;
- (void)enumerateIndexesInRange:(NSRange)range options:(NSUInteger)options usingBlock:(void (^)(NSUInteger index, BOOL *stop))block;
- (void)enumerateIndexesWithOptions:(NSUInteger)options usingBlock:(void (^)(NSUInteger index, BOOL *stop))block;
- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger index, BOOL *stop))block;
- (NSUInteger)indexInRange:(NSRange)range options:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
- (NSUInteger)indexWithOptions:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
- (NSUInteger)indexPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
- (NSIndexSet *)indexesInRange:(NSRange)range options:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
- (NSIndexSet *)indexesWithOptions:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
- (NSIndexSet *)indexesPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test;
@end
EXPORT @interface NSMutableIndexSet : NSIndexSet
- (void)addIndexesInRange:(NSRange)range;
- (void)addIndex:(NSUInteger)index;
- (void)addIndexes:(NSIndexSet *)other;
- (void)removeIndexesInRange:(NSRange)range;
- (void)removeIndex:(NSUInteger)index;
- (void)removeIndexes:(NSIndexSet *)other;
- (void)removeAllIndexes;
- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta;
@end
EXPORT @interface NSIndexPath : NSObject <NSCopying>
@property(readonly) NSUInteger length;
+ (instancetype)indexPathWithIndex:(NSUInteger)index;
+ (instancetype)indexPathWithIndexes:(const NSUInteger[])indexes length:(NSUInteger)length;
- (instancetype)initWithIndex:(NSUInteger)index;
- (instancetype)initWithIndexes:(const NSUInteger[])from length:(NSUInteger)length;
- (NSUInteger)indexAtPosition:(NSUInteger)position;
- (void)getIndexes:(NSUInteger *)buffer range:(NSRange)range;
- (void)getIndexes:(NSUInteger *)buffer;
- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index;
- (NSIndexPath *)indexPathByRemovingLastIndex;
- (NSComparisonResult)compare:(NSIndexPath *)other;
@end

// ---- More about collections ----

EXPORT @interface NSSortDescriptor : NSObject <NSCopying>
@property(readonly, copy) NSString *key;
@property(readonly) BOOL ascending;
@property(readonly) SEL selector;
@property(readonly) NSComparator comparator;
@property(readonly, retain) id reversedSortDescriptor;
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending;
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector;
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)comparator;
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending;
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector;
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)comparator;
- (void)allowEvaluation;
- (NSComparisonResult)compareObject:(id)left toObject:(id)right;
@end
@interface NSArray (Sorting)
@property(readonly) NSData *sortedArrayHint;
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors;
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context;
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context hint:(NSData *)hint;
@end
@interface NSMutableArray (Sorting)
- (void)sortUsingDescriptors:(NSArray *)descriptors;
- (void)sortUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context;
- (void)sortWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator;
@end
@interface NSSet (Sorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors;
@end
@interface NSDictionary (Sorting)
- (NSArray *)keysSortedByValueUsingComparator:(NSComparator)comparator;
- (NSArray *)keysSortedByValueWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator;
- (NSArray *)keysSortedByValueUsingSelector:(SEL)selector;
@end
@interface NSArray (Bridge) // SwiftBridge.m
- (void)getObjects:(__unsafe_unretained id *)objects range:(NSRange)range;
@end
@interface NSArray (Selecting)
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically;
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithContentsOfFile:(NSString *)path;
+ (instancetype)arrayWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)arrayWithContentsOfURL:(NSURL *)url;
+ (instancetype)arrayWithContentsOfFile:(NSString *)path;
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copies;
- (NSString *)descriptionWithLocale:(id)locale;
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level;
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes;
- (id)firstObjectCommonWithArray:(NSArray *)other;
- (NSUInteger)indexOfObject:(id)object inRange:(NSRange)range;
- (NSUInteger)indexOfObjectIdenticalTo:(id)object inRange:(NSRange)range;
- (NSUInteger)indexOfObject:(id)object inSortedRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)compare;
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSUInteger)indexOfObjectWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (void)makeObjectsPerformSelector:(SEL)selector;
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)argument;
@end
@interface NSMutableArray (Replacing)
- (void)exchangeObjectAtIndex:(NSUInteger)first withObjectAtIndex:(NSUInteger)second;
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes;
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes;
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects;
- (void)removeObjectsInRange:(NSRange)range;
- (void)removeObject:(id)object inRange:(NSRange)range;
- (void)removeObjectIdenticalTo:(id)object inRange:(NSRange)range;
- (void)removeObjectsInArray:(NSArray *)other;
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)other;
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)other range:(NSRange)part;
- (void)setArray:(NSArray *)other;
@end
@interface NSSet (Selecting)
- (instancetype)initWithObjects:(id)first, ...;
- (instancetype)initWithSet:(NSSet *)set copyItems:(BOOL)copies;
- (NSString *)descriptionWithLocale:(id)locale;
- (NSSet *)setByAddingObject:(id)object;
- (NSSet *)setByAddingObjectsFromSet:(NSSet *)other;
- (NSSet *)setByAddingObjectsFromArray:(NSArray *)other;
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id object, BOOL *stop))block;
- (void)enumerateObjectsUsingBlock:(void (^)(id object, BOOL *stop))block;
- (NSSet *)objectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id object, BOOL *stop))test;
- (NSSet *)objectsPassingTest:(BOOL (^)(id object, BOOL *stop))test;
- (void)makeObjectsPerformSelector:(SEL)selector;
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)argument;
@end
@interface NSMutableSet (Replacing)
- (void)setSet:(NSSet *)other;
@end
@interface NSDictionary (Selecting)
@property(readonly, copy) NSString *descriptionInStringsFileFormat;
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically;
- (instancetype)initWithObjects:(NSArray *)objects forKeys:(NSArray *)keys;
+ (instancetype)dictionaryWithObjects:(NSArray *)objects forKeys:(NSArray *)keys;
- (instancetype)initWithObjectsAndKeys:(id)first, ...;
- (instancetype)initWithDictionary:(NSDictionary *)other copyItems:(BOOL)copies;
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (NSString *)descriptionWithLocale:(id)locale;
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level;
- (NSEnumerator *)objectEnumerator;
- (NSArray *)allKeysForObject:(id)object;
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(id)marker;
- (void)enumerateKeysAndObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id key, id object, BOOL *stop))block;
- (NSSet *)keysOfEntriesWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id key, id object, BOOL *stop))test;
- (NSSet *)keysOfEntriesPassingTest:(BOOL (^)(id key, id object, BOOL *stop))test;
@end
@interface NSMutableDictionary (Replacing)
- (void)removeObjectsForKeys:(NSArray *)keys;
- (void)setDictionary:(NSDictionary *)other;
@end
EXPORT @interface NSOrderedSet : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property(readonly) NSUInteger count;
@property(readonly) id firstObject, lastObject;
@property(readonly, copy) NSOrderedSet *reversedOrderedSet;
@property(readonly) NSArray *array;
@property(readonly) NSSet *set;
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count;
- (instancetype)init;
- (instancetype)initWithArray:(NSArray *)array;
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copies;
- (instancetype)initWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copies;
- (instancetype)initWithObject:(id)object;
- (instancetype)initWithObjects:(id)first, ...;
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set;
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set copyItems:(BOOL)copies;
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copies;
- (instancetype)initWithSet:(NSSet *)set;
- (instancetype)initWithSet:(NSSet *)set copyItems:(BOOL)copies;
+ (instancetype)orderedSet;
+ (instancetype)orderedSetWithObject:(id)object;
+ (instancetype)orderedSetWithObjects:(const id[])objects count:(NSUInteger)count;
+ (instancetype)orderedSetWithObjects:(id)first, ...;
+ (instancetype)orderedSetWithArray:(NSArray *)array;
+ (instancetype)orderedSetWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copies;
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set;
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copies;
+ (instancetype)orderedSetWithSet:(NSSet *)set;
+ (instancetype)orderedSetWithSet:(NSSet *)set copyItems:(BOOL)copies;
- (BOOL)isEqualToOrderedSet:(NSOrderedSet *)other;
- (NSString *)descriptionWithLocale:(id)locale;
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level;
- (id)objectAtIndex:(NSUInteger)index;
- (id)objectAtIndexedSubscript:(NSUInteger)index;
- (BOOL)containsObject:(id)object;
- (NSUInteger)indexOfObject:(id)object;
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes;
- (void)getObjects:(__unsafe_unretained id *)objects range:(NSRange)range;
- (NSEnumerator *)objectEnumerator;
- (NSEnumerator *)reverseObjectEnumerator;
- (BOOL)isSubsetOfSet:(NSSet *)other;
- (BOOL)intersectsSet:(NSSet *)other;
- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet *)other;
- (BOOL)intersectsOrderedSet:(NSOrderedSet *)other;
- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSUInteger)indexOfObjectWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
- (NSUInteger)indexOfObject:(id)object inSortedRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayUsingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors;
- (NSOrderedSet *)filteredOrderedSetUsingPredicate:(NSPredicate *)predicate;
@end
EXPORT @interface NSMutableOrderedSet : NSOrderedSet
- (instancetype)initWithCapacity:(NSUInteger)capacity;
+ (instancetype)orderedSetWithCapacity:(NSUInteger)capacity;
- (void)insertObject:(id)object atIndex:(NSUInteger)index;
- (void)removeObjectAtIndex:(NSUInteger)index;
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object;
- (void)setObject:(id)object atIndex:(NSUInteger)index;
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index;
- (void)addObject:(id)object;
- (void)addObjects:(const id[])objects count:(NSUInteger)count;
- (void)addObjectsFromArray:(NSArray *)array;
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes;
- (void)exchangeObjectAtIndex:(NSUInteger)first withObjectAtIndex:(NSUInteger)second;
- (void)moveObjectsAtIndexes:(NSIndexSet *)indexes toIndex:(NSUInteger)index;
- (void)removeObject:(id)object;
- (void)removeAllObjects;
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes;
- (void)removeObjectsInRange:(NSRange)range;
- (void)removeObjectsInArray:(NSArray *)array;
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects;
- (void)replaceObjectsInRange:(NSRange)range withObjects:(const id[])objects count:(NSUInteger)count;
- (void)unionSet:(NSSet *)other;
- (void)unionOrderedSet:(NSOrderedSet *)other;
- (void)minusSet:(NSSet *)other;
- (void)minusOrderedSet:(NSOrderedSet *)other;
- (void)intersectSet:(NSSet *)other;
- (void)intersectOrderedSet:(NSOrderedSet *)other;
- (void)filterUsingPredicate:(NSPredicate *)predicate;
- (void)sortUsingComparator:(NSComparator)comparator;
- (void)sortWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator;
- (void)sortUsingDescriptors:(NSArray *)descriptors;
- (void)sortRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)comparator;
@end
EXPORT @interface NSCountedSet : NSMutableSet
- (NSUInteger)countForObject:(id)object;
@end
EXPORT @interface NSHashTable : NSObject <NSCopying, NSFastEnumeration>
@property(readonly) NSUInteger count;
@property(readonly, copy) NSArray *allObjects;
@property(readonly) id anyObject;
@property(readonly, copy) NSSet *setRepresentation;
+ (NSHashTable *)hashTableWithOptions:(NSUInteger)options;
+ (NSHashTable *)weakObjectsHashTable;
+ (id)hashTableWithWeakObjects;
- (instancetype)initWithOptions:(NSUInteger)value capacity:(NSUInteger)capacity;
- (void)addObject:(__unsafe_unretained id)object;
- (void)removeObject:(__unsafe_unretained id)object;
- (void)removeAllObjects;
- (id)member:(__unsafe_unretained id)object;
- (BOOL)containsObject:(__unsafe_unretained id)object;
- (NSEnumerator *)objectEnumerator;
- (BOOL)isSubsetOfHashTable:(NSHashTable *)other;
- (BOOL)intersectsHashTable:(NSHashTable *)other;
- (BOOL)isEqualToHashTable:(NSHashTable *)other;
- (void)unionHashTable:(NSHashTable *)other;
- (void)minusHashTable:(NSHashTable *)other;
- (void)intersectHashTable:(NSHashTable *)other;
@end
EXPORT @interface NSPointerArray : NSObject <NSCopying, NSFastEnumeration>
@property NSUInteger count;
@property(readonly, copy) NSArray *allObjects;
+ (NSPointerArray *)pointerArrayWithOptions:(NSUInteger)options;
+ (NSPointerArray *)strongObjectsPointerArray;
+ (NSPointerArray *)weakObjectsPointerArray;
+ (id)pointerArrayWithStrongObjects;
+ (id)pointerArrayWithWeakObjects;
- (instancetype)initWithOptions:(NSUInteger)value;
- (void *)pointerAtIndex:(NSUInteger)index;
- (void)addPointer:(void *)pointer;
- (void)insertPointer:(void *)pointer atIndex:(NSUInteger)index;
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(void *)pointer;
- (void)removePointerAtIndex:(NSUInteger)index;
- (void)compact;
@end

// ---- Observing values ----

typedef enum : NSUInteger {
    NSKeyValueObservingOptionNew = 1,
    NSKeyValueObservingOptionOld = 2,
    NSKeyValueObservingOptionInitial = 4,
    NSKeyValueObservingOptionPrior = 8,
} NSKeyValueObservingOptions;
typedef enum : NSUInteger {
    NSKeyValueChangeSetting = 1,
    NSKeyValueChangeInsertion = 2,
    NSKeyValueChangeRemoval = 3,
    NSKeyValueChangeReplacement = 4,
} NSKeyValueChange;
extern EXPORT NSString *const NSKeyValueChangeKindKey, *const NSKeyValueChangeNewKey, *const NSKeyValueChangeOldKey,
    *const NSKeyValueChangeIndexesKey, *const NSKeyValueChangeNotificationIsPriorKey;

@interface NSObject (NSKeyValueObserving)
- (void)addObserver:(id)observer forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options context:(void *)context;
- (void)removeObserver:(id)observer forKeyPath:(NSString *)path;
- (void)removeObserver:(id)observer forKeyPath:(NSString *)path context:(void *)context;
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context;
- (void)willChangeValueForKey:(NSString *)key;
- (void)didChangeValueForKey:(NSString *)key;
- (void)willChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key;
- (void)didChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key;
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key;
@end
NSString *idunn_capitalized(NSString *key); // KeyValue.m

// ---- Settings ----

extern EXPORT NSString *const NSGlobalDomain, *const NSArgumentDomain, *const NSRegistrationDomain;
extern EXPORT NSString *const NSUserDefaultsDidChangeNotification;

EXPORT @interface NSUserDefaults : NSObject
@property(class, readonly) NSUserDefaults *standardUserDefaults;
+ (void)resetStandardUserDefaults;
- (instancetype)initWithSuiteName:(NSString *)name;
- (id)objectForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (NSArray *)arrayForKey:(NSString *)key;
- (NSDictionary *)dictionaryForKey:(NSString *)key;
- (NSData *)dataForKey:(NSString *)key;
- (NSArray *)stringArrayForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (float)floatForKey:(NSString *)key;
- (double)doubleForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSURL *)URLForKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)setFloat:(float)value forKey:(NSString *)key;
- (void)setDouble:(double)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setURL:(NSURL *)url forKey:(NSString *)key;
- (void)registerDefaults:(NSDictionary *)values;
- (void)addSuiteNamed:(NSString *)name;
- (void)removeSuiteNamed:(NSString *)name;
- (NSDictionary *)dictionaryRepresentation;
@property(readonly, copy) NSArray *volatileDomainNames, *persistentDomainNames;
- (NSDictionary *)volatileDomainForName:(NSString *)name;
- (void)setVolatileDomain:(NSDictionary *)contents forName:(NSString *)name;
- (void)removeVolatileDomainForName:(NSString *)name;
- (NSDictionary *)persistentDomainForName:(NSString *)name;
- (void)setPersistentDomain:(NSDictionary *)contents forName:(NSString *)name;
- (void)removePersistentDomainForName:(NSString *)name;
- (BOOL)synchronize;
- (BOOL)objectIsForcedForKey:(NSString *)key;
- (BOOL)objectIsForcedForKey:(NSString *)key inDomain:(NSString *)name;
@end

// ---- Predicates ----

@class NSExpression;

EXPORT @interface NSPredicate : NSObject <NSCopying>
+ (NSPredicate *)predicateWithFormat:(NSString *)format, ...;
+ (NSPredicate *)predicateWithFormat:(NSString *)format arguments:(va_list)arguments;
+ (NSPredicate *)predicateWithFormat:(NSString *)format argumentArray:(NSArray *)arguments;
+ (NSPredicate *)predicateWithValue:(BOOL)value;
+ (NSPredicate *)predicateWithBlock:(BOOL (^)(id object, NSDictionary *variables))block;
- (instancetype)predicateWithSubstitutionVariables:(NSDictionary *)variables;
- (BOOL)evaluateWithObject:(id)object;
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables;
- (void)allowEvaluation;
@property(readonly, copy) NSString *predicateFormat;
@end

typedef enum : NSUInteger { NSNotPredicateType, NSAndPredicateType, NSOrPredicateType } NSCompoundPredicateType;
EXPORT @interface NSCompoundPredicate : NSPredicate
- (instancetype)initWithType:(NSCompoundPredicateType)type subpredicates:(NSArray *)subpredicates;
+ (NSCompoundPredicate *)andPredicateWithSubpredicates:(NSArray *)subpredicates;
+ (NSCompoundPredicate *)orPredicateWithSubpredicates:(NSArray *)subpredicates;
+ (NSCompoundPredicate *)notPredicateWithSubpredicate:(NSPredicate *)predicate;
@property(readonly) NSCompoundPredicateType compoundPredicateType;
@property(readonly, copy) NSArray *subpredicates;
@end

typedef enum : NSUInteger { NSDirectPredicateModifier, NSAllPredicateModifier, NSAnyPredicateModifier } NSComparisonPredicateModifier;
typedef enum : NSUInteger {
    NSCaseInsensitivePredicateOption = 1,
    NSDiacriticInsensitivePredicateOption = 2,
    NSNormalizedPredicateOption = 4,
} NSComparisonPredicateOptions;
typedef enum : NSUInteger {
    NSLessThanPredicateOperatorType,
    NSLessThanOrEqualToPredicateOperatorType,
    NSGreaterThanPredicateOperatorType,
    NSGreaterThanOrEqualToPredicateOperatorType,
    NSEqualToPredicateOperatorType,
    NSNotEqualToPredicateOperatorType,
    NSMatchesPredicateOperatorType,
    NSLikePredicateOperatorType,
    NSBeginsWithPredicateOperatorType,
    NSEndsWithPredicateOperatorType,
    NSInPredicateOperatorType,
    NSCustomSelectorPredicateOperatorType,
    NSContainsPredicateOperatorType = 99,
    NSBetweenPredicateOperatorType,
} NSPredicateOperatorType;
EXPORT @interface NSComparisonPredicate : NSPredicate
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)left
                                       rightExpression:(NSExpression *)right
                                              modifier:(NSComparisonPredicateModifier)modifier
                                                  type:(NSPredicateOperatorType)type
                                               options:(NSComparisonPredicateOptions)options;
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right customSelector:(SEL)selector;
- (instancetype)initWithLeftExpression:(NSExpression *)left
                       rightExpression:(NSExpression *)right
                              modifier:(NSComparisonPredicateModifier)modifier
                                  type:(NSPredicateOperatorType)type
                               options:(NSComparisonPredicateOptions)options;
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right customSelector:(SEL)selector;
@property(readonly) NSPredicateOperatorType predicateOperatorType;
@property(readonly) NSComparisonPredicateModifier comparisonPredicateModifier;
@property(readonly, retain) NSExpression *leftExpression, *rightExpression;
@property(readonly) SEL customSelector;
@property(readonly) NSComparisonPredicateOptions options;
@end

typedef enum : NSUInteger {
    NSConstantValueExpressionType,
    NSEvaluatedObjectExpressionType,
    NSVariableExpressionType,
    NSKeyPathExpressionType,
    NSFunctionExpressionType,
    NSUnionSetExpressionType,
    NSIntersectSetExpressionType,
    NSMinusSetExpressionType,
    NSSubqueryExpressionType = 13,
    NSAggregateExpressionType,
    NSAnyKeyExpressionType,
    NSBlockExpressionType = 19,
    NSConditionalExpressionType,
} NSExpressionType;
EXPORT @interface NSExpression : NSObject <NSCopying>
- (instancetype)initWithExpressionType:(NSExpressionType)type;
+ (NSExpression *)expressionWithFormat:(NSString *)format, ...;
+ (NSExpression *)expressionWithFormat:(NSString *)format arguments:(va_list)arguments;
+ (NSExpression *)expressionWithFormat:(NSString *)format argumentArray:(NSArray *)arguments;
+ (NSExpression *)expressionForConstantValue:(id)object;
+ (NSExpression *)expressionForEvaluatedObject;
+ (NSExpression *)expressionForVariable:(NSString *)variable;
+ (NSExpression *)expressionForKeyPath:(NSString *)path;
+ (NSExpression *)expressionForFunction:(NSString *)function arguments:(NSArray *)arguments;
+ (NSExpression *)expressionForAggregate:(NSArray *)expressions;
+ (NSExpression *)expressionForUnionSet:(NSExpression *)left with:(NSExpression *)right;
+ (NSExpression *)expressionForIntersectSet:(NSExpression *)left with:(NSExpression *)right;
+ (NSExpression *)expressionForMinusSet:(NSExpression *)left with:(NSExpression *)right;
+ (NSExpression *)expressionForSubquery:(NSExpression *)collection usingIteratorVariable:(NSString *)variable predicate:(NSPredicate *)condition;
+ (NSExpression *)expressionForConditional:(NSPredicate *)condition trueExpression:(NSExpression *)yes falseExpression:(NSExpression *)no;
+ (NSExpression *)expressionForBlock:(id (^)(id object, NSArray *arguments, NSMutableDictionary *context))block arguments:(NSArray *)arguments;
- (id)expressionValueWithObject:(id)object context:(NSMutableDictionary *)context;
@property(readonly) NSExpressionType expressionType;
@property(readonly, retain) id constantValue, collection;
@property(readonly, copy) NSString *keyPath, *function, *variable;
@property(readonly, copy) NSArray *arguments;
@property(readonly, copy) NSPredicate *predicate;
@property(readonly, copy) NSExpression *leftExpression, *rightExpression, *trueExpression, *falseExpression;
@end

@interface NSArray (Predicates)
- (NSArray *)filteredArrayUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSMutableArray (Predicates)
- (void)filterUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSSet (Predicates)
- (NSSet *)filteredSetUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSMutableSet (Predicates)
- (void)filterUsingPredicate:(NSPredicate *)predicate;
@end

// ---- Archives ----

extern EXPORT NSString *const NSInvalidArchiveOperationException, *const NSInvalidUnarchiveOperationException;
extern EXPORT NSString *const NSKeyedArchiveRootObjectKey;
typedef enum : NSInteger { NSDecodingFailurePolicyRaiseException, NSDecodingFailurePolicySetErrorAndReturn } NSDecodingFailurePolicy;
EXPORT @interface NSCoder : NSObject
@property(readonly) unsigned systemVersion;
@property(readonly) BOOL allowsKeyedCoding, requiresSecureCoding;
@property(readonly, copy) NSSet *allowedClasses;
@property(readonly) NSDecodingFailurePolicy decodingFailurePolicy;
@property(readonly, copy) NSError *error;
- (void)failWithError:(NSError *)error;
- (void)encodeObject:(id)object;
- (void)encodeRootObject:(id)object;
- (void)encodeConditionalObject:(id)object;
- (void)encodeValueOfObjCType:(const char *)type at:(const void *)value;
- (void)encodeObject:(id)object forKey:(NSString *)key;
- (void)encodeConditionalObject:(id)object forKey:(NSString *)key;
- (void)encodeBool:(BOOL)value forKey:(NSString *)key;
- (void)encodeInt:(int)value forKey:(NSString *)key;
- (void)encodeInt32:(int)value forKey:(NSString *)key;
- (void)encodeInt64:(long long)value forKey:(NSString *)key;
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key;
- (void)encodeFloat:(float)value forKey:(NSString *)key;
- (void)encodeDouble:(double)value forKey:(NSString *)key;
- (void)encodeBytes:(const unsigned char *)bytes length:(NSUInteger)length forKey:(NSString *)key;
- (id)decodeObject;
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value;
- (BOOL)containsValueForKey:(NSString *)key;
- (id)decodeObjectForKey:(NSString *)key;
- (id)decodeObjectOfClass:(Class)class forKey:(NSString *)key;
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key;
- (id)decodePropertyListForKey:(NSString *)key;
- (id)decodeTopLevelObjectAndReturnError:(NSError **)error;
- (id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)error;
- (id)decodeTopLevelObjectOfClass:(Class)class forKey:(NSString *)key error:(NSError **)error;
- (id)decodeTopLevelObjectOfClasses:(NSSet *)classes forKey:(NSString *)key error:(NSError **)error;
- (BOOL)decodeBoolForKey:(NSString *)key;
- (int)decodeIntForKey:(NSString *)key;
- (int)decodeInt32ForKey:(NSString *)key;
- (long long)decodeInt64ForKey:(NSString *)key;
- (NSInteger)decodeIntegerForKey:(NSString *)key;
- (float)decodeFloatForKey:(NSString *)key;
- (double)decodeDoubleForKey:(NSString *)key;
- (const unsigned char *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)length;
@end

@class NSKeyedArchiver, NSKeyedUnarchiver;
@protocol NSKeyedArchiverDelegate <NSObject>
@optional
- (id)archiver:(NSKeyedArchiver *)archiver willEncodeObject:(id)object;
- (void)archiver:(NSKeyedArchiver *)archiver didEncodeObject:(id)object;
- (void)archiver:(NSKeyedArchiver *)archiver willReplaceObject:(id)object withObject:(id)other;
- (void)archiverWillFinish:(NSKeyedArchiver *)archiver;
- (void)archiverDidFinish:(NSKeyedArchiver *)archiver;
@end
@protocol NSKeyedUnarchiverDelegate <NSObject>
@optional
- (Class)unarchiver:(NSKeyedUnarchiver *)unarchiver cannotDecodeObjectOfClassName:(NSString *)name originalClasses:(NSArray *)names;
- (id)unarchiver:(NSKeyedUnarchiver *)unarchiver didDecodeObject:(id)object;
- (void)unarchiver:(NSKeyedUnarchiver *)unarchiver willReplaceObject:(id)object withObject:(id)other;
- (void)unarchiverWillFinish:(NSKeyedUnarchiver *)unarchiver;
- (void)unarchiverDidFinish:(NSKeyedUnarchiver *)unarchiver;
@end
EXPORT @interface NSKeyedArchiver : NSCoder
@property(weak) id<NSKeyedArchiverDelegate> delegate;
@property(nonatomic) NSPropertyListFormat outputFormat;
@property(readwrite) BOOL requiresSecureCoding;
@property(readonly, retain) NSData *encodedData;
+ (NSData *)archivedDataWithRootObject:(id)object;
+ (NSData *)archivedDataWithRootObject:(id)object requiringSecureCoding:(BOOL)is_secure error:(NSError **)error;
+ (BOOL)archiveRootObject:(id)object toFile:(NSString *)path;
+ (void)setClassName:(NSString *)name forClass:(Class)class;
+ (NSString *)classNameForClass:(Class)class;
- (instancetype)initRequiringSecureCoding:(BOOL)is_secure;
- (instancetype)initForWritingWithMutableData:(NSMutableData *)data;
- (void)setClassName:(NSString *)name forClass:(Class)class;
- (NSString *)classNameForClass:(Class)class;
- (void)finishEncoding;
@end
EXPORT @interface NSKeyedUnarchiver : NSCoder
@property(weak) id<NSKeyedUnarchiverDelegate> delegate;
@property(nonatomic, readwrite) BOOL requiresSecureCoding;
@property(readwrite) NSDecodingFailurePolicy decodingFailurePolicy;
+ (id)unarchivedObjectOfClass:(Class)class fromData:(NSData *)data error:(NSError **)error;
+ (id)unarchivedObjectOfClasses:(NSSet *)classes fromData:(NSData *)data error:(NSError **)error;
+ (id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)error;
+ (id)unarchiveObjectWithData:(NSData *)data;
+ (id)unarchiveObjectWithFile:(NSString *)path;
+ (void)setClass:(Class)class forClassName:(NSString *)name;
+ (Class)classForClassName:(NSString *)name;
- (instancetype)initForReadingFromData:(NSData *)data error:(NSError **)error;
- (instancetype)initForReadingWithData:(NSData *)data;
- (void)setClass:(Class)class forClassName:(NSString *)name;
- (Class)classForClassName:(NSString *)name;
- (void)finishDecoding;
@end
@interface NSObject (NSCoderMethods)
@property(readonly) Class classForCoder, classForArchiver, classForKeyedArchiver;
- (id)replacementObjectForCoder:(NSCoder *)coder;
- (id)replacementObjectForArchiver:(NSCoder *)coder;
- (id)replacementObjectForKeyedArchiver:(NSKeyedArchiver *)archiver;
- (id)awakeAfterUsingCoder:(NSCoder *)coder;
+ (NSArray *)classFallbacksForKeyedArchiver;
+ (Class)classForKeyedUnarchiver;
@end

// The classes that can be archived (Coding.m).
#define CODING(class)                                                                              \
    @interface class (Coding) <NSSecureCoding>                                                     \
    @end
CODING(NSString)
CODING(NSData)
CODING(NSDate)
CODING(NSValue)
CODING(NSNull)
CODING(NSArray)
CODING(NSDictionary)
CODING(NSSet)
CODING(NSOrderedSet)
CODING(NSIndexSet)
CODING(NSIndexPath)
CODING(NSURL)
CODING(NSUUID)
CODING(NSError)
CODING(NSLocale)
CODING(NSTimeZone)
CODING(NSCalendar)
CODING(NSDateComponents)
CODING(NSISO8601DateFormatter)
CODING(NSByteCountFormatter)
CODING(NSAttributedString)
CODING(NSNotification)
#undef CODING

// ---- Locks ----

@protocol NSLocking
- (void)lock;
- (void)unlock;
@end

EXPORT @interface NSLock : NSObject <NSLocking>
- (BOOL)tryLock;
- (BOOL)lockBeforeDate:(NSDate *)limit;
@property(copy) NSString *name;
@end
EXPORT @interface NSRecursiveLock : NSObject <NSLocking>
- (BOOL)tryLock;
- (BOOL)lockBeforeDate:(NSDate *)limit;
@property(copy) NSString *name;
@end
EXPORT @interface NSCondition : NSObject <NSLocking>
- (BOOL)tryLock;
- (void)wait;
- (BOOL)waitUntilDate:(NSDate *)limit;
- (void)signal;
- (void)broadcast;
@property(copy) NSString *name;
@end
EXPORT @interface NSConditionLock : NSObject <NSLocking>
- (instancetype)initWithCondition:(NSInteger)condition;
@property(readonly) NSInteger condition;
- (void)lockWhenCondition:(NSInteger)condition;
- (BOOL)tryLock;
- (BOOL)tryLockWhenCondition:(NSInteger)condition;
- (void)unlockWithCondition:(NSInteger)condition;
- (BOOL)lockBeforeDate:(NSDate *)limit;
- (BOOL)lockWhenCondition:(NSInteger)condition beforeDate:(NSDate *)limit;
@property(copy) NSString *name;
@end

// ---- Run loops and threads ----

extern EXPORT NSString *const NSDefaultRunLoopMode, *const NSRunLoopCommonModes;
extern EXPORT NSString *const NSThreadWillExitNotification;

EXPORT @interface NSTimer : NSObject
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds
                            target:(id)target
                          selector:(SEL)selector
                          userInfo:(id)info
                           repeats:(BOOL)repeats;
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds repeats:(BOOL)repeats block:(void (^)(NSTimer *timer))block;
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds
                                     target:(id)target
                                   selector:(SEL)selector
                                   userInfo:(id)info
                                    repeats:(BOOL)repeats;
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds repeats:(BOOL)repeats block:(void (^)(NSTimer *timer))block;
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)seconds
                          target:(id)target
                        selector:(SEL)selector
                        userInfo:(id)info
                         repeats:(BOOL)repeats;
- (void)fire;
- (void)invalidate;
@property(copy) NSDate *fireDate;
@property(readonly) NSTimeInterval timeInterval;
@property NSTimeInterval tolerance;
@property(readonly, getter=isValid) BOOL valid;
@property(readonly, retain) id userInfo;
@end

EXPORT @interface NSRunLoop : NSObject
+ (NSRunLoop *)currentRunLoop;
+ (NSRunLoop *)mainRunLoop;
@property(readonly, copy) NSString *currentMode;
- (void)addTimer:(NSTimer *)timer forMode:(NSString *)mode;
- (NSDate *)limitDateForMode:(NSString *)mode;
- (BOOL)runMode:(NSString *)mode beforeDate:(NSDate *)limit;
- (void)runUntilDate:(NSDate *)limit;
- (void)run;
- (void)performBlock:(void (^)(void))block;
- (void)performInModes:(NSArray *)modes block:(void (^)(void))block;
@end
// Do what is due in a mode, or wait until something is, `limit` comes, or
// `descriptor` (if it is not -1) can be read. For AppKit's events.
EXPORT void idunn_run_loop_step(NSRunLoop *loop, NSString *mode, NSDate *limit, int descriptor);
// Give a mode what is added for the common modes.
EXPORT void idunn_add_common_mode(NSString *mode);
// Let the main loop wait for a descriptor as well. `take` handles one piece of input,
// and returns whether there was any.
// Say that blocks for a mode will come from elsewhere, so a loop without anything else
// waits instead of ending.
EXPORT void idunn_hold_run_loop(NSRunLoop *loop, NSString *mode, BOOL holds);
EXPORT void idunn_set_main_input(int descriptor, BOOL (*take)(void));

@interface NSObject (NSDelayedPerforming)
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(NSTimeInterval)delay;
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(NSTimeInterval)delay inModes:(NSArray *)modes;
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target;
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target selector:(SEL)selector object:(id)object;
- (void)performSelectorOnMainThread:(SEL)selector withObject:(id)object waitUntilDone:(BOOL)waits;
- (void)performSelectorOnMainThread:(SEL)selector withObject:(id)object waitUntilDone:(BOOL)waits modes:(NSArray *)modes;
- (void)performSelectorInBackground:(SEL)selector withObject:(id)object;
@end

EXPORT @interface NSThread : NSObject
+ (NSThread *)currentThread;
+ (NSThread *)mainThread;
+ (BOOL)isMainThread;
+ (BOOL)isMultiThreaded;
+ (void)sleepForTimeInterval:(NSTimeInterval)seconds;
+ (void)sleepUntilDate:(NSDate *)date;
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)object;
+ (void)detachNewThreadWithBlock:(void (^)(void))block;
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)object;
- (instancetype)initWithBlock:(void (^)(void))block;
- (void)start;
- (void)main;
- (void)cancel;
@property(copy) NSString *name;
@property(readonly) BOOL isMainThread;
@property(readonly, getter=isExecuting) BOOL executing;
@property(readonly, getter=isFinished) BOOL finished;
@property(readonly, getter=isCancelled) BOOL cancelled;
@property(readonly, retain) NSMutableDictionary *threadDictionary;
@end

EXPORT void NSLog(NSString *format, ...);
EXPORT void NSLogv(NSString *format, va_list arguments);
EXPORT NSString *NSHomeDirectory(void);
EXPORT NSString *NSUserName(void);
EXPORT NSString *NSTemporaryDirectory(void);
@interface NSFileManager (Folders)
- (NSURL *)URLForDirectory:(NSUInteger)directory inDomain:(NSUInteger)domain appropriateForURL:(NSURL *)url
                    create:(BOOL)create error:(NSError **)error;
- (BOOL)createDirectoryAtURL:(NSURL *)url withIntermediateDirectories:(BOOL)parents
                  attributes:(NSDictionary *)attributes error:(NSError **)error;
- (NSArray *)URLsForDirectory:(NSUInteger)directory inDomains:(NSUInteger)domains;
@end
EXPORT NSArray *NSSearchPathForDirectoriesInDomains(NSUInteger directory, NSUInteger domains, BOOL expands_tilde);
EXPORT NSString *NSStringFromClass(Class class);
EXPORT NSString *NSStringFromProtocol(Protocol *protocol);
EXPORT Protocol *NSProtocolFromString(NSString *name);
EXPORT NSString *NSStringFromRange(NSRange range);
EXPORT NSRange NSRangeFromString(NSString *string);
EXPORT NSString *NSStringFromSelector(SEL selector);
EXPORT Class NSClassFromString(NSString *name);
EXPORT SEL NSSelectorFromString(NSString *name);

// ---- Operations ----

typedef enum : NSInteger {
    NSQualityOfServiceUserInteractive = 0x21,
    NSQualityOfServiceUserInitiated = 0x19,
    NSQualityOfServiceUtility = 0x11,
    NSQualityOfServiceBackground = 0x09,
    NSQualityOfServiceDefault = -1
} NSQualityOfService;
typedef enum : NSInteger {
    NSOperationQueuePriorityVeryLow = -8,
    NSOperationQueuePriorityLow = -4,
    NSOperationQueuePriorityNormal = 0,
    NSOperationQueuePriorityHigh = 4,
    NSOperationQueuePriorityVeryHigh = 8
} NSOperationQueuePriority;
enum { NSOperationQueueDefaultMaxConcurrentOperationCount = -1 };
extern EXPORT NSString *const NSInvocationOperationVoidResultException, *const NSInvocationOperationCancelledException;

EXPORT @interface NSOperation : NSObject
- (void)start;
- (void)main;
- (void)cancel;
@property(readonly, getter=isCancelled) BOOL cancelled;
@property(readonly, getter=isExecuting) BOOL executing;
@property(readonly, getter=isFinished) BOOL finished;
@property(readonly, getter=isConcurrent) BOOL concurrent;
@property(readonly, getter=isAsynchronous) BOOL asynchronous;
@property(readonly, getter=isReady) BOOL ready;
- (void)addDependency:(NSOperation *)op;
- (void)removeDependency:(NSOperation *)op;
@property(readonly, copy) NSArray *dependencies;
@property NSOperationQueuePriority queuePriority;
@property(copy) void (^completionBlock)(void);
- (void)waitUntilFinished;
@property double threadPriority;
@property NSQualityOfService qualityOfService;
@property(copy) NSString *name;
@end
EXPORT @interface NSBlockOperation : NSOperation
+ (instancetype)blockOperationWithBlock:(void (^)(void))block;
- (void)addExecutionBlock:(void (^)(void))block;
@property(readonly, copy) NSArray *executionBlocks;
@end
EXPORT @interface NSInvocationOperation : NSOperation
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)object;
- (instancetype)initWithInvocation:(NSInvocation *)invocation;
@property(readonly, retain) NSInvocation *invocation;
@property(readonly, retain) id result;
@end

EXPORT @interface NSOperationQueue : NSObject
@property(class, readonly, retain) NSOperationQueue *mainQueue, *currentQueue;
- (void)addOperation:(NSOperation *)op;
- (void)addOperations:(NSArray *)ops waitUntilFinished:(BOOL)waits;
- (void)addOperationWithBlock:(void (^)(void))block;
- (void)addBarrierBlock:(void (^)(void))block;
@property NSInteger maxConcurrentOperationCount;
@property(getter=isSuspended) BOOL suspended;
@property(copy) NSString *name;
@property NSQualityOfService qualityOfService;
@property(retain) id underlyingQueue; // a dispatch_queue_t
- (void)cancelAllOperations;
- (void)waitUntilAllOperationsAreFinished;
@property(readonly, copy) NSArray *operations;
@property(readonly) NSUInteger operationCount;
@end

// From one date to another (Value.m).
EXPORT @interface NSDateInterval : NSObject <NSCopying>
- (instancetype)initWithStartDate:(NSDate *)start duration:(NSTimeInterval)duration;
- (instancetype)initWithStartDate:(NSDate *)start endDate:(NSDate *)end;
@property(readonly, copy) NSDate *startDate, *endDate;
@property(readonly) NSTimeInterval duration;
- (BOOL)containsDate:(NSDate *)date;
@end

// ---- Answers from servers (URLResponse.m) ----

#define NSURLResponseUnknownLength (-1ll)
EXPORT @interface NSURLResponse : NSObject <NSCopying>
- (instancetype)initWithURL:(NSURL *)url
                   MIMEType:(NSString *)type
      expectedContentLength:(NSInteger)length
           textEncodingName:(NSString *)encoding;
@property(readonly, copy) NSURL *URL;
@property(readonly, copy) NSString *MIMEType, *textEncodingName, *suggestedFilename;
@property(readonly) long long expectedContentLength;
@end
EXPORT @interface NSHTTPURLResponse : NSURLResponse
- (instancetype)initWithURL:(NSURL *)url
                 statusCode:(NSInteger)status
                HTTPVersion:(NSString *)version
               headerFields:(NSDictionary *)fields;
@property(readonly) NSInteger statusCode;
@property(readonly, copy) NSDictionary *allHeaderFields;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
+ (NSString *)localizedStringForStatusCode:(NSInteger)status;
@end

EXPORT @interface NSCachedURLResponse : NSObject <NSCopying>
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data;
- (instancetype)initWithResponse:(NSURLResponse *)response
                            data:(NSData *)data
                        userInfo:(NSDictionary *)info
                   storagePolicy:(NSUInteger)policy;
@property(readonly, copy) NSURLResponse *response;
@property(readonly, copy) NSData *data;
@property(readonly, copy) NSDictionary *userInfo;
@property(readonly) NSUInteger storagePolicy;
@end
// Keeps what a program puts into it, in memory. Sessions do not use it by themselves.
EXPORT @interface NSURLCache : NSObject
@property(class, strong) NSURLCache *sharedURLCache;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk diskPath:(NSString *)path;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk directoryURL:(NSURL *)url;
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request;
- (void)storeCachedResponse:(NSCachedURLResponse *)response forRequest:(NSURLRequest *)request;
- (void)removeCachedResponseForRequest:(NSURLRequest *)request;
- (void)removeAllCachedResponses;
@property NSUInteger memoryCapacity, diskCapacity;
@property(readonly) NSUInteger currentMemoryUsage, currentDiskUsage;
@end

typedef enum : NSUInteger {
    NSURLCredentialPersistenceNone,
    NSURLCredentialPersistenceForSession,
    NSURLCredentialPersistencePermanent,
    NSURLCredentialPersistenceSynchronizable,
} NSURLCredentialPersistence;
EXPORT @interface NSURLCredential : NSObject <NSCopying>
+ (instancetype)credentialWithUser:(NSString *)user
                          password:(NSString *)password
                       persistence:(NSURLCredentialPersistence)persistence;
- (instancetype)initWithUser:(NSString *)user
                    password:(NSString *)password
                 persistence:(NSURLCredentialPersistence)persistence;
@property(readonly, copy) NSString *user, *password;
@property(readonly) BOOL hasPassword;
@property(readonly) NSURLCredentialPersistence persistence;
@end
extern EXPORT NSString *const NSURLAuthenticationMethodDefault, *const NSURLAuthenticationMethodHTTPBasic,
    *const NSURLAuthenticationMethodHTTPDigest, *const NSURLAuthenticationMethodHTMLForm,
    *const NSURLAuthenticationMethodNTLM, *const NSURLAuthenticationMethodNegotiate,
    *const NSURLAuthenticationMethodClientCertificate, *const NSURLAuthenticationMethodServerTrust;
EXPORT @interface NSURLProtectionSpace : NSObject <NSCopying>
- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                    protocol:(NSString *)protocol
                       realm:(NSString *)realm
        authenticationMethod:(NSString *)method;
@property(readonly, copy) NSString *host, *protocol, *realm, *authenticationMethod, *proxyType;
@property(readonly) NSInteger port;
@property(readonly) BOOL isProxy, receivesCredentialSecurely;
@property(readonly, copy) NSArray *distinguishedNames;
@property(readonly) const void *serverTrust; // always NULL
@end
EXPORT @interface NSURLAuthenticationChallenge : NSObject
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space
                     proposedCredential:(NSURLCredential *)credential
                   previousFailureCount:(NSInteger)count
                        failureResponse:(NSURLResponse *)response
                                  error:(NSError *)error
                                 sender:(id)sender;
@property(readonly, copy) NSURLProtectionSpace *protectionSpace;
@property(readonly, copy) NSURLCredential *proposedCredential;
@property(readonly) NSInteger previousFailureCount;
@property(readonly, copy) NSURLResponse *failureResponse;
@property(readonly, copy) NSError *error;
@property(readonly, retain) id sender;
@end

// ---- Cookies (Cookies.m) ----

extern EXPORT NSString *const NSHTTPCookieName, *const NSHTTPCookieValue, *const NSHTTPCookieOriginURL,
    *const NSHTTPCookieVersion, *const NSHTTPCookieDomain, *const NSHTTPCookiePath, *const NSHTTPCookieSecure,
    *const NSHTTPCookieExpires, *const NSHTTPCookieComment, *const NSHTTPCookieCommentURL,
    *const NSHTTPCookieDiscard, *const NSHTTPCookieMaximumAge, *const NSHTTPCookiePort,
    *const NSHTTPCookieSameSitePolicy, *const NSHTTPCookieSameSiteLax, *const NSHTTPCookieSameSiteStrict;
extern EXPORT NSString *const NSHTTPCookieManagerAcceptPolicyChangedNotification,
    *const NSHTTPCookieManagerCookiesChangedNotification;
EXPORT @interface NSHTTPCookie : NSObject
+ (instancetype)cookieWithProperties:(NSDictionary *)properties;
- (instancetype)initWithProperties:(NSDictionary *)properties;
+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies;
+ (NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)fields forURL:(NSURL *)url;
@property(readonly, copy) NSDictionary *properties;
@property(readonly) NSUInteger version;
@property(readonly, copy) NSString *name, *value, *domain, *path, *comment, *sameSitePolicy;
@property(readonly, copy) NSDate *expiresDate;
@property(readonly, copy) NSURL *commentURL;
@property(readonly, copy) NSArray *portList;
@property(readonly) BOOL isSessionOnly, isSecure, isHTTPOnly;
@end
NSArray *idunn_cookies(NSArray *lines, NSURL *url); // from the values of Set-Cookie
typedef enum : NSUInteger {
    NSHTTPCookieAcceptPolicyAlways,
    NSHTTPCookieAcceptPolicyNever,
    NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain,
    NSHTTPCookieAcceptPolicyExclusivelyFromMainDocumentDomain,
} NSHTTPCookieAcceptPolicy;
// A new one is only in memory. The shared ones are also in files.
EXPORT @interface NSHTTPCookieStorage : NSObject
@property(class, readonly, strong) NSHTTPCookieStorage *sharedHTTPCookieStorage;
+ (NSHTTPCookieStorage *)sharedCookieStorageForGroupContainerIdentifier:(NSString *)identifier;
@property(readonly, copy) NSArray *cookies;
@property NSHTTPCookieAcceptPolicy cookieAcceptPolicy;
- (void)setCookie:(NSHTTPCookie *)cookie;
- (void)deleteCookie:(NSHTTPCookie *)cookie;
- (void)removeCookiesSinceDate:(NSDate *)date;
- (NSArray *)cookiesForURL:(NSURL *)url;
- (void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main;
- (NSArray *)sortedCookiesUsingDescriptors:(NSArray *)descriptors;
@end

// ---- Sessions (URLSession.m) ----

extern EXPORT NSString *const NSURLErrorDomain, *const NSURLErrorFailingURLErrorKey,
    *const NSURLErrorFailingURLStringErrorKey;

@class NSURLSession, NSURLSessionTask, NSURLSessionTaskMetrics;
typedef enum : NSInteger {
    NSURLSessionTaskStateRunning,
    NSURLSessionTaskStateSuspended,
    NSURLSessionTaskStateCanceling,
    NSURLSessionTaskStateCompleted,
} NSURLSessionTaskState;
typedef enum : NSInteger {
    NSURLSessionAuthChallengeUseCredential,
    NSURLSessionAuthChallengePerformDefaultHandling,
    NSURLSessionAuthChallengeCancelAuthenticationChallenge,
    NSURLSessionAuthChallengeRejectProtectionSpace,
} NSURLSessionAuthChallengeDisposition;
typedef enum : NSInteger {
    NSURLSessionResponseCancel,
    NSURLSessionResponseAllow,
    NSURLSessionResponseBecomeDownload,
    NSURLSessionResponseBecomeStream,
} NSURLSessionResponseDisposition;

EXPORT @interface NSURLSessionConfiguration : NSObject <NSCopying>
@property(class, readonly, strong) NSURLSessionConfiguration *defaultSessionConfiguration, *ephemeralSessionConfiguration;
+ (instancetype)backgroundSessionConfigurationWithIdentifier:(NSString *)identifier;
@property(readonly, copy) NSString *identifier;
@property NSUInteger requestCachePolicy, networkServiceType;
@property NSTimeInterval timeoutIntervalForRequest, timeoutIntervalForResource;
@property BOOL allowsCellularAccess, allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess;
@property BOOL waitsForConnectivity, sessionSendsLaunchEvents, shouldUseExtendedBackgroundIdleMode;
@property(getter=isDiscretionary) BOOL discretionary;
@property(copy) NSString *sharedContainerIdentifier;
@property(copy) NSDictionary *connectionProxyDictionary, *HTTPAdditionalHeaders;
@property int TLSMinimumSupportedProtocol, TLSMaximumSupportedProtocol;
@property unsigned short TLSMinimumSupportedProtocolVersion, TLSMaximumSupportedProtocolVersion;
@property BOOL HTTPShouldUsePipelining, HTTPShouldSetCookies;
@property NSHTTPCookieAcceptPolicy HTTPCookieAcceptPolicy;
@property NSInteger HTTPMaximumConnectionsPerHost, multipathServiceType;
@property(strong) NSHTTPCookieStorage *HTTPCookieStorage;
@property(strong) NSURLCache *URLCache;
@property(copy) NSArray *protocolClasses;
@end

EXPORT @interface NSURLSessionTask : NSObject <NSCopying>
@property(readonly) NSUInteger taskIdentifier;
@property(readonly, copy) NSURLRequest *originalRequest, *currentRequest;
@property(readonly, copy) NSURLResponse *response;
@property(strong) id delegate;
@property(copy) NSDate *earliestBeginDate;
@property long long countOfBytesClientExpectsToSend, countOfBytesClientExpectsToReceive;
@property(readonly) long long countOfBytesReceived, countOfBytesSent;
@property(readonly) long long countOfBytesExpectedToSend, countOfBytesExpectedToReceive;
@property(copy) NSString *taskDescription;
@property(readonly) NSURLSessionTaskState state;
@property(readonly, copy) NSError *error;
@property float priority;
@property BOOL prefersIncrementalDelivery;
- (void)cancel;
- (void)suspend;
- (void)resume;
@end
EXPORT @interface NSURLSessionDataTask : NSURLSessionTask
@end
EXPORT @interface NSURLSessionUploadTask : NSURLSessionDataTask
@end
EXPORT @interface NSURLSessionDownloadTask : NSURLSessionTask
- (void)cancelByProducingResumeData:(void (^)(NSData *data))handler;
@end
extern EXPORT const float NSURLSessionTaskPriorityDefault, NSURLSessionTaskPriorityLow, NSURLSessionTaskPriorityHigh;
extern EXPORT const long long NSURLSessionTransferSizeUnknown;
extern EXPORT NSString *const NSURLSessionDownloadTaskResumeData;

typedef void (^URLSessionHandler)(NSData *data, NSURLResponse *response, NSError *error);
typedef void (^URLDownloadHandler)(NSURL *location, NSURLResponse *response, NSError *error);
EXPORT @interface NSURLSession : NSObject
@property(class, readonly, strong) NSURLSession *sharedSession;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  delegate:(id)delegate
                             delegateQueue:(NSOperationQueue *)queue;
@property(readonly, retain) NSOperationQueue *delegateQueue;
@property(readonly, retain) id delegate;
@property(readonly, copy) NSURLSessionConfiguration *configuration;
@property(copy) NSString *sessionDescription;
- (void)finishTasksAndInvalidate;
- (void)invalidateAndCancel;
- (void)resetWithCompletionHandler:(void (^)(void))handler;
- (void)flushWithCompletionHandler:(void (^)(void))handler;
- (void)getTasksWithCompletionHandler:(void (^)(NSArray *data, NSArray *upload, NSArray *download))handler;
- (void)getAllTasksWithCompletionHandler:(void (^)(NSArray *tasks))handler;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(URLSessionHandler)handler;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(URLSessionHandler)handler;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromFile:(NSURL *)file;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data;
- (NSURLSessionUploadTask *)uploadTaskWithStreamedRequest:(NSURLRequest *)request;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)file
                                completionHandler:(URLSessionHandler)handler;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)data
                                completionHandler:(URLSessionHandler)handler;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request
                                    completionHandler:(URLDownloadHandler)handler;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url completionHandler:(URLDownloadHandler)handler;
@end

EXPORT @interface NSURLSessionTaskTransactionMetrics : NSObject
@property(readonly, copy) NSURLRequest *request;
@property(readonly, copy) NSURLResponse *response;
@property(readonly, copy) NSDate *fetchStartDate, *responseStartDate, *responseEndDate;
@property(readonly, copy) NSDate *domainLookupStartDate, *domainLookupEndDate, *connectStartDate, *connectEndDate,
    *secureConnectionStartDate, *secureConnectionEndDate, *requestStartDate, *requestEndDate;
@property(readonly, copy) NSString *networkProtocolName;
@property(readonly, getter=isProxyConnection) BOOL proxyConnection;
@property(readonly, getter=isReusedConnection) BOOL reusedConnection;
@property(readonly) NSInteger resourceFetchType;
@end
EXPORT @interface NSURLSessionTaskMetrics : NSObject
@property(readonly, copy) NSArray *transactionMetrics;
@property(readonly, copy) NSDateInterval *taskInterval;
@property(readonly) NSUInteger redirectCount;
@end

EXPORT @interface NSURLConnection : NSObject
+ (BOOL)canHandleRequest:(NSURLRequest *)request;
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error;
+ (void)sendAsynchronousRequest:(NSURLRequest *)request
                          queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *response, NSData *data, NSError *error))handler;
@end

@protocol IdunnSessionDelegate
@optional
- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)error;
- (void)URLSession:(NSURLSession *)session didCreateTask:(NSURLSessionTask *)task;
- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *request))handler;
- (void)URLSession:(NSURLSession *)session
                   task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition disposition, NSURLCredential *credential))handler;
- (void)URLSession:(NSURLSession *)session
                 task:(NSURLSessionTask *)task
    needNewBodyStream:(void (^)(NSInputStream *stream))handler;
- (void)URLSession:(NSURLSession *)session
                        task:(NSURLSessionTask *)task
             didSendBodyData:(long long)size
              totalBytesSent:(long long)sent
    totalBytesExpectedToSend:(long long)expected;
- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error;
- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition disposition))handler;
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionTask *)task didReceiveData:(NSData *)data;
- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionTask *)task
    didFinishDownloadingToURL:(NSURL *)location;
- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionTask *)task
                 didWriteData:(long long)size
            totalBytesWritten:(long long)written
    totalBytesExpectedToWrite:(long long)expected;
@end

// ---- libSystem and libobjc ----

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *pointer, size_t size);
void free(void *pointer);
void abort(void) __attribute__((noreturn));
void *memcpy(void *restrict to, const void *restrict from, size_t size);
void *memmove(void *to, const void *from, size_t size);
void *memset(void *to, int value, size_t size);
int memcmp(const void *left, const void *right, size_t size);
size_t strlen(const char *text);
char *strdup(const char *text);
int strcmp(const char *left, const char *right);
void idunn_forward(void); // Invocation.m
int strncmp(const char *left, const char *right, size_t limit);
char *strrchr(const char *text, int value);
char *strchr(const char *text, int value);
char *strstr(const char *text, const char *part);
char *strerror(int error);
double strtod(const char *restrict text, char **restrict end);
int snprintf(char *restrict text, size_t size, const char *restrict pattern, ...);
char *getenv(const char *name);
int *__error(void);
#define errno (*__error())
SEL sel_registerName(const char *name);
const char *sel_getName(SEL selector);
const char *class_getName(Class class);
const char *protocol_getName(Protocol *protocol);
Protocol *objc_getProtocol(const char *name);
Class objc_lookUpClass(const char *name);
Class object_getClass(id object);
void objc_msgSend(void);
void objc_enumerationMutation(id object);
// Allocate or end the program.
void *idunn_allocate(size_t size); // zeroed
NSString *idunn_add_escapes(NSString *string, NSString *kept, NSString *added, NSStringEncoding encoding);
NSString *idunn_replace_escapes(NSString *string, NSString *kept, NSStringEncoding encoding);
void *idunn_grow(void *memory, size_t size);
void idunn_once(long *once, void (^block)(void)); // Object.m
// For the classes of constant objects.
void idunn_never_free(Class class);
// Define the constant object `name`, which compilers use for a literal. The
// fields of its class have the size of `type`.
#define CONSTANT_OBJECT(name, class, type, ...)                                                    \
    extern char name##_class[] __asm__("_OBJC_CLASS_$_" #class);                                   \
    EXPORT struct {                                                                                \
        void *isa;                                                                                 \
        type fields;                                                                               \
    } name = {name##_class, __VA_ARGS__}
// Between days since 1970 and dates (Value.m).
void idunn_civil_date(long long days, int *year, int *month, int *day);
long long idunn_days(int year, int month, int day);
