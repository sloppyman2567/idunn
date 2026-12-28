// NSURLSession and NSURLConnection. libcurl moves the bytes, on threads of the host
// (Source/HostTransfers.rs). Here are the requests, redirections, cookies and passwords, and what
// a program sees of all this.
//
// One thread waits for what happens to all transfers, and gives each event to its task as a step.
// The steps of a task run one after the other. One that asks the delegate runs in the
// delegate's queue, and the next one begins only when the delegate has answered. A transfer stops
// reading when many of its steps wait.
//
// The rules follow Apple's documentation of these classes, and swift-corelibs-foundation where
// that says nothing.
#include "File.h"

int mkstemp(char *pattern);
int open(const char *path, int flags, ...);
int unlink(const char *path);
size_t strlcpy(char *to, const char *from, size_t size);
int sysctlbyname(const char *name, void *old, size_t *old_size, const void *new, size_t new_size);
id dispatch_get_global_queue(long identifier, unsigned long flags);
void dispatch_async(id queue, void (^block)(void));
id dispatch_semaphore_create(long value) __attribute__((ns_returns_retained));
long dispatch_semaphore_signal(id semaphore);
long dispatch_semaphore_wait(id semaphore, uint64_t when);

const float NSURLSessionTaskPriorityDefault = 0.5f, NSURLSessionTaskPriorityLow = 0.25f, NSURLSessionTaskPriorityHigh = 0.75f;
const long long NSURLSessionTransferSizeUnknown = -1;
NSString *const NSURLSessionDownloadTaskResumeData = @"NSURLSessionDownloadTaskResumeData";

// Errors, as in Source/HostTransfers.rs.
enum {
    UNKNOWN = -1,
    CANCELLED = -999,
    UNSUPPORTED_URL = -1002,
    TOO_MANY_REDIRECTIONS = -1007,
    NOT_AVAILABLE = -1008,
    FILE_NOT_FOUND = -1100,
    CANNOT_CREATE_FILE = -3000,
    CANNOT_WRITE = -3003,
};
enum { MOST_REDIRECTIONS = 20 };

// ---- The host ----

enum operation { NEW_SESSION, START, CANCEL, USED, HOLD, END_SESSION, NEXT_EVENT, TAKE_BYTES };
enum event { HEADERS = 1, DATA, SENT, END };
enum field { FIELD_URL = 1, METHOD, HEADER, BODY, BODY_FILE, IDLE_LIMIT, LIMIT, USER, PASSWORD };

struct pair {
    unsigned long first, second;
};
static struct pair call_host(enum operation operation, unsigned long a, unsigned long b, unsigned long c) {
    register unsigned long x0 __asm__("x0") = a;
    register unsigned long x1 __asm__("x1") = b;
    register unsigned long x2 __asm__("x2") = c;
    register unsigned long x16 __asm__("x16") = operation;
    __asm__ volatile("svc #0x57" : "+r"(x0), "+r"(x1) : "r"(x2), "r"(x16) : "memory", "cc");
    return (struct pair){x0, x1};
}

static void add_field(NSMutableData *request, enum field field, const void *bytes, size_t size) {
    unsigned head[2] = {field, (unsigned)size};
    [request appendBytes:head length:sizeof head];
    [request appendBytes:bytes length:size];
}
static void add_text(NSMutableData *request, enum field field, NSString *text) {
    const char *bytes = text.UTF8String;
    if (bytes) add_field(request, field, bytes, strlen(bytes));
}
static void add_number(NSMutableData *request, enum field field, double value) {
    uint64_t number = value > 0 ? value < 1e15 ? (uint64_t)value : (uint64_t)1e15 : 0;
    add_field(request, field, &number, sizeof number);
}

@interface NSURLSession () {
    @public
    // Everything here and in the tasks changes with the session's lock.
    NSMutableDictionary *tasks; // by their identifiers
    NSUInteger last_identifier;
    unsigned long host; // the number of the host's session, or 0
    BOOL is_ending, is_over, is_shared;
    NSURLSessionConfiguration *settings; // which does not change any more
}
- (void)forget:(NSURLSessionTask *)task;
@end

// Returns whether the next step can follow at once. If not, it begins with `goOn`.
typedef BOOL (^step_t)(void);

@interface NSURLSessionTask () {
    @public
    NSURLSession *session;
    NSURLSessionTaskState state;
    unsigned long transfer; // the host's number, or 0
    NSMutableArray *steps;
    BOOL is_busy; // a step runs, or waits for the delegate
    BOOL has_begun, is_over;
    NSUInteger redirections, refusals;
    NSURLCredential *credential;
    id handler; // of the program, or nil
    NSData *body;
    NSURL *body_file;
    BOOL wants_stream; // asks the delegate for the body
    NSMutableData *received; // for the handler
    NSDate *begin, *first_answer;
}
- (void)goOn;
- (void)take:(enum event)event bytes:(NSData *)bytes from:(unsigned long)number;
- (void)endWithError:(NSError *)error;
- (void)load:(NSURLRequest *)request;
// For the kinds of tasks
- (BOOL)takeData:(NSData *)data;
- (void)giveResult:(NSError *)error;
@end

// The tasks by the host's numbers of their transfers. The lock is also held while one starts, so
// that no event comes before the task is here.
static NSMutableDictionary *transfers;
static NSObject *transfers_lock;

static void watch_transfers(void) {
    for (;;) {
        @autoreleasepool {
            struct pair event = call_host(NEXT_EVENT, 0, 0, 0);
            if (!event.first) continue;
            NSUInteger size = event.second >> 8;
            enum event kind = (enum event)(event.second & 0xff);
            NSMutableData *bytes = [NSMutableData dataWithLength:size];
            call_host(TAKE_BYTES, (unsigned long)bytes.mutableBytes, 0, 0);
            NSURLSessionTask *task;
            @synchronized(transfers_lock) {
                task = transfers[@(event.first)];
                if (kind == END) [transfers removeObjectForKey:@(event.first)];
            }
            [task take:kind bytes:bytes from:event.first];
        }
    }
}
static void start_watching(void) {
    @synchronized([NSURLSessionTask class]) {
        if (transfers) return;
        transfers_lock = [NSObject new];
        transfers = [NSMutableDictionary dictionary];
        [NSThread detachNewThreadWithBlock:^{
            watch_transfers();
        }];
    }
}

