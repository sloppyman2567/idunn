// Touches, presses of keys, and the events that bring them.
#include "Host.h"

@implementation UIEvent {
    UITouch *touch;
}
- (instancetype)initWithTouch:(UITouch *)new modifiers:(NSInteger)modifiers buttons:(NSInteger)buttons {
    if ((self = [super init])) {
        touch = new;
        _timestamp = new.timestamp;
        _modifierFlags = modifiers;
        _buttonMask = buttons;
    }
    return self;
}
- (NSSet *)allTouches {
    return touch ? [NSSet setWithObject:touch] : [NSSet set];
}
- (NSSet *)touchesForView:(UIView *)view {
    return touch.view == view ? self.allTouches : [NSSet set];
}
- (NSSet *)touchesForWindow:(UIWindow *)window {
    return touch.window == window ? self.allTouches : [NSSet set];
}
- (NSArray *)coalescedTouchesForTouch:(UITouch *)one {
    return @[one];
}
- (NSArray *)predictedTouchesForTouch:(UITouch *)one {
    return @[];
}
@end

@implementation UITouch
- (CGFloat)force {
    return 0; // the screen cannot tell
}
- (CGFloat)maximumPossibleForce {
    return 0;
}
- (CGFloat)majorRadius {
    return 20;
}
- (CGFloat)majorRadiusTolerance {
    return 5;
}
- (CGPoint)convert:(CGPoint)point to:(UIView *)view {
    UIWindow *window = self.window;
    point.x -= window.frame.origin.x;
    point.y -= window.frame.origin.y;
    return view ? [view convertPoint:point fromView:nil] : point;
}
- (CGPoint)locationInView:(UIView *)view {
    return [self convert:location to:view];
}
- (CGPoint)previousLocationInView:(UIView *)view {
    return [self convert:previous to:view];
}
- (CGPoint)preciseLocationInView:(UIView *)view {
    return [self locationInView:view];
}
@end

// ---- Keys ----

// The code of the USB standard for each of macOS's codes, or zero.
static const unsigned char usages[128] = {
    // A S D F H G Z X
    0x04, 0x16, 0x07, 0x09, 0x0b, 0x0a, 0x1d, 0x1b,
    // C V section B Q W E R
    0x06, 0x19, 0x64, 0x05, 0x14, 0x1a, 0x08, 0x15,
    // Y T 1 2 3 4 6 5
    0x1c, 0x17, 0x1e, 0x1f, 0x20, 0x21, 0x23, 0x22,
    // = 9 7 - 8 0 ] O
    0x2e, 0x26, 0x24, 0x2d, 0x25, 0x27, 0x30, 0x12,
    // U [ I P return L J '
    0x18, 0x2f, 0x0c, 0x13, 0x28, 0x0f, 0x0d, 0x34,
    // K ; backslash , / N M .
    0x0e, 0x33, 0x31, 0x36, 0x38, 0x11, 0x10, 0x37,
    // tab space ` delete - escape, right and left command
    0x2b, 0x2c, 0x35, 0x2a, 0, 0x29, 0xe7, 0xe3,
    // shift, caps lock, option, control, and the right ones
    0xe1, 0x39, 0xe2, 0xe0, 0xe5, 0xe6, 0xe4, 0,
    // F17 and the number pad: . - * - + - clear -
    0x6c, 0x63, 0, 0x55, 0, 0x57, 0, 0x53,
    // volume up, down, mute, / enter - - F18
    0x80, 0x81, 0x7f, 0x54, 0x58, 0, 0x56, 0x6d,
    // F19 = 0 1 2 3 4 5
    0x6e, 0x67, 0x62, 0x59, 0x5a, 0x5b, 0x5c, 0x5d,
    // 6 7 F20 8 9 and three Japanese keys
    0x5e, 0x5f, 0x6f, 0x60, 0x61, 0x89, 0x87, 0x85,
    // F5 F6 F7 F3 F8 F9 eisu F11
    0x3e, 0x3f, 0x40, 0x3c, 0x41, 0x42, 0x91, 0x44,
    // kana F13 F16 F14 - F10 menu F12
    0x90, 0x68, 0x6b, 0x69, 0, 0x43, 0x65, 0x45,
    // - F15 help home page up, forward delete, F4, end
    0, 0x6a, 0x49, 0x4a, 0x4b, 0x4c, 0x3d, 0x4d,
    // F2, page down, F1, left right down up
    0x3b, 0x4e, 0x3a, 0x50, 0x4f, 0x51, 0x52, 0,
};
NSString *const UIKeyInputUpArrow = @"UIKeyInputUpArrow";
NSString *const UIKeyInputDownArrow = @"UIKeyInputDownArrow";
NSString *const UIKeyInputLeftArrow = @"UIKeyInputLeftArrow";
NSString *const UIKeyInputRightArrow = @"UIKeyInputRightArrow";
NSString *const UIKeyInputEscape = @"UIKeyInputEscape";

