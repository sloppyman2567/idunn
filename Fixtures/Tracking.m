// The argument is the status that the program must find.
#include "../Source/Frameworks/Foundation/Foundation.h"

int atoi(const char *text);

@interface ATTrackingManager : NSObject
@property (class, readonly) NSUInteger trackingAuthorizationStatus;
+ (void)requestTrackingAuthorizationWithCompletionHandler:(void (^)(NSUInteger status))handler;
@end

int main(int count, const char **arguments) {
    if (count != 2) return 2;
    NSUInteger wanted = (NSUInteger)atoi(arguments[1]);
    if (ATTrackingManager.trackingAuthorizationStatus != wanted) return 3;
    __block int calls = 0;
    [ATTrackingManager requestTrackingAuthorizationWithCompletionHandler:^(NSUInteger status) {
        if (status == wanted) calls++;
    }];
    // Without a prompt it is called at once, and asking changes nothing.
    return calls == 1 && ATTrackingManager.trackingAuthorizationStatus == wanted ? 42 : 4;
}
