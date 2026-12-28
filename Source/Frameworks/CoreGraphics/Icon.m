// The icon of the program, from its bundle.
#include "Canvas.h"

static uint32_t big_endian(const unsigned char *bytes) {
    return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 | (uint32_t)bytes[2] << 8 | bytes[3];
}
// The width of a PNG file, also of one for iOS, which has a chunk CgBI first. Zero for other data.
static uint32_t png_width(NSData *data) {
    const unsigned char *bytes = data.bytes;
    if (data.length < 40 || memcmp(bytes, "\x89PNG\r\n\x1a\n", 8)) return 0;
    if (!memcmp(bytes + 12, "CgBI", 4)) bytes += 16;
    return memcmp(bytes + 12, "IHDR", 4) ? 0 : big_endian(bytes + 16);
}

// An icns file has parts with a type of four letters and their length, which includes these 8
// bytes (en.wikipedia.org/wiki/Apple_Icon_Image_format). Newer sizes are PNG files.
static void add_parts(NSData *file, NSMutableArray *pictures) {
    enum { HEADER = 8 };
    const unsigned char *bytes = file.bytes;
    NSUInteger length = file.length;
    if (length < HEADER || memcmp(bytes, "icns", 4)) return;
    for (NSUInteger at = HEADER, size; length - at >= HEADER; at += size) {
        size = big_endian(bytes + at + 4);
        if (size < HEADER || size > length - at) return;
        [pictures addObject:[file subdataWithRange:NSMakeRange(at + HEADER, size - HEADER)]];
    }
}

// The names in Info.plist that iOS uses. They can leave out the scale and ".png".
static NSArray *names_for_ios(NSDictionary *info) {
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *key in @[@"CFBundleIcons", @"CFBundleIcons~ipad"]) {
        id icons = info[key], primary = [icons isKindOfClass:[NSDictionary class]] ? icons[@"CFBundlePrimaryIcon"] : nil;
        id files = [primary isKindOfClass:[NSDictionary class]] ? primary[@"CFBundleIconFiles"] : nil;
        if ([files isKindOfClass:[NSArray class]]) [names addObjectsFromArray:files];
    }
    id files = info[@"CFBundleIconFiles"];
    if ([files isKindOfClass:[NSArray class]]) [names addObjectsFromArray:files];
    return names;
}

IdunnCanvas *idunn_app_icon(void) {
    enum { ENOUGH = 128 };
    NSBundle *bundle = [NSBundle mainBundle];
    NSMutableArray *pictures = [NSMutableArray array];
    id name = [bundle objectForInfoDictionaryKey:@"CFBundleIconFile"];
    if ([name isKindOfClass:[NSString class]]) {
        NSString *path = [bundle pathForResource:[name stringByDeletingPathExtension] ofType:@"icns"];
        NSData *file = path ? [NSData dataWithContentsOfFile:path] : nil;
        if (file) add_parts(file, pictures);
    }
    NSArray *names = names_for_ios(bundle.infoDictionary);
    NSString *folder = bundle.resourcePath;
    for (NSString *file in names.count ? [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL] : nil) {
        if (![file.pathExtension isEqual:@"png"]) continue;
        for (id start in names) {
            if (![start isKindOfClass:[NSString class]] || ![file hasPrefix:[start stringByDeletingPathExtension]]) continue;
            NSData *data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:file]];
            if (data) [pictures addObject:data];
            break;
        }
    }
    // The smallest one that is large enough, or else the largest.
    NSData *best;
    uint32_t best_width = 0;
    for (NSData *picture in pictures) {
        uint32_t width = png_width(picture);
        if (best_width < ENOUGH ? width > best_width : width >= ENOUGH && width < best_width) {
            best = picture;
            best_width = width;
        }
    }
    return best ? [[IdunnCanvas alloc] initWithPNG:best] : nil;
}

NSData *idunn_square_pixels(IdunnCanvas *picture, NSUInteger side, CGFloat radius) {
    IdunnCanvas *square = [[IdunnCanvas alloc] initWithPixelsWide:side high:side];
    CGFloat scale = side / (CGFloat)MAX(picture->pixels_wide, picture->pixels_high);
    CGSize size = CGSizeMake(picture->pixels_wide * scale, picture->pixels_high * scale);
    CGRect place = CGRectMake((side - size.width) / 2, (side - size.height) / 2, size.width, size.height);
    if (radius > 0) [square clip:place radius:radius * side];
    [square draw:picture in:place opacity:1];
    return square.pixels;
}
