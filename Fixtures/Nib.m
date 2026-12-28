// Nib files, and what they put on the screen. With an argument it writes the files into the
// folder of the program. Without one it is a program whose main nib file has the delegate and a menu.
// The delegate opens the window. It stays until there is a file named Seen, and then
// the status is 42, or 1 after printing the line of the check that failed.
#include "../Source/Frameworks/AppKit/AppKit.h"

int printf(const char *pattern, ...);
void exit(int code);
Class objc_allocateClassPair(Class super, const char *name, size_t extra);
void objc_registerClassPair(Class class);
_Bool CGRectEqualToRect(CGRect left, CGRect right);

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

// ---- Writing ----

// An object of any class, as its keys and values.
@interface Entry : NSObject {
    @package
    NSDictionary *values;
}
@end
@implementation Entry
- (void)encodeWithCoder:(NSCoder *)coder {
    for (NSString *key in values) {
        id value = values[key];
        if ([value isKindOfClass:[NSData class]]) {
            [coder encodeBytes:[value bytes] length:[value length] forKey:key];
            // The width of a box is a number that is an object.
        } else if (![value isKindOfClass:[NSNumber class]] || [key isEqualToString:@"NSBorderWidth2"]) {
            [coder encodeObject:value forKey:key];
        } else if (*[value objCType] == 'c' || *[value objCType] == 'B') {
            [coder encodeBool:[value boolValue] forKey:key];
        } else if (*[value objCType] == 'd') {
            [coder encodeDouble:[value doubleValue] forKey:key];
        } else {
            [coder encodeInt64:[value longLongValue] forKey:key];
        }
    }
}
@end
static id entry(NSString *name, NSDictionary *values) {
    NSString *own = [@"Entry_" stringByAppendingString:name];
    Class class = NSClassFromString(own);
    if (!class) {
        class = objc_allocateClassPair([Entry class], own.UTF8String, 0);
        objc_registerClassPair(class);
        [NSKeyedArchiver setClassName:name forClass:class];
    }
    Entry *entry = [class new];
    entry->values = values;
    return entry;
}
static id outlet(id source, id destination, NSString *label) {
    return entry(@"NSNibOutletConnector", @{@"NSSource" : source, @"NSDestination" : destination, @"NSLabel" : label});
}
static id action(id source, id destination, NSString *label) {
    return entry(@"NSNibControlConnector", @{@"NSSource" : source, @"NSDestination" : destination, @"NSLabel" : label});
}
static id rgb(const char *text) {
    return entry(@"NSColor", @{@"NSColorSpace" : @1, @"NSRGB" : [NSData dataWithBytes:text length:__builtin_strlen(text) + 1]});
}
static void write_file(NSString *folder, NSString *name, NSArray *objects, id root, NSArray *parents, NSArray *connections) {
    NSDictionary *all = @{@"NSRoot" : root, @"NSObjectsKeys" : objects, @"NSObjectsValues" : parents, @"NSConnections" : connections};
    NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
    [archiver encodeObject:entry(@"NSIBObjectData", all) forKey:@"IB.objectdata"];
    [archiver finishEncoding];
    CHECK([archiver.encodedData writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES]);
}
static void write_files(NSString *folder) {
    id owner = entry(@"NSCustomObject", @{@"NSClassName" : @"NSApplication"});
    id program = entry(@"NSCustomObject", @{@"NSClassName" : @"Program"});
    id quit = entry(@"NSMenuItem", @{@"NSTitle" : @"Command", @"NSKeyEquiv" : @"k", @"NSKeyEquivModMask" : @(1 << 20), @"NSTag" : @7});
    id menu = entry(@"NSMenu", @{@"NSTitle" : @"Main", @"NSName" : @"_NSMainMenu", @"NSMenuItems" : @[ quit ]});
    write_file(folder, @"Main.nib", @[ program, menu, quit ], owner, @[ owner, owner, menu ],
               @[ outlet(owner, program, @"delegate"), action(quit, program, @"command:") ]);

    owner = entry(@"NSCustomObject", @{@"NSClassName" : @"Program"});
    id box = entry(@"NSBox", @{
        @"NSFrame" : @"{{0, 0}, {300, 50}}", @"NSvFlags" : @(0x100 | 2), @"NSBoxType" : @4, @"NSBorderType" : @0, @"NSBorderWidth2" : @0.0,
        @"NSFillColor2" : rgb("0 1 0"), @"NSContentView" : entry(@"NSView", @{@"NSFrameSize" : @"{300, 50}", @"NSvFlags" : @0x112})
    });
    id cover = entry(@"NSBox", @{
        @"NSFrame" : @"{{0, 0}, {300, 200}}", @"NSvFlags" : @(-0x80000000ll | 0x100), @"NSBoxType" : @4, @"NSFillColor2" : rgb("0 0 0")
    });
    id picture = entry(@"NSCustomResource", @{@"NSClassName" : @"NSImage", @"NSResourceName" : @"Dot"});
    id image = entry(@"NSImageView", @{
        @"NSFrame" : @"{{10, 100}, {40, 40}}", @"NSvFlags" : @0x100, @"NSEnabled" : @YES,
        @"NSCell" : entry(@"NSImageCell", @{@"NSContents" : picture, @"NSScale" : @1, @"NSAlign" : @0})
    });
    id cell = entry(@"NSButtonCell", @{
        @"NSContents" : @"Go", @"NSCellFlags" : @(-2080374784ll), @"NSCellFlags2" : @0x8008000, @"NSButtonFlags" : @0x36804000,
        @"NSBezelTintColor" : rgb("0 0 1"), @"NSSupport" : entry(@"NSFont", @{@"NSName" : @".AppleSystemUIFont", @"NSSize" : @13.0})
    });
    id button = entry(@"NSClassSwapper", @{
        @"NSClassName" : @"Press", @"NSOriginalClassName" : @"NSButton", @"NSFrame" : @"{{100, 100}, {80, 40}}", @"NSvFlags" : @0x10c,
        @"NSEnabled" : @YES, @"NSCell" : cell
    });
    id bar = entry(@"NSClassSwapper", @{
        @"NSClassName" : @"Bar", @"NSOriginalClassName" : @"NSView", @"NSFrame" : @"{{0, 60}, {300, 10}}", @"NSvFlags" : @0x10c
    });
    id turned = entry(@"NSCustomView", @{@"NSClassName" : @"Turned", @"NSFrame" : @"{{200, 100}, {50, 50}}", @"NSvFlags" : @0x120});
    id unknown = entry(@"NoSuchClass", @{});
    id rule = entry(@"NSLayoutConstraint", @{@"NSFirstItem" : image, @"NSFirstAttribute" : @3, @"NSConstant" : @5.0});
    id content = entry(@"NSView", @{
        @"NSFrameSize" : @"{300, 200}", @"NSvFlags" : @0x100, @"NSSubviews" : @[ box, image, button, bar, turned, unknown, cover ],
        @"NSAppearance" : entry(@"NSAppearance", @{@"NSAppearanceName" : @"NSAppearanceNameDarkAqua"})
    });
    id window = entry(@"NSWindowTemplate", @{
        @"NSWindowRect" : @"{{50, 60}, {300, 200}}", @"NSWindowStyleMask" : @3, @"NSWindowTitle" : @"Nib", @"NSWindowClass" : @"Panel",
        @"NSWTFlags" : @0x20781800, @"NSWindowView" : content
    });
    write_file(folder, @"Window.nib", @[ window, content, box, image, button, bar, turned, unknown, rule ], owner,
               @[ owner, window, content, content, content, content, content, owner, content ],
               @[ outlet(owner, window, @"panel"), outlet(owner, bar, @"bar"), outlet(owner, button, @"button"), outlet(owner, turned, @"turned"),
                  outlet(owner, bar, @"noSuchOutlet"), outlet(owner, unknown, @"nothing"), action(button, owner, @"pressed:"),
                  action(image, owner, @"noSuchAction:") ]);
    CHECK([[@"no archive" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[folder stringByAppendingPathComponent:@"Broken.nib"] atomically:YES]);
    CHECK([[@"NIBArchive\1" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[folder stringByAppendingPathComponent:@"New.nib"] atomically:YES]);
}

// ---- Reading ----

static NSMutableArray *awake;

@interface Panel : NSPanel
@end
@implementation Panel
@end

@interface Press : NSButton {
    @package
    int clicks_before_return, clicks;
}
@end
@implementation Press
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
    clicks_before_return = clicks;
}
- (void)awakeFromNib {
    [super awakeFromNib];
    [awake addObject:@"button"];
}
@end

@interface Bar : NSView {
    @package
    BOOL came_from_coder;
    int drawn;
}
@end
@implementation Bar
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        came_from_coder = YES;
        self.wantsLayer = YES;
    }
    return self;
}
- (void)drawRect:(NSRect)rect {
    drawn++;
    NSRect all = self.bounds;
    [[NSColor colorWithWhite:0.5 alpha:1] setFill];
    NSRectFill(all);
    all.size.width /= 2;
    [[NSColor colorWithSRGBRed:1 green:0 blue:1 alpha:1] setFill];
    NSRectFill(all);
}
@end

