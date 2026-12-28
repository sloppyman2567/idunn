// CADisplayLink.
#include "QuartzCore.h"

double idunn_refresh_rate = 60;
const CAFrameRateRange CAFrameRateRangeDefault;
CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred) {
    return (CAFrameRateRange){minimum, maximum, preferred};
}

@implementation CADisplayLink {
    // Until it is invalidated.
    id target;
    SEL selector;
    NSTimer *timer;
    __weak NSRunLoop *run_loop;
    NSMutableArray *modes;
    // Itself while a run loop has it, because the loop keeps it, also while it is paused.
    CADisplayLink *kept;
}
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector {
    CADisplayLink *link = [self new];
    link->target = target;
    link->selector = selector;
    link->modes = [NSMutableArray array];
    link->_frameInterval = 1;
    link->_duration = 1 / idunn_refresh_rate;
    return link;
}
- (void)start {
    [timer invalidate];
    timer = nil;
    NSRunLoop *loop = run_loop;
    if (!loop || !modes.count || _paused) return;
    double rate = _preferredFramesPerSecond > 0 ? _preferredFramesPerSecond : _preferredFrameRateRange.preferred;
    if (rate <= 0 || rate > idunn_refresh_rate) rate = idunn_refresh_rate;
    // Only every second picture, or third, and so on.
    double steps = (double)(long)(idunn_refresh_rate / rate + 0.5) * _frameInterval;
    double interval = (steps < 1 ? 1 : steps) / idunn_refresh_rate;
    timer = [NSTimer timerWithTimeInterval:interval target:self selector:@selector(step:) userInfo:nil repeats:YES];
    for (NSString *mode in modes) [loop addTimer:timer forMode:mode];
}
- (void)step:(NSTimer *)sender {
    // The program may invalidate it and still ask it something.
    __attribute__((objc_precise_lifetime)) CADisplayLink *link = self;
    _timestamp = CACurrentMediaTime();
    _targetTimestamp = _timestamp + sender.timeInterval;
    ((void (*)(id, SEL, id))objc_msgSend)(target, selector, link);
}
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {
    if (!target || !loop || !mode || [modes containsObject:mode]) return;
    run_loop = loop;
    [modes addObject:mode];
    kept = self;
    [self start];
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {
    if (loop != run_loop) return;
    [modes removeObject:mode];
    [self start];
    if (!modes.count) kept = nil;
}
- (void)invalidate {
    [modes removeAllObjects];
    [self start];
    target = nil;
    kept = nil;
}
- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    [self start];
}
- (void)setPreferredFramesPerSecond:(NSInteger)rate {
    _preferredFramesPerSecond = rate;
    [self start];
}
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    _preferredFrameRateRange = range;
    [self start];
}
- (void)setFrameInterval:(NSInteger)interval {
    _frameInterval = interval < 1 ? 1 : interval;
    [self start];
}
@end
