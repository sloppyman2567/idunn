#pragma once
#include <Foundation/Objects.h>
NS_ASSUME_NONNULL_BEGIN

OBJC_EXPORT MISSING @interface NSFileSecurity : NSObject <NSCopying, NSSecureCoding>
@end
typedef NSString *NSURLResourceKey NS_EXTENSIBLE_STRING_ENUM;
typedef NSString *NSURLFileResourceType NS_STRING_ENUM;
typedef NSString *NSURLFileProtectionType NS_STRING_ENUM;
typedef NSString *NSURLUbiquitousItemDownloadingStatus NS_STRING_ENUM;
typedef NSString *NSURLUbiquitousSharedItemRole NS_STRING_ENUM;
typedef NSString *NSURLUbiquitousSharedItemPermissions NS_STRING_ENUM;
typedef NSString *NSURLThumbnailDictionaryItem NS_STRING_ENUM;
#define KEYS FOUNDATION_EXPORT MISSING NSURLResourceKey const
KEYS NSURLNameKey, NSURLLocalizedNameKey, NSURLIsRegularFileKey, NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLIsVolumeKey, NSURLIsPackageKey;
KEYS NSURLIsApplicationKey, NSURLApplicationIsScriptableKey, NSURLIsSystemImmutableKey, NSURLIsUserImmutableKey, NSURLIsHiddenKey;
KEYS NSURLHasHiddenExtensionKey, NSURLCreationDateKey, NSURLContentAccessDateKey, NSURLContentModificationDateKey, NSURLAttributeModificationDateKey;
KEYS NSURLLinkCountKey, NSURLParentDirectoryURLKey, NSURLTypeIdentifierKey, NSURLLocalizedTypeDescriptionKey, NSURLLabelNumberKey, NSURLLocalizedLabelKey;
KEYS NSURLFileResourceIdentifierKey, NSURLVolumeIdentifierKey, NSURLPreferredIOBlockSizeKey, NSURLIsReadableKey, NSURLIsWritableKey, NSURLIsExecutableKey;
KEYS NSURLFileSecurityKey, NSURLIsExcludedFromBackupKey, NSURLTagNamesKey, NSURLPathKey, NSURLCanonicalPathKey, NSURLIsMountTriggerKey;
KEYS NSURLGenerationIdentifierKey, NSURLDocumentIdentifierKey, NSURLAddedToDirectoryDateKey, NSURLQuarantinePropertiesKey, NSURLFileResourceTypeKey;
KEYS NSURLFileSizeKey, NSURLFileAllocatedSizeKey, NSURLTotalFileSizeKey, NSURLTotalFileAllocatedSizeKey, NSURLIsAliasFileKey, NSURLFileProtectionKey;
KEYS NSURLVolumeLocalizedFormatDescriptionKey, NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityKey, NSURLVolumeResourceCountKey;
KEYS NSURLVolumeSupportsPersistentIDsKey, NSURLVolumeSupportsSymbolicLinksKey, NSURLVolumeSupportsHardLinksKey, NSURLVolumeSupportsJournalingKey;
KEYS NSURLVolumeIsJournalingKey, NSURLVolumeSupportsSparseFilesKey, NSURLVolumeSupportsZeroRunsKey, NSURLVolumeSupportsCaseSensitiveNamesKey;
KEYS NSURLVolumeSupportsCasePreservedNamesKey, NSURLVolumeSupportsRootDirectoryDatesKey, NSURLVolumeSupportsVolumeSizesKey, NSURLVolumeSupportsRenamingKey;
KEYS NSURLVolumeSupportsAdvisoryFileLockingKey, NSURLVolumeSupportsExtendedSecurityKey, NSURLVolumeIsBrowsableKey, NSURLVolumeMaximumFileSizeKey;
KEYS NSURLVolumeIsEjectableKey, NSURLVolumeIsRemovableKey, NSURLVolumeIsInternalKey, NSURLVolumeIsAutomountedKey, NSURLVolumeIsLocalKey, NSURLVolumeIsReadOnlyKey;
KEYS NSURLVolumeCreationDateKey, NSURLVolumeURLForRemountingKey, NSURLVolumeUUIDStringKey, NSURLVolumeNameKey, NSURLVolumeLocalizedNameKey, NSURLVolumeURLKey;
KEYS NSURLVolumeIsEncryptedKey, NSURLVolumeIsRootFileSystemKey, NSURLVolumeSupportsCompressionKey, NSURLVolumeSupportsFileCloningKey;
KEYS NSURLVolumeSupportsSwapRenamingKey, NSURLVolumeSupportsExclusiveRenamingKey, NSURLVolumeSupportsImmutableFilesKey, NSURLVolumeSupportsAccessPermissionsKey;
KEYS NSURLVolumeAvailableCapacityForImportantUsageKey, NSURLVolumeAvailableCapacityForOpportunisticUsageKey;
KEYS NSURLIsUbiquitousItemKey, NSURLUbiquitousItemHasUnresolvedConflictsKey, NSURLUbiquitousItemIsDownloadingKey, NSURLUbiquitousItemIsUploadedKey;
KEYS NSURLUbiquitousItemIsUploadingKey, NSURLUbiquitousItemDownloadingStatusKey, NSURLUbiquitousItemDownloadingErrorKey, NSURLUbiquitousItemUploadingErrorKey;
KEYS NSURLUbiquitousItemDownloadRequestedKey, NSURLUbiquitousItemContainerDisplayNameKey, NSURLUbiquitousItemIsSharedKey;
KEYS NSURLUbiquitousSharedItemCurrentUserRoleKey, NSURLUbiquitousSharedItemCurrentUserPermissionsKey, NSURLUbiquitousSharedItemOwnerNameComponentsKey;
KEYS NSURLUbiquitousSharedItemMostRecentEditorNameComponentsKey, NSURLThumbnailDictionaryKey;
#undef KEYS
typedef NS_OPTIONS(NSUInteger, NSURLBookmarkCreationOptions){
    NSURLBookmarkCreationMinimalBookmark = 1UL << 9, NSURLBookmarkCreationSuitableForBookmarkFile = 1UL << 10,
    NSURLBookmarkCreationWithSecurityScope = 1UL << 11, NSURLBookmarkCreationSecurityScopeAllowOnlyReadAccess = 1UL << 12};
