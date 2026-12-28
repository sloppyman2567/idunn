// UIApplication: from the start to the end of a program, and its events.
#include "Host.h"

void exit(int status);
void _exit(int status);
int fflush(void *file);
int open(const char *path, int flags, ...);
int close(int file);
int flock(int file, int operation);
enum { LOCK_SH = 1, LOCK_EX = 2, LOCK_NB = 4 }; // xnu bsd/sys/fcntl.h
unsigned sleep(unsigned seconds);

NSString *const UITrackingRunLoopMode = @"UITrackingRunLoopMode";
#define NAME(name) NSString *const name = @ #name
NAME(UIApplicationDidFinishLaunchingNotification);
NAME(UIApplicationDidBecomeActiveNotification);
NAME(UIApplicationWillResignActiveNotification);
NAME(UIApplicationDidEnterBackgroundNotification);
NAME(UIApplicationWillEnterForegroundNotification);
NAME(UIApplicationWillTerminateNotification);
NAME(UIApplicationDidReceiveMemoryWarningNotification);
NAME(UIApplicationDidChangeStatusBarOrientationNotification);
// Apple does not publish the number. A message to nil gives the same.
const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid = 0;

static UIApplication *shared;
// The user closed the window. Other threads read it.
static BOOL is_closed;

static void show_picture(word window, const struct idunn_picture *picture) {
    // A hidden window draws nothing, so the program would wait for it.
    if (__atomic_load_n(&is_closed, __ATOMIC_ACQUIRE)) return;
    if (picture->shared_texture) {
        HOST(window_show, window, picture->shared_texture, picture->is_opaque);
        return;
    }
    HOST(window_picture, window, (word)picture->pixels, picture->width | picture->height << 32, picture->row_bytes, picture->is_opaque,
         picture->row_bytes * picture->height);
}
static enum idunn_shares window_shares(word window) { return (enum idunn_shares)HOST(window_shares, window); }
static BOOL wait_for_window(word window) { return HOST(window_ready, window) != 0; }

void uikit_post(NSString *name, SEL selector) {
    id delegate = shared.delegate;
    if ([delegate respondsToSelector:selector]) ((void (*)(id, SEL, id))objc_msgSend)(delegate, selector, shared);
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:shared];
}
void uikit_later(void (^block)(void)) {
    [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes] block:block];
}

static BOOL take_input(void);

@interface UIApplication ()
- (BOOL)takeHostEvent;
@end

@implementation UIApplication {
    // The visible ones, from the back to the front.
    NSMutableArray *windows;
    __weak UIWindow *key;
    BOOL has_screen, hides_pointer;
    // Dialogs that wait for an answer, by their numbers.
    NSMutableDictionary *alerts;
    word last_alert;
    // The one touch or pointer, while a button is down.
    UITouch *touch;
    NSInteger buttons;
    // What was tapped last, for double taps.
    CGPoint tapped;
    NSTimeInterval tap_time;
    NSUInteger taps;
    // Presses of keys that are down, by their codes.
    NSMutableDictionary *presses;
    // Keys as touches: the codes of those that are down, or nil if they are not wanted,
    // the directions of the swipes that wait, and the finger of the first one.
    NSMutableSet *touch_keys;
    NSMutableArray *swipes;
    UITouch *finger;
    // What to call if a task takes too long, by the numbers of the tasks. Its own lock,
    // as every thread may begin and end tasks.
    NSMutableDictionary *tasks;
    UIBackgroundTaskIdentifier last_task;
    BOOL is_out_of_time;
    NSTimeInterval background_start; // 0 before that
}
+ (UIApplication *)sharedApplication {
    return shared;
}
- (instancetype)init {
    if ((self = [super init])) {
        shared = self;
        windows = [NSMutableArray array];
        alerts = [NSMutableDictionary dictionary];
        presses = [NSMutableDictionary dictionary];
        if ([self wantsTouchKeys]) touch_keys = [NSMutableSet set];
        swipes = [NSMutableArray array];
        tasks = [NSMutableDictionary dictionary];
        _applicationState = UIApplicationStateInactive;
        last_alert = 1000; // not the number of a window
        idunn_add_common_mode(UITrackingRunLoopMode);
    }
    return self;
}
- (UIResponder *)nextResponder {
    id delegate = self.delegate;
    return [delegate isKindOfClass:[UIResponder class]] && delegate != self ? delegate : nil;
}

