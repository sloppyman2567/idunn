// NSURL. Relative ones keep their text and their base, and are put together
// as RFC 3986 says.
#include "File.h"
#include "Text.h"

NSString *const NSURLTagNamesKey = @"NSURLTagNamesKey";
NSString *const NSURLIsDirectoryKey = @"NSURLIsDirectoryKey";
NSString *const NSURLIsRegularFileKey = @"NSURLIsRegularFileKey";
NSString *const NSURLIsSymbolicLinkKey = @"NSURLIsSymbolicLinkKey";
NSString *const NSURLFileSizeKey = @"NSURLFileSizeKey";
NSString *const NSURLNameKey = @"NSURLNameKey";
NSString *const NSURLPathKey = @"_NSURLPathKey";

// Where the parts of the text are. `path` always exists.
struct parts {
    NSRange scheme, host, path, rest; // `rest` is the query and the fragment
};

static struct parts split(NSString *string) {
    OPEN(string, text);
    NSRange none = NSMakeRange(NSNotFound, 0);
    struct parts parts = {none, none, none, none};
    NSUInteger at = 0, i = 0;
    for (; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        if (c == ':' && i) {
            parts.scheme = NSMakeRange(0, i);
            at = i + 1;
        }
        BOOL is_letter = idunn_lower(c) >= 'a' && idunn_lower(c) <= 'z';
        if (!is_letter && (!i || !((c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'))) break;
    }
    if (at + 1 < text.length && idunn_unit(&text, at) == '/' && idunn_unit(&text, at + 1) == '/') {
        NSUInteger start = at += 2;
        while (at < text.length && !strchr("/?#", idunn_unit(&text, at) & 0x7f)) at++;
        parts.host = NSMakeRange(start, at - start);
    }
    NSUInteger start = at;
    while (at < text.length && idunn_unit(&text, at) != '?' && idunn_unit(&text, at) != '#') at++;
    parts.path = NSMakeRange(start, at - start);
    if (at < text.length) parts.rest = NSMakeRange(at, text.length - at);
    return parts;
}

static NSString *encode(NSString *path) {
    NSData *data = [path dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    struct units out = {0};
    for (NSUInteger i = 0; i < data.length; i++) {
        unsigned char c = bytes[i];
        BOOL is_plain = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                        (c && c < 0x80 && strchr("-._~!$&'()*+,=:@/", c));
        if (is_plain) {
            idunn_append(&out, c);
        } else {
            idunn_append(&out, '%');
            idunn_append(&out, (unichar)"0123456789ABCDEF"[c >> 4]);
            idunn_append(&out, (unichar)"0123456789ABCDEF"[c & 15]);
        }
    }
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}

static int digit(unsigned char c) {
    return c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1;
}
static NSString *decode(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    NSUInteger size = data.length, count = 0;
    char *out = idunn_allocate(size + 1);
    for (NSUInteger i = 0; i < size; i++) {
        if (bytes[i] == '%' && i + 2 < size && digit(bytes[i + 1]) >= 0 && digit(bytes[i + 2]) >= 0) {
            out[count++] = (char)(digit(bytes[i + 1]) << 4 | digit(bytes[i + 2]));
            i += 2;
        } else {
            out[count++] = (char)bytes[i];
        }
    }
    NSString *result = [[NSString alloc] initWithBytes:out length:count encoding:NSUTF8StringEncoding];
    free(out);
    return result;
}

// Follow "." and "..".
static NSString *without_dots(NSString *path) {
    NSMutableArray *kept = [NSMutableArray array];
    NSArray *parts = [path componentsSeparatedByString:@"/"];
    NSUInteger index = 0;
    for (NSString *part in parts) {
        BOOL is_last = ++index == parts.count, up = [part isEqualToString:@".."];
        if (up || [part isEqualToString:@"."]) {
            if (up && kept.count > 1) [kept removeLastObject];
            if (is_last) [kept addObject:@""];
        } else {
            [kept addObject:part];
        }
    }
    return [kept componentsJoinedByString:@"/"];
}

static NSString *without_last_slash(NSString *path) {
    return path.length > 1 && [path hasSuffix:@"/"] ? [path substringToIndex:path.length - 1] : path;
}

@implementation NSURL {
    NSString *text;
    struct parts parts;
}

- (instancetype)initWithString:(NSString *)string relativeToURL:(NSURL *)base {
    if (!string) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    // Spaces and the like have to be encoded.
    OPEN(string, characters);
    for (NSUInteger i = 0; i < characters.length; i++) {
        unichar c = idunn_unit(&characters, i);
        if (c <= ' ' || c >= 0x7f || strchr("\"<>\\^`{|}", c)) return nil;
    }
    if (!(self = [super init])) return nil;
    text = [string copy];
    parts = split(text);
    _baseURL = parts.scheme.location == NSNotFound ? base.absoluteURL : nil;
    return self;
}
+ (instancetype)URLWithString:(NSString *)string {
    return [self URLWithString:string relativeToURL:nil];
}
+ (instancetype)URLWithString:(NSString *)string relativeToURL:(NSURL *)base {
    return string ? [[self alloc] initWithString:string relativeToURL:base] : nil;
}
+ (instancetype)fileURLWithPath:(NSString *)path {
    struct status status;
    BOOL is_folder = [path hasSuffix:@"/"] ||
                     (stat(path.fileSystemRepresentation, &status) == 0 && is_directory(&status));
    return [self fileURLWithPath:path isDirectory:is_folder];
}
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)is_folder {
    if (!path) [NSException raise:NSInvalidArgumentException format:@"the path is nil"];
    if (!path.length) path = @".";
    if ([path hasPrefix:@"~"]) path = [path stringByExpandingTildeInPath];
    NSString *encoded = encode(path);
    if (is_folder && ![encoded hasSuffix:@"/"]) encoded = [encoded stringByAppendingString:@"/"];
    if ([path hasPrefix:@"/"]) {
        return [[self alloc] initWithString:[@"file://" stringByAppendingString:encoded] relativeToURL:nil];
    }
    // A colon before the first slash would look like a scheme.
    NSRange colon = [encoded rangeOfString:@":"];
    if (colon.location != NSNotFound) encoded = [@"./" stringByAppendingString:encoded];
    NSURL *base = [self fileURLWithPath:idunn_current_folder() isDirectory:YES];
    return [[self alloc] initWithString:encoded relativeToURL:base];
}

- (NSString *)part:(NSRange)range {
    return range.location == NSNotFound ? nil : [text substringWithRange:range];
}
- (NSString *)relativeString {
    return text;
}
- (NSString *)absoluteString {
    if (!_baseURL) return text;
    NSURL *base = _baseURL;
    NSString *path = [self part:parts.path], *rest = [self part:parts.rest];
    NSString *host = [self part:parts.host];
    if (!host) {
        host = [base part:base->parts.host];
        NSString *base_path = [base part:base->parts.path];
        if (!path.length) {
            // The base's query stays unless there is a new one. Its fragment
            // never does.
            path = base_path;
            NSString *query = [base part:base->parts.rest];
            NSRange hash = query ? [query rangeOfString:@"#"] : NSMakeRange(NSNotFound, 0);
            if (hash.location != NSNotFound) query = [query substringToIndex:hash.location];
            if (query && ![rest hasPrefix:@"?"]) rest = rest ? [query stringByAppendingString:rest] : query;
        } else if (![path hasPrefix:@"/"]) {
            NSRange slash = [base_path rangeOfString:@"/" options:NSBackwardsSearch];
            NSString *folder = slash.location == NSNotFound ? @"/" : [base_path substringToIndex:slash.location + 1];
            path = [folder stringByAppendingString:path];
        }
    }
    return [NSString stringWithFormat:@"%@:%@%@%@%@", base.scheme, host ? @"//" : @"", host ? host : @"",
                                      without_dots(path), rest ? rest : @""];
}
- (NSURL *)absoluteURL {
    return _baseURL ? [[NSURL alloc] initWithString:self.absoluteString relativeToURL:nil] : self;
}
- (NSString *)scheme {
    NSString *scheme = [self part:parts.scheme];
    return scheme ? scheme : _baseURL.scheme;
}
- (NSString *)host {
    NSURL *absolute = self.absoluteURL;
    NSString *host = [absolute part:absolute->parts.host];
    return host.length ? decode(host) : nil;
}
- (NSString *)relativePath {
    return without_last_slash(decode([self part:parts.path]));
}
- (NSString *)path {
    NSURL *absolute = self.absoluteURL;
    return without_last_slash(decode([absolute part:absolute->parts.path]));
}
- (NSString *)lastPathComponent {
    return self.path.lastPathComponent;
}
- (NSString *)pathExtension {
    return self.path.pathExtension;
}
- (BOOL)isFileURL {
    return [self.scheme caseInsensitiveCompare:@"file"] == NSOrderedSame;
}
- (const char *)fileSystemRepresentation {
    return self.path.fileSystemRepresentation;
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)component {
    if (self.isFileURL) return [NSURL fileURLWithPath:[self.path stringByAppendingPathComponent:component]];
    NSString *path = [[self part:parts.path] stringByAppendingPathComponent:encode(component)];
    NSString *start = [text substringToIndex:parts.path.location], *rest = [self part:parts.rest];
    NSString *whole = [NSString stringWithFormat:@"%@%@%@", start, path, rest ? rest : @""];
    return [[NSURL alloc] initWithString:whole relativeToURL:_baseURL];
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSURL class]]) return NO;
    NSURL *other = object;
    return [text isEqualToString:other->text] && (_baseURL == other->_baseURL || [_baseURL isEqual:other->_baseURL]);
}
- (NSUInteger)hash {
    return text.hash;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSString *)description {
    return _baseURL ? [NSString stringWithFormat:@"%@ -- %@", text, _baseURL] : text;
}

// ---- Resource values ----

long getxattr(const char *path, const char *name, void *value, size_t size, unsigned position, int options);
int setxattr(const char *path, const char *name, const void *value, size_t size, unsigned position, int options);
int removexattr(const char *path, const char *name, int options);
// A property list with one text for each tag: its name, and maybe a newline
// and the number of its color.
static const char tags_attribute[] = "com.apple.metadata:_kMDItemUserTags";
enum { NO_ATTRIBUTE = 93, NOT_SUPPORTED = 45, TOO_SMALL = 34 };

- (BOOL)readTags:(id *)result error:(NSError **)error {
    NSString *path = self.path;
    const char *name = path.fileSystemRepresentation;
    long size = getxattr(name, tags_attribute, NULL, 0, 0, 0);
    char *bytes = NULL;
    while (size > 0) { // again if it has grown meanwhile
        bytes = idunn_grow(bytes, (size_t)size);
        long got = getxattr(name, tags_attribute, bytes, (size_t)size, 0, 0);
        if (got >= 0 || errno != TOO_SMALL) {
            size = got;
            break;
        }
        size = getxattr(name, tags_attribute, NULL, 0, 0, 0);
    }
    if (size <= 0) {
        int reason = errno;
        free(bytes);
        errno = reason;
        if (!size || reason == NO_ATTRIBUTE || reason == NOT_SUPPORTED) return YES; // there are none
        return idunn_file_error(error, path, NO);
    }
    NSData *data = [NSData dataWithBytesNoCopy:bytes length:(NSUInteger)size];
    NSArray *tags = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if (![tags isKindOfClass:[NSArray class]]) return YES;
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *tag in tags) {
        if (![tag isKindOfClass:[NSString class]]) continue;
        NSRange newline = [tag rangeOfString:@"\n"];
        [names addObject:newline.location == NSNotFound ? tag : [tag substringToIndex:newline.location]];
    }
    if (names.count) *result = [names copy];
    return YES;
}

