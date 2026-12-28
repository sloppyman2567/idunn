// NSURL. Relative ones keep their text and their base, and are put together
// as RFC 3986 says.
#include "File.h"
#include "Text.h"

#define KEY(name) NSString *const NSURL##name##Key = @"NSURL" #name "Key";
KEY(Name)
KEY(LocalizedName)
KEY(IsRegularFile)
KEY(IsDirectory)
KEY(IsSymbolicLink)
KEY(IsHidden)
KEY(CreationDate)
KEY(ContentAccessDate)
KEY(ContentModificationDate)
KEY(AttributeModificationDate)
KEY(LinkCount)
KEY(ParentDirectoryURL)
KEY(PreferredIOBlockSize)
KEY(IsReadable)
KEY(IsWritable)
KEY(IsExecutable)
KEY(IsExcludedFromBackup)
KEY(TagNames)
KEY(FileResourceType)
KEY(FileSize)
KEY(FileAllocatedSize)
KEY(TotalFileSize)
KEY(TotalFileAllocatedSize)
KEY(VolumeTotalCapacity)
KEY(VolumeAvailableCapacity)
KEY(VolumeAvailableCapacityForImportantUsage)
KEY(VolumeAvailableCapacityForOpportunisticUsage)
#undef KEY
NSString *const NSURLPathKey = @"_NSURLPathKey";
#define TYPE(name) NSString *const NSURLFileResourceType##name = @"NSURLFileResourceType" #name;
TYPE(NamedPipe)
TYPE(CharacterSpecial)
TYPE(Directory)
TYPE(BlockSpecial)
TYPE(Regular)
TYPE(SymbolicLink)
TYPE(Socket)
TYPE(Unknown)
#undef TYPE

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
char *realpath(const char *path, char *resolved);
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
- (instancetype)initWithString:(NSString *)string {
    return [self initWithString:string relativeToURL:nil];
}
- (instancetype)initFileURLWithPath:(NSString *)path {
    return [NSURL fileURLWithPath:path];
}
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)is_folder {
    return [NSURL fileURLWithPath:path isDirectory:is_folder];
}
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)is_folder relativeToURL:(NSURL *)base {
    if (!base || [path hasPrefix:@"/"] || [path hasPrefix:@"~"]) return [NSURL fileURLWithPath:path isDirectory:is_folder];
    NSString *encoded = encode(path);
    if (is_folder && ![encoded hasSuffix:@"/"]) encoded = [encoded stringByAppendingString:@"/"];
    if ([encoded rangeOfString:@":"].location != NSNotFound) encoded = [@"./" stringByAppendingString:encoded];
    return [self initWithString:encoded relativeToURL:base];
}
- (instancetype)initFileURLWithPath:(NSString *)path relativeToURL:(NSURL *)base {
    struct status status;
    NSString *whole = base && ![path hasPrefix:@"/"] ? [base.path stringByAppendingPathComponent:path] : path;
    BOOL is_folder = [path hasSuffix:@"/"] ||
                     (stat(whole.fileSystemRepresentation, &status) == 0 && is_directory(&status));
    return [self initFileURLWithPath:path isDirectory:is_folder relativeToURL:base];
}
- (instancetype)initFileURLWithFileSystemRepresentation:(const char *)path
                                            isDirectory:(BOOL)is_folder
                                          relativeToURL:(NSURL *)base {
    return [self initFileURLWithPath:[NSString stringWithUTF8String:path] isDirectory:is_folder relativeToURL:base];
}
- (instancetype)initWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base {
    NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return string ? [self initWithString:string relativeToURL:base] : nil;
}
- (instancetype)initAbsoluteURLWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base {
    return [[NSURL alloc] initWithDataRepresentation:data relativeToURL:base].absoluteURL;
}
+ (instancetype)URLWithString:(NSString *)string {
    return [self URLWithString:string relativeToURL:nil];
}
+ (instancetype)URLWithString:(NSString *)string relativeToURL:(NSURL *)base {
    return string ? [[self alloc] initWithString:string relativeToURL:base] : nil;
}
+ (instancetype)URLWithString:(NSString *)string encodingInvalidCharacters:(BOOL)encodes {
    return [self URLWithString:[NSURLComponents componentsWithString:string encodingInvalidCharacters:encodes].string];
}
+ (instancetype)fileURLWithPath:(NSString *)path relativeToURL:(NSURL *)base {
    return [[self alloc] initFileURLWithPath:path relativeToURL:base];
}
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)is_folder relativeToURL:(NSURL *)base {
    return [[self alloc] initFileURLWithPath:path isDirectory:is_folder relativeToURL:base];
}
+ (instancetype)fileURLWithPathComponents:(NSArray *)components {
    return components ? [self fileURLWithPath:[NSString pathWithComponents:components]] : nil;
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
// The parts of `user:password@host:port`. An address in brackets has colons of its own.
struct authority {
    NSString *user, *password, *host, *port;
};
- (struct authority)authority {
    NSURL *absolute = self.absoluteURL;
    NSString *all = [absolute part:absolute->parts.host];
    struct authority result = {nil, nil, all, nil};
    NSRange at = [all rangeOfString:@"@" options:NSBackwardsSearch];
    if (all && at.location != NSNotFound) {
        result.user = [all substringToIndex:at.location];
        result.host = [all substringFromIndex:at.location + 1];
        NSRange colon = [result.user rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            result.password = [result.user substringFromIndex:colon.location + 1];
            result.user = [result.user substringToIndex:colon.location];
        }
    }
    NSRange colon = [result.host rangeOfString:@":" options:NSBackwardsSearch];
    NSRange bracket = [result.host rangeOfString:@"]" options:NSBackwardsSearch];
    BOOL has_port = result.host && colon.location != NSNotFound;
    if (has_port && (bracket.location == NSNotFound || colon.location > bracket.location)) {
        result.port = [result.host substringFromIndex:colon.location + 1];
        result.host = [result.host substringToIndex:colon.location];
    }
    if ([result.host hasPrefix:@"["] && [result.host hasSuffix:@"]"]) {
        result.host = [result.host substringWithRange:NSMakeRange(1, result.host.length - 2)];
    }
    return result;
}
- (NSString *)host {
    NSString *host = [self authority].host;
    return host.length ? decode(host) : nil;
}
- (NSString *)user {
    NSString *user = [self authority].user;
    return user ? decode(user) : nil;
}
- (NSString *)password {
    return [self authority].password;
}
- (NSNumber *)port {
    NSString *port = [self authority].port;
    return port.length ? @(port.integerValue) : nil;
}
// What comes after `mark` in the rest: the query, or the fragment.
- (NSString *)query {
    NSURL *absolute = self.absoluteURL;
    NSString *rest = [absolute part:absolute->parts.rest];
    if (![rest hasPrefix:@"?"]) return nil;
    NSRange hash = [rest rangeOfString:@"#"];
    NSUInteger end = hash.location == NSNotFound ? rest.length : hash.location;
    return [rest substringWithRange:NSMakeRange(1, end - 1)];
}
- (NSString *)fragment {
    NSURL *absolute = self.absoluteURL;
    NSString *rest = [absolute part:absolute->parts.rest];
    NSRange hash = rest ? [rest rangeOfString:@"#"] : NSMakeRange(NSNotFound, 0);
    return hash.location == NSNotFound ? nil : [rest substringFromIndex:hash.location + 1];
}
- (NSString *)parameterString {
    return nil; // newer versions of macOS count it to the path
}
- (NSString *)resourceSpecifier {
    NSRange scheme = parts.scheme;
    return scheme.location == NSNotFound ? text : [text substringFromIndex:scheme.length + 1];
}
- (NSArray *)pathComponents {
    NSURL *absolute = self.absoluteURL;
    return decode([absolute part:absolute->parts.path]).pathComponents;
}
- (NSData *)dataRepresentation {
    return [text dataUsingEncoding:NSUTF8StringEncoding];
}
- (BOOL)hasDirectoryPath {
    NSString *path = [self part:parts.path];
    return [path hasSuffix:@"/"] || [path.lastPathComponent isEqualToString:@"."] ||
           [path.lastPathComponent isEqualToString:@".."];
}
- (NSURL *)filePathURL {
    return self.isFileURL ? self : nil;
}
- (BOOL)isFileReferenceURL {
    return NO;
}
- (NSURL *)standardizedURL {
    return [self withPath:without_dots([self part:parts.path])];
}
- (NSURL *)URLByStandardizingPath {
    return self.isFileURL ? self.standardizedURL : self;
}
- (NSURL *)URLByResolvingSymlinksInPath {
    char *resolved = self.isFileURL ? realpath(self.fileSystemRepresentation, NULL) : NULL;
    if (!resolved) return self.URLByStandardizingPath;
    NSString *path = [NSString stringWithUTF8String:resolved];
    free(resolved);
    return [NSURL fileURLWithPath:path isDirectory:self.hasDirectoryPath];
}
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error {
    struct status status;
    if (!self.isFileURL) errno = 22;
    else if (stat(self.fileSystemRepresentation, &status) == 0) return YES;
    return idunn_file_error(error, self.path, NO);
}
- (BOOL)startAccessingSecurityScopedResource {
    return NO; // it is not from a sandbox
}
- (void)stopAccessingSecurityScopedResource {
}

// The same URL with another path, which is encoded already.
- (NSURL *)withPath:(NSString *)path {
    NSString *rest = [self part:parts.rest], *start = [text substringToIndex:parts.path.location];
    NSString *whole = [NSString stringWithFormat:@"%@%@%@", start, path, rest ? rest : @""];
    return [[NSURL alloc] initWithString:whole relativeToURL:_baseURL];
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)is_folder {
    NSString *path = [[self part:parts.path] stringByAppendingPathComponent:encode(component)];
    return [self withPath:is_folder && ![path hasSuffix:@"/"] ? [path stringByAppendingString:@"/"] : path];
}
- (NSURL *)URLByAppendingPathExtension:(NSString *)extension {
    NSString *path = [self part:parts.path], *end = [path hasSuffix:@"/"] ? @"/" : @"";
    if (!extension.length || !without_last_slash(path).lastPathComponent.length) return self;
    path = [NSString stringWithFormat:@"%@.%@%@", without_last_slash(path), encode(extension), end];
    return [self withPath:path];
}
- (NSURL *)URLByDeletingPathExtension {
    NSString *path = [self part:parts.path], *end = [path hasSuffix:@"/"] ? @"/" : @"";
    NSString *kept = without_last_slash(path);
    if (!kept.pathExtension.length) return self;
    return [self withPath:[kept.stringByDeletingPathExtension stringByAppendingString:end]];
}
- (NSURL *)URLByDeletingLastPathComponent {
    NSString *path = without_last_slash([self part:parts.path]);
    if (!path.length || [path isEqualToString:@"/"] || [path.lastPathComponent isEqualToString:@".."]) {
        return [self withPath:[path stringByAppendingString:[path hasSuffix:@"/"] || !path.length ? @"../" : @"/../"]];
    }
    path = path.stringByDeletingLastPathComponent;
    if (!path.length) path = @".";
    return [self withPath:[path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"]];
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)component {
    if (self.isFileURL) return [NSURL fileURLWithPath:[self.path stringByAppendingPathComponent:component]];
    return [self URLByAppendingPathComponent:component isDirectory:NO];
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
int removexattr(const char *path, const char *name, int options);
int access(const char *path, int mode);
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

// Where macOS keeps this is not documented. Nothing here makes backups.
static const char backup_attribute[] = "org.idunn.excluded-from-backup";

static id resource_value(NSString *path, NSString *key, const struct status *status) {
#define IS(name) [key isEqualToString:NSURL##name##Key]
#define TRUTH(value) [NSNumber numberWithBool:(value)]
    unsigned kind = status->mode & KIND_MASK;
    const char *name = path.fileSystemRepresentation;
    if (IS(IsDirectory)) return TRUTH(kind == KIND_DIRECTORY);
    if (IS(IsRegularFile)) return TRUTH(kind == KIND_FILE);
    if (IS(IsSymbolicLink)) return TRUTH(kind == KIND_LINK);
    if (IS(IsHidden)) return TRUTH([path.lastPathComponent hasPrefix:@"."]);
    if (IS(IsReadable)) return TRUTH(access(name, 4) == 0);
    if (IS(IsWritable)) return TRUTH(access(name, 2) == 0);
    if (IS(IsExecutable)) return TRUTH(access(name, 1) == 0);
    if (IS(IsExcludedFromBackup)) return TRUTH(getxattr(name, backup_attribute, NULL, 0, 0, 0) >= 0);
    if (IS(Name) || IS(LocalizedName)) return path.lastPathComponent;
    if (IS(Path)) return path;
    if (IS(ParentDirectoryURL)) return [path isEqualToString:@"/"] ? nil : [NSURL fileURLWithPath:path.stringByDeletingLastPathComponent isDirectory:YES];
    if (IS(CreationDate)) return idunn_file_date(status, CREATED);
    if (IS(ContentAccessDate)) return idunn_file_date(status, ACCESSED);
    if (IS(ContentModificationDate)) return idunn_file_date(status, MODIFIED);
    if (IS(AttributeModificationDate)) return idunn_file_date(status, CHANGED);
    if (IS(LinkCount)) return @(status->links);
    if (IS(PreferredIOBlockSize)) return @(status->block_size);
    if (IS(FileResourceType)) {
        switch (kind) {
        case KIND_FILE: return NSURLFileResourceTypeRegular;
        case KIND_DIRECTORY: return NSURLFileResourceTypeDirectory;
        case KIND_LINK: return NSURLFileResourceTypeSymbolicLink;
        case KIND_PIPE: return NSURLFileResourceTypeNamedPipe;
        case KIND_SOCKET: return NSURLFileResourceTypeSocket;
        case KIND_CHARACTERS: return NSURLFileResourceTypeCharacterSpecial;
        case KIND_BLOCKS: return NSURLFileResourceTypeBlockSpecial;
        }
        return NSURLFileResourceTypeUnknown;
    }
    if (kind == KIND_FILE && (IS(FileSize) || IS(TotalFileSize))) return @(status->size);
    if (kind == KIND_FILE && (IS(FileAllocatedSize) || IS(TotalFileAllocatedSize))) return @(status->blocks * 512);
    BOOL is_size = IS(VolumeTotalCapacity);
    if (is_size || IS(VolumeAvailableCapacity) || IS(VolumeAvailableCapacityForImportantUsage) || IS(VolumeAvailableCapacityForOpportunisticUsage)) {
        struct volume volume;
        return statfs(name, &volume) ? nil : @((is_size ? volume.blocks : volume.available) * volume.block_size);
    }
    return nil; // not known here
#undef IS
#undef TRUTH
}
- (BOOL)getResourceValue:(out id *)value forKey:(NSString *)key error:(NSError **)error {
    id result = nil;
    NSString *path = self.path;
    struct status status;
    if (!self.isFileURL || lstat(path.fileSystemRepresentation, &status)) {
        if (!self.isFileURL) errno = 22;
        return idunn_file_error(error, path, NO);
    }
    if ([key isEqualToString:NSURLTagNamesKey]) {
        if (![self readTags:&result error:error]) return NO;
    } else {
        result = resource_value(path, key, &status);
    }
    if (value) *value = result;
    return YES;
}
- (NSDictionary *)resourceValuesForKeys:(NSArray *)keys error:(NSError **)error {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = nil;
        if (![self getResourceValue:&value forKey:key error:error]) return nil;
        if (value) result[key] = value;
    }
    return result;
}
// Properties that cannot be set are no error, as Apple's page says.
- (BOOL)setResourceValue:(id)value forKey:(NSString *)key error:(NSError **)error {
    if ([key isEqualToString:NSURLTagNamesKey]) return [self writeTags:value error:error];
    if ([key isEqualToString:NSURLContentModificationDateKey] && value) {
        return [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate : value} ofItemAtPath:self.path error:error];
    }
    if ([key isEqualToString:NSURLIsExcludedFromBackupKey]) {
        const char *name = self.path.fileSystemRepresentation;
        int result = [value boolValue] ? setxattr(name, backup_attribute, "1", 1, 0, 0) : removexattr(name, backup_attribute, 0);
        return result == 0 || errno == NO_ATTRIBUTE || idunn_file_error(error, self.path, YES);
    }
    return YES;
}
- (BOOL)setResourceValues:(NSDictionary *)values error:(NSError **)error {
    for (NSString *key in values) {
        if (![self setResourceValue:values[key] forKey:key error:error]) return NO;
    }
    return YES;
}
// Values are read anew each time.
- (void)removeCachedResourceValueForKey:(NSString *)key {
}
- (void)removeAllCachedResourceValues {
}
@end

// URL requests describe a resource. Sending one is NSURLSession's job.
@implementation NSURLRequest {
    @protected
    NSURL *_URL, *_mainDocumentURL;
    NSUInteger _cachePolicy, _networkServiceType;
    NSTimeInterval _timeoutInterval;
    BOOL _allowsCellularAccess, _allowsExpensiveNetworkAccess, _allowsConstrainedNetworkAccess;
    BOOL _HTTPShouldHandleCookies, _HTTPShouldUsePipelining, _assumesHTTP3Capable;
    NSString *_HTTPMethod;
    NSDictionary *_allHTTPHeaderFields;
    NSData *_HTTPBody;
    id _HTTPBodyStream;
}
+ (instancetype)requestWithURL:(NSURL *)url {
    return [[self alloc] initWithURL:url];
}
+ (instancetype)requestWithURL:(NSURL *)url cachePolicy:(NSUInteger)policy timeoutInterval:(NSTimeInterval)timeout {
    return [[self alloc] initWithURL:url cachePolicy:policy timeoutInterval:timeout];
}
- (instancetype)initWithURL:(NSURL *)url {
    return [self initWithURL:url cachePolicy:0 timeoutInterval:60];
}
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSUInteger)policy timeoutInterval:(NSTimeInterval)timeout {
    if (!(self = [super init])) return nil;
    _URL = url.absoluteURL;
    _cachePolicy = policy;
    _timeoutInterval = timeout;
    _HTTPMethod = @"GET";
    _allowsCellularAccess = _allowsExpensiveNetworkAccess = _allowsConstrainedNetworkAccess = YES;
    _HTTPShouldHandleCookies = YES;
    return self;
}
- (id)idunnCopyRequest:(Class)class {
    NSURLRequest *copy = [[class alloc] initWithURL:_URL cachePolicy:_cachePolicy timeoutInterval:_timeoutInterval];
    copy->_mainDocumentURL = _mainDocumentURL;
    copy->_networkServiceType = _networkServiceType;
    copy->_allowsCellularAccess = _allowsCellularAccess;
    copy->_allowsExpensiveNetworkAccess = _allowsExpensiveNetworkAccess;
    copy->_allowsConstrainedNetworkAccess = _allowsConstrainedNetworkAccess;
    copy->_HTTPShouldHandleCookies = _HTTPShouldHandleCookies;
    copy->_HTTPShouldUsePipelining = _HTTPShouldUsePipelining;
    copy->_assumesHTTP3Capable = _assumesHTTP3Capable;
    copy->_HTTPMethod = _HTTPMethod;
    copy->_allHTTPHeaderFields = _allHTTPHeaderFields;
    copy->_HTTPBody = _HTTPBody;
    copy->_HTTPBodyStream = _HTTPBodyStream;
    return copy;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (id)mutableCopyWithZone:(void *)zone {
    return [self idunnCopyRequest:[NSMutableURLRequest class]];
}
- (NSString *)idunnHeaderKey:(NSString *)field {
    for (NSString *key in _allHTTPHeaderFields) {
        if ([key caseInsensitiveCompare:field] == NSOrderedSame) return key;
    }
    return nil;
}
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    NSString *key = [self idunnHeaderKey:field];
    return key ? _allHTTPHeaderFields[key] : nil;
}
- (NSUInteger)hash {
    return _URL.hash ^ _HTTPMethod.hash ^ _cachePolicy;
}
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSURLRequest class]]) return NO;
    NSURLRequest *other = object;
    return (_URL == other.URL || [_URL isEqual:other.URL]) &&
           (_mainDocumentURL == other.mainDocumentURL || [_mainDocumentURL isEqual:other.mainDocumentURL]) &&
           [_HTTPMethod isEqual:other.HTTPMethod] && _cachePolicy == other.cachePolicy &&
           _HTTPBodyStream == other.HTTPBodyStream && _allowsCellularAccess == other.allowsCellularAccess &&
           _HTTPShouldHandleCookies == other.HTTPShouldHandleCookies;
}
@end

