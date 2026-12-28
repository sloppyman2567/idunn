// NSFileManager's operations and attributes, and the properties of file URLs. Takes an
// empty folder, and optionally one on another file system. Returns 42, or 1 after printing
// the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
int mkfifo(const char *path, unsigned short mode);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)
#define FILES [NSFileManager defaultManager]

static NSData *bytes(const char *text) { return [NSData dataWithBytes:text length:__builtin_strlen(text)]; }
static BOOL make(NSString *path, const char *text) { return [FILES createFileAtPath:path contents:bytes(text) attributes:nil]; }
static BOOL has(NSString *path, const char *text) { return [[FILES contentsAtPath:path] isEqual:bytes(text)]; }
static NSArray *sorted(NSArray *names) { return [names sortedArrayUsingSelector:@selector(compare:)]; }

@interface Watcher : NSObject <NSFileManagerDelegate>
@property(strong) NSMutableArray *asked;
@property(copy) NSString *refused;
@property NSInteger code;
@property BOOL goes_on;
@end
@implementation Watcher
- (instancetype)init {
    if ((self = [super init])) _asked = [NSMutableArray array];
    return self;
}
- (BOOL)note:(NSString *)path { return [_asked addObject:path.lastPathComponent], ![path.lastPathComponent isEqual:_refused]; }
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtPath:(NSString *)from toPath:(NSString *)to { return [self note:from]; }
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtURL:(NSURL *)url { return [self note:url.path]; }
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtPath:(NSString *)path { return NO; } // the one with a URL comes first
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error copyingItemAtPath:(NSString *)from toPath:(NSString *)to {
    _code = error.code;
    return _goes_on;
}
@end

