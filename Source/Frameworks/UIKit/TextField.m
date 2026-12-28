// UITextField: it collects what the user types. Nothing shows it yet, but games
// use one for their own text.
#include "Host.h"

#define NAME(name) NSString *const name = @ #name
NAME(UITextFieldTextDidChangeNotification);
NAME(UITextFieldTextDidBeginEditingNotification);
NAME(UITextFieldTextDidEndEditingNotification);
// Nobody posts these: with a real keyboard, iOS shows none on the screen.
NAME(UIKeyboardWillShowNotification);
NAME(UIKeyboardDidShowNotification);
NAME(UIKeyboardWillHideNotification);
NAME(UIKeyboardDidHideNotification);
NAME(UIKeyboardFrameEndUserInfoKey);

@implementation UITextField
@synthesize inputView = _inputView, inputAccessoryView = _inputAccessoryView;
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _text = @"";
        _enabled = YES;
    }
    return self;
}
- (void)setText:(NSString *)text {
    _text = text ? [text copy] : @"";
}
- (id)markedTextRange {
    return nil; // there are no input methods
}
- (BOOL)hasText {
    return _text.length != 0;
}
- (void)post:(NSString *)name {
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self];
}

- (BOOL)canBecomeFirstResponder {
    return _enabled && self.window != nil;
}
- (BOOL)isEditing {
    return self.isFirstResponder;
}
- (BOOL)becomeFirstResponder {
    if (self.isFirstResponder) return YES;
    id<UITextFieldDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(textFieldShouldBeginEditing:)] && ![delegate textFieldShouldBeginEditing:self]) return NO;
    if (![super becomeFirstResponder]) return NO;
    if ([delegate respondsToSelector:@selector(textFieldDidBeginEditing:)]) [delegate textFieldDidBeginEditing:self];
    [self post:UITextFieldTextDidBeginEditingNotification];
    return YES;
}
- (BOOL)resignFirstResponder {
    if (!self.isFirstResponder) return YES;
    id<UITextFieldDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(textFieldShouldEndEditing:)] && ![delegate textFieldShouldEndEditing:self]) return NO;
    if (![super resignFirstResponder]) return NO;
    if ([delegate respondsToSelector:@selector(textFieldDidEndEditing:)]) [delegate textFieldDidEndEditing:self];
    [self post:UITextFieldTextDidEndEditingNotification];
    return YES;
}

- (void)change:(NSRange)range to:(NSString *)new {
    id<UITextFieldDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(textField:shouldChangeCharactersInRange:replacementString:)] &&
        ![delegate textField:self shouldChangeCharactersInRange:range replacementString:new]) {
        return;
    }
    // The delegate may have set another text.
    NSString *old = _text;
    if (range.location > old.length) range.location = old.length;
    if (range.length > old.length - range.location) range.length = old.length - range.location;
    self.text = [NSString stringWithFormat:@"%@%@%@", [old substringToIndex:range.location], new,
                                           [old substringFromIndex:range.location + range.length]];
    [self post:UITextFieldTextDidChangeNotification];
}
- (void)insertText:(NSString *)text {
    if ([text isEqualToString:@"\n"]) {
        id<UITextFieldDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(textFieldShouldReturn:)]) [delegate textFieldShouldReturn:self];
        return;
    }
    [self change:NSMakeRange(_text.length, 0) to:text];
}
- (void)deleteBackward {
    NSUInteger length = _text.length, size = 1;
    if (!length) return;
    // Both halves of a character that has two.
    if (length > 1 && ([_text characterAtIndex:length - 1] & 0xfc00) == 0xdc00) size = 2;
    [self change:NSMakeRange(length - size, size) to:@""];
}
@end
