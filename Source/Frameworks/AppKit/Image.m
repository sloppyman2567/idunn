// Pictures and fonts.
#include "Host.h"

@implementation NSImage {
    // One pixel for each point, and four.
    IdunnCanvas *plain, *fine;
}
+ (NSImage *)imageNamed:(NSString *)name {
    if (!name.length) return nil;
    BOOL has_ending = [name.pathExtension.lowercaseString isEqualToString:@"png"];
    NSString *path = [[NSBundle mainBundle] pathForResource:has_ending ? name.stringByDeletingPathExtension : name ofType:@"png"];
    if (!path) {
        // There may only be the finer one.
        NSString *fine = [(has_ending ? name.stringByDeletingPathExtension : name) stringByAppendingString:@"@2x"];
        path = [[NSBundle mainBundle] pathForResource:fine ofType:@"png"];
    }
    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    if (!(self = [super init])) return nil;
    NSString *start = path.stringByDeletingPathExtension;
    IdunnCanvas *own = [self load:path];
    if ([start hasSuffix:@"@2x"]) {
        fine = own;
    } else {
        plain = own;
        NSString *other = [[start stringByAppendingString:@"@2x"] stringByAppendingPathExtension:path.pathExtension];
        if (own) fine = [self load:other];
    }
    return [self finish];
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    plain = [[IdunnCanvas alloc] initWithPNG:data];
    return [self finish];
}
- (instancetype)initWithIdunnCanvas:(IdunnCanvas *)canvas {
    if (!(self = [super init])) return nil;
    plain = canvas;
    return [self finish];
}
- (IdunnCanvas *)idunnCanvas {
    return fine ?: plain;
}
- (IdunnCanvas *)load:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [[IdunnCanvas alloc] initWithPNG:data] : nil;
}
- (instancetype)finish {
    if (!plain && !fine) return nil;
    _size = plain ? CGSizeMake(plain->pixels_wide, plain->pixels_high) : CGSizeMake(fine->pixels_wide / 2.0, fine->pixels_high / 2.0);
    return self;
}
- (BOOL)isValid {
    return YES;
}
- (void)drawInRect:(NSRect)rect {
    BOOL is_fine_screen = [NSScreen mainScreen].backingScaleFactor > 1;
    [idunn_current_canvas() draw:(is_fine_screen && fine) || !plain ? fine : plain in:rect opacity:1];
}
@end

@implementation NSFont
+ (CGFloat)systemFontSize {
    return 13;
}
+ (CGFloat)smallSystemFontSize {
    return 11;
}
- (instancetype)initWithName:(NSString *)name size:(CGFloat)size {
    if ((self = [super init])) {
        _fontName = [name copy];
        _pointSize = size > 0 ? size : [NSFont systemFontSize];
    }
    return self;
}
// The names are the ones in nib files.
+ (NSFont *)systemFontOfSize:(CGFloat)size {
    return [[self alloc] initWithName:@".AppleSystemUIFont" size:size];
}
+ (NSFont *)boldSystemFontOfSize:(CGFloat)size {
    return [[self alloc] initWithName:@".AppleSystemUIFontBold" size:size];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithName:[coder decodeObjectForKey:@"NSName"] size:[coder decodeDoubleForKey:@"NSSize"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_fontName forKey:@"NSName"];
    [coder encodeDouble:_pointSize forKey:@"NSSize"];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end
