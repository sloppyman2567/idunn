// NSFileHandle, without waiting in the background.
#include "File.h"

long lseek(int fd, long offset, int whence);
int ftruncate(int fd, long size);
int fsync(int fd);
enum { WRITE_ONLY = 1, READ_WRITE = 2, FROM_START = 0, FROM_HERE = 1, FROM_END = 2 };

@implementation NSFileHandle {
    int fd; // -1 after closeFile
    BOOL closes;
}
- (instancetype)initWithFileDescriptor:(int)descriptor closeOnDealloc:(BOOL)should_close {
    if (!(self = [super init])) return nil;
    fd = descriptor;
    closes = should_close;
    return self;
}
- (instancetype)initWithFileDescriptor:(int)descriptor {
    return [self initWithFileDescriptor:descriptor closeOnDealloc:NO];
}
- (void)dealloc {
    if (closes && fd >= 0) close(fd);
}
+ (instancetype)idunnOpen:(NSString *)path flags:(int)flags {
    int descriptor = path ? open(path.fileSystemRepresentation, flags) : -1;
    return descriptor < 0 ? nil : [[self alloc] initWithFileDescriptor:descriptor closeOnDealloc:YES];
}
+ (instancetype)fileHandleForReadingAtPath:(NSString *)path {
    return [self idunnOpen:path flags:0];
}
+ (instancetype)fileHandleForWritingAtPath:(NSString *)path {
    return [self idunnOpen:path flags:WRITE_ONLY];
}
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)path {
    return [self idunnOpen:path flags:READ_WRITE];
}
+ (instancetype)idunnOpenURL:(NSURL *)url flags:(int)flags error:(NSError **)error {
    if (!url.isFileURL) {
        NSInteger code = flags ? NSFileWriteUnsupportedSchemeError : NSFileReadUnsupportedSchemeError;
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil];
        return nil;
    }
    NSFileHandle *handle = [self idunnOpen:url.path flags:flags];
    if (!handle) idunn_file_error(error, url.path, flags != 0);
    return handle;
}
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error {
    return [self idunnOpenURL:url flags:0 error:error];
}
+ (instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error {
    return [self idunnOpenURL:url flags:WRITE_ONLY error:error];
}
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error {
    return [self idunnOpenURL:url flags:READ_WRITE error:error];
}
#define STANDARD(name, number)                                                                     \
    +(NSFileHandle *)name {                                                                        \
        static NSFileHandle *handle;                                                               \
        static long once;                                                                          \
        idunn_once(&once, ^{                                                                       \
            handle = [[NSFileHandle alloc] initWithFileDescriptor:number];                         \
        });                                                                                        \
        return handle;                                                                             \
    }
STANDARD(fileHandleWithStandardInput, 0)
STANDARD(fileHandleWithStandardOutput, 1)
STANDARD(fileHandleWithStandardError, 2)
STANDARD(fileHandleWithNullDevice, open("/dev/null", READ_WRITE))

- (int)fileDescriptor {
    return fd;
}
- (void)check:(BOOL)is_fine method:(SEL)method {
    if (is_fine) return;
    [NSException raise:NSFileHandleOperationException
                format:@"*** -[NSFileHandle %s]: %s", sel_getName(method), strerror(errno)];
}
- (NSData *)readDataOfLength:(NSUInteger)length {
    NSData *data = idunn_read(fd, length);
    [self check:data != nil method:_cmd];
    return data;
}
- (NSData *)readDataToEndOfFile {
    return [self readDataOfLength:NSNotFound];
}
// What is there now, after waiting for something.
- (NSData *)availableData {
    long read(int fd, void *buffer, size_t size);
    enum { MOST = 65536 };
    NSMutableData *data = [NSMutableData data];
    [data setLength:MOST];
    long count;
    do count = read(fd, data.mutableBytes, MOST);
    while (count < 0 && errno == 4);
    [self check:count >= 0 method:_cmd];
    [data setLength:(NSUInteger)count];
    return data;
}
- (void)writeData:(NSData *)data {
    [self check:idunn_write(fd, data.bytes, data.length) method:_cmd];
}
- (unsigned long long)offsetInFile {
    long offset = lseek(fd, 0, FROM_HERE);
    [self check:offset >= 0 method:_cmd];
    return (unsigned long long)offset;
}
- (unsigned long long)seekToEndOfFile {
    long offset = lseek(fd, 0, FROM_END);
    [self check:offset >= 0 method:_cmd];
    return (unsigned long long)offset;
}
- (void)seekToFileOffset:(unsigned long long)offset {
    [self check:lseek(fd, (long)offset, FROM_START) >= 0 method:_cmd];
}
- (void)truncateFileAtOffset:(unsigned long long)offset {
    [self check:ftruncate(fd, (long)offset) == 0 method:_cmd];
    [self seekToFileOffset:offset];
}
- (void)synchronizeFile {
    [self check:fsync(fd) == 0 method:_cmd];
}
- (void)closeFile {
    if (fd >= 0) close(fd);
    fd = -1;
}
@end
