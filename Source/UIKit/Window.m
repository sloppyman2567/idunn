// UIWindow. All of them lie over each other in the host's one window.
#include "Host.h"

const CGFloat UIWindowLevelNormal = 0, UIWindowLevelStatusBar = 1000, UIWindowLevelAlert = 2000;
NSString *const UIWindowDidBecomeKeyNotification = @"UIWindowDidBecomeKeyNotification";
NSString *const UIWindowDidResignKeyNotification = @"UIWindowDidResignKeyNotification";
NSString *const UIWindowDidBecomeVisibleNotification = @"UIWindowDidBecomeVisibleNotification";
NSString *const UIWindowDidBecomeHiddenNotification = @"UIWindowDidBecomeHiddenNotification";

@implementation UIWindow
- (instancetype)init {
    return [self initWithFrame:[UIScreen mainScreen].bounds];
}
// It does not show before the program says so.
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _screen = [UIScreen mainScreen];
        super.hidden = YES;
    }
    return self;
}
- (UIWindow *)window {
    return self;
}
- (UIResponder *)nextResponder {
    return [UIApplication sharedApplication];
}
- (BOOL)canBecomeKeyWindow {
    return YES;
}
- (BOOL)isKeyWindow {
    return [UIApplication sharedApplication].keyWindow == self;
}
- (void)setHidden:(BOOL)hidden {
    BOOL was_hidden = self.hidden;
    super.hidden = hidden;
    if (hidden == was_hidden) return;
    UIApplication *application = [UIApplication sharedApplication];
    if (!hidden) [application openScreen];
    [self.layer idunnSetWindow:hidden ? 0 : SCREEN_WINDOW];
    [application windowChanged:self];
    [_rootViewController appear:!hidden];
    [self setNeedsLayout];
    [[NSNotificationCenter defaultCenter]
        postNotificationName:hidden ? UIWindowDidBecomeHiddenNotification : UIWindowDidBecomeVisibleNotification
                      object:self];
}
- (void)makeKeyWindow {
    [[UIApplication sharedApplication] noteKeyWindow:self];
}
- (void)makeKeyAndVisible {
    self.hidden = NO;
    [self makeKeyWindow];
}
- (void)becomeKeyWindow {
}
- (void)resignKeyWindow {
}
- (void)setRootViewController:(UIViewController *)controller {
    if (_rootViewController == controller) return;
    UIViewController *old = _rootViewController;
    if (!self.hidden) [old appear:NO];
    [old.viewIfLoaded removeFromSuperview];
    _rootViewController = controller;
    UIView *view = controller.view;
    view.frame = self.bounds;
    if (view) [self addSubview:view];
    if (!self.hidden) [controller appear:YES];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    // The controller's view always fills the window.
    UIView *view = _rootViewController.viewIfLoaded;
    if (view.superview == self) view.frame = self.bounds;
}

// ---- Events ----

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypePresses) {
        NSSet *presses = ((UIPressesEvent *)event).allPresses;
        UIResponder *target = [UIApplication sharedApplication].firstResponder;
        if (!target) target = _rootViewController.viewIfLoaded;
        if (!target) target = self;
        switch (((UIPress *)presses.anyObject).phase) {
        case UIPressPhaseBegan: [target pressesBegan:presses withEvent:(UIPressesEvent *)event]; break;
        case UIPressPhaseEnded: [target pressesEnded:presses withEvent:(UIPressesEvent *)event]; break;
        default: [target pressesChanged:presses withEvent:(UIPressesEvent *)event]; break;
        }
        return;
    }
    NSSet *touches = [event touchesForWindow:self];
    UITouch *touch = touches.anyObject;
    // A view gets a touch until its end, wherever that goes.
    switch (touch.phase) {
    case UITouchPhaseBegan: [touch.view touchesBegan:touches withEvent:event]; break;
    case UITouchPhaseMoved: [touch.view touchesMoved:touches withEvent:event]; break;
    case UITouchPhaseEnded: [touch.view touchesEnded:touches withEvent:event]; break;
    case UITouchPhaseCancelled: [touch.view touchesCancelled:touches withEvent:event]; break;
    default: break;
    }
}
@end
