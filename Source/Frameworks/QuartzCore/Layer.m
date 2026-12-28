// CALayer: a tree of rectangles with colors and drawings. CAMetalLayer shows its pictures itself.
#include "QuartzCore.h"

unsigned long mach_absolute_time(void);
struct timebase {
    unsigned numerator, denominator;
};
int mach_timebase_info(struct timebase *base);

void (*idunn_show_picture)(word window, const struct idunn_picture *picture);
enum idunn_shares (*idunn_window_shares)(word window);
BOOL (*idunn_wait_for_window)(word window);
void (*idunn_window_changed)(word window);

double CACurrentMediaTime(void) {
    struct timebase base;
    mach_timebase_info(&base);
    return (double)mach_absolute_time() * base.numerator / base.denominator / 1e9;
}

@implementation CATransaction
+ (void)begin {
}
+ (void)commit {
}
+ (void)flush {
}
+ (void)setDisableActions:(BOOL)disables {
}
+ (void)setAnimationDuration:(double)seconds {
}
@end

@interface CALayer ()
@property(readwrite, weak) CALayer *superlayer;
@end

@implementation CALayer {
    NSMutableArray *children;
    NSMutableDictionary *animations;
    IdunnColor *background;
}
+ (instancetype)layer {
    return [self new];
}
- (instancetype)init {
    if ((self = [super init])) {
        children = [NSMutableArray array];
        _anchorPoint = CGPointMake(0.5, 0.5);
        _contentsScale = 1;
        _opacity = 1;
        _contentsGravity = @"resize";
    }
    return self;
}
- (void)idunnChanged {
    if (window_number && idunn_window_changed) idunn_window_changed(window_number);
}
#define VISIBLE(type, name, Name)                                                                                      \
    -(void)set##Name : (type)value {                                                                                   \
        _##name = value;                                                                                               \
        [self idunnChanged];                                                                                           \
    }
VISIBLE(CGRect, bounds, Bounds)
VISIBLE(CGPoint, position, Position)
VISIBLE(CGPoint, anchorPoint, AnchorPoint)
VISIBLE(BOOL, hidden, Hidden)
VISIBLE(float, opacity, Opacity)
VISIBLE(CGFloat, cornerRadius, CornerRadius)
VISIBLE(BOOL, masksToBounds, MasksToBounds)
VISIBLE(BOOL, geometryFlipped, GeometryFlipped)
#undef VISIBLE
- (CGColorRef)backgroundColor {
    return (__bridge CGColorRef)background;
}
- (void)setBackgroundColor:(CGColorRef)color {
    background = (__bridge IdunnColor *)color;
    [self idunnChanged];
}
// The frame follows from the other three.
- (CGRect)frame {
    CGSize size = _bounds.size;
    return CGRectMake(_position.x - _anchorPoint.x * size.width, _position.y - _anchorPoint.y * size.height, size.width, size.height);
}
- (void)setFrame:(CGRect)frame {
    CGRect bounds = self.bounds;
    bounds.size = frame.size;
    self.bounds = bounds;
    self.position = CGPointMake(frame.origin.x + _anchorPoint.x * frame.size.width, frame.origin.y + _anchorPoint.y * frame.size.height);
}
- (NSArray *)sublayers {
    return children.count ? [children copy] : nil;
}
- (void)addSublayer:(CALayer *)layer {
    [self insertSublayer:layer atIndex:(unsigned)children.count];
}
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)index {
    [layer removeFromSuperlayer];
    [children insertObject:layer atIndex:index < children.count ? index : children.count];
    layer.superlayer = self;
    [layer idunnSetWindow:window_number];
    [self idunnChanged];
}
- (void)removeFromSuperlayer {
    CALayer *parent = self.superlayer;
    if (!parent) return;
    self.superlayer = nil;
    [self idunnSetWindow:0];
    [parent->children removeObjectIdenticalTo:self];
    [parent idunnChanged];
}
- (void)idunnSetWindow:(word)number {
    window_number = number;
    for (CALayer *layer in children) [layer idunnSetWindow:number];
}
// A delegate or a subclass draws, for example with Metal.
- (void)display {
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(displayLayer:)]) [delegate displayLayer:self];
}
- (void)displayLayer:(CALayer *)layer {
}
- (void)setNeedsDisplay {
    [[NSRunLoop mainRunLoop] performInModes:@[NSRunLoopCommonModes] block:^{ [self display]; }];
}
- (void)displayIfNeeded {
}
- (void)setNeedsLayout {
}
- (void)layoutIfNeeded {
}

