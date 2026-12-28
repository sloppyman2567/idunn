// NSString. The compiler makes constant strings itself, with a layout that
// leaves no room for fields in NSString, so the text is in subclasses.
#include "Text.h"

EXPORT @interface NSConstantString : NSString {
    unsigned kind; // CONSTANT_WIDE for UTF-16
    const void *units;
    NSUInteger count;
}
@end
enum { CONSTANT_WIDE = 0x10 };
// Constant strings have this as their class.
__asm__(".globl ___CFConstantStringClassReference\n"
        ".set ___CFConstantStringClassReference, _OBJC_CLASS_$_NSConstantString");

@interface IdunnString : NSString {
    struct text text; // allocated; a narrow one ends with a zero
}
@end
@interface IdunnMutableString : NSMutableString {
    unichar *units;
    NSUInteger count, room;
}
@end

// ---- Text in general ----

// Swift's NSString subclasses call these functions from -hash. Never send
// -hash back to the string. CoreFoundation hashes at most 96 UTF-16 units,
// in groups of four with a 32-bit contribution and a word-sized accumulator.
static NSUInteger string_hash(const struct text *text, NSUInteger length) {
    NSUInteger hash = length, count = text->length < 96 ? text->length : 96;
    NSUInteger i = 0;
    for (; i + 4 <= count; i += 4) {
        NSUInteger start = i;
        if (text->length > 96 && i >= 32) {
            start = i < 64 ? text->length / 2 - 16 + (i - 32) : text->length - 32 + (i - 64);
        }
        uint32_t group = 0;
        for (NSUInteger j = 0; j < 4; j++) group = group * 257u + idunn_unit(text, start + j);
        hash = hash * 67503105u + group;
    }
    for (; i < count; i++) hash = hash * 257 + idunn_unit(text, i);
    return hash + (hash << (length & 31));
}

EXPORT NSUInteger CFStringHashCString(const unsigned char *bytes, NSInteger length) {
    return length > 0 ? string_hash(&(struct text){(const char *)bytes, NULL, (NSUInteger)length}, (NSUInteger)length) : 0;
}
EXPORT NSUInteger CFStringHashCharacters(const unichar *units, NSInteger length) {
    return length > 0 ? string_hash(&(struct text){NULL, units, (NSUInteger)length}, (NSUInteger)length) : 0;
}
EXPORT NSUInteger CFStringHashNSString(NSString *string) {
    // Swift storage may have to decode UTF-8. Ask for just the three
    // pieces that contribute to the hash, not a copy of the entire string.
    NSUInteger length = string.length;
    unichar units[96];
    if (length <= 96) {
        [string getCharacters:units range:NSMakeRange(0, length)];
    } else {
        [string getCharacters:units range:NSMakeRange(0, 32)];
        [string getCharacters:units + 32 range:NSMakeRange(length / 2 - 16, 32)];
        [string getCharacters:units + 64 range:NSMakeRange(length - 32, 32)];
    }
    return string_hash(&(struct text){NULL, units, length < 96 ? length : 96}, length);
}

BOOL idunn_open_text(NSString *string, struct text *text) {
    if ([string idunnGetText:text]) return NO;
    NSUInteger length = string.length;
    unichar *copy = idunn_allocate((length + 1) * sizeof *copy);
    for (NSUInteger i = 0; i < length; i++) copy[i] = [string characterAtIndex:i];
    *text = (struct text){NULL, copy, length};
    return YES;
}

// Latin, Greek and Cyrillic letters with one simple counterpart.
unichar idunn_lower(unichar c) {
    if (c < 0x80) return c >= 'A' && c <= 'Z' ? c + 32 : c;
    if ((c >= 0xc0 && c <= 0xde && c != 0xd7) || (c >= 0x391 && c <= 0x3ab && c != 0x3a2) ||
        (c >= 0x410 && c <= 0x42f)) {
        return c + 32;
    }
    if (c == 0x178) return 0xff;
    if (c >= 0x400 && c <= 0x40f) return c + 80;
    BOOL even = (c >= 0x100 && c <= 0x137 && c != 0x130) || (c >= 0x14a && c <= 0x177) ||
                (c >= 0x460 && c <= 0x481) || (c >= 0x48a && c <= 0x4bf) ||
                (c >= 0x4d0 && c <= 0x52f) || (c >= 0x1e00 && c <= 0x1e95) ||
                (c >= 0x1ea0 && c <= 0x1eff);
    if (even) return c | 1;
    BOOL odd = (c >= 0x139 && c <= 0x148) || (c >= 0x179 && c <= 0x17e);
    return odd && c & 1 ? c + 1 : c;
}
unichar idunn_upper(unichar c) {
    if (c < 0x80) return c >= 'a' && c <= 'z' ? c - 32 : c;
    if (c == 0xff) return 0x178;
    if (c == 0x3c2) return 0x3a3;
    if (c >= 0xe0 && c <= 0xfe && c != 0xf7) return c - 32;
    if ((c >= 0x3b1 && c <= 0x3cb) || (c >= 0x430 && c <= 0x44f)) return c - 32;
    if (c >= 0x450 && c <= 0x45f) return c - 80;
    if (idunn_lower(c - 1) == c && c - 1 >= 0x100) return c - 1;
    return c;
}

