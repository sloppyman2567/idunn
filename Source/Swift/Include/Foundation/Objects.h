// Errors, notifications, observing, archives and undo.
#pragma once
#include <Foundation/Values.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSErrorDomain;
typedef NSString *NSErrorUserInfoKey;
FOUNDATION_EXPORT NSErrorDomain const NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain, NSMachErrorDomain, NSURLErrorDomain;
FOUNDATION_EXPORT NSErrorUserInfoKey const NSUnderlyingErrorKey, NSLocalizedDescriptionKey, NSLocalizedFailureReasonErrorKey;
FOUNDATION_EXPORT NSErrorUserInfoKey const NSLocalizedRecoverySuggestionErrorKey, NSLocalizedRecoveryOptionsErrorKey;
FOUNDATION_EXPORT NSErrorUserInfoKey const NSRecoveryAttempterErrorKey, NSHelpAnchorErrorKey, NSStringEncodingErrorKey;
FOUNDATION_EXPORT NSErrorUserInfoKey const NSURLErrorKey, NSFilePathErrorKey;
FOUNDATION_EXPORT NSString *const NSURLErrorFailingURLErrorKey, *const NSURLErrorFailingURLStringErrorKey, *const NSURLErrorFailingURLPeerTrustErrorKey;
FOUNDATION_EXPORT NSString *const NSURLErrorBackgroundTaskCancelledReasonKey, *const NSURLErrorNetworkUnavailableReasonKey;
OBJC_EXPORT BRIDGED_TO("Swift.Error") @interface NSError : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)info;
+ (instancetype)errorWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)info;
@property(readonly, copy) NSErrorDomain domain;
@property(readonly) NSInteger code;
@property(readonly, copy) NSDictionary<NSErrorUserInfoKey, id> *userInfo;
@property(readonly, copy) NSString *localizedDescription;
@property(nullable, readonly, copy) NSString *localizedFailureReason, *localizedRecoverySuggestion, *helpAnchor;
@property(nullable, readonly, copy) NSArray<NSString *> *localizedRecoveryOptions;
@property(nullable, readonly, strong) id recoveryAttempter;
+ (void)setUserInfoValueProviderForDomain:(NSErrorDomain)domain provider:(id _Nullable (^_Nullable)(NSError *error, NSErrorUserInfoKey key))provider NS_SWIFT_NAME(setUserInfoValueProvider(forDomain:provider:));
+ (id _Nullable (^_Nullable)(NSError *error, NSErrorUserInfoKey key))userInfoValueProviderForDomain:(NSErrorDomain)domain NS_SWIFT_NAME(userInfoValueProvider(forDomain:));
@end
// Values are from Apple's documentation.
enum : NSInteger {
    NSFileNoSuchFileError = 4,          NSFileLockingError = 255,          NSFileReadUnknownError = 256,
    NSFileReadNoPermissionError = 257,  NSFileReadInvalidFileNameError = 258, NSFileReadCorruptFileError = 259,
    NSFileReadNoSuchFileError = 260,    NSFileReadInapplicableStringEncodingError = 261, NSFileReadUnsupportedSchemeError = 262,
    NSFileReadTooLargeError = 263,      NSFileReadUnknownStringEncodingError = 264, NSFileWriteUnknownError = 512,
    NSFileWriteNoPermissionError = 513, NSFileWriteInvalidFileNameError = 514, NSFileWriteFileExistsError = 516,
    NSFileWriteInapplicableStringEncodingError = 517, NSFileWriteUnsupportedSchemeError = 518, NSFileWriteOutOfSpaceError = 640,
    NSFileWriteVolumeReadOnlyError = 642, NSKeyValueValidationError = 1024, NSFormattingError = 2048,
    NSUserCancelledError = 3072,        NSCoderReadCorruptError = 4864,    NSCoderValueNotFoundError = 4865, NSCoderInvalidValueError = 4866};

