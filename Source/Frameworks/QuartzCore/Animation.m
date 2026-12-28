// Animations with one start and one end. Rules and default values are from Apple's pages of
// these classes. Layer.m applies them when it draws.
#include "QuartzCore.h"

double floor(double x);

NSString *const kCAMediaTimingFunctionLinear = @"linear";
NSString *const kCAMediaTimingFunctionEaseIn = @"easeIn";
NSString *const kCAMediaTimingFunctionEaseOut = @"easeOut";
NSString *const kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut";
NSString *const kCAMediaTimingFunctionDefault = @"default";

@implementation CAMediaTimingFunction {
    double points[4]; // x1, y1, x2, y2
}
+ (instancetype)functionWithName:(NSString *)name {
    if ([name isEqualToString:kCAMediaTimingFunctionLinear]) return [self functionWithControlPoints:0 :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseIn]) return [self functionWithControlPoints:0.42f :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseOut]) return [self functionWithControlPoints:0 :0 :0.58f :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseInEaseOut]) return [self functionWithControlPoints:0.42f :0 :0.58f :1];
    if ([name isEqualToString:kCAMediaTimingFunctionDefault]) return [self functionWithControlPoints:0.25f :0.1f :0.25f :1];
    [NSException raise:NSInvalidArgumentException format:@"there is no timing function named %@", name];
    return nil;
}
+ (instancetype)functionWithControlPoints:(float)x1 :(float)y1 :(float)x2 :(float)y2 {
    return [[self alloc] initWithControlPoints:x1 :y1 :x2 :y2];
}
- (instancetype)initWithControlPoints:(float)x1 :(float)y1 :(float)x2 :(float)y2 {
    if ((self = [super init])) {
        points[0] = x1;
        points[1] = y1;
        points[2] = x2;
        points[3] = y2;
    }
    return self;
}
// A Bézier curve from (0, 0) to (1, 1).
static double curve(double first, double second, double t) {
    double rest = 1 - t;
    return 3 * rest * rest * t * first + 3 * rest * t * t * second + t * t * t;
}
- (double)valueAt:(double)x {
    double low = 0, high = 1;
    for (int i = 0; i < 30; i++) {
        double middle = (low + high) / 2;
        *(curve(points[0], points[2], middle) < x ? &low : &high) = middle;
    }
    return curve(points[1], points[3], low);
}
@end

@implementation CAAnimation
+ (instancetype)animation {
    return [self new];
}
- (instancetype)init {
    if ((self = [super init])) _removedOnCompletion = YES;
    return self;
}
- (id)copyWithZone:(void *)zone {
    CAAnimation *copy = [[self class] new];
    copy.duration = self.duration;
    copy.repeatCount = self.repeatCount;
    copy.timingFunction = self.timingFunction;
    copy.removedOnCompletion = self.removedOnCompletion;
    copy->start = start;
    return copy;
}
- (double)idunnProgressAt:(double)time {
    double turns = (time - start) / _duration;
    if (turns < 0) turns = 0;
    if (turns >= (_repeatCount > 0 ? _repeatCount : 1)) return -1;
    double progress = turns - floor(turns);
    return _timingFunction ? [_timingFunction valueAt:progress] : progress;
}
@end

@implementation CAPropertyAnimation
+ (instancetype)animationWithKeyPath:(NSString *)path {
    CAPropertyAnimation *animation = [self new];
    animation.keyPath = path;
    return animation;
}
- (id)copyWithZone:(void *)zone {
    CAPropertyAnimation *copy = [super copyWithZone:zone];
    copy.keyPath = self.keyPath;
    return copy;
}
@end

@implementation CABasicAnimation
- (id)copyWithZone:(void *)zone {
    CABasicAnimation *copy = [super copyWithZone:zone];
    copy.fromValue = self.fromValue;
    copy.toValue = self.toValue;
    copy.byValue = self.byValue;
    return copy;
}
static double number(id value) { return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0; }
- (double)idunnValueAt:(double)progress current:(double)current {
    id from_value = self.fromValue, to_value = self.toValue, by_value = self.byValue;
    double from = from_value ? number(from_value) : to_value && by_value ? number(to_value) - number(by_value) : current;
    double to = to_value ? number(to_value) : by_value ? from + number(by_value) : current;
    return from + (to - from) * progress;
}
@end
