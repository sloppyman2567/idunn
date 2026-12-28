// NSJSONSerialization. The language is that of RFC 8259. Numbers, the greatest depth and
// the layout of the text are as in JSONSerialization.swift of swift-corelibs-foundation.
#include "Text.h"

enum { MOST_DEPTH = 512 };

// ---- Reading ----

struct reader {
    const unsigned char *bytes;
    NSUInteger size, at;
    int depth;
    NSUInteger options;
    __strong NSString *error;
};

static id fail(struct reader *reader, NSString *what) {
    if (!reader->error) reader->error = [NSString stringWithFormat:@"%@ around character %lu.", what, reader->at];
    return nil;
}
static int peek(const struct reader *reader) { return reader->at < reader->size ? reader->bytes[reader->at] : -1; }
static int next_token(struct reader *reader) {
    int c;
    while ((c = peek(reader)) == ' ' || c == '\n' || c == '\r' || c == '\t') reader->at++;
    return c;
}

static int read_hex(struct reader *reader) {
    int value = 0;
    for (int i = 0; i < 4; i++) {
        int c = peek(reader), low = c | 32;
        int digit = c >= '0' && c <= '9' ? c - '0' : low >= 'a' && low <= 'f' ? low - 'a' + 10 : -1;
        if (digit < 0) return -1;
        value = value * 16 + digit;
        reader->at++;
    }
    return value;
}
// After the backslash.
static BOOL read_escape(struct reader *reader, NSMutableData *text) {
    static const char names[] = "\"\\/bfnrt", values[] = "\"\\/\b\f\n\r\t";
    int c = peek(reader);
    reader->at++;
    const char *name = c > 0 ? strchr(names, c) : NULL;
    if (name) {
        [text appendBytes:&values[name - names] length:1];
        return YES;
    }
    int value = c == 'u' ? read_hex(reader) : -1;
    if (value >= 0xd800 && value < 0xdc00) { // the first half of a character
        BOOL has_more = reader->size - reader->at >= 6 && reader->bytes[reader->at] == '\\' && reader->bytes[reader->at + 1] == 'u';
        if (has_more) reader->at += 2;
        int low = has_more ? read_hex(reader) : -1;
        value = low >= 0xdc00 && low < 0xe000 ? 0x10000 + ((value - 0xd800) << 10) + low - 0xdc00 : -1;
    } else if (value >= 0xdc00 && value < 0xe000) {
        value = -1;
    }
    if (value < 0) return NO;
    int more = value < 0x80 ? 0 : value < 0x800 ? 1 : value < 0x10000 ? 2 : 3;
    static const unsigned char first[] = {0, 0xc0, 0xe0, 0xf0};
    unsigned char bytes[4] = {(unsigned char)(first[more] | value >> 6 * more)};
    for (int i = 1; i <= more; i++) bytes[i] = (unsigned char)(0x80 | (value >> 6 * (more - i) & 0x3f));
    [text appendBytes:bytes length:(NSUInteger)more + 1];
    return YES;
}
static NSString *read_string(struct reader *reader) {
    NSUInteger start = ++reader->at;
    NSMutableData *text = nil; // only if there are escapes
    for (;; reader->at++) {
        int c = peek(reader);
        if (c < 0x20) return fail(reader, c < 0 ? @"Unexpected end of file" : @"Unescaped control character");
        if (c != '"' && c != '\\') continue;
        if (text || c == '\\') {
            if (!text) text = [NSMutableData data];
            [text appendBytes:reader->bytes + start length:reader->at - start];
        }
        if (c == '"') break;
        reader->at++;
        if (!read_escape(reader, text)) return fail(reader, @"Invalid escape sequence");
        start = reader->at--;
    }
    const void *bytes = text ? text.bytes : reader->bytes + start;
    NSUInteger size = text ? text.length : reader->at - start;
    enum { MUTABLE_LEAVES = 2 };
    Class class = reader->options & MUTABLE_LEAVES ? [NSMutableString class] : [NSString class];
    NSString *result = [[class alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding];
    if (!result) return fail(reader, @"Invalid UTF-8 sequence");
    reader->at++;
    return result;
}

static BOOL skip_digits(struct reader *reader) {
    NSUInteger start = reader->at;
    while (peek(reader) >= '0' && peek(reader) <= '9') reader->at++;
    return reader->at > start;
}
static NSNumber *read_number(struct reader *reader) {
    NSUInteger start = reader->at;
    BOOL is_negative = peek(reader) == '-', is_whole = YES;
    reader->at += is_negative;
    BOOL has_zero = peek(reader) == '0';
    NSUInteger digits = reader->at;
    if (!skip_digits(reader)) return fail(reader, @"Invalid number");
    if (has_zero && reader->at - digits > 1) return fail(reader, @"Number with leading zero");
    if (peek(reader) == '.') {
        reader->at++;
        is_whole = NO;
        if (!skip_digits(reader)) return fail(reader, @"Invalid number");
    }
    NSUInteger length = reader->at - start, exponent_start = 0;
    if ((peek(reader) | 32) == 'e' && peek(reader) >= 0) {
        reader->at++;
        is_whole = NO;
        exponent_start = reader->at;
        if (peek(reader) == '+' || peek(reader) == '-') reader->at++;
        if (!skip_digits(reader)) return fail(reader, @"Invalid number");
    }
    NSString *text = [[NSString alloc] initWithBytes:reader->bytes + start length:reader->at - start encoding:NSUTF8StringEncoding];
    if (is_whole) {
        unsigned long long value = 0;
        BOOL fits = YES;
        for (NSUInteger i = digits; fits && i < reader->at; i++) {
            fits = !__builtin_mul_overflow(value, 10, &value) && !__builtin_add_overflow(value, reader->bytes[i] - '0', &value);
        }
        if (fits && is_negative && value <= 1ull << 63) return @((long long)-value);
        if (fits && !is_negative) return value >> 63 ? @(value) : @((long long)value);
    }
    // More digits than a double has, but not a greater exponent than a decimal number has.
    int exponent = exponent_start ? [text substringFromIndex:exponent_start - start].intValue : 0;
    if (length > 17 && exponent >= -128 && exponent <= 127) {
        NSDecimalNumber *decimal = [NSDecimalNumber decimalNumberWithString:text];
        if (![decimal isEqual:[NSDecimalNumber notANumber]]) return decimal;
    }
    double value = strtod(text.UTF8String, NULL);
    return value - value == 0 ? @(value) : fail(reader, @"Number that is too large");
}

static id read_value(struct reader *reader);
enum { MUTABLE_CONTAINERS = 1 };
static NSArray *read_array(struct reader *reader) {
    NSMutableArray *result = [NSMutableArray array];
    reader->at++;
    if (next_token(reader) != ']') {
        for (;;) {
            id value = read_value(reader);
            if (!value) return nil;
            [result addObject:value];
            int c = next_token(reader);
            if (c == ']') break;
            if (c != ',') return fail(reader, c < 0 ? @"Unexpected end of file" : @"Badly formed array");
            reader->at++;
        }
    }
    reader->at++;
    return reader->options & MUTABLE_CONTAINERS ? result : [result copy];
}
static NSDictionary *read_object(struct reader *reader) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    reader->at++;
    if (next_token(reader) != '}') {
        for (;;) {
            int c = next_token(reader);
            if (c != '"') return fail(reader, c < 0 ? @"Unexpected end of file" : @"No string key for value in object");
            NSString *key = read_string(reader);
            if (!key) return nil;
            if (next_token(reader) != ':') return fail(reader, @"No value for key in object");
            reader->at++;
            id value = read_value(reader);
            if (!value) return nil;
            result[key] = value;
            c = next_token(reader);
            if (c == '}') break;
            if (c != ',') return fail(reader, c < 0 ? @"Unexpected end of file" : @"Badly formed object");
            reader->at++;
        }
    }
    reader->at++;
    return reader->options & MUTABLE_CONTAINERS ? result : [result copy];
}
static id read_word(struct reader *reader, const char *word, id value) {
    size_t length = strlen(word);
    if (reader->size - reader->at < length || memcmp(reader->bytes + reader->at, word, length)) return fail(reader, @"Invalid value");
    reader->at += length;
    return value;
}
static id read_value(struct reader *reader) {
    int c = next_token(reader);
    switch (c) {
    case -1: return fail(reader, @"Unexpected end of file");
    case '"': return read_string(reader);
    case 't': return read_word(reader, "true", @YES);
    case 'f': return read_word(reader, "false", @NO);
    case 'n': return read_word(reader, "null", [NSNull null]);
    case '[':
    case '{': {
        if (reader->depth == MOST_DEPTH) return fail(reader, @"Too many nested arrays or dictionaries");
        reader->depth++;
        id value = c == '[' ? (id)read_array(reader) : (id)read_object(reader);
        reader->depth--;
        return value;
    }
    default: break;
    }
    return c == '-' || (c >= '0' && c <= '9') ? read_number(reader) : fail(reader, @"Invalid value");
}