typedef NSString *NSNotificationName NS_EXTENSIBLE_STRING_ENUM;
OBJC_EXPORT BRIDGED_TO("Notification") @interface NSNotification : NSObject <NSCopying, NSCoding>
@property(readonly, copy) NSNotificationName name;
@property(nullable, readonly, retain) id object;
@property(nullable, readonly, copy) NSDictionary *userInfo;
- (instancetype)initWithName:(NSNotificationName)name object:(nullable id)object userInfo:(nullable NSDictionary *)info;
@end
OBJC_EXPORT @interface NSNotificationCenter : NSObject
@property(class, readonly, strong) NSNotificationCenter *defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)selector name:(nullable NSNotificationName)name object:(nullable id)object;
- (void)postNotification:(NSNotification *)notification;
- (void)postNotificationName:(NSNotificationName)name object:(nullable id)object;
- (void)removeObserver:(id)observer;
@end

typedef NS_OPTIONS(NSUInteger, NSKeyValueObservingOptions){NSKeyValueObservingOptionNew = 1, NSKeyValueObservingOptionOld = 2,
                                                           NSKeyValueObservingOptionInitial = 4, NSKeyValueObservingOptionPrior = 8};
typedef NS_ENUM(NSUInteger, NSKeyValueChange){NSKeyValueChangeSetting = 1, NSKeyValueChangeInsertion, NSKeyValueChangeRemoval, NSKeyValueChangeReplacement};
typedef NS_ENUM(NSUInteger, NSKeyValueSetMutationKind){NSKeyValueUnionSetMutation = 1, NSKeyValueMinusSetMutation, NSKeyValueIntersectSetMutation, NSKeyValueSetSetMutation};
typedef NSString *NSKeyValueChangeKey NS_STRING_ENUM;
FOUNDATION_EXPORT MISSING NSKeyValueChangeKey const NSKeyValueChangeKindKey, NSKeyValueChangeNewKey, NSKeyValueChangeOldKey;
FOUNDATION_EXPORT MISSING NSKeyValueChangeKey const NSKeyValueChangeIndexesKey, NSKeyValueChangeNotificationIsPriorKey;
@interface NSObject (NSKeyValueObserving)
- (void)observeValueForKeyPath:(nullable NSString *)path ofObject:(nullable id)object change:(nullable NSDictionary<NSKeyValueChangeKey, id> *)change context:(nullable void *)context;
- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options context:(nullable void *)context;
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path context:(nullable void *)context;
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path;
- (void)willChangeValueForKey:(NSString *)key;
- (void)didChangeValueForKey:(NSString *)key;
- (void)willChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key;
- (void)didChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key;
- (void)willChangeValueForKey:(NSString *)key withSetMutation:(NSKeyValueSetMutationKind)kind usingObjects:(NSSet *)objects;
- (void)didChangeValueForKey:(NSString *)key withSetMutation:(NSKeyValueSetMutationKind)kind usingObjects:(NSSet *)objects;
+ (NSSet<NSString *> *)keyPathsForValuesAffectingValueForKey:(NSString *)key;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key;
- (nullable id)valueForKey:(NSString *)key;
- (void)setValue:(nullable id)value forKey:(NSString *)key;
@end

