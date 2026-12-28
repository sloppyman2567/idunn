// CALayer: a tree of rectangles. Only CAMetalLayer has something to show.
#include "QuartzCore.h"

unsigned long mach_absolute_time(void);
struct timebase {
    unsigned numerator, denominator;
};
int mach_timebase_info(struct timebase *base);

void (*idunn_show_picture)(word window, const struct idunn_picture *picture);
enum idunn_shares (*idunn_window_shares)(word window);
BOOL (*idunn_wait_for_window)(word window);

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
}
- (void)removeFromSuperlayer {
    CALayer *parent = self.superlayer;
    if (!parent) return;
    self.superlayer = nil;
    [self idunnSetWindow:0];
    [parent->children removeObjectIdenticalTo:self];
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
- (void)removeAllAnimations {
}
@end
