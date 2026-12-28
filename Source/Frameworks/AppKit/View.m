// NSView: a tree of rectangles that get events. Every view has a layer that shows it, but the
// program only sees the layers that it asked for. What drawRect: draws stays in the layer.
#include "Host.h"

_Bool CGRectEqualToRect(CGRect left, CGRect right);
double ceil(double x);
IMP class_getMethodImplementation(Class class, SEL name);

@implementation NSTrackingArea
- (instancetype)initWithRect:(NSRect)rect options:(NSUInteger)options owner:(id)owner userInfo:(NSDictionary *)info {
    if ((self = [super init])) {
        _rect = rect;
        _options = options;
        _owner = owner;
        _userInfo = [info copy];
    }
    return self;
}
@end

@implementation NSView {
    NSMutableArray *children, *areas;
    // The areas that the mouse is in.
    NSMutableArray *entered;
    __weak NSWindow *_window;
    __weak NSView *_superview;
    CALayer *backing;
    // The program asked for the layer, or brought it.
    BOOL has_layer, hosts_layer;
    BOOL is_updating_areas;
    NSMutableArray *cursor_areas;
}
@synthesize window = _window, superview = _superview;

- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector {
    return [CADisplayLink displayLinkWithTarget:target selector:selector];
}

- (instancetype)init {
    return [self initWithFrame:CGRectMake(0, 0, 0, 0)];
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super init])) {
        children = [NSMutableArray array];
        areas = [NSMutableArray array];
        entered = [NSMutableArray array];
        _frame = frame;
        _bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
        _autoresizesSubviews = YES;
        _alphaValue = 1;
        backing = [CALayer layer];
        [self matchLayer];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    CGFloat frame[4] = {0, 0, 0, 0};
    if (!appkit_numbers([coder decodeObjectForKey:@"NSFrame"], frame, 4)) appkit_numbers([coder decodeObjectForKey:@"NSFrameSize"], frame + 2, 2);
    if (!(self = [self initWithFrame:CGRectMake(frame[0], frame[1], frame[2], frame[3])])) return nil;
    // The numbers of these are from viraptor/ibtool.
    enum { AUTORESIZES_SUBVIEWS = 0x100, IS_HIDDEN = 1u << 31 };
    unsigned flags = (unsigned)[coder decodeInt64ForKey:@"NSvFlags"];
    self.autoresizingMask = flags & 0x3f;
    self.autoresizesSubviews = (flags & AUTORESIZES_SUBVIEWS) != 0;
    self.hidden = (flags & IS_HIDDEN) != 0;
    self.identifier = [coder decodeObjectForKey:@"NSReuseIdentifierKey"];
    self.tag = [coder decodeIntegerForKey:@"NSTag"];
    self.appearance = [coder decodeObjectForKey:@"NSAppearance"];
    if ([coder decodeBoolForKey:@"NSViewIsLayerTreeHost"]) self.wantsLayer = YES;
    for (NSView *view in [coder decodeObjectForKey:@"NSSubviews"]) {
        if ([view isKindOfClass:[NSView class]]) [self addSubview:view];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot archive views"];
}
- (BOOL)isFlipped {
    return NO;
}
- (BOOL)isOpaque {
    return NO;
}
- (BOOL)wantsUpdateLayer {
    return NO;
}
- (BOOL)mouseDownCanMoveWindow {
    return !self.isOpaque;
}
- (NSRect)visibleRect {
    return _bounds;
}

// ---- The tree ----

- (NSArray *)subviews {
    return [children copy];
}
- (void)setWindow:(NSWindow *)window {
    if (_window == window) return;
    [self viewWillMoveToWindow:window];
    if (_window) [self discardCursorRects];
    [_window cursorRectsChanged];
    [window cursorRectsChanged];
    _window = window;
    [entered removeAllObjects];
    for (NSView *view in self.subviews) [view setWindow:window];
    [self matchLayer];
    [self viewDidMoveToWindow];
    if (!window) return;
    [self updateTrackingAreas];
    if (self.drawsItself) self.needsDisplay = YES;
}
- (void)addSubview:(NSView *)view {
    if (!view || view == self) [NSException raise:NSInvalidArgumentException format:@"%@ cannot be a subview", view];
    [view removeFromSuperview];
    [view viewWillMoveToSuperview:self];
    [children addObject:view];
    view->_superview = self;
    view.nextResponder = self;
    // The views in a view with a layer have layers too.
    if (_wantsLayer || has_layer) view.wantsLayer = YES;
    [backing addSublayer:view->backing];
    [view matchLayer];
    [view setWindow:_window];
    [view viewDidMoveToSuperview];
}
- (void)removeFromSuperview {
    NSView *parent = _superview;
    if (!parent) return;
    [self viewWillMoveToSuperview:nil];
    NSView *kept = self;
    [backing removeFromSuperlayer];
    [parent->children removeObjectIdenticalTo:kept];
    _superview = nil;
    self.nextResponder = nil;
    [self setWindow:nil];
    [self viewDidMoveToSuperview];
}
- (BOOL)isDescendantOf:(NSView *)view {
    for (NSView *own = self; own; own = own->_superview) {
        if (own == view) return YES;
    }
    return NO;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
}
- (void)viewDidMoveToWindow {
}
- (void)viewWillMoveToSuperview:(NSView *)view {
}
- (void)viewDidMoveToSuperview {
}
- (void)viewDidChangeBackingProperties {
}
- (void)viewWillStartLiveResize {
}
- (void)viewDidEndLiveResize {
}

// ---- Size ----

- (void)setFrame:(NSRect)frame {
    [self setFrameOrigin:frame.origin];
    [self setFrameSize:frame.size];
}
- (void)setFrameOrigin:(NSPoint)origin {
    _frame.origin = origin;
    [_window cursorRectsChanged];
    [self matchLayer];
}
- (void)setFrameSize:(NSSize)size {
    NSSize old = _frame.size;
    _frame.size = _bounds.size = size;
    [self matchLayer];
    if (old.width == size.width && old.height == size.height) return;
    if (_window && self.drawsItself) self.needsDisplay = YES;
    if (_autoresizesSubviews) [self resizeSubviewsWithOldSize:old];
    [_window cursorRectsChanged];
    if (_window) [self updateTrackingAreas];
}
- (void)resizeSubviewsWithOldSize:(NSSize)size {
    for (NSView *view in self.subviews) [view resizeWithOldSuperviewSize:size];
}
// Share what one side gained among the parts of it that can change.
static void resize_side(CGFloat *start, CGFloat *length, CGFloat gained, BOOL before, BOOL self_, BOOL after) {
    int parts = before + self_ + after;
    if (!parts) return;
    if (before) *start += gained / parts;
    if (self_) *length = *length + gained / parts > 0 ? *length + gained / parts : 0;
}
- (void)resizeWithOldSuperviewSize:(NSSize)old {
    NSSize new = _superview.bounds.size;
    NSUInteger mask = _autoresizingMask;
    NSRect frame = _frame;
    resize_side(&frame.origin.x, &frame.size.width, new.width - old.width, mask & NSViewMinXMargin, (mask & NSViewWidthSizable) != 0,
                (mask & NSViewMaxXMargin) != 0);
    resize_side(&frame.origin.y, &frame.size.height, new.height - old.height, (mask & NSViewMinYMargin) != 0,
                (mask & NSViewHeightSizable) != 0, (mask & NSViewMaxYMargin) != 0);
    self.frame = frame;
}

// ---- Layers ----

- (CALayer *)makeBackingLayer {
    return [CALayer layer];
}
- (CALayer *)layer {
    return has_layer ? backing : nil;
}
- (CALayer *)backing {
    return backing;
}
// Put another layer into the place of the one that shows this view.
- (void)replaceBacking:(CALayer *)layer {
    CALayer *old = backing, *around = _superview ? _superview->backing : nil;
    if (old == layer) return;
    NSUInteger place = [around.sublayers indexOfObjectIdenticalTo:old];
    [old removeFromSuperlayer];
    [old idunnSetWindow:0];
    backing = layer;
    for (NSView *view in children) [layer addSublayer:view->backing];
    if (around) [around insertSublayer:layer atIndex:place == NSNotFound ? ~0u : (unsigned)place];
    [self matchLayer];
    if (_window && self.drawsItself) self.needsDisplay = YES;
}
- (void)setLayer:(CALayer *)layer {
    has_layer = hosts_layer = layer != nil;
    [self replaceBacking:layer ? layer : [CALayer layer]];
}
- (void)setWantsLayer:(BOOL)wants {
    _wantsLayer = wants;
    if (!wants) {
        self.layer = nil;
        return;
    }
    if (!has_layer) {
        has_layer = YES;
        [self replaceBacking:[self makeBackingLayer]];
    }
    for (NSView *view in self.subviews) view.wantsLayer = YES;
}
- (void)matchLayer {
    backing.frame = _frame;
    backing.hidden = _hidden;
    backing.opacity = (float)_alphaValue;
    // The layer above already goes in the direction of its own view.
    backing.geometryFlipped = self.isFlipped != (_superview && _superview.isFlipped);
    [backing idunnSetWindow:(word)_window.windowNumber];
}
- (void)setHidden:(BOOL)hidden {
    _hidden = hidden;
    [self matchLayer];
}
- (void)setAlphaValue:(CGFloat)alpha {
    _alphaValue = alpha;
    [self matchLayer];
}

// ---- Drawing ----

- (void)setAppearance:(NSAppearance *)appearance {
    _appearance = appearance;
    [self redraw];
}
- (NSAppearance *)effectiveAppearance {
    for (NSView *view = self; view; view = view->_superview) {
        if (view->_appearance) return view->_appearance;
    }
    NSWindow *window = _window;
    return window ? window.effectiveAppearance : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
}
// Its class has a drawRect:, and nothing else fills the layer.
- (BOOL)drawsItself {
    return !hosts_layer && !self.wantsUpdateLayer && ![backing isKindOfClass:[CAMetalLayer class]] &&
           class_getMethodImplementation([self class], @selector(drawRect:)) !=
               class_getMethodImplementation([NSView class], @selector(drawRect:));
}
- (void)redraw {
    if (!_window) return;
    if (self.drawsItself) self.needsDisplay = YES;
    for (NSView *view in self.subviews) [view redraw];
}
// The picture ends at the edges of the view.
- (void)drawIntoLayer {
    CGFloat scale = self.scale;
    NSUInteger width = (NSUInteger)ceil(_bounds.size.width * scale), height = (NSUInteger)ceil(_bounds.size.height * scale);
    IdunnCanvas *canvas = backing->drawing;
    if (canvas && canvas->pixels_wide == width && canvas->pixels_high == height) {
        [canvas clear];
    } else {
        canvas = [[IdunnCanvas alloc] initWithPixelsWide:width high:height];
    }
    backing->drawing = canvas;
    if (!canvas) return [backing idunnChanged];
    [canvas save];
    [canvas transform:(CGAffineTransform){scale, 0, 0, scale, 0, 0}];
    if (!self.isFlipped) [canvas transform:(CGAffineTransform){1, 0, 0, -1, 0, _bounds.size.height}];
    [canvas transform:(CGAffineTransform){1, 0, 0, 1, -_bounds.origin.x, -_bounds.origin.y}];
    IdunnCanvas *before = idunn_set_current_canvas(canvas);
    NSAppearance *appearance = [NSAppearance currentDrawingAppearance];
    [NSAppearance idunnSetCurrent:self.effectiveAppearance];
    @try {
        [self drawRect:_bounds];
    } @finally {
        [NSAppearance idunnSetCurrent:appearance];
        idunn_set_current_canvas(before);
        [canvas restore];
    }
    [backing idunnChanged];
}
- (void)updateLayer {
}
- (void)layout {
}
- (void)display {
    _needsDisplay = NO;
    if (self.wantsUpdateLayer) {
        [self updateLayer];
    } else {
        if (self.drawsItself) [self drawIntoLayer];
        [backing display];
    }
}
// Once, after the current event.
- (void)setNeedsDisplay:(BOOL)needs {
    if (needs && !_needsDisplay) {
        [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes]
                                          block:^{
                                              if (self->_needsDisplay) [self display];
                                          }];
    }
    _needsDisplay = needs;
}
- (void)setNeedsDisplayInRect:(NSRect)rect {
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)rect {
}

