// The pointer that a program holds, and the keys that are down. Each line that it prints asks the test to do something
// with the mouse or the keyboard. Expected values are those of Apple's pages of CGAssociateMouseAndMouseCursorPosition ("the
// events your application receives have a constant absolute location but contain delta updates"),
// CGWarpMouseCursorPosition and CGEventSourceKeyState. Returns 42, or 1 after printing the line of the failed check.
#include "../Source/Frameworks/AppKit/AppKit.h"

int printf(const char *pattern, ...);
int fflush(void *file);
void exit(int code);
int CGAssociateMouseAndMouseCursorPosition(uint32_t connected);
int CGWarpMouseCursorPosition(CGPoint point);
_Bool CGEventSourceKeyState(int source, unsigned short key);

enum { KEY_A = 0, KEY_W = 13, KEY_SHIFT = 56, HARDWARE = 1 };

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

static CGFloat right, down; // how far the mouse moved, by its events
static NSPoint place;
static int moves, strays, drags, ups;
static NSMutableString *typed;

static BOOL is_same(NSPoint a, NSPoint b) { return a.x == b.x && a.y == b.y; }

@interface Area : NSView
@end
@implementation Area
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)note:(NSEvent *)event {
    right += event.deltaX;
    down += event.deltaY;
    if (moves++ && !is_same(place, event.locationInWindow)) strays++;
    place = event.locationInWindow;
}
- (void)mouseMoved:(NSEvent *)event {
    [self note:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    // As Roblox does it.
    [self.window makeFirstResponder:self];
    CHECK(!CGAssociateMouseAndMouseCursorPosition(NO));
}
- (void)rightMouseDragged:(NSEvent *)event {
    drags++;
    [self note:event];
}
- (void)rightMouseUp:(NSEvent *)event {
    ups++;
    CHECK(is_same(place, event.locationInWindow));
    CHECK(!CGAssociateMouseAndMouseCursorPosition(YES));
}
- (void)keyDown:(NSEvent *)event {
    if (!event.ARepeat) [typed appendString:event.characters];
}
- (void)keyUp:(NSEvent *)event {
}
@end

static void again(void) { right = down = moves = strays = drags = 0; }
// Asks for something, and takes events until it is there.
static BOOL after(const char *what, BOOL (^is_there)(void)) {
    printf("%s\n", what);
    fflush(NULL);
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!is_there()) {
        if ([end timeIntervalSinceNow] < 0) {
            printf("moved %g %g in %d, %d away, at %g %g\n", right, down, moves, strays, place.x, place.y);
            return NO;
        }
        NSEvent *event = [NSApp nextEventMatchingMask:~0ul untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
    return YES;
}
static BOOL is_down(unsigned short key) { return CGEventSourceKeyState(HARDWARE, key); }

static void check(NSWindow *window) {
    // Keys, also without looking at events.
    CHECK(!is_down(KEY_W) && !is_down(KEY_SHIFT) && !is_down(0xffff));
    CHECK(after("press w", ^{ return is_down(KEY_W); }) && !is_down(KEY_A));
    CHECK(after("press shift", ^{ return is_down(KEY_SHIFT); }) && is_down(KEY_W));
    CHECK(after("release both", ^{ return (BOOL)(!is_down(KEY_W) && !is_down(KEY_SHIFT)); }));

    // The pointer stays, but the mouse moves on, further than the window is wide.
    CHECK(after("move to 200 150", ^{ return (BOOL)(moves > 0 && place.x > 100); }));
    NSPoint home = place, mouse = [NSEvent mouseLocation];
    CHECK(!CGAssociateMouseAndMouseCursorPosition(NO));
    again();
    place = home;
    moves = 1;
    CHECK(after("move by 30 -20 20 times", ^{ return (BOOL)(right == 600 && down == -400); }));
    CHECK(!strays && is_same([NSEvent mouseLocation], mouse));
    CHECK(!CGAssociateMouseAndMouseCursorPosition(YES));
    CHECK(after("is at 200 150", ^{ return YES; }));
    again();
    CHECK(after("move to 210 160", ^{ return (BOOL)(place.x == home.x + 10); }) && place.y == home.y - 10);

    // The same with the right button, and keys go on.
    [typed setString:@""];
    again();
    NSPoint start = place;
    CHECK(after("press button", ^{ return (BOOL)(NSEvent.pressedMouseButtons == 2); }));
    CHECK(after("press w", ^{ return (BOOL)[typed isEqual:@"w"]; }));
    CHECK(after("move by -25 15 20 times", ^{ return (BOOL)(right == -500 && down == 300); }));
    CHECK(drags && !strays && is_same(place, start) && is_down(KEY_W));
    CHECK(after("release button", ^{ return (BOOL)(ups == 1); }));
    CHECK(after("release both", ^{ return (BOOL)!is_down(KEY_W); }));
    CHECK(after("press w", ^{ return (BOOL)[typed isEqual:@"ww"]; }));
    CHECK(after("release both", ^{ return (BOOL)!is_down(KEY_W); }));

    // Another place, counted from the top of the screen, without an event for the way there.
    again();
    NSPoint corner = [window convertPointToScreen:CGPointMake(20, 30)];
    corner.y = NSScreen.mainScreen.frame.size.height - corner.y;
    CHECK(!CGWarpMouseCursorPosition(corner));
    mouse = [window convertPointFromScreen:[NSEvent mouseLocation]];
    CHECK(mouse.x == 20 && mouse.y == 30);
    CHECK(after("move by 5 0 1 times", ^{ return (BOOL)(place.x == 25); }) && place.y == 30 && right == 5 && !down);
}

int main(int count, const char **arguments) {
    @autoreleasepool {
        typed = [NSMutableString string];
        // Nothing holds it before there is a window.
        CHECK(CGWarpMouseCursorPosition(CGPointMake(0, 0)) != 0);
        NSApplication *application = [NSApplication sharedApplication];
        [application setActivationPolicy:0];
        [application finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:CGRectMake(0, 0, 400, 300) styleMask:15 backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Mouse";
        window.contentView = [Area new];
        window.acceptsMouseMovedEvents = YES;
        [window makeFirstResponder:window.contentView];
        [window makeKeyAndOrderFront:nil];
        CHECK(after("focus", ^{ return (BOOL)(NSApp.keyWindow == window); }));
        check(window);
    }
    return 42;
}
