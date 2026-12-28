// The guest's half of drawing. The host's half is Source/HostDrawing.rs, which answers this trap.
#include "Canvas.h"

typedef unsigned long word;
enum {
#define BRIDGED(name, signature) number_##name,
#include "Bridge.def"
#undef BRIDGED
};
static word drawing_call(word number, const word *arguments) {
    register word x0 __asm__("x0") = arguments[0];
    register word x1 __asm__("x1") = arguments[1];
    register word x2 __asm__("x2") = arguments[2];
    register word x3 __asm__("x3") = arguments[3];
    register word x4 __asm__("x4") = arguments[4];
    register word x5 __asm__("x5") = arguments[5];
    register word x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x59" : "+r"(x0), "+r"(x1) : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16) : "memory", "cc");
    return x0;
}
#define DRAW(name, ...) drawing_call(number_##name, (const word[6]){__VA_ARGS__})

// The host reads these as rows of doubles.
struct shape {
    CGRect rect;
    CGFloat radius, line, red, green, blue, alpha;
};
struct area {
    CGRect rect;
    CGFloat radius_or_opacity;
};
struct font {
    CGFloat size, weight;
};
struct writing {
    CGPoint corner;
    struct font font;
    CGFloat red, green, blue, alpha;
};

@implementation IdunnColor
- (instancetype)initWithRed:(CGFloat)red_ green:(CGFloat)green_ blue:(CGFloat)blue_ alpha:(CGFloat)alpha_ {
    if ((self = [super init])) {
        red = red_;
        green = green_;
        blue = blue_;
        alpha = alpha_;
    }
    return self;
}
@end

static _Thread_local void *current;
IdunnCanvas *idunn_current_canvas(void) { return (__bridge IdunnCanvas *)current; }
IdunnCanvas *idunn_set_current_canvas(IdunnCanvas *canvas) {
    IdunnCanvas *before = idunn_current_canvas();
    current = (__bridge void *)canvas;
    return before;
}

@implementation IdunnCanvas {
    word number;
}
- (instancetype)initWithPixelsWide:(NSUInteger)width high:(NSUInteger)height {
    if (!(self = [super init])) return nil;
    pixels_wide = width;
    pixels_high = height;
    number = DRAW(drawing_new, width, height);
    return number ? self : nil;
}
- (instancetype)initWithPNG:(NSData *)data {
    if (!(self = [super init])) return nil;
    CGSize size;
    number = DRAW(drawing_decode, (word)data.bytes, data.length, (word)&size);
    if (!number) return nil;
    pixels_wide = (NSUInteger)size.width;
    pixels_high = (NSUInteger)size.height;
    return self;
}
- (instancetype)initWithPixels:(NSData *)pixels wide:(NSUInteger)width high:(NSUInteger)height {
    if (!(self = [self initWithPixelsWide:width high:height])) return nil;
    return DRAW(drawing_write, number, (word)pixels.bytes, pixels.length) ? self : nil;
}
- (void)dealloc {
    if (number) DRAW(drawing_free, number);
}
- (void)save {
    DRAW(drawing_state, number, CANVAS_SAVE);
}
- (void)restore {
    DRAW(drawing_state, number, CANVAS_RESTORE);
}
- (void)clear {
    DRAW(drawing_state, number, CANVAS_CLEAR);
}
- (void)beginGroup {
    DRAW(drawing_state, number, CANVAS_BEGIN_GROUP);
}
- (void)endGroupWithOpacity:(CGFloat)opacity {
    DRAW(drawing_end_group, number, (word)&opacity);
}
- (void)transform:(CGAffineTransform)transform {
    DRAW(drawing_transform, number, (word)&transform);
}
- (void)clip:(CGRect)rect radius:(CGFloat)radius {
    struct area area = {rect, radius};
    DRAW(drawing_clip, number, (word)&area);
}
- (void)shape:(CGRect)rect radius:(CGFloat)radius line:(CGFloat)line color:(IdunnColor *)color copies:(BOOL)copies {
    if (!color) return;
    struct shape shape = {rect, radius, line, color->red, color->green, color->blue, color->alpha};
    DRAW(drawing_fill, number, (word)&shape, copies);
}
- (void)fill:(CGRect)rect radius:(CGFloat)radius color:(IdunnColor *)color {
    [self shape:rect radius:radius line:0 color:color copies:NO];
}
- (void)replace:(CGRect)rect color:(IdunnColor *)color {
    [self shape:rect radius:0 line:0 color:color copies:YES];
}
- (void)outline:(CGRect)rect radius:(CGFloat)radius width:(CGFloat)width color:(IdunnColor *)color {
    if (width > 0) [self shape:rect radius:radius line:width color:color copies:NO];
}
- (void)draw:(IdunnCanvas *)picture in:(CGRect)rect opacity:(CGFloat)opacity {
    if (!picture) return;
    struct area area = {rect, opacity};
    DRAW(drawing_image, number, picture->number, (word)&area);
}
- (void)drawText:(NSString *)text at:(CGPoint)corner size:(CGFloat)size weight:(CGFloat)weight color:(IdunnColor *)color {
    if (!color) return;
    struct writing writing = {corner, {size, weight}, color->red, color->green, color->blue, color->alpha};
    DRAW(drawing_text, number, (word)text.UTF8String, (word)&writing);
}
+ (CGSize)sizeOfText:(NSString *)text size:(CGFloat)size weight:(CGFloat)weight {
    struct font font = {size, weight};
    CGSize result = {0, 0};
    DRAW(drawing_text_size, (word)text.UTF8String, (word)&font, (word)&result);
    return result;
}
- (NSData *)pixels {
    NSMutableData *data = [NSMutableData dataWithLength:4 * pixels_wide * pixels_high];
    return DRAW(drawing_read, number, (word)data.mutableBytes, data.length) ? data : nil;
}
@end
