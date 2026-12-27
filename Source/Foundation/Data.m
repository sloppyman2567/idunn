// NSData and NSMutableData.
#include "File.h"

long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
int rename(const char *from, const char *to);
int unlink(const char *path);
enum { O_WRONLY = 1, O_CREAT = 0x200, O_TRUNC = 0x400, O_EXCL = 0x800, EINTR = 4 };

@implementation NSData
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length {
    if (!(self = [super init])) return nil;
    memory = idunn_allocate(length + 1); // never NULL
    size = room = length;
    if (length) memcpy(memory, bytes, length);
    return self;
}
- (instancetype)init {
    return [self initWithBytes:NULL length:0];
}
- (void)dealloc {
    free(memory);
}
- (NSUInteger)length {
    return size;
}
- (const void *)bytes {
    return memory;
}
- (id)copyWithZone:(void *)zone {
    if ([self class] == [NSData class]) return self;
    return [[NSData alloc] initWithBytes:self.bytes length:self.length];
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableData alloc] initWithBytes:self.bytes length:self.length];
}
- (BOOL)isEqual:(id)object {
    return object == self || ([object isKindOfClass:[NSData class]] && [self isEqualToData:object]);
}
- (NSUInteger)hash {
    NSUInteger hash = self.length;
    const unsigned char *bytes = self.bytes;
    for (NSUInteger i = 0; i < self.length && i < 80; i++) hash = hash * 31 + bytes[i];
    return hash;
}
// "{length = 3, bytes = 0x010203}", with at most 24 bytes.
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithFormat:@"{length = %lu, bytes = 0x", self.length];
    const unsigned char *bytes = self.bytes;
    for (NSUInteger i = 0; i < self.length; i++) {
        if (self.length > 24 && i == 16) {
            [text appendString:@" ... "];
            i = self.length - 8;
        }
        [text appendFormat:@"%02x", bytes[i]];
    }
    [text appendString:@"}"];
    return text;
}
@end

@implementation NSData (Using)
+ (instancetype)data {
    return [[self alloc] init];
}
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length {
    return [[self alloc] initWithBytes:bytes length:length];
}
// `bytes` comes from malloc and belongs to the object from now on.
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length {
    NSData *data = [[self alloc] init];
    free(data->memory);
    data->memory = bytes;
    data->size = data->room = length;
    return data;
}
NSData *idunn_read(int fd, NSUInteger limit) {
    size_t count = 0, room = limit < 65536 ? limit + 1 : 65536;
    char *bytes = idunn_allocate(room);
    while (count < limit) {
        size_t size = room - count < limit - count ? room - count : limit - count;
        long result = read(fd, bytes + count, size);
        if (result < 0 && errno == EINTR) continue;
        if (result < 0) {
            int reason = errno;
            free(bytes);
            errno = reason;
            return nil;
        }
        if (!result) break;
        count += (size_t)result;
        if (count == room) bytes = idunn_grow(bytes, room *= 2);
    }
    return [NSData dataWithBytesNoCopy:bytes length:count];
}
BOOL idunn_write(int fd, const void *from, NSUInteger size) {
    for (const char *bytes = from; size;) {
        long result = write(fd, bytes, size);
        if (result < 0 && errno == EINTR) continue;
        if (result <= 0) return NO;
        bytes += result;
        size -= (size_t)result;
    }
    return YES;
}
+ (instancetype)dataWithContentsOfFile:(NSString *)path options:(NSUInteger)options error:(NSError **)error {
    int fd = open(path.fileSystemRepresentation, 0);
    if (fd < 0) {
        idunn_file_error(error, path, NO);
        return nil;
    }
    NSData *data = idunn_read(fd, NSNotFound);
    if (!data) idunn_file_error(error, path, NO);
    close(fd);
    // A program may have asked for data that can change.
    return !data || self == [NSData class] ? data : [[self alloc] initWithBytes:data.bytes length:data.length];
}
+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    return [self dataWithContentsOfFile:path options:0 error:NULL];
}
+ (instancetype)dataWithContentsOfURL:(NSURL *)url {
    return url.isFileURL ? [self dataWithContentsOfFile:url.path] : nil;
}
- (BOOL)isEqualToData:(NSData *)other {
    return other && self.length == other.length && memcmp(self.bytes, other.bytes, self.length) == 0;
}
- (NSData *)subdataWithRange:(NSRange)range {
    if (range.location > self.length || range.length > self.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, self.length);
    }
    return [NSData dataWithBytes:(const char *)self.bytes + range.location length:range.length];
}

// Atomically means that the file is either the old one or complete.
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically {
    NSString *target = path;
    int fd;
    if (atomically) {
        static int number;
        int unique = __atomic_add_fetch(&number, 1, __ATOMIC_RELAXED);
        int identifier = [NSProcessInfo processInfo].processIdentifier;
        target = [path stringByAppendingFormat:@".tmp-%d-%d", identifier, unique];
        fd = open(target.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0666);
    } else {
        fd = open(target.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    }
    if (fd < 0) return NO;
    BOOL is_done = idunn_write(fd, self.bytes, self.length);
    is_done = close(fd) == 0 && is_done;
    if (is_done && atomically) {
        is_done = rename(target.fileSystemRepresentation, path.fileSystemRepresentation) == 0;
    }
    if (!is_done && atomically) unlink(target.fileSystemRepresentation);
    return is_done;
}
@end

@implementation NSMutableData
+ (instancetype)dataWithCapacity:(NSUInteger)capacity {
    return [[self alloc] init];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes length:(NSUInteger)length {
    NSUInteger old = size;
    if (range.location > old || range.length > old - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, old);
    }
    NSUInteger end = range.location + range.length;
    if (length > range.length) [self setLength:old - range.length + length];
    char *at = (char *)memory + range.location;
    memmove(at + length, (char *)memory + end, old - end);
    if (bytes) {
        memmove(at, bytes, length);
    } else {
        memset(at, 0, length);
    }
    size = old - range.length + length;
}
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes {
    [self replaceBytesInRange:range withBytes:bytes length:range.length];
}
- (void *)mutableBytes {
    return memory;
}
- (void)setLength:(NSUInteger)length {
    if (length > room) {
        room = length + length / 2 + 16;
        memory = idunn_grow(memory, room + 1);
    }
    if (length > size) memset((char *)memory + size, 0, length - size);
    size = length;
}
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length {
    NSUInteger old = size;
    [self setLength:old + length];
    if (length) memcpy((char *)memory + old, bytes, length);
}
- (void)appendData:(NSData *)data {
    NSData *more = [data copy]; // it can be this object
    [self appendBytes:more.bytes length:more.length];
}
@end
