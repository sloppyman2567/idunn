// NSXMLParser, for XML 1.0 (fifth edition). The numbers in brackets are those of the rules
// in https://www.w3.org/TR/xml/. It does not check documents against their DTD, but reads
// the DTD inside a document for entities and for the attributes that elements have by
// default. It never loads anything: other files of a document are left out.
#include "Text.h"

NSString *const NSXMLParserErrorDomain = @"NSXMLParserErrorDomain";

void *memchr(const void *bytes, int byte, size_t size);
void *memmem(const void *bytes, size_t size, const void *part, size_t part_size);

typedef const unsigned char *place;

@interface IdunnEntity : NSObject {
    @package
    NSData *text; // nil if it is in another file
    NSString *publicID, *systemID, *notation;
    BOOL is_open;
}
@end
@implementation IdunnEntity
@end

// An attribute in the DTD.
@interface IdunnAttributeRule : NSObject {
    @package
    NSString *name, *value; // without a value if there is no default
    BOOL is_text;           // or names, between which only one space counts
}
@end
@implementation IdunnAttributeRule
@end

@interface IdunnElement : NSObject {
    @package
    NSString *name;              // as it is in the document
    NSDictionary *scope;         // addresses of all prefixes here
    NSDictionary *declarations;  // and of those that begin here
}
@end
@implementation IdunnElement
@end

@interface NSXMLParser () {
    @package
    NSData *source;
    unsigned char *bytes;  // the document as UTF-8, with only line feeds at the ends of lines
    place end;
    int end_error;         // why it ends there, if not because it is over
    place at;              // where it is in the document, also when it reads an entity
    place counted;         // up to here lines are counted
    NSInteger lines;
    BOOL has_run, is_stopped;
    BOOL is_standalone, has_other_parts, ignores_rules;
    NSMutableDictionary *entities, *parameters, *rules;
    NSMutableArray *open; // elements
    NSMutableData *text;  // for the delegate
    unsigned long long expanded;
    int depth;
}
@end

// What is being read: the document, or the text of an entity.
struct input {
    place at, end;
    BOOL is_document;
};

// ---- Characters ----

static BOOL is_character(unsigned c) { // [2]
    return c == 9 || c == 10 || c == 13 || (c >= 0x20 && c < 0xd800) || (c >= 0xe000 && c < 0xfffe) || (c >= 0x10000 && c < 0x110000);
}
static BOOL is_in(unsigned c, const unsigned (*ranges)[2], size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (c >= ranges[i][0] && c <= ranges[i][1]) return YES;
    }
    return NO;
}
static BOOL starts_name(unsigned c) { // [4]
    static const unsigned ranges[][2] = {{'a', 'z'},         {'A', 'Z'},         {'_', '_'},         {':', ':'},
                                         {0xc0, 0xd6},       {0xd8, 0xf6},       {0xf8, 0x2ff},      {0x370, 0x37d},
                                         {0x37f, 0x1fff},    {0x200c, 0x200d},   {0x2070, 0x218f},   {0x2c00, 0x2fef},
                                         {0x3001, 0xd7ff},   {0xf900, 0xfdcf},   {0xfdf0, 0xfffd},   {0x10000, 0xeffff}};
    return is_in(c, ranges, sizeof ranges / sizeof *ranges);
}
static BOOL is_in_name(unsigned c) { // [4a]
    static const unsigned ranges[][2] = {{'0', '9'}, {'-', '.'}, {0xb7, 0xb7}, {0x300, 0x36f}, {0x203f, 0x2040}};
    return starts_name(c) || is_in(c, ranges, sizeof ranges / sizeof *ranges);
}
static BOOL is_space(unsigned c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; } // [3]
// A character of UTF-8 and its size, which is 0 if it is wrong.
static unsigned decode(place at, place end, int *size) {
    static const unsigned smallest[] = {0, 0, 0x80, 0x800, 0x10000};
    unsigned c = *at;
    int count = c < 0x80 ? 1 : c >= 0xc2 && c < 0xe0 ? 2 : c >= 0xe0 && c < 0xf0 ? 3 : c >= 0xf0 && c < 0xf5 ? 4 : 0;
    *size = 0;
    if (!count || end - at < count) return 0;
    if (count > 1) c &= 0x7fu >> count;
    for (int i = 1; i < count; i++) {
        if ((at[i] & 0xc0) != 0x80) return 0;
        c = c << 6 | (at[i] & 0x3f);
    }
    if (c < smallest[count] || (c >= 0xd800 && c < 0xe000) || c > 0x10ffff) return 0;
    *size = count;
    return c;
}
static int encode(unsigned c, unsigned char *out) {
    if (c < 0x80) return out[0] = (unsigned char)c, 1;
    int count = c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
    for (int i = count - 1; i > 0; i--, c >>= 6) out[i] = 0x80 | (c & 0x3f);
    out[0] = (unsigned char)(0xf00 >> count | c);
    return count;
}
static NSString *text_of(place from, place to) { return [[NSString alloc] initWithBytes:from length:(NSUInteger)(to - from) encoding:NSUTF8StringEncoding]; }

// ---- The document as UTF-8 ----

enum encoding { UTF8, LATIN1, ASCII, UTF16_BIG, UTF16_LITTLE, UTF32_BIG, UTF32_LITTLE };