typedef NS_ENUM(NSInteger, NSDecodingFailurePolicy){NSDecodingFailurePolicyRaiseException, NSDecodingFailurePolicySetErrorAndReturn};
OBJC_EXPORT MISSING @interface NSCoder : NSObject
- (void)encodeValueOfObjCType:(const char *)type at:(const void *)address;
- (void)encodeDataObject:(NSData *)data;
- (nullable NSData *)decodeDataObject;
- (NSInteger)versionForClassName:(NSString *)name;
@end
@interface NSCoder (Using)
- (void)encodeObject:(nullable id)object;
- (nullable id)decodeObject;
- (nullable id)decodeTopLevelObjectAndReturnError:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject() throws' instead");
- (void)encodeBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (nullable void *)decodeBytesWithReturnedLength:(NSUInteger *)length NS_RETURNS_INNER_POINTER;
@property(readonly) BOOL allowsKeyedCoding, requiresSecureCoding;
- (void)encodeObject:(nullable id)object forKey:(NSString *)key;
- (void)encodeBool:(BOOL)value forKey:(NSString *)key;
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key;
- (void)encodeDouble:(double)value forKey:(NSString *)key;
- (BOOL)containsValueForKey:(NSString *)key;
- (nullable id)decodeObjectForKey:(NSString *)key;
- (nullable id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeObject(of:, forKey:)' instead");
- (BOOL)decodeBoolForKey:(NSString *)key;
- (NSInteger)decodeIntegerForKey:(NSString *)key;
- (double)decodeDoubleForKey:(NSString *)key;
- (nullable id)decodeObjectOfClass:(Class)type forKey:(NSString *)key NS_SWIFT_UNAVAILABLE("Use 'decodeObject(of:, forKey:)' instead");
- (nullable id)decodeTopLevelObjectOfClass:(Class)type forKey:(NSString *)key error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject(of:, forKey:) throws' instead");
- (nullable id)decodeObjectOfClasses:(nullable NSSet<Class> *)types forKey:(NSString *)key NS_REFINED_FOR_SWIFT;
- (nullable id)decodeTopLevelObjectOfClasses:(nullable NSSet<Class> *)types forKey:(NSString *)key error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeObject(of:, forKey:)' instead");
- (void)failWithError:(NSError *)error;
@property(readonly) NSDecodingFailurePolicy decodingFailurePolicy;
@property(nullable, readonly, copy) NSError *error;
@end
OBJC_EXPORT MISSING @interface NSKeyedArchiver : NSCoder
+ (nullable NSData *)archivedDataWithRootObject:(id)object requiringSecureCoding:(BOOL)secure error:(NSError **)error;
+ (NSData *)archivedDataWithRootObject:(id)object;
@end
OBJC_EXPORT MISSING @interface NSKeyedUnarchiver : NSCoder
+ (nullable id)unarchivedObjectOfClass:(Class)type fromData:(NSData *)data error:(NSError **)error NS_REFINED_FOR_SWIFT;
+ (nullable id)unarchivedObjectOfClasses:(NSSet<Class> *)types fromData:(NSData *)data error:(NSError **)error NS_REFINED_FOR_SWIFT;
+ (nullable id)unarchiveObjectWithData:(NSData *)data;
+ (nullable id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'unarchiveTopLevelObjectWithData(_:) throws' instead");
@end

OBJC_EXPORT MISSING @interface NSUndoManager : NSObject
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))handler NS_REFINED_FOR_SWIFT;
@end
OBJC_EXPORT MISSING @interface NSProgress : NSObject
@property int64_t totalUnitCount, completedUnitCount;
- (void)performAsCurrentWithPendingUnitCount:(int64_t)count usingBlock:(void (NS_NOESCAPE ^)(void))work;
- (void)becomeCurrentWithPendingUnitCount:(int64_t)count;
- (void)resignCurrent;
@property(nullable, copy) NSNumber *estimatedTimeRemaining NS_REFINED_FOR_SWIFT, *throughput NS_REFINED_FOR_SWIFT;
@property(nullable, copy) NSNumber *fileTotalCount NS_REFINED_FOR_SWIFT, *fileCompletedCount NS_REFINED_FOR_SWIFT;
@end
OBJC_EXPORT MISSING @interface NSSortDescriptor : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)comparator;
@property(nullable, readonly, copy) NSString *key;
@end
OBJC_EXPORT MISSING @interface NSPredicate : NSObject <NSSecureCoding, NSCopying>
+ (NSPredicate *)predicateWithFormat:(NSString *)format arguments:(va_list)arguments NS_SWIFT_NAME(init(format:arguments:));
+ (NSPredicate *)predicateWithFormat:(NSString *)format argumentArray:(nullable NSArray *)arguments NS_SWIFT_NAME(init(format:argumentArray:));
@end
OBJC_EXPORT MISSING @interface NSExpression : NSObject <NSSecureCoding, NSCopying>
+ (NSExpression *)expressionForKeyPath:(NSString *)path NS_SWIFT_NAME(init(forKeyPath:));
+ (NSExpression *)expressionWithFormat:(NSString *)format arguments:(va_list)arguments NS_SWIFT_NAME(init(format:arguments:));
+ (NSExpression *)expressionWithFormat:(NSString *)format argumentArray:(NSArray *)arguments NS_SWIFT_NAME(init(format:argumentArray:));
@end
typedef NS_OPTIONS(uint64_t, NSTextCheckingType){
    NSTextCheckingTypeOrthography = 1ULL << 0, NSTextCheckingTypeSpelling = 1ULL << 1, NSTextCheckingTypeGrammar = 1ULL << 2,
    NSTextCheckingTypeDate = 1ULL << 3, NSTextCheckingTypeAddress = 1ULL << 4, NSTextCheckingTypeLink = 1ULL << 5,
    NSTextCheckingTypeQuote = 1ULL << 6, NSTextCheckingTypeDash = 1ULL << 7, NSTextCheckingTypeReplacement = 1ULL << 8,
    NSTextCheckingTypeCorrection = 1ULL << 9, NSTextCheckingTypeRegularExpression = 1ULL << 10, NSTextCheckingTypePhoneNumber = 1ULL << 11,
    NSTextCheckingTypeTransitInformation = 1ULL << 12};