static BOOL check_attributes(NSString *folder) {
    NSString *file = [folder stringByAppendingPathComponent:@"file"], *link = [folder stringByAppendingPathComponent:@"link"];
    NSError *error = nil;
    NSDate *old = [NSDate dateWithTimeIntervalSince1970:1234567890.5];
    CHECK([FILES createFileAtPath:file contents:bytes("12345") attributes:@{NSFilePosixPermissions : @0640, NSFileModificationDate : old}]);
    NSDictionary *facts = [FILES attributesOfItemAtPath:file error:&error];
    CHECK(facts && !error && facts.fileSize == 5 && facts.filePosixPermissions == 0640 && [facts.fileType isEqual:NSFileTypeRegular]);
    CHECK([facts.fileModificationDate isEqual:old] && [facts[NSFileReferenceCount] isEqual:@1] && facts.fileSystemFileNumber && facts.fileCreationDate);
    CHECK([NSFileReferenceCount isEqual:@"NSFileCount"] && [facts[@"NSFileSize"] isEqual:@5] && facts.fileOwnerAccountID && !facts.fileIsImmutable);
    CHECK([FILES setAttributes:facts ofItemAtPath:file error:&error]); // what was read can be written
    CHECK([FILES setAttributes:@{NSFileModificationDate : [NSDate dateWithTimeIntervalSince1970:__builtin_nan("")]} ofItemAtPath:file error:&error]);
    CHECK([[FILES attributesOfItemAtPath:file error:NULL].fileModificationDate isEqual:old]);
    CHECK(![FILES setAttributes:@{NSFilePosixPermissions : @0600} ofItemAtPath:link error:&error] && error.code == NSFileNoSuchFileError);
    CHECK(![FILES setAttributes:@{NSFileImmutable : @YES} ofItemAtPath:file error:&error]);

    CHECK([FILES createSymbolicLinkAtPath:link withDestinationPath:@"file" error:&error]);
    CHECK([[FILES attributesOfItemAtPath:link error:NULL].fileType isEqual:NSFileTypeSymbolicLink]);
    CHECK([[FILES destinationOfSymbolicLinkAtPath:link error:NULL] isEqual:@"file"] && ![FILES destinationOfSymbolicLinkAtPath:file error:&error]);
    CHECK(![FILES createSymbolicLinkAtPath:link withDestinationPath:@"file" error:&error] && error.code == NSFileWriteFileExistsError);
    CHECK(![FILES attributesOfItemAtPath:[folder stringByAppendingPathComponent:@"none"] error:&error] && error.code == NSFileReadNoSuchFileError);

    // The paths are those of swift-corelibs-foundation's TestNSString.swift.
    CHECK([@"foo/bar".stringByResolvingSymlinksInPath isEqual:@"foo/bar"] && [@"none/..".stringByResolvingSymlinksInPath isEqual:@"none/.."]);
    CHECK([@"http://google.com/search/..".stringByResolvingSymlinksInPath isEqual:@"http:/google.com/search/.."]);
    NSString *real = folder.stringByResolvingSymlinksInPath, *other = [folder stringByAppendingPathComponent:@"loop"];
    CHECK([[link stringByAppendingString:@"/"].stringByResolvingSymlinksInPath isEqual:[real stringByAppendingPathComponent:@"file"]]);
    CHECK([[folder stringByAppendingPathComponent:@"none/../link"].stringByResolvingSymlinksInPath isEqual:[real stringByAppendingPathComponent:@"file"]]);
    CHECK([[NSString stringWithFormat:@"%@//./link/", folder].stringByStandardizingPath isEqual:link]);
    CHECK([[folder stringByAppendingPathComponent:@"none/../link"].stringByStandardizingPath isEqual:[real stringByAppendingPathComponent:@"file"]]);
    CHECK([@"a/../b/./c/".stringByStandardizingPath isEqual:@"a/../b/c"] && [@"~/x".stringByStandardizingPath isEqual:[NSHomeDirectory() stringByAppendingPathComponent:@"x"]]);
    CHECK([@"/private/tmp".stringByStandardizingPath isEqual:@"/tmp"] && [@"/private/no such".stringByStandardizingPath isEqual:@"/private/no such"]);
    CHECK([FILES createSymbolicLinkAtPath:other withDestinationPath:@"loop" error:&error] && [other.stringByResolvingSymlinksInPath isEqual:other]);
    CHECK([FILES removeItemAtPath:other error:&error] && [@"".stringByResolvingSymlinksInPath isEqual:@""] && NSUserName().length);

    NSDictionary *volume = [FILES attributesOfFileSystemForPath:folder error:&error];
    CHECK([volume[NSFileSystemSize] unsignedLongLongValue] >= [volume[NSFileSystemFreeSize] unsignedLongLongValue] && [volume[NSFileSystemSize] unsignedLongLongValue] > 0);

    // The same as properties of a URL.
    NSURL *url = [NSURL fileURLWithPath:file];
    NSDictionary *values = [url resourceValuesForKeys:@[ NSURLFileSizeKey, NSURLContentModificationDateKey, NSURLIsHiddenKey, NSURLFileResourceTypeKey, @"unknown" ] error:&error];
    CHECK(values.count == 4 && [values[NSURLFileSizeKey] isEqual:@5] && [values[NSURLContentModificationDateKey] isEqual:old]);
    CHECK([values[NSURLIsHiddenKey] isEqual:@NO] && [values[NSURLFileResourceTypeKey] isEqual:NSURLFileResourceTypeRegular]);
    CHECK([[url resourceValuesForKeys:@[ NSURLParentDirectoryURLKey ] error:NULL][NSURLParentDirectoryURLKey] isEqual:[NSURL fileURLWithPath:folder isDirectory:YES]]);
    CHECK([url setResourceValue:@5 forKey:NSURLNameKey error:&error] && [url setResourceValue:@5 forKey:@"unknown" error:&error]);
    NSURL *none = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"none"]];
    CHECK(![none resourceValuesForKeys:@[ NSURLNameKey ] error:&error] && error.code == NSFileReadNoSuchFileError);
    id excluded = nil;
    if ([url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL]) { // needs extended attributes
        CHECK([url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:NULL] && [excluded isEqual:@YES]);
        CHECK([url setResourceValues:@{NSURLIsExcludedFromBackupKey : @NO} error:NULL]);
        CHECK([url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:NULL] && [excluded isEqual:@NO]);
    }
    return YES;
}

