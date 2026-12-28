// Base64, as in RFC 4648.
#include "Foundation.h"

static const char digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static int value_of(unsigned char c) {
    const char *at = c ? strchr(digits, c) : NULL;
    return at ? (int)(at - digits) : -1;
}

@implementation NSData (Base64)
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)options {
    const unsigned char *bytes = self.bytes;
    NSUInteger total = self.length, line = options & NSDataBase64Encoding64CharacterLineLength ? 64
                                          : options & NSDataBase64Encoding76CharacterLineLength ? 76 : 0;
    BOOL has_return = options & NSDataBase64EncodingEndLineWithCarriageReturn;
    BOOL has_feed = options & NSDataBase64EncodingEndLineWithLineFeed;
    const char *line_end = has_return == has_feed ? "\r\n" : has_return ? "\r" : "\n";
    size_t end_size = strlen(line_end);

    NSUInteger length = (total + 2) / 3 * 4;
    if (line && length) length += (length - 1) / line * end_size;
    char *text = idunn_allocate(length + 1), *out = text;
    NSUInteger column = 0;
    for (NSUInteger i = 0; i < total; i += 3) {
        if (line && column == line) {
            memcpy(out, line_end, end_size);
            out += end_size;
            column = 0;
        }
        unsigned group = (unsigned)bytes[i] << 16;
        if (i + 1 < total) group |= (unsigned)bytes[i + 1] << 8;
        if (i + 2 < total) group |= bytes[i + 2];
        *out++ = digits[group >> 18];
        *out++ = digits[group >> 12 & 63];
        *out++ = i + 1 < total ? digits[group >> 6 & 63] : '=';
        *out++ = i + 2 < total ? digits[group & 63] : '=';
        column += 4;
    }
    return [NSData dataWithBytesNoCopy:text length:length];
}
- (NSString *)base64Encoding {
    return [self base64EncodedStringWithOptions:0];
}
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options {
    NSData *data = [self base64EncodedDataWithOptions:options];
    return [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
}

- (instancetype)initWithBase64EncodedData:(NSData *)data options:(NSDataBase64DecodingOptions)options {
    const unsigned char *text = data.bytes;
    unsigned char *bytes = idunn_allocate(data.length / 4 * 3 + 3);
    NSUInteger total = 0, count = 0, padding = 0;
    unsigned group = 0;
    BOOL is_valid = data != nil;
    for (NSUInteger i = 0; is_valid && i < data.length; i++) {
        int value = value_of(text[i]);
        if (value < 0 && text[i] != '=') {
            is_valid = options & NSDataBase64DecodingIgnoreUnknownCharacters;
            continue;
        }
        if (value < 0) {
            padding++;
        } else if (padding) {
            is_valid = NO; // nothing comes after the end
        }
        group = group << 6 | (value < 0 ? 0 : (unsigned)value);
        if (++count % 4) continue;
        if (padding > 2) is_valid = NO;
        for (unsigned part = 0; part + padding < 3; part++) bytes[total++] = (unsigned char)(group >> (16 - 8 * part));
        group = 0;
    }
    if (count % 4) is_valid = NO;
    self = is_valid ? [self initWithBytes:bytes length:total] : nil;
    free(bytes);
    return self;
}
- (instancetype)initWithBase64EncodedString:(NSString *)text options:(NSDataBase64DecodingOptions)options {
    return [self initWithBase64EncodedData:[text dataUsingEncoding:NSUTF8StringEncoding] options:options];
}
@end
