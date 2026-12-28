// Signing in with an Apple account, a saved password or a web page. Idunn has none of
// them, so every attempt ends in the way that Apple documents for one that fails. It is a
// clean-room implementation: names and behavior come from Apple's public documentation,
// and the numbers from the openly licensed .NET bindings (authenticationservices.cs in
// dotnet/macios).
#include "../Foundation/Foundation.h"

void dispatch_async(id queue, void (^block)(void));
extern char _dispatch_main_q[];

typedef enum : NSInteger { ASAuthorizationErrorFailed = 1004 } ASAuthorizationError;
typedef enum : NSInteger {
    ASAuthorizationAppleIDProviderCredentialNotFound = 2
} ASAuthorizationAppleIDProviderCredentialState;

// The words are those that programs on Apple's systems have shown.
EXPORT NSString *const ASAuthorizationErrorDomain = @"com.apple.AuthenticationServices.AuthorizationError";
// Programs only hand these on. Their values are ours.
EXPORT NSString *const ASAuthorizationScopeFullName = @"ASAuthorizationScopeFullName";
EXPORT NSString *const ASAuthorizationScopeEmail = @"ASAuthorizationScopeEmail";
EXPORT NSString *const ASAuthorizationOperationImplicit = @"ASAuthorizationOperationImplicit";
EXPORT NSString *const ASAuthorizationOperationLogin = @"ASAuthorizationOperationLogin";
EXPORT NSString *const ASAuthorizationOperationRefresh = @"ASAuthorizationOperationRefresh";
EXPORT NSString *const ASAuthorizationOperationLogout = @"ASAuthorizationOperationLogout";
EXPORT NSString *const ASAuthorizationAppleIDProviderCredentialRevokedNotification = @"ASAuthorizationAppleIDProviderCredentialRevokedNotification";

// ---- Requests, and what makes them ----

EXPORT @interface ASAuthorizationRequest : NSObject <NSCopying>
@property(readonly, retain) id provider;
- (instancetype)initWithProvider:(id)provider;
@end
@implementation ASAuthorizationRequest
- (instancetype)initWithProvider:(id)provider {
    if ((self = [super init])) _provider = provider;
    return self;
}
- (id)copyWithZone:(void *)zone { return [[[self class] alloc] initWithProvider:_provider]; }
@end

EXPORT @interface ASAuthorizationOpenIDRequest : ASAuthorizationRequest
@property(copy) NSArray *requestedScopes;
@property(copy) NSString *requestedOperation, *state, *nonce;
@end
@implementation ASAuthorizationOpenIDRequest
- (instancetype)initWithProvider:(id)provider {
    if ((self = [super initWithProvider:provider])) _requestedOperation = ASAuthorizationOperationImplicit;
    return self;
}
- (id)copyWithZone:(void *)zone {
    ASAuthorizationOpenIDRequest *copy = [super copyWithZone:zone];
    copy.requestedScopes = self.requestedScopes;
    copy.requestedOperation = self.requestedOperation;
    copy.state = self.state;
    copy.nonce = self.nonce;
    return copy;
}
@end

EXPORT @interface ASAuthorizationAppleIDRequest : ASAuthorizationOpenIDRequest
@property(copy) NSString *user;
@end
@implementation ASAuthorizationAppleIDRequest
- (id)copyWithZone:(void *)zone {
    ASAuthorizationAppleIDRequest *copy = [super copyWithZone:zone];
    copy.user = self.user;
    return copy;
}
@end
EXPORT @interface ASAuthorizationPasswordRequest : ASAuthorizationRequest
@end
@implementation ASAuthorizationPasswordRequest
@end

EXPORT @interface ASAuthorizationAppleIDProvider : NSObject
@end
@implementation ASAuthorizationAppleIDProvider
- (ASAuthorizationAppleIDRequest *)createRequest { return [[ASAuthorizationAppleIDRequest alloc] initWithProvider:self]; }
// Apple: "The user hasn't established a relationship with Sign in with Apple."
- (void)getCredentialStateForUserID:(NSString *)user
                         completion:(void (^)(ASAuthorizationAppleIDProviderCredentialState state, NSError *error))completion {
    dispatch_async((__bridge id)(void *)_dispatch_main_q, ^{ completion(ASAuthorizationAppleIDProviderCredentialNotFound, nil); });
}
@end
EXPORT @interface ASAuthorizationPasswordProvider : NSObject
@end
@implementation ASAuthorizationPasswordProvider
- (ASAuthorizationPasswordRequest *)createRequest { return [[ASAuthorizationPasswordRequest alloc] initWithProvider:self]; }
@end

// ---- The attempt ----

@class ASAuthorizationController;
@protocol ASAuthorizationControllerDelegate <NSObject>
@optional
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error;
@end

EXPORT @interface ASAuthorizationController : NSObject
@property(readonly, copy) NSArray *authorizationRequests;
@property(weak) id<ASAuthorizationControllerDelegate> delegate;
@property(weak) id presentationContextProvider;
@end
@implementation ASAuthorizationController
- (instancetype)initWithAuthorizationRequests:(NSArray *)requests {
    if ((self = [super init])) _authorizationRequests = [requests copy];
    return self;
}
// The delegate hears of it after this has returned, and the controller lives until then.
- (void)performRequests {
    dispatch_async((__bridge id)(void *)_dispatch_main_q, ^{
        id<ASAuthorizationControllerDelegate> delegate = self.delegate;
        if (![delegate respondsToSelector:@selector(authorizationController:didCompleteWithError:)]) return;
        [delegate authorizationController:self
                     didCompleteWithError:[NSError errorWithDomain:ASAuthorizationErrorDomain code:ASAuthorizationErrorFailed userInfo:nil]];
    });
}
- (void)performRequestsWithOptions:(NSUInteger)options { [self performRequests]; }
- (void)performAutoFillAssistedRequests { [self performRequests]; }
- (void)cancel {} // no request is ever active
@end

// ---- Web pages ----

EXPORT @interface ASWebAuthenticationSession : NSObject
@property(weak) id presentationContextProvider;
@property BOOL prefersEphemeralWebBrowserSession;
@property(readonly) BOOL canStart;
@end
@implementation ASWebAuthenticationSession
- (instancetype)initWithURL:(NSURL *)url callbackURLScheme:(NSString *)scheme completionHandler:(void (^)(NSURL *url, NSError *error))handler {
    return [super init];
}
- (BOOL)canStart { return NO; }
- (BOOL)start { return NO; } // Apple: whether "the web authentication session started successfully"
- (void)cancel {}
@end
