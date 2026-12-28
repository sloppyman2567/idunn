// NSURLComponents and its query items: the parts of an RFC 3986 URL, kept as they are in
// the text, with percent signs.
#include "Text.h"

@implementation NSURLQueryItem
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value {
    return [[self alloc] initWithName:name value:value];
}
- (instancetype)initWithName:(NSString *)name value:(NSString *)value {
    if ((self = [super init])) {
        _name = name ? [name copy] : @"";
        _value = [value copy];
    }
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSURLQueryItem class]]) return NO;
    NSURLQueryItem *other = object;
    return [_name isEqualToString:other.name] && (_value == other.value || [_value isEqualToString:other.value]);
}
- (NSUInteger)hash {
    return _name.hash ^ _value.hash;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<%@ %p> {name = %@, value = %@}", [self class], (__bridge void *)self, _name, _value];
}
@end

static NSString *encoded(NSString *text, NSCharacterSet *allowed) {
    NSString *result = [text stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    return result || !text ? result : @"";
}
// Whether the text has only these characters and percent signs with two digits.
static BOOL is_encoded(NSString *string, NSCharacterSet *allowed) {
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        if (c == '%') {
            for (int n = 0; n < 2; n++) {
                unichar digit = ++i < text.length ? idunn_unit(&text, i) : 0;
                if (!((digit >= '0' && digit <= '9') || ((digit | 32) >= 'a' && (digit | 32) <= 'f'))) return NO;
            }
        } else if (![allowed characterIsMember:c]) {
            return NO;
        }
    }
    return YES;
}
static BOOL is_scheme(NSString *string) {
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = idunn_unit(&text, i);
        BOOL is_letter = (c | 32) >= 'a' && (c | 32) <= 'z';
        if (!is_letter && (!i || !((c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'))) return NO;
    }
    return text.length > 0;
}
// The named set leaves out the semicolon, which RFC 3986 allows.
static NSCharacterSet *path_characters(void) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLPathAllowedCharacterSet] mutableCopy];
    [allowed addCharactersInString:@";"];
    return allowed;
}
static NSCharacterSet *item_characters(void) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&="];
    return allowed;
}