// The next character in another encoding, or -1.
static long decode_other(place *at, place end, enum encoding encoding) {
    place from = *at;
    if (encoding == LATIN1 || encoding == ASCII) return (*at)++, encoding == ASCII && *from > 127 ? -1 : *from;
    if (encoding == UTF32_BIG || encoding == UTF32_LITTLE) {
        if (end - from < 4) return -1;
        *at += 4;
        unsigned c = encoding == UTF32_BIG ? (unsigned)from[0] << 24 | (unsigned)from[1] << 16 | (unsigned)from[2] << 8 | from[3]
                                           : (unsigned)from[3] << 24 | (unsigned)from[2] << 16 | (unsigned)from[1] << 8 | from[0];
        return c < 0x110000 ? (long)c : -1;
    }
    int high = encoding == UTF16_LITTLE;
    if (end - from < 2) return -1;
    *at += 2;
    unsigned c = (unsigned)from[high] << 8 | from[!high];
    if (c < 0xd800 || c >= 0xe000) return c;
    if (c >= 0xdc00 || end - from < 4) return -1;
    unsigned low = (unsigned)from[2 + high] << 8 | from[2 + !high];
    if (low < 0xdc00 || low >= 0xe000) return -1;
    *at += 2;
    return 0x10000 + ((c - 0xd800) << 10) + (low - 0xdc00);
}
// The name after "encoding=" in the first line, in capitals.
static void declared_encoding(place at, place end, char name[40]) {
    *name = 0;
    place close = end - at > 5 && !memcmp(at, "<?xml", 5) ? memchr(at, '>', (size_t)(end - at)) : NULL;
    place found = close ? memmem(at, (size_t)(close - at), "encoding", 8) : NULL;
    if (!found) return;
    for (found += 8; found < close && (is_space(*found) || *found == '='); found++) {}
    unsigned char quote = found < close ? *found++ : 0;
    if (quote != '"' && quote != '\'') return;
    size_t size = 0;
    for (; found < close && *found != quote && size < 39; found++) name[size++] = (char)(*found >= 'a' && *found <= 'z' ? *found - 32 : *found);
    name[size] = 0;
}
// Appendix F. Returns an error, or 0.
static int find_encoding(place *at, place end, enum encoding *encoding) {
    static const struct {
        const char *start;
        int size, mark; // of the mark that is no part of the text
        enum encoding encoding;
    } starts[] = {{"\0\0\xfe\xff", 4, 4, UTF32_BIG}, {"\xff\xfe\0\0", 4, 4, UTF32_LITTLE}, {"\0\0\0<", 4, 0, UTF32_BIG},
                  {"<\0\0\0", 4, 0, UTF32_LITTLE},   {"\xfe\xff", 2, 2, UTF16_BIG},        {"\xff\xfe", 2, 2, UTF16_LITTLE},
                  {"\0<", 2, 0, UTF16_BIG},          {"<\0", 2, 0, UTF16_LITTLE},          {"\xef\xbb\xbf", 3, 3, UTF8}};
    for (size_t i = 0; i < sizeof starts / sizeof *starts; i++) {
        if (end - *at < starts[i].size || memcmp(*at, starts[i].start, (size_t)starts[i].size)) continue;
        *at += starts[i].mark;
        *encoding = starts[i].encoding;
        return 0;
    }
    static const struct {
        const char *name;
        enum encoding encoding;
    } names[] = {{"UTF-8", UTF8}, {"UTF8", UTF8}, {"ISO-8859-1", LATIN1}, {"LATIN1", LATIN1}, {"US-ASCII", ASCII}, {"ASCII", ASCII}};
    char name[40];
    declared_encoding(*at, end, name);
    *encoding = UTF8;
    for (size_t i = 0; *name && i < sizeof names / sizeof *names; i++) {
        if (!strcmp(name, names[i].name)) return *encoding = names[i].encoding, 0;
    }
    // Two bytes for each character would have been found above.
    if (!strncmp(name, "UTF-16", 6)) return NSXMLParserInvalidEncodingError;
    return *name ? NSXMLParserEncodingNotSupportedError : 0;
}

@implementation NSXMLParser
@synthesize delegate = _delegate, shouldProcessNamespaces = _shouldProcessNamespaces;
@synthesize shouldReportNamespacePrefixes = _shouldReportNamespacePrefixes, shouldResolveExternalEntities = _shouldResolveExternalEntities;
@synthesize externalEntityResolvingPolicy = _externalEntityResolvingPolicy, allowedExternalEntityURLs = _allowedExternalEntityURLs;
@synthesize parserError = _parserError;

- (instancetype)initWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    source = [data copy];
    return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    NSData *data = url.isFileURL ? [NSData dataWithContentsOfURL:url] : nil;
    return data ? [self initWithData:data] : nil;
}
- (void)dealloc {
    free(bytes);
}

// Returns the error if nothing can be read.
- (int)convert {
    place from = source.bytes, stop = from + source.length;
    if (from == stop) return NSXMLParserEmptyDocumentError;
    enum encoding encoding;
    int error = find_encoding(&from, stop, &encoding);
    if (error) return error;
    unsigned char *out = bytes = idunn_allocate(3 * (size_t)(stop - from) + 4);
    BOOL was_return = NO;
    while (from < stop) {
        long c;
        if (encoding == UTF8) {
            int size;
            c = decode(from, stop, &size);
            from += size;
            if (!size) c = -1;
        } else {
            c = decode_other(&from, stop, encoding);
        }
        if (!c) { // the end of a C string is allowed, as in swift-corelibs-foundation's tests
            while (from < stop && !*from) from++;
            if (from == stop) break;
        }
        if (c < 0 || !is_character((unsigned)c)) {
            end_error = c < 0 ? NSXMLParserInvalidEncodingError : NSXMLParserInvalidCharacterError;
            break;
        }
        if (c == '\n' && was_return) { // 2.11
            was_return = NO;
            continue;
        }
        was_return = c == '\r';
        out += encode(was_return ? '\n' : (unsigned)c, out);
    }
    at = counted = bytes;
    end = out;
    return 0;
}

