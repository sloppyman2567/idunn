// Controls, which leave what they show to a cell, and boxes.
#include "Host.h"

// A property that belongs to the cell, whose change shows.
#define OF_CELL(CellClass, type, name, Name)                                                                           \
    -(type)name {                                                                                                      \
        return ((CellClass *)self.cell).name;                                                                          \
    }                                                                                                                  \
    -(void)set##Name : (type)value {                                                                                   \
        ((CellClass *)self.cell).name = value;                                                                         \
        self.needsDisplay = YES;                                                                                       \
    }

@implementation NSControl
@dynamic enabled, font, alignment, stringValue;
+ (Class)cellClass {
    return [NSActionCell class];
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) self.cell = [[[self class] cellClass] new];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super initWithCoder:coder])) return nil;
    NSCell *cell = [coder decodeObjectForKey:@"NSCell"];
    if ([cell isKindOfClass:[[self class] cellClass]]) self.cell = cell;
    if ([coder containsValueForKey:@"NSEnabled"]) self.enabled = [coder decodeBoolForKey:@"NSEnabled"];
    return self;
}
- (void)setCell:(NSCell *)cell {
    _cell = cell;
    cell.controlView = self;
    self.needsDisplay = YES;
}
- (BOOL)isEnabled {
    return self.cell.enabled;
}
- (void)setEnabled:(BOOL)enabled {
    self.cell.enabled = enabled;
    self.needsDisplay = YES;
}
OF_CELL(NSCell, NSFont *, font, Font)
OF_CELL(NSCell, NSTextAlignment, alignment, Alignment)
OF_CELL(NSCell, NSString *, stringValue, StringValue)
- (void)drawRect:(NSRect)rect {
    [self.cell drawWithFrame:self.bounds inView:self];
}
- (BOOL)sendAction:(SEL)action to:(id)target {
    return action && [NSApp sendAction:action to:target from:self];
}
- (void)performClick:(id)sender {
    if (self.enabled) [self sendAction:self.action to:self.target];
}
@end

@implementation NSButton
@dynamic title, image, keyEquivalent, bordered, bezelStyle, bezelColor, imagePosition, state;
+ (Class)cellClass {
    return [NSButtonCell class];
}
OF_CELL(NSButtonCell, NSString *, title, Title)
OF_CELL(NSCell, NSImage *, image, Image)
OF_CELL(NSButtonCell, NSString *, keyEquivalent, KeyEquivalent)
OF_CELL(NSButtonCell, NSUInteger, bezelStyle, BezelStyle)
OF_CELL(NSButtonCell, NSColor *, bezelColor, BezelColor)
OF_CELL(NSButtonCell, NSCellImagePosition, imagePosition, ImagePosition)
OF_CELL(NSCell, NSInteger, state, State)
- (BOOL)isBordered {
    return ((NSButtonCell *)self.cell).bordered;
}
- (void)setBordered:(BOOL)bordered {
    ((NSButtonCell *)self.cell).bordered = bordered;
    self.needsDisplay = YES;
}
- (void)highlight:(BOOL)is_highlighted {
    self.cell.highlighted = is_highlighted;
    self.needsDisplay = YES;
}
// The button takes all events until the mouse is released, as on macOS. Subclasses count on
// that: what they do after [super mouseDown:] comes after the click.
- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    const NSUInteger mask = 1ul << NSEventTypeLeftMouseUp | 1ul << NSEventTypeLeftMouseDragged;
    BOOL is_inside = YES;
    [self highlight:YES];
    while (event.type != NSEventTypeLeftMouseUp && self.window) {
        event = [NSApp nextEventMatchingMask:mask untilDate:[NSDate distantFuture] inMode:NSEventTrackingRunLoopMode dequeue:YES];
        BOOL now = event.window == self.window && idunn_is_inside([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
        if (now != is_inside) [self highlight:now];
        is_inside = now;
    }
    [self highlight:NO];
    if (is_inside && self.window) [self sendAction:self.action to:self.target];
}
@end

@implementation NSImageView
@dynamic image, imageScaling, imageAlignment;
+ (Class)cellClass {
    return [NSImageCell class];
}
OF_CELL(NSCell, NSImage *, image, Image)
OF_CELL(NSImageCell, NSImageScaling, imageScaling, ImageScaling)
OF_CELL(NSImageCell, NSImageAlignment, imageAlignment, ImageAlignment)
@end

@implementation NSBox
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _borderType = NSGrooveBorder;
        _borderWidth = 1;
        _title = @"Title";
        _titlePosition = 2; // NSAtTop
        self.contentView = [[NSView alloc] initWithFrame:self.bounds];
        _contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super initWithCoder:coder])) return nil;
    _boxType = (NSBoxType)[coder decodeIntegerForKey:@"NSBoxType"];
    _borderType = (NSBorderType)[coder decodeIntegerForKey:@"NSBorderType"];
    // The width is an object and the radius is not.
    NSNumber *width = [coder decodeObjectForKey:@"NSBorderWidth2"];
    if ([width isKindOfClass:[NSNumber class]]) _borderWidth = width.doubleValue;
    _cornerRadius = [coder decodeDoubleForKey:@"NSCornerRadius2"];
    _fillColor = [coder decodeObjectForKey:@"NSFillColor2"];
    _borderColor = [coder decodeObjectForKey:@"NSBorderColor2"];
    _transparent = [coder decodeBoolForKey:@"NSTransparent"];
    _titlePosition = (NSUInteger)[coder decodeIntegerForKey:@"NSTitlePosition"];
    NSTextFieldCell *title = [coder decodeObjectForKey:@"NSTitleCell"];
    if ([title isKindOfClass:[NSCell class]]) _title = title.stringValue;
    // It is one of the subviews already, and has its place in the file.
    NSView *content = [coder decodeObjectForKey:@"NSContentView"];
    if (content) {
        [_contentView removeFromSuperview];
        _contentView = content;
        if (content.superview != self) [self addSubview:content];
    }
    return self;
}
- (void)setContentView:(NSView *)view {
    [_contentView removeFromSuperview];
    _contentView = view;
    if (!view) return;
    view.frame = self.bounds;
    [self addSubview:view];
}
#define SHOWN(type, name, Name)                                                                                        \
    -(void)set##Name : (type)value {                                                                                   \
        _##name = value;                                                                                               \
        self.needsDisplay = YES;                                                                                       \
    }
SHOWN(NSBoxType, boxType, BoxType)
SHOWN(NSBorderType, borderType, BorderType)
SHOWN(CGFloat, borderWidth, BorderWidth)
SHOWN(CGFloat, cornerRadius, CornerRadius)
SHOWN(NSColor *, fillColor, FillColor)
SHOWN(NSColor *, borderColor, BorderColor)
SHOWN(BOOL, transparent, Transparent)
- (void)drawRect:(NSRect)rect {
    if (_transparent || _boxType != NSBoxCustom) return;
    IdunnCanvas *canvas = idunn_current_canvas();
    NSRect all = self.bounds;
    // Apple's page says that only a box with a line shows the color. Roblox's installer has one without
    // a line that is only there for its color, so it is drawn in both cases.
    [canvas fill:all radius:_cornerRadius color:_fillColor.idunnColor];
    if (_borderType != NSLineBorder) return;
    CGFloat half = _borderWidth / 2;
    NSRect line = CGRectMake(all.origin.x + half, all.origin.y + half, all.size.width - _borderWidth, all.size.height - _borderWidth);
    [canvas outline:line radius:_cornerRadius - half width:_borderWidth color:_borderColor.idunnColor];
}
@end
