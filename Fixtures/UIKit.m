// Idunn's UIKit: a program for iOS with views, a controller, and a layer that draws
// with Metal. Returns 42, 77 if there is no software Vulkan driver, or 1 after
// printing the line of the check that failed.
//
// With an argument it then prints what it waits for, and Tests/UIKit.rs clicks and
// types with xdotool.
#include "../Source/Frameworks/UIKit/UIKit.h"

int printf(const char *pattern, ...);
int fflush(void *file);
void exit(int code);
int CFRunLoopRunInMode(NSString *mode, double seconds, BOOL returns_after_source);
_Bool CGRectEqualToRect(CGRect left, CGRect right);
CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle);

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

static BOOL has_input, has_touch_keys;
static id<MTLDevice> device;

static BOOL is_rect(CGRect rect, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    CGFloat all[] = {rect.origin.x - x, rect.origin.y - y, rect.size.width - width, rect.size.height - height};
    for (int i = 0; i < 4; i++) {
        if (all[i] > 1e-9 || all[i] < -1e-9) return NO;
    }
    return YES;
}

@interface Canvas : UIView {
    @public
    int began, ended, layouts;
    NSInteger button, usage;
    UITouchType kind;
    BOOL is_inside, was_released;
    CGPoint start;
    NSMutableString *ways; // of each touch: r, l, d, u or t for a tap
}
@end
@implementation Canvas
+ (Class)layerClass {
    return [CAMetalLayer class];
}
- (void)layoutSubviews {
    layouts++;
}
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    began++;
    button = event.buttonMask;
    kind = touch.type;
    start = [touch locationInView:self];
    is_inside = touch.view == self && [self pointInside:[touch locationInView:self] withEvent:event];
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    ended++;
    CGPoint end = [touches.anyObject locationInView:self];
    CGFloat x = end.x - start.x, y = end.y - start.y;
    if (!ways) ways = [NSMutableString string];
    [ways appendString:x > 50 ? @"r" : x < -50 ? @"l" : y > 50 ? @"d" : y < -50 ? @"u" : @"t"];
}
- (void)pressesBegan:(NSSet *)presses withEvent:(UIPressesEvent *)event {
    usage = ((UIPress *)presses.anyObject).key.keyCode;
}
- (void)pressesEnded:(NSSet *)presses withEvent:(UIPressesEvent *)event {
    was_released = YES;
}
@end