// ---- Places ----

// From this view to the one around it, and back.
- (NSPoint)outward:(NSPoint)point {
    BOOL is_flipped = self.isFlipped, parent_is_flipped = _superview.isFlipped;
    CGFloat y = point.y - _bounds.origin.y;
    if (is_flipped != parent_is_flipped) y = _frame.size.height - y;
    return CGPointMake(point.x - _bounds.origin.x + _frame.origin.x, y + _frame.origin.y);
}
- (NSPoint)inward:(NSPoint)point {
    BOOL is_flipped = self.isFlipped, parent_is_flipped = _superview.isFlipped;
    CGFloat y = point.y - _frame.origin.y;
    if (is_flipped != parent_is_flipped) y = _frame.size.height - y;
    return CGPointMake(point.x - _frame.origin.x + _bounds.origin.x, y + _bounds.origin.y);
}
- (NSPoint)toWindow:(NSPoint)point {
    for (NSView *view = self; view; view = view->_superview) point = [view outward:point];
    return point;
}
- (NSPoint)fromWindow:(NSPoint)point {
    NSView *parent = _superview;
    return [self inward:parent ? [parent fromWindow:point] : point];
}
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view {
    return [self fromWindow:view ? [view toWindow:point] : point];
}
- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view {
    point = [self toWindow:point];
    return view ? [view fromWindow:point] : point;
}
// The rectangle between two converted corners.
static NSRect between(NSPoint a, NSPoint b) {
    return CGRectMake(a.x < b.x ? a.x : b.x, a.y < b.y ? a.y : b.y, a.x < b.x ? b.x - a.x : a.x - b.x, a.y < b.y ? b.y - a.y : a.y - b.y);
}
static NSPoint far_corner(NSRect rect) { return CGPointMake(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height); }
- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view {
    return between([self convertPoint:rect.origin fromView:view], [self convertPoint:far_corner(rect) fromView:view]);
}
- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view {
    return between([self convertPoint:rect.origin toView:view], [self convertPoint:far_corner(rect) toView:view]);
}
- (CGFloat)scale {
    return _window ? _window.backingScaleFactor : [NSScreen mainScreen].backingScaleFactor;
}
- (NSSize)convertSizeToBacking:(NSSize)size {
    return CGSizeMake(size.width * self.scale, size.height * self.scale);
}
- (NSPoint)convertPointToBacking:(NSPoint)point {
    return CGPointMake(point.x * self.scale, point.y * self.scale);
}
- (NSRect)convertRectToBacking:(NSRect)rect {
    CGFloat scale = self.scale;
    return CGRectMake(rect.origin.x * scale, rect.origin.y * scale, rect.size.width * scale, rect.size.height * scale);
}
- (NSRect)convertRectFromBacking:(NSRect)rect {
    CGFloat scale = self.scale;
    return CGRectMake(rect.origin.x / scale, rect.origin.y / scale, rect.size.width / scale, rect.size.height / scale);
}
// `point` is in the view around this one.
- (NSView *)hitTest:(NSPoint)point {
    NSPoint own = [self inward:point];
    if (self.isHidden || !idunn_is_inside(own, _bounds)) return nil;
    for (NSUInteger i = children.count; i-- > 0;) {
        NSView *found = [children[i] hitTest:own];
        if (found) return found;
    }
    return self;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    for (NSView *view in self.subviews) {
        if ([view performKeyEquivalent:event]) return YES;
    }
    return NO;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return NO;
}