// ---- From start to end ----

// In seconds. An app has "about 30 seconds" in the background, and its expiration handlers
// "a few" (developer.apple.com/forums/thread/85066). Without a task it is suspended "shortly
// after" applicationDidEnterBackground:, for which Apple gives no number.
enum { SUSPEND_TIME = 1, BACKGROUND_TIME = 30, EXPIRATION_TIME = 5 };

- (void)start {
    // The user may have closed this program just now, and it still saves.
    int folder = open(NSHomeDirectory().UTF8String, 0);
    if (folder >= 0) {
        flock(folder, LOCK_EX);
        close(folder);
    }
    if (!HOST(window_start, (word)[NSProcessInfo processInfo].processName.UTF8String)) {
        NSLog(@"there is no display to open a window on");
        exit(1);
    }
    idunn_show_picture = show_picture;
    idunn_window_shares = window_shares;
    idunn_wait_for_window = wait_for_window;
    idunn_set_main_input((int)HOST(window_events, 0), take_input);
    // iOS cuts the corners off. Apple does not publish the shape, so this radius is our own.
    show_icon(idunn_app_icon(), 0.22);
}
- (void)launch {
    id<UIApplicationDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(application:willFinishLaunchingWithOptions:)]) {
        [delegate application:self willFinishLaunchingWithOptions:nil];
    }
    if ([delegate respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)]) {
        [delegate application:self didFinishLaunchingWithOptions:nil];
    } else if ([delegate respondsToSelector:@selector(applicationDidFinishLaunching:)]) {
        [delegate applicationDidFinishLaunching:self];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidFinishLaunchingNotification object:self];
    _applicationState = UIApplicationStateActive;
    uikit_post(UIApplicationDidBecomeActiveNotification, @selector(applicationDidBecomeActive:));
}
- (BOOL)supportsBackground {
    return ![[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIApplicationExitsOnSuspend"] boolValue];
}
// The user closed the window. The program goes to the background, unseen, and ends when
// its background tasks have. Apple's page of applicationWillTerminate: says that it is only
// called for a program that does not support the background.
- (void)close {
    if (is_closed) return;
    __atomic_store_n(&is_closed, YES, __ATOMIC_RELEASE);
    HOST(window_set, SCREEN_WINDOW, HOST_VISIBLE, NO);
    // Until the end, so that the next start of this program waits (see `start`).
    int folder = open(NSHomeDirectory().UTF8String, 0);
    if (folder >= 0) flock(folder, LOCK_SH | LOCK_NB);
    // The main thread may hang, and nobody would see it.
    [NSThread detachNewThreadWithBlock:^{
        for (unsigned left = BACKGROUND_TIME + EXPIRATION_TIME; left;) left = sleep(left); // a signal ends it early
        _exit(1);
    }];
    _applicationState = UIApplicationStateInactive;
    uikit_post(UIApplicationWillResignActiveNotification, @selector(applicationWillResignActive:));
    if (![self supportsBackground]) {
        uikit_post(UIApplicationWillTerminateNotification, @selector(applicationWillTerminate:));
        [self end];
    }
    @synchronized(tasks) {
        background_start = CACurrentMediaTime();
    }
    _applicationState = UIApplicationStateBackground;
    uikit_post(UIApplicationDidEnterBackgroundNotification, @selector(applicationDidEnterBackground:));
    [self after:SUSPEND_TIME run:^{ [self endWithoutTasks]; }];
    [self after:self.backgroundTimeRemaining run:^{ [self expire]; }];
}
- (void)after:(NSTimeInterval)seconds run:(void (^)(void))block {
    NSTimer *timer = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *sender) { block(); }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)endWithoutTasks {
    @synchronized(tasks) {
        if (tasks.count || CACurrentMediaTime() < background_start + SUSPEND_TIME) return;
    }
    [self end];
}
- (void)expire {
    NSArray *handlers;
    @synchronized(tasks) {
        is_out_of_time = YES;
        handlers = tasks.allValues;
    }
    for (void (^handler)(void) in handlers) handler();
    [self end];
}
// Not exit(): the program's own code still runs, below this and in other threads, and may
// use what its exit handlers take away.
- (void)end {
    fflush(NULL);
    _exit(0);
}

// ---- Windows ----

- (void)openScreen {
    if (has_screen) return;
    has_screen = YES;
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *title = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    if (!title) title = [bundle objectForInfoDictionaryKey:@"CFBundleName"];
    if (!title) title = [NSProcessInfo processInfo].processName;
    // With a title, a button to close it and one to hide it, but always as large.
    enum { STYLE = 1 | 2 | 4 };
    CGSize size = [UIScreen mainScreen].windowSize;
    HOST(window_create, SCREEN_WINDOW, (word)title.UTF8String, (word)size.width, (word)size.height, STYLE);
    HOST(window_set, SCREEN_WINDOW, HOST_VISIBLE, YES);
}
- (NSArray *)windows {
    return [windows copy];
}
- (UIWindow *)keyWindow {
    return key;
}
- (NSSet *)connectedScenes {
    return [NSSet set];
}
- (void)windowChanged:(UIWindow *)window {
    [windows removeObjectIdenticalTo:window];
    if (window.hidden) {
        if (key == window) [self noteKeyWindow:windows.lastObject];
        return;
    }
    // Over all windows of the same level.
    NSUInteger index = windows.count;
    while (index && ((UIWindow *)windows[index - 1]).windowLevel > window.windowLevel) index--;
    [windows insertObject:window atIndex:index];
}
- (void)noteKeyWindow:(UIWindow *)window {
    UIWindow *old = key;
    if (old == window) return;
    key = window;
    [old resignKeyWindow];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    if (old) [center postNotificationName:UIWindowDidResignKeyNotification object:old];
    [window becomeKeyWindow];
    if (window) [center postNotificationName:UIWindowDidBecomeKeyNotification object:window];
}
- (UIView *)viewAt:(CGPoint)point event:(UIEvent *)event {
    for (NSUInteger i = windows.count; i-- > 0;) {
        UIWindow *window = windows[i];
        CGPoint inside = CGPointMake(point.x - window.frame.origin.x, point.y - window.frame.origin.y);
        UIView *view = [window hitTest:inside withEvent:event];
        if (view) return view;
    }
    return nil;
}

// ---- Events ----

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypePresses) {
        UIWindow *window = key ? key : windows.lastObject;
        [window sendEvent:event];
    } else {
        [((UITouch *)event.allTouches.anyObject).window sendEvent:event];
    }
}