// Returns the number of units, or -1 if the bytes are not UTF-8.
static NSInteger decode_utf8(const unsigned char *bytes, NSUInteger size, unichar *units) {
    NSUInteger count = 0;
    for (NSUInteger at = 0; at < size;) {
        uint32_t first = bytes[at++], value;
        if (first < 0x80) {
            units[count++] = (unichar)first;
            continue;
        }
        int more = first >= 0xf0 && first < 0xf5 ? 3 : first >= 0xe0 ? 2 : 1;
        if (first < 0xc2 || first >= 0xf5 || size - at < (NSUInteger)more) return -1;
        value = first & (0x3f >> more);
        for (int i = 0; i < more; i++) {
            unsigned next = bytes[at++];
            if ((next & 0xc0) != 0x80) return -1;
            value = value << 6 | (next & 0x3f);
        }
        static const uint32_t smallest[] = {0, 0x80, 0x800, 0x10000};
        if (value < smallest[more] || value > 0x10ffff || (value & 0xfffff800) == 0xd800) return -1;
        if (value >= 0x10000) {
            units[count++] = (unichar)(0xd7c0 + (value >> 10));
            value = 0xdc00 | (value & 0x3ff);
        }
        units[count++] = (unichar)value;
    }
    return (NSInteger)count;
}

// Half of a pair that stands alone becomes U+FFFD.
static NSUInteger encode_utf8(const struct text *text, char *out) {
    NSUInteger size = 0;
#define PUT(byte)                                                                                  \
    do {                                                                                           \
        if (out) out[size] = (char)(byte);                                                         \
        size++;                                                                                    \
    } while (0)
    for (NSUInteger i = 0; i < text->length; i++) {
        uint32_t value = idunn_unit(text, i);
        if (value >= 0xd800 && value < 0xe000) {
            uint32_t low = i + 1 < text->length ? idunn_unit(text, i + 1) : 0;
            if (value < 0xdc00 && low >= 0xdc00 && low < 0xe000) {
                value = 0x10000 + ((value & 0x3ff) << 10 | (low & 0x3ff));
                i++;
            } else {
                value = 0xfffd;
            }
        }
        if (value < 0x80) {
            PUT(value);
        } else if (value < 0x800) {
            PUT(0xc0 | value >> 6);
            PUT(0x80 | (value & 0x3f));
        } else if (value < 0x10000) {
            PUT(0xe0 | value >> 12);
            PUT(0x80 | (value >> 6 & 0x3f));
            PUT(0x80 | (value & 0x3f));
        } else {
            PUT(0xf0 | value >> 18);
            PUT(0x80 | (value >> 12 & 0x3f));
            PUT(0x80 | (value >> 6 & 0x3f));
            PUT(0x80 | (value & 0x3f));
        }
    }
    return size;
}

static void check_range(id self, SEL method, NSRange range, NSUInteger length) {
    if (range.location > length || range.length > length - range.location) {
        idunn_out_of_range(self, method, range.location + range.length, length);
    }
}

// ---- NSString ----

@implementation NSString
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSString class]) return (id)[IdunnString allocWithZone:zone];
    return [super allocWithZone:zone];
}
+ (instancetype)alloc {
    return [self allocWithZone:NULL];
}
- (NSUInteger)length {
    [self doesNotRecognizeSelector:_cmd];
    return 0;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    [self doesNotRecognizeSelector:_cmd];
    return 0;
}
- (BOOL)idunnGetText:(struct text *)text {
    return NO;
}
- (id)copyWithZone:(void *)zone {
    return [[NSString alloc] initWithString:self];
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableString alloc] initWithString:self];
}
- (NSString *)description {
    return self;
}
- (BOOL)isEqual:(id)object {
    return object == self ||
           ([object isKindOfClass:[NSString class]] && [self isEqualToString:object]);
}
- (NSUInteger)hash {
    struct text text;
    if ([self idunnGetText:&text]) return string_hash(&text, text.length);
    return CFStringHashNSString(self);
}
@end

