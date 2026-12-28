// NSURLSession and what belongs to it. The first argument is the address of the server in
// Tests/URLSession.rs, and the second one an address where nobody listens. Expected results
// are from Apple's documentation, RFC 6265 and swift-corelibs-foundation.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
void exit(int code);
unsigned alarm(unsigned seconds);
id dispatch_semaphore_create(long value) __attribute__((ns_returns_retained));
long dispatch_semaphore_signal(id semaphore);
long dispatch_semaphore_wait(id semaphore, uint64_t when);
int usleep(unsigned time);
int access(const char *path, int mode);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
#define SAME(left, right)                                                                          \
    do {                                                                                           \
        id a = (left), b = (right);                                                                \
        if (a != b && ![a isEqual:b]) {                                                            \
            printf("line %d: %s is %s\n", __LINE__, #left, [[a description] UTF8String]);          \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

static NSString *server, *nobody;
static NSURL *at(NSString *path) { return [NSURL URLWithString:[server stringByAppendingString:path]]; }
static NSString *text_of(NSData *data) { return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]; }

// Waits for a data task with a handler.
struct result {
    NSString *text;
    NSHTTPURLResponse *response;
    NSError *error;
};
static struct result get(NSURLSession *session, NSURLRequest *request) {
    __block struct result result;
    id done = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
                                            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                                                // One by one: clang 23 does not retain what is in a literal here.
                                                result.text = data ? text_of(data) : nil;
                                                result.response = (id)response;
                                                result.error = error;
                                                CHECK(!data == !!error);
                                                dispatch_semaphore_signal(done);
                                            }];
    CHECK(task.state == NSURLSessionTaskStateSuspended);
    [task resume];
    dispatch_semaphore_wait(done, ~0ull);
    CHECK(task.state == NSURLSessionTaskStateCompleted);
    SAME(task.error, result.error);
    return result;
}
static struct result get_path(NSString *path) {
    return get([NSURLSession sharedSession], [NSURLRequest requestWithURL:at(path)]);
}

// Notes what it is told, with one line for each call.
@interface Delegate : NSObject {
    @public
    NSMutableArray *calls;
    NSMutableData *data;
    NSString *kept; // what was in a downloaded file
    NSURL *location;
    id done;
    NSError *error;
    BOOL refuses_redirection, cancels_response;
    NSString *password;
    long long sent, written;
    NSURLSessionTaskMetrics *metrics;
}
@end
@implementation Delegate
- (instancetype)init {
    if ((self = [super init])) {
        calls = [NSMutableArray array];
        data = [NSMutableData data];
        done = dispatch_semaphore_create(0);
    }
    return self;
}
- (void)note:(NSString *)call {
    // One at a time, in the session's queue
    CHECK([NSOperationQueue currentQueue].maxConcurrentOperationCount == 1);
    if (![calls.lastObject isEqual:call]) [calls addObject:call];
}
- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))handler {
    [self note:[NSString stringWithFormat:@"redirect %ld %@ %@", (long)response.statusCode, request.HTTPMethod, request.URL.path]];
    handler(refuses_redirection ? nil : request);
}
- (void)URLSession:(NSURLSession *)session
                   task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    SAME(space.authenticationMethod, NSURLAuthenticationMethodHTTPBasic);
    SAME(space.realm, @"the realm");
    [self note:[NSString stringWithFormat:@"challenge %ld", (long)challenge.previousFailureCount]];
    if (challenge.previousFailureCount > 1) {
        handler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
        return;
    }
    handler(NSURLSessionAuthChallengeUseCredential,
            [NSURLCredential credentialWithUser:@"me" password:password persistence:NSURLCredentialPersistenceNone]);
}
- (void)URLSession:(NSURLSession *)session
                        task:(NSURLSessionTask *)task
             didSendBodyData:(long long)size
              totalBytesSent:(long long)total
    totalBytesExpectedToSend:(long long)expected {
    [self note:@"sent"];
    sent += size;
    CHECK(sent == total && total <= expected);
}
- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    [self note:[NSString stringWithFormat:@"response %ld", (long)((NSHTTPURLResponse *)response).statusCode]];
    // Data waits for the answer, which can come later.
    [NSThread detachNewThreadWithBlock:^{
        usleep(20000);
        handler(self->cancels_response ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
    }];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionTask *)task didReceiveData:(NSData *)part {
    [self note:@"data"];
    [data appendData:part];
}
- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionTask *)task
                 didWriteData:(long long)size
            totalBytesWritten:(long long)total
    totalBytesExpectedToWrite:(long long)expected {
    [self note:@"written"];
    written += size;
    CHECK(written == total && expected == 3000000);
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionTask *)task didFinishDownloadingToURL:(NSURL *)url {
    [self note:@"file"];
    location = url;
    data = [NSMutableData dataWithContentsOfURL:url];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)from {
    metrics = from;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)from {
    [self note:from ? [NSString stringWithFormat:@"error %ld", (long)from.code] : @"end"];
    CHECK(task.state == NSURLSessionTaskStateCompleted);
    error = from;
    dispatch_semaphore_signal(done);
}
- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)from {
    [self note:@"invalid"];
    dispatch_semaphore_signal(done);
}
- (NSString *)run:(NSURLSessionTask *)task {
    [task resume];
    dispatch_semaphore_wait(done, ~0ull);
    return [calls componentsJoinedByString:@", "];
}
@end
static NSURLSession *session_with(Delegate *delegate) {
    return [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]
                                         delegate:delegate
                                    delegateQueue:nil];
}

