// Signing in fails as Apple's pages describe it. Returns 42, or 1 after printing the line
// of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

extern NSString *const ASAuthorizationErrorDomain, *const ASAuthorizationScopeFullName, *const ASAuthorizationScopeEmail;
@interface ASAuthorizationAppleIDRequest : NSObject <NSCopying>
@property(readonly) id provider;
@property(copy) NSArray *requestedScopes;
@property(copy) NSString *nonce, *user;
@end
@interface ASAuthorizationAppleIDProvider : NSObject
- (ASAuthorizationAppleIDRequest *)createRequest;
- (void)getCredentialStateForUserID:(NSString *)user completion:(void (^)(NSInteger state, NSError *error))completion;
@end
@interface ASAuthorizationController : NSObject
- (instancetype)initWithAuthorizationRequests:(NSArray *)requests;
@property(readonly, copy) NSArray *authorizationRequests;
@property(weak) id delegate, presentationContextProvider;
- (void)performRequests;
@end
@interface ASWebAuthenticationSession : NSObject
- (instancetype)initWithURL:(NSURL *)url callbackURLScheme:(NSString *)scheme completionHandler:(void (^)(NSURL *url, NSError *error))handler;
- (BOOL)start;
@end

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__

@interface Delegate : NSObject {
    @public
    int errors;
    BOOL is_right;
}
@end
@implementation Delegate
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error {
    errors++;
    is_right = controller.authorizationRequests.count == 1 && [NSThread isMainThread] && [error.domain isEqual:ASAuthorizationErrorDomain] && error.code == 1004;
}
- (void)authorizationController:(id)controller didCompleteWithAuthorization:(id)authorization { errors = 100; }
@end

static int check(void) {
    ASAuthorizationAppleIDProvider *provider = [ASAuthorizationAppleIDProvider new];
    ASAuthorizationAppleIDRequest *request = [provider createRequest];
    request.requestedScopes = @[ ASAuthorizationScopeFullName, ASAuthorizationScopeEmail ];
    request.nonce = @"n";
    request.user = @"u";
    ASAuthorizationAppleIDRequest *copy = [request copy];
    CHECK(copy != request && copy.provider == provider && copy.requestedScopes.count == 2 && [copy.nonce isEqual:@"n"] && [copy.user isEqual:@"u"]);

    Delegate *delegate = [Delegate new];
    __block NSInteger state = -1;
    @autoreleasepool {
        // Nobody else keeps the controller.
        ASAuthorizationController *controller = [[ASAuthorizationController alloc] initWithAuthorizationRequests:@[ request ]];
        controller.delegate = delegate;
        [controller performRequests];
    }
    CHECK(!delegate->errors); // only after the method has returned
    [provider getCredentialStateForUserID:@"u" completion:^(NSInteger found, NSError *error) { state = error ? -2 : found; }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while ((!delegate->errors || state == -1) && limit.timeIntervalSinceNow > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    CHECK(delegate->errors == 1 && delegate->is_right);
    CHECK(state == 2); // not found
    ASWebAuthenticationSession *session = [[ASWebAuthenticationSession alloc] initWithURL:[NSURL URLWithString:@"https://example.com"]
                                                                        callbackURLScheme:@"x"
                                                                        completionHandler:^(NSURL *url, NSError *error) {}];
    CHECK(session && ![session start]);
    return 0;
}

int main(void) {
    @autoreleasepool {
        int line = check();
        if (line) printf("line %d\n", line);
        return line ? 1 : 42;
    }
}
