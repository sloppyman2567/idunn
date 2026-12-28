// Property lists, as text (XML) and in the binary format. Files can come from
// anywhere, so every place in them is checked.
#include "Archive.h"
#include "Text.h"

enum { DEEPEST = 200, MOST_OBJECTS = 1 << 22 };

// In archives only. CoreFoundation calls it a UID.
@implementation IdunnReference
+ (IdunnReference *)referenceWithNumber:(unsigned)number {
    IdunnReference *reference = [self new];
    reference->_number = number;
    return reference;
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[IdunnReference class]] && [object number] == _number;
}
- (NSUInteger)hash {
    return _number;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"{value = %u}", _number];
}
@end

static BOOL corrupt(NSError **error, NSString *reason) {
    if (!error) return NO;
    NSDictionary *info = @{NSLocalizedDescriptionKey : reason};
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:info];
    return NO;
}

// ---- Reading the binary format ----

struct binary {
    const unsigned char *bytes;
    NSUInteger objects_end; // where the table of places starts
    NSUInteger place_size, reference_size, count;
    NSUInteger read; // how many objects, because lists can share them
};

static unsigned long long big_number(const unsigned char *bytes, NSUInteger size) {
    unsigned long long value = 0;
    for (NSUInteger i = 0; i < size; i++) value = value << 8 | bytes[i];
    return value;
}

// Read a size that follows a marker. Returns NO if it does not fit.
static BOOL read_size(const struct binary *file, NSUInteger *at, unsigned low, NSUInteger *size) {
    *size = low;
    if (low != 15) return YES;
    if (*at >= file->objects_end || file->bytes[*at] >> 4 != 1) return NO;
    NSUInteger bytes = (NSUInteger)1 << (file->bytes[*at] & 15);
    if (bytes > 8 || file->objects_end - *at - 1 < bytes) return NO;
    *size = (NSUInteger)big_number(file->bytes + *at + 1, bytes);
    *at += 1 + bytes;
    return YES;
}

static id read_object(struct binary *file, unsigned long long index, int depth) {
    if (index >= file->count || depth > DEEPEST || ++file->read > MOST_OBJECTS) return nil;
    NSUInteger at = (NSUInteger)big_number(file->bytes + file->objects_end + index * file->place_size, file->place_size);
    if (at < 8 || at >= file->objects_end) return nil;
    unsigned marker = file->bytes[at++], low = marker & 15;
    const unsigned char *bytes = file->bytes;
    NSUInteger left = file->objects_end - at, size;
    switch (marker >> 4) {
    case 0x0:
        if (marker == 0x08 || marker == 0x09) return [NSNumber numberWithBool:marker == 0x09];
        return nil;
    case 0x1: // 16 bytes hold what is above LLONG_MAX
        size = (NSUInteger)1 << low;
        if (low > 4 || left < size) return nil;
        if (size == 16) return [NSNumber numberWithUnsignedLongLong:big_number(bytes + at + 8, 8)];
        return [NSNumber numberWithLongLong:(long long)big_number(bytes + at, size)];
    case 0x2:
    case 0x3: {
        size = (NSUInteger)1 << low;
        if ((low != 2 && low != 3) || left < size) return nil;
        unsigned long long raw = big_number(bytes + at, size);
        unsigned small = (unsigned)raw;
        float single;
        double value;
        memcpy(&single, &small, sizeof single);
        memcpy(&value, &raw, sizeof value);
        if (marker >> 4 == 3) return low == 3 ? [NSDate dateWithTimeIntervalSinceReferenceDate:value] : nil;
        return low == 2 ? [NSNumber numberWithFloat:single] : [NSNumber numberWithDouble:value];
    }
    }
    if (marker >> 4 == 8) { // one byte more than the marker says
        unsigned long long value = low < 8 && left > low ? big_number(bytes + at, low + 1) : ~0ull;
        return value <= ~0u ? [IdunnReference referenceWithNumber:(unsigned)value] : nil;
    }
    if (!read_size(file, &at, low, &size)) return nil;
    left = file->objects_end - at;
    switch (marker >> 4) {
    case 0x4: return size <= left ? [NSData dataWithBytes:bytes + at length:size] : nil;
    case 0x5:
        if (size > left) return nil;
        return [[NSString alloc] initWithBytes:bytes + at length:size encoding:NSASCIIStringEncoding];
    case 0x6:
        if (size > left / 2) return nil;
        return [[NSString alloc] initWithBytes:bytes + at length:2 * size encoding:NSUTF16BigEndianStringEncoding];
    case 0xa:
    case 0xd: break;
    default: return nil;
    }
    BOOL is_dictionary = marker >> 4 == 0xd;
    if (size > left / file->reference_size / (is_dictionary ? 2 : 1)) return nil;
    NSMutableArray *array = is_dictionary ? nil : [NSMutableArray array];
    NSMutableDictionary *dictionary = is_dictionary ? [NSMutableDictionary dictionary] : nil;
    for (NSUInteger i = 0; i < size; i++) {
        const unsigned char *reference = bytes + at + i * file->reference_size;
        id object = read_object(file, big_number(reference, file->reference_size), depth + 1);
        if (!object) return nil;
        if (!is_dictionary) {
            [array addObject:object];
            continue;
        }
        reference += size * file->reference_size;
        id value = read_object(file, big_number(reference, file->reference_size), depth + 1);
        if (!value || ![object isKindOfClass:[NSString class]]) return nil;
        dictionary[object] = value;
    }
    return is_dictionary ? dictionary : array;
}

