// Menus and screens: what programs need of them to start.
#include "Host.h"

@implementation NSMenuItem
+ (NSMenuItem *)separatorItem {
    NSMenuItem *item = [NSMenuItem new];
    item->_separatorItem = YES;
    return item;
}
- (instancetype)init {
    return [self initWithTitle:@"" action:NULL keyEquivalent:@""];
}
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key {
    if ((self = [super init])) {
        _title = [title copy];
        _action = action;
        _keyEquivalent = [key copy];
        _keyEquivalentModifierMask = NSEventModifierFlagCommand;
        _enabled = YES;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self initWithTitle:[coder decodeObjectForKey:@"NSTitle"] action:NULL keyEquivalent:[coder decodeObjectForKey:@"NSKeyEquiv"]])) return nil;
    _keyEquivalentModifierMask = (NSUInteger)[coder decodeInt64ForKey:@"NSKeyEquivModMask"];
    _submenu = [coder decodeObjectForKey:@"NSSubmenu"];
    _tag = [coder decodeIntegerForKey:@"NSTag"];
    _state = [coder decodeIntegerForKey:@"NSState"];
    _enabled = ![coder decodeBoolForKey:@"NSIsDisabled"];
    _hidden = [coder decodeBoolForKey:@"NSIsHidden"];
    _separatorItem = [coder decodeBoolForKey:@"NSIsSeparator"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot archive menus"];
}
- (BOOL)hasSubmenu {
    return self.submenu != nil;
}
@end

@implementation NSMenu {
    NSMutableArray *items;
}
- (instancetype)init {
    return [self initWithTitle:@""];
}
- (instancetype)initWithTitle:(NSString *)title {
    if ((self = [super init])) {
        _title = [title copy];
        _autoenablesItems = YES;
        items = [NSMutableArray array];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self initWithTitle:[coder decodeObjectForKey:@"NSTitle"]])) return nil;
    for (NSMenuItem *item in [coder decodeObjectForKey:@"NSMenuItems"]) {
        [self addItem:item];
        item.submenu.supermenu = self;
    }
    NSString *name = [coder decodeObjectForKey:@"NSName"];
    if ([name isEqualToString:@"_NSMainMenu"]) NSApp.mainMenu = self;
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot archive menus"];
}
- (NSArray *)itemArray {
    return [items copy];
}
- (NSInteger)numberOfItems {
    return (NSInteger)items.count;
}
- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    return items[(NSUInteger)index];
}
- (void)addItem:(NSMenuItem *)item {
    [self insertItem:item atIndex:self.numberOfItems];
}
- (void)insertItem:(NSMenuItem *)item atIndex:(NSInteger)index {
    [items insertObject:item atIndex:(NSUInteger)index];
    item.menu = self;
}
- (NSMenuItem *)addItemWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    [self addItem:item];
    return item;
}
- (void)removeItem:(NSMenuItem *)item {
    item.menu = nil;
    [items removeObjectIdenticalTo:item];
}
- (void)setSubmenu:(NSMenu *)menu forItem:(NSMenuItem *)item {
    item.submenu = menu;
    menu.supermenu = self;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    const NSUInteger counted = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
    NSString *typed = event.charactersIgnoringModifiers;
    for (NSMenuItem *item in self.itemArray) {
        if ([item.submenu performKeyEquivalent:event]) return YES;
        NSString *key = item.keyEquivalent;
        if (!key.length || !item.enabled || !item.action) continue;
        // A capital letter stands for Shift.
        NSUInteger wanted = item.keyEquivalentModifierMask & counted;
        if (![key isEqualToString:key.lowercaseString]) wanted |= NSEventModifierFlagShift;
        if (wanted != (event.modifierFlags & counted) || ![key.lowercaseString isEqualToString:typed.lowercaseString]) continue;
        [NSApp sendAction:item.action to:item.target from:item];
        return YES;
    }
    return NO;
}
@end

@implementation NSScreen {
    struct host_screen values;
    NSUInteger number;
}
+ (NSArray *)screens {
    [NSApplication sharedApplication];
    struct host_screen found[16];
    NSUInteger count = HOST(window_screens, (word)found, 16);
    NSMutableArray *screens = [NSMutableArray array];
    for (NSUInteger i = 0; i < count && i < 16; i++) {
        NSScreen *screen = [NSScreen new];
        screen->values = found[i];
        // The first screen has the origin, and y goes up from its bottom.
        screen->values.y = found[0].height - found[i].y - found[i].height;
        screen->number = i + 1;
        [screens addObject:screen];
    }
    return screens;
}
+ (NSScreen *)mainScreen {
    return self.screens.firstObject;
}
- (NSRect)frame {
    return CGRectMake(values.x, values.y, values.width, values.height);
}
- (NSRect)visibleFrame {
    return self.frame;
}
- (CGFloat)backingScaleFactor {
    return values.scale;
}
- (NSInteger)maximumFramesPerSecond {
    return values.refresh_rate > 0 ? (NSInteger)(values.refresh_rate + 0.5) : 60;
}
- (NSString *)localizedName {
    return [NSString stringWithFormat:@"Display %lu", number];
}
- (NSDictionary *)deviceDescription {
    return @{@"NSScreenNumber": @(number)};
}
- (NSRect)convertRectToBacking:(NSRect)rect {
    CGFloat scale = values.scale;
    return CGRectMake(rect.origin.x * scale, rect.origin.y * scale, rect.size.width * scale, rect.size.height * scale);
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[NSScreen class]] && ((NSScreen *)other)->number == number;
}
- (NSUInteger)hash {
    return number;
}
@end