// Programs that know about pointers say so in Info.plist, and get the mouse as one.
// For the others it is a finger.
- (BOOL)knowsPointers {
    return [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIApplicationSupportsIndirectInputEvents"] boolValue];
}
- (void)pointerIsAt:(CGPoint)point modifiers:(NSInteger)modifiers {
    BOOL hides = NO;
    for (UIView *view = [self viewAt:point event:nil]; view; view = view.superview) {
        BOOL found = NO;
        for (id interaction in view.interactions) {
            if (![interaction isKindOfClass:[UIPointerInteraction class]]) continue;
            CGPoint origin = view.window.frame.origin;
            CGPoint inside = [view convertPoint:CGPointMake(point.x - origin.x, point.y - origin.y) fromView:nil];
            hides = [(UIPointerInteraction *)interaction pointerIsAt:inside modifiers:modifiers];
            found = YES;
        }
        if (found) break;
    }
    if (hides == hides_pointer) return;
    hides_pointer = hides;
    HOST(window_set, SCREEN_WINDOW, HOST_HIDES_POINTER, hides);
}
// NULL if there is no window.
- (UITouch *)newTouchAt:(CGPoint)point type:(UITouchType)type {
    UITouch *new = [UITouch new];
    new.type = type;
    new.phase = UITouchPhaseBegan;
    new.tapCount = 1;
    new->previous = new->location = point;
    new.view = [self viewAt:point event:nil];
    new.window = new.view.window;
    return new.window ? new : nil;
}
- (void)mouse:(const struct host_event *)event {
    BOOL is_pointer = [self knowsPointers];
    CGPoint point = [[UIScreen mainScreen] pointFromHost:CGPointMake(event->x, event->y)];
    NSInteger modifiers = (NSInteger)event->modifiers & 0x3f0000, button = event->button < 8 ? 1 << event->button : 0;
    NSInteger before = buttons;
    switch (event->kind) {
    case EVENT_LEFT_DOWN:
    case EVENT_RIGHT_DOWN:
    case EVENT_OTHER_DOWN: buttons |= button; break;
    case EVENT_LEFT_UP:
    case EVENT_RIGHT_UP:
    case EVENT_OTHER_UP: buttons &= ~button; break;
    default: break;
    }
    if (is_pointer) {
        [self pointerIsAt:point modifiers:modifiers];
    } else {
        // A finger is the left button.
        before &= 1;
        buttons &= 1;
    }
    NSTimeInterval now = CACurrentMediaTime();
    NSInteger mask = buttons;
    if (!touch) {
        if (before || !buttons) return;
        CGFloat x = point.x - tapped.x, y = point.y - tapped.y;
        BOOL is_near = x * x + y * y < 40 * 40 && now - tap_time < 0.35;
        taps = is_near ? taps + 1 : 1;
        tapped = point;
        touch = [self newTouchAt:point type:is_pointer ? UITouchTypeIndirectPointer : UITouchTypeDirect];
        if (!touch) return;
        touch.tapCount = taps;
    } else if (buttons) {
        touch.phase = UITouchPhaseMoved;
        touch->previous = touch->location;
    } else {
        touch.phase = UITouchPhaseEnded;
        touch->previous = touch->location;
        mask = before; // which button it was
        tap_time = now;
    }
    touch->location = point;
    touch.timestamp = now;
    UITouch *one = touch;
    if (!buttons) touch = nil;
    [self sendEvent:[[UIEvent alloc] initWithTouch:one modifiers:modifiers buttons:is_pointer ? mask : 0]];
}

// Whether a responder has a command for a key, which then is called.
- (BOOL)runCommand:(UIKey *)pressed {
    enum { COUNTS = UIKeyModifierShift | UIKeyModifierControl | UIKeyModifierAlternate | UIKeyModifierCommand };
    UIResponder *start = self.firstResponder;
    if (!start) start = key.rootViewController.viewIfLoaded;
    for (UIResponder *responder = start; responder; responder = responder.nextResponder) {
        for (UIKeyCommand *command in responder.keyCommands) {
            if (![command.input isEqualToString:pressed.charactersIgnoringModifiers]) continue;
            if ((command.modifierFlags & COUNTS) != (pressed.modifierFlags & COUNTS)) continue;
            id target = [responder targetForAction:command.action withSender:command];
            if (!target) continue;
            ((void (*)(id, SEL, id))objc_msgSend)(target, command.action, command);
            return YES;
        }
    }
    return NO;
}
// The first responder gets text after the press of the key.
- (void)type:(UIKey *)pressed {
    id field = self.firstResponder;
    if (![field conformsToProtocol:@protocol(UIKeyInput)]) return;
    if (pressed.modifierFlags & (UIKeyModifierControl | UIKeyModifierCommand)) return;
    NSString *text = pressed.characters;
    if (pressed.keyCode == 0x2a) {
        [field deleteBackward];
    } else if (pressed.keyCode == 0x28 || pressed.keyCode == 0x58) {
        [field insertText:@"\n"];
    } else if (text.length && ![text hasPrefix:@"UIKeyInput"] && [text characterAtIndex:0] >= ' ') {
        [field insertText:text];
    }
}

// ---- Keys as touches ----

// Apple's Touch Alternatives, for games that only know fingers: an arrow key swipes from
// the middle of the window, and the space bar taps there. The user turns it on, or the
// program does with the file that Apple describes.
- (BOOL)wantsTouchKeys {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"com.apple.uikit.inputalternatives" ofType:@"plist"];
    NSDictionary *file = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    return [NSProcessInfo processInfo].environment[@"IDUNN_TOUCH_KEYS"] || [file[@"defaultEnablement"] boolValue];
}
// Whether the event was one of these keys.
- (BOOL)touchWithKey:(const struct host_event *)event {
    NSNumber *code = @(event->key);
    if ([touch_keys containsObject:code]) {
        if (event->kind == EVENT_KEY_UP) [touch_keys removeObject:code];
        return YES; // or it repeats
    }
    if (!touch_keys || event->kind != EVENT_KEY_DOWN) return NO;
    if ([self.firstResponder conformsToProtocol:@protocol(UIKeyInput)]) return NO;
    UIKey *pressed = [[UIPress alloc] initWithHost:event window:key].key;
    CGPoint way = {0, 0};
    switch (pressed.keyCode) {
    case 0x4f: way.x = 1; break;
    case 0x50: way.x = -1; break;
    case 0x51: way.y = 1; break;
    case 0x52: way.y = -1; break;
    case 0x2c: break;
    default: return NO;
    }
    [touch_keys addObject:code];
    [swipes addObject:[NSValue valueWithCGPoint:way]];
    if (swipes.count == 1) [self beginSwipe];
    return YES;
}
// Apple does not say how far and how fast. Every step is an event of its own, at most one
// for each turn of the run loop, so that a game that looks once per picture sees them all.
- (void)beginSwipe {
    enum { STEPS = 4 };
    CGPoint way = [swipes[0] CGPointValue];
    CGRect screen = [UIScreen mainScreen].bounds;
    CGPoint middle = {screen.size.width / 2, screen.size.height / 2};
    CGFloat length = (screen.size.width < screen.size.height ? screen.size.width : screen.size.height) / 4;
    BOOL is_tap = !way.x && !way.y;
    __block int step = 0;
    finger = [self newTouchAt:middle type:UITouchTypeDirect];
    [self moveFinger:UITouchPhaseBegan to:middle];
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *sender) {
        step++;
        if (!is_tap && step <= STEPS) {
            CGFloat part = length * step / STEPS;
            [self moveFinger:UITouchPhaseMoved to:CGPointMake(middle.x + way.x * part, middle.y + way.y * part)];
            return;
        }
        // The next finger comes a step after this one has gone.
        if (finger) {
            [self moveFinger:UITouchPhaseEnded to:finger->location];
            finger = nil;
            return;
        }
        [sender invalidate];
        [swipes removeObjectAtIndex:0];
        if (swipes.count) [self beginSwipe];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)moveFinger:(UITouchPhase)phase to:(CGPoint)point {
    if (!finger) return;
    finger.phase = phase;
    finger->previous = finger->location;
    finger->location = point;
    finger.timestamp = CACurrentMediaTime();
    [self sendEvent:[[UIEvent alloc] initWithTouch:finger modifiers:0 buttons:0]];
}

