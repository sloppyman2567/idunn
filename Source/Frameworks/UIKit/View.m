// UIView: a tree of rectangles that get touches. The origin is at the top left.
// Views draw through their layers; drawRect: is not called, because there is no
// drawing with CoreGraphics yet.
#include "Host.h"

extern const CGAffineTransform CGAffineTransformIdentity;
CGPoint CGPointApplyAffineTransform(CGPoint point, CGAffineTransform transform);
CGRect CGRectApplyAffineTransform(CGRect rect, CGAffineTransform transform);
CGAffineTransform CGAffineTransformInvert(CGAffineTransform old);
_Bool CGRectEqualToRect(CGRect left, CGRect right);
_Bool CGSizeEqualToSize(CGSize left, CGSize right);
const UIEdgeInsets UIEdgeInsetsZero;

static BOOL are_animations_enabled = YES;

@implementation UIView {
    NSMutableArray *children;
    __weak UIView *_superview;
    __weak UIWindow *_window;
    BOOL needs_layout;
    NSLayoutAnchor *anchors[NSLayoutAttributeCenterY + 1];
    NSMutableArray *constraints;
}
@synthesize superview = _superview, window = _window;

+ (Class)layerClass {
    return [CALayer class];
}
- (instancetype)init {
    return [self initWithFrame:CGRectMake(0, 0, 0, 0)];
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super init])) {
        children = [NSMutableArray array];
        _transform = CGAffineTransformIdentity;
        _alpha = 1;
        _opaque = _userInteractionEnabled = _autoresizesSubviews = _clearsContextBeforeDrawing = YES;
        _translatesAutoresizingMaskIntoConstraints = YES;
        _gestureRecognizers = _interactions = @[];
        _layer = [[[self class] layerClass] layer];
        _layer.delegate = self;
        _layer.contentsScale = _contentScaleFactor = [UIScreen mainScreen].scale;
        needs_layout = YES;
        self.frame = frame;
    }
    return self;
}
- (NSString *)description {
    CGRect frame = self.frame;
    return [NSString stringWithFormat:@"<%@: %p; frame = (%g %g; %g %g)>", [self class], self, frame.origin.x, frame.origin.y,
                                      frame.size.width, frame.size.height];
}
- (UIResponder *)nextResponder {
    UIViewController *controller = self.controller;
    return controller ? controller : _superview;
}

// ---- Place and size ----

// Bounds, center and transform say where a view is, and the frame follows from
// them.
- (CGRect)frame {
    CGSize size = _bounds.size;
    CGRect rect = CGRectApplyAffineTransform(CGRectMake(-size.width / 2, -size.height / 2, size.width, size.height), _transform);
    rect.origin.x += _center.x;
    rect.origin.y += _center.y;
    return rect;
}
- (void)setFrame:(CGRect)frame {
    CGRect size = CGRectApplyAffineTransform(CGRectMake(0, 0, frame.size.width, frame.size.height), CGAffineTransformInvert(_transform));
    self.center = CGPointMake(frame.origin.x + frame.size.width / 2, frame.origin.y + frame.size.height / 2);
    self.bounds = CGRectMake(_bounds.origin.x, _bounds.origin.y, size.size.width, size.size.height);
}
- (void)setCenter:(CGPoint)center {
    _center = center;
    _layer.position = center;
}
- (void)setTransform:(CGAffineTransform)transform {
    _transform = transform;
}
- (void)setBounds:(CGRect)bounds {
    CGSize old = _bounds.size;
    _bounds = bounds;
    _layer.bounds = bounds;
    if (CGSizeEqualToSize(old, bounds.size)) return;
    if (_autoresizesSubviews) {
        for (UIView *view in self.subviews) [view resizeFrom:old to:bounds.size];
    }
    [self setNeedsLayout];
}
// Share what one side gained among the parts of it that can change.
static void resize_side(CGFloat *start, CGFloat *length, CGFloat gained, BOOL before, BOOL inside, BOOL after) {
    int parts = before + inside + after;
    if (!parts) return;
    if (before) *start += gained / parts;
    if (inside) *length = *length + gained / parts > 0 ? *length + gained / parts : 0;
}
- (void)resizeFrom:(CGSize)old to:(CGSize)new {
    NSUInteger mask = _autoresizingMask;
    if (!mask) return;
    CGRect frame = self.frame;
#define HAS(name) ((mask & UIViewAutoresizingFlexible##name) != 0)
    resize_side(&frame.origin.x, &frame.size.width, new.width - old.width, HAS(LeftMargin), HAS(Width), HAS(RightMargin));
    resize_side(&frame.origin.y, &frame.size.height, new.height - old.height, HAS(TopMargin), HAS(Height), HAS(BottomMargin));
#undef HAS
    self.frame = frame;
}
- (void)setContentScaleFactor:(CGFloat)scale {
    _contentScaleFactor = scale;
    _layer.contentsScale = scale;
}
- (CGSize)sizeThatFits:(CGSize)size {
    return _bounds.size;
}
- (void)sizeToFit {
    CGSize size = [self sizeThatFits:_bounds.size];
    self.bounds = CGRectMake(_bounds.origin.x, _bounds.origin.y, size.width, size.height);
}
- (UIEdgeInsets)safeAreaInsets {
    return UIEdgeInsetsZero;
}