static void gets(void) {
    struct result result = get_path(@"/hello?a=b%20c#part");
    SAME(result.text, @"GET /hello?a=b%20c");
    CHECK(!result.error && result.response.statusCode == 200 && result.response.expectedContentLength == 18);
    SAME(result.response.MIMEType, @"text/plain");
    SAME(result.response.textEncodingName, @"utf-8");
    SAME(result.response.URL, at(@"/hello?a=b%20c#part"));
    // The usual form of the name, and finding it in any other.
    NSDictionary *headers = result.response.allHeaderFields;
    CHECK([headers.allKeys containsObject:@"Content-Type"] && [headers.allKeys containsObject:@"x-Own"]);
    SAME(headers[@"CONTENT-TYPE"], @"Text/Plain; charset=\"UTF-8\"");
    SAME([result.response valueForHTTPHeaderField:@"X-OWN"], @"1, 2");
    SAME(result.response.suggestedFilename, @"hello");
    SAME(get_path(@"/file").response.suggestedFilename, @"a_b.txt");
    result = get_path(@"/missing");
    CHECK(!result.error && result.response.statusCode == 404);
    SAME(result.text, @"nothing");
    SAME([NSHTTPURLResponse localizedStringForStatusCode:404].lowercaseString, @"not found");
    // Compressed, whose length says nothing
    result = get_path(@"/gzip");
    SAME(result.text, @"unpacked");
    CHECK(result.response.expectedContentLength == NSURLResponseUnknownLength);
    // Without a length, in chunks
    result = get_path(@"/chunks");
    SAME(result.text, @"one two");
    CHECK(result.response.expectedContentLength == NSURLResponseUnknownLength);
}

