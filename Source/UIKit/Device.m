// The device: an iPad if the program knows those, and otherwise an iPhone. Its
// screen is a window on the desktop, which does not turn.
#include "Host.h"

NSString *const UIScreenDidConnectNotification = @"UIScreenDidConnectNotification";
NSString *const UIScreenDidDisconnectNotification = @"UIScreenDidDisconnectNotification";
NSString *const UIDeviceOrientationDidChangeNotification = @"UIDeviceOrientationDidChangeNotification";

enum { FAMILY_PAD = 2 };
BOOL uikit_is_pad(void) {
    return [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIDeviceFamily"] containsObject:@(FAMILY_PAD)];
}
// Those of Info.plist, as a mask.
NSUInteger uikit_orientations(void) {
    static NSString *const names[] = {
        [UIInterfaceOrientationPortrait] = @"UIInterfaceOrientationPortrait",
        [UIInterfaceOrientationPortraitUpsideDown] = @"UIInterfaceOrientationPortraitUpsideDown",
        [UIInterfaceOrientationLandscapeRight] = @"UIInterfaceOrientationLandscapeRight",
        [UIInterfaceOrientationLandscapeLeft] = @"UIInterfaceOrientationLandscapeLeft",
    };
    NSBundle *bundle = [NSBundle mainBundle];
    NSArray *list = uikit_is_pad() ? [bundle objectForInfoDictionaryKey:@"UISupportedInterfaceOrientations~ipad"] : nil;
    if (!list) list = [bundle objectForInfoDictionaryKey:@"UISupportedInterfaceOrientations"];
    NSUInteger mask = 0;
    for (NSInteger i = UIInterfaceOrientationPortrait; i <= UIInterfaceOrientationLandscapeLeft; i++) {
        if ([list containsObject:names[i]]) mask |= 1ul << i;
    }
    return mask ? mask : UIInterfaceOrientationMaskAll;
}
// Lying, if the program can do that, as a computer's screen is wide.
UIInterfaceOrientation uikit_orientation(void) {
    static UIInterfaceOrientation orientation;
    if (orientation) return orientation;
    NSUInteger mask = uikit_orientations();
    static const UIInterfaceOrientation wanted[] = {UIInterfaceOrientationLandscapeRight, UIInterfaceOrientationLandscapeLeft,
                                                    UIInterfaceOrientationPortrait, UIInterfaceOrientationPortraitUpsideDown};
    for (int i = 0; i < 4 && !orientation; i++) {
        if (mask >> wanted[i] & 1) orientation = wanted[i];
    }
    return orientation;
}

@implementation UIDevice {
    NSUUID *vendor;
}
+ (UIDevice *)currentDevice {
    static UIDevice *device;
    if (!device) device = [self new];
    return device;
}
- (NSString *)model {
    return uikit_is_pad() ? @"iPad" : @"iPhone";
}
- (NSString *)localizedModel {
    return self.model;
}
- (NSString *)name {
    return self.model;
}
- (NSString *)systemName {
    return uikit_is_pad() ? @"iPadOS" : @"iOS";
}
// The same as in libSystem's _availability_version_check.
- (NSString *)systemVersion {
    return @"17.0";
}
// Programs of one vendor share it. As for a program that is not from the App
// Store, the vendor is the bundle's identifier without its last part.
- (NSUUID *)identifierForVendor {
    @synchronized(self) {
        if (vendor) return vendor;
        NSString *name = [NSBundle mainBundle].bundleIdentifier, *shorter = name.stringByDeletingPathExtension;
        NSString *folder = [NSHomeDirectory().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Vendors"];
        NSString *path = [folder stringByAppendingPathComponent:shorter.length ? shorter : @"unknown"];
        NSString *text = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:path] encoding:NSUTF8StringEncoding];
        vendor = [[NSUUID alloc] initWithUUIDString:text];
        if (!vendor) {
            vendor = [NSUUID UUID];
            // Without a name the program has no folder of its own, and it is a new one each time.
            if (!name.length) return vendor;
            [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
            [vendor.UUIDString writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        return vendor;
    }
}
- (UIUserInterfaceIdiom)userInterfaceIdiom {
    return uikit_is_pad() ? UIUserInterfaceIdiomPad : UIUserInterfaceIdiomPhone;
}
// UIDeviceOrientation has left and right the other way round, but with the same
// numbers.
- (NSInteger)orientation {
    return uikit_orientation();
}
- (float)batteryLevel {
    return -1; // not known
}
- (NSInteger)batteryState {
    return 0;
}
- (BOOL)isMultitaskingSupported {
    return YES;
}
- (void)beginGeneratingDeviceOrientationNotifications {
    _generatesDeviceOrientationNotifications = YES;
}
- (void)endGeneratingDeviceOrientationNotifications {
    _generatesDeviceOrientationNotifications = NO;
}
@end

@implementation UIScreenMode
- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super init])) _size = size;
    return self;
}
- (CGFloat)pixelAspectRatio {
    return 1;
}
@end