@interface Controller : UIViewController {
    @public
    int loaded, appeared, laid_out;
}
@end
@implementation Controller
- (void)loadView {
    self.view = [[Canvas alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
}
- (void)viewDidLoad {
    loaded++;
}
- (void)viewDidAppear:(BOOL)animated {
    appeared++;
}
- (void)viewDidLayoutSubviews {
    laid_out++;
}
@end

static void check_views(void) {
    UIView *outer = [[UIView alloc] initWithFrame:CGRectMake(10, 20, 100, 100)];
    UIView *inner = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 20, 40)];
    inner.tag = 7;
    [outer addSubview:inner];
    CHECK([outer viewWithTag:7] == inner && inner.superview == outer && inner.nextResponder == outer);
    // The first width takes what the view gains, and the margins share the height.
    inner.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    outer.frame = CGRectMake(10, 20, 150, 120);
    CHECK(is_rect(inner.frame, 10, 20, 70, 40));
    CGPoint point = [inner convertPoint:CGPointMake(1, 2) toView:outer];
    CHECK(point.x == 11 && point.y == 22);
    CHECK([outer hitTest:CGPointMake(11, 22) withEvent:nil] == inner && [outer hitTest:CGPointMake(5, 5) withEvent:nil] == outer);
    inner.hidden = YES;
    CHECK([outer hitTest:CGPointMake(11, 22) withEvent:nil] == outer && ![outer hitTest:CGPointMake(-1, 0) withEvent:nil]);
    // A quarter turn around the center.
    inner.transform = CGAffineTransformMakeRotation(3.14159265358979323846 / 2);
    CHECK(is_rect(inner.frame, 25, 5, 40, 70) && is_rect(inner.bounds, 0, 0, 70, 40));
    CHECK(is_rect([inner convertRect:inner.bounds toView:outer], 25, 5, 40, 70));
    UIView *third = [UIView new];
    [outer insertSubview:third belowSubview:inner];
    CHECK([outer.subviews isEqual:@[third, inner]]);
    [outer bringSubviewToFront:third];
    CHECK([outer.subviews isEqual:@[inner, third]]);
    [inner removeFromSuperview];
    CHECK(outer.subviews.count == 1 && !inner.superview);

    UITextField *pinned = [UITextField new];
    pinned.translatesAutoresizingMaskIntoConstraints = NO;
    [outer addSubview:pinned];
    pinned.font = [UIFont systemFontOfSize:17];
    NSDictionary *attributes = @{NSFontAttributeName : pinned.font};
    CHECK([attributes[NSFontAttributeName] pointSize] == 17);
    NSLayoutConstraint *top = [pinned.topAnchor constraintEqualToAnchor:outer.topAnchor constant:5];
    NSArray *edges = @[top, [pinned.bottomAnchor constraintEqualToAnchor:outer.bottomAnchor constant:-7],
                       [pinned.leadingAnchor constraintEqualToAnchor:outer.leadingAnchor constant:10],
                       [outer.trailingAnchor constraintEqualToAnchor:pinned.trailingAnchor constant:4]];
    [NSLayoutConstraint activateConstraints:edges];
    [outer layoutIfNeeded];
    CHECK(top.active && outer.constraints.count == 4 && is_rect(pinned.frame, 10, 5, 136, 108));
    outer.bounds = CGRectMake(2, 4, 200, 100);
    top.constant = 3;
    [outer layoutIfNeeded];
    CHECK(is_rect(pinned.frame, 12, 7, 186, 90));
    [NSLayoutConstraint deactivateConstraints:edges];
    CHECK(!top.active && !outer.constraints.count);
    NSLayoutConstraint *width = [pinned.widthAnchor constraintEqualToConstant:80];
    [NSLayoutConstraint activateConstraints:@[width, [pinned.centerXAnchor constraintEqualToAnchor:outer.centerXAnchor]]];
    [outer layoutIfNeeded];
    CHECK(is_rect(pinned.frame, 62, 7, 80, 90));
    width.constant = 40;
    [outer layoutIfNeeded];
    CHECK(is_rect(pinned.frame, 82, 7, 40, 90));
    [pinned removeFromSuperview];
    CHECK(width.active && !outer.constraints.count);
}
// Rules hold together, whatever the order of the views and of the items.
static void check_equations(void) {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
    UIView *early = [UIView new], *late = [UIView new];
    [box addSubview:early];
    [box addSubview:late];
    NSArray *rules = @[
        [early.leadingAnchor constraintEqualToAnchor:late.trailingAnchor constant:10],
        [early.widthAnchor constraintEqualToConstant:20], [early.heightAnchor constraintEqualToAnchor:early.widthAnchor],
        [late.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:50],
        [late.widthAnchor constraintEqualToConstant:30],
    ];
    [NSLayoutConstraint activateConstraints:rules];
    [box layoutIfNeeded];
    CHECK(is_rect(early.frame, 90, 0, 20, 20) && is_rect(late.frame, 50, 0, 30, 0));
    [rules[2] setConstant:5];
    [box layoutIfNeeded];
    CHECK(is_rect(early.frame, 90, 0, 20, 25));
    [NSLayoutConstraint deactivateConstraints:rules];

    // Only the second item of a rule has a place of its own, and two views share a row.
    [NSLayoutConstraint activateConstraints:@[
        [box.leadingAnchor constraintEqualToAnchor:early.leadingAnchor constant:-10],
        [early.trailingAnchor constraintEqualToAnchor:late.leadingAnchor constant:-20],
        [late.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10],
        [early.widthAnchor constraintEqualToAnchor:late.widthAnchor],
        [late.topAnchor constraintEqualToAnchor:early.topAnchor], [late.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],
        [late.heightAnchor constraintEqualToConstant:40], [early.bottomAnchor constraintEqualToAnchor:late.bottomAnchor],
        [early.widthAnchor constraintEqualToConstant:7], // against the others, and later
    ]];
    [box layoutIfNeeded];
    CHECK(is_rect(early.frame, 10, 30, 80, 40) && is_rect(late.frame, 110, 30, 80, 40));
}
static void check_functions(void) {
    CGRect rect = CGRectFromString(@"{{1, 2}, {3.5, -4}}");
    CHECK(is_rect(rect, 1, 2, 3.5, -4) && CGRectEqualToRect(rect, CGRectMake(1, -2, 3.5, 4)));
    CHECK(CGRectEqualToRect([NSValue valueWithCGRect:rect].CGRectValue, rect));
    CHECK([NSStringFromCGRect(CGRectMake(1, 2, 3.5, 4)) isEqualToString:@"{{1, 2}, {3.5, 4}}"]);
    BOOL threw = NO;
    @try {
        [UIStoryboard storyboardWithName:@"None" bundle:nil];
    } @catch (NSException *exception) {
        threw = YES;
    }
    CHECK(threw);
    // The program's own folder, not the user's home.
    NSString *home = NSHomeDirectory(), *documents = [NSSearchPathForDirectoriesInDomains(9, 1, YES) firstObject];
    CHECK([home hasSuffix:@"/idunn/test.idunn.uikit"] && [documents isEqualToString:[home stringByAppendingString:@"/Documents"]]);
    CHECK([[NSFileManager defaultManager] fileExistsAtPath:documents] && [NSTemporaryDirectory() hasPrefix:home]);
}