static NSError *url_error(NSInteger code, NSURL *url, NSString *text) {
    static const struct {
        short code;
        const char *text;
    } TEXTS[] = {
        {CANCELLED, "cancelled"},
        {-1000, "bad URL"},
        {-1001, "The request timed out."},
        {UNSUPPORTED_URL, "unsupported URL"},
        {-1003, "A server with the specified hostname could not be found."},
        {-1004, "Could not connect to the server."},
        {-1005, "The network connection was lost."},
        {TOO_MANY_REDIRECTIONS, "too many HTTP redirects"},
        {-1009, "The Internet connection appears to be offline."},
        {-1200, "An SSL error has occurred and a secure connection to the server cannot be made."},
    };
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < sizeof TEXTS / sizeof *TEXTS; i++) {
        if (TEXTS[i].code == code) info[NSLocalizedDescriptionKey] = @(TEXTS[i].text);
    }
    if (!info.count) info[NSLocalizedDescriptionKey] = text.length ? text : @"unknown error";
    if (text.length) info[@"NSDebugDescription"] = text;
    if (url) {
        info[NSURLErrorFailingURLErrorKey] = url;
        info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString;
    }
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}

// ---- Settings ----

@implementation NSURLSessionConfiguration
+ (NSURLSessionConfiguration *)defaultSessionConfiguration {
    NSURLSessionConfiguration *new = [self new];
    new->_HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    new->_URLCache = [NSURLCache sharedURLCache];
    return new;
}
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration {
    NSURLSessionConfiguration *new = [self new];
    new->_HTTPCookieStorage = [NSHTTPCookieStorage new];
    new->_URLCache = [[NSURLCache alloc] initWithMemoryCapacity:512000 diskCapacity:0 diskPath:nil];
    return new;
}
// Its transfers end with the program here.
+ (instancetype)backgroundSessionConfigurationWithIdentifier:(NSString *)identifier {
    NSURLSessionConfiguration *new = [self defaultSessionConfiguration];
    new->_identifier = [identifier copy];
    return new;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _timeoutIntervalForRequest = 60;
    _timeoutIntervalForResource = 7 * 86400;
    _allowsCellularAccess = _allowsExpensiveNetworkAccess = _allowsConstrainedNetworkAccess = YES;
    _HTTPShouldSetCookies = YES;
    _HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
    _HTTPMaximumConnectionsPerHost = 6;
    return self;
}
- (id)copyWithZone:(void *)zone {
    NSURLSessionConfiguration *new = [[self class] new];
    new->_identifier = _identifier;
    new->_requestCachePolicy = _requestCachePolicy;
    new->_networkServiceType = _networkServiceType;
    new->_timeoutIntervalForRequest = _timeoutIntervalForRequest;
    new->_timeoutIntervalForResource = _timeoutIntervalForResource;
    new->_allowsCellularAccess = _allowsCellularAccess;
    new->_allowsExpensiveNetworkAccess = _allowsExpensiveNetworkAccess;
    new->_allowsConstrainedNetworkAccess = _allowsConstrainedNetworkAccess;
    new->_waitsForConnectivity = _waitsForConnectivity;
    new->_sessionSendsLaunchEvents = _sessionSendsLaunchEvents;
    new->_shouldUseExtendedBackgroundIdleMode = _shouldUseExtendedBackgroundIdleMode;
    new->_discretionary = _discretionary;
    new->_sharedContainerIdentifier = _sharedContainerIdentifier;
    new->_connectionProxyDictionary = _connectionProxyDictionary;
    new->_HTTPAdditionalHeaders = _HTTPAdditionalHeaders;
    new->_TLSMinimumSupportedProtocol = _TLSMinimumSupportedProtocol;
    new->_TLSMaximumSupportedProtocol = _TLSMaximumSupportedProtocol;
    new->_TLSMinimumSupportedProtocolVersion = _TLSMinimumSupportedProtocolVersion;
    new->_TLSMaximumSupportedProtocolVersion = _TLSMaximumSupportedProtocolVersion;
    new->_HTTPShouldUsePipelining = _HTTPShouldUsePipelining;
    new->_HTTPShouldSetCookies = _HTTPShouldSetCookies;
    new->_HTTPCookieAcceptPolicy = _HTTPCookieAcceptPolicy;
    new->_HTTPMaximumConnectionsPerHost = _HTTPMaximumConnectionsPerHost;
    new->_multipathServiceType = _multipathServiceType;
    new->_HTTPCookieStorage = _HTTPCookieStorage;
    new->_URLCache = _URLCache;
    new->_protocolClasses = _protocolClasses;
    return new;
}
@end

// ---- Measurements ----

@implementation NSURLSessionTaskTransactionMetrics
- (instancetype)initWithTask:(NSURLSessionTask *)task {
    if (!(self = [super init])) return nil;
    _request = task.currentRequest;
    _response = task.response;
    _fetchStartDate = task->begin;
    _responseStartDate = task->first_answer;
    _responseEndDate = [NSDate date];
    _resourceFetchType = 1; // NSURLSessionTaskMetricsResourceFetchTypeNetworkLoad
    return self;
}
@end
@implementation NSURLSessionTaskMetrics
- (instancetype)initWithTask:(NSURLSessionTask *)task {
    if (!(self = [super init])) return nil;
    NSDate *now = [NSDate date];
    _transactionMetrics = @[ [[NSURLSessionTaskTransactionMetrics alloc] initWithTask:task] ];
    _taskInterval = [[NSDateInterval alloc] initWithStartDate:task->begin ?: now endDate:now];
    _redirectCount = task->redirections;
    return self;
}
@end

// ---- Tasks ----

