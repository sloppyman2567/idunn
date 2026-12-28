// Cells: what controls show, and how it looks. The look is our own. The packed flags in nib files
// are described in viraptor/ibtool's constants.py.
#include "Host.h"

static CGFloat weight_of(NSFont *font) { return [font.fontName rangeOfString:@"Bold"].length ? 700 : 400; }

@implementation NSCell
- (instancetype)init {
    if ((self = [super init])) {
        _enabled = YES;
        _stringValue = @"";
        _alignment = NSTextAlignmentNatural;
        _font = [NSFont systemFontOfSize:0];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self init])) return nil;
    enum { DISABLED = 0x20000000 };
    enum { ALIGNED_RIGHT = 0x4000000, CENTERED = 0x8000000, ALIGNED_NATURALLY = 0x10000000 };
    unsigned flags = (unsigned)[coder decodeInt64ForKey:@"NSCellFlags"], more = (unsigned)[coder decodeInt64ForKey:@"NSCellFlags2"];
    _enabled = !(flags & DISABLED);
    _state = flags >> 31;
    _alignment = more & CENTERED            ? NSTextAlignmentCenter
                 : more & ALIGNED_RIGHT     ? NSTextAlignmentRight
                 : more & ALIGNED_NATURALLY ? NSTextAlignmentNatural
                                            : NSTextAlignmentLeft;
    _tag = [coder decodeIntegerForKey:@"NSTag"];
    NSFont *font = [coder decodeObjectForKey:@"NSSupport"];
    if ([font isKindOfClass:[NSFont class]]) _font = font;
    id contents = [coder decodeObjectForKey:@"NSContents"];
    if ([contents isKindOfClass:[NSString class]]) _stringValue = [contents copy];
    if ([contents isKindOfClass:[NSImage class]]) _image = contents;
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot archive cells"];
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    [self drawInteriorWithFrame:frame inView:view];
}
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
}
@end

@implementation NSActionCell
@end
@implementation NSTextFieldCell
@end

// Where a picture goes in a frame. `down` is the direction of y.
static CGRect place_image(CGSize size, CGRect frame, NSImageScaling scaling, NSImageAlignment alignment, BOOL down) {
    CGFloat across = frame.size.width / size.width, along = frame.size.height / size.height;
    CGFloat scale = across < along ? across : along;
    if (scaling == NSImageScaleNone || (scaling == NSImageScaleProportionallyDown && scale > 1)) scale = 1;
    if (scaling == NSImageScaleAxesIndependently) {
        size = frame.size;
    } else {
        size = CGSizeMake(size.width * scale, size.height * scale);
    }
    BOOL left = alignment == NSImageAlignLeft || alignment == NSImageAlignTopLeft || alignment == NSImageAlignBottomLeft;
    BOOL right = alignment == NSImageAlignRight || alignment == NSImageAlignTopRight || alignment == NSImageAlignBottomRight;
    BOOL top = alignment == NSImageAlignTop || alignment == NSImageAlignTopLeft || alignment == NSImageAlignTopRight;
    BOOL bottom = alignment == NSImageAlignBottom || alignment == NSImageAlignBottomLeft || alignment == NSImageAlignBottomRight;
    BOOL low = down ? top : bottom, high = down ? bottom : top;
    CGFloat free_x = frame.size.width - size.width, free_y = frame.size.height - size.height;
    return CGRectMake(frame.origin.x + (left ? 0 : right ? free_x : free_x / 2), frame.origin.y + (low ? 0 : high ? free_y : free_y / 2),
                      size.width, size.height);
}

@implementation NSImageCell
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super initWithCoder:coder])) return nil;
    _imageScaling = (NSImageScaling)[coder decodeIntegerForKey:@"NSScale"];
    _imageAlignment = (NSImageAlignment)[coder decodeIntegerForKey:@"NSAlign"];
    return self;
}
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    NSImage *image = self.image;
    NSSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return;
    [image drawInRect:place_image(size, frame, _imageScaling, _imageAlignment, view.isFlipped)];
}
@end