- (BOOL)writeTags:(NSArray *)names error:(NSError **)error {
    NSString *path = self.path;
    const char *name = path.fileSystemRepresentation;
    if (!names.count) {
        if (removexattr(name, tags_attribute, 0) == 0 || errno == NO_ATTRIBUTE) return YES;
        return idunn_file_error(error, path, YES);
    }
    // The Finder's own tags have these colors.
    static NSString *const colors[] = {@"Gray", @"Green", @"Purple", @"Blue", @"Yellow", @"Red", @"Orange"};
    NSMutableArray *tags = [NSMutableArray array];
    for (NSString *tag in names) {
        NSString *entry = tag;
        for (int i = 0; i < 7; i++) {
            if ([tag isEqualToString:colors[i]]) entry = [tag stringByAppendingFormat:@"\n%d", i + 1];
        }
        [tags addObject:entry];
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:tags
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data) return NO;
    if (setxattr(name, tags_attribute, data.bytes, data.length, 0, 0) == 0) return YES;
    return idunn_file_error(error, path, YES);
}

- (BOOL)getResourceValue:(out id *)value forKey:(NSString *)key error:(NSError **)error {
    id result = nil;
    NSString *path = self.path;
    struct status status;
    if (!self.isFileURL || lstat(path.fileSystemRepresentation, &status)) {
        if (!self.isFileURL) errno = 22;
        return idunn_file_error(error, path, NO);
    }
    unsigned kind = status.mode & KIND_MASK;
    if ([key isEqualToString:NSURLTagNamesKey]) {
        if (![self readTags:&result error:error]) return NO;
    } else if ([key isEqualToString:NSURLIsDirectoryKey]) {
        result = [NSNumber numberWithBool:kind == KIND_DIRECTORY];
    } else if ([key isEqualToString:NSURLIsRegularFileKey]) {
        result = [NSNumber numberWithBool:kind == KIND_FILE];
    } else if ([key isEqualToString:NSURLIsSymbolicLinkKey]) {
        result = [NSNumber numberWithBool:kind == KIND_LINK];
    } else if ([key isEqualToString:NSURLFileSizeKey]) {
        if (kind == KIND_FILE) result = [NSNumber numberWithLongLong:status.size];
    } else if ([key isEqualToString:NSURLNameKey]) {
        result = path.lastPathComponent;
    } else if ([key isEqualToString:NSURLPathKey]) {
        result = path;
    }
    if (value) *value = result; // nil for a key that is not known here
    return YES;
}
- (BOOL)setResourceValue:(id)value forKey:(NSString *)key error:(NSError **)error {
    if ([key isEqualToString:NSURLTagNamesKey]) return [self writeTags:value error:error];
    errno = NOT_SUPPORTED;
    return idunn_file_error(error, self.path, YES);
}
@end
