// NSEvent. Locations have their origin at the bottom left of the window.
#include "Host.h"
#include "../CoreGraphics/Input.h"

// Where the mouse was last, in its window, and what was pressed.
static NSPoint mouse_location;
static __weak NSWindow *mouse_window;
static NSUInteger pressed_buttons, current_flags;
static NSMutableArray *monitors;

@interface AppKitMonitor : NSObject {
    @package
    NSUInteger mask;
    NSEvent * (^handler)(NSEvent *event);
}
@end
@implementation AppKitMonitor
@end

static NSString *text_of(word character) {
    if (!character) return @"";
    if (character < 0x10000) {
        unichar unit = (unichar)character;
        return [NSString stringWithCharacters:&unit length:1];
    }
    character -= 0x10000;
    unichar units[] = {(unichar)(0xd800 | character >> 10), (unichar)(0xdc00 | (character & 0x3ff))};
    return [NSString stringWithCharacters:units length:2];
}

@implementation NSEvent {
    NSString *characters, *plain_characters;
}
- (instancetype)initWithHost:(const struct host_event *)event window:(NSWindow *)window {
    if (!(self = [super init])) return nil;
    _type = (NSEventType)event->kind;
    _window = window;
    _windowNumber = window.windowNumber;
    _modifierFlags = event->modifiers;
    _timestamp = CACurrentMediaTime();
    BOOL is_key = _type >= NSEventTypeKeyDown && _type <= NSEventTypeFlagsChanged;
    if (is_key) {
        _locationInWindow = mouse_location;
        _keyCode = (unsigned short)event->key;
        _ARepeat = (event->flags & EVENT_REPEATED) != 0;
        characters = text_of(event->character);
        plain_characters = text_of(event->plain_character);
    } else {
        _locationInWindow = CGPointMake(event->x, window.contentView.frame.size.height - event->y);
        _clickCount = (NSInteger)event->clicks;
        _buttonNumber = (NSInteger)event->button;
        _pressure = (event->clicks && !(_type == NSEventTypeLeftMouseUp || _type == NSEventTypeRightMouseUp)) ? 1 : 0;
        if (_type == NSEventTypeScrollWheel) {
            _scrollingDeltaX = _deltaX = event->scroll_x;
            _scrollingDeltaY = _deltaY = event->scroll_y;
            _hasPreciseScrollingDeltas = (event->flags & EVENT_PRECISE) != 0;
        } else if (event->flags & EVENT_HELD) {
            _deltaX = event->scroll_x;
            _deltaY = event->scroll_y;
        } else if (mouse_window == window) {
            // Here down is positive.
            _deltaX = _locationInWindow.x - mouse_location.x;
            _deltaY = mouse_location.y - _locationInWindow.y;
        }
    }
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (void)needKey:(SEL)selector {
    if (_type == NSEventTypeKeyDown || _type == NSEventTypeKeyUp) return;
    [NSException raise:NSInternalInconsistencyException format:@"%@ is only for events of keys", NSStringFromSelector(selector)];
}
- (NSString *)characters {
    [self needKey:_cmd];
    return characters;
}
- (NSString *)charactersIgnoringModifiers {
    [self needKey:_cmd];
    return plain_characters;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"NSEvent: type=%lu loc=(%g,%g) flags=0x%lx win=%ld", (NSUInteger)_type, _locationInWindow.x,
                                      _locationInWindow.y, _modifierFlags, _windowNumber];
}

+ (NSEvent *)make:(NSEventType)type location:(NSPoint)location flags:(NSUInteger)flags time:(NSTimeInterval)time window:(NSInteger)number {
    NSEvent *event = [NSEvent new];
    event->_type = type;
    event->_locationInWindow = location;
    event->_modifierFlags = flags;
    event->_timestamp = time;
    event->_windowNumber = number;
    event->_window = [NSApp windowWithWindowNumber:number];
    return event;
}
+ (NSEvent *)otherEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSUInteger)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(id)context
                        subtype:(short)subtype
                          data1:(NSInteger)data1
                          data2:(NSInteger)data2 {
    NSEvent *event = [self make:type location:location flags:flags time:time window:window];
    event->_subtype = subtype;
    event->_data1 = data1;
    event->_data2 = data2;
    return event;
}
+ (NSEvent *)mouseEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSUInteger)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(id)context
                    eventNumber:(NSInteger)number
                     clickCount:(NSInteger)clicks
                       pressure:(float)pressure {
    NSEvent *event = [self make:type location:location flags:flags time:time window:window];
    event->_clickCount = clicks;
    event->_pressure = pressure;
    BOOL is_right = type == NSEventTypeRightMouseDown || type == NSEventTypeRightMouseUp || type == NSEventTypeRightMouseDragged;
    event->_buttonNumber = is_right ? 1 : type >= NSEventTypeOtherMouseDown ? 2 : 0;
    return event;
}
+ (NSEvent *)keyEventWithType:(NSEventType)type
                        location:(NSPoint)location
                   modifierFlags:(NSUInteger)flags
                       timestamp:(NSTimeInterval)time
                    windowNumber:(NSInteger)window
                         context:(id)context
                      characters:(NSString *)characters
     charactersIgnoringModifiers:(NSString *)plain
                       isARepeat:(BOOL)repeats
                         keyCode:(unsigned short)code {
    NSEvent *event = [self make:type location:location flags:flags time:time window:window];
    event->characters = [characters copy];
    event->plain_characters = [plain copy];
    event->_ARepeat = repeats;
    event->_keyCode = code;
    return event;
}

