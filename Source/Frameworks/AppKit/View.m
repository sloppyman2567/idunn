// NSView: a tree of rectangles that get events. Views draw through their layer;
// drawRect: is not called, because there is no CoreGraphics yet.
#include "Host.h"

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
    CALayer *_layer;
    BOOL is_updating_areas;
}
@synthesize window = _window, superview = _superview;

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
    }
    return self;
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
    _window = window;
    [entered removeAllObjects];
    for (NSView *view in self.subviews) [view setWindow:window];
    [self matchLayer];
    [self viewDidMoveToWindow];
    if (window) [self updateTrackingAreas];
}
- (void)addSubview:(NSView *)view {
    if (!view || view == self) [NSException raise:NSInvalidArgumentException format:@"%@ cannot be a subview", view];
    [view removeFromSuperview];
    [view viewWillMoveToSuperview:self];
    [children addObject:view];
    view->_superview = self;
    view.nextResponder = self;
    // The views in a view with a layer have layers too.
    if (_wantsLayer || _layer) {
        view.wantsLayer = YES;
        [_layer addSublayer:view.layer];
    }
    [view setWindow:_window];
    [view viewDidMoveToSuperview];
}
- (void)removeFromSuperview {
    NSView *parent = _superview;
    if (!parent) return;
    [self viewWillMoveToSuperview:nil];
    NSView *kept = self;
    [_layer removeFromSuperlayer];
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
    [self matchLayer];
}
- (void)setFrameSize:(NSSize)size {
    NSSize old = _frame.size;
    _frame.size = _bounds.size = size;
    [self matchLayer];
    if (old.width == size.width && old.height == size.height) return;
    if (_autoresizesSubviews) [self resizeSubviewsWithOldSize:old];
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
    return _layer;
}
- (void)setLayer:(CALayer *)layer {
    if (_layer == layer) return;
    [_layer removeFromSuperlayer];
    [_layer idunnSetWindow:0];
    _layer = layer;
    if (_superview.layer) [_superview.layer addSublayer:layer];
    [self matchLayer];
}
- (void)setWantsLayer:(BOOL)wants {
    _wantsLayer = wants;
    if (wants && !_layer) self.layer = [self makeBackingLayer];
    if (!wants) self.layer = nil;
    for (NSView *view in self.subviews) {
        if (!wants) continue;
        view.wantsLayer = YES;
        [_layer addSublayer:view.layer];
    }
}
- (void)matchLayer {
    if (!_layer) return;
    _layer.frame = _frame;
    [_layer idunnSetWindow:(word)_window.windowNumber];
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
        [_layer display];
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
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return NO;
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
