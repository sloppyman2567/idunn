// NSWindow. GTK owns the real window, and tells about changes with events.
//
// A program on Wayland does not know where its windows are, so the origin of a
// frame is only what the program set.
#include "Host.h"

double ceil(double x);

NSString *const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSString *const NSWindowDidResizeNotification = @"NSWindowDidResizeNotification";
NSString *const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSString *const NSWindowDidResignKeyNotification = @"NSWindowDidResignKeyNotification";
NSString *const NSWindowDidBecomeMainNotification = @"NSWindowDidBecomeMainNotification";
NSString *const NSWindowDidResignMainNotification = @"NSWindowDidResignMainNotification";
NSString *const NSWindowDidMiniaturizeNotification = @"NSWindowDidMiniaturizeNotification";
NSString *const NSWindowDidDeminiaturizeNotification = @"NSWindowDidDeminiaturizeNotification";
NSString *const NSWindowDidChangeBackingPropertiesNotification = @"NSWindowDidChangeBackingPropertiesNotification";
NSString *const NSWindowDidEnterFullScreenNotification = @"NSWindowDidEnterFullScreenNotification";
NSString *const NSWindowDidExitFullScreenNotification = @"NSWindowDidExitFullScreenNotification";

// The height of a title bar that programs count with.
static const CGFloat TITLE_BAR = 28;
enum { IS_VISIBLE = 1 << 1 }; // NSWindowOcclusionStateVisible

@implementation NSWindow {
    NSUInteger style;
    NSSize content;
    CGFloat scale;
    __weak NSResponder *first;
    // Who got the last button press, until it is released.
    NSView *pressed[3];
    // Closing must not free it twice.
    BOOL is_closed;
    // The views together, unless Metal has the window.
    IdunnCanvas *canvas;
    BOOL will_draw;
    // The next picture of an animation is planned.
    BOOL has_timer;
    // The cursor of the rectangle that the mouse is in.
    NSCursor *over;
    BOOL has_old_rects;
}
- (instancetype)init {
    return [self initWithContentRect:CGRectMake(0, 0, 100, 100) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
}
- (instancetype)initWithContentRect:(NSRect)rect
                          styleMask:(NSUInteger)mask
                            backing:(NSUInteger)backing
                              defer:(BOOL)defers
                             screen:(NSScreen *)screen {
    return [self initWithContentRect:rect styleMask:mask backing:backing defer:defers];
}
- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSUInteger)mask backing:(NSUInteger)backing defer:(BOOL)defers {
    static NSInteger last_number;
    if (!(self = [super init])) return nil;
    [NSApplication sharedApplication];
    style = mask;
    content = rect.size;
    _frame = [self frameRectForContentRect:rect];
    _windowNumber = ++last_number;
    _title = @"";
    _releasedWhenClosed = YES;
    _opaque = YES;
    _hasShadow = YES;
    _alphaValue = 1;
    _restorable = YES;
    _areCursorRectsEnabled = YES;
    _backgroundColor = [NSColor windowBackgroundColor];
    _contentMaxSize = _maxSize = CGSizeMake(__FLT_MAX__, __FLT_MAX__);
    first = self;
    HOST(window_create, (word)_windowNumber, (word)"", (word)content.width, (word)content.height, style);
    scale = [NSScreen mainScreen].backingScaleFactor;
    self.contentView = [[NSView alloc] initWithFrame:CGRectMake(0, 0, content.width, content.height)];
    [NSApp addWindow:self];
    return self;
}
- (void)dealloc {
    if (!is_closed) HOST(window_set, (word)_windowNumber, HOST_CLOSED);
}
- (NSResponder *)nextResponder {
    return NSApp;
}

// ---- Content ----

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    HOST(window_title, (word)_windowNumber, (word)_title.UTF8String);
}
- (NSUInteger)styleMask {
    return style;
}
- (void)setStyleMask:(NSUInteger)mask {
    style = mask;
    HOST(window_set, (word)_windowNumber, HOST_STYLE, mask);
}
- (void)setContentView:(NSView *)view {
    if (_contentView == view) return;
    [_contentView setWindow:nil];
    _contentView.nextResponder = nil;
    _contentView = view;
    view.nextResponder = self;
    view.frame = CGRectMake(0, 0, content.width, content.height);
    [view setWindow:self];
    [self layersChanged];
}