static void sends(void) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:at(@"/echo")];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [@"a=1" dataUsingEncoding:NSUTF8StringEncoding];
    [request setValue:@"mine" forHTTPHeaderField:@"X-Mine"];
    NSURLSessionConfiguration *settings = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    settings.HTTPAdditionalHeaders = @{@"x-mine" : @"session", @"X-Session" : @"yes"};
    NSURLSession *session = [NSURLSession sessionWithConfiguration:settings];
    // Changes after this do not count.
    settings.HTTPAdditionalHeaders = nil;
    NSString *text = get(session, request).text;
    CHECK([text hasPrefix:@"POST /echo\n"] && [text hasSuffix:@"\n\na=1"]);
    CHECK([text containsString:@"\nx-mine: mine\n"] && ![text containsString:@"session\n"]);
    CHECK([text containsString:@"\nx-session: yes\n"] && [text containsString:@"\ncontent-length: 3\n"]);
    CHECK([text containsString:@"\ncontent-type: application/x-www-form-urlencoded\n"]);
    CHECK(![text containsString:@"\nexpect:"] && [text containsString:@" CFNetwork Darwin/2"]);
    request.HTTPBody = nil;
    CHECK([get(session, request).text containsString:@"\ncontent-length: 0\n"]);
    request.HTTPBodyStream = [NSInputStream inputStreamWithData:[@"from a stream" dataUsingEncoding:NSUTF8StringEncoding]];
    CHECK([get(session, request).text hasSuffix:@"\n\nfrom a stream"]);
    request = [NSMutableURLRequest requestWithURL:at(@"/hello")];
    request.HTTPMethod = @"HEAD";
    struct result result = get(session, request);
    CHECK(result.text.length == 0 && !result.error && result.response.statusCode == 200);
    request.HTTPMethod = @"DELETE";
    SAME(get(session, request).text, @"DELETE /hello");

    // Uploads, and what the delegate hears
    NSMutableData *many = [NSMutableData dataWithLength:2000000];
    memset(many.mutableBytes, 'x', many.length);
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    CHECK([many writeToFile:path options:0 error:NULL]);
    for (int from_file = 0; from_file < 2; from_file++) {
        Delegate *delegate = [Delegate new];
        request = [NSMutableURLRequest requestWithURL:at(@"/count")];
        request.HTTPMethod = @"PUT";
        NSURLSession *with_delegate = session_with(delegate);
        NSURLSessionTask *task = from_file ? [with_delegate uploadTaskWithRequest:request fromFile:[NSURL fileURLWithPath:path]]
                                           : [with_delegate uploadTaskWithRequest:request fromData:many];
        SAME([delegate run:task], @"sent, response 200, data, end");
        SAME(text_of(delegate->data), @"PUT 2000000");
        CHECK(delegate->sent == 2000000 && task.countOfBytesSent == 2000000 && task.countOfBytesExpectedToSend == 2000000);
        CHECK(delegate->metrics.redirectCount == 0 && delegate->metrics.taskInterval.duration > 0);
        SAME([delegate->metrics.transactionMetrics[0] response], task.response);
        [with_delegate finishTasksAndInvalidate];
        dispatch_semaphore_wait(delegate->done, ~0ull);
        SAME(delegate->calls.lastObject, @"invalid");
        // The session lets go of its delegate after that call.
        [with_delegate.delegateQueue waitUntilAllOperationsAreFinished];
        CHECK(!with_delegate.delegate);
        @try {
            [with_delegate dataTaskWithURL:at(@"/hello")];
            CHECK(0);
        } @catch (NSException *exception) {
            SAME(exception.name, NSGenericException);
        }
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
}

static void redirects(void) {
    struct result result = get_path(@"/redirect/302");
    SAME(result.text, @"GET /hello");
    SAME(result.response.URL, at(@"/hello"));
    // A POST becomes a GET, except for 307 and 308.
    static const struct {
        int status;
        const char *method, *text;
    } METHODS[] = {{301, "POST", "GET"}, {302, "POST", "GET"}, {303, "PUT", "GET"}, {302, "PUT", "PUT"}, {307, "POST", "POST"}, {308, "POST", "POST"}};
    for (int i = 0; i < 6; i++) {
        NSMutableURLRequest *request =
            [NSMutableURLRequest requestWithURL:at([NSString stringWithFormat:@"/redirect/%d/echo", METHODS[i].status])];
        request.HTTPMethod = @(METHODS[i].method);
        request.HTTPBody = [@"body" dataUsingEncoding:NSUTF8StringEncoding];
        [request setValue:@"secret" forHTTPHeaderField:@"Authorization"];
        NSString *text = get([NSURLSession sharedSession], request).text;
        BOOL keeps = strcmp(METHODS[i].text, "GET") != 0;
        CHECK([text hasPrefix:[NSString stringWithFormat:@"%s /echo\n", METHODS[i].text]] && [text hasSuffix:@"body"] == keeps);
        CHECK([text containsString:@"\nauthorization: secret\n"]);
    }
    result = get_path(@"/loop");
    CHECK(result.error.code == -1007);
    // Another server does not get the password, nor does one behind another port.
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:at(@"/elsewhere")];
    [request setValue:@"secret" forHTTPHeaderField:@"Authorization"];
    result = get([NSURLSession sharedSession], request);
    CHECK([result.text hasPrefix:@"GET /echo\n"] && ![result.text containsString:@"secret"]);
    request.URL = at(@"/port");
    result = get([NSURLSession sharedSession], request);
    CHECK([result.text hasPrefix:@"GET /echo\n"] && ![result.text containsString:@"secret"]);

    Delegate *delegate = [Delegate new];
    NSURLSession *session = session_with(delegate);
    NSURLSessionTask *task = [session dataTaskWithURL:at(@"/redirect/302")];
    SAME([delegate run:task], @"redirect 302 GET /hello, response 200, data, end");
    SAME(task.originalRequest.URL, at(@"/redirect/302"));
    SAME(task.currentRequest.URL, at(@"/hello"));
    CHECK(delegate->metrics.redirectCount == 1);
    delegate = [Delegate new];
    delegate->refuses_redirection = YES;
    SAME([delegate run:[session_with(delegate) dataTaskWithURL:at(@"/redirect/302")]],
         @"redirect 302 GET /hello, response 302, data, end");
    SAME(text_of(delegate->data), @"moved");
}