@implementation NSURLSessionTask
- (instancetype)initWithRequest:(NSURLRequest *)request session:(NSURLSession *)owner identifier:(NSUInteger)identifier {
    if (!(self = [super init])) return nil;
    session = owner;
    _taskIdentifier = identifier;
    _originalRequest = _currentRequest = [request copy];
    _priority = NSURLSessionTaskPriorityDefault;
    _countOfBytesClientExpectsToSend = _countOfBytesClientExpectsToReceive = NSURLSessionTransferSizeUnknown;
    state = NSURLSessionTaskStateSuspended;
    steps = [NSMutableArray array];
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSURLSessionTaskState)state {
    return state;
}
// Programs watch this one. A task that is cancelled or complete never goes back, even when
// several threads change it at once.
- (void)changeState:(NSURLSessionTaskState)new {
    if (state == new) return;
    [self willChangeValueForKey:@"state"];
    @synchronized(self) {
        if (new > state || state < NSURLSessionTaskStateCanceling) state = new;
    }
    [self didChangeValueForKey:@"state"];
}
// The one that answers `selector`: the task's own delegate, or the session's.
- (id)delegateFor:(SEL)selector {
    if ([self.delegate respondsToSelector:selector]) return self.delegate;
    id other = session.delegate;
    return [other respondsToSelector:selector] ? other : nil;
}

- (void)resume {
    BOOL begins;
    @synchronized(self) {
        if (is_over || state != NSURLSessionTaskStateSuspended) return;
        begins = !has_begun;
        has_begun = YES;
        if (!begins && transfer) call_host(HOLD, session->host, transfer, 0);
    }
    [self changeState:NSURLSessionTaskStateRunning];
    if (!begins) return;
    begin = [NSDate date];
    [self findBody];
}
- (void)suspend {
    @synchronized(self) {
        if (is_over || state != NSURLSessionTaskStateRunning) return;
        if (transfer) call_host(HOLD, session->host, transfer, 1);
    }
    [self changeState:NSURLSessionTaskStateSuspended];
}
- (void)cancel {
    @synchronized(self) {
        if (is_over || state >= NSURLSessionTaskStateCanceling) return;
    }
    [self changeState:NSURLSessionTaskStateCanceling];
    [self endWithError:url_error(CANCELLED, _currentRequest.URL, nil)];
}

// Stop the transfer, whose events do not count any more.
- (void)dropTransfer {
    unsigned long number;
    @synchronized(self) {
        number = transfer;
        transfer = 0;
    }
    if (!number) return;
    @synchronized(transfers_lock) {
        [transfers removeObjectForKey:@(number)];
    }
    call_host(CANCEL, session->host, number, 0);
}

// ---- The request ----

- (void)findBody {
    if (!body && !body_file) body = _currentRequest.HTTPBody;
    NSInputStream *stream = _currentRequest.HTTPBodyStream;
    id delegate = wants_stream ? [self delegateFor:@selector(URLSession:task:needNewBodyStream:)] : nil;
    if (delegate) {
        [session.delegateQueue addOperationWithBlock:^{
            [delegate URLSession:self->session
                             task:self
                needNewBodyStream:^(NSInputStream *stream) {
                    [self readStream:stream];
                }];
        }];
    } else if (stream && !body && !body_file) {
        [self readStream:stream];
    } else {
        [self load:_currentRequest];
    }
}
// All of it goes into memory first, so that it can be sent again.
- (void)readStream:(NSInputStream *)stream {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSMutableData *all = [NSMutableData data];
        unsigned char part[16384];
        NSInteger count;
        [stream open];
        while ((count = [stream read:part maxLength:sizeof part]) > 0) [all appendBytes:part length:(NSUInteger)count];
        NSError *problem = count < 0 ? stream.streamError ?: url_error(UNKNOWN, self->_currentRequest.URL, nil) : nil;
        [stream close];
        if (problem) {
            [self endWithError:problem];
            return;
        }
        self->body = all;
        [self load:self->_currentRequest];
    });
}

static BOOL has_header(NSDictionary *headers, NSString *name) {
    for (NSString *key in headers) {
        if ([key caseInsensitiveCompare:name] == NSOrderedSame) return YES;
    }
    return NO;
}
// The headers that go out. Those of the request count more than those of the session.
- (NSDictionary *)headersFor:(NSURLRequest *)request {
    NSURLSessionConfiguration *settings = session->settings;
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithDictionary:request.allHTTPHeaderFields ?: @{}];
    for (NSString *name in settings.HTTPAdditionalHeaders) {
        if (!has_header(headers, name)) headers[name] = [settings.HTTPAdditionalHeaders[name] description];
    }
    BOOL has_cookies = request.HTTPShouldHandleCookies && settings.HTTPShouldSetCookies && !has_header(headers, @"Cookie");
    if (has_cookies) {
        NSArray *cookies = [settings.HTTPCookieStorage cookiesForURL:request.URL];
        [headers addEntriesFromDictionary:[NSHTTPCookie requestHeaderFieldsWithCookies:cookies]];
    }
    if (!has_header(headers, @"User-Agent")) {
        NSDictionary *info = [NSBundle mainBundle].infoDictionary;
        NSString *name = info[@"CFBundleName"] ?: [NSProcessInfo processInfo].processName;
        NSString *version = info[@"CFBundleVersion"] ?: @"unknown";
        name = idunn_add_escapes(name, @"", nil, NSUTF8StringEncoding);
        char release[32] = "";
        size_t size = sizeof release;
        sysctlbyname("kern.osrelease", release, &size, NULL, 0);
        headers[@"User-Agent"] = [NSString stringWithFormat:@"%@/%@ CFNetwork Darwin/%s", name, version, release];
    }
    if (!has_header(headers, @"Accept-Language") && idunn_languages().count) headers[@"Accept-Language"] = idunn_languages()[0];
    if ((body.length || body_file) && [request.HTTPMethod isEqualToString:@"POST"] && !has_header(headers, @"Content-Type")) {
        headers[@"Content-Type"] = @"application/x-www-form-urlencoded";
    }
    return headers;
}