@implementation NSString (Creating)
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    return [self init]; // subclasses have the room
}
- (instancetype)initWithBytes:(const void *)bytes
                       length:(NSUInteger)size
                     encoding:(NSStringEncoding)encoding {
    const unsigned char *from = bytes;
    unichar *units = idunn_allocate((size + 1) * sizeof *units);
    NSInteger count = (NSInteger)size;
    BOOL big = encoding == NSUTF16BigEndianStringEncoding;
    switch (encoding) {
    case NSUTF8StringEncoding: count = decode_utf8(from, size, units); break;
    case NSASCIIStringEncoding:
    case NSISOLatin1StringEncoding:
        for (NSUInteger i = 0; i < size; i++) {
            units[i] = from[i];
            if (encoding == NSASCIIStringEncoding && from[i] >= 0x80) count = -1;
        }
        break;
    case NSUnicodeStringEncoding: // the first two bytes can tell the order
        if (size >= 2 && ((from[0] == 0xfe && from[1] == 0xff) || (from[0] == 0xff && from[1] == 0xfe))) {
            big = from[0] == 0xfe;
            from += 2;
            size -= 2;
        }
        // fall through
    case NSUTF16BigEndianStringEncoding:
    case NSUTF16LittleEndianStringEncoding:
        count = size % 2 ? -1 : (NSInteger)(size / 2);
        for (NSInteger i = 0; i < count; i++) {
            units[i] = (unichar)(from[2 * i + big] | from[2 * i + !big] << 8);
        }
        break;
    default: count = -1;
    }
    self = count < 0 ? nil : [self initWithCharacters:units length:(NSUInteger)count];
    free(units);
    return self;
}
- (instancetype)initWithUTF8String:(const char *)text {
    if (!text) [NSException raise:NSInvalidArgumentException format:@"the C string is NULL"];
    return [self initWithCString:text encoding:NSUTF8StringEncoding];
}
// Text ends at a zero byte, so encodings with wider units do not work here.
- (instancetype)initWithCString:(const char *)text encoding:(NSStringEncoding)encoding {
    return [self initWithBytes:text length:strlen(text) encoding:encoding];
}
// Strings have their own memory, so the bytes are not needed any more. Without a
// string the caller keeps them.
- (instancetype)initWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)size
                           encoding:(NSStringEncoding)encoding
                       freeWhenDone:(BOOL)is_owned {
    self = [self initWithBytes:bytes length:size encoding:encoding];
    if (self && is_owned) free(bytes);
    return self;
}
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding {
    return [self initWithBytes:data.bytes length:data.length encoding:encoding];
}
- (instancetype)initWithString:(NSString *)string {
    if (!string) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    OPEN(string, text);
    if (text.wide) return [self initWithCharacters:text.wide length:text.length];
    return [self initWithBytes:text.narrow length:text.length encoding:NSASCIIStringEncoding];
}
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)arguments {
    struct units out = {0};
    idunn_format(&out, format, arguments);
    self = [self initWithCharacters:out.units length:out.count];
    free(out.units);
    return self;
}
- (instancetype)initWithFormat:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    self = [self initWithFormat:format arguments:arguments];
    va_end(arguments);
    return self;
}
+ (instancetype)string {
    return [[self alloc] init];
}
+ (instancetype)stringWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}
+ (instancetype)stringWithUTF8String:(const char *)text {
    return [[self alloc] initWithUTF8String:text];
}
+ (instancetype)stringWithCString:(const char *)text encoding:(NSStringEncoding)encoding {
    return [[self alloc] initWithCString:text encoding:encoding];
}
+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    return [[self alloc] initWithCharacters:characters length:length];
}
+ (instancetype)stringWithFormat:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    id string = [[self alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    return string;
}
@end

@implementation NSString (Using)
- (void)getCharacters:(unichar *)buffer range:(NSRange)range {
    OPEN(self, text);
    check_range(self, _cmd, range, text.length);
    for (NSUInteger i = 0; i < range.length; i++) {
        buffer[i] = idunn_unit(&text, range.location + i);
    }
}

// The bytes live as long as the autorelease pool.
- (const char *)UTF8String {
    OPEN(self, text);
    NSUInteger size = encode_utf8(&text, NULL);
    char *bytes = idunn_allocate(size + 1);
    encode_utf8(&text, bytes);
    __autoreleasing NSData *data = [NSData dataWithBytesNoCopy:bytes length:size + 1];
    return data.bytes;
}
- (const char *)fileSystemRepresentation {
    return self.UTF8String;
}

- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding {
    OPEN(self, text);
    if (encoding == NSUTF8StringEncoding) {
        NSUInteger size = encode_utf8(&text, NULL);
        char *bytes = idunn_allocate(size + 1);
        encode_utf8(&text, bytes);
        return [NSData dataWithBytesNoCopy:bytes length:size];
    }
    BOOL is_wide = encoding != NSASCIIStringEncoding && encoding != NSISOLatin1StringEncoding;
    BOOL has_mark = encoding == NSUnicodeStringEncoding;
    unichar limit = encoding == NSASCIIStringEncoding ? 0x7f : is_wide ? 0xffff : 0xff;
    NSUInteger size = is_wide ? 2 * (text.length + has_mark) : text.length;
    unsigned char *bytes = idunn_allocate(size + 1), *out = bytes;
    if (has_mark) {
        *out++ = 0xff;
        *out++ = 0xfe;
    }
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar unit = idunn_unit(&text, i);
        if (unit > limit) {
            free(bytes);
            return nil;
        }
        if (is_wide) {
            BOOL big = encoding == NSUTF16BigEndianStringEncoding;
            out[big] = (unsigned char)unit;
            out[!big] = (unsigned char)(unit >> 8);
            out += 2;
        } else {
            *out++ = (unsigned char)unit;
        }
    }
    return [NSData dataWithBytesNoCopy:bytes length:size];
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSUTF8StringEncoding) {
        OPEN(self, text);
        return encode_utf8(&text, NULL);
    }
    NSUInteger mark = encoding == NSUnicodeStringEncoding ? 2 : 0;
    NSUInteger size = [self dataUsingEncoding:encoding].length;
    return size > mark ? size - mark : 0;
}