@implementation NSURLComponents
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolves {
    return [[self alloc] initWithURL:url resolvingAgainstBaseURL:resolves];
}
+ (instancetype)componentsWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}
+ (instancetype)componentsWithString:(NSString *)string encodingInvalidCharacters:(BOOL)encodes {
    return [[self alloc] initWithString:string encodingInvalidCharacters:encodes];
}
- (instancetype)init {
    if ((self = [super init])) _percentEncodedPath = @"";
    return self;
}
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolves {
    return [self initWithString:resolves ? url.absoluteString : url.relativeString];
}
- (instancetype)initWithString:(NSString *)string {
    return [self initWithString:string encodingInvalidCharacters:NO];
}
// Encode a part if something in it is not allowed. Then all of it counts as not encoded
// yet, percent signs too, as in URLParser.swift of swift-foundation.
static BOOL repair(NSString *__strong *part, NSCharacterSet *allowed, BOOL encodes) {
    if (is_encoded(*part, allowed)) return YES;
    if (encodes) *part = encoded(*part, allowed);
    return encodes;
}
- (instancetype)initWithString:(NSString *)string encodingInvalidCharacters:(BOOL)encodes {
    if (!string || !(self = [self init])) return nil;
    // As RFC 3986 takes them apart, in appendix B.
    NSRange mark = [string rangeOfString:@"#"];
    if (mark.location != NSNotFound) {
        _percentEncodedFragment = [string substringFromIndex:mark.location + 1];
        string = [string substringToIndex:mark.location];
    }
    mark = [string rangeOfString:@"?"];
    if (mark.location != NSNotFound) {
        _percentEncodedQuery = [string substringFromIndex:mark.location + 1];
        string = [string substringToIndex:mark.location];
    }
    mark = [string rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@":/"]];
    if (mark.location != NSNotFound && [string characterAtIndex:mark.location] == ':') {
        _scheme = [string substringToIndex:mark.location];
        if (!is_scheme(_scheme)) return nil;
        string = [string substringFromIndex:mark.location + 1];
    }
    if ([string hasPrefix:@"//"]) {
        string = [string substringFromIndex:2];
        mark = [string rangeOfString:@"/"];
        NSString *authority = mark.location == NSNotFound ? string : [string substringToIndex:mark.location];
        if (![self readAuthority:authority]) return nil;
        string = [string substringFromIndex:authority.length];
    }
    _percentEncodedPath = [string copy];
    // A host with other letters would need IDNA, which is not here.
    BOOL is_valid = [self isHost:_percentEncodedHost] &&
                    repair(&_percentEncodedUser, [NSCharacterSet URLUserAllowedCharacterSet], encodes) &&
                    repair(&_percentEncodedPassword, [NSCharacterSet URLPasswordAllowedCharacterSet], encodes) &&
                    repair(&_percentEncodedPath, path_characters(), encodes) &&
                    repair(&_percentEncodedQuery, [NSCharacterSet URLQueryAllowedCharacterSet], encodes) &&
                    repair(&_percentEncodedFragment, [NSCharacterSet URLFragmentAllowedCharacterSet], encodes);
    return is_valid ? self : nil;
}
- (BOOL)readAuthority:(NSString *)text {
    NSRange mark = [text rangeOfString:@"@" options:NSBackwardsSearch];
    if (mark.location != NSNotFound) {
        _percentEncodedUser = [text substringToIndex:mark.location];
        text = [text substringFromIndex:mark.location + 1];
        mark = [_percentEncodedUser rangeOfString:@":"];
        if (mark.location != NSNotFound) {
            _percentEncodedPassword = [_percentEncodedUser substringFromIndex:mark.location + 1];
            _percentEncodedUser = [_percentEncodedUser substringToIndex:mark.location];
        }
    }
    // An address in brackets has colons of its own.
    NSUInteger bracket = [text rangeOfString:@"]"].location;
    mark = [text rangeOfString:@":" options:NSBackwardsSearch];
    if (mark.location != NSNotFound && (bracket == NSNotFound || bracket < mark.location)) {
        NSString *port = [text substringFromIndex:mark.location + 1];
        text = [text substringToIndex:mark.location];
        long long number;
        NSScanner *scanner = [NSScanner scannerWithString:port];
        scanner.charactersToBeSkipped = nil;
        BOOL is_number = ![port hasPrefix:@"+"] && ![port hasPrefix:@"-"] && [scanner scanLongLong:&number] && scanner.isAtEnd;
        if (port.length && !is_number) return NO;
        if (port.length) _port = @(number);
    }
    _percentEncodedHost = [text copy];
    return YES;
}
- (BOOL)isHost:(NSString *)host {
    if ([host hasPrefix:@"["] && [host hasSuffix:@"]"]) {
        host = [host substringWithRange:NSMakeRange(1, host.length - 2)];
        NSMutableCharacterSet *address = [[NSCharacterSet URLUserAllowedCharacterSet] mutableCopy];
        [address addCharactersInString:@":"];
        return host.length && is_encoded(host, address);
    }
    return is_encoded(host, [NSCharacterSet URLUserAllowedCharacterSet]); // a name has the same characters
}
- (id)copyWithZone:(void *)zone {
    NSURLComponents *copy = [[self class] new];
    copy->_scheme = _scheme;
    copy->_port = _port;
    copy->_percentEncodedUser = _percentEncodedUser;
    copy->_percentEncodedPassword = _percentEncodedPassword;
    copy->_percentEncodedHost = _percentEncodedHost;
    copy->_percentEncodedPath = _percentEncodedPath;
    copy->_percentEncodedQuery = _percentEncodedQuery;
    copy->_percentEncodedFragment = _percentEncodedFragment;
    return copy;
}

// ---- The whole ----

- (NSString *)string {
    BOOL has_authority = _percentEncodedUser || _percentEncodedPassword || _percentEncodedHost || _port;
    NSString *path = _percentEncodedPath ? _percentEncodedPath : @"";
    if (has_authority ? path.length && ![path hasPrefix:@"/"] : [path hasPrefix:@"//"]) return nil;
    NSMutableString *result = [NSMutableString string];
    if (_scheme) [result appendFormat:@"%@:", _scheme];
    if (has_authority) [result appendString:@"//"];
    if (_percentEncodedUser) [result appendString:_percentEncodedUser];
    if (_percentEncodedPassword) [result appendFormat:@":%@", _percentEncodedPassword];
    if (_percentEncodedUser || _percentEncodedPassword) [result appendString:@"@"];
    if (_percentEncodedHost) [result appendString:_percentEncodedHost];
    if (_port) [result appendFormat:@":%@", _port];
    [result appendString:path];
    if (_percentEncodedQuery) [result appendFormat:@"?%@", _percentEncodedQuery];
    if (_percentEncodedFragment) [result appendFormat:@"#%@", _percentEncodedFragment];
    return [result copy];
}
- (NSURL *)URL {
    return [self URLRelativeToURL:nil];
}
- (NSURL *)URLRelativeToURL:(NSURL *)base {
    NSString *string = self.string;
    return string ? [NSURL URLWithString:string relativeToURL:base] : nil;
}
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSURLComponents class]]) return NO;
    NSURLComponents *other = object;
#define SAME(part) (part == other->part || [part isEqual:other->part])
    return SAME(_scheme) && SAME(_port) && SAME(_percentEncodedUser) && SAME(_percentEncodedPassword) && SAME(_percentEncodedHost) &&
           SAME(_percentEncodedPath) && SAME(_percentEncodedQuery) && SAME(_percentEncodedFragment);