- (void)load:(NSURLRequest *)request {
    NSURL *url = request.URL;
    NSString *scheme = url.scheme.lowercaseString;
    enum { FIRST_FROM_CACHE = 2, ONLY_FROM_CACHE = 3 }; // NSURLRequestReturnCacheData...
    if ([scheme isEqualToString:@"file"] || [scheme isEqualToString:@"data"]) {
        [self loadLocal:url];
        return;
    }
    BOOL is_http = [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
    if (!is_http || !url.host.length) {
        [self endWithError:url_error(UNSUPPORTED_URL, url, nil)];
        return;
    }
    NSURLSessionConfiguration *settings = session->settings;
    // What a program stored itself. Nothing else goes into the cache here.
    NSUInteger policy = request.cachePolicy ?: settings.requestCachePolicy;
    BOOL may_be_old = policy == FIRST_FROM_CACHE || policy == ONLY_FROM_CACHE;
    NSCachedURLResponse *stored = may_be_old ? [settings.URLCache cachedResponseForRequest:request] : nil;
    if (stored) {
        [self giveAll:stored.data response:stored.response];
        return;
    }
    if (policy == ONLY_FROM_CACHE) {
        [self endWithError:url_error(NOT_AVAILABLE, url, @"resource unavailable")];
        return;
    }

    NSMutableData *fields = [NSMutableData data];
    // The host gets no fragment, and an address without a path has the path "/".
    NSString *address = url.absoluteString;
    NSRange fragment = [address rangeOfString:@"#"];
    if (fragment.location != NSNotFound) address = [address substringToIndex:fragment.location];
    NSString *method = request.HTTPMethod;
    add_text(fields, FIELD_URL, address);
    add_text(fields, METHOD, method);
    NSDictionary *headers = [self headersFor:request];
    for (NSString *name in headers) {
        // These are the host's business. A line break would begin another header.
        if ([name caseInsensitiveCompare:@"Content-Length"] == NSOrderedSame) continue;
        NSString *value = headers[name];
        if ([value rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location != NSNotFound) continue;
        // libcurl takes "Name;" for a header without a value.
        add_text(fields, HEADER, value.length ? [NSString stringWithFormat:@"%@: %@", name, value] : [name stringByAppendingString:@";"]);
    }
    // Without this, libcurl asks before it sends much data.
    add_text(fields, HEADER, @"Expect:");
    BOOL sends_nothing = !body && !body_file;
    if (body_file) {
        add_text(fields, BODY_FILE, body_file.path);
    } else if (body.length) {
        add_field(fields, BODY, body.bytes, body.length);
    } else if ([@[ @"POST", @"PUT", @"PATCH" ] containsObject:method]) {
        add_field(fields, BODY, "", 0);
    }
    if (!sends_nothing && body) _countOfBytesExpectedToSend = (long long)body.length;
    // A request has 60 seconds if it does not say anything else.
    double idle = request.timeoutInterval != 60 ? request.timeoutInterval : settings.timeoutIntervalForRequest;
    add_number(fields, IDLE_LIMIT, idle > 0 && idle < 1 ? 1 : idle);
    double rest = settings.timeoutIntervalForResource + begin.timeIntervalSinceNow;
    add_number(fields, LIMIT, rest > 0.001 ? rest * 1000 : 1);
    if (credential) {
        add_text(fields, USER, credential.user ?: @"");
        add_text(fields, PASSWORD, credential.password ?: @"");
    }

    start_watching();
    BOOL failed = NO;
    @synchronized(session) {
        if (!session->host) {
            NSInteger most = settings.HTTPMaximumConnectionsPerHost;
            session->host = call_host(NEW_SESSION, most > 0 ? (unsigned long)most : 6, 0, 0).first;
        }
    }
    @synchronized(transfers_lock) {
        @synchronized(self) {
            if (is_over) return;
            _currentRequest = [request copy];
            transfer = session->host ? call_host(START, session->host, (unsigned long)fields.bytes, fields.length).first : 0;
            failed = !transfer;
            if (transfer) transfers[@(transfer)] = self;
            if (transfer && state == NSURLSessionTaskStateSuspended) call_host(HOLD, session->host, transfer, 1);
        }
    }
    if (failed) [self endWithError:url_error(UNKNOWN, url, nil)];
}

// "file:" and "data:". The answer has no headers.
- (void)loadLocal:(NSURL *)url {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSData *data = nil;
        NSString *type = nil, *encoding = nil;
        if (url.fileURL) {
            data = [NSData dataWithContentsOfFile:url.path];
        } else {
            // "data:text/plain;charset=utf-8;base64,...", from RFC 2397.
            NSString *rest = [url.absoluteString substringFromIndex:5];
            NSRange comma = [rest rangeOfString:@","];
            if (comma.location != NSNotFound) {
                NSArray *parts = [[rest substringToIndex:comma.location] componentsSeparatedByString:@";"];
                NSString *content = idunn_replace_escapes([rest substringFromIndex:comma.location + 1], @"", NSISOLatin1StringEncoding);
                type = [parts[0] length] ? parts[0] : @"text/plain";
                encoding = [parts[0] length] ? nil : @"US-ASCII";
                for (NSString *part in parts) {
                    if ([part.lowercaseString hasPrefix:@"charset="]) encoding = [part substringFromIndex:8];
                }
                data = [parts.lastObject isEqualToString:@"base64"]
                           ? [[NSData alloc] initWithBase64EncodedString:content options:1]
                           : [content dataUsingEncoding:NSISOLatin1StringEncoding];
            }
        }
        if (!data) {
            [self endWithError:url_error(url.fileURL ? FILE_NOT_FOUND : -1000, url, @"The requested URL was not found.")];
            return;
        }
        NSURLResponse *answer = [[NSURLResponse alloc] initWithURL:url
                                                          MIMEType:type ?: @"application/octet-stream"
                                             expectedContentLength:(NSInteger)data.length
                                                  textEncodingName:encoding];
        [self giveAll:data response:answer];
    });
}
// An answer that is complete already.
- (void)giveAll:(NSData *)data response:(NSURLResponse *)answer {
    [self queueStep:^BOOL {
        return [self giveResponse:answer];
    }];
    [self queueStep:^BOOL {
        self->_countOfBytesReceived = (long long)data.length;
        return !data.length || [self takeData:data];
    }];
    [self queueStep:^BOOL {
        [self endWithError:nil];
        return NO;
    }];
}

