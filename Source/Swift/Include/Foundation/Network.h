#pragma once
#include <Foundation/Files.h>
#include <Security/Security.h>
NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT MISSING NSString *const NSURLSessionDownloadTaskResumeData;

OBJC_EXPORT MISSING BRIDGED_TO("URLQueryItem") @interface NSURLQueryItem : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithName:(NSString *)name value:(nullable NSString *)value;
@property(readonly) NSString *name;
@property(nullable, readonly) NSString *value;
@end
OBJC_EXPORT MISSING BRIDGED_TO("URLComponents") @interface NSURLComponents : NSObject <NSCopying>
- (instancetype)init;
- (nullable instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
- (nullable instancetype)initWithString:(NSString *)text;
@property(nullable, readonly, copy) NSURL *URL;
- (nullable NSURL *)URLRelativeToURL:(nullable NSURL *)base NS_SWIFT_NAME(url(relativeTo:));
@property(nullable, readonly, copy) NSString *string;
@property(nullable, copy) NSString *scheme, *user, *password, *host, *path, *query, *fragment;
@property(nullable, copy) NSNumber *port;
@property(nullable, copy) NSString *percentEncodedUser, *percentEncodedPassword, *percentEncodedHost, *percentEncodedPath, *percentEncodedQuery, *percentEncodedFragment;
@property(readonly) NSRange rangeOfScheme, rangeOfUser, rangeOfPassword, rangeOfHost, rangeOfPort, rangeOfPath, rangeOfQuery, rangeOfFragment;
@property(nullable, copy) NSArray<NSURLQueryItem *> *queryItems, *percentEncodedQueryItems;
@end

OBJC_EXPORT MISSING @interface NSStream : NSObject
@end
OBJC_EXPORT MISSING @interface NSInputStream : NSStream
@end
typedef NS_ENUM(NSUInteger, NSURLRequestCachePolicy){
    NSURLRequestUseProtocolCachePolicy = 0, NSURLRequestReloadIgnoringLocalCacheData = 1, NSURLRequestReturnCacheDataElseLoad = 2,
    NSURLRequestReturnCacheDataDontLoad = 3, NSURLRequestReloadIgnoringLocalAndRemoteCacheData = 4, NSURLRequestReloadRevalidatingCacheData = 5};
typedef NS_ENUM(NSUInteger, NSURLRequestNetworkServiceType){
    NSURLNetworkServiceTypeDefault = 0, NSURLNetworkServiceTypeVoIP = 1, NSURLNetworkServiceTypeVideo = 2, NSURLNetworkServiceTypeBackground = 3,
    NSURLNetworkServiceTypeVoice = 4, NSURLNetworkServiceTypeResponsiveData = 6, NSURLNetworkServiceTypeAVStreaming = 8,
    NSURLNetworkServiceTypeResponsiveAV = 9, NSURLNetworkServiceTypeCallSignaling = 11};
OBJC_EXPORT MISSING BRIDGED_TO("URLRequest") @interface NSURLRequest : NSObject <NSSecureCoding, NSCopying, NSMutableCopying>
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)timeout;
@property(nullable, readonly, copy) NSURL *URL, *mainDocumentURL;
@property(readonly) NSURLRequestCachePolicy cachePolicy;
@property(readonly) NSTimeInterval timeoutInterval;
@property(readonly) NSURLRequestNetworkServiceType networkServiceType;
@property(readonly) BOOL allowsCellularAccess, allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess, assumesHTTP3Capable;
@property(nullable, readonly, copy) NSString *HTTPMethod;
@property(nullable, readonly, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
- (nullable NSString *)valueForHTTPHeaderField:(NSString *)field;
@property(nullable, readonly, copy) NSData *HTTPBody;
@property(nullable, readonly, retain) NSInputStream *HTTPBodyStream;
@property(readonly) BOOL HTTPShouldHandleCookies, HTTPShouldUsePipelining;
@end
OBJC_EXPORT MISSING @interface NSMutableURLRequest : NSURLRequest
@property(nullable, copy) NSURL *URL, *mainDocumentURL;
@property NSURLRequestCachePolicy cachePolicy;
@property NSTimeInterval timeoutInterval;
@property NSURLRequestNetworkServiceType networkServiceType;
@property BOOL allowsCellularAccess, allowsExpensiveNetworkAccess, allowsConstrainedNetworkAccess, assumesHTTP3Capable;
@property(copy) NSString *HTTPMethod;
@property(nullable, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
- (void)setValue:(nullable NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
@property(nullable, copy) NSData *HTTPBody;
@property(nullable, retain) NSInputStream *HTTPBodyStream;
@property BOOL HTTPShouldHandleCookies, HTTPShouldUsePipelining;
@end
NS_ASSUME_NONNULL_END