// ---- Cursors ----

- (void)resetCursorRects {
}
- (void)discardCursorRects {
    [cursor_areas removeAllObjects];
}
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    if (!cursor) return;
    IdunnCursorArea *area = [IdunnCursorArea new];
    area->rect = rect;
    area->cursor = cursor;
    if (!cursor_areas) cursor_areas = [NSMutableArray array];
    [cursor_areas addObject:area];
}
- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    for (NSUInteger i = cursor_areas.count; i-- > 0;) {
        IdunnCursorArea *area = cursor_areas[i];
        if (area->cursor == cursor && CGRectEqualToRect(area->rect, rect)) [cursor_areas removeObjectAtIndex:i];
    }
}
- (void)discardAllCursorRects {
    [self discardCursorRects];
    for (NSView *view in self.subviews) [view discardAllCursorRects];
}
- (void)resetAllCursorRects {
    [self resetCursorRects];
    for (NSView *view in self.subviews) [view resetAllCursorRects];
}
- (NSCursor *)cursorAt:(NSPoint)place {
    if (self.isHidden) return nil;
    for (NSUInteger i = children.count; i-- > 0;) {
        NSCursor *cursor = [children[i] cursorAt:place];
        if (cursor) return cursor;
    }
    NSPoint point = [self convertPoint:place fromView:nil];
    for (NSUInteger i = cursor_areas.count; i-- > 0;) {
        IdunnCursorArea *area = cursor_areas[i];
        if (idunn_is_inside(point, area->rect)) return area->cursor;
    }
    return nil;
}