static NSString *text_of(word character, NSInteger usage) {
    switch (usage) {
    case 0x29: return UIKeyInputEscape;
    case 0x4f: return UIKeyInputRightArrow;
    case 0x50: return UIKeyInputLeftArrow;
    case 0x51: return UIKeyInputDownArrow;
    case 0x52: return UIKeyInputUpArrow;
    case 0x2a: return @"\b";
    default: break;
    }
    // Other keys without a character have one from macOS's private range.
    if (!character || (character >= 0xf700 && character < 0xf900)) return @"";
    if (character >= 0x10000) {
        character -= 0x10000;
        unichar units[] = {(unichar)(0xd800 | character >> 10), (unichar)(0xdc00 | (character & 0x3ff))};
        return [NSString stringWithCharacters:units length:2];
    }
    unichar unit = (unichar)character;
    return [NSString stringWithCharacters:&unit length:1];
}

@implementation UIKey
- (instancetype)initWithHost:(const struct host_event *)event {
    if ((self = [super init])) {
        _keyCode = event->key < sizeof usages ? usages[event->key] : 0;
        _characters = text_of(event->character, _keyCode);
        _charactersIgnoringModifiers = text_of(event->plain_character, _keyCode);
        _modifierFlags = (NSInteger)event->modifiers & 0x3f0000;
    }
    return self;
}
@end

@implementation UIPress
- (instancetype)initWithHost:(const struct host_event *)event window:(UIWindow *)window {
    if ((self = [super init])) {
        _key = [[UIKey alloc] initWithHost:event];
        _window = window;
        _timestamp = CACurrentMediaTime();
        // UIPressType has names for these, and keys of keyboards have larger numbers.
        static const unsigned char arrows[] = {3, 2, 1, 0};
        NSInteger code = _key.keyCode;
        _type = code >= 0x4f && code <= 0x52 ? arrows[code - 0x4f] : 2000 + code;
    }
    return self;
}
- (CGFloat)force {
    return self.phase == UIPressPhaseEnded ? 0 : 1;
}
@end
@implementation UIPressesEvent {
    UIPress *press;
}
- (instancetype)initWithPress:(UIPress *)new {
    if ((self = [super initWithTouch:nil modifiers:new.key.modifierFlags buttons:0])) press = new;
    return self;
}
- (UIEventType)type {
    return UIEventTypePresses;
}
- (NSTimeInterval)timestamp {
    return press.timestamp;
}
- (NSSet *)allPresses {
    return [NSSet setWithObject:press];
}
@end

@implementation UIKeyCommand
+ (UIKeyCommand *)keyCommandWithInput:(NSString *)input modifierFlags:(NSInteger)flags action:(SEL)action {
    UIKeyCommand *command = [self new];
    command->_input = [input copy];
    command->_modifierFlags = flags;
    command->_action = action;
    return command;
}
@end
