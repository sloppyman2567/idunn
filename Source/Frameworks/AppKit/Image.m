// Pictures and fonts.
#include "Host.h"

@implementation NSImage {
    // One pixel for each point, and four.
    IdunnCanvas *plain, *fine;
    NSMutableArray *added;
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
- (instancetype)initWithSize:(NSSize)size {
    if ((self = [super init])) _size = size;
    return self;
}
- (NSArray *)representations {
    return added ? [added copy] : @[];
}
- (void)addRepresentation:(NSImageRep *)representation {
    if (!added) added = [NSMutableArray array];
    if (representation) [added addObject:representation];
}
- (void)removeRepresentation:(NSImageRep *)representation {
    [added removeObjectIdenticalTo:representation];
}
- (IdunnCanvas *)idunnCanvas {
    if (fine || plain) return fine ?: plain;
    NSImageRep *finest = nil;
    for (NSImageRep *each in added) {
        if (each.pixelsWide > finest.pixelsWide) finest = each;
    }
    return finest.idunnCanvas;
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
    [idunn_current_canvas() draw:is_fine_screen || !plain ? self.idunnCanvas : plain in:rect opacity:1];
}
@end

NSString *const NSDeviceRGBColorSpace = @"NSDeviceRGBColorSpace";
NSString *const NSCalibratedRGBColorSpace = @"NSCalibratedRGBColorSpace";
NSString *const NSDeviceWhiteColorSpace = @"NSDeviceWhiteColorSpace";
NSString *const NSCalibratedWhiteColorSpace = @"NSCalibratedWhiteColorSpace";

@implementation NSImageRep
- (IdunnCanvas *)idunnCanvas {
    return nil;
}
@end

@implementation NSBitmapImageRep {
    NSMutableData *own; // nil if the program keeps the pixels
}
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bits
                         samplesPerPixel:(NSInteger)samples
                                hasAlpha:(BOOL)has_alpha
                                isPlanar:(BOOL)is_planar
                          colorSpaceName:(NSString *)space
                            bitmapFormat:(NSUInteger)format
                             bytesPerRow:(NSInteger)row
                            bitsPerPixel:(NSInteger)pixel {
    enum { MOST_PIXELS = 1 << 15 };
    BOOL is_gray = [space isEqualToString:NSDeviceWhiteColorSpace] || [space isEqualToString:NSCalibratedWhiteColorSpace];
    BOOL is_color = [space isEqualToString:NSDeviceRGBColorSpace] || [space isEqualToString:NSCalibratedRGBColorSpace];
    if (width < 1 || height < 1 || width > MOST_PIXELS || height > MOST_PIXELS || bits != 8 || is_planar || !(is_gray || is_color)) return nil;
    if (samples != (is_gray ? 1 : 3) + (has_alpha ? 1 : 0)) return nil;
    if (format & ~(NSUInteger)(NSBitmapFormatAlphaFirst | NSBitmapFormatAlphaNonpremultiplied)) return nil;
    // Zero means that there are no gaps.
    if (!pixel) pixel = samples * bits;
    if (pixel % 8 || pixel < samples * bits || pixel > 64) return nil;
    if (!row) row = width * pixel / 8;
    if (row < width * pixel / 8 || row > MOST_PIXELS * 8) return nil;
    if (!(self = [super init])) return nil;
    self.size = CGSizeMake(width, height);
    self.pixelsWide = width;
    self.pixelsHigh = height;
    self.bitsPerSample = bits;
    self.alpha = has_alpha;
    self.colorSpaceName = space;
    _samplesPerPixel = samples;
    _bitmapFormat = format;
    _bytesPerRow = row;
    _bitsPerPixel = pixel;
    _bitmapData = planes ? planes[0] : NULL;
    if (!_bitmapData) {
        own = [NSMutableData dataWithLength:(NSUInteger)(row * height)];
        if (!own) return nil;
        _bitmapData = own.mutableBytes;
    }
    return self;
}
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bits
                         samplesPerPixel:(NSInteger)samples
                                hasAlpha:(BOOL)has_alpha
                                isPlanar:(BOOL)is_planar
                          colorSpaceName:(NSString *)space
                             bytesPerRow:(NSInteger)row
                            bitsPerPixel:(NSInteger)pixel {
    return [self initWithBitmapDataPlanes:planes
                               pixelsWide:width
                               pixelsHigh:height
                            bitsPerSample:bits
                          samplesPerPixel:samples
                                 hasAlpha:has_alpha
                                 isPlanar:is_planar
                           colorSpaceName:space
                             bitmapFormat:0
                              bytesPerRow:row
                             bitsPerPixel:pixel];
}
- (BOOL)isPlanar {
    return NO;
}
- (NSInteger)numberOfPlanes {
    return 1;
}
- (NSInteger)bytesPerPlane {
    return _bytesPerRow * self.pixelsHigh;
}
- (IdunnCanvas *)idunnCanvas {
    NSInteger width = self.pixelsWide, height = self.pixelsHigh, step = _bitsPerPixel / 8;
    BOOL has_alpha = self.hasAlpha, is_plain = (_bitmapFormat & NSBitmapFormatAlphaNonpremultiplied) != 0;
    NSInteger colors = _samplesPerPixel - (has_alpha ? 1 : 0), first = has_alpha && _bitmapFormat & NSBitmapFormatAlphaFirst ? 1 : 0;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)(4 * width * height)];
    unsigned char *to = data.mutableBytes;
    if (!to) return nil;
    for (NSInteger y = 0; y < height; y++) {
        const unsigned char *from = _bitmapData + y * _bytesPerRow;
        for (NSInteger x = 0; x < width; x++, from += step, to += 4) {
            unsigned alpha = has_alpha ? from[first ? 0 : colors] : 255;
            for (int i = 0; i < 3; i++) {
                unsigned value = from[first + (colors == 1 ? 0 : 2 - i)];
                if (is_plain) value = (value * alpha + 127) / 255;
                to[i] = (unsigned char)(value < alpha ? value : alpha);
            }
            to[3] = (unsigned char)alpha;
        }
    }
    return [[IdunnCanvas alloc] initWithPixels:data wide:(NSUInteger)width high:(NSUInteger)height];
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