@implementation UIScreen {
    CGSize size, window;
    UIScreenMode *mode;
}
+ (UIScreen *)mainScreen {
    static UIScreen *screen;
    if (!screen) screen = [self new];
    return screen;
}
+ (NSArray *)screens {
    return @[[self mainScreen]];
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    // In points: a common iPad, or a common iPhone.
    size = uikit_is_pad() ? CGSizeMake(768, 1024) : CGSizeMake(390, 844);
    if (uikit_orientation() >= UIInterfaceOrientationLandscapeRight) size = CGSizeMake(size.height, size.width);
    struct host_screen host = {.width = size.width, .height = size.height, .scale = 1, .refresh_rate = 60};
    HOST(window_screens, (word)&host, 1);
    // A window has to fit on the desktop, with some room for its frame.
    CGFloat fit = host.width / size.width, other = (host.height - 80) / size.height;
    if (other < fit) fit = other;
    if (fit > 1 || fit <= 0) fit = 1;
    window = CGSizeMake((CGFloat)(long)(size.width * fit), (CGFloat)(long)(size.height * fit));
    _scale = host.scale < 1 ? 1 : (CGFloat)(long)(host.scale + 0.999);
    _maximumFramesPerSecond = host.refresh_rate >= 1 ? (NSInteger)(host.refresh_rate + 0.5) : 60;
    idunn_refresh_rate = (double)_maximumFramesPerSecond;
    _brightness = 0.5;
    mode = [[UIScreenMode alloc] initWithSize:self.nativeBounds.size];
    return self;
}
- (CGRect)bounds {
    return CGRectMake(0, 0, size.width, size.height);
}
- (CGRect)applicationFrame {
    return self.bounds;
}
// In pixels, and always upright.
- (CGRect)nativeBounds {
    CGFloat small = size.width < size.height ? size.width : size.height, large = size.width + size.height - small;
    return CGRectMake(0, 0, small * _scale, large * _scale);
}
- (CGFloat)nativeScale {
    return _scale;
}
- (NSArray *)availableModes {
    return @[mode];
}
- (UIScreenMode *)preferredMode {
    return mode;
}
- (UIScreenMode *)currentMode {
    return mode;
}
- (void)setCurrentMode:(UIScreenMode *)new {
}
- (UIScreen *)mirroredScreen {
    return nil;
}
- (BOOL)isCaptured {
    return NO;
}

- (CGSize)windowSize {
    return window;
}
- (CGPoint)pointFromHost:(CGPoint)place {
    return CGPointMake(place.x * size.width / window.width, place.y * size.height / window.height);
}
// Pictures are stretched to the window, so only the way back changes.
- (void)hostSize:(CGSize)new {
    if (new.width > 0 && new.height > 0) window = new;
}
- (void)hostScale:(CGFloat)scale {
}
@end