- (BOOL)isEqualToString:(NSString *)other {
    if (self == other) return YES;
    if (!other || self.length != other.length) return NO;
    return [self compare:other] == NSOrderedSame;
}
- (NSComparisonResult)compare:(NSString *)other {
    return [self compare:other options:0];
}
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)other {
    return [self compare:other options:NSCaseInsensitiveSearch];
}
// Unit by unit. Letters with separate accents are not the same as single ones.
- (NSComparisonResult)compare:(NSString *)other options:(NSStringCompareOptions)options {
    if (!other) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    OPEN(self, left);
    OPEN(other, right);
    NSUInteger i = 0, j = 0;
    while (i < left.length && j < right.length) {
        unichar a = idunn_unit(&left, i), b = idunn_unit(&right, j);
        if (options & NSNumericSearch && a >= '0' && a <= '9' && b >= '0' && b <= '9') {
            unsigned long long x = 0, y = 0;
            for (; i < left.length && (a = idunn_unit(&left, i)) >= '0' && a <= '9'; i++) {
                x = x * 10 + a - '0';
            }
            for (; j < right.length && (b = idunn_unit(&right, j)) >= '0' && b <= '9'; j++) {
                y = y * 10 + b - '0';
            }
            if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
            continue;
        }
        if (options & NSCaseInsensitiveSearch) {
            a = idunn_lower(a);
            b = idunn_lower(b);
        }
        if (a != b) return a < b ? NSOrderedAscending : NSOrderedDescending;
        i++;
        j++;
    }
    if (i < left.length) return NSOrderedDescending;
    return j < right.length ? NSOrderedAscending : NSOrderedSame;
}

