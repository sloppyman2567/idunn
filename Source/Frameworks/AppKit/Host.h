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