// ---- Looks, which nothing shows yet except for hiding ----

- (void)setAlpha:(CGFloat)alpha {
    _alpha = alpha < 0 ? 0 : alpha > 1 ? 1 : alpha;
    _layer.opacity = (float)_alpha;
}
- (void)setHidden:(BOOL)hidden {
    _hidden = hidden;
    _layer.hidden = hidden;
}
- (void)setOpaque:(BOOL)opaque {
    _opaque = opaque;
    _layer.opaque = opaque;
}
- (void)setClipsToBounds:(BOOL)clips {
    _clipsToBounds = clips;
    _layer.masksToBounds = clips;
}

// ---- The tree ----

- (NSArray *)subviews {
    return [children copy];
}
- (void)setWindow:(UIWindow *)window {
    if (_window == window) return;
    [self willMoveToWindow:window];
    _window = window;
    for (UIView *view in self.subviews) [view setWindow:window];
    [self didMoveToWindow];
}
- (void)insert:(UIView *)view at:(NSUInteger)index {
    if (!view || view == self || [self isDescendantOfView:view]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ cannot be a subview of %@", view, self];
    }
    if (view->_superview == self) {
        [children removeObjectIdenticalTo:view];
        [children insertObject:view atIndex:index < children.count ? index : children.count];
        [_layer insertSublayer:view->_layer atIndex:(unsigned)[children indexOfObjectIdenticalTo:view]];
        return;
    }
    [view removeFromSuperview];
    [view willMoveToSuperview:self];
    index = index < children.count ? index : children.count;
    [children insertObject:view atIndex:index];
    view->_superview = self;
    [_layer insertSublayer:view->_layer atIndex:(unsigned)index];
    [view setWindow:self.window];
    [view didMoveToSuperview];
    [self didAddSubview:view];
    [self setNeedsLayout];
}
- (void)addSubview:(UIView *)view {
    [self insert:view at:children.count];
}
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index {
    [self insert:view at:index < 0 ? 0 : (NSUInteger)index];
}
- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)other {
    [view removeFromSuperview];
    NSUInteger index = [children indexOfObjectIdenticalTo:other];
    [self insert:view at:index == NSNotFound ? children.count : index + 1];
}
- (void)insertSubview:(UIView *)view belowSubview:(UIView *)other {
    [view removeFromSuperview];
    NSUInteger index = [children indexOfObjectIdenticalTo:other];
    [self insert:view at:index == NSNotFound ? children.count : index];
}
- (void)bringSubviewToFront:(UIView *)view {
    if (view.superview == self) [self insert:view at:children.count];
}
- (void)sendSubviewToBack:(UIView *)view {
    if (view.superview == self) [self insert:view at:0];
}
- (void)removeFromSuperview {
    UIView *parent = _superview, *kept = self;
    if (!parent) return;
    UIResponder *first = [UIApplication sharedApplication].firstResponder;
    if ([first isKindOfClass:[UIView class]] && [(UIView *)first isDescendantOfView:self]) [first resignFirstResponder];
    for (UIView *owner = parent; owner; owner = owner.superview) {
        for (NSLayoutConstraint *rule in owner.constraints) {
            if ([rule.firstItem isDescendantOfView:self] || [rule.secondItem isDescendantOfView:self]) {
                rule.active = NO;
            }
        }
    }
    [parent willRemoveSubview:self];
    [self willMoveToSuperview:nil];
    [_layer removeFromSuperlayer];
    [parent->children removeObjectIdenticalTo:kept];
    _superview = nil;
    [self setWindow:nil];
    [self didMoveToSuperview];
    [parent setNeedsLayout];
}
- (BOOL)isDescendantOfView:(UIView *)view {
    for (UIView *own = self; own; own = own->_superview) {
        if (own == view) return YES;
    }
    return NO;
}
- (UIView *)viewWithTag:(NSInteger)tag {
    if (_tag == tag) return self;
    for (UIView *view in children) {
        UIView *found = [view viewWithTag:tag];
        if (found) return found;
    }
    return nil;
}
- (void)didAddSubview:(UIView *)view {
}
- (void)willRemoveSubview:(UIView *)view {
}
- (void)willMoveToSuperview:(UIView *)view {
}
- (void)didMoveToSuperview {
}
- (void)willMoveToWindow:(UIWindow *)window {
}
- (void)didMoveToWindow {
}

