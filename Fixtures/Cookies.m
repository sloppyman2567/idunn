// Cookies that stay, in the home folder that the test makes. That the shared storage keeps them, that each program has its
// own and that session cookies end with the program is from Apple's page of NSHTTPCookieStorage. The first argument says
// what to do. Returns 42, or 1 after printing the line of the failed check.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__

static NSURL *page(void) { return [NSURL URLWithString:@"https://www.example.com/a"]; }
static NSHTTPCookieStorage *shared(void) { return [NSHTTPCookieStorage sharedHTTPCookieStorage]; }
static void receive(NSString *line) {
    // As Roblox does it.
    NSArray *cookies = [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie" : line} forURL:page()];
    [shared() setCookies:cookies forURL:page() mainDocumentURL:nil];
}
static NSHTTPCookie *named(NSString *name) {
    for (NSHTTPCookie *cookie in shared().cookies) {
        if ([cookie.name isEqual:name]) return cookie;
    }
    return nil;
}

static int first(void) {
    CHECK(shared().cookies.count == 0);
    receive(@"token=one; Domain=example.com; Path=/; Expires=Fri, 01 Jan 2100 00:00:00 GMT; Secure; HttpOnly; SameSite=Lax");
    receive(@"token=two; Domain=example.com; Path=/; Expires=Fri, 01 Jan 2100 00:00:00 GMT; Secure; HttpOnly; SameSite=Lax");
    receive(@"age=1; Path=/; Max-Age=3600");
    receive(@"session=1; Path=/");
    receive(@"gone=1; Path=/; Max-Age=3600");
    receive(@"gone=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT");
    receive(@"deleted=1; Path=/; Max-Age=3600");
    [shared() deleteCookie:named(@"deleted")];
    receive(@"short=1; Path=/; Max-Age=1");
    CHECK(shared().cookies.count == 4);
    // These are not for the disk.
    [[NSURLSessionConfiguration ephemeralSessionConfiguration].HTTPCookieStorage setCookie:named(@"age")];
    NSHTTPCookieStorage *group = [NSHTTPCookieStorage sharedCookieStorageForGroupContainerIdentifier:@"group/one"];
    CHECK(group.cookies.count == 0);
    [group setCookie:named(@"age")];
    [NSThread sleepForTimeInterval:1.1];
    return 42;
}
static int second(void) {
    CHECK(shared().cookies.count == 2);
    NSHTTPCookie *token = named(@"token"), *age = named(@"age");
    CHECK([token.value isEqual:@"two"] && [token.domain isEqual:@".example.com"] && [token.path isEqual:@"/"]);
    CHECK(token.isSecure && token.isHTTPOnly && !token.isSessionOnly && [token.sameSitePolicy isEqual:NSHTTPCookieSameSiteLax]);
    CHECK([token.expiresDate isEqual:[NSDate dateWithTimeIntervalSince1970:4102444800]]);
    CHECK([shared() cookiesForURL:page()].count == 2);
    // The age still counts from the first run.
    CHECK(age.expiresDate.timeIntervalSinceNow < 3599 && age.expiresDate.timeIntervalSinceNow > 3000);
    CHECK([NSHTTPCookieStorage sharedCookieStorageForGroupContainerIdentifier:@"group/one"].cookies.count == 1);
    // Those of the first run are older than this.
    NSDate *now = [NSDate date];
    receive(@"new=1; Path=/; Max-Age=3600");
    [shared() removeCookiesSinceDate:now];
    CHECK(shared().cookies.count == 2);
    return 42;
}
// Two copies of the program at once.
static int add(NSString *name) {
    for (int i = 0; i < 30; i++) receive([NSString stringWithFormat:@"%@%d=1; Path=/; Max-Age=3600", name, i]);
    return 42;
}
static int count(void) {
    CHECK(shared().cookies.count == 62);
    [shared() removeCookiesSinceDate:[NSDate distantPast]];
    CHECK(shared().cookies.count == 0);
    return 42;
}
static int none(void) {
    CHECK(shared().cookies.count == 0);
    receive(@"new=1; Path=/; Max-Age=3600");
    CHECK(shared().cookies.count == 1);
    return 42;
}

int main(int size, const char **arguments) {
    @autoreleasepool {
        NSString *what = size > 1 ? @(arguments[1]) : @"";
        const int line = [what isEqual:@"first"] ? first() : [what isEqual:@"second"] ? second() : [what isEqual:@"count"] ? count() : [what isEqual:@"none"] ? none() : add(what);
        if (line == 42) return 42;
        printf("line %d\n", line);
        return 1;
    }
}
