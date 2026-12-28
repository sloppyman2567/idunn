// NSFileManager and NSDirectoryEnumerator.
#include "File.h"

typedef struct DIR DIR;
struct dirent {
    unsigned long long number, offset;
    unsigned short record_size, name_size;
    unsigned char kind;
    char name[1024];
};
DIR *opendir(const char *path);
struct dirent *readdir(DIR *directory);
int closedir(DIR *directory);
int mkdir(const char *path, unsigned short mode);
int rmdir(const char *path);
int unlink(const char *path);
int chdir(const char *path);
int access(const char *path, int mode);
char *getcwd(char *buffer, size_t size);
enum { EXISTS = 17 };

NSString *idunn_current_folder(void) {
    char path[4096];
    NSString *result = getcwd(path, sizeof path) ? [NSString stringWithUTF8String:path] : nil;
    return result ? result : @"/";
}

// The names in a folder without "." and "..", or nil and errno.
static NSArray *names_in(NSString *path) {
    DIR *directory = opendir(path.fileSystemRepresentation);
    if (!directory) return nil;
    NSMutableArray *names = [NSMutableArray array];
    for (struct dirent *entry; (entry = readdir(directory));) {
        if (strcmp(entry->name, ".") == 0 || strcmp(entry->name, "..") == 0) continue;
        NSString *name = [NSString stringWithUTF8String:entry->name];
        if (name) [names addObject:name]; // macOS has no names that are not UTF-8
    }
    closedir(directory);
    return names;
}

// ---- NSDirectoryEnumerator ----

@implementation NSDirectoryEnumerator
- (void)skipDescendants {
}
@end

@interface IdunnFolderEnumerator : NSDirectoryEnumerator {
    @package
    NSDirectoryEnumerationOptions options;
    BOOL (^handler)(NSURL *, NSError *);
    // The folders that are open, with what is left of each.
    NSMutableArray *folders, *rests;
    NSString *entered; // the last result, if its contents come next
}
@end
@implementation IdunnFolderEnumerator
// Returns NO if the program's handler wants to stop.
- (BOOL)open:(NSString *)path {
    NSArray *names = names_in(path);
    if (!names) {
        NSError *error;
        idunn_file_error(&error, path, NO);
        return !handler || handler([NSURL fileURLWithPath:path isDirectory:YES], error);
    }
    [folders addObject:path];
    [rests addObject:[names objectEnumerator]];
    return YES;
}
- (id)nextObject {
    if (entered) {
        NSString *path = entered;
        entered = nil;
        if (![self open:path]) [folders removeAllObjects];
    }
    while (folders.count) {
        NSString *name = [rests.lastObject nextObject];
        if (!name) {
            [folders removeLastObject];
            [rests removeLastObject];
            continue;
        }
        if (options & NSDirectoryEnumerationSkipsHiddenFiles && [name hasPrefix:@"."]) continue;
        NSString *path = [folders.lastObject stringByAppendingPathComponent:name];
        struct status status;
        BOOL is_folder = lstat(path.fileSystemRepresentation, &status) == 0 && is_directory(&status);
        if (is_folder && !(options & NSDirectoryEnumerationSkipsSubdirectoryDescendants)) entered = path;
        return [NSURL fileURLWithPath:path isDirectory:is_folder];
    }
    return nil;
}
- (void)skipDescendants {
    entered = nil;
}
@end

// ---- NSFileManager ----

@implementation NSFileManager
+ (NSFileManager *)defaultManager {
    static NSFileManager *manager;
    static long once;
    idunn_once(&once, ^{
        manager = [self new];
    });
    return manager;
}
- (NSString *)currentDirectoryPath {
    return idunn_current_folder();
}
- (BOOL)changeCurrentDirectoryPath:(NSString *)path {
    return chdir(path.fileSystemRepresentation) == 0;
}
- (BOOL)fileExistsAtPath:(NSString *)path {
    return [self fileExistsAtPath:path isDirectory:NULL];
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)is_folder {
    struct status status;
    if (!path || stat(path.fileSystemRepresentation, &status)) return NO;
    if (is_folder) *is_folder = is_directory(&status);
    return YES;
}
- (BOOL)isReadableFileAtPath:(NSString *)path {
    return path && access(path.fileSystemRepresentation, 4) == 0;
}
- (BOOL)isWritableFileAtPath:(NSString *)path {
    return path && access(path.fileSystemRepresentation, 2) == 0;
}
- (BOOL)isExecutableFileAtPath:(NSString *)path {
    return path && access(path.fileSystemRepresentation, 1) == 0;
}
- (NSData *)contentsAtPath:(NSString *)path {
    return path ? [NSData dataWithContentsOfFile:path] : nil;
}
- (BOOL)createDirectoryAtPath:(NSString *)path
    withIntermediateDirectories:(BOOL)intermediate
                     attributes:(NSDictionary *)attributes
                          error:(NSError **)error {
    if (mkdir(path.fileSystemRepresentation, 0777) == 0) return YES;
    int reason = errno;
    BOOL is_folder = NO;
    if (intermediate && reason == EXISTS && [self fileExistsAtPath:path isDirectory:&is_folder] && is_folder) return YES;
    NSString *parent = path.stringByDeletingLastPathComponent;
    if (intermediate && parent.length && ![self fileExistsAtPath:parent]) {
        if (![self createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
        if (mkdir(path.fileSystemRepresentation, 0777) == 0) return YES;
        reason = errno;
    }
    errno = reason;
    return idunn_file_error(error, path, YES);
}
// A folder goes with all that is in it. Links are not followed.
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error {
    struct status status;
    if (lstat(path.fileSystemRepresentation, &status)) return idunn_file_error(error, path, YES);
    if (!is_directory(&status)) {
        return unlink(path.fileSystemRepresentation) == 0 || idunn_file_error(error, path, YES);
    }
    NSArray *names = names_in(path);
    if (!names) return idunn_file_error(error, path, YES);
    for (NSString *name in names) {
        if (![self removeItemAtPath:[path stringByAppendingPathComponent:name] error:error]) return NO;
    }
    return rmdir(path.fileSystemRepresentation) == 0 || idunn_file_error(error, path, YES);
}
- (NSString *)stringWithFileSystemRepresentation:(const char *)path length:(NSUInteger)length {
    return [[NSString alloc] initWithBytes:path length:length encoding:NSUTF8StringEncoding];
}
- (const char *)fileSystemRepresentationWithPath:(NSString *)path {
    return path.fileSystemRepresentation;
}
- (NSArray *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    NSArray *names = names_in(path);
    if (!names) idunn_file_error(error, path, NO);
    return names;
}
- (NSDirectoryEnumerator *)enumeratorAtURL:(NSURL *)url
                includingPropertiesForKeys:(NSArray *)keys
                                   options:(NSDirectoryEnumerationOptions)options
                              errorHandler:(BOOL (^)(NSURL *, NSError *))handler {
    IdunnFolderEnumerator *enumerator = [IdunnFolderEnumerator new];
    enumerator->options = options;
    enumerator->handler = [handler copy];
    enumerator->folders = [NSMutableArray array];
    enumerator->rests = [NSMutableArray array];
    enumerator->entered = url.path;
    return enumerator;
}
@end