static void has_cookies(void) {
    NSURLSessionConfiguration *settings = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:settings];
    get(session, [NSURLRequest requestWithURL:at(@"/cookies/set")]);
    NSArray *cookies = settings.HTTPCookieStorage.cookies;
    CHECK(cookies.count == 3);
    NSMutableDictionary *by_name = [NSMutableDictionary dictionary];
    for (NSHTTPCookie *cookie in cookies) by_name[cookie.name] = cookie;
    NSHTTPCookie *one = by_name[@"one"], *two = by_name[@"two"];
    SAME(one.value, @"1");
    SAME(one.path, @"/");
    SAME(one.domain, @"127.0.0.1");
    SAME(one.expiresDate, [NSDate dateWithTimeIntervalSince1970:4102444800]); // 2100
    CHECK(!one.isSessionOnly && one.isHTTPOnly && !one.isSecure && two.isSessionOnly);
    SAME(two.path, @"/cookies"); // of the page
    // Not the one for TLS, and the longer path first
    SAME(get(session, [NSURLRequest requestWithURL:at(@"/cookies/show")]).text, @"two=a=b; one=1");
    SAME(get(session, [NSURLRequest requestWithURL:at(@"/show")]).text, @"one=1");
    // A redirection sets one too, and a date in the past takes it away.
    get(session, [NSURLRequest requestWithURL:at(@"/cookies/remove")]);
    SAME(get(session, [NSURLRequest requestWithURL:at(@"/show")]).text, @"");
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:at(@"/cookies/show")];
    request.HTTPShouldHandleCookies = NO;
    SAME(get(session, request).text, @"");
    CHECK([NSHTTPCookieStorage sharedHTTPCookieStorage].cookies.count == 0);

    NSURL *page = [NSURL URLWithString:@"https://www.example.com/a/b"];
    NSString *joined = @"x=1; Domain=example.com; Path=/; Expires=Wed, 01 Jan 2100 00:00:00 GMT, y=2; Path=/a; Secure, z=3; Domain=.com, w=4; Domain=other.com";
    cookies = [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie" : joined} forURL:page];
    CHECK(cookies.count == 2);
    SAME([cookies[0] domain], @".example.com");
    SAME([cookies[0] expiresDate], [NSDate dateWithTimeIntervalSince1970:4102444800]);
    CHECK([cookies[1] isSecure]);
    SAME([NSHTTPCookie requestHeaderFieldsWithCookies:cookies], @{@"Cookie" : @"x=1; y=2"});
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage new];
    [storage setCookies:cookies forURL:page mainDocumentURL:nil];
    CHECK([storage cookiesForURL:page].count == 2);
    CHECK([storage cookiesForURL:[NSURL URLWithString:@"http://example.com/a"]].count == 1);
    CHECK([storage cookiesForURL:[NSURL URLWithString:@"https://example.com/ab"]].count == 1);
    CHECK([storage cookiesForURL:[NSURL URLWithString:@"https://badexample.com/a"]].count == 0);
    storage.cookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    [storage setCookie:[NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName : @"n", NSHTTPCookieValue : @"v", NSHTTPCookiePath : @"/", NSHTTPCookieDomain : @"a.b"}]];
    CHECK(storage.cookies.count == 2);
    CHECK(![NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName : @"n", NSHTTPCookieValue : @"v", NSHTTPCookiePath : @"/"}]);
}