// ---- Steps ----

- (void)queueStep:(step_t)step {
    @synchronized(self) {
        if (is_over) return;
        [steps addObject:step];
        if (is_busy) return;
        is_busy = YES;
    }
    [self goOn];
}
- (void)goOn {
    for (;;) {
        step_t step;
        @synchronized(self) {
            if (is_over || !steps.count) {
                is_busy = NO;
                return;
            }
            step = steps[0];
            [steps removeObjectAtIndex:0];
        }
        if (!step()) return;
    }
}
// Let `block` ask the delegate, and then go on.
- (BOOL)tell:(void (^)(void))block {
    [session.delegateQueue addOperationWithBlock:^{
        // Nothing comes after the end.
        if (!self->is_over) block();
        [self goOn];
    }];
    return NO;
}

- (void)take:(enum event)event bytes:(NSData *)bytes from:(unsigned long)number {
    [self queueStep:^BOOL {
        // After a redirection the old transfer does not count.
        if (number != self->transfer) return YES;
        switch (event) {
        case HEADERS: return [self takeHeaders:bytes];
        case DATA: {
            self->_countOfBytesReceived += (long long)bytes.length;
            // The next part may come when this one is used, which is after this step.
            [self nextStep:^BOOL {
                call_host(USED, self->session->host, number, bytes.length);
                return YES;
            }];
            return [self takeData:bytes];
        }
        case SENT: {
            const unsigned long long *counts = bytes.bytes;
            long long sent = (long long)counts[0], size = sent - self->_countOfBytesSent;
            long long expected = (long long)counts[1];
            self->_countOfBytesSent = sent;
            self->_countOfBytesExpectedToSend = expected;
            id delegate = [self delegateFor:@selector(URLSession:
                                                               task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)];
            if (!delegate) return YES;
            return [self tell:^{
                [delegate URLSession:self->session
                                        task:self
                             didSendBodyData:size
                              totalBytesSent:sent
                    totalBytesExpectedToSend:expected];
            }];
        }
        case END: {
            int code;
            [bytes getBytes:&code length:sizeof code];
            NSString *text = [[NSString alloc] initWithBytes:(const char *)bytes.bytes + sizeof code
                                                      length:bytes.length - sizeof code
                                                    encoding:NSUTF8StringEncoding];
            self->transfer = 0;
            [self endWithError:code ? url_error(code, self->_currentRequest.URL, text) : nil];
            return NO;
        }
        }
        return YES;
    }];
}
- (void)nextStep:(step_t)step {
    @synchronized(self) {
        [steps insertObject:step atIndex:0];
    }
}

// ---- Answers ----

