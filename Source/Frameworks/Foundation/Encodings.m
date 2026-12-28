// Strings as bytes: other encodings, files, and percent signs in URLs.
#include "Text.h"

@implementation NSString (Encodings)
// What does not fit becomes a question mark, if that is wanted.
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy {
    NSData *data = [self dataUsingEncoding:encoding];
    unichar limit = encoding == NSASCIIStringEncoding ? 0x7f : encoding == NSISOLatin1StringEncoding ? 0xff : 0;
    if (data || !lossy || !limit) return data;
    NSMutableData *result = [NSMutableData new];
    OPEN(self, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar unit = idunn_unit(&text, i);
        if (unit >> 10 == 0xdc00 >> 10 && i) continue; // the second half of a character
        unsigned char byte = unit > limit ? '?' : (unsigned char)unit;
        [result appendBytes:&byte length:1];
    }
    return [result copy];
}
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding {
    return [self dataUsingEncoding:encoding] != nil;
}
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding) return self.length;
    return self.length * (encoding == NSUTF8StringEncoding ? 3 : 2);
}
- (NSStringEncoding)fastestEncoding {
    return self.smallestEncoding;
}
- (NSStringEncoding)smallestEncoding {
    return [self canBeConvertedToEncoding:NSASCIIStringEncoding] ? NSASCIIStringEncoding : NSUnicodeStringEncoding;
}
// The text lives as long as the autorelease pool.
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding {
    __autoreleasing NSMutableData *data = [[self dataUsingEncoding:encoding] mutableCopy];
    [data setLength:data.length + 2]; // zeros for the end, also of wide characters
    return data.bytes;
}
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)size encoding:(NSStringEncoding)encoding {
    NSData *data = [self dataUsingEncoding:encoding];
    if (!data || data.length >= size) return NO;
    memcpy(buffer, data.bytes, data.length);
    buffer[data.length] = 0;
    return YES;
}
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)size {
    return [self getCString:buffer maxLength:size encoding:NSUTF8StringEncoding];
}

- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)characters {
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    struct units out = {0};
    for (NSUInteger i = 0; i < data.length; i++) {
        if (bytes[i] < 0x80 && [characters characterIsMember:bytes[i]]) {
            idunn_append(&out, bytes[i]);
            continue;
        }
        idunn_append(&out, '%');
        idunn_append(&out, (unichar)"0123456789ABCDEF"[bytes[i] >> 4]);
        idunn_append(&out, (unichar)"0123456789ABCDEF"[bytes[i] & 15]);
    }
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}
static int digit(unsigned char c) {
    return c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1;
}
// nil if a percent sign has no digits, or if the bytes are not UTF-8.
- (NSString *)stringByRemovingPercentEncoding {
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    NSMutableData *result = [NSMutableData new];
    for (NSUInteger i = 0; i < data.length; i++) {
        unsigned char byte = bytes[i];
        if (byte == '%') {
            if (i + 2 >= data.length || digit(bytes[i + 1]) < 0 || digit(bytes[i + 2]) < 0) return nil;
            byte = (unsigned char)(digit(bytes[i + 1]) << 4 | digit(bytes[i + 2]));
            i += 2;
        }
        [result appendBytes:&byte length:1];
    }
    return [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding];
}

