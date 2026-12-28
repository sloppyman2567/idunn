// What the files of our AppKit share.
#pragma once

#include "AppKit.h"
#include "HostWindow.h"

@interface NSEvent ()
- (instancetype)initWithHost:(const struct host_event *)event window:(NSWindow *)window;
@end
// The event after the monitors of the program saw it, or nil.
NSEvent *appkit_filter_event(NSEvent *event);
void appkit_note_mouse(NSEvent *event);
// The window that the mouse was in last, or nil.
NSWindow *appkit_mouse_window(void);
// Let CoreGraphics ask for the pointer and the keys, and tell which window has them, or nil.
void appkit_start_input(void);
void appkit_key_window_changed(NSWindow *window);
// Tell the program if the keys type something else now.
void appkit_check_layout(void);

@interface NSWindow ()
// Something that happened to the window itself.
- (void)hostEvent:(const struct host_event *)event;
- (void)setKey:(BOOL)key;
// Draw it soon, because something in it changed.
- (void)layersChanged;
// A view moved, so the cursor rectangles are made again before they are used.
- (void)cursorRectsChanged;
@end
@interface NSView ()
// The layer that shows this view, also if the program did not ask for one.
- (CALayer *)backing;
// Everything in it that draws has to do it again, for another scale or appearance.
- (void)redraw;
- (void)setWindow:(NSWindow *)window;
- (void)trackMouse:(NSEvent *)event;
- (void)matchLayer;
- (void)resetAllCursorRects;
- (void)discardAllCursorRects;
// The cursor at a place in the window, or nil. A view in front of another one wins.
- (NSCursor *)cursorAt:(NSPoint)place;
@end
@interface NSApplication ()
- (void)addWindow:(NSWindow *)window;
- (void)removeWindow:(NSWindow *)window;
- (void)windowIsKey:(NSWindow *)window;
- (void)windowIsNotKey:(NSWindow *)window;
// Ask in a dialog of the host, and wait for the number of the button.
- (NSUInteger)ask:(NSString *)title message:(NSString *)message buttons:(NSArray *)names cancel:(NSUInteger)cancel;
@end
@interface NSColor ()
// With the current appearance.
- (IdunnColor *)idunnColor;
@end
@interface NSAppearance ()
+ (void)idunnSetCurrent:(NSAppearance *)appearance;
@end
@interface NSImage ()
- (instancetype)initWithIdunnCanvas:(IdunnCanvas *)canvas;
- (IdunnCanvas *)idunnCanvas; // the finest one
@end
@interface NSImageRep ()
- (IdunnCanvas *)idunnCanvas; // as the pixels are now
@end
@interface NSCursor ()
+ (void)idunnShowIn:(NSWindow *)window;
@end
@interface IdunnCursorArea : NSObject {
    @public
    NSRect rect;
    NSCursor *cursor;
}
@end
// The numbers in a text such as {{1, 2}, {3, 4}} of a nib file. No if there are too few.
BOOL appkit_numbers(NSString *text, CGFloat *numbers, int count);
// Tell a delegate, if it has the method, and then the notification center.
void appkit_post(NSString *name, id object, id delegate, SEL selector);