- (BOOL)hasPrefix:(NSString *)prefix {
    return [self rangeOfString:prefix options:NSAnchoredSearch].location != NSNotFound;
}
- (BOOL)hasSuffix:(NSString *)suffix {
    NSStringCompareOptions options = NSAnchoredSearch | NSBackwardsSearch;
    return [self rangeOfString:suffix options:options].location != NSNotFound;
}
- (BOOL)containsString:(NSString *)part {
    return [self rangeOfString:part].location != NSNotFound;
}
- (NSRange)rangeOfString:(NSString *)part {
    return [self rangeOfString:part options:0];
}
- (NSRange)rangeOfString:(NSString *)part options:(NSStringCompareOptions)options {
    return [self rangeOfString:part options:options range:NSMakeRange(0, self.length)];
}
- (NSRange)rangeOfString:(NSString *)part
                 options:(NSStringCompareOptions)options
                   range:(NSRange)range {
    if (!part) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    OPEN(self, text);
    OPEN(part, wanted);
    check_range(self, _cmd, range, text.length);
    if (!wanted.length || wanted.length > range.length) return NSMakeRange(NSNotFound, 0);
    BOOL fold = (options & NSCaseInsensitiveSearch) != 0, backwards = (options & NSBackwardsSearch) != 0;
    NSUInteger tries = options & NSAnchoredSearch ? 1 : range.length - wanted.length + 1;
    for (NSUInteger i = 0; i < tries; i++) {
        NSUInteger start = range.location + (backwards ? range.length - wanted.length - i : i), j = 0;
        for (; j < wanted.length; j++) {
            unichar a = idunn_unit(&text, start + j), b = idunn_unit(&wanted, j);
            if (a != b && (!fold || idunn_lower(a) != idunn_lower(b))) break;
        }
        if (j == wanted.length) return NSMakeRange(start, j);
    }
    return NSMakeRange(NSNotFound, 0);
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set {
    OPEN(self, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        if ([set characterIsMember:idunn_unit(&text, i)]) return NSMakeRange(i, 1);
    }
    return NSMakeRange(NSNotFound, 0);
}

- (NSString *)substringWithRange:(NSRange)range {
    OPEN(self, text);
    check_range(self, _cmd, range, text.length);
    if (text.wide) return [NSString stringWithCharacters:text.wide + range.location length:range.length];
    return [[NSString alloc] initWithBytes:text.narrow + range.location
                                    length:range.length
                                  encoding:NSASCIIStringEncoding];
}
- (NSString *)substringFromIndex:(NSUInteger)index {
    if (index > self.length) idunn_out_of_range(self, _cmd, index, self.length);
    return [self substringWithRange:NSMakeRange(index, self.length - index)];
}
- (NSString *)substringToIndex:(NSUInteger)index {
    return [self substringWithRange:NSMakeRange(0, index)];
}

- (NSArray *)componentsSeparatedByString:(NSString *)separator {
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger start = 0, length = self.length;
    for (;;) {
        NSRange found = [self rangeOfString:separator options:0 range:NSMakeRange(start, length - start)];
        if (found.location == NSNotFound) break;
        [parts addObject:[self substringWithRange:NSMakeRange(start, found.location - start)]];
        start = found.location + found.length;
    }
    [parts addObject:[self substringFromIndex:start]];
    return parts;
}
- (NSArray *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)set {
    NSMutableArray *parts = [NSMutableArray array];
    OPEN(self, text);
    NSUInteger start = 0;
    for (NSUInteger i = 0; i <= text.length; i++) {
        if (i < text.length && ![set characterIsMember:idunn_unit(&text, i)]) continue;
        [parts addObject:[self substringWithRange:NSMakeRange(start, i - start)]];
        start = i + 1;
    }
    return parts;
}

- (NSString *)stringByAppendingString:(NSString *)other {
    NSMutableString *result = [self mutableCopy];
    [result appendString:other];
    return [result copy];
}
- (NSString *)stringByAppendingFormat:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    NSString *more = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    return [self stringByAppendingString:more];
}
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)old withString:(NSString *)new {
    return [[self componentsSeparatedByString:old] componentsJoinedByString:new];
}
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
    OPEN(self, text);
    NSUInteger start = 0, end = text.length;
    while (start < end && [set characterIsMember:idunn_unit(&text, start)]) start++;
    while (end > start && [set characterIsMember:idunn_unit(&text, end - 1)]) end--;
    return [self substringWithRange:NSMakeRange(start, end - start)];
}
- (NSString *)stringByPaddingToLength:(NSUInteger)length
                           withString:(NSString *)padding
                      startingAtIndex:(NSUInteger)index {
    if (length <= self.length) return [self substringToIndex:length];
    OPEN(padding, text);
    if (!text.length || index >= text.length) {
        [NSException raise:NSInvalidArgumentException format:@"there is nothing to pad with"];
    }
    struct units out = {0};
    idunn_append_string(&out, self);
    while (out.count < length) idunn_append(&out, idunn_unit(&text, index++ % text.length));
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}