@interface Turned : NSView
@end
@implementation Turned
- (instancetype)initWithCoder:(NSCoder *)coder {
    CHECK(!"custom views get initWithFrame:");
    return nil;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithSRGBRed:1 green:1 blue:0 alpha:1] setFill];
    NSRectFill(CGRectMake(0, 0, 50, 10));
}
@end

@interface Program : NSObject <NSApplicationDelegate>
@property(retain) Panel *panel;
@property(weak) Bar *bar;
@property(weak) Press *button;
@property(weak) Turned *turned;
@property(retain) id nothing;
@end
@implementation Program {
    int commands, awakenings;
}
- (void)awakeFromNib {
    // Once from each file. Outlets are set by then.
    if (++awakenings == 1) {
        CHECK(!_panel && NSApp.delegate == self);
        return;
    }
    CHECK(_panel && _bar && _button && _turned && !_nothing);
    [awake addObject:@"owner"];
}
- (void)command:(id)sender {
    commands++;
}
- (void)pressed:(id)sender {
    CHECK(sender == _button);
    _button->clicks++;
}
- (void)post:(NSEventType)type at:(NSPoint)point {
    [NSApp postEvent:[NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil
                                     eventNumber:0 clickCount:1 pressure:1]
             atStart:NO];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSMenuItem *item = [NSApp.mainMenu itemAtIndex:0];
    CHECK(awakenings == 1 && [NSApp.mainMenu.title isEqualToString:@"Main"] && NSApp.mainMenu.numberOfItems == 1);
    CHECK([item.title isEqualToString:@"Command"] && item.tag == 7 && item.target == self && item.action == @selector(command:));

    NSBundle *bundle = [NSBundle mainBundle];
    NSArray *top = nil;
    for (NSString *name in @[ @"Missing", @"Broken", @"New" ]) CHECK(![bundle loadNibNamed:name owner:self topLevelObjects:&top] && !top);
    CHECK(![NSImage imageNamed:@"Missing"] && ![NSImage imageNamed:nil]);

    awake = [NSMutableArray array];
    CHECK([bundle loadNibNamed:@"Window" owner:self topLevelObjects:&top]);
    CHECK([awake isEqual:@[ @"button", @"owner" ]]);
    CHECK(top.count == 1 && top[0] == _panel && [_panel isKindOfClass:[Panel class]]);
    CHECK([_panel.title isEqualToString:@"Nib"] && _panel.styleMask == 3 && !_panel.visible && _panel.releasedWhenClosed);
    CHECK(CGRectEqualToRect([_panel contentRectForFrameRect:_panel.frame], CGRectMake(50, 60, 300, 200)));

    NSArray *views = _panel.contentView.subviews;
    CHECK(views.count == 6 && views[2] == _button && views[3] == _bar && views[4] == _turned && _turned.superview == _panel.contentView);
    CHECK(((NSView *)views[0]).autoresizingMask == NSViewWidthSizable && ((NSView *)views[5]).hidden && !((NSView *)views[0]).hidden);
    CHECK(((NSBox *)views[0]).borderWidth == 0 && ((NSBox *)views[5]).borderWidth == 1);
    CHECK([_bar.effectiveAppearance.name isEqualToString:NSAppearanceNameDarkAqua] && _bar->came_from_coder && _bar.layer && !_turned.layer);
    CHECK([_button.title isEqualToString:@"Go"] && _button.bordered && _button.enabled && _button.alignment == NSTextAlignmentCenter);
    CHECK(_button.bezelColor.blueComponent == 1 && _button.bezelColor.redComponent == 0 && _button.font.pointSize == 13);
    NSImageView *image = views[1];
    CHECK(image.image.size.width == 2 && image.imageScaling == NSImageScaleAxesIndependently && !image.action);

    // A small layer that moves over the bar for ever.
    CALayer *layer = [CALayer layer];
    layer.backgroundColor = [NSColor colorWithSRGBRed:0 green:1 blue:1 alpha:1].CGColor;
    layer.frame = CGRectMake(-40, 0, 20, 10);
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"position.x"];
    animation.fromValue = @10;
    animation.toValue = @290;
    animation.duration = 1;
    animation.repeatCount = __FLT_MAX__;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [layer addAnimation:animation forKey:@"move"];
    animation.duration = 100;
    CHECK([layer animationForKey:@"move"].duration == 1);
    [_bar.layer addSublayer:layer];

    _panel.backgroundColor = [NSColor colorWithWhite:0.2 alpha:1];
    [_panel makeKeyAndOrderFront:nil];
    [self post:NSEventTypeLeftMouseDown at:CGPointMake(140, 120)];
    [self post:NSEventTypeLeftMouseUp at:CGPointMake(141, 121)];
    // Not a click: the mouse has left the button.
    [self post:NSEventTypeLeftMouseDown at:CGPointMake(140, 120)];
    [self post:NSEventTypeLeftMouseDragged at:CGPointMake(20, 20)];
    [self post:NSEventTypeLeftMouseUp at:CGPointMake(20, 20)];
    [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(look:) userInfo:nil repeats:YES];
}
- (void)look:(NSTimer *)timer {
    NSString *seen = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"Seen"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:seen]) return;
    CHECK(_button->clicks == 1 && _button->clicks_before_return == 1);
    // What the bar drew stays in its layer while another one moves.
    CHECK(_bar->drawn == 1);
    _button.enabled = NO;
    [_button performClick:nil];
    CHECK(_button->clicks == 1);
    [_bar.layer.sublayers[0] removeAllAnimations];
    CHECK(![_bar.layer.sublayers[0] animationForKey:@"move"]);
    // Closing releases the window, and the outlet still has it.
    __weak Panel *panel = _panel;
    [_panel close];
    CHECK(!_panel.visible && [_panel.title isEqualToString:@"Nib"] && panel);
    exit(42);
}
@end

int main(int count, const char **arguments) {
    @autoreleasepool {
        if (count > 1) {
            write_files([NSBundle mainBundle].bundlePath);
            return 0;
        }
    }
    return NSApplicationMain(count, arguments);
}