typedef NS_OPTIONS(NSUInteger, NSURLBookmarkResolutionOptions){
    NSURLBookmarkResolutionWithoutUI = 1UL << 8, NSURLBookmarkResolutionWithoutMounting = 1UL << 9, NSURLBookmarkResolutionWithSecurityScope = 1UL << 10};
typedef NSUInteger NSURLBookmarkFileCreationOptions;

OBJC_EXPORT BRIDGED_TO("URL") @interface NSURL : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)directory relativeToURL:(nullable NSURL *)base;
- (instancetype)initFileURLWithPath:(NSString *)path relativeToURL:(nullable NSURL *)base;
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)directory;
- (instancetype)initFileURLWithPath:(NSString *)path;
+ (NSURL *)fileURLWithPath:(NSString *)path;
- (instancetype)initFileURLWithFileSystemRepresentation:(const char *)path isDirectory:(BOOL)directory relativeToURL:(nullable NSURL *)base;
- (nullable instancetype)initWithString:(NSString *)text;
- (nullable instancetype)initWithString:(NSString *)text relativeToURL:(nullable NSURL *)base;
- (instancetype)initWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)base;
- (instancetype)initAbsoluteURLWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)base;
@property(readonly, copy) NSData *dataRepresentation;
@property(nullable, readonly, copy) NSString *absoluteString;
@property(readonly, copy) NSString *relativeString;
@property(nullable, readonly, copy) NSURL *baseURL NS_SWIFT_NAME(baseURL), *absoluteURL NS_SWIFT_NAME(absoluteURL);
@property(nullable, readonly, copy) NSURL *standardizedURL NS_SWIFT_NAME(standardized), *filePathURL NS_SWIFT_NAME(filePathURL);
@property(nullable, readonly, copy) NSString *scheme, *resourceSpecifier, *host, *user, *password, *path, *fragment, *parameterString, *query, *relativePath;
@property(nullable, readonly, copy) NSNumber *port;
@property(readonly) BOOL hasDirectoryPath;
@property(readonly) const char *fileSystemRepresentation NS_RETURNS_INNER_POINTER;
@property(readonly, getter=isFileURL) BOOL fileURL;
- (BOOL)isFileReferenceURL;
- (nullable NSURL *)fileReferenceURL;
- (BOOL)getResourceValue:(out id _Nullable *_Nonnull)value forKey:(NSURLResourceKey)key error:(NSError **)error;
- (nullable NSDictionary<NSURLResourceKey, id> *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error;
- (BOOL)setResourceValue:(nullable id)value forKey:(NSURLResourceKey)key error:(NSError **)error;
- (BOOL)setResourceValues:(NSDictionary<NSURLResourceKey, id> *)values error:(NSError **)error;
- (void)removeCachedResourceValueForKey:(NSURLResourceKey)key;
- (void)removeAllCachedResourceValues;
- (void)setTemporaryResourceValue:(nullable id)value forKey:(NSURLResourceKey)key;
- (nullable NSDictionary<NSURLResourceKey, id> *)promisedItemResourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error;
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error NS_SWIFT_NOTHROW;
- (BOOL)checkPromisedItemIsReachableAndReturnError:(NSError **)error NS_SWIFT_NOTHROW;
- (nullable NSData *)bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options includingResourceValuesForKeys:(nullable NSArray<NSURLResourceKey> *)keys relativeToURL:(nullable NSURL *)base error:(NSError **)error;
- (nullable instancetype)initByResolvingBookmarkData:(NSData *)data options:(NSURLBookmarkResolutionOptions)options relativeToURL:(nullable NSURL *)base bookmarkDataIsStale:(nullable BOOL *)stale error:(NSError **)error NS_SWIFT_NAME(init(resolvingBookmarkData:options:relativeTo:bookmarkDataIsStale:));
+ (nullable NSDictionary<NSURLResourceKey, id> *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys fromBookmarkData:(NSData *)data;
+ (BOOL)writeBookmarkData:(NSData *)data toURL:(NSURL *)url options:(NSURLBookmarkFileCreationOptions)options error:(NSError **)error;
+ (nullable NSData *)bookmarkDataWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSURLBookmarkResolutionOptions)options error:(NSError **)error NS_SWIFT_NAME(init(resolvingAliasFileAt:options:));
- (BOOL)startAccessingSecurityScopedResource;
- (void)stopAccessingSecurityScopedResource;
@property(nullable, readonly, copy) NSArray<NSString *> *pathComponents;
@property(nullable, readonly, copy) NSString *lastPathComponent, *pathExtension;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)component;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)directory;
- (nullable NSURL *)URLByAppendingPathExtension:(NSString *)extension;
@property(nullable, readonly, copy) NSURL *URLByDeletingLastPathComponent, *URLByDeletingPathExtension;
@property(nullable, readonly, copy) NSURL *URLByStandardizingPath, *URLByResolvingSymlinksInPath;
@end