static id read_binary(NSData *data) {
    NSUInteger size = data.length;
    if (size < 8 + 32) return nil;
    struct binary file = {.bytes = data.bytes};
    const unsigned char *end = file.bytes + size - 32;
    file.place_size = end[6];
    file.reference_size = end[7];
    unsigned long long count = big_number(end + 8, 8), top = big_number(end + 16, 8), table = big_number(end + 24, 8);
    if (!file.place_size || file.place_size > 8 || !file.reference_size || file.reference_size > 8) return nil;
    if (table < 8 || table > size - 32 || count > (size - 32 - table) / file.place_size) return nil;
    file.objects_end = (NSUInteger)table;
    file.count = (NSUInteger)count;
    return read_object(&file, top, 0);
}

// ---- Writing the binary format ----

static void put_number(NSMutableData *out, unsigned long long value, NSUInteger size) {
    unsigned char bytes[8];
    for (NSUInteger i = 0; i < size; i++) bytes[i] = (unsigned char)(value >> 8 * (size - 1 - i));
    [out appendBytes:bytes length:size];
}
static void put_whole(NSMutableData *out, unsigned long long value) {
    unsigned power = value < 0x100 ? 0 : value < 0x10000 ? 1 : value < 0x100000000 ? 2 : 3;
    put_number(out, 0x10 | power, 1);
    put_number(out, value, (NSUInteger)1 << power);
}
static void put_marker(NSMutableData *out, unsigned kind, NSUInteger size) {
    put_number(out, kind << 4 | (size < 15 ? size : 15), 1);
    if (size >= 15) put_whole(out, size);
}

// Collect every object, with the ones inside a list after it.
static BOOL flatten(id object, NSMutableArray *objects, int depth) {
    if (depth > DEEPEST) return NO;
    [objects addObject:object];
    if ([object isKindOfClass:[NSArray class]]) {
        for (id item in object) {
            if (!flatten(item, objects, depth + 1)) return NO;
        }
    } else if ([object isKindOfClass:[NSDictionary class]]) {
        for (id key in object) {
            if (![key isKindOfClass:[NSString class]] || !flatten(key, objects, depth + 1)) return NO;
            if (!flatten([object objectForKey:key], objects, depth + 1)) return NO;
        }
    } else {
        return [object isKindOfClass:[NSString class]] || [object isKindOfClass:[NSNumber class]] ||
               [object isKindOfClass:[NSData class]] || [object isKindOfClass:[NSDate class]] ||
               [object isKindOfClass:[IdunnReference class]];
    }
    return YES;
}

static BOOL is_bool(NSNumber *number) {
    return number == [NSNumber numberWithBool:YES] || number == [NSNumber numberWithBool:NO];
}

struct writer {
    __unsafe_unretained NSMutableData *out;
    NSUInteger *places;
    NSUInteger next, reference_size;
};

static NSUInteger size_for(unsigned long long value) {
    return value < 0x100 ? 1 : value < 0x10000 ? 2 : value < 0x100000000 ? 4 : 8;
}

