// NSApplication: the event loop, and the windows.
#include "Host.h"

void exit(int code);

NSApplication *NSApp;
// NSAppKitVersionNumber14_0, the macOS that sysctl reports (objc2-app-kit has the list).
const double NSAppKitVersionNumber = 2487;
NSString *const NSEventTrackingRunLoopMode = @"NSEventTrackingRunLoopMode";
NSString *const NSModalPanelRunLoopMode = @"NSModalPanelRunLoopMode";
NSString *const NSApplicationWillFinishLaunchingNotification = @"NSApplicationWillFinishLaunchingNotification";
NSString *const NSApplicationDidFinishLaunchingNotification = @"NSApplicationDidFinishLaunchingNotification";
NSString *const NSApplicationDidBecomeActiveNotification = @"NSApplicationDidBecomeActiveNotification";
NSString *const NSApplicationDidResignActiveNotification = @"NSApplicationDidResignActiveNotification";
NSString *const NSApplicationWillTerminateNotification = @"NSApplicationWillTerminateNotification";

static void show_picture(word window, const struct idunn_picture *picture) {
    if (picture->shared_texture) {
        HOST(window_show, window, picture->shared_texture, picture->is_opaque);
        return;
    }
    HOST(window_picture, window, (word)picture->pixels, picture->width | picture->height << 32, picture->row_bytes, picture->is_opaque,
         picture->row_bytes * picture->height);
}
static enum idunn_shares window_shares(word window) { return (enum idunn_shares)HOST(window_shares, window); }
static BOOL wait_for_window(word window) { return HOST(window_ready, window) != 0; }
static void window_changed(word window) {
    if ([NSThread isMainThread]) {
        [[NSApp windowWithWindowNumber:(NSInteger)window] layersChanged];
    } else {
        [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes] block:^{ window_changed(window); }];
    }
}

@implementation NSApplication {
    // All that are not closed. They stay here even if the program lets go of them.
    NSMutableArray *windows;
    // Events that are not from the host yet to come.
    NSMutableArray *waiting;
    __weak NSWindow *key;
    int descriptor;
    BOOL is_stopped, is_launched, asks_to_close;
    // Dialogs that wait for an answer, and the answers.
    NSMutableDictionary *answers;
    word last_dialog;
}
+ (NSApplication *)sharedApplication {
    if (!NSApp) {
        // It sets NSApp itself, because a program's init can already use it.
        (void)[self new];
        [NSApp start];
    }
    return NSApp;
}
- (instancetype)init {
    if ((self = [super init])) {
        NSApp = self;
        windows = [NSMutableArray array];
        waiting = [NSMutableArray array];
        answers = [NSMutableDictionary dictionary];
        last_dialog = 1ul << 32; // not the number of a window
        _activationPolicy = 2; // not in the Dock, until the program says so
    }
    return self;
}
- (void)start {
    if (!HOST(window_start, (word)[NSProcessInfo processInfo].processName.UTF8String)) {
        NSLog(@"there is no display to open windows on");
        exit(1);
    }
    descriptor = (int)HOST(window_events, 0);
    idunn_show_picture = show_picture;
    idunn_window_shares = window_shares;
    idunn_wait_for_window = wait_for_window;
    idunn_window_changed = window_changed;
    appkit_start_input();
    idunn_add_common_mode(NSEventTrackingRunLoopMode);
    idunn_add_common_mode(NSModalPanelRunLoopMode);
    self.applicationIconImage = nil;
}
// Without one of its own, the program has the icon of its bundle.
- (void)setApplicationIconImage:(NSImage *)image {
    if (!image) {
        IdunnCanvas *own = idunn_app_icon();
        image = own ? [[NSImage alloc] initWithIdunnCanvas:own] : nil;
    }
    _applicationIconImage = image;
    show_icon(image.idunnCanvas, 0);
}

// ---- Windows ----

