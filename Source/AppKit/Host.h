// The way from the guest's AppKit to the host, and what our files share.
#pragma once

#include "AppKit.h"

enum {
#define BRIDGED(name, signature) number_##name,
#include "Bridge.def"
#undef BRIDGED
};
word appkit_call(word number, const word *arguments);
#define HOST(name, ...) appkit_call(number_##name, (const word[6]){__VA_ARGS__})

// For window_set. Source/HostWindow.rs has the same numbers.
enum host_setting {
    HOST_SIZE,
    HOST_VISIBLE,
    HOST_STYLE,
    HOST_FULL_SCREEN,
    HOST_ZOOMED,
    HOST_MINIATURIZED,
    HOST_CLOSED,
};
// Kinds of events that are not those of NSEvent.
enum { EVENT_CLOSE = 100, EVENT_RESIZED, EVENT_ACTIVE, EVENT_INACTIVE, EVENT_SCALED, EVENT_STATE };
enum { EVENT_REPEATED = 1, EVENT_PRECISE = 2 };

struct host_event {
    word kind, window;
    // From the top left corner of the content.
    double x, y;
    word button, clicks, key, modifiers;
    double scroll_x, scroll_y;
    word flags;
    double seconds;
    word character, plain_character, width, height;
};
struct host_screen {
    double x, y, width, height, scale, refresh_rate;
};

@interface NSEvent ()
- (instancetype)initWithHost:(const struct host_event *)event window:(NSWindow *)window;
@end
// The event after the monitors of the program saw it, or nil.
NSEvent *appkit_filter_event(NSEvent *event);
void appkit_note_mouse(NSEvent *event);

@interface NSWindow ()
// Something that happened to the window itself.
- (void)hostEvent:(const struct host_event *)event;
- (void)setKey:(BOOL)key;
@end
@interface NSView ()
- (void)setWindow:(NSWindow *)window;
- (void)trackMouse:(NSEvent *)event;
- (void)matchLayer;
@end
@interface NSApplication ()
- (void)addWindow:(NSWindow *)window;
- (void)removeWindow:(NSWindow *)window;
- (void)windowIsKey:(NSWindow *)window;
- (void)windowIsNotKey:(NSWindow *)window;
@end
// Tell a delegate, if it has the method, and then the notification center.
void appkit_post(NSString *name, id object, id delegate, SEL selector);