// Write the object that flatten put at `next`. Returns its number.
static NSUInteger write_object(struct writer *writer, id object) {
    NSUInteger number = writer->next++;
    NSMutableData *out = writer->out;
    if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSDictionary class]]) {
        BOOL is_dictionary = [object isKindOfClass:[NSDictionary class]];
        NSUInteger count = [object count], written = 0;
        NSUInteger *references = idunn_allocate(2 * count * sizeof *references);
        for (id item in object) {
            references[written] = write_object(writer, item);
            if (is_dictionary) references[count + written] = write_object(writer, [object objectForKey:item]);
            written++;
        }
        writer->places[number] = out.length;
        put_marker(out, is_dictionary ? 0xd : 0xa, count);
        for (NSUInteger i = 0; i < (is_dictionary ? 2 * count : count); i++) {
            put_number(out, references[i], writer->reference_size);
        }
        free(references);
        return number;
    }
    writer->places[number] = out.length;
    if ([object isKindOfClass:[NSString class]]) {
        NSData *text = [object dataUsingEncoding:NSASCIIStringEncoding];
        put_marker(out, text ? 5 : 6, [object length]);
        [out appendData:text ? text : [object dataUsingEncoding:NSUTF16BigEndianStringEncoding]];
    } else if ([object isKindOfClass:[NSData class]]) {
        put_marker(out, 4, [object length]);
        [out appendData:object];
    } else if ([object isKindOfClass:[NSDate class]]) {
        double value = [object timeIntervalSinceReferenceDate];
        unsigned long long raw;
        memcpy(&raw, &value, sizeof raw);
        put_number(out, 0x33, 1);
        put_number(out, raw, 8);
    } else if ([object isKindOfClass:[IdunnReference class]]) {
        NSUInteger size = size_for([object number]);
        put_number(out, 0x80 | (size - 1), 1);
        put_number(out, [object number], size);
    } else if (is_bool(object)) {
        put_number(out, [object boolValue] ? 0x09 : 0x08, 1);
    } else if (strchr("fd", *[object objCType])) {
        double value = [object doubleValue];
        unsigned long long raw;
        memcpy(&raw, &value, sizeof raw);
        put_number(out, 0x23, 1);
        put_number(out, raw, 8);
    } else if ([object unsignedLongLongValue] > __LONG_LONG_MAX__ && *[object objCType] == 'Q') {
        put_number(out, 0x14, 1);
        put_number(out, 0, 8);
        put_number(out, [object unsignedLongLongValue], 8);
    } else {
        put_whole(out, [object unsignedLongLongValue]); // a negative one takes eight bytes
    }
    return number;
}

static NSData *write_binary(id list, NSUInteger count) {
    NSMutableData *out = [NSMutableData data];
    [out appendBytes:"bplist00" length:8];
    struct writer writer = {out, idunn_allocate(count * sizeof(NSUInteger)), 0, size_for(count)};
    write_object(&writer, list);
    NSUInteger table = out.length, place_size = size_for(table);
    for (NSUInteger i = 0; i < count; i++) put_number(out, writer.places[i], place_size);
    free(writer.places);
    put_number(out, 0, 6);
    put_number(out, place_size, 1);
    put_number(out, writer.reference_size, 1);
    put_number(out, count, 8);
    put_number(out, 0, 8);
    put_number(out, table, 8);
    return out;
}

// ---- Text ----

