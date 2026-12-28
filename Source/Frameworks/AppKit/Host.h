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

@interface NSWindow ()
// Something that happened to the window itself.
- (void)hostEvent:(const struct host_event *)event;
- (void)setKey:(BOOL)key;
// Draw it soon, because something in it changed.
- (void)layersChanged;
@end
@interface NSView ()
// The layer that shows this view, also if the program did not ask for one.
- (CALayer *)backing;
// Everything in it that draws has to do it again, for another scale or appearance.
- (void)redraw;
- (void)setWindow:(NSWindow *)window;
- (void)trackMouse:(NSEvent *)event;
- (void)matchLayer;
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
// The numbers in a text such as {{1, 2}, {3, 4}} of a nib file. No if there are too few.
BOOL appkit_numbers(NSString *text, CGFloat *numbers, int count);
// Tell a delegate, if it has the method, and then the notification center.
void appkit_post(NSString *name, id object, id delegate, SEL selector);
