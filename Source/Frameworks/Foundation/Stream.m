// NSInputStream for files and data. A CFReadStream is one too.
#include "File.h"

long read(int fd, void *bytes, size_t size);
enum { CLOSE_ON_EXEC = 0x1000000 }; // O_CLOEXEC

@implementation NSStream
- (void)open {
    [self doesNotRecognizeSelector:_cmd];
}
- (void)close {
    [self doesNotRecognizeSelector:_cmd];
}
- (NSStreamStatus)streamStatus {
    [self doesNotRecognizeSelector:_cmd];
    return NSStreamStatusNotOpen;
}
- (NSError *)streamError {
    return nil;
}
@end

@implementation NSInputStream {
    NSString *path;
    NSData *data;
    NSUInteger at; // in the data
    int fd;
    NSStreamStatus status;
    NSError *problem;
}
+ (instancetype)inputStreamWithData:(NSData *)data {
    return [[self alloc] initWithData:data];
}
+ (instancetype)inputStreamWithFileAtPath:(NSString *)path {
    return [[self alloc] initWithFileAtPath:path];
}
+ (instancetype)inputStreamWithURL:(NSURL *)url {
    return [[self alloc] initWithURL:url];
}
- (instancetype)init {
    if ((self = [super init])) fd = -1;
    return self;
}
- (instancetype)initWithData:(NSData *)from {
    if ((self = [self init])) data = from ? [from copy] : [NSData data];
    return self;
}
- (instancetype)initWithFileAtPath:(NSString *)from {
    if (!from) return nil;
    if ((self = [self init])) path = [from copy];
    return self;
}
- (instancetype)initWithURL:(NSURL *)url {
    return url.fileURL ? [self initWithFileAtPath:url.path] : nil;
}
- (void)dealloc {
    if (fd >= 0) close(fd);
}
- (void)fail:(int)reason {
    problem = [NSError errorWithDomain:NSPOSIXErrorDomain code:reason userInfo:nil];
    status = NSStreamStatusError;
}
- (void)open {
    if (status != NSStreamStatusNotOpen) return;
    status = NSStreamStatusOpen;
    if (path && (fd = open(path.fileSystemRepresentation, CLOSE_ON_EXEC)) < 0) [self fail:errno];
}
- (void)close {
    if (status == NSStreamStatusNotOpen) return;
    if (fd >= 0) close(fd);
    fd = -1;
    status = NSStreamStatusClosed;
}
- (NSStreamStatus)streamStatus {
    return status;
}
- (NSError *)streamError {
    return problem;
}
- (BOOL)hasBytesAvailable {
    return status == NSStreamStatusOpen;
}
- (NSInteger)read:(unsigned char *)buffer maxLength:(NSUInteger)most {
    if (status == NSStreamStatusAtEnd) return 0;
    if (status != NSStreamStatusOpen) return -1;
    long count;
    if (path) {
        count = read(fd, buffer, most);
        if (count < 0) [self fail:errno];
        if (count == 0) status = NSStreamStatusAtEnd;
        return count;
    }
    count = (long)(most < data.length - at ? most : data.length - at);
    memcpy(buffer, (const char *)data.bytes + at, (size_t)count);
    at += (NSUInteger)count;
    if (at == data.length) status = NSStreamStatusAtEnd;
    return count;
}
// Only data is in memory already.
- (BOOL)getBuffer:(unsigned char **)buffer length:(NSUInteger *)length {
    if (path || status != NSStreamStatusOpen) return NO;
    *buffer = (unsigned char *)data.bytes + at;
    *length = data.length - at;
    return YES;
}
@end

// ---- CoreFoundation's functions ----

EXPORT const void *CFReadStreamCreateWithFile(const void *allocator, NSURL *url) {
    return (__bridge_retained const void *)[NSInputStream inputStreamWithURL:url];
}
EXPORT BOOL CFReadStreamOpen(NSInputStream *stream) {
    if (stream.streamStatus != NSStreamStatusNotOpen) return NO;
    [stream open];
    return stream.streamStatus != NSStreamStatusError;
}
EXPORT void CFReadStreamClose(NSInputStream *stream) { [stream close]; }
EXPORT NSInteger CFReadStreamGetStatus(NSInputStream *stream) { return (NSInteger)stream.streamStatus; }
EXPORT BOOL CFReadStreamHasBytesAvailable(NSInputStream *stream) { return stream.hasBytesAvailable; }
EXPORT NSInteger CFReadStreamRead(NSInputStream *stream, unsigned char *buffer, NSInteger most) {
    return [stream read:buffer maxLength:(NSUInteger)most];
}
EXPORT const void *CFReadStreamCopyError(NSInputStream *stream) { return (__bridge_retained const void *)stream.streamError; }
