// NSData and NSMutableData.
#include "File.h"

long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
int rename(const char *from, const char *to);
int unlink(const char *path);
int munmap(void *start, size_t size);
enum { O_WRONLY = 1, O_CREAT = 0x200, O_TRUNC = 0x400, O_EXCL = 0x800, EINTR = 4 };

// How memory from elsewhere is given back.
const NSDataDeallocator NSDataDeallocatorVM = ^(void *bytes, NSUInteger length) { munmap(bytes, length); };
const NSDataDeallocator NSDataDeallocatorUnmap = ^(void *bytes, NSUInteger length) { munmap(bytes, length); };
const NSDataDeallocator NSDataDeallocatorFree = ^(void *bytes, NSUInteger length) { free(bytes); };
const NSDataDeallocator NSDataDeallocatorNone = ^(void *bytes, NSUInteger length) {};

@implementation NSData
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length {
    if (!(self = [super init])) return nil;
    memory = idunn_allocate(length + 1); // never NULL
    size = room = length;
    if (length) memcpy(memory, bytes, length);
    return self;
}
// Calls no other method of `self`: a subclass in Swift may not have it.
- (instancetype)init {
    if ((self = [super init])) memory = idunn_allocate(1);
    return self;
}
- (void)dealloc {
    if (deallocator) deallocator(memory, size);
    else free(memory);
}
- (NSUInteger)length {
    return size;
}
- (const void *)bytes {
    return memory;
}
- (id)copyWithZone:(void *)zone {
    // Memory that is only lent may change or go away, so CoreFoundation's CFData.c copies it too.
    BOOL is_lent = deallocator == NSDataDeallocatorNone;
    if ([self class] == [NSData class] && !is_lent) return self;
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

static BOOL not_a_file(NSURL *url, NSInteger code, NSError **error) {
    NSDictionary *info = url ? @{NSURLErrorKey : url} : nil;
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    return NO;
}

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
- (instancetype)initWithData:(NSData *)data {
    return [self initWithBytes:data.bytes length:data.length];
}
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length {
    return [self initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)is_owned {
    return [self initWithBytesNoCopy:bytes length:length deallocator:is_owned ? NSDataDeallocatorFree : NSDataDeallocatorNone];
}
- (instancetype)initWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)length
                        deallocator:(void (^)(void *, NSUInteger))block {
    // Data that can change needs memory of its own, which can grow.
    if ([self isKindOfClass:[NSMutableData class]]) {
        self = [self initWithBytes:bytes length:length];
        if (block) block(bytes, length);
        return self;
    }
    if (!(self = [self init])) return nil;
    if (bytes) {
        free(memory);
        memory = bytes;
        size = room = length;
        deallocator = [block ? block : NSDataDeallocatorNone copy];
    } else if (block) {
        block(bytes, length);
    }
    return self;
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    return [self initWithContentsOfFile:path options:0 error:NULL];
}
- (instancetype)initWithContentsOfFile:(NSString *)path options:(NSUInteger)options error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:path options:options error:error];
    return data ? [self initWithData:data] : nil;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    return [self initWithContentsOfURL:url options:0 error:NULL];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error {
    if (url.isFileURL) return [self initWithContentsOfFile:url.path options:options error:error];
    NSURLRequest *request = [NSURLRequest requestWithURL:url];
    if (![NSURLConnection canHandleRequest:request]) return not_a_file(url, NSFileReadUnsupportedSchemeError, error) ? self : nil;
    NSURLResponse *response;
    NSError *problem;
    NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&problem];
    // swift-corelibs-foundation's _NSNonfileURLContentLoader takes these answers.
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
    BOOL is_good = (status >= 200 && status < 400) || status == 101 || status == 401 || status == 407;
    if (data && is_good) return [self initWithData:data];
    if (error) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:url forKey:NSURLErrorKey];
        if (problem) info[NSUnderlyingErrorKey] = problem;
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError userInfo:info];
    }
    return nil;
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
+ (instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error {
    return [[self alloc] initWithContentsOfURL:url options:options error:error];
}
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)free {
    return [[self alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:free];
}
+ (instancetype)dataWithData:(NSData *)data {
    return [[self alloc] initWithData:data];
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

- (void)getBytes:(void *)buffer length:(NSUInteger)length {
    memcpy(buffer, self.bytes, length < self.length ? length : self.length);
}
- (void)getBytes:(void *)buffer range:(NSRange)range {
    if (range.location > self.length || range.length > self.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, self.length);
    }
    memcpy(buffer, (const char *)self.bytes + range.location, range.length);
}
- (NSRange)rangeOfData:(NSData *)part options:(NSDataSearchOptions)options range:(NSRange)range {
    if (range.location > self.length || range.length > self.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, self.length);
    }
    NSUInteger length = part.length, count = range.length - length + 1;
    if (!length || length > range.length) return NSMakeRange(NSNotFound, 0);
    if (options & NSDataSearchAnchored) count = 1;
    const char *bytes = self.bytes, *wanted = part.bytes;
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger at = range.location + i;
        if (options & NSDataSearchBackwards) at = range.location + range.length - length - i;
        if (memcmp(bytes + at, wanted, length) == 0) return NSMakeRange(at, length);
    }
    return NSMakeRange(NSNotFound, 0);
}
// The bytes are always in one piece here.
- (void)enumerateByteRangesUsingBlock:(void (^)(const void *, NSRange, BOOL *))block {
    BOOL stop = NO;
    block(self.bytes, NSMakeRange(0, self.length), &stop);
}
- (BOOL)_isCompact {
    return YES;
}

- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)options error:(NSError **)error {
    BOOL is_done;
    if (options & NSDataWritingWithoutOverwriting) {
        int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0666);
        is_done = fd >= 0 && idunn_write(fd, self.bytes, self.length);
        if (fd >= 0) is_done = close(fd) == 0 && is_done;
    } else {
        is_done = [self writeToFile:path atomically:options & NSDataWritingAtomic];
    }
    return is_done || idunn_file_error(error, path, YES);
}
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)options error:(NSError **)error {
    if (url.isFileURL) return [self writeToFile:url.path options:options error:error];
    return not_a_file(url, NSFileWriteUnsupportedSchemeError, error);
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically {
    return [self writeToURL:url options:atomically ? NSDataWritingAtomic : 0 error:NULL];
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
+ (instancetype)dataWithLength:(NSUInteger)length {
    return [[self alloc] initWithLength:length];
}
- (instancetype)initWithLength:(NSUInteger)length {
    if (!(self = [self init])) return nil;
    [self setLength:length];
    return self;
}
+ (instancetype)dataWithCapacity:(NSUInteger)capacity {
    return [[self alloc] init];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
// These three use only `length`, `mutableBytes` and `setLength:`, which a subclass may
// have of its own.
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes length:(NSUInteger)length {
    NSUInteger old = self.length;
    if (range.location > old || range.length > old - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, old);
    }
    NSUInteger end = range.location + range.length;
    if (length > range.length) [self setLength:old - range.length + length];
    char *at = (char *)self.mutableBytes + range.location;
    memmove(at + length, at + range.length, old - end);
    if (bytes) {
        memmove(at, bytes, length);
    } else {
        memset(at, 0, length);
    }
    if (length < range.length) [self setLength:old - range.length + length];
}
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes {
    [self replaceBytesInRange:range withBytes:bytes length:range.length];
}
- (void *)mutableBytes {
    return memory;
}
- (void)setLength:(NSUInteger)length {
    if (length > room) {
        if (length > (SIZE_MAX - 17) / 3 * 2) abort();
        room = length + length / 2 + 16;
        memory = idunn_grow(memory, room + 1);
    }
    if (length > size) memset((char *)memory + size, 0, length - size);
    size = length;
}
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length {
    NSUInteger old = self.length;
    [self setLength:old + length];
    if (length) memcpy((char *)self.mutableBytes + old, bytes, length);
}
- (void)increaseLengthBy:(NSUInteger)length {
    self.length += length;
}
- (void)resetBytesInRange:(NSRange)range {
    [self replaceBytesInRange:range withBytes:NULL length:range.length];
}
- (void)setData:(NSData *)data {
    NSData *copy = [data copy]; // it can be this object
    [self replaceBytesInRange:NSMakeRange(0, self.length) withBytes:copy.bytes length:copy.length];
}
- (void)appendData:(NSData *)data {
    NSData *more = [data copy]; // it can be this object
    [self appendBytes:more.bytes length:more.length];
}
@end