// tree/a, tree/sub/b, tree/link -> a
static BOOL make_tree(NSString *tree) {
    NSString *sub = [tree stringByAppendingPathComponent:@"sub"];
    return [FILES createDirectoryAtPath:sub withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions : @0750} error:NULL] &&
           make([tree stringByAppendingPathComponent:@"a"], "A") && make([sub stringByAppendingPathComponent:@"b"], "B") &&
           [FILES createSymbolicLinkAtPath:[tree stringByAppendingPathComponent:@"link"] withDestinationPath:@"a" error:NULL];
}

static BOOL check_operations(NSString *folder) {
    NSString *tree = [folder stringByAppendingPathComponent:@"tree"], *copy = [folder stringByAppendingPathComponent:@"copy"];
    NSError *error = nil;
    CHECK(make_tree(tree) && [FILES attributesOfItemAtPath:tree error:NULL].filePosixPermissions == 0750);
    NSArray *all = @[ @"a", @"link", @"sub", @"sub/b" ];
    CHECK([sorted([FILES subpathsOfDirectoryAtPath:tree error:&error]) isEqual:all] && ![FILES subpathsAtPath:copy]);
    NSDirectoryEnumerator *walk = [FILES enumeratorAtPath:tree];
    for (NSString *path in walk) {
        BOOL is_folder = [path isEqual:@"sub"];
        CHECK(walk.level == ([path isEqual:@"sub/b"] ? 2 : 1) && [walk.fileAttributes.fileType isEqual:NSFileTypeDirectory] == is_folder);
        if (is_folder) [walk skipDescendants];
        CHECK(![path isEqual:@"sub/b"]);
    }
    CHECK([FILES contentsOfDirectoryAtURL:[NSURL fileURLWithPath:tree] includingPropertiesForKeys:nil options:0 error:&error].count == 3);

    CHECK([FILES setAttributes:@{NSFilePosixPermissions : @0500, NSFileModificationDate : [NSDate dateWithTimeIntervalSince1970:99]}
                  ofItemAtPath:[tree stringByAppendingPathComponent:@"sub"]
                         error:NULL]);
    CHECK([FILES copyItemAtPath:tree toPath:copy error:&error] && [FILES contentsEqualAtPath:tree andPath:copy]);
    NSDictionary *sub = [FILES attributesOfItemAtPath:[copy stringByAppendingPathComponent:@"sub"] error:NULL];
    CHECK(sub.filePosixPermissions == 0500 && sub.fileModificationDate.timeIntervalSince1970 == 99);
    CHECK([[FILES destinationOfSymbolicLinkAtPath:[copy stringByAppendingPathComponent:@"link"] error:NULL] isEqual:@"a"]);
    CHECK(![FILES copyItemAtPath:tree toPath:copy error:&error] && error.code == NSFileWriteFileExistsError && [error.userInfo[NSFilePathErrorKey] isEqual:tree]);
    NSString *none = [folder stringByAppendingPathComponent:@"none"];
    CHECK(![FILES copyItemAtPath:none toPath:copy error:&error] && error.code == NSFileReadNoSuchFileError);
    CHECK(![FILES moveItemAtPath:none toPath:copy error:&error] && error.code == NSFileNoSuchFileError);
    CHECK(![FILES removeItemAtPath:none error:&error] && error.code == NSFileNoSuchFileError);
    for (NSString *path in @[ tree, copy ]) {
        CHECK([FILES setAttributes:@{NSFilePosixPermissions : @0700} ofItemAtPath:[path stringByAppendingPathComponent:@"sub"] error:NULL]);
    }
    make([copy stringByAppendingPathComponent:@"sub/b"], "C");
    CHECK(![FILES contentsEqualAtPath:tree andPath:copy]);

    // Into itself, and pipes, which must not block.
    NSString *inside = [tree stringByAppendingPathComponent:@"sub/inside"];
    CHECK([FILES copyItemAtPath:tree toPath:inside error:&error] && [FILES subpathsAtPath:inside].count == 4);
    CHECK(![FILES moveItemAtPath:tree toPath:[inside stringByAppendingPathComponent:@"x"] error:&error] && [FILES removeItemAtPath:inside error:&error]);
    NSString *pipe = [folder stringByAppendingPathComponent:@"pipe"];
    CHECK(mkfifo(pipe.fileSystemRepresentation, 0600) == 0 && ![FILES copyItemAtPath:pipe toPath:none error:&error]);

    // Links to files are the same files.
    NSString *linked = [folder stringByAppendingPathComponent:@"linked"], *moved = [folder stringByAppendingPathComponent:@"moved"];
    CHECK([FILES linkItemAtPath:tree toPath:linked error:&error]);
    CHECK([[FILES attributesOfItemAtPath:[linked stringByAppendingPathComponent:@"a"] error:NULL][NSFileReferenceCount] isEqual:@2]);
    CHECK([[FILES attributesOfItemAtPath:[linked stringByAppendingPathComponent:@"link"] error:NULL].fileType isEqual:NSFileTypeSymbolicLink]);
    CHECK([FILES moveItemAtURL:[NSURL fileURLWithPath:linked] toURL:[NSURL fileURLWithPath:moved] error:&error] && ![FILES fileExistsAtPath:linked]);
    CHECK(![FILES moveItemAtPath:moved toPath:copy error:&error] && error.code == NSFileWriteFileExistsError && [FILES fileExistsAtPath:moved]);
    NSURL *web = [NSURL URLWithString:@"https://a.example/"];
    CHECK(![FILES copyItemAtURL:web toURL:[NSURL fileURLWithPath:none] error:&error] && error.code == NSFileReadUnsupportedSchemeError);
    CHECK(![FILES copyItemAtURL:[NSURL fileURLWithPath:copy] toURL:web error:&error] && error.code == NSFileWriteUnsupportedSchemeError);

    // The delegate decides on each item.
    NSFileManager *own = [NSFileManager new];
    Watcher *watcher = [Watcher new];
    own.delegate = watcher;
    watcher.refused = @"sub";
    CHECK([own copyItemAtPath:tree toPath:linked error:&error] && [sorted(watcher.asked) isEqual:@[ @"a", @"link", @"sub", @"tree" ]]);
    CHECK([sorted([FILES subpathsAtPath:linked]) isEqual:@[ @"a", @"link" ]]);
    watcher.refused = nil;
    CHECK(![own copyItemAtPath:tree toPath:linked error:&error] && watcher.code == NSFileWriteFileExistsError);
    watcher.goes_on = YES;
    CHECK([own copyItemAtPath:tree toPath:linked error:&error] && has([linked stringByAppendingPathComponent:@"sub/b"], "B"));
    watcher.refused = @"linked";
    CHECK([own removeItemAtPath:linked error:&error] && [FILES fileExistsAtPath:linked]);
    return [FILES removeItemAtURL:[NSURL fileURLWithPath:linked] error:&error] && ![FILES fileExistsAtPath:linked];
}

