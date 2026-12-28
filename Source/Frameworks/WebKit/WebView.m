// WKWebView without a browser behind it: programs can make one and ask who it is, but every page
// fails to load, as without a network. It is a clean-room implementation: the names and the
// behavior come from Apple's documentation, and the user agent from WebKit's published source.
#include "../AppKit/AppKit.h"

EXPORT @interface WKWebsiteDataStore : NSObject
@property(readonly, getter=isPersistent) BOOL persistent;
@end
@implementation WKWebsiteDataStore
+ (WKWebsiteDataStore *)defaultDataStore {
    static WKWebsiteDataStore *store;
    if (!store) {
        store = [self new];
        store->_persistent = YES;
    }
    return store;
}
+ (WKWebsiteDataStore *)nonPersistentDataStore {
    return [self new];
}
@end

EXPORT @interface WKWebViewConfiguration : NSObject <NSCopying>
@property(copy) NSString *applicationNameForUserAgent;
@property(strong) WKWebsiteDataStore *websiteDataStore;
@end
@implementation WKWebViewConfiguration
- (instancetype)init {
    if ((self = [super init])) _websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    return self;
}
- (id)copyWithZone:(void *)zone {
    WKWebViewConfiguration *copy = [[self class] new];
    copy.applicationNameForUserAgent = _applicationNameForUserAgent;
    copy.websiteDataStore = _websiteDataStore;
    return copy;
}
@end

// The number is that in objc2-foundation's NSURLError.rs.
enum { NSURLErrorNotConnectedToInternet = -1009 };

@class WKWebView;
EXPORT @interface WKNavigation : NSObject
@end
@implementation WKNavigation
@end
@protocol WKNavigationDelegate <NSObject>
@optional
- (void)webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error;
@end

EXPORT @interface WKWebView : NSView
@property(readonly, copy) WKWebViewConfiguration *configuration;
@property(copy) NSString *customUserAgent;
@property(weak) id<WKNavigationDelegate> navigationDelegate;
@property(weak) id UIDelegate;
@property(readonly, copy) NSURL *URL;
@property(readonly, copy) NSString *title;
@property(readonly, getter=isLoading) BOOL loading;
@property(readonly) double estimatedProgress;
@property(readonly) BOOL canGoBack, canGoForward;
- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration;
@end
@implementation WKWebView
- (instancetype)initWithFrame:(NSRect)frame {
    return [self initWithFrame:frame configuration:[WKWebViewConfiguration new]];
}
- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration {
    if ((self = [super initWithFrame:frame])) _configuration = [configuration copy];
    return self;
}
// Programs read it with valueForKey:@"userAgent". The text is that of WebKit's
// UserAgentMac.mm, which is the same for every version of macOS.
- (NSString *)_userAgent {
    if (_customUserAgent.length) return _customUserAgent;
    NSString *name = _configuration.applicationNameForUserAgent;
    NSString *agent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)";
    return name.length ? [NSString stringWithFormat:@"%@ %@", agent, name] : agent;
}
- (WKNavigation *)loadRequest:(NSURLRequest *)request {
    WKNavigation *navigation = [WKNavigation new];
    _URL = [request.URL copy];
    _loading = YES;
    NSLog(@"Idunn has no browser to show web pages");
    [self performSelector:@selector(fail:) withObject:navigation afterDelay:0];
    return navigation;
}
- (void)fail:(WKNavigation *)navigation {
    _loading = NO;
    id<WKNavigationDelegate> delegate = _navigationDelegate;
    if ([delegate respondsToSelector:@selector(webView:didStartProvisionalNavigation:)]) [delegate webView:self didStartProvisionalNavigation:navigation];
    if (![delegate respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)]) return;
    NSDictionary *info = _URL ? @{NSURLErrorFailingURLErrorKey : _URL} : @{};
    NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:info];
    [delegate webView:self didFailProvisionalNavigation:navigation withError:error];
}
- (void)stopLoading {
    _loading = NO;
}
@end
