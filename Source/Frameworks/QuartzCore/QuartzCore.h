// Idunn's QuartzCore: layers, as far as Metal and AppKit need them. It is our own
// implementation of the public interface, from Apple's documentation.
#pragma once

#include "../Bragi/Metal.h"
#include "Geometry.h"

@class CAMetalLayer;

EXPORT @interface CALayer : NSObject {
    @package
    // The window that shows this layer, or zero.
    word window_number;
}
+ (instancetype)layer;
@property CGRect frame;
@property CGRect bounds;
@property CGPoint position;
@property CGPoint anchorPoint;
@property CGFloat contentsScale;
@property(getter=isOpaque) BOOL opaque;
@property(getter=isHidden) BOOL hidden;
@property float opacity;
@property CGFloat cornerRadius;
@property BOOL masksToBounds;
@property unsigned autoresizingMask;
@property(copy) NSString *contentsGravity;
@property(copy) NSString *name;
@property BOOL needsDisplayOnBoundsChange;
@property(weak) id delegate;
@property(retain) id contents;
@property(copy) NSDictionary *actions;
@property void *backgroundColor;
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
- (void)removeAllAnimations;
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

// Nothing is animated, so changes always show at once.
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
// How pictures get to windows. AppKit sets these when it starts.
EXPORT extern void (*idunn_show_picture)(word window, const struct idunn_picture *picture);
// Which shared textures a window can show. Source/HostWindow.rs has the same numbers.
enum idunn_shares { IDUNN_SHARES_NOTHING, IDUNN_SHARES_MAIN_MEMORY, IDUNN_SHARES_ALL };
EXPORT extern enum idunn_shares (*idunn_window_shares)(word window);
// Wait until a window can take another one. No if that takes more than a second.
EXPORT extern BOOL (*idunn_wait_for_window)(word window);