typedef NS_OPTIONS(NSUInteger, NSFileManagerItemReplacementOptions){NSFileManagerItemReplacementUsingNewMetadataOnly = 1, NSFileManagerItemReplacementWithoutDeletingBackupItem = 2};
typedef NS_OPTIONS(NSUInteger, NSDirectoryEnumerationOptions){
    NSDirectoryEnumerationSkipsSubdirectoryDescendants = 1, NSDirectoryEnumerationSkipsPackageDescendants = 2, NSDirectoryEnumerationSkipsHiddenFiles = 4};
OBJC_EXPORT @interface NSDirectoryEnumerator<ObjectType> : NSEnumerator<ObjectType>
@end
OBJC_EXPORT @interface NSFileManager : NSObject
@property(class, readonly, strong) NSFileManager *defaultManager;
- (BOOL)replaceItemAtURL:(NSURL *)original withItemAtURL:(NSURL *)replacement backupItemName:(nullable NSString *)name options:(NSFileManagerItemReplacementOptions)options resultingItemURL:(NSURL *_Nullable *_Nullable)result error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use replaceItemAt instead");
- (nullable NSDirectoryEnumerator<NSURL *> *)enumeratorAtURL:(NSURL *)url includingPropertiesForKeys:(nullable NSArray<NSURLResourceKey> *)keys options:(NSDirectoryEnumerationOptions)options errorHandler:(nullable BOOL (^)(NSURL *url, NSError *error))handler NS_REFINED_FOR_SWIFT;
@end
OBJC_EXPORT @interface NSBundle : NSObject
@property(class, readonly, strong) NSBundle *mainBundle;
- (nullable instancetype)initWithPath:(NSString *)path;
+ (NSBundle *)bundleForClass:(Class)type;
- (NSString *)localizedStringForKey:(NSString *)key value:(nullable NSString *)value table:(nullable NSString *)table;
- (nullable NSURL *)URLForResource:(nullable NSString *)name withExtension:(nullable NSString *)extension;
@end
OBJC_EXPORT @interface NSProcessInfo : NSObject
@property(class, readonly, strong) NSProcessInfo *processInfo;
@property(readonly, copy) NSString *operatingSystemVersionString;
@end
NS_ASSUME_NONNULL_END
