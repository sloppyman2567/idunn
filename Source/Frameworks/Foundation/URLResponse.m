// What a server answers, and what belongs to it: the cache, passwords and who asks for them.
// The texts and rules follow Apple's documentation and swift-corelibs-foundation's
// URLResponse.swift.
#include "Foundation.h"

// The names of headers as Apple's documentation wants them: they keep their form, and the case
// does not matter for finding one.
@interface IdunnHeaderFields : NSDictionary {
    NSDictionary *fields, *names; // the names by their lowercase form
}
@end
// The usual form of the headers that Apple's documentation calls "certain". Servers send them in
// lowercase over HTTP/2.
static NSString *standard_name(NSString *name) {
    static const char *const NAMES[] = {
        "Accept-Ranges", "Age", "Allow", "Alt-Svc", "Cache-Control", "Connection", "Content-Disposition",
        "Content-Encoding", "Content-Language", "Content-Length", "Content-Location", "Content-Range",
        "Content-Security-Policy", "Content-Type", "Date", "ETag", "Expires", "Keep-Alive", "Last-Modified", "Link",
        "Location", "Pragma", "Proxy-Authenticate", "Retry-After", "Server", "Set-Cookie",
        "Strict-Transport-Security", "Trailer", "Transfer-Encoding", "Upgrade", "Vary", "Via", "Warning",
        "WWW-Authenticate",
    };
    for (size_t i = 0; i < sizeof NAMES / sizeof *NAMES; i++) {
        if ([name caseInsensitiveCompare:@(NAMES[i])] == NSOrderedSame) return @(NAMES[i]);
    }
    return name;
}
@implementation IdunnHeaderFields
+ (instancetype)fieldsWithDictionary:(NSDictionary *)from {
    IdunnHeaderFields *new = [self new];
    NSMutableDictionary *fields = [NSMutableDictionary dictionary], *names = [NSMutableDictionary dictionary];
    for (NSString *key in from) {
        NSString *name = standard_name(key), *lower = name.lowercaseString, *value = [from[key] description];
        NSString *old = names[lower];
        if (old) {
            fields[old] = [NSString stringWithFormat:@"%@, %@", fields[old], value];
        } else {
            names[lower] = name;
            fields[name] = value;
        }
    }
    new->fields = fields;
    new->names = names;
    return new;
}
- (NSUInteger)count {
    return fields.count;
}
- (id)objectForKey:(id)key {
    if (![key isKindOfClass:[NSString class]]) return nil;
    NSString *name = names[[key lowercaseString]];
    return name ? fields[name] : nil;
}
- (NSEnumerator *)keyEnumerator {
    return [fields keyEnumerator];
}
@end

@implementation NSURLResponse {
    @protected
    NSString *disposition;
}
- (instancetype)initWithURL:(NSURL *)url
                   MIMEType:(NSString *)type
      expectedContentLength:(NSInteger)length
           textEncodingName:(NSString *)encoding {
    if (!(self = [super init])) return nil;
    _URL = [url copy];
    _MIMEType = [type copy];
    _expectedContentLength = length;
    _textEncodingName = [encoding copy];
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
// The name that the server says, or else the last part of the path, the host or "unknown".
- (NSString *)suggestedFilename {
    NSString *name = nil;
    for (NSString *part in [disposition componentsSeparatedByString:@";"]) {
        NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![trimmed.lowercaseString hasPrefix:@"filename="]) continue;
        name = [trimmed substringFromIndex:9];
        name = [name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\""]];
    }
    if (!name.length) name = _URL.lastPathComponent;
    if (!name.length || [name isEqualToString:@"/"]) name = _URL.host;
    // It must not lead to another folder.
    name = [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    BOOL is_name = name.length && ![name isEqualToString:@"."] && ![name isEqualToString:@".."];
    return is_name ? name : @"unknown";
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p> { URL: %@ }", self.class, self, _URL];
}
@end