static void downloads(void) {
    Delegate *delegate = [Delegate new];
    NSURLSession *session = session_with(delegate);
    SAME([delegate run:[session downloadTaskWithURL:at(@"/big")]], @"written, file, end");
    CHECK(delegate->written == 3000000 && delegate->data.length == 3000000);
    const unsigned char *bytes = delegate->data.bytes;
    for (int i = 0; i < 3000000; i++) CHECK(bytes[i] == (unsigned char)(i % 251));
    CHECK(access(delegate->location.path.UTF8String, 0) != 0);

    __block NSURL *moved;
    id done = dispatch_semaphore_create(0);
    [[[NSURLSession sharedSession] downloadTaskWithURL:at(@"/hello")
                                     completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
                                         CHECK(location.fileURL && !error);
                                         SAME(text_of([NSData dataWithContentsOfURL:location]), @"GET /hello");
                                         moved = [location URLByAppendingPathExtension:@"moved"];
                                         CHECK([[NSFileManager defaultManager] moveItemAtURL:location toURL:moved error:NULL]);
                                         dispatch_semaphore_signal(done);
                                     }] resume];
    dispatch_semaphore_wait(done, ~0ull);
    CHECK([[NSFileManager defaultManager] removeItemAtURL:moved error:NULL]);

    // Plain loading
    SAME([NSString stringWithContentsOfURL:at(@"/hello") encoding:NSUTF8StringEncoding error:NULL], @"GET /hello");
    NSError *error;
    CHECK(![NSData dataWithContentsOfURL:at(@"/missing") options:0 error:&error] && error.code == NSFileReadUnknownError);
    NSHTTPURLResponse *response;
    NSData *data = [NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:at(@"/hello")]
                                         returningResponse:(NSURLResponse **)&response
                                                     error:&error];
    CHECK(data.length == 10 && response.statusCode == 200 && !error);
}

static void asks_for_passwords(void) {
    Delegate *delegate = [Delegate new];
    delegate->password = @"right";
    SAME([delegate run:[session_with(delegate) dataTaskWithURL:at(@"/password")]], @"challenge 0, response 200, data, end");
    SAME(text_of(delegate->data), @"welcome");
    delegate = [Delegate new];
    delegate->password = @"wrong";
    SAME([delegate run:[session_with(delegate) dataTaskWithURL:at(@"/password")]],
         @"challenge 0, challenge 1, challenge 2, response 401, data, end");
    CHECK(get_path(@"/password").response.statusCode == 401);
}

static void fails(void) {
    NSURLSession *shared = [NSURLSession sharedSession];
    struct result result = get(shared, [NSURLRequest requestWithURL:[NSURL URLWithString:nobody]]);
    SAME(result.error.domain, NSURLErrorDomain);
    CHECK(result.error.code == -1004 && !result.response);
    SAME(result.error.userInfo[NSURLErrorFailingURLStringErrorKey], nobody);
    SAME(result.error.localizedDescription, @"Could not connect to the server.");
    CHECK(get(shared, [NSURLRequest requestWithURL:[NSURL URLWithString:@"gopher://127.0.0.1/"]]).error.code == -1002);
    CHECK(get(shared, [NSURLRequest requestWithURL:[NSURL URLWithString:@"http:///path"]]).error.code == -1002);
    result = get_path(@"/cut"); // less than it promised
    CHECK(result.error.code == -1005 && !result.text);
    CHECK(get_path(@"/close").error.code == -1011); // no answer at all
    NSMutableURLRequest *slow = [NSMutableURLRequest requestWithURL:at(@"/slow") cachePolicy:0 timeoutInterval:1];
    CHECK(get(shared, slow).error.code == -1001);

    // Cancelling: before it begins, in the middle, and by the delegate
    Delegate *delegate = [Delegate new];
    NSURLSession *session = session_with(delegate);
    NSURLSessionTask *task = [session dataTaskWithURL:at(@"/hello")];
    [task cancel];
    CHECK(task.state >= NSURLSessionTaskStateCanceling);
    SAME([delegate run:task], @"error -999");
    delegate = [Delegate new];
    task = [session_with(delegate) dataTaskWithURL:at(@"/slow")];
    [task resume];
    while (!delegate->data.length) usleep(1000);
    [task cancel];
    [task cancel];
    dispatch_semaphore_wait(delegate->done, ~0ull);
    SAME([delegate->calls componentsJoinedByString:@", "], @"response 200, data, error -999");
    delegate = [Delegate new];
    delegate->cancels_response = YES;
    SAME([delegate run:[session_with(delegate) dataTaskWithURL:at(@"/big")]], @"response 200, error -999");

    // Everything in a session at once
    delegate = [Delegate new];
    session = session_with(delegate);
    for (int i = 0; i < 3; i++) [[session dataTaskWithURL:at(@"/slow")] resume];
    __block NSUInteger count;
    id counted = dispatch_semaphore_create(0);
    [session getAllTasksWithCompletionHandler:^(NSArray *tasks) {
        count = tasks.count;
        dispatch_semaphore_signal(counted);
    }];
    dispatch_semaphore_wait(counted, ~0ull);
    CHECK(count == 3);
    [session invalidateAndCancel];
    for (int i = 0; i < 4; i++) dispatch_semaphore_wait(delegate->done, ~0ull);
    SAME(delegate->calls.lastObject, @"invalid");
}