- (BOOL)takeHeaders:(NSData *)bytes {
    NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]
                         ?: [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding];
    NSArray *lines = [text componentsSeparatedByString:@"\r\n"];
    NSArray *first = [lines[0] componentsSeparatedByString:@" "];
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    NSMutableArray *cookies = [NSMutableArray array];
    for (NSUInteger i = 1; i < lines.count; i++) {
        NSRange colon = [lines[i] rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *name = [lines[i] substringToIndex:colon.location].lowercaseString;
        NSString *value = [[lines[i] substringFromIndex:colon.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([name isEqualToString:@"set-cookie"]) [cookies addObject:value];
        // The same name again
        NSString *key = [lines[i] substringToIndex:colon.location];
        for (NSString *other in fields) {
            if ([other caseInsensitiveCompare:name] == NSOrderedSame) key = other;
        }
        fields[key] = fields[key] ? [NSString stringWithFormat:@"%@, %@", fields[key], value] : value;
    }
    NSURL *url = _currentRequest.URL;
    NSHTTPURLResponse *answer = [[NSHTTPURLResponse alloc] initWithURL:url
                                                            statusCode:first.count > 1 ? [first[1] integerValue] : 0
                                                           HTTPVersion:first[0]
                                                          headerFields:fields];
    if (!first_answer) first_answer = [NSDate date];
    NSURLSessionConfiguration *settings = session->settings;
    if (cookies.count && _currentRequest.HTTPShouldHandleCookies && settings.HTTPCookieAcceptPolicy != NSHTTPCookieAcceptPolicyNever) {
        [settings.HTTPCookieStorage setCookies:idunn_cookies(cookies, url) forURL:url mainDocumentURL:_currentRequest.mainDocumentURL];
    }
    NSURLRequest *next = [self requestAfter:answer];
    if (next) return [self redirectTo:next answer:answer];
    if (answer.statusCode == 401) {
        NSURLProtectionSpace *space = protection_space(answer);
        if (space) return [self askForPassword:space answer:answer];
    }
    return [self giveResponse:answer];
}

// Another server must not learn what is for this one.
static BOOL is_same_server(NSURL *left, NSURL *right) {
    return [left.host caseInsensitiveCompare:right.host] == NSOrderedSame &&
           [left.scheme caseInsensitiveCompare:right.scheme] == NSOrderedSame &&
           (left.port == right.port || [left.port isEqual:right.port]);
}
// The request that a redirection leads to, or nil. swift-corelibs-foundation's HTTPURLProtocol.swift
// has the rules for methods, and RFC 9110, 10.2.2 the one for fragments.
- (NSURLRequest *)requestAfter:(NSHTTPURLResponse *)answer {
    NSInteger status = answer.statusCode;
    NSString *location = answer.allHeaderFields[@"Location"], *method = _currentRequest.HTTPMethod;
    BOOL is_redirection = (status >= 301 && status <= 303) || status == 307 || status == 308;
    if (!is_redirection || !location.length) return nil;
    NSURL *old = _currentRequest.URL, *url = [NSURL URLWithString:location relativeToURL:old].absoluteURL;
    if (!url) return nil;
    if (!url.fragment && old.fragment) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@#%@", url.absoluteString, old.fragment]] ?: url;
    }
    NSMutableURLRequest *next = [_currentRequest mutableCopy];
    next.URL = url;
    if ((status == 303 && ![method isEqualToString:@"HEAD"]) || (status < 303 && [method isEqualToString:@"POST"])) {
        next.HTTPMethod = @"GET";
        next.HTTPBody = nil;
        [next setValue:nil forHTTPHeaderField:@"Content-Type"];
        [next setValue:nil forHTTPHeaderField:@"Content-Length"];
    }
    if (!is_same_server(url, old)) {
        [next setValue:nil forHTTPHeaderField:@"Authorization"];
        [next setValue:nil forHTTPHeaderField:@"Cookie"];
    }
    return next;
}
- (BOOL)redirectTo:(NSURLRequest *)next answer:(NSHTTPURLResponse *)answer {
    if (++redirections > MOST_REDIRECTIONS) {
        [self endWithError:url_error(TOO_MANY_REDIRECTIONS, _currentRequest.URL, nil)];
        return NO;
    }
    void (^follow)(NSURLRequest *) = ^(NSURLRequest *request) {
        [self dropTransfer];
        if (!is_same_server(request.URL, self->_currentRequest.URL)) self->credential = nil;
        if ([request.HTTPMethod isEqualToString:@"GET"] || request.HTTPBody) {
            self->body = request.HTTPBody;
            self->body_file = nil;
        }
        self->_countOfBytesSent = self->_countOfBytesReceived = 0;
        [self load:request];
    };
    id delegate = [self delegateFor:@selector(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)];
    if (!delegate) {
        follow(next);
        return YES;
    }
    [session.delegateQueue addOperationWithBlock:^{
        if (self->is_over) return;
        [delegate URLSession:self->session
                                  task:self
            willPerformHTTPRedirection:answer
                            newRequest:next
                     completionHandler:^(NSURLRequest *request) {
                         // Without a request, this answer is the last one.
                         if (request) follow(request);
                         if (request || [self giveResponse:answer]) [self goOn];
                     }];
    }];
    return NO;
}

// What a server wants a password for: WWW-Authenticate: Basic realm="..."
static NSURLProtectionSpace *protection_space(NSHTTPURLResponse *answer) {
    NSString *wish = answer.allHeaderFields[@"WWW-Authenticate"], *lower = wish.lowercaseString, *method = nil, *realm = nil;
    if ([lower rangeOfString:@"digest "].location != NSNotFound) {
        method = NSURLAuthenticationMethodHTTPDigest;
    } else if ([lower hasPrefix:@"basic"] || [lower rangeOfString:@", basic"].location != NSNotFound) {
        method = NSURLAuthenticationMethodHTTPBasic;
    } else {
        return nil;
    }
    NSRange start = [lower rangeOfString:@"realm=\""];
    if (start.location != NSNotFound) {
        realm = [[wish substringFromIndex:start.location + start.length] componentsSeparatedByString:@"\""][0];
    }
    NSURL *url = answer.URL;
    NSString *scheme = url.scheme.lowercaseString;
    NSInteger port = url.port ? url.port.integerValue : [scheme isEqualToString:@"https"] ? 443 : 80;
    return [[NSURLProtectionSpace alloc] initWithHost:url.host port:port protocol:scheme realm:realm authenticationMethod:method];
}
- (BOOL)askForPassword:(NSURLProtectionSpace *)space answer:(NSHTTPURLResponse *)answer {
    id delegate = [self delegateFor:@selector(URLSession:task:didReceiveChallenge:completionHandler:)];
    if (!delegate) return [self giveResponse:answer];
    NSURLAuthenticationChallenge *challenge =
        [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space
                                                   proposedCredential:nil
                                                 previousFailureCount:(NSInteger)refusals++
                                                      failureResponse:answer
                                                                error:nil
                                                               sender:nil];
    [session.delegateQueue addOperationWithBlock:^{
        if (self->is_over) return;
        [delegate URLSession:self->session
                           task:self
            didReceiveChallenge:challenge
              completionHandler:^(NSURLSessionAuthChallengeDisposition disposition, NSURLCredential *with) {
                  if (disposition == NSURLSessionAuthChallengeCancelAuthenticationChallenge) {
                      [self endWithError:url_error(CANCELLED, self->_currentRequest.URL, nil)];
                  } else if (disposition == NSURLSessionAuthChallengeUseCredential && with) {
                      self->credential = with;
                      [self dropTransfer];
                      [self load:self->_currentRequest];
                      [self goOn];
                  } else if ([self giveResponse:answer]) {
                      [self goOn];
                  }
              }];
    }];
    return NO;
}

- (BOOL)giveResponse:(NSURLResponse *)answer {
    _response = answer;
    _countOfBytesExpectedToReceive = answer.expectedContentLength;
    return YES;
}
- (BOOL)takeData:(NSData *)data {
    return YES;
}
- (void)giveResult:(NSError *)error {
}

// ---- The end ----

- (void)endWithError:(NSError *)error {
    @synchronized(self) {
        if (is_over) return;
        is_over = YES;
        [steps removeAllObjects];
    }
    [self dropTransfer];
    _error = error;
    NSURLSession *owner = session;
    [owner.delegateQueue addOperationWithBlock:^{
        [self changeState:NSURLSessionTaskStateCompleted];
        id metrics_delegate = [self delegateFor:@selector(URLSession:task:didFinishCollectingMetrics:)];
        id delegate = [self delegateFor:@selector(URLSession:task:didCompleteWithError:)];
        BOOL has_handler = self->handler != nil;
        if (!has_handler) [self giveResult:error];
        if (metrics_delegate) {
            NSURLSessionTaskMetrics *metrics = [[NSURLSessionTaskMetrics alloc] initWithTask:self];
            [metrics_delegate URLSession:owner task:self didFinishCollectingMetrics:metrics];
        }
        if (has_handler) {
            [self giveResult:error];
        } else {
            [delegate URLSession:owner task:self didCompleteWithError:error];
        }
        self->handler = nil;
        self->received = nil;
        [owner forget:self];
    }];
}
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ <%p>.<%lu>", self.class, self, (unsigned long)_taskIdentifier];
}
@end