// ---- Drawing ----

- (void)setBackgroundColor:(NSColor *)color {
    _backgroundColor = [color copy];
    [self layersChanged];
}
- (void)setAppearance:(NSAppearance *)appearance {
    _appearance = appearance;
    [_contentView redraw];
    [self layersChanged];
}
- (NSAppearance *)effectiveAppearance {
    return _appearance ? _appearance : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
}
// Once, after the current event.
- (void)layersChanged {
    if (will_draw) return;
    will_draw = YES;
    [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes]
                                      block:^{
                                          self->will_draw = NO;
                                          [self draw];
                                      }];
}
- (void)draw {
    CALayer *root = [_contentView backing];
    if (!_visible || _miniaturized || !root || idunn_have_layers_metal(root)) return;
    NSUInteger width = (NSUInteger)ceil(content.width * scale), height = (NSUInteger)ceil(content.height * scale);
    if (canvas && canvas->pixels_wide == width && canvas->pixels_high == height) {
        [canvas clear];
    } else {
        canvas = [[IdunnCanvas alloc] initWithPixelsWide:width high:height];
    }
    NSAppearance *before = [NSAppearance currentDrawingAppearance];
    [NSAppearance idunnSetCurrent:self.effectiveAppearance];
    IdunnColor *background = _backgroundColor.idunnColor;
    [NSAppearance idunnSetCurrent:before];
    [canvas replace:CGRectMake(0, 0, width, height) color:background];
    double now = CACurrentMediaTime();
    idunn_draw_layers(root, canvas, scale, now);
    NSData *pixels = canvas.pixels;
    if (!pixels) return;
    HOST(window_picture, (word)_windowNumber, (word)pixels.bytes, width | height << 32, 4 * width, background && background->alpha >= 1,
         pixels.length);
    if (has_timer || !idunn_are_layers_animated(root, now)) return;
    has_timer = YES;
    __weak NSWindow *weak_self = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 / [NSScreen mainScreen].maximumFramesPerSecond
                                            repeats:NO
                                              block:^(NSTimer *own) {
                                                  NSWindow *window = weak_self;
                                                  if (!window) return;
                                                  window->has_timer = NO;
                                                  [window layersChanged];
                                              }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

// ---- Size ----

+ (NSRect)contentRectForFrameRect:(NSRect)frame styleMask:(NSUInteger)style {
    if (style & NSWindowStyleMaskTitled && !(style & NSWindowStyleMaskFullScreen)) frame.size.height -= TITLE_BAR;
    return frame;
}
+ (NSRect)frameRectForContentRect:(NSRect)content styleMask:(NSUInteger)style {
    if (style & NSWindowStyleMaskTitled && !(style & NSWindowStyleMaskFullScreen)) content.size.height += TITLE_BAR;
    return content;
}
- (NSRect)contentRectForFrameRect:(NSRect)frame {
    return [NSWindow contentRectForFrameRect:frame styleMask:style];
}
- (NSRect)frameRectForContentRect:(NSRect)rect {
    return [NSWindow frameRectForContentRect:rect styleMask:style];
}
- (void)takeContentSize:(NSSize)size {
    if (size.width == content.width && size.height == content.height) return;
    // The top left corner stays where it is.
    CGFloat top = _frame.origin.y + _frame.size.height;
    content = size;
    _frame.size = [self frameRectForContentRect:CGRectMake(0, 0, size.width, size.height)].size;
    _frame.origin.y = top - _frame.size.height;
    [_contentView setFrameSize:size];
    appkit_post(NSWindowDidResizeNotification, self, self.delegate, @selector(windowDidResize:));
}
- (void)setContentSize:(NSSize)size {
    HOST(window_set, (word)_windowNumber, HOST_SIZE, (word)size.width, (word)size.height);
    [self takeContentSize:size];
}
- (void)setFrame:(NSRect)frame display:(BOOL)displays {
    NSRect rect = [self contentRectForFrameRect:frame];
    [self setContentSize:rect.size];
    _frame.origin = frame.origin;
}
- (void)setFrame:(NSRect)frame display:(BOOL)displays animate:(BOOL)animates {
    [self setFrame:frame display:displays];
}
- (void)setFrameOrigin:(NSPoint)origin {
    _frame.origin = origin;
}
- (void)setFrameTopLeftPoint:(NSPoint)point {
    _frame.origin = CGPointMake(point.x, point.y - _frame.size.height);
}
- (void)center {
    NSRect all = [NSScreen mainScreen].visibleFrame;
    _frame.origin = CGPointMake(all.origin.x + (all.size.width - _frame.size.width) / 2, all.origin.y + (all.size.height - _frame.size.height) / 2);
}
- (CGFloat)backingScaleFactor {
    return scale;
}
- (NSScreen *)screen {
    return [NSScreen mainScreen];
}
- (NSRect)convertRectToBacking:(NSRect)rect {
    return CGRectMake(rect.origin.x * scale, rect.origin.y * scale, rect.size.width * scale, rect.size.height * scale);
}
- (NSRect)convertRectFromBacking:(NSRect)rect {
    return CGRectMake(rect.origin.x / scale, rect.origin.y / scale, rect.size.width / scale, rect.size.height / scale);
}
- (NSPoint)convertPointToScreen:(NSPoint)point {
    return CGPointMake(point.x + _frame.origin.x, point.y + _frame.origin.y);
}
- (NSPoint)convertPointFromScreen:(NSPoint)point {
    return CGPointMake(point.x - _frame.origin.x, point.y - _frame.origin.y);
}
- (NSRect)convertRectToScreen:(NSRect)rect {
    rect.origin = [self convertPointToScreen:rect.origin];
    return rect;
}
- (NSRect)convertRectFromScreen:(NSRect)rect {
    rect.origin = [self convertPointFromScreen:rect.origin];
    return rect;
}
// Only this program's windows are known. The key one is in front, and then the newer ones.
+ (NSInteger)windowNumberAtPoint:(NSPoint)point belowWindowWithWindowNumber:(NSInteger)number {
    NSMutableArray *order = [NSMutableArray array];
    for (NSWindow *window in NSApp.windows) [order insertObject:window atIndex:0];
    NSWindow *key = NSApp.keyWindow;
    if (key) {
        [order removeObjectIdenticalTo:key];
        [order insertObject:key atIndex:0];
    }
    BOOL is_below = !number;
    for (NSWindow *window in order) {
        BOOL can_hit = window.visible && !window.miniaturized && !window.ignoresMouseEvents;
        if (is_below && can_hit && NSPointInRect(point, window.frame)) return window.windowNumber;
        is_below |= window.windowNumber == number;
    }
    return 0;
}
- (NSPoint)mouseLocationOutsideOfEventStream {
    return [self convertPointFromScreen:[NSEvent mouseLocation]];
}

// ---- Cursors ----

- (void)enableCursorRects {
    _areCursorRectsEnabled = YES;
}
- (void)disableCursorRects {
    _areCursorRectsEnabled = NO;
}
- (void)discardCursorRects {
    [_contentView discardAllCursorRects];
}
- (void)resetCursorRects {
    has_old_rects = NO;
    [self discardCursorRects];
    [_contentView resetAllCursorRects];
}
- (void)cursorRectsChanged {
    has_old_rects = YES;
}
- (void)invalidateCursorRectsForView:(NSView *)view {
    if (view.window != self) return;
    if (!self.keyWindow) {
        has_old_rects = YES;
        return;
    }
    [view discardCursorRects];
    [view resetCursorRects];
    if (appkit_mouse_window() == self) [self showCursorAt:self.mouseLocationOutsideOfEventStream];
}
// Only a change of the rectangle changes the cursor, so one that the program set stays.
- (void)showCursorAt:(NSPoint)place {
    if (!_areCursorRectsEnabled || !self.keyWindow) return;
    if (has_old_rects) [self resetCursorRects];
    NSCursor *found = [_contentView cursorAt:place];
    if (found == over) return;
    over = found;
    [found ?: [NSCursor arrowCursor] set];
}

// ---- Showing ----

- (BOOL)isKeyWindow {
    return NSApp.keyWindow == self;
}
- (BOOL)isMainWindow {
    return NSApp.mainWindow == self;
}
- (BOOL)canBecomeKeyWindow {
    return (style & (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)) != 0;
}
- (BOOL)canBecomeMainWindow {
    return _visible && (style & (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)) != 0;
}
- (NSUInteger)occlusionState {
    return _visible && !_miniaturized ? IS_VISIBLE : 0;
}
- (void)orderFront:(id)sender {
    if (is_closed) {
        // It opens again.
        is_closed = NO;
        HOST(window_create, (word)_windowNumber, (word)_title.UTF8String, (word)content.width, (word)content.height, style);
        [NSApp addWindow:self];
    }
    _visible = YES;
    HOST(window_set, (word)_windowNumber, HOST_VISIBLE, YES);
    [self layersChanged];
}
- (void)orderFrontRegardless {
    [self orderFront:nil];
}
- (void)makeKeyAndOrderFront:(id)sender {
    [self orderFront:sender];
    [self makeKeyWindow];
}
- (void)makeKeyWindow {
    if (self.canBecomeKeyWindow) [NSApp windowIsKey:self];
}
- (void)makeMainWindow {
    [self makeKeyWindow];
}
- (void)setKey:(BOOL)key {
    if (key) {
        [self cursorRectsChanged];
        appkit_post(NSWindowDidBecomeKeyNotification, self, self.delegate, @selector(windowDidBecomeKey:));
        appkit_post(NSWindowDidBecomeMainNotification, self, self.delegate, @selector(windowDidBecomeMain:));
    } else {
        appkit_post(NSWindowDidResignKeyNotification, self, self.delegate, @selector(windowDidResignKey:));
        appkit_post(NSWindowDidResignMainNotification, self, self.delegate, @selector(windowDidResignMain:));
    }
}
- (void)orderOut:(id)sender {
    if (!_visible) return;
    _visible = NO;
    HOST(window_set, (word)_windowNumber, HOST_VISIBLE, NO);
    [NSApp windowIsNotKey:self];
}
- (void)close {
    if (is_closed) return;
    NSWindow *kept = self;
    is_closed = YES;
    appkit_post(NSWindowWillCloseNotification, self, self.delegate, @selector(windowWillClose:));
    _visible = NO;
    HOST(window_set, (word)_windowNumber, HOST_CLOSED);
    [NSApp windowIsNotKey:self];
    [NSApp removeWindow:self];
    // The reference that the program got when it created the window.
    if (_releasedWhenClosed) (void)(__bridge_transfer id)(__bridge void *)kept;
}
- (void)performClose:(id)sender {
    if (!(style & NSWindowStyleMaskClosable)) return NSBeep();
    id<NSWindowDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) return;
    [self close];
}
- (void)miniaturize:(id)sender {
    if (_miniaturized) return;
    _miniaturized = YES;
    HOST(window_set, (word)_windowNumber, HOST_MINIATURIZED, YES);
    appkit_post(NSWindowDidMiniaturizeNotification, self, self.delegate, @selector(windowDidMiniaturize:));
}
- (void)deminiaturize:(id)sender {
    if (!_miniaturized) return;
    HOST(window_set, (word)_windowNumber, HOST_MINIATURIZED, NO);
    [self wasDeminiaturized];
}
// The host does not tell when the user brings a window back, but then it is active.
- (void)wasDeminiaturized {
    if (!_miniaturized) return;
    _miniaturized = NO;
    [self layersChanged];
    appkit_post(NSWindowDidDeminiaturizeNotification, self, self.delegate, @selector(windowDidDeminiaturize:));
}
- (void)zoom:(id)sender {
    HOST(window_set, (word)_windowNumber, HOST_ZOOMED, !_zoomed);
}
- (void)toggleFullScreen:(id)sender {
    HOST(window_set, (word)_windowNumber, HOST_FULL_SCREEN, !(style & NSWindowStyleMaskFullScreen));
}
- (void)display {
    [_contentView display];
}
- (void)update {
}