// ---- Equal anchors ----

#define ANCHOR(name, type, side)                                                                    \
    - (type *)name {                                                                               \
        if (!anchors[NSLayoutAttribute##side]) {                                                   \
            anchors[NSLayoutAttribute##side] = [[type alloc] initWithItem:self                      \
                                                                attribute:NSLayoutAttribute##side];\
        }                                                                                          \
        return (type *)anchors[NSLayoutAttribute##side];                                           \
    }
ANCHOR(leftAnchor, NSLayoutXAxisAnchor, Left)
ANCHOR(rightAnchor, NSLayoutXAxisAnchor, Right)
ANCHOR(leadingAnchor, NSLayoutXAxisAnchor, Leading)
ANCHOR(trailingAnchor, NSLayoutXAxisAnchor, Trailing)
ANCHOR(centerXAnchor, NSLayoutXAxisAnchor, CenterX)
ANCHOR(topAnchor, NSLayoutYAxisAnchor, Top)
ANCHOR(bottomAnchor, NSLayoutYAxisAnchor, Bottom)
ANCHOR(centerYAnchor, NSLayoutYAxisAnchor, CenterY)
ANCHOR(widthAnchor, NSLayoutDimension, Width)
ANCHOR(heightAnchor, NSLayoutDimension, Height)
#undef ANCHOR

- (NSArray *)constraints { return [constraints copy] ?: @[]; }
- (void)idunnInstallConstraint:(NSLayoutConstraint *)constraint {
    if (!constraints) constraints = [NSMutableArray array];
    [constraints addObject:constraint];
    [self setNeedsLayout];
    [self.superview setNeedsLayout];
}
- (void)idunnRemoveConstraint:(NSLayoutConstraint *)constraint {
    [constraints removeObjectIdenticalTo:constraint];
    [self setNeedsLayout];
    [self.superview setNeedsLayout];
}
- (void)addConstraint:(NSLayoutConstraint *)constraint { constraint.active = YES; }
- (void)removeConstraint:(NSLayoutConstraint *)constraint { constraint.active = NO; }
- (void)addConstraints:(NSArray *)list { [NSLayoutConstraint activateConstraints:list]; }
- (void)removeConstraints:(NSArray *)list { [NSLayoutConstraint deactivateConstraints:list]; }

// A side of a view is its start, plus this much of its length.
static const struct {
    BOOL is_vertical;
    double start, length;
} sides[] = {
    [NSLayoutAttributeLeft] = {NO, 1, 0},   [NSLayoutAttributeLeading] = {NO, 1, 0},
    [NSLayoutAttributeRight] = {NO, 1, 1},  [NSLayoutAttributeTrailing] = {NO, 1, 1},
    [NSLayoutAttributeWidth] = {NO, 0, 1},  [NSLayoutAttributeCenterX] = {NO, 1, 0.5},
    [NSLayoutAttributeTop] = {YES, 1, 0},   [NSLayoutAttributeBottom] = {YES, 1, 1},
    [NSLayoutAttributeHeight] = {YES, 0, 1}, [NSLayoutAttributeCenterY] = {YES, 1, 0.5},
};

// Linear equations in echelon form: row n begins with a 1 at n, or is empty. The last
// column is the right side. `next` is the row that is being written.
struct equations {
    NSUInteger size;
    double *rows, *next;
};
// Take over `next`, unless the equations before it already decide what it says.
static void add_equation(struct equations *all) {
    NSUInteger size = all->size;
    double *next = all->next;
    for (NSUInteger column = 0; column < size; column++) {
        double factor = next[column], *row = all->rows + column * (size + 1);
        if (__builtin_fabs(factor) < 1e-9) continue;
        BOOL is_new = !row[column];
        for (NSUInteger i = column; i <= size; i++) {
            if (is_new) row[i] = next[i] / factor;
            else next[i] -= factor * row[i];
        }
        if (is_new) break;
    }
    for (NSUInteger i = 0; i <= size; i++) next[i] = 0;
}

// Add one item of a rule to `next`. A subview has four unknowns: start and length
// across, then down.
- (void)addSide:(NSLayoutAttribute)attribute of:(UIView *)item among:(NSArray *)items sign:(double)sign to:(struct equations *)all {
    BOOL is_vertical = sides[attribute].is_vertical;
    double start = sign * sides[attribute].start, length = sign * sides[attribute].length;
    if (item == self) {
        CGRect own = self.bounds;
        all->next[all->size] -= is_vertical ? start * own.origin.y + length * own.size.height
                                            : start * own.origin.x + length * own.size.width;
        return;
    }
    NSUInteger first = 4 * [items indexOfObjectIdenticalTo:item] + 2 * is_vertical;
    all->next[first] += start;
    all->next[first + 1] += length;
}

// All rules hold at once, whatever their order. Of rules that contradict each other the
// first one counts. What they leave open stays as it is, the size before the place.
- (void)placeSubviews {
    NSMutableArray *rules = [NSMutableArray array], *items = [NSMutableArray array];
    NSArray *views = self.subviews;
    // A rule for one subview alone belongs to that subview.
    for (NSUInteger i = 0; i <= views.count; i++) {
        UIView *owner = i ? views[i - 1] : self;
        for (NSLayoutConstraint *rule in owner->constraints) {
            UIView *first = rule.firstItem, *second = rule.secondAttribute ? rule.secondItem : first;
            BOOL is_first_inside = first.superview == self, is_second_inside = second.superview == self;
            if (!first || !second || !(is_first_inside || is_second_inside)) continue;
            if (!(is_first_inside || first == self) || !(is_second_inside || second == self)) continue;
            [rules addObject:rule];
            if (is_first_inside && [items indexOfObjectIdenticalTo:first] == NSNotFound) [items addObject:first];
            if (is_second_inside && [items indexOfObjectIdenticalTo:second] == NSNotFound) [items addObject:second];
        }
    }
    if (!rules.count) return;

    NSUInteger size = 4 * items.count;
    struct equations all = {.size = size, .rows = calloc(size + 1, (size + 1) * sizeof(double))};
    if (!all.rows) return;
    all.next = all.rows + size * (size + 1);
    for (NSLayoutConstraint *rule in rules) {
        all.next[size] = rule.constant;
        [self addSide:rule.firstAttribute of:rule.firstItem among:items sign:1 to:&all];
        if (rule.secondAttribute) [self addSide:rule.secondAttribute of:rule.secondItem among:items sign:-1 to:&all];
        add_equation(&all);
    }
    for (int part = 1; part >= 0; part--) {
        for (NSUInteger i = 0; i < items.count; i++) {
            CGRect frame = [(UIView *)items[i] frame];
            double old[] = {frame.origin.x, frame.size.width, frame.origin.y, frame.size.height};
            for (int place = part; place < 4; place += 2) {
                all.next[4 * i + place] = 1;
                all.next[size] = old[place];
                add_equation(&all);
            }
        }
    }
    double *values = all.next;
    for (NSUInteger column = size; column-- > 0;) {
        const double *row = all.rows + column * (size + 1);
        values[column] = row[size];
        for (NSUInteger i = column + 1; i < size; i++) values[column] -= row[i] * values[i];
    }
    for (NSUInteger i = 0; i < items.count; i++) {
        const double *own = values + 4 * i;
        CGRect frame = CGRectMake(own[0], own[2], own[1] > 0 ? own[1] : 0, own[3] > 0 ? own[3] : 0);
        UIView *view = items[i];
        if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    }
    free(all.rows);
}

// ---- Layout ----

- (BOOL)needsLayoutInside {
    if (needs_layout) return YES;
    for (UIView *view in children) {
        if ([view needsLayoutInside]) return YES;
    }
    return NO;
}
// Once for everything that changes in one go.
- (void)setNeedsLayout {
    needs_layout = YES;
    UIWindow *window = self.window;
    static BOOL is_planned;
    if (!window || is_planned) return;
    is_planned = YES;
    uikit_later(^{
        is_planned = NO;
        for (UIWindow *one in [UIApplication sharedApplication].windows) [one layoutTree];
    });
}
- (void)layoutTree {
    if (needs_layout) {
        needs_layout = NO;
        UIViewController *controller = self.controller;
        [controller viewWillLayoutSubviews];
        [self placeSubviews];
        [self layoutSubviews];
        [controller viewDidLayoutSubviews];
    }
    for (UIView *view in self.subviews) [view layoutTree];
}
- (void)layoutIfNeeded {
    // From the uppermost view that needs it.
    UIView *start = self;
    for (UIView *view = self; view; view = view->_superview) {
        if (view->needs_layout) start = view;
    }
    if ([start needsLayoutInside]) [start layoutTree];
}
- (void)layoutSubviews {
}
- (void)setNeedsDisplay {
    [_layer setNeedsDisplay];
}
- (void)setNeedsDisplayInRect:(CGRect)rect {
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
}

// ---- Points ----

// From this view to the one around it, and back.
- (CGPoint)outward:(CGPoint)point {
    point.x -= _bounds.origin.x + _bounds.size.width / 2;
    point.y -= _bounds.origin.y + _bounds.size.height / 2;
    point = CGPointApplyAffineTransform(point, _transform);
    return CGPointMake(point.x + _center.x, point.y + _center.y);
}
- (CGPoint)inward:(CGPoint)point {
    point = CGPointApplyAffineTransform(CGPointMake(point.x - _center.x, point.y - _center.y), CGAffineTransformInvert(_transform));
    return CGPointMake(point.x + _bounds.origin.x + _bounds.size.width / 2, point.y + _bounds.origin.y + _bounds.size.height / 2);
}
// The top of the tree is the window, whose own place does not count.
- (CGPoint)toTop:(CGPoint)point {
    for (UIView *view = self; view->_superview; view = view->_superview) point = [view outward:point];
    return point;
}
- (CGPoint)fromTop:(CGPoint)point {
    UIView *parent = _superview;
    return parent ? [self inward:[parent fromTop:point]] : point;
}
- (CGPoint)convertPoint:(CGPoint)point toView:(UIView *)view {
    point = [self toTop:point];
    return view ? [view fromTop:point] : point;
}
- (CGPoint)convertPoint:(CGPoint)point fromView:(UIView *)view {
    return [self fromTop:view ? [view toTop:point] : point];
}
static CGRect around(CGPoint corners[4]) {
    CGFloat left = corners[0].x, right = left, top = corners[0].y, bottom = top;
    for (int i = 1; i < 4; i++) {
        left = corners[i].x < left ? corners[i].x : left;
        right = corners[i].x > right ? corners[i].x : right;
        top = corners[i].y < top ? corners[i].y : top;
        bottom = corners[i].y > bottom ? corners[i].y : bottom;
    }
    return CGRectMake(left, top, right - left, bottom - top);
}
static CGPoint corner(CGRect rect, int number) {
    return CGPointMake(rect.origin.x + (number & 1 ? rect.size.width : 0), rect.origin.y + (number & 2 ? rect.size.height : 0));
}
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view {
    CGPoint corners[4];
    for (int i = 0; i < 4; i++) corners[i] = [self convertPoint:corner(rect, i) toView:view];
    return around(corners);
}
- (CGRect)convertRect:(CGRect)rect fromView:(UIView *)view {
    CGPoint corners[4];
    for (int i = 0; i < 4; i++) corners[i] = [self convertPoint:corner(rect, i) fromView:view];
    return around(corners);
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return idunn_is_inside(point, _bounds);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (_hidden || !_userInteractionEnabled || _alpha < 0.01 || ![self pointInside:point withEvent:event]) return nil;
    NSArray *views = self.subviews;
    for (NSUInteger i = views.count; i-- > 0;) {
        UIView *view = views[i], *found = [view hitTest:[view inward:point] withEvent:event];
        if (found) return found;
    }
    return self;
}

// ---- Recognizers and interactions ----

- (void)addGestureRecognizer:(UIGestureRecognizer *)recognizer {
    self.gestureRecognizers = [self.gestureRecognizers arrayByAddingObject:recognizer];
}
static NSArray *without(NSArray *list, id object) {
    NSMutableArray *result = [NSMutableArray arrayWithArray:list];
    [result removeObjectIdenticalTo:object];
    return result;
}
- (void)removeGestureRecognizer:(UIGestureRecognizer *)recognizer {
    self.gestureRecognizers = without(self.gestureRecognizers, recognizer);
}
- (void)addInteraction:(id<UIInteraction>)interaction {
    [interaction.view removeInteraction:interaction];
    [interaction willMoveToView:self];
    self.interactions = [self.interactions arrayByAddingObject:interaction];
    [interaction didMoveToView:self];
}
- (void)removeInteraction:(id<UIInteraction>)interaction {
    if (interaction.view != self) return;
    [interaction willMoveToView:nil];
    self.interactions = without(self.interactions, interaction);
    [interaction didMoveToView:nil];
}

// ---- Animations: everything changes at once, and the end comes soon ----

+ (void)animateWithDuration:(NSTimeInterval)seconds
                      delay:(NSTimeInterval)delay
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion {
    if (animations) animations();
    if (completion) uikit_later(^{ completion(YES); });
}
+ (void)animateWithDuration:(NSTimeInterval)seconds
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion {
    [self animateWithDuration:seconds delay:0 options:0 animations:animations completion:completion];
}
+ (void)animateWithDuration:(NSTimeInterval)seconds animations:(void (^)(void))animations {
    [self animateWithDuration:seconds animations:animations completion:nil];
}
+ (void)performWithoutAnimation:(void (^)(void))actions {
    actions();
}
+ (void)setAnimationsEnabled:(BOOL)enabled {
    are_animations_enabled = enabled;
}
+ (BOOL)areAnimationsEnabled {
    return are_animations_enabled;
}
@end