// The text as UTF-8. Without a mark at its start, the zeros in the first four bytes tell
// the encoding, because a text begins with two ASCII characters (RFC 4627, section 3).
static NSData *as_utf8(NSData *data) {
    const unsigned char *b = data.bytes;
    NSUInteger size = data.length, start = 0;
    int width = 1;
    BOOL is_big = NO;
    if (size >= 4 && !memcmp(b, "\0\0\xfe\xff", 4)) width = 4, start = 4, is_big = YES;
    else if (size >= 4 && !memcmp(b, "\xff\xfe\0\0", 4)) width = 4, start = 4;
    else if (size >= 2 && !memcmp(b, "\xfe\xff", 2)) width = 2, start = 2, is_big = YES;
    else if (size >= 2 && !memcmp(b, "\xff\xfe", 2)) width = 2, start = 2;
    else if (size >= 3 && !memcmp(b, "\xef\xbb\xbf", 3)) start = 3;
    else if (size >= 4 && !b[0] && !b[1] && !b[2]) width = 4, is_big = YES;
    else if (size >= 4 && !b[1] && !b[2] && !b[3]) width = 4;
    else if (size >= 2 && !b[0]) width = 2, is_big = YES;
    else if (size >= 2 && !b[1]) width = 2;
    if (width == 1) return start ? [data subdataWithRange:NSMakeRange(start, size - start)] : data;
    if ((size - start) % (NSUInteger)width) return nil;
    struct units text = {0};
    for (NSUInteger i = start; i < size; i += (NSUInteger)width) {
        uint32_t c = 0;
        for (int j = 0; j < width; j++) c |= (uint32_t)b[i + (NSUInteger)j] << 8 * (is_big ? width - 1 - j : j);
        if (c > 0x10ffff) c = 0xd800; // not valid alone, so the conversion below fails
        if (c > 0xffff) {
            idunn_append(&text, (unichar)(0xd7c0 + (c >> 10)));
            c = 0xdc00 | (c & 0x3ff);
        }
        idunn_append(&text, (unichar)c);
    }
    NSData *result = [[NSString stringWithCharacters:text.units length:text.count] dataUsingEncoding:NSUTF8StringEncoding];
    free(text.units);
    return result;
}