- (void)hostEvent:(const struct host_event *)event {
    switch (event->kind) {
    case EVENT_CLOSE: [self performClose:self]; break;
    case EVENT_RESIZED: [self takeContentSize:CGSizeMake(event->width, event->height)]; break;
    case EVENT_ACTIVE:
        [self wasDeminiaturized];
        [NSApp windowIsKey:self];
        break;
    case EVENT_INACTIVE: [NSApp windowIsNotKey:self]; break;
    case EVENT_SCALED: {
        CGFloat new = HOST(window_scale, (word)_windowNumber);
        if (new == scale) break;
        scale = new;
        [_contentView redraw];
        [self layersChanged];
        [_contentView viewDidChangeBackingProperties];
        appkit_post(NSWindowDidChangeBackingPropertiesNotification, self, self.delegate, @selector(windowDidChangeBackingProperties:));
        break;
    }
    case EVENT_STATE: {
        BOOL is_full = event->flags & 1, was_full = (style & NSWindowStyleMaskFullScreen) != 0;
        _zoomed = (event->flags & 2) != 0;
        if (is_full == was_full) break;
        style ^= NSWindowStyleMaskFullScreen;
        if (is_full) {
            appkit_post(NSWindowDidEnterFullScreenNotification, self, self.delegate, @selector(windowDidEnterFullScreen:));
        } else {
            appkit_post(NSWindowDidExitFullScreenNotification, self, self.delegate, @selector(windowDidExitFullScreen:));
        }
        break;
    }
    }
}

