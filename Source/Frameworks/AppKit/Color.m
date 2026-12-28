// Colors, and the appearance that decides which ones the system uses.
#include "Host.h"

NSString *const NSAppearanceNameAqua = @"NSAppearanceNameAqua";
NSString *const NSAppearanceNameDarkAqua = @"NSAppearanceNameDarkAqua";

static NSAppearance *drawing_appearance;

@implementation NSAppearance
+ (NSAppearance *)appearanceNamed:(NSString *)name {
    if (!name) return nil;
    NSAppearance *appearance = [NSAppearance new];
    appearance->_name = [name copy];
    return appearance;
}
+ (NSAppearance *)currentDrawingAppearance {
    return drawing_appearance ? drawing_appearance : [self appearanceNamed:NSAppearanceNameAqua];
}
+ (void)idunnSetCurrent:(NSAppearance *)appearance {
    drawing_appearance = appearance;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) _name = [[coder decodeObjectForKey:@"NSAppearanceName"] copy];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_name forKey:@"NSAppearanceName"];
}
@end

// Apple's pages name these and give no numbers, so the gray and how much it covers are our own choice.
static const struct system_color {
    const char *name;
    double white, alpha, dark_white, dark_alpha;
} SYSTEM_COLORS[] = {
    {"windowBackgroundColor", 0.925, 1, 0.12, 1},
    {"labelColor", 0, 0.85, 1, 0.85},
    {"textColor", 0, 1, 1, 1},
    {"textBackgroundColor", 1, 1, 0.12, 1},
    {"controlColor", 1, 1, 0.35, 1},
    {"controlTextColor", 0, 0.85, 1, 0.85},
    {"disabledControlTextColor", 0, 0.25, 1, 0.25},
    {"controlBackgroundColor", 1, 1, 0.12, 1},
};

@implementation NSColor {
    IdunnColor *fixed;
    // For a color of the system.
    const struct system_color *named;
    IdunnColor *light, *dark;
}
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    NSColor *color = [self new];
    color->fixed = [[IdunnColor alloc] initWithRed:red green:green blue:blue alpha:alpha];
    return color;
}
+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    return [self colorWithSRGBRed:red green:green blue:blue alpha:alpha];
}
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    return [self colorWithSRGBRed:white green:white blue:white alpha:alpha];
}
+ (NSColor *)clearColor {
    return [self colorWithWhite:0 alpha:0];
}
+ (NSColor *)blackColor {
    return [self colorWithWhite:0 alpha:1];
}
+ (NSColor *)whiteColor {
    return [self colorWithWhite:1 alpha:1];
}

// ---- Colors of the system ----

- (BOOL)takeName:(NSString *)name {
    for (NSUInteger i = 0; i < sizeof SYSTEM_COLORS / sizeof *SYSTEM_COLORS; i++) {
        const struct system_color *found = &SYSTEM_COLORS[i];
        if (![name isEqualToString:[NSString stringWithUTF8String:found->name]]) continue;
        named = found;
        light = [[IdunnColor alloc] initWithRed:found->white green:found->white blue:found->white alpha:found->alpha];
        dark = [[IdunnColor alloc] initWithRed:found->dark_white green:found->dark_white blue:found->dark_white alpha:found->dark_alpha];
        return YES;
    }
    return NO;
}
+ (NSColor *)idunnColorNamed:(NSString *)name {
    NSColor *color = [self new];
    [color takeName:name];
    return color;
}
#define SYSTEM(name)                                                                                                   \
    +(NSColor *)name {                                                                                                 \
        return [self idunnColorNamed:@ #name];                                                                         \
    }
SYSTEM(windowBackgroundColor)
SYSTEM(labelColor)
SYSTEM(textColor)
SYSTEM(textBackgroundColor)
SYSTEM(controlColor)
SYSTEM(controlTextColor)
SYSTEM(disabledControlTextColor)
SYSTEM(controlBackgroundColor)
#undef SYSTEM

// ---- Archives ----

// The keys and the kinds are from viraptor/ibtool. Numbers are a text, perhaps with a NUL.
static int numbers_in(NSCoder *coder, NSString *key, CGFloat *numbers) {
    NSUInteger length = 0;
    const void *bytes = [coder decodeBytesForKey:key returnedLength:&length];
    if (!bytes) return 0;
    NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    int count = 0;
    while (count < 4 && appkit_numbers(text, numbers, count + 1)) count++;
    return count;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super init])) return nil;
    enum { CALIBRATED_RGB = 1, DEVICE_RGB, CALIBRATED_WHITE, DEVICE_WHITE, NAMED = 6 };
    NSInteger kind = [coder decodeIntegerForKey:@"NSColorSpace"];
    if (kind == NAMED) {
        if ([self takeName:[coder decodeObjectForKey:@"NSColorName"]]) return self;
        // The color that it had where the file was made.
        NSColor *other = [coder decodeObjectForKey:@"NSColor"];
        return other ? other : [NSColor blackColor];
    }
    // The components are in a color space of their own, which is sRGB or close to it. The other
    // numbers are the same color in Apple's generic space.
    CGFloat numbers[4];
    BOOL is_white = kind == CALIBRATED_WHITE || kind == DEVICE_WHITE;
    int count = numbers_in(coder, @"NSComponents", numbers);
    if (!count) count = numbers_in(coder, is_white ? @"NSWhite" : @"NSRGB", numbers);
    int colors = is_white ? 1 : 3;
    if ((!is_white && kind != CALIBRATED_RGB && kind != DEVICE_RGB) || count < colors) {
        NSLog(@"a color of kind %ld is not supported and becomes black", (long)kind);
        return [NSColor blackColor];
    }
    CGFloat alpha = count > colors ? numbers[colors] : 1;
    fixed = [[IdunnColor alloc] initWithRed:numbers[0] green:numbers[is_white ? 0 : 1] blue:numbers[is_white ? 0 : 2] alpha:alpha];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot archive colors"];
}
- (id)copyWithZone:(void *)zone {
    return self;
}

// ---- Use ----

- (IdunnColor *)idunnColor {
    if (!named) return fixed;
    return [[NSAppearance currentDrawingAppearance].name isEqualToString:NSAppearanceNameDarkAqua] ? dark : light;
}
- (CGColorRef)CGColor {
    return (__bridge CGColorRef)self.idunnColor;
}
- (void)setFill {
    IdunnCanvas *canvas = idunn_current_canvas();
    if (canvas) canvas->fill = self.idunnColor;
}
- (void)set {
    [self setFill];
}
- (CGFloat)redComponent {
    return self.idunnColor->red;
}
- (CGFloat)greenComponent {
    return self.idunnColor->green;
}
- (CGFloat)blueComponent {
    return self.idunnColor->blue;
}
- (CGFloat)alphaComponent {
    return self.idunnColor->alpha;
}
@end

void NSRectFill(NSRect rect) {
    IdunnCanvas *canvas = idunn_current_canvas();
    if (canvas) [canvas replace:rect color:canvas->fill];
}