// ---- Writing ----

enum { PRETTY = 1, SORTED = 2, FRAGMENTS_TO_WRITE = 4, PLAIN_SLASHES = 8 };

// What is wrong with an object, or nil.
static NSString *mistake(id object, int depth) {
    if (depth == MOST_DEPTH) return @"Too many nested arrays or dictionaries in JSON write";
    if ([object isKindOfClass:[NSString class]] || object == [NSNull null]) return nil;
    if ([object isKindOfClass:[NSNumber class]]) {
        double value = [object doubleValue];
        return value - value == 0 ? nil : [NSString stringWithFormat:@"Invalid number value (%@) in JSON write", object];
    }
    NSString *found = nil;
    if ([object isKindOfClass:[NSArray class]]) {
        for (id each in object) {
            if ((found = mistake(each, depth + 1))) break;
        }
        return found;
    }
    if (![object isKindOfClass:[NSDictionary class]]) return [NSString stringWithFormat:@"Invalid type in JSON write (%@)", [object class]];
    for (id key in object) {
        if (![key isKindOfClass:[NSString class]]) return @"Invalid (non-string) key in JSON dictionary";
        if ((found = mistake([object objectForKey:key], depth + 1))) break;
    }
    return found;
}

static void add(struct units *out, const char *text) {
    while (*text) idunn_append(out, (unsigned char)*text++);
}
static void write_string(struct units *out, NSString *string, NSUInteger options) {
    OPEN(string, text);
    idunn_append(out, '"');
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        static const char special[] = "\"\\\b\f\n\r\t", names[] = "\"\\bfnrt";
        const char *found = c && c < 0x80 ? strchr(special, c) : NULL;
        char number[8];
        if (found) {
            idunn_append(out, '\\');
            idunn_append(out, (unsigned char)names[found - special]);
        } else if (c < 0x20) {
            snprintf(number, sizeof number, "\\u%04x", c);
            add(out, number);
        } else {
            if (c == '/' && !(options & PLAIN_SLASHES)) idunn_append(out, '\\');
            idunn_append(out, c);
        }
    }
    idunn_append(out, '"');
}
static void new_line(struct units *out, NSUInteger options, int depth) {
    if (!(options & PRETTY)) return;
    idunn_append(out, '\n');
    for (int i = 0; i < depth; i++) add(out, "  ");
}
static void write_value(struct units *out, id object, NSUInteger options, int depth) {
    if (object == [NSNull null]) return add(out, "null");
    if ([object isKindOfClass:[NSString class]]) return write_string(out, object, options);
    if ([object isKindOfClass:[NSNumber class]]) {
        if (object_getClass(object) == object_getClass(@YES)) return add(out, [object boolValue] ? "true" : "false");
        return idunn_append_string(out, [object stringValue]);
    }
    BOOL is_array = [object isKindOfClass:[NSArray class]];
    NSArray *items = is_array ? object : [object allKeys];
    if (!is_array && options & SORTED) items = [items sortedArrayUsingSelector:@selector(compare:)];
    add(out, is_array ? "[" : "{");
    // Apple's text has an empty line in an empty container.
    if (!items.count) new_line(out, options, 0);
    NSUInteger left = items.count;
    for (id item in items) {
        new_line(out, options, depth + 1);
        if (!is_array) {
            write_string(out, item, options);
            add(out, options & PRETTY ? " : " : ":");
        }
        write_value(out, is_array ? item : [object objectForKey:item], options, depth + 1);
        if (--left) add(out, ",");
    }
    new_line(out, options, depth);
    add(out, is_array ? "]" : "}");
}