@implementation NSButtonCell
- (instancetype)init {
    if ((self = [super init])) {
        self.stringValue = @"Button";
        self.alignment = NSTextAlignmentCenter;
        _keyEquivalent = @"";
        _bordered = YES;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super initWithCoder:coder])) return nil;
    enum { BORDERED = 0x00800000, IMAGE_POSITION = 0x00780000 };
    static const struct {
        unsigned flags;
        NSCellImagePosition position;
    } POSITIONS[] = {
        {0x00400000, NSImageOnly},  {0x00480000, NSImageOverlaps}, {0x00380000, NSImageLeft},
        {0x00280000, NSImageRight}, {0x00180000, NSImageBelow},    {0x00080000, NSImageAbove},
    };
    unsigned flags = (unsigned)[coder decodeInt64ForKey:@"NSButtonFlags"];
    _bordered = (flags & BORDERED) != 0;
    for (int i = 0; i < 6; i++) {
        if ((flags & IMAGE_POSITION) == POSITIONS[i].flags) _imagePosition = POSITIONS[i].position;
    }
    _bezelStyle = (NSUInteger)[coder decodeIntegerForKey:@"NSBezelStyle"];
    _bezelColor = [coder decodeObjectForKey:@"NSBezelTintColor"];
    NSString *key = [coder decodeObjectForKey:@"NSKeyEquivalent"];
    _keyEquivalent = key ? [key copy] : @"";
    NSImage *image = [coder decodeObjectForKey:@"NSNormalImage"];
    if ([image isKindOfClass:[NSImage class]]) self.image = image;
    return self;
}
- (NSString *)title {
    return self.stringValue;
}
- (void)setTitle:(NSString *)title {
    self.stringValue = title;
}
- (IdunnColor *)fillColor {
    return (_bezelColor ? _bezelColor : [NSColor controlColor]).idunnColor;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (_bordered) {
        const CGFloat MARGIN = 1.5, RADIUS = 6;
        IdunnCanvas *canvas = idunn_current_canvas();
        NSRect shape = CGRectMake(frame.origin.x + MARGIN, frame.origin.y + MARGIN, frame.size.width - 2 * MARGIN, frame.size.height - 2 * MARGIN);
        [canvas fill:shape radius:RADIUS color:self.fillColor];
        IdunnColor *line = [[IdunnColor alloc] initWithRed:0.5 green:0.5 blue:0.5 alpha:0.5];
        [canvas outline:shape radius:RADIUS width:1 color:line];
        if (self.highlighted) [canvas fill:shape radius:RADIUS color:line];
    }
    [self drawInteriorWithFrame:frame inView:view];
}
// Text that can be read on the button, whatever its color is.
- (IdunnColor *)textColor {
    IdunnColor *plain = (self.enabled ? [NSColor controlTextColor] : [NSColor disabledControlTextColor]).idunnColor;
    if (!_bordered || !_bezelColor) return plain;
    IdunnColor *under = self.fillColor;
    CGFloat white = 0.2126 * under->red + 0.7152 * under->green + 0.0722 * under->blue < 0.6;
    return [[IdunnColor alloc] initWithRed:white green:white blue:white alpha:plain->alpha];
}
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    const CGFloat GAP = 4, MARGIN = 6;
    NSImage *image = _imagePosition == NSNoImage ? nil : self.image;
    NSString *title = image && _imagePosition == NSImageOnly ? @"" : self.title;
    NSSize picture = image.size, text = {0, 0};
    CGFloat size = self.font.pointSize, weight = weight_of(self.font);
    if (title.length) text = [IdunnCanvas sizeOfText:title size:size weight:weight];
    BOOL overlaps = _imagePosition == NSImageOverlaps, is_beside = _imagePosition == NSImageLeft || _imagePosition == NSImageRight;
    BOOL comes_first = _imagePosition == NSImageLeft || _imagePosition == NSImageAbove;
    CGFloat gap = image && title.length && !overlaps ? GAP : 0;
    CGFloat both_wide = is_beside ? picture.width + gap + text.width : 0, both_high = is_beside ? 0 : picture.height + gap + text.height;

    // Places from the top left corner, first those of the picture and the text in the middle.
    CGPoint picture_at = {(frame.size.width - picture.width) / 2, (frame.size.height - picture.height) / 2};
    CGPoint text_at = {(frame.size.width - text.width) / 2, (frame.size.height - text.height) / 2};
    if (image && !overlaps && is_beside) {
        CGFloat start = (frame.size.width - both_wide) / 2;
        picture_at.x = comes_first ? start : start + text.width + gap;
        text_at.x = comes_first ? start + picture.width + gap : start;
    } else if (image && !overlaps) {
        CGFloat start = (frame.size.height - both_high) / 2;
        picture_at.y = comes_first ? start : start + text.height + gap;
        text_at.y = comes_first ? start + picture.height + gap : start;
    } else if (self.alignment != NSTextAlignmentCenter) {
        text_at.x = self.alignment == NSTextAlignmentRight ? frame.size.width - text.width - MARGIN : MARGIN;
    }
    BOOL down = view.isFlipped;
    CGFloat bottom = frame.origin.y + frame.size.height;
    CGFloat picture_y = down ? frame.origin.y + picture_at.y : bottom - picture_at.y - picture.height;
    [image drawInRect:CGRectMake(frame.origin.x + picture_at.x, picture_y, picture.width, picture.height)];
    CGPoint corner = {frame.origin.x + text_at.x, down ? frame.origin.y + text_at.y : bottom - text_at.y};
    if (title.length) [idunn_current_canvas() drawText:title at:corner size:size weight:weight color:self.textColor];
}
@end