// ---- Reading ----

// The delegate hears of the first mistake, and then nothing more.
static BOOL fail(NSXMLParser *self, const struct input *in, int code) {
    if (self->is_stopped) return NO;
    // A character that is not allowed looks like the end.
    if (in && in->is_document && in->at >= in->end && self->end_error) code = self->end_error;
    if (in && in->is_document) self->at = in->at;
    self->is_stopped = YES;
    self->_parserError = [NSError errorWithDomain:NSXMLParserErrorDomain code:code userInfo:nil];
    id<NSXMLParserDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(parser:parseErrorOccurred:)]) [delegate parser:self parseErrorOccurred:self->_parserError];
    return NO;
}
#define FAIL(code) return fail(self, in, NSXMLParser##code##Error)
// Does this if the delegate has the method, and leaves if it stopped the parser.
#define TELL(method, ...)                                                                                              \
    do {                                                                                                               \
        if (in->is_document) self->at = in->at;                                                                        \
        id<NSXMLParserDelegate> delegate = self.delegate;                                                              \
        if ([delegate respondsToSelector:@selector(method)]) __VA_ARGS__;                                              \
        if (self->is_stopped) return NO;                                                                               \
    } while (0)

static BOOL skip_space(struct input *in) {
    place from = in->at;
    while (in->at < in->end && is_space(*in->at)) in->at++;
    return in->at > from;
}
static BOOL sees(const struct input *in, const char *word) {
    size_t size = strlen(word);
    return (size_t)(in->end - in->at) >= size && !memcmp(in->at, word, size);
}
static BOOL eats(struct input *in, const char *word) {
    if (!sees(in, word)) return NO;
    in->at += strlen(word);
    return YES;
}
// A name [5], or with `is_token` any characters of names [7]. nil if there is none.
static NSString *read_word(struct input *in, BOOL is_token) {
    place from = in->at;
    for (int size; in->at < in->end; in->at += size) {
        unsigned c = decode(in->at, in->end, &size);
        if (!(in->at == from && !is_token ? starts_name(c) : is_in_name(c))) break;
    }
    return in->at > from ? text_of(from, in->at) : nil;
}
static NSString *read_name(struct input *in) { return read_word(in, NO); }
// What is before `mark`, which is skipped. NULL if it does not come.
static place read_until(struct input *in, const char *mark) {
    place found = memmem(in->at, (size_t)(in->end - in->at), mark, strlen(mark));
    if (found) in->at = found + strlen(mark);
    else in->at = in->end;
    return found;
}
// [11]. The caller has seen a quote.
static NSString *read_quoted(struct input *in) {
    place from = in->at + 1;
    const char quote[2] = {(char)*in->at++, 0};
    place to = read_until(in, quote);
    return to ? text_of(from, to) : nil;
}
static BOOL sees_quote(const struct input *in) { return in->at < in->end && (*in->at == '"' || *in->at == '\''); }

static BOOL send_text(NSXMLParser *self, struct input *in) {
    if (!self->text.length) return YES;
    NSString *string = [[NSString alloc] initWithData:self->text encoding:NSUTF8StringEncoding];
    self->text.length = 0;
    TELL(parser:foundCharacters:, [delegate parser:self foundCharacters:string]);
    return YES;
}

// "&#...;" [66]. The place is after the number sign.
static BOOL read_character_reference(NSXMLParser *self, struct input *in, NSMutableData *out) {
    BOOL is_hexadecimal = eats(in, "x");
    unsigned value = 0;
    int digits = 0;
    for (; in->at < in->end && *in->at != ';'; in->at++, digits++) {
        unsigned c = *in->at, digit = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : 99;
        if (digit >= (is_hexadecimal ? 16 : 10)) {
            if (is_hexadecimal) FAIL(InvalidHexCharacterRef);
            FAIL(InvalidDecimalCharacterRef);
        }
        if (value < 0x110000) value = value * (is_hexadecimal ? 16 : 10) + digit;
    }
    if (in->at == in->end) FAIL(CharacterRefAtEOF);
    in->at++;
    if (!digits || !is_character(value)) FAIL(InvalidCharacterRef);
    unsigned char character[4];
    [out appendBytes:character length:(NSUInteger)encode(value, character)];
    return YES;
}

static BOOL read_content(NSXMLParser *self, struct input *in, BOOL is_root);
static BOOL read_value(NSXMLParser *self, struct input *in, int quote, NSMutableData *out);