- (void)keyEvent:(const struct host_event *)event {
    if ([self touchWithKey:event]) return;
    NSNumber *code = @(event->key);
    UIPress *press = presses[code];
    BOOL is_down = event->kind == EVENT_KEY_DOWN || (event->kind == EVENT_FLAGS && !press);
    if (is_down && !press) {
        press = [[UIPress alloc] initWithHost:event window:key];
        presses[code] = press;
        [self sendEvent:[[UIPressesEvent alloc] initWithPress:press]];
        if ([self runCommand:press.key]) return;
    } else if (!is_down && press) {
        press.phase = UIPressPhaseEnded;
        [presses removeObjectForKey:code];
        [self sendEvent:[[UIPressesEvent alloc] initWithPress:press]];
        return;
    }
    // A key that stays down only repeats its text.
    if (event->kind == EVENT_KEY_DOWN) [self type:[[UIPress alloc] initWithHost:event window:key].key];
}

- (BOOL)takeHostEvent {
    struct host_event event;
    if (!HOST(window_next_event, (word)&event)) return NO;
    if (is_closed) return YES;
    UIScreen *screen = [UIScreen mainScreen];
    switch (event.kind) {
    case EVENT_KEY_DOWN:
    case EVENT_KEY_UP:
    case EVENT_FLAGS: [self keyEvent:&event]; break;
    case EVENT_CLOSE: [self close]; break;
    case EVENT_RESIZED: [screen hostSize:CGSizeMake(event.width, event.height)]; break;
    case EVENT_SCALED: [screen hostScale:HOST(window_scale, SCREEN_WINDOW)]; break;
    case EVENT_ANSWERED: {
        UIAlertController *alert = alerts[@(event.window)];
        [alerts removeObjectForKey:@(event.window)];
        [alert answer:event.button];
        break;
    }
    // Another window of the desktop being active does not stop a program, as with
    // two programs side by side on an iPad.
    case EVENT_ACTIVE:
    case EVENT_STATE: break;
    case EVENT_INACTIVE:
        // Keys that are released elsewhere are never heard of.
        [touch_keys removeAllObjects];
        for (NSNumber *code in presses.allKeys) {
            struct host_event up = {.kind = EVENT_KEY_UP, .key = (word)code.unsignedIntegerValue};
            [self keyEvent:&up];
        }
        break;
    default:
        if (event.kind < EVENT_KEY_DOWN || (event.kind >= EVENT_OTHER_DOWN && event.kind < EVENT_CLOSE)) [self mouse:&event];
        break;
    }
    return YES;
}
static BOOL take_input(void) { return [shared takeHostEvent]; }

