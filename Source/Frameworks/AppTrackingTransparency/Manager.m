// Whether a program may track its user. Idunn never allows it and has nobody to ask, so
// a program for iOS finds what Apple documents for a device where tracking is restricted:
// no prompt, and the handler runs immediately. It is a clean-room implementation: names
// and behavior come from Apple's public documentation, and the numbers from the openly
// licensed .NET bindings (apptrackingtransparency.cs in dotnet/macios).
#include "../Foundation/Foundation.h"

uint32_t dyld_get_active_platform(void);
enum { PLATFORM_IOS = 2 };

typedef enum : NSUInteger {
    ATTrackingManagerAuthorizationStatusNotDetermined,
    ATTrackingManagerAuthorizationStatusRestricted,
} ATTrackingManagerAuthorizationStatus;

EXPORT @interface ATTrackingManager : NSObject
@end
@implementation ATTrackingManager
+ (ATTrackingManagerAuthorizationStatus)trackingAuthorizationStatus {
    // Apple: "On macOS, trackingAuthorizationStatus always returns this value."
    if (dyld_get_active_platform() != PLATFORM_IOS) return ATTrackingManagerAuthorizationStatusNotDetermined;
    return ATTrackingManagerAuthorizationStatusRestricted;
}
+ (void)requestTrackingAuthorizationWithCompletionHandler:(void (^)(ATTrackingManagerAuthorizationStatus status))handler {
    handler(self.trackingAuthorizationStatus);
}
@end