@implementation NSHTTPURLResponse
- (instancetype)initWithURL:(NSURL *)url
                 statusCode:(NSInteger)status
                HTTPVersion:(NSString *)version
               headerFields:(NSDictionary *)fields {
    IdunnHeaderFields *headers = [IdunnHeaderFields fieldsWithDictionary:fields];
    // "text/html; charset=UTF-8"
    NSArray *parts = [headers[@"Content-Type"] componentsSeparatedByString:@";"];
    NSCharacterSet *space = [NSCharacterSet whitespaceCharacterSet];
    NSString *type = [parts.firstObject stringByTrimmingCharactersInSet:space].lowercaseString, *encoding = nil;
    for (NSUInteger i = 1; i < parts.count; i++) {
        NSString *part = [parts[i] stringByTrimmingCharactersInSet:space].lowercaseString;
        if (![part hasPrefix:@"charset="]) continue;
        encoding = [[part substringFromIndex:8]
            stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\" "]];
    }
    // The length of compressed data says nothing about what the program gets.
    NSString *size = headers[@"Content-Encoding"] ? nil : headers[@"Content-Length"];
    long long length = size && size.longLongValue >= 0 ? size.longLongValue : NSURLResponseUnknownLength;
    self = [super initWithURL:url MIMEType:type.length ? type : nil expectedContentLength:length textEncodingName:encoding];
    if (!self) return nil;
    _statusCode = status;
    _allHeaderFields = headers;
    disposition = headers[@"Content-Disposition"];
    return self;
}
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    return _allHeaderFields[field];
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p> { URL: %@ } { Status Code: %ld, Headers %@ }", self.class, self,
                                      self.URL, (long)_statusCode, _allHeaderFields];
}
+ (NSString *)localizedStringForStatusCode:(NSInteger)status {
    static const struct {
        short status;
        const char *text;
    } TEXTS[] = {
        {100, "Continue"}, {101, "Switching Protocols"}, {102, "Processing"}, {200, "OK"}, {201, "Created"},
        {202, "Accepted"}, {203, "Non-Authoritative Information"}, {204, "No Content"}, {205, "Reset Content"},
        {206, "Partial Content"}, {207, "Multi-Status"}, {208, "Already Reported"}, {226, "IM Used"},
        {300, "Multiple Choices"}, {301, "Moved Permanently"}, {302, "Found"}, {303, "See Other"},
        {304, "Not Modified"}, {305, "Use Proxy"}, {307, "Temporary Redirect"}, {308, "Permanent Redirect"},
        {400, "Bad Request"}, {401, "Unauthorized"}, {402, "Payment Required"}, {403, "Forbidden"},
        {404, "Not Found"}, {405, "Method Not Allowed"}, {406, "Not Acceptable"},
        {407, "Proxy Authentication Required"}, {408, "Request Timeout"}, {409, "Conflict"}, {410, "Gone"},
        {411, "Length Required"}, {412, "Precondition Failed"}, {413, "Payload Too Large"}, {414, "URI Too Long"},
        {415, "Unsupported Media Type"}, {416, "Range Not Satisfiable"}, {417, "Expectation Failed"},
        {421, "Misdirected Request"}, {422, "Unprocessable Entity"}, {423, "Locked"}, {424, "Failed Dependency"},
        {426, "Upgrade Required"}, {428, "Precondition Required"}, {429, "Too Many Requests"},
        {431, "Request Header Fields Too Large"}, {451, "Unavailable For Legal Reasons"},
        {500, "Internal Server Error"}, {501, "Not Implemented"}, {502, "Bad Gateway"}, {503, "Service Unavailable"},
        {504, "Gateway Timeout"}, {505, "HTTP Version Not Supported"}, {506, "Variant Also Negotiates"},
        {507, "Insufficient Storage"}, {508, "Loop Detected"}, {510, "Not Extended"},
        {511, "Network Authentication Required"},
    };
    static const char *const GROUPS[] = {"Informational", "Success", "Redirection", "Client Error", "Server Error"};
    for (size_t i = 0; i < sizeof TEXTS / sizeof *TEXTS; i++) {
        if (TEXTS[i].status == status) return @(TEXTS[i].text);
    }
    return @(status >= 100 && status < 600 ? GROUPS[status / 100 - 1] : "Server Error");
}
@end

// ---- The cache ----