// ---- Animations ----

- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key {
    CAAnimation *own = [animation copy];
    if (!own) return;
    if (own.duration <= 0) own.duration = 0.25; // Apple's page of this method
    own->start = CACurrentMediaTime();
    if (!animations) animations = [NSMutableDictionary dictionary];
    // Without a key it replaces no other one.
    animations[key ? key : [NSString stringWithFormat:@"%p", own]] = own;
    [self idunnChanged];
}
- (CAAnimation *)animationForKey:(NSString *)key {
    return key ? animations[key] : nil;
}
- (NSArray *)animationKeys {
    return animations.count ? animations.allKeys : nil;
}
- (void)removeAnimationForKey:(NSString *)key {
    if (!key || !animations[key]) return;
    [animations removeObjectForKey:key];
    [self idunnChanged];
}
- (void)removeAllAnimations {
    if (!animations.count) return;
    [animations removeAllObjects];
    [self idunnChanged];
}
- (BOOL)idunnIsAnimatedAt:(double)time {
    BOOL is_animated = NO;
    for (NSString *key in animations.allKeys) {
        CAAnimation *animation = animations[key];
        if ([animation idunnProgressAt:time] >= 0) {
            is_animated = YES;
        } else if (animation.removedOnCompletion) {
            [animations removeObjectForKey:key];
        }
    }
    return is_animated;
}
- (CGPoint)idunnPositionAt:(double)time opacity:(float *)opacity {
    CGPoint position = _position;
    *opacity = _opacity;
    for (CABasicAnimation *animation in animations.allValues) {
        double progress = [animation idunnProgressAt:time];
        if (progress < 0 || ![animation isKindOfClass:[CABasicAnimation class]]) continue;
        NSString *path = animation.keyPath;
        if ([path isEqualToString:@"position.x"]) {
            position.x = [animation idunnValueAt:progress current:position.x];
        } else if ([path isEqualToString:@"position.y"]) {
            position.y = [animation idunnValueAt:progress current:position.y];
        } else if ([path isEqualToString:@"opacity"]) {
            *opacity = (float)[animation idunnValueAt:progress current:*opacity];
        }
    }
    return position;
}

// ---- Drawing ----

static void draw_layer(CALayer *layer, IdunnCanvas *canvas, CGRect around, BOOL goes_up, double time) {
    if (layer->_hidden) return;
    float opacity;
    CGPoint position = [layer idunnPositionAt:time opacity:&opacity];
    if (opacity <= 0) return;
    CGSize size = layer->_bounds.size;
    CGFloat x = position.x - layer->_anchorPoint.x * size.width - around.origin.x;
    CGFloat y = position.y - layer->_anchorPoint.y * size.height - around.origin.y;
    if (goes_up) y = around.size.height - y - size.height;
    // Of the layer, with y down from its top left corner.
    CGRect all = CGRectMake(0, 0, size.width, size.height);
    [canvas save];
    [canvas transform:(CGAffineTransform){1, 0, 0, 1, x, y}];
    if (opacity < 1) [canvas beginGroup];
    [canvas save];
    if (layer->_masksToBounds) [canvas clip:all radius:layer->_cornerRadius];
    [canvas fill:all radius:layer->_cornerRadius color:layer->background];
    [canvas draw:layer->drawing in:all opacity:1];
    for (CALayer *child in layer->children) draw_layer(child, canvas, layer->_bounds, goes_up != layer->_geometryFlipped, time);
    [canvas restore];
    if (opacity < 1) [canvas endGroupWithOpacity:opacity];
    [canvas restore];
}
void idunn_draw_layers(CALayer *root, IdunnCanvas *canvas, CGFloat scale, double time) {
    if (!root) return;
    [canvas save];
    [canvas transform:(CGAffineTransform){scale, 0, 0, scale, 0, 0}];
    draw_layer(root, canvas, root.frame, YES, time);
    [canvas restore];
}
BOOL idunn_are_layers_animated(CALayer *root, double time) {
    if (!root || root->_hidden) return NO;
    BOOL is_animated = [root idunnIsAnimatedAt:time];
    for (CALayer *child in root->children) is_animated |= idunn_are_layers_animated(child, time);
    return is_animated;
}
BOOL idunn_have_layers_metal(CALayer *root) {
    if ([root isKindOfClass:[CAMetalLayer class]]) return YES;
    for (CALayer *child in root ? root->children : nil) {
        if (idunn_have_layers_metal(child)) return YES;
    }
    return NO;
}
@end