static const char digits64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static NSString *escaped(NSString *text) {
    text = [text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    text = [text stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    return [text stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
}

static void write_text(NSMutableString *out, id object, int depth) {
    // As text a reference is a dictionary with one key.
    if ([object isKindOfClass:[IdunnReference class]]) object = @{@"CF$UID" : @([object number])};
    for (int i = 0; i < depth; i++) [out appendString:@"\t"];
    if ([object isKindOfClass:[NSString class]]) {
        [out appendFormat:@"<string>%@</string>\n", escaped(object)];
    } else if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSDictionary class]]) {
        BOOL is_dictionary = [object isKindOfClass:[NSDictionary class]];
        NSString *name = is_dictionary ? @"dict" : @"array";
        if (![object count]) {
            [out appendFormat:@"<%@/>\n", name];
            return;
        }
        [out appendFormat:@"<%@>\n", name];
        id items = is_dictionary ? [[object allKeys] sortedArrayUsingSelector:@selector(compare:)] : object;
        for (id item in items) {
            if (is_dictionary) {
                for (int i = 0; i <= depth; i++) [out appendString:@"\t"];
                [out appendFormat:@"<key>%@</key>\n", escaped(item)];
            }
            write_text(out, is_dictionary ? [object objectForKey:item] : item, depth + 1);
        }
        for (int i = 0; i < depth; i++) [out appendString:@"\t"];
        [out appendFormat:@"</%@>\n", name];
    } else if ([object isKindOfClass:[NSData class]]) {
        [out appendString:@"<data>\n"];
        const unsigned char *bytes = [object bytes];
        NSUInteger size = [object length];
        for (NSUInteger i = 0; i < size; i += 3) {
            unsigned value = bytes[i] << 16 | (i + 1 < size ? bytes[i + 1] : 0) << 8 | (i + 2 < size ? bytes[i + 2] : 0);
            char text[5] = {digits64[value >> 18], digits64[value >> 12 & 63],
                            i + 1 < size ? digits64[value >> 6 & 63] : '=', i + 2 < size ? digits64[value & 63] : '='};
            [out appendFormat:@"%s%s", text, i % 57 == 54 || i + 3 >= size ? "\n" : ""];
        }
        [out appendString:@"</data>\n"];
    } else if ([object isKindOfClass:[NSDate class]]) {
        NSString *text = [object description];
        [out appendFormat:@"<date>%@T%@Z</date>\n", [text substringToIndex:10], [text substringWithRange:NSMakeRange(11, 8)]];
    } else if (is_bool(object)) {
        [out appendString:[object boolValue] ? @"<true/>\n" : @"<false/>\n"];
    } else {
        NSString *name = strchr("fd", *[object objCType]) ? @"real" : @"integer";
        [out appendFormat:@"<%@>%@</%@>\n", name, object, name];
    }
}

struct xml {
    const char *at, *end;
    NSUInteger read;
};

static BOOL skip_until(struct xml *xml, const char *text) {
    size_t size = strlen(text);
    for (; (size_t)(xml->end - xml->at) >= size; xml->at++) {
        if (memcmp(xml->at, text, size) == 0) {
            xml->at += size;
            return YES;
        }
    }
    return NO;
}
static BOOL starts_with(const struct xml *xml, const char *text) {
    size_t size = strlen(text);
    return (size_t)(xml->end - xml->at) >= size && memcmp(xml->at, text, size) == 0;
}
static void skip_space(struct xml *xml) {
    while (xml->at < xml->end && *xml->at && strchr(" \t\r\n", *xml->at)) xml->at++;
}

// Read the next tag, after comments and declarations, into `name`: "dict",
// "/dict", or with *is_empty for "<dict/>".
static BOOL read_tag(struct xml *xml, char name[16], BOOL *is_empty) {
    for (;;) {
        skip_space(xml);
        if (starts_with(xml, "<!--")) {
            if (!skip_until(xml, "-->")) return NO;
        } else if (starts_with(xml, "<?")) {
            if (!skip_until(xml, "?>")) return NO;
        } else if (starts_with(xml, "<!")) {
            if (!skip_until(xml, ">")) return NO;
        } else {
            break;
        }
    }
    if (!starts_with(xml, "<")) return NO;
    size_t size = 0;
    for (xml->at++; xml->at < xml->end && !strchr(" \t\r\n>", *xml->at); xml->at++) {
        if (*xml->at == '/' && size) break;
        if (size == 15) return NO;
        name[size++] = *xml->at;
    }
    name[size] = 0;
    const char *start = xml->at;
    if (!skip_until(xml, ">")) return NO;
    *is_empty = xml->at - 1 > start && xml->at[-2] == '/';
    if (xml->at - 1 == start) *is_empty = NO;
    return YES;
}