@implementation NSCachedURLResponse
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data {
    return [self initWithResponse:response data:data userInfo:nil storagePolicy:0];
}
- (instancetype)initWithResponse:(NSURLResponse *)response
                            data:(NSData *)data
                        userInfo:(NSDictionary *)info
                   storagePolicy:(NSUInteger)policy {
    if (!(self = [super init])) return nil;
    _response = [response copy];
    _data = [data copy];
    _userInfo = [info copy];
    _storagePolicy = policy;
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSURLCache {
    NSMutableDictionary *answers; // by method and URL
    NSMutableArray *order; // of the keys, the oldest first
    NSUInteger used;
}
static NSURLCache *shared_cache;
+ (NSURLCache *)sharedURLCache {
    @synchronized([NSURLCache class]) {
        // Apple's default sizes, from the documentation of sharedURLCache.
        if (!shared_cache) shared_cache = [[self alloc] initWithMemoryCapacity:4 << 20 diskCapacity:20 << 20 diskPath:nil];
        return shared_cache;
    }
}
+ (void)setSharedURLCache:(NSURLCache *)cache {
    @synchronized([NSURLCache class]) {
        shared_cache = cache;
    }
}
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk diskPath:(NSString *)path {
    if (!(self = [super init])) return nil;
    _memoryCapacity = memory;
    _diskCapacity = disk;
    answers = [NSMutableDictionary dictionary];
    order = [NSMutableArray array];
    return self;
}
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk directoryURL:(NSURL *)url {
    return [self initWithMemoryCapacity:memory diskCapacity:disk diskPath:url.path];
}
- (instancetype)init {
    return [self initWithMemoryCapacity:0 diskCapacity:0 diskPath:nil];
}
static NSString *cache_key(NSURLRequest *request) {
    return [NSString stringWithFormat:@"%@ %@", request.HTTPMethod, request.URL.absoluteString];
}
- (void)removeKey:(NSString *)key {
    NSCachedURLResponse *old = answers[key];
    if (!old) return;
    used -= old.data.length;
    [answers removeObjectForKey:key];
    [order removeObject:key];
}
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request {
    @synchronized(self) {
        return answers[cache_key(request)];
    }
}
- (void)storeCachedResponse:(NSCachedURLResponse *)response forRequest:(NSURLRequest *)request {
    enum { NOT_ALLOWED = 2 }; // NSURLCacheStorageNotAllowed
    @synchronized(self) {
        NSString *key = cache_key(request);
        [self removeKey:key];
        // There is no disk here, so its room counts for memory too.
        NSUInteger room = _memoryCapacity + _diskCapacity, size = response.data.length;
        if (!response || response.storagePolicy >= NOT_ALLOWED || size > room) return;
        while (order.count && used + size > room) [self removeKey:order.firstObject];
        answers[key] = response;
        [order addObject:key];
        used += size;
    }
}
- (void)removeCachedResponseForRequest:(NSURLRequest *)request {
    @synchronized(self) {
        [self removeKey:cache_key(request)];
    }
}
- (void)removeAllCachedResponses {
    @synchronized(self) {
        [answers removeAllObjects];
        [order removeAllObjects];
        used = 0;
    }
}
- (NSUInteger)currentMemoryUsage {
    @synchronized(self) {
        return used;
    }
}
- (NSUInteger)currentDiskUsage {
    return 0;
}
@end

// ---- Passwords ----

NSString *const NSURLAuthenticationMethodDefault = @"NSURLAuthenticationMethodDefault";
NSString *const NSURLAuthenticationMethodHTTPBasic = @"NSURLAuthenticationMethodHTTPBasic";
NSString *const NSURLAuthenticationMethodHTTPDigest = @"NSURLAuthenticationMethodHTTPDigest";
NSString *const NSURLAuthenticationMethodHTMLForm = @"NSURLAuthenticationMethodHTMLForm";
NSString *const NSURLAuthenticationMethodNTLM = @"NSURLAuthenticationMethodNTLM";
NSString *const NSURLAuthenticationMethodNegotiate = @"NSURLAuthenticationMethodNegotiate";
NSString *const NSURLAuthenticationMethodClientCertificate = @"NSURLAuthenticationMethodClientCertificate";
NSString *const NSURLAuthenticationMethodServerTrust = @"NSURLAuthenticationMethodServerTrust";

@implementation NSURLCredential
+ (instancetype)credentialWithUser:(NSString *)user
                          password:(NSString *)password
                       persistence:(NSURLCredentialPersistence)persistence {
    return [[self alloc] initWithUser:user password:password persistence:persistence];
}
- (instancetype)initWithUser:(NSString *)user
                    password:(NSString *)password
                 persistence:(NSURLCredentialPersistence)persistence {
    if (!(self = [super init])) return nil;
    _user = [user copy];
    _password = [password copy];
    _persistence = persistence;
    return self;
}
- (BOOL)hasPassword {
    return _password != nil;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSURLProtectionSpace
- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                    protocol:(NSString *)protocol
                       realm:(NSString *)realm
        authenticationMethod:(NSString *)method {
    if (!(self = [super init])) return nil;
    _host = [host copy];
    _port = port;
    _protocol = [protocol copy];
    _realm = [realm copy];
    _authenticationMethod = method ? [method copy] : NSURLAuthenticationMethodDefault;
    return self;
}
- (BOOL)receivesCredentialSecurely {
    return [_protocol isEqualToString:@"https"] ||
           [_authenticationMethod isEqualToString:NSURLAuthenticationMethodHTTPDigest];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSURLAuthenticationChallenge
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space
                     proposedCredential:(NSURLCredential *)credential
                   previousFailureCount:(NSInteger)count
                        failureResponse:(NSURLResponse *)response
                                  error:(NSError *)error
                                 sender:(id)sender {
    if (!(self = [super init])) return nil;
    _protectionSpace = [space copy];
    _proposedCredential = [credential copy];
    _previousFailureCount = count;
    _failureResponse = [response copy];
    _error = [error copy];
    _sender = sender;
    return self;
}
@end
