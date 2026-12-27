// UIResponder: what a responder does not handle goes to the next one.
#include "Host.h"

@implementation UIResponder
- (UIResponder *)nextResponder {
    return nil;
}
- (BOOL)canBecomeFirstResponder {
    return NO;
}
- (BOOL)canResignFirstResponder {
    return YES;
}
- (NSArray *)keyCommands {
    return nil;
}
- (UIView *)inputView {
    return nil;
}
- (UIView *)inputAccessoryView {
    return nil;
}
- (BOOL)isFirstResponder {
    return [UIApplication sharedApplication].firstResponder == self;
}
- (BOOL)becomeFirstResponder {
    UIApplication *application = [UIApplication sharedApplication];
    UIResponder *old = application.firstResponder;
    if (old == self) return YES;
    if (!self.canBecomeFirstResponder || (old && ![old resignFirstResponder])) return NO;
    application.firstResponder = self;
    return YES;
}
- (BOOL)resignFirstResponder {
    if (!self.canResignFirstResponder) return NO;
    if (self.isFirstResponder) [UIApplication sharedApplication].firstResponder = nil;
    return YES;
}
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    return [self respondsToSelector:action];
}
- (id)targetForAction:(SEL)action withSender:(id)sender {
    for (UIResponder *responder = self; responder; responder = responder.nextResponder) {
        if ([responder canPerformAction:action withSender:sender]) return responder;
    }
    return nil;
}
#define PASS_ON(method, type, event_type)                                                                              \
    -(void)method : (type)what withEvent : (event_type)event { [self.nextResponder method:what withEvent:event]; }
PASS_ON(touchesBegan, NSSet *, UIEvent *)
PASS_ON(touchesMoved, NSSet *, UIEvent *)
PASS_ON(touchesEnded, NSSet *, UIEvent *)
PASS_ON(touchesCancelled, NSSet *, UIEvent *)
PASS_ON(pressesBegan, NSSet *, UIPressesEvent *)
PASS_ON(pressesChanged, NSSet *, UIPressesEvent *)
PASS_ON(pressesEnded, NSSet *, UIPressesEvent *)
PASS_ON(pressesCancelled, NSSet *, UIPressesEvent *)
PASS_ON(motionBegan, NSInteger, UIEvent *)
PASS_ON(motionEnded, NSInteger, UIEvent *)
@end
