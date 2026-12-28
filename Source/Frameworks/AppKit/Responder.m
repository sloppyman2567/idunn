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
// What keys do in text on a Mac. Home, End
// and Control with an arrow do what they do on other desktops.
static const struct {
    unichar key;
    NSUInteger flags;
    const char *selector;
} commands[] = {
#define SHIFT NSEventModifierFlagShift
#define OPTION NSEventModifierFlagOption
#define COMMAND NSEventModifierFlagCommand
    {'\r', 0, "insertNewline:"},
    {3, 0, "insertNewline:"},
    {'\t', 0, "insertTab:"},
    {'\t', SHIFT, "insertBacktab:"},
    {0x19, SHIFT, "insertBacktab:"},
    {0x1b, 0, "cancelOperation:"},
    {0x7f, 0, "deleteBackward:"},
    {0x7f, OPTION, "deleteWordBackward:"},
    {0x7f, COMMAND, "deleteToBeginningOfLine:"},
    {NSDeleteFunctionKey, 0, "deleteForward:"},
    {NSDeleteFunctionKey, OPTION, "deleteWordForward:"},
    {NSLeftArrowFunctionKey, 0, "moveLeft:"},
    {NSLeftArrowFunctionKey, OPTION, "moveWordLeft:"},
    {NSLeftArrowFunctionKey, COMMAND, "moveToLeftEndOfLine:"},
    {NSLeftArrowFunctionKey, SHIFT, "moveLeftAndModifySelection:"},
    {NSLeftArrowFunctionKey, SHIFT | OPTION, "moveWordLeftAndModifySelection:"},
    {NSLeftArrowFunctionKey, SHIFT | COMMAND, "moveToLeftEndOfLineAndModifySelection:"},
    {NSRightArrowFunctionKey, 0, "moveRight:"},
    {NSRightArrowFunctionKey, OPTION, "moveWordRight:"},
    {NSRightArrowFunctionKey, COMMAND, "moveToRightEndOfLine:"},
    {NSRightArrowFunctionKey, SHIFT, "moveRightAndModifySelection:"},
    {NSRightArrowFunctionKey, SHIFT | OPTION, "moveWordRightAndModifySelection:"},
    {NSRightArrowFunctionKey, SHIFT | COMMAND, "moveToRightEndOfLineAndModifySelection:"},
    {NSUpArrowFunctionKey, 0, "moveUp:"},
    {NSUpArrowFunctionKey, COMMAND, "moveToBeginningOfDocument:"},
    {NSUpArrowFunctionKey, SHIFT, "moveUpAndModifySelection:"},
    {NSUpArrowFunctionKey, SHIFT | COMMAND, "moveToBeginningOfDocumentAndModifySelection:"},
    {NSDownArrowFunctionKey, 0, "moveDown:"},
    {NSDownArrowFunctionKey, COMMAND, "moveToEndOfDocument:"},
    {NSDownArrowFunctionKey, SHIFT, "moveDownAndModifySelection:"},
    {NSDownArrowFunctionKey, SHIFT | COMMAND, "moveToEndOfDocumentAndModifySelection:"},
    {NSHomeFunctionKey, 0, "moveToLeftEndOfLine:"},
    {NSHomeFunctionKey, SHIFT, "moveToLeftEndOfLineAndModifySelection:"},
    {NSEndFunctionKey, 0, "moveToRightEndOfLine:"},
    {NSEndFunctionKey, SHIFT, "moveToRightEndOfLineAndModifySelection:"},
};
static SEL command_for(unichar key, NSUInteger flags) {
    if (flags & NSEventModifierFlagControl) flags |= OPTION;
    flags &= SHIFT | OPTION | COMMAND;
    SEL other = NULL;
    for (size_t i = 0; i < sizeof commands / sizeof *commands; i++) {
        if (commands[i].key != key) continue;
        if (commands[i].flags == flags) return sel_registerName(commands[i].selector);
        // Shift with Return, for example, is Return.
        if (!commands[i].flags && !(flags & ~SHIFT)) other = sel_registerName(commands[i].selector);
    }
    return other;
}
// The text that keys type, without input methods.
- (void)interpretKeyEvents:(NSArray *)events {
    for (NSEvent *event in events) {
        NSString *text = event.characters;
        if (!text.length) continue;
        unichar first = [text characterAtIndex:0];
        SEL command = command_for(first, event.modifierFlags);
        if (command) {
            [self doCommandBySelector:command];
        } else if (first >= ' ' && first != 0x7f && !(first >= 0xf700 && first < 0xf800) && !(event.modifierFlags & (COMMAND | NSEventModifierFlagControl))) {
            if ([self respondsToSelector:@selector(insertText:replacementRange:)]) {
                [(id<NSTextInputClient>)self insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
            } else {
                [self insertText:text];
            }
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