@implementation NSJSONSerialization
+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)options error:(NSError **)error {
    if (!data) [NSException raise:NSInvalidArgumentException format:@"data parameter is nil"];
    enum { FRAGMENTS = 4 };
    NSData *text = as_utf8(data);
    struct reader reader = {.bytes = text.bytes, .size = text.length, .options = options};
    id result = text ? read_value(&reader) : fail(&reader, @"Cannot convert input string to valid utf8 input,");
    if (result && next_token(&reader) >= 0) result = fail(&reader, @"Garbage at end");
    if (result && !(options & FRAGMENTS) && ![result isKindOfClass:[NSArray class]] && ![result isKindOfClass:[NSDictionary class]]) {
        result = nil;
        reader.error = @"JSON text did not start with array or object and option to allow fragments not set.";
    }
    if (!result && error) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{NSDebugDescriptionErrorKey : reader.error}];
    }
    return result;
}
+ (BOOL)isValidJSONObject:(id)object {
    BOOL is_container = [object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSDictionary class]];
    return is_container && !mistake(object, 0);
}
+ (NSData *)dataWithJSONObject:(id)object options:(NSUInteger)options error:(NSError **)error {
    BOOL is_container = [object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSDictionary class]];
    NSString *wrong = is_container || (object && options & FRAGMENTS_TO_WRITE) ? mistake(object, 0) : @"Invalid top-level type in JSON write";
    if (wrong) [NSException raise:NSInvalidArgumentException format:@"%@", wrong];
    struct units out = {0};
    write_value(&out, object, options, 0);
    NSData *data = [[NSString stringWithCharacters:out.units length:out.count] dataUsingEncoding:NSUTF8StringEncoding];
    free(out.units);
    if (!data && error) {
        // Half a character has no UTF-8.
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListWriteInvalidError userInfo:nil];
    }
    return data;
}
@end