+ (NSPoint)mouseLocation {
    NSWindow *window = mouse_window;
    return window ? [window convertPointToScreen:mouse_location] : mouse_location;
}
+ (NSUInteger)modifierFlags {
    return current_flags;
}
+ (NSUInteger)pressedMouseButtons {
    return pressed_buttons;
}
+ (id)addLocalMonitorForEventsMatchingMask:(NSUInteger)mask handler:(NSEvent * (^)(NSEvent *event))handler {
    AppKitMonitor *monitor = [AppKitMonitor new];
    monitor->mask = mask;
    monitor->handler = [handler copy];
    if (!monitors) monitors = [NSMutableArray array];
    [monitors addObject:monitor];
    return monitor;
}
+ (void)removeMonitor:(id)monitor {
    if (monitor) [monitors removeObjectIdenticalTo:monitor];
}
@end

NSEvent *appkit_filter_event(NSEvent *event) {
    for (AppKitMonitor *monitor in [monitors copy]) {
        if (event && monitor->mask >> event.type & 1) event = monitor->handler(event);
    }
    return event;
}

NSWindow *appkit_mouse_window(void) { return mouse_window; }

// ---- The pointer without events ----

static BOOL is_held, can_hold = YES;
static NSInteger key_number; // of the window that has the keys, or 0

// Only the program that the user works with may hold it.
static BOOL hold_mouse(BOOL holds) {
    // A game can say so for every picture.
    if (holds == is_held) return can_hold;
    is_held = holds;
    // Without the keys it is for later.
    can_hold = (holds && !key_number) || HOST(window_hold_mouse, holds ? (word)key_number : 0) != 0;
    return can_hold;
}
static BOOL put_mouse(CGPoint point) {
    NSWindow *window = [NSApp windowWithWindowNumber:key_number];
    if (!window) return NO;
    // AppKit counts from the bottom of the main screen.
    point.y = ((NSScreen *)NSScreen.screens.firstObject).frame.size.height - point.y;
    point = [window convertPointFromScreen:point];
    const double x = point.x, y = window.contentView.frame.size.height - point.y;
    if (!HOST(window_put_mouse, (word)key_number, *(const word *)&x, *(const word *)&y)) return NO;
    // This makes no event, and the next one only tells what the mouse does after it.
    mouse_location = point;
    mouse_window = window;
    return YES;
}
static BOOL is_key_down(unsigned short key) { return HOST(window_key_state, key) != 0; }

// What the program or appkit_check_layout saw last.
static uint32_t last_keys[KEY_TABLE];
static BOOL has_keys;
static BOOL read_keys(uint32_t table[KEY_TABLE]) {
    if (!HOST(window_key_table, (word)table)) return NO;
    memcpy(last_keys, table, sizeof(last_keys));
    has_keys = YES;
    return YES;
}
void appkit_check_layout(void) {
    uint32_t before[KEY_TABLE], now[KEY_TABLE];
    const BOOL had = has_keys;
    memcpy(before, last_keys, sizeof(before));
    if (!read_keys(now) || !had || !memcmp(before, now, sizeof(now))) return;
    [(__bridge NSNotificationCenter *)CFNotificationCenterGetDistributedCenter() postNotificationName:LAYOUT_CHANGED object:nil];
}

void appkit_start_input(void) { idunn_input = (struct idunn_input){hold_mouse, put_mouse, is_key_down, read_keys}; }
void appkit_key_window_changed(NSWindow *window) {
    key_number = window.windowNumber;
    if (is_held) HOST(window_hold_mouse, (word)key_number);
    // The desktop tells the layout only to the window that has the keys.
    if (window) appkit_check_layout();
}

void appkit_note_mouse(NSEvent *event) {
    NSUInteger button = 1ul << event.buttonNumber;
    current_flags = event.modifierFlags;
    switch (event.type) {
    case NSEventTypeLeftMouseDown:
    case NSEventTypeRightMouseDown:
    case NSEventTypeOtherMouseDown: pressed_buttons |= button; break;
    case NSEventTypeLeftMouseUp:
    case NSEventTypeRightMouseUp:
    case NSEventTypeOtherMouseUp: pressed_buttons &= ~button; break;
    case NSEventTypeKeyDown:
    case NSEventTypeKeyUp:
    case NSEventTypeFlagsChanged: return;
    default: break;
    }
    mouse_location = event.locationInWindow;
    mouse_window = event.window;
    [NSCursor setHiddenUntilMouseMoves:NO];
}