- (void)ask:(UIAlertController *)alert {
    word number = ++last_alert;
    alerts[@(number)] = alert;
    NSString *title = alert.title ? alert.title : @"", *message = alert.message ? alert.message : @"";
    HOST(window_alert, number, has_screen ? SCREEN_WINDOW : 0, (word)title.UTF8String, (word)message.UTF8String,
         (word)alert.buttonNames.UTF8String, alert.cancelButton);
}
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event {
    if (!target) target = [self.firstResponder ? self.firstResponder : key targetForAction:action withSender:sender];
    if (![target respondsToSelector:action]) return NO;
    ((void (*)(id, SEL, id, id))objc_msgSend)(target, action, sender, event);
    return YES;
}

// ---- Questions ----

- (UIInterfaceOrientation)statusBarOrientation {
    return uikit_orientation();
}
- (CGRect)statusBarFrame {
    return CGRectMake(0, 0, 0, 0);
}
- (NSUInteger)supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    return uikit_orientations();
}
- (BOOL)supportsMultipleScenes {
    return NO;
}
- (BOOL)canOpenURL:(NSURL *)url {
    return NO;
}
- (BOOL)openURL:(NSURL *)url {
    return NO;
}
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL succeeded))handler {
    if (handler) uikit_later(^{ handler(NO); });
}
// Apple's page gives no value for a program in the foreground.
- (NSTimeInterval)backgroundTimeRemaining {
    @synchronized(tasks) {
        if (!background_start) return __DBL_MAX__;
        NSTimeInterval left = background_start + BACKGROUND_TIME - CACurrentMediaTime();
        return left > 0 ? left : 0;
    }
}
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^)(void))handler {
    return [self beginBackgroundTaskWithName:nil expirationHandler:handler];
}
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(NSString *)name expirationHandler:(void (^)(void))handler {
    if (![self supportsBackground]) return UIBackgroundTaskInvalid;
    void (^kept)(void) = [handler ? handler : ^{} copy];
    @synchronized(tasks) {
        if (is_out_of_time) return UIBackgroundTaskInvalid;
        tasks[@(++last_task)] = kept;
        return last_task;
    }
}
- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)task {
    id handler; // goes without the lock
    @synchronized(tasks) {
        handler = tasks[@(task)];
        [tasks removeObjectForKey:@(task)];
    }
    if (handler && __atomic_load_n(&is_closed, __ATOMIC_ACQUIRE)) uikit_later(^{ [self endWithoutTasks]; });
}
- (void)beginReceivingRemoteControlEvents {
}
- (void)endReceivingRemoteControlEvents {
}
@end

// Without a storyboard, which Idunn cannot read: the delegate makes the windows.
int UIApplicationMain(int count, char *arguments[], NSString *application, NSString *delegate) {
    @autoreleasepool {
        Class class = application ? NSClassFromString(application) : [UIApplication class];
        if (!class) [NSException raise:NSInternalInconsistencyException format:@"there is no class %@ for the application", application];
        UIApplication *one = [class new];
        [one start];
        static id kept; // the application does not keep its delegate
        if (delegate) {
            Class delegate_class = NSClassFromString(delegate);
            if (!delegate_class) [NSException raise:NSInternalInconsistencyException format:@"there is no class %@ for the delegate", delegate];
            kept = delegate_class == class ? one : [delegate_class new];
            one.delegate = kept;
        }
        [one launch];
    }
    for (;;) {
        @autoreleasepool {
            [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
        }
    }
}