@implementation NSURLSessionDataTask
- (BOOL)giveResponse:(NSURLResponse *)answer {
    [super giveResponse:answer];
    id delegate = handler ? nil : [self delegateFor:@selector(URLSession:dataTask:didReceiveResponse:completionHandler:)];
    if (!delegate) return YES;
    [session.delegateQueue addOperationWithBlock:^{
        if (self->is_over) return;
        [delegate URLSession:self->session
                      dataTask:self
            didReceiveResponse:answer
             completionHandler:^(NSURLSessionResponseDisposition disposition) {
                 if (disposition == NSURLSessionResponseAllow) {
                     [self goOn];
                 } else {
                     // A data task cannot become another kind here.
                     NSInteger code = disposition == NSURLSessionResponseCancel ? CANCELLED : UNKNOWN;
                     [self endWithError:url_error(code, self.currentRequest.URL, nil)];
                 }
             }];
    }];
    return NO;
}
- (BOOL)takeData:(NSData *)data {
    if (handler) {
        if (!received) received = [NSMutableData data];
        [received appendData:data];
        return YES;
    }
    id delegate = [self delegateFor:@selector(URLSession:dataTask:didReceiveData:)];
    if (!delegate) return YES;
    return [self tell:^{
        [delegate URLSession:self->session dataTask:self didReceiveData:data];
    }];
}
- (void)giveResult:(NSError *)error {
    URLSessionHandler give = handler;
    if (give) give(error ? nil : received ?: [NSData data], self.response, error);
}
@end
@implementation NSURLSessionUploadTask
@end

@implementation NSURLSessionDownloadTask {
    NSString *path; // of the file with what came so far
    int file;
}
- (instancetype)initWithRequest:(NSURLRequest *)request session:(NSURLSession *)owner identifier:(NSUInteger)identifier {
    if ((self = [super initWithRequest:request session:owner identifier:identifier])) file = -1;
    return self;
}
- (void)dealloc {
    [self dropFile];
}
- (void)dropFile {
    if (file >= 0) close(file);
    if (path) unlink(path.fileSystemRepresentation);
    file = -1;
    path = nil;
}
- (BOOL)makeFile {
    if (path) return YES;
    char name[1024];
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CFNetworkDownload_XXXXXX"];
    if (strlcpy(name, pattern.fileSystemRepresentation, sizeof name) >= sizeof name || (file = mkstemp(name)) < 0) return NO;
    path = @(name);
    return YES;
}
- (BOOL)takeData:(NSData *)data {
    BOOL has_file = [self makeFile];
    if (!has_file || !idunn_write(file, data.bytes, data.length)) {
        [self endWithError:url_error(has_file ? CANNOT_WRITE : CANNOT_CREATE_FILE, self.currentRequest.URL, @(strerror(errno)))];
        return NO;
    }
    long long size = (long long)data.length, written = self.countOfBytesReceived;
    long long expected = self.countOfBytesExpectedToReceive;
    id delegate = handler ? nil : [self delegateFor:@selector(URLSession:
                                                              downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:)];
    if (!delegate) return YES;
    return [self tell:^{
        [delegate URLSession:self->session
                         downloadTask:self
                         didWriteData:size
                    totalBytesWritten:written
            totalBytesExpectedToWrite:expected];
    }];
}
// The file is gone when the program's code returns.
- (void)giveResult:(NSError *)error {
    if (!error && ![self makeFile]) error = url_error(CANNOT_CREATE_FILE, self.currentRequest.URL, @(strerror(errno)));
    NSURL *location = error ? nil : [NSURL fileURLWithPath:path isDirectory:NO];
    if (file >= 0) close(file);
    file = -1;
    URLDownloadHandler give = handler;
    if (give) {
        give(location, self.response, error);
    } else if (location) {
        [[self delegateFor:@selector(URLSession:downloadTask:didFinishDownloadingToURL:)] URLSession:session
                                                                                        downloadTask:self
                                                                           didFinishDownloadingToURL:location];
    }
    [self dropFile];
}
// Nothing can go on later, for which the documentation has nil.
- (void)cancelByProducingResumeData:(void (^)(NSData *))give {
    [self cancel];
    if (!give) return;
    [session.delegateQueue addOperationWithBlock:^{
        give(nil);
    }];
}
@end

// ---- Sessions ----