static void waits(void) {
    // A task that is suspended gets nothing more, and goes on afterwards.
    Delegate *delegate = [Delegate new];
    NSURLSessionTask *task = [session_with(delegate) dataTaskWithURL:at(@"/ticks")];
    [task resume];
    while (!delegate->data.length) usleep(1000);
    [task suspend];
    CHECK(task.state == NSURLSessionTaskStateSuspended);
    usleep(300000);
    NSUInteger size = delegate->data.length;
    usleep(400000);
    CHECK(delegate->data.length == size && size < 30);
    SAME([delegate run:task], @"response 200, data, end");
    CHECK(delegate->data.length == 30);

    // Many at once, over a few connections
    NSURLSession *session = session_with(nil);
    id done = dispatch_semaphore_create(0);
    __block int good = 0;
    for (int i = 0; i < 60; i++) {
        NSString *path = [NSString stringWithFormat:@"/hello/%d", i];
        [[session dataTaskWithURL:at(path)
                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                    good += [text_of(data) isEqual:[@"GET " stringByAppendingString:path]];
                    dispatch_semaphore_signal(done);
                }] resume];
    }
    for (int i = 0; i < 60; i++) dispatch_semaphore_wait(done, ~0ull);
    CHECK(good == 60);
}

static void loads_other_addresses(void) {
    NSURLSession *shared = [NSURLSession sharedSession];
    struct result result = get(shared, [NSURLRequest requestWithURL:[NSURL URLWithString:@"data:text/html;charset=utf-8,a%20b"]]);
    SAME(result.text, @"a b");
    SAME(result.response.MIMEType, @"text/html");
    SAME(result.response.textEncodingName, @"utf-8");
    SAME(get(shared, [NSURLRequest requestWithURL:[NSURL URLWithString:@"data:;base64,aGk="]]).text, @"hi");
    CHECK(get(shared, [NSURLRequest requestWithURL:[NSURL fileURLWithPath:@"/no/such/file"]]).error.code == -1100);
}

static void keeps_answers(void) {
    NSURLCache *cache = [[NSURLCache alloc] initWithMemoryCapacity:10 diskCapacity:0 diskPath:nil];
    NSURLResponse *response = [[NSURLResponse alloc] initWithURL:at(@"/") MIMEType:nil expectedContentLength:6 textEncodingName:nil];
    NSData *data = [@"123456" dataUsingEncoding:NSUTF8StringEncoding];
    NSURLRequest *one = [NSURLRequest requestWithURL:at(@"/1")], *two = [NSURLRequest requestWithURL:at(@"/2")];
    [cache storeCachedResponse:[[NSCachedURLResponse alloc] initWithResponse:response data:data] forRequest:one];
    SAME([cache cachedResponseForRequest:one].data, data);
    // Only one of them fits.
    [cache storeCachedResponse:[[NSCachedURLResponse alloc] initWithResponse:response data:data] forRequest:two];
    CHECK(![cache cachedResponseForRequest:one] && [cache cachedResponseForRequest:two] && cache.currentMemoryUsage == 6);
    [cache removeAllCachedResponses];
    CHECK(![cache cachedResponseForRequest:two] && cache.currentMemoryUsage == 0);
    // A request can want what is stored, and nothing else.
    NSURLSessionConfiguration *settings = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    settings.URLCache = cache;
    NSURLRequest *stored = [NSURLRequest requestWithURL:at(@"/hello") cachePolicy:3 timeoutInterval:60];
    CHECK(get([NSURLSession sessionWithConfiguration:settings], stored).error.code == -1008);
    [cache storeCachedResponse:[[NSCachedURLResponse alloc] initWithResponse:response data:data] forRequest:stored];
    SAME(get([NSURLSession sessionWithConfiguration:settings], stored).text, @"123456");
}

int main(int count, char **arguments) {
    @autoreleasepool {
        CHECK(count == 3);
        alarm(50);
        server = @(arguments[1]);
        nobody = @(arguments[2]);
        gets();
        sends();
        redirects();
        has_cookies();
        downloads();
        asks_for_passwords();
        fails();
        waits();
        loads_other_addresses();
        keeps_answers();
    }
    return 42;
}