@interface Program : UIResponder <UIApplicationDelegate, UITextFieldDelegate> {
    UIWindow *window;
    Controller *controller;
    Canvas *canvas;
    CADisplayLink *link;
    UITextField *field;
    int shown, active, changes, answer;
}
@end
@implementation Program
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    CHECK(application == [UIApplication sharedApplication] && application.delegate == self);
    CGRect screen = [UIScreen mainScreen].bounds;
    // An iPad that lies, as Info.plist says.
    CHECK(is_rect(screen, 0, 0, 1024, 768) && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad);
    CHECK(application.statusBarOrientation == UIInterfaceOrientationLandscapeRight);
    // The same after it was read again, and shared with test.idunn.other.
    NSUUID *vendor = UIDevice.currentDevice.identifierForVendor;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"../Vendors/test.idunn"];
    NSString *kept = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:path] encoding:NSUTF8StringEncoding];
    CHECK(vendor && [vendor.UUIDString isEqual:kept] && [[UIDevice new].identifierForVendor isEqual:vendor]);
    check_views();
    check_equations();
    check_functions();

    window = [[UIWindow alloc] initWithFrame:screen];
    controller = [Controller new];
    CHECK(window.hidden && !controller.viewLoaded);
    window.rootViewController = controller;
    canvas = (Canvas *)controller.view;
    CHECK(controller->loaded == 1 && !controller->appeared && canvas.nextResponder == controller);
    [window makeKeyAndVisible];
    CHECK(controller->appeared == 1 && window.keyWindow && [application.windows isEqual:@[window]]);
    [window layoutIfNeeded];
    CHECK(canvas->layouts == 1 && controller->laid_out == 1 && is_rect(canvas.frame, 0, 0, 1024, 768));
    ((CAMetalLayer *)canvas.layer).device = device;

    field = [UITextField new];
    CHECK(![field becomeFirstResponder]); // it is in no window
    field.delegate = self;
    [canvas addSubview:field];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed) name:UITextFieldTextDidChangeNotification object:field];
    CHECK([field becomeFirstResponder] && field.isFirstResponder);
    [field insertText:@"a"];
    [field insertText:@"no"];
    [field insertText:@"b"];
    CHECK([field.text isEqualToString:@"ab"] && changes == 2);
    [field deleteBackward];
    [field removeFromSuperview];
    CHECK([field.text isEqualToString:@"a"] && !field.isFirstResponder);

    link = [CADisplayLink displayLinkWithTarget:self selector:@selector(draw:)];
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    // As SDL does it: the program's own loop, inside of the run loop.
    [self performSelector:@selector(play) withObject:nil afterDelay:0];
    return YES;
}
- (BOOL)textField:(UITextField *)sender shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text {
    return ![text isEqualToString:@"no"];
}
- (void)changed {
    changes++;
}
- (void)applicationDidBecomeActive:(UIApplication *)application {
    active++;
}
- (void)draw:(CADisplayLink *)sender {
    CHECK(sender == link);
    CAMetalLayer *layer = (CAMetalLayer *)canvas.layer;
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (!drawable) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = (MTLClearColor){0, 0.5, 0, 1};
    static id<MTLCommandQueue> queue;
    if (!queue) queue = [device newCommandQueue];
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    [[buffer renderCommandEncoderWithDescriptor:pass] endEncoding];
    // A red rectangle, which Tests/UIKit.rs looks for on the screen.
    enum { WIDTH = 61, HEIGHT = 23, ROW = 256 };
    static id<MTLBuffer> red;
    if (!red) {
        red = [device newBufferWithLength:ROW * HEIGHT options:MTLResourceStorageModeShared];
        for (int i = 0; i < ROW * HEIGHT / 4; i++) ((unsigned *)red.contents)[i] = 0xffff0000;
    }
    id<MTLBlitCommandEncoder> encoder = [buffer blitCommandEncoder];
    [encoder copyFromBuffer:red
               sourceOffset:0
          sourceBytesPerRow:ROW
        sourceBytesPerImage:ROW * HEIGHT
                 sourceSize:(MTLSize){WIDTH, HEIGHT, 1}
                  toTexture:drawable.texture
           destinationSlice:0
           destinationLevel:0
          destinationOrigin:(MTLOrigin){101, 47, 0}];
    [encoder endEncoding];
    [drawable addPresentedHandler:^(id<MTLDrawable> presented) {
        [self performSelectorOnMainThread:@selector(countPicture) withObject:nil waitUntilDone:NO];
    }];
    [buffer presentDrawable:drawable];
    [buffer commit];
}
- (void)countPicture {
    shown++;
}
static void ask(const char *what) {
    printf("%s\n", what);
    fflush(NULL);
}
#define WAIT_FOR(...)                                                                                                  \
    for (double end = CACurrentMediaTime() + 30; !(__VA_ARGS__);) {                                                    \
        CFRunLoopRunInMode(NSDefaultRunLoopMode, 0.01, YES);                                                           \
        CHECK(CACurrentMediaTime() < end);                                                                             \
    }