- (NSArray *)windows {
    return [windows copy];
}
- (void)addWindow:(NSWindow *)window {
    [windows addObject:window];
    [NSCursor idunnShowIn:window];
}
- (void)removeWindow:(NSWindow *)window {
    [windows removeObjectIdenticalTo:window];
    asks_to_close = YES;
}
- (NSWindow *)windowWithWindowNumber:(NSInteger)number {
    for (NSWindow *window in windows) {
        if (window.windowNumber == number) return window;
    }
    return nil;
}
- (NSWindow *)keyWindow {
    return key;
}
- (NSWindow *)mainWindow {
    return key;
}
- (void)windowIsKey:(NSWindow *)window {
    NSWindow *old = key;
    if (old == window) return;
    key = window;
    appkit_key_window_changed(window);
    [old setKey:NO];
    if (!_active) {
        _active = YES;
        appkit_post(NSApplicationDidBecomeActiveNotification, self, self.delegate, @selector(applicationDidBecomeActive:));
    }
    [window setKey:YES];
}
- (void)windowIsNotKey:(NSWindow *)window {
    if (key != window) return;
    key = nil;
    appkit_key_window_changed(nil);
    [window setKey:NO];
}
- (void)updateWindows {
    for (NSWindow *window in self.windows) {
        if (window.visible) [window update];
    }
}
// Another window can become active right after one that was, so this waits for
// all events.
- (void)settle {
    if (_active && !key && is_launched) {
        BOOL has_visible = NO;
        for (NSWindow *window in windows) has_visible |= window.visible;
        _active = NO;
        if (has_visible) appkit_post(NSApplicationDidResignActiveNotification, self, self.delegate, @selector(applicationDidResignActive:));
    }
    if (!asks_to_close) return;
    asks_to_close = NO;
    for (NSWindow *window in windows) {
        if (window.visible) return;
    }
    id<NSApplicationDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)] &&
        [delegate applicationShouldTerminateAfterLastWindowClosed:self]) {
        [self terminate:self];
    }
}

// ---- Events ----

// Take one event from the host. What happens to a window itself is done here
// and is no event for the program.
- (BOOL)takeHostEvent {
    struct host_event event;
    if (!HOST(window_next_event, (word)&event)) return NO;
    if (event.kind == EVENT_ANSWERED) {
        answers[@(event.window)] = @(event.button);
        return YES;
    }
    if (event.kind == EVENT_LAYOUT_CHANGED) {
        appkit_check_layout();
        return YES;
    }
    NSWindow *window = [self windowWithWindowNumber:(NSInteger)event.window];
    if (!window) return YES;
    if (event.kind >= EVENT_CLOSE) {
        [window hostEvent:&event];
        return YES;
    }
    NSEvent *new = [[NSEvent alloc] initWithHost:&event window:window];
    appkit_note_mouse(new);
    [waiting addObject:new];
    return YES;
}
- (NSEvent *)nextEventMatchingMask:(NSUInteger)mask untilDate:(NSDate *)limit inMode:(NSString *)mode dequeue:(BOOL)removes {
    for (BOOL is_last = NO;;) {
        while ([self takeHostEvent]) {
        }
        [self settle];
        NSEvent *found = nil;
        @synchronized(waiting) {
            for (NSUInteger i = 0; i < waiting.count && !found; i++) {
                NSEvent *event = waiting[i];
                if (!(mask >> event.type & 1)) continue;
                found = event;
                if (removes) [waiting removeObjectAtIndex:i];
            }
        }
        if (found && removes) {
            // A monitor can change an event, or keep it.
            found = appkit_filter_event(found);
            if (!found) continue;
            _currentEvent = found;
        }
        if (found || is_last) return found;
        // Timers get their turn even without time to wait.
        is_last = !limit || limit.timeIntervalSinceNow <= 0;
        idunn_run_loop_step([NSRunLoop currentRunLoop], mode, limit, descriptor);
    }
}
- (void)postEvent:(NSEvent *)event atStart:(BOOL)first {
    @synchronized(waiting) {
        [waiting insertObject:event atIndex:first ? 0 : waiting.count];
    }
    // Other threads may post too.
    [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes] block:^{}];
}
- (void)discardEventsMatchingMask:(NSUInteger)mask beforeEvent:(NSEvent *)last {
    @synchronized(waiting) {
        for (NSUInteger i = 0; i < waiting.count;) {
            NSEvent *event = waiting[i];
            if (event == last) break;
            if (mask >> event.type & 1) {
                [waiting removeObjectAtIndex:i];
            } else {
                i++;
            }
        }
    }
}
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown && event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
        if ([event.window.contentView performKeyEquivalent:event] || [self.mainMenu performKeyEquivalent:event]) return;
    }
    [event.window sendEvent:event];
}
- (id)targetForAction:(SEL)action to:(id)target from:(id)sender {
    if (target) return [target respondsToSelector:action] ? target : nil;
    for (NSResponder *responder = key.firstResponder; responder; responder = responder.nextResponder) {
        if ([responder respondsToSelector:action]) return responder;
        if (responder == key && [key.delegate respondsToSelector:action]) return key.delegate;
    }
    if ([self respondsToSelector:action]) return self;
    return [self.delegate respondsToSelector:action] ? self.delegate : nil;
}
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender {
    id found = [self targetForAction:action to:target from:sender];
    if (!found) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(found, action, sender);
    return YES;
}