// ---- The mouse in areas ----

- (NSArray *)trackingAreas {
    return [areas copy];
}
- (void)addTrackingArea:(NSTrackingArea *)area {
    [areas addObject:area];
}
- (void)removeTrackingArea:(NSTrackingArea *)area {
    [areas removeObjectIdenticalTo:area];
    [entered removeObjectIdenticalTo:area];
}
- (void)updateTrackingAreas {
}
- (void)trackMouse:(NSEvent *)event {
    BOOL is_out = event.type == NSEventTypeMouseExited;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    for (NSTrackingArea *area in self.trackingAreas) {
        id owner = area.owner;
        BOOL was_in = [entered indexOfObjectIdenticalTo:area] != NSNotFound;
        BOOL is_in = !is_out && !self.isHidden && idunn_is_inside(point, area.options & NSTrackingInVisibleRect ? _bounds : area.rect);
        if (is_in != was_in) {
            is_in ? [entered addObject:area] : [entered removeObjectIdenticalTo:area];
            if (area.options & NSTrackingMouseEnteredAndExited) is_in ? [owner mouseEntered:event] : [owner mouseExited:event];
        }
        if (is_in && event.type == NSEventTypeMouseMoved && area.options & NSTrackingMouseMoved) [owner mouseMoved:event];
    }
    for (NSView *view in self.subviews) [view trackMouse:event];
}
@end