OBJC_EXPORT MISSING @interface NSTextCheckingResult : NSObject <NSCopying, NSSecureCoding>
@property(readonly) NSRange range;
@property(readonly) NSUInteger numberOfRanges;
- (NSRange)rangeAtIndex:(NSUInteger)index;
- (NSRange)rangeWithName:(NSString *)name;
@end
OBJC_EXPORT @interface NSThread : NSObject
@property(class, readonly, strong) NSThread *currentThread;
@property(readonly, retain) NSMutableDictionary *threadDictionary;
@end
OBJC_EXPORT @interface NSPropertyListSerialization : NSObject
typedef NS_OPTIONS(NSUInteger, NSPropertyListMutabilityOptions){NSPropertyListImmutable, NSPropertyListMutableContainers, NSPropertyListMutableContainersAndLeaves};
typedef NS_ENUM(NSUInteger, NSPropertyListFormat){NSPropertyListOpenStepFormat NS_SWIFT_NAME(openStep) = 1, NSPropertyListXMLFormat_v1_0 NS_SWIFT_NAME(xml) = 100, NSPropertyListBinaryFormat_v1_0 NS_SWIFT_NAME(binary) = 200};
typedef NSPropertyListMutabilityOptions NSPropertyListReadOptions;
typedef NSUInteger NSPropertyListWriteOptions;
+ (nullable NSData *)dataWithPropertyList:(id)list format:(NSPropertyListFormat)format options:(NSPropertyListWriteOptions)options error:(NSError **)error NS_SWIFT_NAME(data(fromPropertyList:format:options:));
+ (nullable id)propertyListWithData:(NSData *)data options:(NSPropertyListReadOptions)options format:(nullable NSPropertyListFormat *)format error:(NSError **)error NS_SWIFT_NAME(propertyList(from:options:format:));
@end
typedef NS_OPTIONS(NSUInteger, NSJSONReadingOptions){NSJSONReadingMutableContainers = 1, NSJSONReadingMutableLeaves = 2, NSJSONReadingFragmentsAllowed = 4,
                                                     NSJSONReadingAllowFragments NS_SWIFT_NAME(allowFragments) = 4};
typedef NS_OPTIONS(NSUInteger, NSJSONWritingOptions){NSJSONWritingPrettyPrinted = 1, NSJSONWritingSortedKeys = 2, NSJSONWritingFragmentsAllowed = 4,
                                                     NSJSONWritingWithoutEscapingSlashes = 8};
OBJC_EXPORT MISSING @interface NSJSONSerialization : NSObject
+ (BOOL)isValidJSONObject:(id)object;
+ (nullable NSData *)dataWithJSONObject:(id)object options:(NSJSONWritingOptions)options error:(NSError **)error;
+ (nullable id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)options error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
