// NSResponder: an event goes up the chain until a responder handles it.
#include "Host.h"

@implementation NSResponder
- (BOOL)acceptsFirstResponder {
    return NO;
}
- (BOOL)becomeFirstResponder {
    return YES;
}
- (BOOL)resignFirstResponder {
    return YES;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return NO;
}
// The end of the chain. Only a key makes a sound.
- (void)noResponderFor:(SEL)selector {
    if (selector == @selector(keyDown:)) NSBeep();
}
- (BOOL)tryToPerform:(SEL)action with:(id)object {
    for (NSResponder *responder = self; responder; responder = responder.nextResponder) {
        if (![responder respondsToSelector:action]) continue;
        ((void (*)(id, SEL, id))objc_msgSend)(responder, action, object);
        return YES;
    }
    return NO;
}
- (void)doCommandBySelector:(SEL)selector {
    if (![self tryToPerform:selector with:nil]) NSBeep();
}
// The text that keys type, without input methods.
- (void)interpretKeyEvents:(NSArray *)events {
    for (NSEvent *event in events) {
        NSString *text = event.characters;
        if (!text.length) continue;
        unichar first = [text characterAtIndex:0];
        if (first == '\r' || first == 3) {
            [self doCommandBySelector:@selector(insertNewline:)];
        } else if (first == '\t') {
            [self doCommandBySelector:@selector(insertTab:)];
        } else if (first == 0x7f) {
            [self doCommandBySelector:@selector(deleteBackward:)];
        } else if (first == 0x1b) {
            [self doCommandBySelector:@selector(cancelOperation:)];
        } else if (first >= ' ' && !(first >= 0xf700 && first < 0xf800)) {
            [self insertText:text];
        }
    }
}
- (void)insertText:(id)text {
    NSResponder *next = self.nextResponder;
    next ? [next insertText:text] : NSBeep();
}

#define PASS_ON(method)                                                                                                \
    -(void)method : (NSEvent *)event {                                                                                 \
        NSResponder *next = self.nextResponder;                                                                        \
        next ? [next method:event] : [self noResponderFor:_cmd];                                                       \
    }
PASS_ON(mouseDown)
PASS_ON(mouseUp)
PASS_ON(mouseMoved)
PASS_ON(mouseDragged)
PASS_ON(mouseEntered)
PASS_ON(mouseExited)
PASS_ON(rightMouseDown)
PASS_ON(rightMouseUp)
PASS_ON(rightMouseDragged)
PASS_ON(otherMouseDown)
PASS_ON(otherMouseUp)
PASS_ON(otherMouseDragged)
PASS_ON(scrollWheel)
PASS_ON(keyDown)
PASS_ON(keyUp)
PASS_ON(flagsChanged)
PASS_ON(cursorUpdate)
@end