#undef SAME
}
- (NSUInteger)hash {
    return _percentEncodedHost.hash ^ _percentEncodedPath.hash ^ _percentEncodedQuery.hash;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<%@ %p> {string = %@}", [self class], (__bridge void *)self, self.string];
}

// ---- The parts ----

- (void)setScheme:(NSString *)scheme {
    if (scheme && !is_scheme(scheme)) [NSException raise:NSInvalidArgumentException format:@"'%@' is no scheme", scheme];
    _scheme = [scheme copy];
}
- (void)setPort:(NSNumber *)port {
    if (port.longLongValue < 0) [NSException raise:NSInvalidArgumentException format:@"the port %@ is negative", port];
    _port = [port copy];
}
// Each part as it is meant, and as it is in the URL, which has to be right already.
#define PART(name, Name, allowed)                                                                                \
    -(NSString *)name {                                                                                                \
        return _percentEncoded##Name.stringByRemovingPercentEncoding;                                                  \
    }                                                                                                                  \
    -(void)set##Name : (NSString *)text {                                                                              \
        _percentEncoded##Name = encoded(text, allowed);                                                   \
    }                                                                                                                  \
    -(void)setPercentEncoded##Name : (NSString *)text {                                                                \
        if (!is_encoded(text, allowed)) [NSException raise:NSInvalidArgumentException format:@"'%@' is not encoded", text];           \
        _percentEncoded##Name = [text copy];                                                                           \
    }
PART(user, User, [NSCharacterSet URLUserAllowedCharacterSet])
PART(password, Password, [NSCharacterSet URLPasswordAllowedCharacterSet])
PART(path, Path, path_characters())
PART(query, Query, [NSCharacterSet URLQueryAllowedCharacterSet])
PART(fragment, Fragment, [NSCharacterSet URLFragmentAllowedCharacterSet])
#undef PART
- (NSString *)host {
    return _percentEncodedHost.stringByRemovingPercentEncoding;
}
- (void)setHost:(NSString *)host {
    BOOL is_address = [host hasPrefix:@"["] && [host hasSuffix:@"]"];
    _percentEncodedHost = is_address ? [host copy] : encoded(host, [NSCharacterSet URLUserAllowedCharacterSet]);
}
- (void)setPercentEncodedHost:(NSString *)host {
    if (host && ![self isHost:host]) [NSException raise:NSInvalidArgumentException format:@"'%@' is not encoded", host];
    _percentEncodedHost = [host copy];
}
- (NSString *)encodedHost {
    return _percentEncodedHost;
}
- (void)setEncodedHost:(NSString *)host {
    self.percentEncodedHost = host;
}

- (NSArray *)percentEncodedQueryItems {
    if (!_percentEncodedQuery) return nil;
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *item in _percentEncodedQuery.length ? [_percentEncodedQuery componentsSeparatedByString:@"&"] : @[]) {
        NSRange mark = [item rangeOfString:@"="];
        BOOL has_value = mark.location != NSNotFound;
        [items addObject:[NSURLQueryItem queryItemWithName:has_value ? [item substringToIndex:mark.location] : item
                                                     value:has_value ? [item substringFromIndex:mark.location + 1] : nil]];
    }
    return items;
}
- (void)setPercentEncodedQueryItems:(NSArray *)items {
    NSMutableArray *texts = [NSMutableArray array];
    for (NSURLQueryItem *item in items) {
        if (!is_encoded(item.name, item_characters()) || !is_encoded(item.value, [NSCharacterSet URLQueryAllowedCharacterSet])) {
            [NSException raise:NSInvalidArgumentException format:@"%@ is not encoded", item];
        }
        [texts addObject:item.value ? [NSString stringWithFormat:@"%@=%@", item.name, item.value] : item.name];
    }
    _percentEncodedQuery = items ? [texts componentsJoinedByString:@"&"] : nil;
}
- (NSArray *)queryItems {
    NSArray *items = self.percentEncodedQueryItems;
    NSMutableArray *result = items ? [NSMutableArray array] : nil;
    for (NSURLQueryItem *item in items) {
        [result addObject:[NSURLQueryItem queryItemWithName:item.name.stringByRemovingPercentEncoding value:item.value.stringByRemovingPercentEncoding]];
    }
    return result;
}
- (void)setQueryItems:(NSArray *)items {
    NSCharacterSet *allowed = item_characters();
    NSMutableArray *result = items ? [NSMutableArray array] : nil;
    for (NSURLQueryItem *item in items) {
        [result addObject:[NSURLQueryItem queryItemWithName:encoded(item.name, allowed) value:encoded(item.value, allowed)]];
    }
    self.percentEncodedQueryItems = result;
}
@end