- (void)play {
    WAIT_FOR(shown > 2);
    CHECK(active == 1 && [UIApplication sharedApplication].applicationState == UIApplicationStateActive);
    if (!has_input) exit(42);
    if (has_touch_keys) {
        // Quick presses are all there, in order, and none is a key too.
        ask("arrows");
        WAIT_FOR(canvas->ways.length >= 8);
        CHECK([canvas->ways isEqualToString:@"rrrrludt"] && canvas->began == 8 && canvas->kind == UITouchTypeDirect);
        CHECK(!canvas->usage && canvas->start.x == 512 && canvas->start.y == 384);
        [canvas addSubview:field];
        CHECK([field becomeFirstResponder]);
        ask("text");
        ask("space");
        WAIT_FOR(field.text.length >= 4);
        CHECK([field.text isEqualToString:@"ahi "] && canvas->began == 8);
        exit(42);
    }

    ask("click");
    WAIT_FOR(canvas->ended);
    CHECK(canvas->began == 1 && canvas->is_inside && canvas->button == 1 && canvas->kind == UITouchTypeIndirectPointer);
    ask("key");
    WAIT_FOR(canvas->was_released);
    CHECK(canvas->usage == 0x04); // A
    [canvas addSubview:field];
    CHECK([field becomeFirstResponder]);
    ask("text");
    WAIT_FOR(field.text.length >= 3);
    CHECK([field.text isEqualToString:@"ahi"]);

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Question" message:@"Yes or no?" preferredStyle:1];
    [alert addAction:[UIAlertAction actionWithTitle:@"Yes" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { answer = 1; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"No" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) { answer = 2; }]];
    [controller presentViewController:alert animated:YES completion:nil];
    CHECK(controller.presentedViewController == alert);
    ask("dismiss");
    WAIT_FOR(answer);
    CHECK(answer == 2 && !controller.presentedViewController);
    ask("close");
    WAIT_FOR(NO);
}
- (void)applicationDidEnterBackground:(UIApplication *)application {
    CHECK(answer && application.applicationState == UIApplicationStateBackground);
    ask("background");
    // It goes on until the last task has ended, longer than without any.
    CHECK(application.backgroundTimeRemaining > 0 && application.backgroundTimeRemaining <= 30);
    UIBackgroundTaskIdentifier first = [application beginBackgroundTaskWithExpirationHandler:nil];
    UIBackgroundTaskIdentifier second = [application beginBackgroundTaskWithName:@"save" expirationHandler:^{}];
    CHECK(first != UIBackgroundTaskInvalid && second != UIBackgroundTaskInvalid && first != second);
    [application endBackgroundTask:first];
    [application endBackgroundTask:first];
    [NSThread detachNewThreadWithBlock:^{
        [NSThread sleepForTimeInterval:1.5];
        ask("saved");
        [application endBackgroundTask:second];
    }];
}
- (void)applicationWillTerminate:(UIApplication *)application {
    CHECK(answer && application.applicationState == UIApplicationStateInactive);
    CHECK([application beginBackgroundTaskWithExpirationHandler:nil] == UIBackgroundTaskInvalid);
    printf("terminate\n");
}
@end

int main(int count, char **arguments) {
    @autoreleasepool {
        has_input = count > 1;
        has_touch_keys = has_input && !strcmp(arguments[1], "touch-keys");
        device = MTLCreateSystemDefaultDevice();
        // The computer's own card is not for tests.
        if (!device || ![device.name hasPrefix:@"llvmpipe"]) return 77;
        return UIApplicationMain(count, arguments, nil, @"Program");
    }
}