static BOOL check_other_volume(NSString *folder, NSString *other) {
    NSString *tree = [folder stringByAppendingPathComponent:@"far"], *place = [other stringByAppendingPathComponent:@"far"];
    NSError *error = nil;
    CHECK(make_tree(tree));
    NSFileManager *own = [NSFileManager new];
    Watcher *watcher = [Watcher new];
    own.delegate = watcher;
    watcher.refused = @"a";
    CHECK([own moveItemAtPath:tree toPath:place error:&error] && ![FILES fileExistsAtPath:[place stringByAppendingPathComponent:@"a"]]);
    CHECK(has([tree stringByAppendingPathComponent:@"a"], "A")); // not lost
    CHECK([FILES removeItemAtPath:place error:&error] && [FILES moveItemAtPath:tree toPath:place error:&error]);
    CHECK(![FILES fileExistsAtPath:tree] && [FILES subpathsAtPath:place].count == 4 && has([place stringByAppendingPathComponent:@"sub/b"], "B"));
    return YES;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        NSString *folder = [NSString stringWithUTF8String:arguments[1]];
        if (!check_attributes(folder) || !check_operations(folder)) return 1;
        return count < 3 || check_other_volume(folder, [NSString stringWithUTF8String:arguments[2]]) ? 42 : 1;
    }
}