// The text of an entity, in content or in the value of an attribute.
static BOOL read_entity(NSXMLParser *self, struct input *in, IdunnEntity *entity, NSMutableData *out) {
    // A few short entities that contain each other can stand for gigabytes. The limits are
    // those of Expat, and the depth is that of libxml2.
    enum { DEEPEST = 40, FREE = 8 << 20, MOST_TIMES = 100 };
    self->expanded += entity->text.length;
    BOOL is_too_large = self->expanded > FREE && self->expanded > MOST_TIMES * (unsigned long long)(self->end - self->bytes);
    if (entity->is_open || self->depth >= DEEPEST || is_too_large) FAIL(EntityRefLoop);
    struct input inner = {entity->text.bytes, (place)entity->text.bytes + entity->text.length, NO};
    if (in->is_document) self->at = in->at;
    entity->is_open = YES;
    self->depth++;
    BOOL is_right = out ? read_value(self, &inner, 0, out) : read_content(self, &inner, NO);
    self->depth--;
    entity->is_open = NO;
    return is_right;
}
// "&...;" [67]. With `out` it is in the value of an attribute.
static BOOL read_reference(NSXMLParser *self, struct input *in, NSMutableData *out) {
    in->at++;
    if (eats(in, "#")) return read_character_reference(self, in, out ? out : self->text);
    NSString *name = read_name(in);
    if (!name) FAIL(EntityReferenceWithoutName);
    if (!eats(in, ";")) FAIL(EntityReferenceMissingSemi);
    static const char *const known[][2] = {{"lt", "<"}, {"gt", ">"}, {"amp", "&"}, {"apos", "'"}, {"quot", "\""}};
    for (int i = 0; i < 5; i++) {
        if (strcmp(name.UTF8String, known[i][0])) continue;
        [out ? out : self->text appendBytes:known[i][1] length:1];
        return YES;
    }
    IdunnEntity *entity = self->entities[name];
    if (entity && entity->notation) FAIL(UnparsedEntity);
    if (entity && entity->text) return read_entity(self, in, entity, out);
    if (entity && out) FAIL(EntityIsExternal);
    // The delegate can know it.
    id<NSXMLParserDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(parser:resolveExternalEntityName:systemID:)]) {
        if (in->is_document) self->at = in->at;
        NSData *data = [delegate parser:self resolveExternalEntityName:name systemID:entity ? entity->systemID : nil];
        if (self->is_stopped) return NO;
        if (data) {
            [out ? out : self->text appendData:data];
            return YES;
        }
    }
    // It is only a mistake if it cannot be in a part that was not read.
    if (entity || (self->has_other_parts && !self->is_standalone)) return YES;
    FAIL(UndeclaredEntity);
}
// The value of an attribute [10] up to `quote`, or the text of an entity in it.
static BOOL read_value(NSXMLParser *self, struct input *in, int quote, NSMutableData *out) {
    while (in->at < in->end && *in->at != quote) {
        if (*in->at == '<') FAIL(LessThanSymbolInAttribute);
        if (*in->at == '&') {
            if (!read_reference(self, in, out)) return NO;
            continue;
        }
        place from = in->at;
        while (in->at < in->end && *in->at != quote && *in->at != '<' && *in->at != '&' && !is_space(*in->at)) in->at++;
        [out appendBytes:from length:(NSUInteger)(in->at - from)];
        if (in->at < in->end && is_space(*in->at)) in->at++, [out appendBytes:" " length:1]; // 3.3.3
    }
    if (!quote) return YES;
    if (in->at == in->end) FAIL(AttributeNotFinished);
    in->at++;
    return YES;
}
static NSString *read_attribute(NSXMLParser *self, struct input *in) {
    if (!sees_quote(in)) return fail(self, in, NSXMLParserAttributeNotStartedError), nil;
    int quote = *in->at++;
    NSMutableData *value = [NSMutableData data];
    if (!read_value(self, in, quote, value)) return nil;
    return [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding];
}
static NSString *with_single_spaces(NSString *value) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *part in [value componentsSeparatedByString:@" "]) {
        if (part.length) [parts addObject:part];
    }
    return [parts componentsJoinedByString:@" "];
}

// "<!--" is skipped [15].
static BOOL read_comment(NSXMLParser *self, struct input *in) {
    place from = in->at, to = read_until(in, "--");
    if (!to) FAIL(CommentNotFinished);
    if (!eats(in, ">")) FAIL(CommentContainsDoubleHyphen);
    TELL(parser:foundComment:, [delegate parser:self foundComment:text_of(from, to)]);
    return YES;
}
// "<?" is skipped [16].
static BOOL read_instruction(NSXMLParser *self, struct input *in) {
    NSString *target = read_name(in), *data = nil;
    if (!target) FAIL(ProcessingInstructionNotStarted);
    if ([target caseInsensitiveCompare:@"xml"] == NSOrderedSame) FAIL(MisplacedXMLDeclaration);
    BOOL has_space = skip_space(in);
    place from = in->at, to = read_until(in, "?>");
    if (!to) FAIL(ProcessingInstructionNotFinished);
    if (to > from && !has_space) FAIL(SpaceRequired);
    if (to > from) data = text_of(from, to);
    TELL(parser:foundProcessingInstructionWithTarget:data:, [delegate parser:self foundProcessingInstructionWithTarget:target data:data]);
    return YES;
}

// ---- Elements ----