static NSString *convert(NSString *self, unichar (*function)(unichar)) {
    struct units out = {0};
    OPEN(self, text);
    for (NSUInteger i = 0; i < text.length; i++) idunn_append(&out, function(idunn_unit(&text, i)));
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}
- (NSString *)lowercaseString {
    return convert(self, idunn_lower);
}
- (NSString *)uppercaseString {
    return convert(self, idunn_upper);
}

// White space, a sign and digits. A number that is too large is the largest.
- (long long)longLongValue {
    OPEN(self, text);
    NSUInteger i = 0;
    while (i < text.length && (idunn_unit(&text, i) == ' ' || idunn_unit(&text, i) - 9u < 5)) i++;
    BOOL negative = i < text.length && idunn_unit(&text, i) == '-';
    if (negative || (i < text.length && idunn_unit(&text, i) == '+')) i++;
    long long value = 0;
    for (; i < text.length; i++) {
        unsigned digit = idunn_unit(&text, i) - (unsigned)'0';
        if (digit > 9) break;
        if (__builtin_mul_overflow(value, 10, &value) ||
            __builtin_sub_overflow(value, (long long)digit, &value)) {
            return negative ? -__LONG_LONG_MAX__ - 1 : __LONG_LONG_MAX__;
        }
    }
    if (negative) return value;
    return value < -__LONG_LONG_MAX__ ? __LONG_LONG_MAX__ : -value;
}
- (NSInteger)integerValue {
    return (NSInteger)self.longLongValue;
}
- (int)intValue {
    long long value = self.longLongValue;
    return value > __INT_MAX__ ? __INT_MAX__ : value < -__INT_MAX__ - 1 ? -__INT_MAX__ - 1 : (int)value;
}
- (double)doubleValue {
    return strtod(self.UTF8String, NULL);
}
- (float)floatValue {
    return (float)self.doubleValue;
}
- (BOOL)boolValue {
    OPEN(self, text);
    NSUInteger i = 0;
    for (; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        if (c != ' ' && c != '\t' && c != '\n' && c != '+' && c != '-' && c != '0') break;
    }
    unichar c = i < text.length ? idunn_unit(&text, i) : 0;
    return c == 'Y' || c == 'y' || c == 'T' || c == 't' || (c >= '1' && c <= '9');
}

// ---- Paths ----

// The length without slashes at the end, but at least one of "/".
static NSUInteger path_end(const struct text *text, NSUInteger end) {
    while (end > 1 && idunn_unit(text, end - 1) == '/') end--;
    return end;
}
static NSRange last_component(const struct text *text) {
    NSUInteger end = path_end(text, text->length), start = end;
    if (end == 1 && idunn_unit(text, 0) == '/') return NSMakeRange(0, 1);
    while (start && idunn_unit(text, start - 1) != '/') start--;
    return NSMakeRange(start, end - start);
}
// Where the dot of the extension is, or NSNotFound.
static NSUInteger extension_dot(const struct text *text) {
    NSRange last = last_component(text);
    for (NSUInteger i = last.location + last.length; i > last.location + 1; i--) {
        if (idunn_unit(text, i - 1) != '.') continue;
        return i == last.location + last.length ? NSNotFound : i - 1;
    }
    return NSNotFound;
}