static void put_character(NSMutableData *out, unsigned long value) {
    unichar units[2] = {(unichar)value};
    if (value >= 0x10000) {
        units[0] = (unichar)(0xd7c0 + (value >> 10));
        units[1] = (unichar)(0xdc00 | (value & 0x3ff));
    }
    NSString *text = [NSString stringWithCharacters:units length:value >= 0x10000 ? 2 : 1];
    [out appendData:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

// The text up to the end tag `name`, or nil.
static NSString *read_content(struct xml *xml, const char *name) {
    NSMutableData *out = [NSMutableData data];
    while (xml->at < xml->end) {
        if (starts_with(xml, "<![CDATA[")) {
            const char *start = xml->at + 9;
            if (!skip_until(xml, "]]>")) return nil;
            [out appendBytes:start length:(NSUInteger)(xml->at - 3 - start)];
        } else if (starts_with(xml, "<!--")) {
            if (!skip_until(xml, "-->")) return nil;
        } else if (*xml->at == '<') {
            char end[16];
            BOOL is_empty;
            if (!read_tag(xml, end, &is_empty) || end[0] != '/' || strcmp(end + 1, name)) return nil;
            return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
        } else if (*xml->at == '&') {
            static const struct {
                const char *name;
                char character;
            } entities[] = {{"&lt;", '<'}, {"&gt;", '>'}, {"&amp;", '&'}, {"&quot;", '"'}, {"&apos;", '\''}};
            BOOL is_known = NO;
            for (int i = 0; i < 5 && !is_known; i++) {
                if (!starts_with(xml, entities[i].name)) continue;
                [out appendBytes:&entities[i].character length:1];
                xml->at += strlen(entities[i].name);
                is_known = YES;
            }
            if (is_known) continue;
            if (!starts_with(xml, "&#")) return nil;
            xml->at += 2;
            BOOL is_hex = xml->at < xml->end && *xml->at == 'x';
            if (is_hex) xml->at++;
            unsigned long value = 0;
            for (; xml->at < xml->end && *xml->at != ';'; xml->at++) {
                char c = *xml->at | 32;
                int digit = c >= '0' && c <= '9' ? c - '0' : is_hex && c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
                if (digit < 0) return nil;
                value = value * (is_hex ? 16 : 10) + (unsigned)digit;
                if (value > 0x10ffff) return nil;
            }
            if (!skip_until(xml, ";") || !value) return nil;
            put_character(out, value);
        } else {
            const char *start = xml->at;
            while (xml->at < xml->end && *xml->at != '<' && *xml->at != '&') xml->at++;
            [out appendBytes:start length:(NSUInteger)(xml->at - start)];
        }
    }
    return nil;
}

static NSData *read_base64(NSString *text) {
    NSData *from = [text dataUsingEncoding:NSUTF8StringEncoding];
    const char *bytes = from.bytes;
    NSMutableData *out = [NSMutableData data];
    unsigned value = 0, bits = 0;
    for (NSUInteger i = 0; i < from.length; i++) {
        const char *found = bytes[i] ? strchr(digits64, bytes[i]) : NULL;
        if (!found) {
            if (strchr(" \t\r\n=", bytes[i])) continue;
            return nil;
        }
        value = value << 6 | (unsigned)(found - digits64);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            unsigned char byte = (unsigned char)(value >> bits);
            [out appendBytes:&byte length:1];
        }
    }
    return [out copy];
}

// "2026-12-27T01:02:03Z"
static NSDate *read_date(NSString *text) {
    static const char pattern[] = "dddd-dd-ddTdd:dd:ddZ";
    if (text.length != sizeof pattern - 1) return nil;
    int numbers[6] = {0}, which = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (pattern[i] == 'd') {
            if (c < '0' || c > '9') return nil;
            numbers[which] = numbers[which] * 10 + c - '0';
        } else {
            if (c != (unsigned char)pattern[i]) return nil;
            which++;
        }
    }
    long long days = idunn_days(numbers[0], numbers[1], numbers[2]);
    long long seconds = days * 86400 + numbers[3] * 3600 + numbers[4] * 60 + numbers[5];
    return [NSDate dateWithTimeIntervalSince1970:(double)seconds];
}

static NSNumber *read_integer(NSString *text) {
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL negative = [text hasPrefix:@"-"];
    if (negative || [text hasPrefix:@"+"]) text = [text substringFromIndex:1];
    BOOL is_hex = [text hasPrefix:@"0x"] || [text hasPrefix:@"0X"];
    if (is_hex) text = [text substringFromIndex:2];
    unsigned long long value = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_lower([text characterAtIndex:i]);
        unsigned digit = c >= '0' && c <= '9' ? c - '0' : is_hex && c >= 'a' && c <= 'f' ? c - 'a' + 10 : 99;
        if (digit == 99 || __builtin_mul_overflow(value, is_hex ? 16 : 10, &value) ||
            __builtin_add_overflow(value, digit, &value)) {
            return nil;
        }
    }
    if (!text.length || (negative && value > 1ull << 63)) return nil;
    return negative ? [NSNumber numberWithLongLong:(long long)-value] : [NSNumber numberWithUnsignedLongLong:value];
}