// The parts that the delegate gets of a name.
static void take_apart(NSXMLParser *self, IdunnElement *element, NSString **name, NSString **address, NSString **qualified) {
    *name = element->name;
    *address = *qualified = nil;
    if (!self->_shouldProcessNamespaces) return;
    *qualified = element->name;
    NSRange colon = [element->name rangeOfString:@":"];
    NSString *prefix = colon.length ? [element->name substringToIndex:colon.location] : @"";
    if (colon.length) *name = [element->name substringFromIndex:colon.location + 1];
    *address = element->scope[prefix];
    if (!*address) *address = @"";
}
static BOOL end_element(NSXMLParser *self, struct input *in) {
    IdunnElement *element = self->open.lastObject;
    [self->open removeLastObject];
    NSString *name, *address, *qualified;
    take_apart(self, element, &name, &address, &qualified);
    TELL(parser:didEndElement:namespaceURI:qualifiedName:, [delegate parser:self didEndElement:name namespaceURI:address qualifiedName:qualified]);
    for (NSString *prefix in self->_shouldReportNamespacePrefixes ? element->declarations : nil) {
        TELL(parser:didEndMappingPrefix:, [delegate parser:self didEndMappingPrefix:prefix]);
    }
    return YES;
}
// "<" is skipped [40, 44].
static BOOL start_element(NSXMLParser *self, struct input *in) {
    IdunnElement *element = [IdunnElement new];
    element->name = read_name(in);
    if (!element->name) FAIL(NameRequired);
    NSArray *defaults = self->rules[element->name];
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    BOOL is_empty = NO;
    for (;;) {
        BOOL has_space = skip_space(in);
        if (eats(in, ">")) break;
        if ((is_empty = eats(in, "/>"))) break;
        if (in->at == in->end) FAIL(UnfinishedTag);
        NSString *name = read_name(in);
        if (!name) FAIL(NameRequired);
        if (!has_space) FAIL(SpaceRequired);
        skip_space(in);
        if (!eats(in, "=")) FAIL(AttributeHasNoValue);
        skip_space(in);
        NSString *value = read_attribute(self, in);
        if (!value) return NO;
        if (attributes[name]) FAIL(AttributeRedefined);
        attributes[name] = value;
    }
    for (IdunnAttributeRule *rule in defaults) {
        NSString *value = attributes[rule->name];
        if (value && !rule->is_text) attributes[rule->name] = with_single_spaces(value);
        else if (!value && rule->value) attributes[rule->name] = rule->value;
    }

    NSMutableDictionary *declarations = nil;
    for (NSString *name in attributes.allKeys) {
        if (![name hasPrefix:@"xmlns"]) continue;
        NSString *prefix = name.length == 5 ? @"" : [name characterAtIndex:5] == ':' ? [name substringFromIndex:6] : nil;
        if (!prefix) continue;
        if (!declarations) declarations = [NSMutableDictionary dictionary];
        declarations[prefix] = attributes[name];
        if (self->_shouldProcessNamespaces) [attributes removeObjectForKey:name];
    }
    IdunnElement *parent = self->open.lastObject;
    element->scope = parent ? parent->scope : @{@"xml" : @"http://www.w3.org/XML/1998/namespace"};
    if (declarations) {
        NSMutableDictionary *scope = [element->scope mutableCopy];
        [scope addEntriesFromDictionary:declarations];
        element->scope = scope;
        element->declarations = declarations;
    }
    [self->open addObject:element];
    for (NSString *prefix in self->_shouldReportNamespacePrefixes ? declarations : nil) {
        TELL(parser:didStartMappingPrefix:toURI:, [delegate parser:self didStartMappingPrefix:prefix toURI:declarations[prefix]]);
    }
    NSString *name, *address, *qualified;
    take_apart(self, element, &name, &address, &qualified);
    TELL(parser:didStartElement:namespaceURI:qualifiedName:attributes:,
         [delegate parser:self didStartElement:name namespaceURI:address qualifiedName:qualified attributes:attributes]);
    return !is_empty || end_element(self, in);
}

// Up to the end of the root element, or all of the text of an entity [43].
static BOOL read_content(NSXMLParser *self, struct input *in, BOOL is_root) {
    NSUInteger around = self->open.count - is_root;
    while (in->at < in->end) @autoreleasepool {
        if (*in->at == '&') {
            if (!read_reference(self, in, nil)) return NO;
            continue;
        }
        if (*in->at != '<') {
            place from = in->at, next = memchr(from, '<', (size_t)(in->end - from));
            in->at = next ? next : in->end;
            next = memchr(from, '&', (size_t)(in->at - from));
            if (next) in->at = next;
            place wrong = memmem(from, (size_t)(in->at - from), "]]>", 3);
            if (wrong) {
                in->at = wrong;
                FAIL(MisplacedCDATAEndString);
            }
            [self->text appendBytes:from length:(NSUInteger)(in->at - from)];
            continue;
        }
        if (!send_text(self, in)) return NO;
        if (eats(in, "</")) {
            IdunnElement *element = self->open.lastObject;
            if (self->open.count == around) FAIL(NotWellBalanced); // it began outside of the entity
            NSString *name = read_name(in);
            if (!name) FAIL(NameRequired);
            if (![name isEqualToString:element->name]) FAIL(TagNameMismatch);
            skip_space(in);
            if (!eats(in, ">")) FAIL(GTRequired);
            if (!end_element(self, in)) return NO;
            if (is_root && self->open.count == around) return YES;
        } else if (eats(in, "<!--")) {
            if (!read_comment(self, in)) return NO;
        } else if (eats(in, "<![CDATA[")) {
            place from = in->at, to = read_until(in, "]]>");
            if (!to) FAIL(CDATANotFinished);
            if ([self.delegate respondsToSelector:@selector(parser:foundCDATA:)]) {
                TELL(parser:foundCDATA:, [delegate parser:self foundCDATA:[NSData dataWithBytes:from length:(NSUInteger)(to - from)]]);
            } else {
                [self->text appendBytes:from length:(NSUInteger)(to - from)];
            }
        } else if (eats(in, "<?")) {
            if (!read_instruction(self, in)) return NO;
        } else {
            in->at++;
            if (!start_element(self, in)) return NO;
        }
    }
    if (is_root) FAIL(PrematureDocumentEnd);
    if (self->open.count != around) FAIL(NotWellBalanced);
    return YES;
}

// ---- The document type ----