- (BOOL)isAbsolutePath {
    return [self hasPrefix:@"/"] || [self hasPrefix:@"~"];
}
- (NSString *)lastPathComponent {
    OPEN(self, text);
    return [self substringWithRange:last_component(&text)];
}
- (NSString *)stringByDeletingLastPathComponent {
    OPEN(self, text);
    NSUInteger start = last_component(&text).location;
    return [self substringToIndex:start ? path_end(&text, start) : text.length && idunn_unit(&text, 0) == '/'];
}
- (NSString *)pathExtension {
    OPEN(self, text);
    NSUInteger dot = extension_dot(&text);
    NSUInteger end = path_end(&text, text.length);
    return dot == NSNotFound ? @"" : [self substringWithRange:NSMakeRange(dot + 1, end - dot - 1)];
}
- (NSString *)stringByDeletingPathExtension {
    OPEN(self, text);
    NSUInteger dot = extension_dot(&text);
    return [self substringToIndex:dot == NSNotFound ? path_end(&text, text.length) : dot];
}
- (NSString *)stringByAppendingPathComponent:(NSString *)component {
    if (!self.length) return [component copy];
    OPEN(self, text);
    NSUInteger end = path_end(&text, text.length);
    BOOL is_root = end == 1 && idunn_unit(&text, 0) == '/';
    while ([component hasPrefix:@"/"]) component = [component substringFromIndex:1];
    OPEN(component, added);
    if (added.length) component = [component substringToIndex:path_end(&added, added.length)];
    NSString *start = [self substringToIndex:end];
    if (!component.length) return start;
    return [NSString stringWithFormat:@"%@%@%@", start, is_root ? @"" : @"/", component];
}
- (NSString *)stringByAppendingPathExtension:(NSString *)extension {
    OPEN(self, text);
    NSString *start = [self substringToIndex:path_end(&text, text.length)];
    return [NSString stringWithFormat:@"%@.%@", start, extension];
}
+ (NSString *)pathWithComponents:(NSArray *)components {
    NSString *path = @"";
    for (NSString *part in components) path = [path stringByAppendingPathComponent:part];
    if ([components.lastObject isEqual:@"/"] && path.length && ![path hasSuffix:@"/"]) {
        return [path stringByAppendingString:@"/"];
    }
    return path;
}
- (NSArray *)pathComponents {
    NSMutableArray *parts = [NSMutableArray array];
    if ([self hasPrefix:@"/"]) [parts addObject:@"/"];
    for (NSString *part in [self componentsSeparatedByString:@"/"]) {
        if (part.length) [parts addObject:part];
    }
    if (self.length > 1 && [self hasSuffix:@"/"]) [parts addObject:@"/"];
    return parts;
}
- (NSString *)stringByResolvingSymlinksInPath {
    enum { MOST_LINKS = 32 }; // xnu's MAXSYMLINKS
    if (!self.length) return [self copy];
    NSFileManager *files = [NSFileManager defaultManager];
    NSMutableArray *rest = [self.pathComponents mutableCopy];
    BOOL is_absolute = [self hasPrefix:@"/"];
    NSString *path = is_absolute ? @"/" : @"";
    for (int links = 0; rest.count;) {
        NSString *part = rest[0];
        [rest removeObjectAtIndex:0];
        if ([part isEqual:@"/"] || [part isEqual:@"."]) continue;
        if (is_absolute && [part isEqual:@".."]) {
            path = path.stringByDeletingLastPathComponent;
            continue;
        }
        NSString *next = [path stringByAppendingPathComponent:part];
        NSString *target = [files destinationOfSymbolicLinkAtPath:next error:NULL];
        if (!target) {
            path = next;
            continue;
        }
        if (++links > MOST_LINKS) return [self copy];
        // A target can have links and ".." of its own.
        if ([target hasPrefix:@"/"]) {
            path = @"/";
            is_absolute = YES;
        }
        [rest replaceObjectsInRange:NSMakeRange(0, 0) withObjectsFromArray:target.pathComponents];
    }
    // On macOS /tmp, /var and /etc are links to there, and people know the short names.
    NSString *shorter = [path hasPrefix:@"/private/"] ? [path substringFromIndex:@"/private".length] : nil;
    return shorter && [files fileExistsAtPath:shorter] ? shorter : path;
}
- (NSString *)stringByStandardizingPath {
    NSString *path = self.stringByExpandingTildeInPath;
    if (!path.length) return path;
    // Links are only followed for the real parent of a folder.
    if ([path hasPrefix:@"/"] && [path.pathComponents containsObject:@".."]) path = path.stringByResolvingSymlinksInPath;
    NSString *result = [path hasPrefix:@"/"] ? @"/" : @"";
    for (NSString *part in path.pathComponents) {
        if (![part isEqual:@"."] && ![part isEqual:@"/"]) result = [result stringByAppendingPathComponent:part];
    }
    for (NSString *prefix in @[@"/private/var/automount", @"/var/automount", @"/private"]) {
        NSString *shorter = [result hasPrefix:[prefix stringByAppendingString:@"/"]] ? [result substringFromIndex:prefix.length] : nil;
        if (shorter && [[NSFileManager defaultManager] fileExistsAtPath:shorter]) return shorter;
    }
    return result;
}
// Only the user's own folder, not "~name".
- (NSString *)stringByExpandingTildeInPath {
    if (![self isEqualToString:@"~"] && ![self hasPrefix:@"~/"]) return [self copy];
    return [NSHomeDirectory() stringByAppendingString:[self substringFromIndex:1]];
}
@end

// ---- The subclasses ----