@implementation NSURLSession
+ (NSURLSession *)sharedSession {
    static NSURLSession *shared;
    @synchronized([NSURLSession class]) {
        if (shared) return shared;
        shared = [self sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
        shared->is_shared = YES;
        return shared;
    }
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
    return [self sessionWithConfiguration:configuration delegate:nil delegateQueue:nil];
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  delegate:(id)delegate
                             delegateQueue:(NSOperationQueue *)queue {
    NSURLSession *new = [self new];
    new->settings = [configuration copy] ?: [NSURLSessionConfiguration defaultSessionConfiguration];
    new->_delegate = delegate;
    new->_delegateQueue = queue;
    if (!queue) {
        new->_delegateQueue = [NSOperationQueue new];
        new->_delegateQueue.maxConcurrentOperationCount = 1;
        new->_delegateQueue.name = @"NSURLSession";
    }
    new->tasks = [NSMutableDictionary dictionary];
    return new;
}
- (void)dealloc {
    if (host) call_host(END_SESSION, host, 0, 0);
}
- (NSURLSessionConfiguration *)configuration {
    return [settings copy];
}

- (id)add:(Class)class request:(NSURLRequest *)request handler:(id)handler {
    NSURLSessionTask *task;
    @synchronized(self) {
        if (is_ending) {
            [NSException raise:NSGenericException format:@"Task created in a session that has been invalidated"];
        }
        task = [[class alloc] initWithRequest:request session:self identifier:++last_identifier];
        task->handler = [handler copy];
        tasks[@(task.taskIdentifier)] = task;
    }
    if ([_delegate respondsToSelector:@selector(URLSession:didCreateTask:)]) {
        [_delegateQueue addOperationWithBlock:^{
            [self->_delegate URLSession:self didCreateTask:task];
        }];
    }
    return task;
}
- (void)forget:(NSURLSessionTask *)task {
    @synchronized(self) {
        [tasks removeObjectForKey:@(task.taskIdentifier)];
    }
    [self endIfDone];
}
// After the last task of a session that takes no more.
- (void)endIfDone {
    unsigned long number;
    @synchronized(self) {
        if (!is_ending || is_over || tasks.count) return;
        is_over = YES;
        number = host;
        host = 0;
    }
    if (number) call_host(END_SESSION, number, 0, 0);
    [_delegateQueue addOperationWithBlock:^{
        id delegate = self->_delegate;
        if ([delegate respondsToSelector:@selector(URLSession:didBecomeInvalidWithError:)]) {
            [delegate URLSession:self didBecomeInvalidWithError:nil];
        }
        self->_delegate = nil;
    }];
}
- (void)finishTasksAndInvalidate {
    if (is_shared) return;
    @synchronized(self) {
        is_ending = YES;
    }
    [self endIfDone];
}
- (void)invalidateAndCancel {
    if (is_shared) return;
    NSArray *all;
    @synchronized(self) {
        is_ending = YES;
        all = tasks.allValues;
    }
    for (NSURLSessionTask *task in all) [task cancel];
    [self endIfDone];
}
- (void)resetWithCompletionHandler:(void (^)(void))handler {
    for (NSHTTPCookie *cookie in settings.HTTPCookieStorage.cookies) [settings.HTTPCookieStorage deleteCookie:cookie];
    [settings.URLCache removeAllCachedResponses];
    [_delegateQueue addOperationWithBlock:handler];
}
- (void)flushWithCompletionHandler:(void (^)(void))handler {
    [_delegateQueue addOperationWithBlock:handler];
}
- (void)getAllTasksWithCompletionHandler:(void (^)(NSArray *))handler {
    NSArray *all;
    @synchronized(self) {
        all = tasks.allValues;
    }
    [_delegateQueue addOperationWithBlock:^{
        handler(all);
    }];
}
- (void)getTasksWithCompletionHandler:(void (^)(NSArray *, NSArray *, NSArray *))handler {
    [self getAllTasksWithCompletionHandler:^(NSArray *all) {
        NSMutableArray *data = [NSMutableArray array], *upload = [NSMutableArray array], *download = [NSMutableArray array];
        for (id task in all) {
            [[task isKindOfClass:[NSURLSessionDownloadTask class]] ? download
             : [task isKindOfClass:[NSURLSessionUploadTask class]] ? upload
                                                                   : data addObject:task];
        }
        handler(data, upload, download);
    }];
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    return [self dataTaskWithRequest:request completionHandler:nil];
}
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url {
    return [self dataTaskWithRequest:[NSURLRequest requestWithURL:url]];
}
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(URLSessionHandler)handler {
    return [self add:[NSURLSessionDataTask class] request:request handler:handler];
}
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(URLSessionHandler)handler {
    return [self dataTaskWithRequest:[NSURLRequest requestWithURL:url] completionHandler:handler];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromFile:(NSURL *)file {
    return [self uploadTaskWithRequest:request fromFile:file completionHandler:nil];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data {
    return [self uploadTaskWithRequest:request fromData:data completionHandler:nil];
}
- (NSURLSessionUploadTask *)uploadTaskWithStreamedRequest:(NSURLRequest *)request {
    NSURLSessionTask *task = [self add:[NSURLSessionUploadTask class] request:request handler:nil];
    task->wants_stream = YES;
    return (NSURLSessionUploadTask *)task;
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)file
                                completionHandler:(URLSessionHandler)handler {
    NSURLSessionTask *task = [self add:[NSURLSessionUploadTask class] request:request handler:handler];
    task->body_file = [file copy];
    return (NSURLSessionUploadTask *)task;
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)data
                                completionHandler:(URLSessionHandler)handler {
    NSURLSessionTask *task = [self add:[NSURLSessionUploadTask class] request:request handler:handler];
    task->body = [data copy];
    return (NSURLSessionUploadTask *)task;
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request {
    return [self downloadTaskWithRequest:request completionHandler:nil];
}
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url {
    return [self downloadTaskWithRequest:[NSURLRequest requestWithURL:url]];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request completionHandler:(URLDownloadHandler)handler {
    return [self add:[NSURLSessionDownloadTask class] request:request handler:handler];
}
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url completionHandler:(URLDownloadHandler)handler {
    return [self downloadTaskWithRequest:[NSURLRequest requestWithURL:url] completionHandler:handler];
}
@end

// ---- The older way ----

@implementation NSURLConnection
+ (BOOL)canHandleRequest:(NSURLRequest *)request {
    return [@[ @"http", @"https", @"file", @"data" ] containsObject:request.URL.scheme.lowercaseString ?: @""];
}
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error {
    id done = dispatch_semaphore_create(0);
    __block NSData *result;
    __block NSURLResponse *answer;
    __block NSError *problem;
    // The queue of the shared session could be the one that waits here.
    static NSURLSession *session;
    @synchronized([NSURLConnection class]) {
        if (!session) {
            session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
            session.delegateQueue.maxConcurrentOperationCount = -1;
        }
    }
    [[session dataTaskWithRequest:request
                completionHandler:^(NSData *data, NSURLResponse *from, NSError *failure) {
                    result = data;
                    answer = from;
                    problem = failure;
                    dispatch_semaphore_signal(done);
                }] resume];
    dispatch_semaphore_wait(done, ~0ull);
    if (response) *response = answer;
    if (error) *error = problem;
    return result;
}
+ (void)sendAsynchronousRequest:(NSURLRequest *)request
                          queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler {
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
                                     completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                                         [queue addOperationWithBlock:^{
                                             handler(response, data, error);
                                         }];
                                     }] resume];
}
@end