// The older kind, as in CFURL.c. `kept` stay as they are, and `added` get escapes too.
NSString *idunn_add_escapes(NSString *string, NSString *kept, NSString *added, NSStringEncoding encoding) {
    static const char legal[] = "!$&'()*+,-./0123456789:;=?@ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz~";
    NSMutableString *result = [NSMutableString string];
    NSUInteger size;
    for (NSUInteger at = 0; at < string.length; at += size) {
        unichar c = [string characterAtIndex:at];
        size = c >= 0xd800 && c < 0xdc00 && at + 1 < string.length ? 2 : 1;
        NSString *part = [string substringWithRange:NSMakeRange(at, size)];
        BOOL is_legal = c && c < 0x80 && strchr(legal, c);
        if (is_legal ? !added || ![added rangeOfString:part].length : kept && [kept rangeOfString:part].length) {
            [result appendString:part];
            continue;
        }
        NSData *data = [part dataUsingEncoding:encoding];
        if (!data) return nil;
        for (NSUInteger i = 0; i < data.length; i++) [result appendFormat:@"%%%02X", ((const unsigned char *)data.bytes)[i]];
    }
    return result;
}
// Characters in `kept` stay escaped. nil if an escape is wrong.
NSString *idunn_replace_escapes(NSString *string, NSString *kept, NSStringEncoding encoding) {
    NSMutableString *result = [NSMutableString string];
    NSUInteger length = string.length;
    for (NSUInteger at = 0; at < length;) {
        NSRange sign = [string rangeOfString:@"%" options:NSLiteralSearch range:NSMakeRange(at, length - at)];
        NSUInteger next = sign.length ? sign.location : length;
        [result appendString:[string substringWithRange:NSMakeRange(at, next - at)]];
        NSMutableData *data = [NSMutableData data];
        for (at = next; at < length && [string characterAtIndex:at] == '%'; at += 3) {
            unichar high = at + 2 < length ? [string characterAtIndex:at + 1] : 0, low = at + 2 < length ? [string characterAtIndex:at + 2] : 0;
            if (high > 127 || low > 127 || digit((unsigned char)high) < 0 || digit((unsigned char)low) < 0) return nil;
            unsigned char byte = (unsigned char)(digit((unsigned char)high) << 4 | digit((unsigned char)low));
            [data appendBytes:&byte length:1];
        }
        NSString *text = [[NSString alloc] initWithData:data encoding:encoding];
        if (!text) return nil;
        // All of the text is escaped again, except for what is not kept.
        for (NSUInteger i = 0; i < text.length; i++) {
            NSString *part = [text substringWithRange:NSMakeRange(i, 1)];
            BOOL is_kept = kept.length && [kept rangeOfString:part].length;
            [result appendString:is_kept ? idunn_add_escapes(part, nil, part, encoding) : part];
        }
    }
    return result;
}
- (NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)encoding {
    return idunn_add_escapes(self, nil, nil, encoding);
}
- (NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)encoding {
    return idunn_replace_escapes(self, @"", encoding);
}

static BOOL wrong_encoding(NSInteger code, NSString *path, NSStringEncoding encoding, NSError **error) {
    NSDictionary *info = @{NSFilePathErrorKey : path, NSStringEncodingErrorKey : @(encoding)};
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    return NO;
}
- (instancetype)initWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)encoding error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:error];
    if (!data) return nil;
    self = [self initWithData:data encoding:encoding];
    if (!self) wrong_encoding(NSFileReadInapplicableStringEncodingError, path, encoding, error);
    return self;
}
+ (instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)encoding error:(NSError **)error {
    return [[self alloc] initWithContentsOfFile:path encoding:encoding error:error];
}
+ (instancetype)stringWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error {
    return [[self alloc] initWithContentsOfURL:url encoding:encoding error:error];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error {
    if (url.isFileURL) return [self initWithContentsOfFile:url.path encoding:encoding error:error];
    NSData *data = [[NSData alloc] initWithContentsOfURL:url options:0 error:error];
    return data ? [self initWithData:data encoding:encoding] : nil;
}
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error {
    NSData *data = [self dataUsingEncoding:encoding];
    if (!data) return wrong_encoding(NSFileWriteInapplicableStringEncodingError, path, encoding, error);
    return [data writeToFile:path options:atomically ? NSDataWritingAtomic : 0 error:error];
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically encoding:(NSStringEncoding)encoding error:(NSError **)error {
    if (url.isFileURL) return [self writeToFile:url.path atomically:atomically encoding:encoding error:error];
    return [[self dataUsingEncoding:encoding] writeToURL:url options:0 error:error];
}
@end