@implementation NSConstantString
+ (void)load {
    idunn_never_free(self);
}
- (NSUInteger)length {
    return count;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    if (index >= count) idunn_out_of_range(self, _cmd, index, count);
    return kind & CONSTANT_WIDE ? ((const unichar *)units)[index] : ((const unsigned char *)units)[index];
}
- (BOOL)idunnGetText:(struct text *)text {
    *text = (struct text){.length = count};
    if (kind & CONSTANT_WIDE) {
        text->wide = units;
    } else {
        text->narrow = units;
    }
    return YES;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation IdunnString
- (instancetype)init {
    if ((self = [super init])) text.narrow = idunn_allocate(1);
    return self;
}
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    if (!(self = [super init])) return nil;
    unichar all = 0;
    for (NSUInteger i = 0; i < length; i++) all |= characters[i];
    text.length = length;
    if (all < 0x80) {
        char *narrow = idunn_allocate(length + 1);
        for (NSUInteger i = 0; i < length; i++) narrow[i] = (char)characters[i];
        text.narrow = narrow;
    } else {
        unichar *wide = idunn_allocate(length * sizeof *wide);
        memcpy(wide, characters, length * sizeof *wide);
        text.wide = wide;
    }
    return self;
}
- (void)dealloc {
    free((void *)text.narrow);
    free((void *)text.wide);
}
- (NSUInteger)length {
    return text.length;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    if (index >= text.length) idunn_out_of_range(self, _cmd, index, text.length);
    return idunn_unit(&text, index);
}
- (BOOL)idunnGetText:(struct text *)result {
    *result = text;
    return YES;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSMutableString
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSMutableString class]) return (id)[IdunnMutableString allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
    [self doesNotRecognizeSelector:_cmd];
}
@end
@implementation NSMutableString (Changing)
+ (instancetype)stringWithCapacity:(NSUInteger)capacity {
    return [[self alloc] initWithCapacity:capacity];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
- (void)appendString:(NSString *)string {
    [self replaceCharactersInRange:NSMakeRange(self.length, 0) withString:string];
}
- (void)appendFormat:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    [self appendString:[[NSString alloc] initWithFormat:format arguments:arguments]];
    va_end(arguments);
}
- (void)insertString:(NSString *)string atIndex:(NSUInteger)index {
    [self replaceCharactersInRange:NSMakeRange(index, 0) withString:string];
}
- (void)deleteCharactersInRange:(NSRange)range {
    [self replaceCharactersInRange:range withString:@""];
}
- (void)setString:(NSString *)string {
    [self replaceCharactersInRange:NSMakeRange(0, self.length) withString:string];
}
- (NSUInteger)replaceOccurrencesOfString:(NSString *)old
                              withString:(NSString *)new
                                 options:(NSStringCompareOptions)options
                                   range:(NSRange)range {
    NSUInteger replaced = 0;
    for (;; replaced++) {
        NSRange found = [self rangeOfString:old options:options range:range];
        if (found.location == NSNotFound) return replaced;
        [self replaceCharactersInRange:found withString:new];
        if (options & NSBackwardsSearch) {
            range.length = found.location - range.location;
        } else {
            NSUInteger end = range.location + range.length - found.length + new.length;
            range.location = found.location + new.length;
            range.length = end - range.location;
        }
        if (options & NSAnchoredSearch) return replaced + 1;
    }
}
@end

@implementation IdunnMutableString
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    if (!(self = [super init])) return nil;
    units = idunn_allocate(length * sizeof *units);
    memcpy(units, characters, length * sizeof *units);
    count = room = length;
    return self;
}
- (void)dealloc {
    free(units);
}
- (NSUInteger)length {
    return count;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    if (index >= count) idunn_out_of_range(self, _cmd, index, count);
    return units[index];
}
- (BOOL)idunnGetText:(struct text *)text {
    static const unichar empty;
    *text = (struct text){NULL, units ? units : &empty, count};
    return YES;
}
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
    if (!string) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    check_range(self, _cmd, range, count);
    if (string == self) string = [string copy];
    OPEN(string, text);
    NSUInteger length = count - range.length + text.length;
    if (length > room) {
        room = length + length / 2 + 8;
        units = idunn_grow(units, room * sizeof *units);
    }
    unichar *at = units + range.location;
    memmove(at + text.length, at + range.length, (count - range.location - range.length) * sizeof *at);
    for (NSUInteger i = 0; i < text.length; i++) at[i] = idunn_unit(&text, i);
    count = length;
}
@end
