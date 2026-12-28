// Drawing for our own frameworks: a picture in the host's memory, and colors. Programs do not
// see the canvas. CGContext can be built on it when a program needs that.
#pragma once

#include "../Foundation/Foundation.h"
#include "../QuartzCore/Geometry.h"

// What a CGColorRef leads to. Like every object, it works with CFRetain and CFRelease. The
// numbers are sRGB; other color spaces are taken for that.
EXPORT @interface IdunnColor : NSObject {
    @public
    CGFloat red, green, blue, alpha;
}
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
@end
typedef struct CGColor *CGColorRef;

// Source/HostDrawing.rs has the same numbers.
enum canvas_state { CANVAS_SAVE, CANVAS_RESTORE, CANVAS_BEGIN_GROUP, CANVAS_CLEAR };

// The origin is at the top left corner, and y goes down, until a transform changes that.
// Pictures and text are always upright on the screen.
EXPORT @interface IdunnCanvas : NSObject {
    @public
    NSUInteger pixels_wide, pixels_high;
    // The color that NSColor's setFill chose.
    IdunnColor *fill;
}
// Nil if the size is zero or too large.
- (instancetype)initWithPixelsWide:(NSUInteger)width high:(NSUInteger)height;
// Nil if this is no PNG file.
- (instancetype)initWithPNG:(NSData *)data;
// From rows as `pixels` gives them.
- (instancetype)initWithPixels:(NSData *)pixels wide:(NSUInteger)width high:(NSUInteger)height;
- (void)save;
- (void)restore;
- (void)clear;
// What is drawn between these two becomes one picture first.
- (void)beginGroup;
- (void)endGroupWithOpacity:(CGFloat)opacity;
- (void)transform:(CGAffineTransform)transform;
- (void)clip:(CGRect)rect radius:(CGFloat)radius;
- (void)fill:(CGRect)rect radius:(CGFloat)radius color:(IdunnColor *)color;
// Replace what is there, also with a color that lets light through.
- (void)replace:(CGRect)rect color:(IdunnColor *)color;
// The line is as wide inside of the rectangle as outside.
- (void)outline:(CGRect)rect radius:(CGFloat)radius width:(CGFloat)width color:(IdunnColor *)color;
- (void)draw:(IdunnCanvas *)picture in:(CGRect)rect opacity:(CGFloat)opacity;
// The corner is the one that is at the top left on the screen.
- (void)drawText:(NSString *)text at:(CGPoint)corner size:(CGFloat)size weight:(CGFloat)weight color:(IdunnColor *)color;
+ (CGSize)sizeOfText:(NSString *)text size:(CGFloat)size weight:(CGFloat)weight;
// Rows of premultiplied BGRA without gaps, or nil.
- (NSData *)pixels;
@end

// The canvas that this thread draws on, or nil.
EXPORT IdunnCanvas *idunn_current_canvas(void);
// Returns the one before.
EXPORT IdunnCanvas *idunn_set_current_canvas(IdunnCanvas *canvas);

// The picture in the bundle that stands for the program, or nil.
EXPORT IdunnCanvas *idunn_app_icon(void);
// The pixels of a square with all of a picture in its middle. The corners are round with a
// radius that is a part of the side.
EXPORT NSData *idunn_square_pixels(IdunnCanvas *picture, NSUInteger side, CGFloat radius);