// [75], or [83] with `is_notation`. Nothing is there if both stay nil.
static BOOL read_external(NSXMLParser *self, struct input *in, BOOL is_notation, NSString **public_id, NSString **system_id) {
    BOOL is_public = eats(in, "PUBLIC");
    if (!is_public && !eats(in, "SYSTEM")) return YES;
    if (!skip_space(in)) FAIL(SpaceRequired);
    if (!sees_quote(in)) FAIL(LiteralNotStarted);
    if (is_public) {
        NSString *name = *public_id = read_quoted(in);
        if (!name) FAIL(LiteralNotFinished);
        for (const char *c = name.UTF8String; *c; c++) { // [13]
            BOOL is_letter = (*c >= 'a' && *c <= 'z') || (*c >= 'A' && *c <= 'Z') || (*c >= '0' && *c <= '9');
            if (!is_letter && !strchr(" \n-'()+,./:=?;!*#@$_%", *c)) FAIL(PublicIdentifierRequired);
        }
        BOOL has_space = skip_space(in);
        if (!sees_quote(in)) {
            if (is_notation) return YES;
            FAIL(URIRequired);
        }
        if (!has_space) FAIL(SpaceRequired);
    }
    if (!(*system_id = read_quoted(in))) FAIL(LiteralNotFinished);
    return YES;
}
// The value of an entity [9]. References to other entities stay in it.
static NSData *read_entity_value(NSXMLParser *self, struct input *in) {
    int quote = *in->at++;
    NSMutableData *value = [NSMutableData data];
    while (in->at < in->end && *in->at != quote) {
        place from = in->at;
        if (*from == '%') return fail(self, in, NSXMLParserParsedEntityRefInInternalError), nil;
        if (eats(in, "&#")) {
            if (!read_character_reference(self, in, value)) return nil;
            continue;
        }
        if (eats(in, "&")) {
            if (!read_name(in)) return fail(self, in, NSXMLParserEntityReferenceWithoutNameError), nil;
            if (!eats(in, ";")) return fail(self, in, NSXMLParserEntityReferenceMissingSemiError), nil;
        } else {
            while (in->at < in->end && *in->at != quote && *in->at != '%' && *in->at != '&') in->at++;
        }
        [value appendBytes:from length:(NSUInteger)(in->at - from)];
    }
    if (in->at == in->end) return fail(self, in, NSXMLParserEntityNotFinishedError), nil;
    in->at++;
    return value;
}
static BOOL read_entity_rule(NSXMLParser *self, struct input *in) { // [70]
    if (!skip_space(in)) FAIL(SpaceRequired);
    BOOL is_parameter = eats(in, "%");
    if (is_parameter && !skip_space(in)) FAIL(SpaceRequired);
    NSString *name = read_name(in);
    if (!name) FAIL(NameRequired);
    if (!skip_space(in)) FAIL(SpaceRequired);
    IdunnEntity *entity = [IdunnEntity new];
    NSString *public_id = nil, *system_id = nil;
    if (sees_quote(in)) {
        if (!(entity->text = read_entity_value(self, in))) return NO;
    } else {
        if (!read_external(self, in, NO, &public_id, &system_id)) return NO;
        if (!system_id) FAIL(EntityValueRequired);
        entity->publicID = public_id;
        entity->systemID = system_id;
        BOOL has_space = skip_space(in);
        if (!is_parameter && sees(in, "NDATA")) {
            if (!has_space) FAIL(SpaceRequired);
            in->at += 5;
            if (!skip_space(in)) FAIL(SpaceRequired);
            if (!(entity->notation = read_name(in))) FAIL(NameRequired);
        }
    }
    skip_space(in);
    if (!eats(in, ">")) FAIL(EntityNotFinished);
    NSMutableDictionary *all = is_parameter ? self->parameters : self->entities;
    if (!self->ignores_rules && !all[name]) all[name] = entity; // the first one counts
    if (is_parameter) return YES;
    if (entity->text) {
        TELL(parser:foundInternalEntityDeclarationWithName:value:,
             [delegate parser:self foundInternalEntityDeclarationWithName:name value:[[NSString alloc] initWithData:entity->text encoding:NSUTF8StringEncoding]]);
    } else if (entity->notation) {
        TELL(parser:foundUnparsedEntityDeclarationWithName:publicID:systemID:notationName:,
             [delegate parser:self foundUnparsedEntityDeclarationWithName:name publicID:public_id systemID:system_id notationName:entity->notation]);
    } else {
        TELL(parser:foundExternalEntityDeclarationWithName:publicID:systemID:,
             [delegate parser:self foundExternalEntityDeclarationWithName:name publicID:public_id systemID:system_id]);
    }
    return YES;
}
static BOOL read_notation_rule(NSXMLParser *self, struct input *in) { // [82]
    if (!skip_space(in)) FAIL(SpaceRequired);
    NSString *name = read_name(in), *public_id = nil, *system_id = nil;
    if (!name) FAIL(NotationNotStarted);
    if (!skip_space(in)) FAIL(SpaceRequired);
    if (!read_external(self, in, YES, &public_id, &system_id)) return NO;
    if (!public_id && !system_id) FAIL(URIRequired);
    skip_space(in);
    if (!eats(in, ">")) FAIL(NotationNotFinished);
    TELL(parser:foundNotationDeclarationWithName:publicID:systemID:,
         [delegate parser:self foundNotationDeclarationWithName:name publicID:public_id systemID:system_id]);
    return YES;
}
static void skip_count(struct input *in) {
    if (in->at < in->end && strchr("?*+", *in->at)) in->at++;
}
// What an element can contain [47 to 50]. "(" is skipped.
static BOOL read_group(NSXMLParser *self, struct input *in, int level) {
    enum { DEEPEST = 128 }; // as in libxml2
    if (level > DEEPEST) FAIL(ElementContentDeclNotFinished);
    int separator = 0;
    for (;;) {
        skip_space(in);
        if (eats(in, "(")) {
            if (!read_group(self, in, level + 1)) return NO;
        } else {
            if (!read_name(in)) FAIL(ElementContentDeclNotStarted);
            skip_count(in);
        }
        skip_space(in);
        if (eats(in, ")")) break;
        int next = in->at < in->end ? *in->at : 0;
        if ((next != '|' && next != ',') || (separator && next != separator)) FAIL(SeparatorRequired);
        separator = next;
        in->at++;
    }
    skip_count(in);
    return YES;
}
static BOOL read_mixed(NSXMLParser *self, struct input *in) { // [51], after "#PCDATA"
    BOOL has_names = NO;
    for (;;) {
        skip_space(in);
        if (eats(in, ")")) break;
        if (!eats(in, "|")) FAIL(MixedContentDeclNotFinished);
        skip_space(in);
        if (!read_name(in)) FAIL(NameRequired);
        has_names = YES;
    }
    if (!eats(in, "*") && has_names) FAIL(MixedContentDeclNotFinished);
    return YES;
}
static BOOL read_element_rule(NSXMLParser *self, struct input *in) { // [45]
    if (!skip_space(in)) FAIL(SpaceRequired);
    NSString *name = read_name(in);
    if (!name) FAIL(NameRequired);
    if (!skip_space(in)) FAIL(SpaceRequired);
    place from = in->at;
    if (eats(in, "(")) {
        skip_space(in);
        if (!(eats(in, "#PCDATA") ? read_mixed(self, in) : read_group(self, in, 0))) return NO;
    } else if (!eats(in, "EMPTY") && !eats(in, "ANY")) {
        FAIL(ElementContentDeclNotStarted);
    }
    NSString *model = text_of(from, in->at);
    skip_space(in);
    if (!eats(in, ">")) FAIL(GTRequired);
    TELL(parser:foundElementDeclarationWithName:model:, [delegate parser:self foundElementDeclarationWithName:name model:model]);
    return YES;
}
// [54]. The type as it is written.
static NSString *read_type(NSXMLParser *self, struct input *in) {
    // Longer words come before those that they begin with.
    static const char *const words[] = {"CDATA", "IDREFS", "IDREF", "ID", "ENTITY", "ENTITIES", "NMTOKENS", "NMTOKEN"};
    place from = in->at;
    for (size_t i = 0; i < sizeof words / sizeof *words; i++) {
        if (eats(in, words[i])) return text_of(from, in->at);
    }
    BOOL is_notation = eats(in, "NOTATION");
    if (is_notation && !skip_space(in)) return fail(self, in, NSXMLParserSpaceRequiredError), nil;
    if (!eats(in, "(")) return fail(self, in, NSXMLParserAttributeListNotStartedError), nil;
    do {
        skip_space(in);
        if (!read_word(in, !is_notation)) return fail(self, in, NSXMLParserNMTOKENRequiredError), nil;
        skip_space(in);
    } while (eats(in, "|"));
    if (!eats(in, ")")) return fail(self, in, NSXMLParserAttributeListNotFinishedError), nil;
    return text_of(from, in->at);
}
static BOOL read_attribute_rules(NSXMLParser *self, struct input *in) { // [52]
    if (!skip_space(in)) FAIL(SpaceRequired);
    NSString *element = read_name(in);
    if (!element) FAIL(NameRequired);
    for (;;) {
        BOOL has_space = skip_space(in);
        if (eats(in, ">")) return YES;
        if (!has_space) FAIL(SpaceRequired);
        IdunnAttributeRule *rule = [IdunnAttributeRule new];
        if (!(rule->name = read_name(in))) FAIL(NameRequired);
        if (!skip_space(in)) FAIL(SpaceRequired);
        NSString *type = read_type(self, in);
        if (!type) return NO;
        rule->is_text = [type isEqualToString:@"CDATA"];
        if (!skip_space(in)) FAIL(SpaceRequired);
        if (!eats(in, "#REQUIRED") && !eats(in, "#IMPLIED")) { // [60]
            if (eats(in, "#FIXED") && !skip_space(in)) FAIL(SpaceRequired);
            if (!(rule->value = read_attribute(self, in))) return NO;
            if (!rule->is_text) rule->value = with_single_spaces(rule->value);
        }
        if (!self->ignores_rules) {
            NSMutableArray *list = self->rules[element];
            if (!list) self->rules[element] = list = [NSMutableArray array];
            BOOL is_known = NO;
            for (IdunnAttributeRule *other in list) is_known |= [other->name isEqualToString:rule->name];
            if (!is_known) [list addObject:rule];
        }
        TELL(parser:foundAttributeDeclarationWithName:forElement:type:defaultValue:,
             [delegate parser:self foundAttributeDeclarationWithName:rule->name forElement:element type:type defaultValue:rule->value]);
    }
}
// Up to "]", or all of the text of a parameter entity [28b].
static BOOL read_rules(NSXMLParser *self, struct input *in, BOOL is_entity) {
    for (;;) @autoreleasepool {
        skip_space(in);
        if (in->at == in->end) {
            if (is_entity) return YES;
            FAIL(DOCTYPEDeclNotFinished);
        }
        if (!is_entity && eats(in, "]")) return YES;
        BOOL is_right;
        if (eats(in, "%")) { // [69]
            NSString *name = read_name(in);
            if (!name) FAIL(ParsedEntityRefNoName);
            if (!eats(in, ";")) FAIL(ParsedEntityRefMissingSemi);
            IdunnEntity *entity = self->parameters[name];
            if (!entity && (!self->has_other_parts || self->is_standalone)) FAIL(UndeclaredEntity);
            self->has_other_parts = YES;
            if (!entity || !entity->text) { // rules after one that is not read can be wrong (5.1)
                self->ignores_rules |= !self->is_standalone;
                continue;
            }
            enum { DEEPEST = 40 };
            self->expanded += entity->text.length;
            if (entity->is_open || self->depth >= DEEPEST || self->expanded > 8 << 20) FAIL(EntityRefLoop);
            struct input inner = {entity->text.bytes, (place)entity->text.bytes + entity->text.length, NO};
            if (in->is_document) self->at = in->at;
            entity->is_open = YES;
            self->depth++;
            is_right = read_rules(self, &inner, YES);
            self->depth--;
            entity->is_open = NO;
        } else if (eats(in, "<!--")) {
            is_right = read_comment(self, in);
        } else if (eats(in, "<?")) {
            is_right = read_instruction(self, in);
        } else if (eats(in, "<!ENTITY")) {
            is_right = read_entity_rule(self, in);
        } else if (eats(in, "<!ELEMENT")) {
            is_right = read_element_rule(self, in);
        } else if (eats(in, "<!ATTLIST")) {
            is_right = read_attribute_rules(self, in);
        } else if (eats(in, "<!NOTATION")) {
            is_right = read_notation_rule(self, in);
        } else {
            FAIL(DOCTYPEDeclNotFinished);
        }
        if (!is_right) return NO;
    }
}
static BOOL read_document_type(NSXMLParser *self, struct input *in) { // [28], after "<!DOCTYPE"
    if (!skip_space(in)) FAIL(SpaceRequired);
    if (!read_name(in)) FAIL(NameRequired);
    BOOL has_space = skip_space(in);
    NSString *public_id = nil, *system_id = nil;
    place from = in->at;
    if (!read_external(self, in, NO, &public_id, &system_id)) return NO;
    if (in->at > from && !has_space) FAIL(SpaceRequired);
    self->has_other_parts = system_id != nil;
    skip_space(in);
    if (eats(in, "[") && !read_rules(self, in, NO)) return NO;
    skip_space(in);
    if (!eats(in, ">")) FAIL(DOCTYPEDeclNotFinished);
    return YES;
}