// ---- Events ----

- (NSResponder *)firstResponder {
    NSResponder *responder = first;
    return responder ? responder : self;
}
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    NSResponder *old = self.firstResponder;
    if (!responder) responder = self;
    if (old == responder) return YES;
    if (old != self && ![old resignFirstResponder]) return NO;
    first = self;
    if (responder == self) return YES;
    // Whoever calls this asks for acceptsFirstResponder (this method's page). A view that does not accept can still pass the
    // keys on to another one while it gets them, as Roblox's does.
    first = responder;
    if (![responder becomeFirstResponder] && first == responder) first = self;
    return YES;
}
// The view under the mouse gets a press, and then everything until the release.
- (NSView *)pressedView:(NSEvent *)event slot:(int)slot down:(BOOL)down up:(BOOL)up {
    if (down) {
        NSView *view = [_contentView hitTest:event.locationInWindow];
        pressed[slot] = view;
        if (slot == 0 && view != first && view.acceptsFirstResponder) [self makeFirstResponder:view];
    }
    NSView *view = pressed[slot];
    if (up) pressed[slot] = nil;
    return view;
}
- (void)sendEvent:(NSEvent *)event {
    NSResponder *focus = self.firstResponder;
#define MOUSE(number, Down, Up, Dragged, when_down, when_up, when_dragged)                                             \
    case Down: [[self pressedView:event slot:number down:YES up:NO] when_down:event]; break;                           \
    case Up: [[self pressedView:event slot:number down:NO up:YES] when_up:event]; break;                               \
    case Dragged: [[self pressedView:event slot:number down:NO up:NO] when_dragged:event]; break;
    if (_ignoresMouseEvents && !(event.type >= NSEventTypeKeyDown && event.type <= NSEventTypeFlagsChanged)) return;
    switch (event.type) {
        MOUSE(0, NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp, NSEventTypeLeftMouseDragged, mouseDown, mouseUp, mouseDragged)
        MOUSE(1, NSEventTypeRightMouseDown, NSEventTypeRightMouseUp, NSEventTypeRightMouseDragged, rightMouseDown, rightMouseUp,
              rightMouseDragged)
        MOUSE(2, NSEventTypeOtherMouseDown, NSEventTypeOtherMouseUp, NSEventTypeOtherMouseDragged, otherMouseDown, otherMouseUp,
              otherMouseDragged)
    case NSEventTypeMouseMoved:
        if (_acceptsMouseMovedEvents) [focus mouseMoved:event];
        [_contentView trackMouse:event];
        [self showCursorAt:event.locationInWindow];
        break;
    case NSEventTypeMouseEntered:
        [_contentView trackMouse:event];
        [self showCursorAt:event.locationInWindow];
        break;
    case NSEventTypeMouseExited: [_contentView trackMouse:event]; break;
    case NSEventTypeScrollWheel: [[_contentView hitTest:event.locationInWindow] scrollWheel:event]; break;
    case NSEventTypeKeyDown: [focus keyDown:event]; break;
    case NSEventTypeKeyUp: [focus keyUp:event]; break;
    case NSEventTypeFlagsChanged: [focus flagsChanged:event]; break;
    default: break;
    }
}
@end

// Its default values are from Apple's page of the class.
@implementation NSPanel
- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSUInteger)mask backing:(NSUInteger)backing defer:(BOOL)defers {
    if ((self = [super initWithContentRect:rect styleMask:mask backing:backing defer:defers])) {
        self.releasedWhenClosed = NO;
        self.hidesOnDeactivate = YES;
    }
    return self;
}
- (BOOL)canBecomeMainWindow {
    return NO;
}
@end
