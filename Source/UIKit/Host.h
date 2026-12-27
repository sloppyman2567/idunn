// What the files of our UIKit share.
#pragma once

#include "../AppKit/HostWindow.h"
#include "UIKit.h"

// iOS has one screen, and it is one window of the host with this number.
enum { SCREEN_WINDOW = 1 };

@interface UIApplication ()
// The host's window, which opens with the first window of the program.
- (void)openScreen;
- (void)windowChanged:(UIWindow *)window;
- (void)noteKeyWindow:(UIWindow *)window;
@property(weak) UIResponder *firstResponder;
// Show a dialog, and call back with the button.
- (void)ask:(UIAlertController *)alert;
@end
@interface UIScreen ()
// From a place in the host's window to points.
- (CGPoint)pointFromHost:(CGPoint)place;
- (void)hostSize:(CGSize)size;
- (void)hostScale:(CGFloat)scale;
- (CGSize)windowSize;
@end
NSUInteger uikit_orientations(void);
UIInterfaceOrientation uikit_orientation(void);
BOOL uikit_is_pad(void);

@interface UIView ()
@property(weak) UIViewController *controller;
- (void)setWindow:(UIWindow *)window;
- (void)layoutTree;
- (BOOL)needsLayoutInside;
@end
@interface UIViewController ()
@property(readwrite, weak) UIViewController *parentViewController;
@property(readwrite) UIViewController *presentingViewController;
// Tell this controller and those in it that their views show, or do not.
- (void)appear:(BOOL)appears;
@end
@interface UIAlertController ()
- (void)answer:(NSUInteger)button;
- (NSString *)buttonNames;
- (NSUInteger)cancelButton;
@end

@interface UITouch () {
    @package
    CGPoint location, previous; // on the screen
    NSTimeInterval began;
}
@property(readwrite) UITouchPhase phase;
@property(readwrite) UITouchType type;
@property(readwrite) NSUInteger tapCount;
@property(readwrite) NSTimeInterval timestamp;
@property(readwrite, retain) UIView *view;
@property(readwrite, retain) UIWindow *window;
@end
@interface UIEvent ()
- (instancetype)initWithTouch:(UITouch *)touch modifiers:(NSInteger)modifiers buttons:(NSInteger)buttons;
@end
@interface UIPressesEvent ()
- (instancetype)initWithPress:(UIPress *)press;
@end
@interface UIPress ()
@property(readwrite) UIPressPhase phase;
- (instancetype)initWithHost:(const struct host_event *)event window:(UIWindow *)window;
@end
@interface UIPointerInteraction ()
// The pointer is over the view. Returns whether it should be hidden.
- (BOOL)pointerIsAt:(CGPoint)point modifiers:(NSInteger)modifiers;
@end

// Tell the delegate, if it has the method, and then the notification center.
void uikit_post(NSString *name, SEL selector);
// Soon, but not inside of what runs now.
void uikit_later(void (^block)(void));