// The host does not let the user touch the window under the dialog. Timers and other work go on.
- (NSUInteger)ask:(NSString *)title message:(NSString *)message buttons:(NSArray *)names cancel:(NSUInteger)cancel {
    NSNumber *number = @(++last_dialog);
    HOST(window_alert, number.unsignedLongValue, (word)key.windowNumber, (word)title.UTF8String, (word)message.UTF8String,
         (word)[names componentsJoinedByString:@"\n"].UTF8String, cancel);
    NSNumber *answer = nil;
    while (!answer) {
        @autoreleasepool {
            while ([self takeHostEvent]) {
            }
            [self settle];
            answer = answers[number];
            if (!answer) idunn_run_loop_step([NSRunLoop currentRunLoop], NSModalPanelRunLoopMode, [NSDate distantFuture], descriptor);
        }
    }
    [answers removeObjectForKey:number];
    return answer.unsignedIntegerValue;
}

// ---- From start to end ----

- (void)finishLaunching {
    if (is_launched) return;
    is_launched = YES;
    appkit_post(NSApplicationWillFinishLaunchingNotification, self, self.delegate, @selector(applicationWillFinishLaunching:));
    // The loop posts the other one with its first events.
    [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes]
                                      block:^{
                                          appkit_post(NSApplicationDidFinishLaunchingNotification, self, self.delegate,
                                                      @selector(applicationDidFinishLaunching:));
                                      }];
}
- (void)run {
    [self finishLaunching];
    BOOL was_running = _running;
    _running = YES;
    is_stopped = NO;
    while (!is_stopped) {
        @autoreleasepool {
            NSEvent *event = [self nextEventMatchingMask:NSEventMaskAny
                                               untilDate:[NSDate distantFuture]
                                                  inMode:NSDefaultRunLoopMode
                                                 dequeue:YES];
            if (event) [self sendEvent:event];
            [self updateWindows];
        }
    }
    is_stopped = NO;
    _running = was_running;
}
// The loop looks after its next event.
- (void)stop:(id)sender {
    is_stopped = YES;
}
- (void)terminate:(id)sender {
    id<NSApplicationDelegate> delegate = self.delegate;
    NSUInteger answer = NSTerminateNow;
    if ([delegate respondsToSelector:@selector(applicationShouldTerminate:)]) answer = [delegate applicationShouldTerminate:self];
    if (answer == NSTerminateNow) [self replyToApplicationShouldTerminate:YES];
}
- (void)replyToApplicationShouldTerminate:(BOOL)terminates {
    if (!terminates) return;
    appkit_post(NSApplicationWillTerminateNotification, self, self.delegate, @selector(applicationWillTerminate:));
    exit(0);
}
- (BOOL)setActivationPolicy:(NSInteger)policy {
    _activationPolicy = policy;
    return YES;
}
// The desktop decides which window is active.
- (void)activateIgnoringOtherApps:(BOOL)ignores {
}
- (void)activate {
}
- (void)hide:(id)sender {
    _hidden = YES;
    for (NSWindow *window in self.windows) {
        if (window.visible) HOST(window_set, (word)window.windowNumber, HOST_VISIBLE, NO);
    }
}
- (void)unhide:(id)sender {
    _hidden = NO;
    for (NSWindow *window in self.windows) {
        if (window.visible) HOST(window_set, (word)window.windowNumber, HOST_VISIBLE, YES);
    }
}
- (void)hideOtherApplications:(id)sender {
}
- (void)unhideAllApplications:(id)sender {
}
@end

int NSApplicationMain(int count, const char *arguments[]) {
    @autoreleasepool {
        NSBundle *bundle = [NSBundle mainBundle];
        Class class = NSClassFromString([bundle objectForInfoDictionaryKey:@"NSPrincipalClass"]);
        if (![class isSubclassOfClass:[NSApplication class]]) class = [NSApplication class];
        NSApplication *application = [class sharedApplication];
        NSString *nib = [bundle objectForInfoDictionaryKey:@"NSMainNibFile"];
        // Without it the program may still do something, so go on after the message.
        NSArray *objects = nil;
        if (nib.length) [bundle loadNibNamed:nib owner:application topLevelObjects:&objects];
        // They stay until the end. Nobody else holds the delegate, for example.
        (void)(__bridge_retained void *)objects;
        [application run];
    }
    return 0;
}
BOOL NSApplicationLoad(void) { return [NSApplication sharedApplication] != nil; }
