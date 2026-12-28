// Idunn's QuartzCore: layers and simple animations, as far as Metal and AppKit need them. It is our own
// implementation of the public interface, from Apple's documentation.
#pragma once

#include "../Bragi/Metal.h"
#include "../CoreGraphics/Canvas.h"
#include "Geometry.h"

@class CAMetalLayer, CAAnimation;

EXPORT @interface CALayer : NSObject {
    @package
    // The window that shows this layer, or zero.
    word window_number;
    @public
    // What a view drew, over the background. It is stretched to the layer's size.
    IdunnCanvas *drawing;
}
+ (instancetype)layer;
@property CGRect frame;
@property(nonatomic) CGRect bounds;
@property(nonatomic) CGPoint position;
@property(nonatomic) CGPoint anchorPoint;
@property CGFloat contentsScale;
@property(getter=isOpaque) BOOL opaque;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) float opacity;
@property(nonatomic) CGFloat cornerRadius;
@property(nonatomic) BOOL masksToBounds;
// Turns the direction of y for the layers in this one.
@property(nonatomic, getter=isGeometryFlipped) BOOL geometryFlipped;
@property unsigned autoresizingMask;
@property(copy) NSString *contentsGravity;
@property(copy) NSString *name;
@property BOOL needsDisplayOnBoundsChange;
@property(weak) id delegate;
@property(retain) id contents;
@property(copy) NSDictionary *actions;
@property(nonatomic) CGColorRef backgroundColor;
@property(readonly, weak) CALayer *superlayer;
@property(readonly, copy) NSArray *sublayers;
- (void)addSublayer:(CALayer *)layer;
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)index;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (void)displayIfNeeded;
- (void)display;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
// The layer keeps a copy. A nil key is allowed.
- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key;
- (CAAnimation *)animationForKey:(NSString *)key;
- (NSArray *)animationKeys;
- (void)removeAnimationForKey:(NSString *)key;
- (void)removeAllAnimations;
// Something changed that can be seen.
- (void)idunnChanged;
// Where the layer is now, and how much it covers, with its animations.
- (CGPoint)idunnPositionAt:(double)time opacity:(float *)opacity;
- (BOOL)idunnIsAnimatedAt:(double)time;
// Tell a layer and all below it which window shows them.
- (void)idunnSetWindow:(word)number;
@end

@protocol CAMetalDrawable <MTLDrawable>
@property(readonly) id<MTLTexture> texture;
@property(readonly) CAMetalLayer *layer;
@end

EXPORT @interface CAMetalLayer : CALayer
@property(nonatomic, retain) id<MTLDevice> device;
@property(readonly) id<MTLDevice> preferredDevice;
@property(nonatomic) NSUInteger pixelFormat;
@property(nonatomic) BOOL framebufferOnly;
@property(nonatomic) CGSize drawableSize;
@property(nonatomic) NSUInteger maximumDrawableCount;
@property BOOL presentsWithTransaction;
@property BOOL displaySyncEnabled;
@property BOOL allowsNextDrawableTimeout;
@property BOOL wantsExtendedDynamicRangeContent;
@property void *colorspace;
- (id<CAMetalDrawable>)nextDrawable;
@end

typedef struct CAFrameRateRange {
    float minimum, maximum, preferred;
} CAFrameRateRange;
EXPORT CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred);
EXPORT extern const CAFrameRateRange CAFrameRateRangeDefault;

// Calls a method for each picture. Idunn does not know when the screen draws, so
// it is a timer with the screen's rate.
EXPORT @interface CADisplayLink : NSObject
@property(readonly) double timestamp;
@property(readonly) double targetTimestamp;
@property(readonly) double duration;
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic) NSInteger preferredFramesPerSecond;
@property(nonatomic) CAFrameRateRange preferredFrameRateRange;
@property(nonatomic) NSInteger frameInterval;
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)invalidate;
@end
// Pictures in a second. It is 60 unless UIKit knows better.
EXPORT extern double idunn_refresh_rate;

// ---- Animations ----

EXPORT extern NSString *const kCAMediaTimingFunctionLinear, *const kCAMediaTimingFunctionEaseIn, *const kCAMediaTimingFunctionEaseOut,
    *const kCAMediaTimingFunctionEaseInEaseOut, *const kCAMediaTimingFunctionDefault;

EXPORT @interface CAMediaTimingFunction : NSObject
+ (instancetype)functionWithName:(NSString *)name;
+ (instancetype)functionWithControlPoints:(float)x1 :(float)y1 :(float)x2 :(float)y2;
- (instancetype)initWithControlPoints:(float)x1 :(float)y1 :(float)x2 :(float)y2;
// How far an animation is at a part of its time. Both go from 0 to 1.
- (double)valueAt:(double)x;
@end

EXPORT @interface CAAnimation : NSObject <NSCopying> {
    @package
    double start;
}
@property double duration;
@property float repeatCount;
@property(retain) CAMediaTimingFunction *timingFunction;
@property(getter=isRemovedOnCompletion) BOOL removedOnCompletion;
+ (instancetype)animation;
// From 0 to 1, or a negative number once it is over.
- (double)idunnProgressAt:(double)time;
@end
EXPORT @interface CAPropertyAnimation : CAAnimation
// `position.x`, `position.y` and `opacity` move. Others do nothing yet.
@property(copy) NSString *keyPath;
+ (instancetype)animationWithKeyPath:(NSString *)path;
@end
EXPORT @interface CABasicAnimation : CAPropertyAnimation
@property(retain) id fromValue;
@property(retain) id toValue;
@property(retain) id byValue;
// The number between them for a property that has the value `current` itself.
- (double)idunnValueAt:(double)progress current:(double)current;
@end

// Changes of properties are not animated on their own, so they show at once.
EXPORT @interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (void)setDisableActions:(BOOL)disables;
+ (void)setAnimationDuration:(double)seconds;
@end

EXPORT double CACurrentMediaTime(void);

// Rows of pixels for a window, as MTLPixelFormatBGRA8Unorm, or a texture of
// idunnNewSharedTextureWithDescriptor:inMainMemory: for a window that can show it.
struct idunn_picture {
    const void *pixels;
    word shared_texture;
    word width, height, row_bytes;
    BOOL is_opaque;
};
// Draw a layer that fills the canvas, and all in it. `scale` is the pixels of a point.
EXPORT void idunn_draw_layers(CALayer *root, IdunnCanvas *canvas, CGFloat scale, double time);
// Whether the next picture will look different on its own.
EXPORT BOOL idunn_are_layers_animated(CALayer *root, double time);
// Metal has the whole window for itself.
EXPORT BOOL idunn_have_layers_metal(CALayer *root);
// Called when something changes in a window that shows layers.
EXPORT extern void (*idunn_window_changed)(word window);
// How pictures get to windows. AppKit sets these when it starts.
EXPORT extern void (*idunn_show_picture)(word window, const struct idunn_picture *picture);
// Which shared textures a window can show. Source/HostWindow.rs has the same numbers.
enum idunn_shares { IDUNN_SHARES_NOTHING, IDUNN_SHARES_MAIN_MEMORY, IDUNN_SHARES_ALL };
EXPORT extern enum idunn_shares (*idunn_window_shares)(word window);
// Wait until a window can take another one. No if that takes more than a second.
EXPORT extern BOOL (*idunn_wait_for_window)(word window);