static id reference_or(NSDictionary *dictionary) {
    NSNumber *value = dictionary.count == 1 ? dictionary[@"CF$UID"] : nil;
    BOOL is_reference = [value isKindOfClass:[NSNumber class]] && value.longLongValue >= 0 && value.longLongValue <= ~0u;
    return is_reference ? (id)[IdunnReference referenceWithNumber:value.unsignedIntValue] : dictionary;
}
static id read_value(struct xml *xml, const char *name, BOOL is_empty, int depth) {
    if (depth > DEEPEST || ++xml->read > MOST_OBJECTS) return nil;
    BOOL is_dictionary = strcmp(name, "dict") == 0;
    if (is_dictionary || strcmp(name, "array") == 0) {
        id list = is_dictionary ? (id)[NSMutableDictionary dictionary] : (id)[NSMutableArray array];
        while (!is_empty) {
            char tag[16];
            BOOL tag_is_empty;
            NSString *key = nil;
            if (!read_tag(xml, tag, &tag_is_empty)) return nil;
            if (tag[0] == '/' && strcmp(tag + 1, name)) return nil;
            if (tag[0] == '/') return is_dictionary ? reference_or(list) : list;
            if (is_dictionary) {
                if (strcmp(tag, "key")) return nil;
                key = tag_is_empty ? @"" : read_content(xml, "key");
                if (!key || !read_tag(xml, tag, &tag_is_empty) || tag[0] == '/') return nil;
            }
            id value = read_value(xml, tag, tag_is_empty, depth + 1);
            if (!value) return nil;
            if (is_dictionary) {
                [list setObject:value forKey:key];
            } else {
                [list addObject:value];
            }
        }
        return list;
    }
    NSString *text = is_empty ? @"" : read_content(xml, name);
    if (!text) return nil;
    if (strcmp(name, "string") == 0) return text;
    if (strcmp(name, "true") == 0) return @YES;
    if (strcmp(name, "false") == 0) return @NO;
    if (strcmp(name, "integer") == 0) return read_integer(text);
    if (strcmp(name, "real") == 0) return [NSNumber numberWithDouble:text.doubleValue];
    if (strcmp(name, "data") == 0) return read_base64(text);
    if (strcmp(name, "date") == 0) return read_date(text);
    return nil;
}

static id read_xml(NSData *data) {
    struct xml xml = {data.bytes, (const char *)data.bytes + data.length, 0};
    if (starts_with(&xml, "\xef\xbb\xbf")) xml.at += 3;
    char name[16];
    BOOL is_empty;
    if (!read_tag(&xml, name, &is_empty)) return nil;
    if (strcmp(name, "plist") == 0 && (is_empty || !read_tag(&xml, name, &is_empty))) return nil;
    return read_value(&xml, name, is_empty, 0);
}

@implementation NSPropertyListSerialization
+ (NSData *)dataWithPropertyList:(id)list
                          format:(NSPropertyListFormat)format
                         options:(NSUInteger)options
                           error:(NSError **)error {
    NSMutableArray *objects = [NSMutableArray array];
    if (!list || !flatten(list, objects, 0)) {
        corrupt(error, @"This object cannot be in a property list.");
        return nil;
    }
    if (format == NSPropertyListBinaryFormat_v1_0) return write_binary(list, objects.count);
    NSMutableString *out = [NSMutableString
        stringWithString:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                          "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
                          "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n"];
    write_text(out, list, 0);
    [out appendString:@"</plist>\n"];
    return [out dataUsingEncoding:NSUTF8StringEncoding];
}
+ (id)propertyListWithData:(NSData *)data
                   options:(NSUInteger)options
                    format:(NSPropertyListFormat *)format
                     error:(NSError **)error {
    BOOL is_binary = data.length >= 8 && memcmp(data.bytes, "bplist0", 7) == 0;
    if (format) *format = is_binary ? NSPropertyListBinaryFormat_v1_0 : NSPropertyListXMLFormat_v1_0;
    id list = is_binary ? read_binary(data) : read_xml(data);
    if (!list) corrupt(error, @"The data couldn’t be read because it isn’t in the correct format.");
    return list;
}
@end