// ---- The whole ----

// One part of the first line, such as version="1.0". Returns nil if it is not there.
static NSString *read_setting(struct input *in, const char *name) {
    struct input start = *in;
    if (skip_space(in) && eats(in, name)) {
        skip_space(in);
        if (eats(in, "=")) {
            skip_space(in);
            NSString *value = sees_quote(in) ? read_quoted(in) : nil;
            if (value) return value;
        }
    }
    *in = start;
    return nil;
}
static BOOL has_only(NSString *text, const char *others) {
    for (const char *c = text.UTF8String; *c; c++) {
        BOOL is_letter = (*c >= 'a' && *c <= 'z') || (*c >= 'A' && *c <= 'Z');
        if (!(is_letter && others[0] == 'a') && !(*c >= '0' && *c <= '9') && !strchr(others, *c)) return NO;
    }
    return text.length > 0;
}
static BOOL read_first_line(NSXMLParser *self, struct input *in) { // [23]
    if (!sees(in, "<?xml") || in->end - in->at < 6 || !is_space(in->at[5])) return YES;
    in->at += 5;
    NSString *version = read_setting(in, "version");
    if (![version hasPrefix:@"1."] || !has_only([version substringFromIndex:2], "")) FAIL(XMLDeclNotStarted);
    NSString *encoding = read_setting(in, "encoding"), *standalone = read_setting(in, "standalone");
    char first = encoding.length ? encoding.UTF8String[0] | 32 : 'a';
    if (encoding && (first < 'a' || first > 'z' || !has_only(encoding, "a._-"))) FAIL(InvalidEncodingName); // [81]
    if (standalone && ![@[ @"yes", @"no" ] containsObject:standalone]) FAIL(StandaloneValue);
    self->is_standalone = [standalone isEqualToString:@"yes"];
    skip_space(in);
    if (!eats(in, "?>")) FAIL(XMLDeclNotFinished);
    return YES;
}
// Comments and instructions around the root element [27].
static BOOL read_around(NSXMLParser *self, struct input *in) {
    for (;;) {
        skip_space(in);
        if (eats(in, "<!--")) {
            if (!read_comment(self, in)) return NO;
        } else if (eats(in, "<?")) {
            if (!read_instruction(self, in)) return NO;
        } else {
            return YES;
        }
    }
}
static BOOL read_document(NSXMLParser *self, struct input *in) { // [1]
    if (!read_first_line(self, in)) return NO;
    TELL(parserDidStartDocument:, [delegate parserDidStartDocument:self]);
    if (!read_around(self, in)) return NO;
    if (eats(in, "<!DOCTYPE") && (!read_document_type(self, in) || !read_around(self, in))) return NO;
    if (in->at == in->end) FAIL(EmptyDocument);
    if (!eats(in, "<")) FAIL(DocumentStart);
    if (!start_element(self, in)) return NO;
    if (self->open.count && !read_content(self, in, YES)) return NO;
    if (!read_around(self, in)) return NO;
    if (in->at < in->end || self->end_error) FAIL(ExtraContent);
    TELL(parserDidEndDocument:, [delegate parserDidEndDocument:self]);
    return YES;
}

- (BOOL)parse {
    if (has_run) return NO;
    has_run = YES;
    entities = [NSMutableDictionary dictionary];
    parameters = [NSMutableDictionary dictionary];
    rules = [NSMutableDictionary dictionary];
    open = [NSMutableArray array];
    text = [NSMutableData data];
    int problem = [self convert];
    if (problem) return fail(self, NULL, problem);
    struct input in = {bytes, end, YES};
    return read_document(self, &in);
}
- (void)abortParsing {
    if (has_run) fail(self, NULL, NSXMLParserDelegateAbortedParseError);
}

- (NSInteger)lineNumber {
    if (at < counted) counted = bytes, lines = 0;
    for (; counted < at; counted++) lines += *counted == '\n';
    return has_run ? lines + 1 : 0;
}
- (NSInteger)columnNumber {
    if (!at) return 0;
    place from = at;
    while (from > bytes && from[-1] != '\n') from--;
    return at - from + 1;
}
- (NSString *)publicID {
    return nil;
}
- (NSString *)systemID {
    return nil;
}
@end
