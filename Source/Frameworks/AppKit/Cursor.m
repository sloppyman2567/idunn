// Pointers of the mouse, and the areas of views that have one of their own.
#include "Host.h"

static NSMutableArray *stack; // the last one is the current one
static NSInteger hidden;
static BOOL is_hidden_until_moved;

@implementation NSCursor {
    // The host's name for it, or nil for a picture.
    NSString *name;
    NSData *pixels;
    NSUInteger pixels_wide, pixels_high;
}
- (instancetype)initWithImage:(NSImage *)image hotSpot:(NSPoint)point {
    if (!(self = [super init])) return nil;
    _image = image;
    _hotSpot = point;
    // One pixel for each point. A program may change its picture later, but not the cursor.
    IdunnCanvas *picture = image.idunnCanvas;
    if (!picture) return self;
    pixels_wide = (NSUInteger)image.size.width;
    pixels_high = (NSUInteger)image.size.height;
    IdunnCanvas *canvas = [[IdunnCanvas alloc] initWithPixelsWide:pixels_wide high:pixels_high];
    [canvas draw:picture in:CGRectMake(0, 0, pixels_wide, pixels_high) opacity:1];
    pixels = canvas.pixels;
    return self;
}
+ (NSCursor *)named:(NSString *)name {
    static NSMutableDictionary *known;
    if (!known) known = [NSMutableDictionary dictionary];
    NSCursor *cursor = known[name];
    if (!cursor) {
        cursor = [NSCursor new];
        cursor->name = name;
        known[name] = cursor;
    }
    return cursor;
}
// The names are those of CSS, which GTK uses for the pointers of the desktop.
#define CURSOR(method, name)                                                                                           \
    +(NSCursor *)method {                                                                                              \
        return [self named:@name];                                                                                     \
    }
CURSOR(arrowCursor, "default")
CURSOR(IBeamCursor, "text")
CURSOR(IBeamCursorForVerticalLayout, "vertical-text")
CURSOR(crosshairCursor, "crosshair")
CURSOR(closedHandCursor, "grabbing")
CURSOR(openHandCursor, "grab")
CURSOR(pointingHandCursor, "pointer")
CURSOR(operationNotAllowedCursor, "not-allowed")
CURSOR(dragLinkCursor, "alias")
CURSOR(dragCopyCursor, "copy")
CURSOR(contextualMenuCursor, "context-menu")
CURSOR(resizeLeftCursor, "w-resize")
CURSOR(resizeRightCursor, "e-resize")
CURSOR(resizeLeftRightCursor, "col-resize")
CURSOR(resizeUpCursor, "n-resize")
CURSOR(resizeDownCursor, "s-resize")
CURSOR(resizeUpDownCursor, "row-resize")

+ (NSCursor *)currentCursor {
    return stack.lastObject ?: [self arrowCursor];
}
- (void)set {
    if (!stack) stack = [NSMutableArray array];
    if (stack.lastObject == self) return;
    [stack removeLastObject];
    [stack addObject:self];
    [NSCursor idunnShow];
}
- (void)push {
    if (!stack.count) [[NSCursor arrowCursor] set];
    [stack addObject:self];
    [NSCursor idunnShow];
}
+ (void)pop {
    if (stack.count < 2) return;
    [stack removeLastObject];
    [self idunnShow];
}
- (void)pop {
    [NSCursor pop];
}
+ (void)hide {
    is_hidden_until_moved = NO;
    if (!hidden++) [self idunnShow];
}
+ (void)unhide {
    if (hidden && !--hidden) [self idunnShow];
}
+ (void)setHiddenUntilMouseMoves:(BOOL)hides {
    if (hides == is_hidden_until_moved) return;
    is_hidden_until_moved = hides;
    [self idunnShow];
}
+ (void)idunnShow {
    for (NSWindow *window in NSApp.windows) [self idunnShowIn:window];
}
+ (void)idunnShowIn:(NSWindow *)window {
    NSCursor *cursor = [self currentCursor];
    word number = (word)window.windowNumber;
    if (hidden || is_hidden_until_moved) {
        HOST(window_cursor, number, (word)"none");
    } else if (cursor->pixels) {
        HOST(window_cursor, number, (word)"default", (word)cursor->pixels.bytes, cursor->pixels.length, cursor->pixels_wide | cursor->pixels_high << 32,
             (unsigned)(int)cursor->_hotSpot.x | (word)(unsigned)(int)cursor->_hotSpot.y << 32);
    } else {
        HOST(window_cursor, number, (word)(cursor->name ?: @"default").UTF8String);
    }
}
@end

@implementation IdunnCursorArea
@end