@implementation NSMutableURLRequest
@dynamic URL, mainDocumentURL, cachePolicy, timeoutInterval, networkServiceType, allowsCellularAccess,
    allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess, assumesHTTP3Capable,
    HTTPShouldHandleCookies, HTTPShouldUsePipelining, HTTPMethod, allHTTPHeaderFields, HTTPBody, HTTPBodyStream;
- (id)copyWithZone:(void *)zone {
    // Swift's _MutableHandle expects a distinct mutable copy.
    return [self mutableCopyWithZone:zone];
}
- (void)setURL:(NSURL *)url { _URL = [url copy]; }
- (void)setMainDocumentURL:(NSURL *)url { _mainDocumentURL = [url copy]; }
- (void)setCachePolicy:(NSUInteger)policy { _cachePolicy = policy; }
- (void)setTimeoutInterval:(NSTimeInterval)timeout { _timeoutInterval = timeout; }
- (void)setNetworkServiceType:(NSUInteger)type { _networkServiceType = type; }
- (void)setAllowsCellularAccess:(BOOL)value { _allowsCellularAccess = value; }
- (void)setAllowsExpensiveNetworkAccess:(BOOL)value { _allowsExpensiveNetworkAccess = value; }
- (void)setAllowsConstrainedNetworkAccess:(BOOL)value { _allowsConstrainedNetworkAccess = value; }
- (void)setAssumesHTTP3Capable:(BOOL)value { _assumesHTTP3Capable = value; }
- (void)setHTTPShouldHandleCookies:(BOOL)value { _HTTPShouldHandleCookies = value; }
- (void)setHTTPShouldUsePipelining:(BOOL)value { _HTTPShouldUsePipelining = value; }
- (void)setHTTPMethod:(NSString *)method { _HTTPMethod = method ? [method copy] : @"GET"; }
- (void)setHTTPBody:(NSData *)body {
    _HTTPBody = [body copy];
    _HTTPBodyStream = nil;
}
- (void)setHTTPBodyStream:(id)stream {
    _HTTPBodyStream = stream;
    _HTTPBody = nil;
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)fields {
    _allHTTPHeaderFields = [fields copy];
}
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if (!field.length || [field containsString:@"\r"] || [field containsString:@"\n"] ||
        [value containsString:@"\r"] || [value containsString:@"\n"]) return;
    NSString *key = [self idunnHeaderKey:field];
    NSMutableDictionary *fields = [_allHTTPHeaderFields mutableCopy] ?: [NSMutableDictionary dictionary];
    if (value) fields[key ?: field] = [value copy];
    else if (key) [fields removeObjectForKey:key];
    _allHTTPHeaderFields = [fields copy];
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    NSString *old = [self valueForHTTPHeaderField:field];
    [self setValue:old ? [NSString stringWithFormat:@"%@,%@", old, value] : value forHTTPHeaderField:field];
}
@end
