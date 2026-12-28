// Files are replaced as a whole, so reading one needs no lock.
#include "PrivateList.h"
#include "File.h"

int fsync(int fd);
int flock(int fd, int operation);
int rename(const char *from, const char *to);
enum { O_WRONLY = 1, O_CREAT = 0x200, O_TRUNC = 0x400, LOCK_EX = 2, EINTR = 4 };

static NSString *path_of(NSString *folder) { return [[NSHomeDirectory() stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:folder]; }
static NSString *file_in(NSString *folder, NSString *name) {
    name = [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [path_of(folder) stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]];
}
NSString *idunn_private_name(void) {
    NSString *name = [NSBundle mainBundle].bundleIdentifier;
    return name.length ? name : [NSProcessInfo processInfo].processName;
}
NSMutableArray *idunn_private_list(NSString *folder, NSString *name) {
    NSString *path = file_in(folder, name);
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:path];
    id items = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
    if (![items isKindOfClass:[NSArray class]]) return nil;
    for (id each in items) {
        if (![each isKindOfClass:[NSDictionary class]]) return nil;
    }
    return [items mutableCopy];
}
static BOOL save(NSArray *items, NSString *path) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:items format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSString *next = [path stringByAppendingString:@".new"];
    const int fd = data ? open(next.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600) : -1;
    if (fd < 0) return NO;
    const BOOL is_written = idunn_write(fd, data.bytes, data.length) && !fsync(fd);
    close(fd);
    return is_written && !rename(next.fileSystemRepresentation, path.fileSystemRepresentation);
}
int idunn_change_private_list(NSString *folder, NSString *name, int (^work)(NSMutableArray *items)) {
    NSString *path = path_of(folder);
    [[NSFileManager defaultManager] createDirectoryAtPath:path
                              withIntermediateDirectories:YES
                                               attributes:@{NSFilePosixPermissions : @0700}
                                                    error:NULL];
    const int lock = open(path.fileSystemRepresentation, 0);
    if (lock < 0) return PRIVATE_LIST_NO_FOLDER;
    while (flock(lock, LOCK_EX) && errno == EINTR) {
    }
    NSMutableArray *items = idunn_private_list(folder, name);
    int status = items ? work(items) : PRIVATE_LIST_BROKEN;
    if (!status && !save(items, file_in(folder, name))) status = PRIVATE_LIST_BROKEN;
    close(lock);
    return status;
}
