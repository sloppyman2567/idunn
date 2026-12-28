// Idunn's UIKit: an application with windows, views, touches and keys, and layers
// that draw with Metal. It is a clean-room implementation: names, behavior and
// defaults come from Apple's public documentation, and the numbers of constants,
// where that has none, from the openly licensed bindings objc2-ui-kit.
#pragma once

#include "../QuartzCore/QuartzCore.h"

@class UIApplication, UIWindow, UIView, UIViewController, UIScreen, UIEvent, UITouch, UIPress, UIPressesEvent, UIKeyCommand,
    UIGestureRecognizer, UIColor, UITextField, UIAlertAction, UIAlertController, UIPointerInteraction, UIPointerRegion,
    UIPointerRegionRequest, UIPointerStyle, UIImage;

typedef enum : NSInteger {
    UIInterfaceOrientationUnknown,
    UIInterfaceOrientationPortrait,
    UIInterfaceOrientationPortraitUpsideDown,
    UIInterfaceOrientationLandscapeRight,
    UIInterfaceOrientationLandscapeLeft,
} UIInterfaceOrientation;
enum { UIInterfaceOrientationMaskAllButUpsideDown = 0x1a, UIInterfaceOrientationMaskAll = 0x1e };
typedef enum : NSInteger { UIUserInterfaceIdiomUnspecified = -1, UIUserInterfaceIdiomPhone, UIUserInterfaceIdiomPad } UIUserInterfaceIdiom;
typedef enum : NSInteger { UIApplicationStateActive, UIApplicationStateInactive, UIApplicationStateBackground } UIApplicationState;
typedef enum : NSInteger {
    UITouchPhaseBegan,
    UITouchPhaseMoved,
    UITouchPhaseStationary,
    UITouchPhaseEnded,
    UITouchPhaseCancelled,
} UITouchPhase;
typedef enum : NSInteger { UITouchTypeDirect, UITouchTypeIndirect, UITouchTypePencil, UITouchTypeIndirectPointer } UITouchType;
typedef enum : NSInteger { UIPressPhaseBegan, UIPressPhaseChanged, UIPressPhaseStationary, UIPressPhaseEnded, UIPressPhaseCancelled } UIPressPhase;
typedef enum : NSInteger { UIEventTypeTouches, UIEventTypeMotion, UIEventTypeRemoteControl, UIEventTypePresses } UIEventType;
enum {
    UIKeyModifierAlphaShift = 1 << 16,
    UIKeyModifierShift = 1 << 17,
    UIKeyModifierControl = 1 << 18,
    UIKeyModifierAlternate = 1 << 19,
    UIKeyModifierCommand = 1 << 20,
    UIKeyModifierNumericPad = 1 << 21,
};
enum {
    UIViewAutoresizingFlexibleLeftMargin = 1,
    UIViewAutoresizingFlexibleWidth = 1 << 1,
    UIViewAutoresizingFlexibleRightMargin = 1 << 2,
    UIViewAutoresizingFlexibleTopMargin = 1 << 3,
    UIViewAutoresizingFlexibleHeight = 1 << 4,
    UIViewAutoresizingFlexibleBottomMargin = 1 << 5,
};
typedef struct UIEdgeInsets {
    CGFloat top, left, bottom, right;
} UIEdgeInsets;

#define NAMES(...) extern EXPORT NSString *const __VA_ARGS__
NAMES(UIApplicationDidFinishLaunchingNotification, *const UIApplicationDidBecomeActiveNotification,
      *const UIApplicationWillResignActiveNotification, *const UIApplicationDidEnterBackgroundNotification,
      *const UIApplicationWillEnterForegroundNotification, *const UIApplicationWillTerminateNotification,
      *const UIApplicationDidReceiveMemoryWarningNotification, *const UIApplicationDidChangeStatusBarOrientationNotification,
      *const UITrackingRunLoopMode);
NAMES(UIKeyboardWillShowNotification, *const UIKeyboardDidShowNotification, *const UIKeyboardWillHideNotification,
      *const UIKeyboardDidHideNotification, *const UIKeyboardFrameEndUserInfoKey, *const UITextFieldTextDidChangeNotification,
      *const UITextFieldTextDidBeginEditingNotification, *const UITextFieldTextDidEndEditingNotification);
NAMES(UIScreenDidConnectNotification, *const UIScreenDidDisconnectNotification, *const UIDeviceOrientationDidChangeNotification,
      *const UIPasteboardChangedNotification, *const UIWindowDidBecomeKeyNotification, *const UIWindowDidResignKeyNotification,
      *const UIWindowDidBecomeVisibleNotification, *const UIWindowDidBecomeHiddenNotification);
NAMES(UIKeyInputUpArrow, *const UIKeyInputDownArrow, *const UIKeyInputLeftArrow, *const UIKeyInputRightArrow, *const UIKeyInputEscape);
NAMES(NSFontAttributeName);
#undef NAMES
extern EXPORT const CGFloat UIWindowLevelNormal, UIWindowLevelAlert, UIWindowLevelStatusBar;
extern EXPORT const UIEdgeInsets UIEdgeInsetsZero;

EXPORT int UIApplicationMain(int count, char *arguments[], NSString *application, NSString *delegate);
EXPORT CGSize CGSizeFromString(NSString *text);
EXPORT CGPoint CGPointFromString(NSString *text);
EXPORT CGRect CGRectFromString(NSString *text);
EXPORT NSString *NSStringFromCGSize(CGSize size);
EXPORT NSString *NSStringFromCGPoint(CGPoint point);
EXPORT NSString *NSStringFromCGRect(CGRect rect);

@interface NSValue (UIKit)
+ (NSValue *)valueWithCGPoint:(CGPoint)point;
+ (NSValue *)valueWithCGSize:(CGSize)size;
+ (NSValue *)valueWithCGRect:(CGRect)rect;
@property(readonly) CGPoint CGPointValue;
@property(readonly) CGSize CGSizeValue;
@property(readonly) CGRect CGRectValue;
@end

// ---- Events ----

EXPORT @interface UIEvent : NSObject
@property(readonly) UIEventType type;
@property(readonly) NSInteger subtype;
@property(readonly) NSTimeInterval timestamp;
@property(readonly, copy) NSSet *allTouches;
@property(readonly) NSInteger modifierFlags;
@property(readonly) NSInteger buttonMask;
- (NSSet *)touchesForView:(UIView *)view;
- (NSSet *)touchesForWindow:(UIWindow *)window;
- (NSArray *)coalescedTouchesForTouch:(UITouch *)touch;
- (NSArray *)predictedTouchesForTouch:(UITouch *)touch;
@end
EXPORT @interface UITouch : NSObject
@property(readonly) UITouchPhase phase;
@property(readonly) UITouchType type;
@property(readonly) NSUInteger tapCount;
@property(readonly) NSTimeInterval timestamp;
@property(readonly, retain) UIView *view;
@property(readonly, retain) UIWindow *window;
@property(readonly) CGFloat force;
@property(readonly) CGFloat maximumPossibleForce;
@property(readonly) CGFloat majorRadius;
@property(readonly) CGFloat majorRadiusTolerance;
- (CGPoint)locationInView:(UIView *)view;
- (CGPoint)previousLocationInView:(UIView *)view;
- (CGPoint)preciseLocationInView:(UIView *)view;
@end
// A key of a keyboard. Its code is that of the USB standard for them.
EXPORT @interface UIKey : NSObject
@property(readonly, copy) NSString *characters;
@property(readonly, copy) NSString *charactersIgnoringModifiers;
@property(readonly) NSInteger modifierFlags;
@property(readonly) NSInteger keyCode;
@end
EXPORT @interface UIPress : NSObject
@property(readonly) UIPressPhase phase;
@property(readonly) NSInteger type;
@property(readonly) NSTimeInterval timestamp;
@property(readonly) CGFloat force;
@property(readonly, retain) UIKey *key;
@property(readonly, retain) UIWindow *window;
@end
EXPORT @interface UIPressesEvent : UIEvent
@property(readonly, copy) NSSet *allPresses;
@end
EXPORT @interface UIKeyCommand : NSObject
@property(readonly, copy) NSString *input;
@property(readonly) NSInteger modifierFlags;
@property(readonly) SEL action;
@property(copy) NSString *discoverabilityTitle;
@property BOOL wantsPriorityOverSystemBehavior;
+ (UIKeyCommand *)keyCommandWithInput:(NSString *)input modifierFlags:(NSInteger)flags action:(SEL)action;
@end

EXPORT @interface UIResponder : NSObject
@property(readonly) UIResponder *nextResponder;
@property(readonly) BOOL canBecomeFirstResponder;
@property(readonly) BOOL canResignFirstResponder;
@property(readonly) BOOL isFirstResponder;
@property(readonly, copy) NSArray *keyCommands;
@property(readonly, retain) UIView *inputView;
@property(readonly, retain) UIView *inputAccessoryView;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender;
- (id)targetForAction:(SEL)action withSender:(id)sender;
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)pressesBegan:(NSSet *)presses withEvent:(UIPressesEvent *)event;
- (void)pressesChanged:(NSSet *)presses withEvent:(UIPressesEvent *)event;
- (void)pressesEnded:(NSSet *)presses withEvent:(UIPressesEvent *)event;
- (void)pressesCancelled:(NSSet *)presses withEvent:(UIPressesEvent *)event;
- (void)motionBegan:(NSInteger)motion withEvent:(UIEvent *)event;
- (void)motionEnded:(NSInteger)motion withEvent:(UIEvent *)event;
@end

// ---- The application and the device ----

typedef NSUInteger UIBackgroundTaskIdentifier;
extern EXPORT const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid;

@protocol UIApplicationDelegate <NSObject>
@optional
- (BOOL)application:(UIApplication *)application willFinishLaunchingWithOptions:(NSDictionary *)options;
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options;
- (void)applicationDidFinishLaunching:(UIApplication *)application;
- (void)applicationDidBecomeActive:(UIApplication *)application;
- (void)applicationWillResignActive:(UIApplication *)application;
- (void)applicationDidEnterBackground:(UIApplication *)application;
- (void)applicationWillEnterForeground:(UIApplication *)application;
- (void)applicationWillTerminate:(UIApplication *)application;
- (NSUInteger)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window;
@end
EXPORT @interface UIApplication : UIResponder
+ (UIApplication *)sharedApplication;
@property(assign) id<UIApplicationDelegate> delegate;
@property(readonly) UIApplicationState applicationState;
@property(readonly, copy) NSArray *windows;
@property(readonly) UIWindow *keyWindow;
@property(readonly, copy) NSSet *connectedScenes;
@property(getter=isIdleTimerDisabled) BOOL idleTimerDisabled;
@property(getter=isStatusBarHidden) BOOL statusBarHidden;
@property NSInteger statusBarStyle;
@property(readonly) UIInterfaceOrientation statusBarOrientation;
@property(readonly) CGRect statusBarFrame;
@property NSInteger applicationIconBadgeNumber;
@property BOOL applicationSupportsShakeToEdit;
@property(readonly) NSTimeInterval backgroundTimeRemaining;
@property(readonly) BOOL supportsMultipleScenes;
- (void)sendEvent:(UIEvent *)event;
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event;
- (NSUInteger)supportedInterfaceOrientationsForWindow:(UIWindow *)window;
- (BOOL)canOpenURL:(NSURL *)url;
- (BOOL)openURL:(NSURL *)url;
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL succeeded))handler;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^)(void))handler;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(NSString *)name expirationHandler:(void (^)(void))handler;
- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)task;
- (void)beginReceivingRemoteControlEvents;
- (void)endReceivingRemoteControlEvents;
@end

EXPORT @interface UIDevice : NSObject
+ (UIDevice *)currentDevice;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSString *model;
@property(readonly, copy) NSString *localizedModel;
@property(readonly, copy) NSString *systemName;
@property(readonly, copy) NSString *systemVersion;
@property(readonly, strong) NSUUID *identifierForVendor;
@property(readonly) UIUserInterfaceIdiom userInterfaceIdiom;
@property(readonly) NSInteger orientation;
@property(getter=isBatteryMonitoringEnabled) BOOL batteryMonitoringEnabled;
@property(readonly) float batteryLevel;
@property(readonly) NSInteger batteryState;
@property(readonly, getter=isMultitaskingSupported) BOOL multitaskingSupported;
@property(readonly, getter=isGeneratingDeviceOrientationNotifications) BOOL generatesDeviceOrientationNotifications;
- (void)beginGeneratingDeviceOrientationNotifications;
- (void)endGeneratingDeviceOrientationNotifications;
@end
EXPORT @interface UIScreenMode : NSObject
@property(readonly) CGSize size;
@property(readonly) CGFloat pixelAspectRatio;
@end
EXPORT @interface UIScreen : NSObject
+ (UIScreen *)mainScreen;
+ (NSArray *)screens;
@property(readonly) CGRect bounds;
@property(readonly) CGRect nativeBounds;
@property(readonly) CGRect applicationFrame;
@property(readonly) CGFloat scale;
@property(readonly) CGFloat nativeScale;
@property(readonly, copy) NSArray *availableModes;
@property(readonly, retain) UIScreenMode *preferredMode;
@property(retain) UIScreenMode *currentMode;
@property(readonly) NSInteger maximumFramesPerSecond;
@property CGFloat brightness;
@property(readonly) UIScreen *mirroredScreen;
@property(readonly, getter=isCaptured) BOOL captured;
@end
// What the program copies. It does not reach the computer's own clipboard yet.
EXPORT @interface UIPasteboard : NSObject
+ (UIPasteboard *)generalPasteboard;
@property(nonatomic, copy) NSString *string;
@property(readonly) BOOL hasStrings;
@property(readonly) NSInteger changeCount;
@end

// ---- Views ----

EXPORT @interface UIFont : NSObject <NSCopying>
+ (instancetype)systemFontOfSize:(CGFloat)size;
+ (instancetype)boldSystemFontOfSize:(CGFloat)size;
+ (instancetype)systemFontOfSize:(CGFloat)size weight:(CGFloat)weight;
+ (CGFloat)systemFontSize;
- (UIFont *)fontWithSize:(CGFloat)size;
@property(readonly) CGFloat pointSize;
@property(readonly, copy) NSString *fontName, *familyName;
@end

EXPORT @interface UIColor : NSObject <NSCopying>
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (UIColor *)clearColor;
+ (UIColor *)blackColor;
+ (UIColor *)whiteColor;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha;
@end

@protocol UIInteraction <NSObject>
@property(readonly, weak) UIView *view;
- (void)willMoveToView:(UIView *)view;
- (void)didMoveToView:(UIView *)view;
@end

EXPORT @interface UIView : UIResponder
+ (Class)layerClass;
@property(readonly, retain) CALayer *layer;
@property(nonatomic) CGRect frame;
@property(nonatomic) CGRect bounds;
@property(nonatomic) CGPoint center;
@property(nonatomic) CGAffineTransform transform;
@property(nonatomic) CGFloat contentScaleFactor;
@property(nonatomic) CGFloat alpha;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic, getter=isOpaque) BOOL opaque;
@property(nonatomic) BOOL clipsToBounds;
@property BOOL clearsContextBeforeDrawing;
@property(nonatomic, copy) UIColor *backgroundColor;
@property(nonatomic, retain) UIColor *tintColor;
@property NSInteger contentMode;
@property NSInteger tag;
@property NSUInteger autoresizingMask;
@property BOOL autoresizesSubviews;
@property BOOL translatesAutoresizingMaskIntoConstraints;
@property(readonly) NSLayoutXAxisAnchor *leftAnchor, *rightAnchor, *leadingAnchor, *trailingAnchor, *centerXAnchor;
@property(readonly) NSLayoutYAxisAnchor *topAnchor, *bottomAnchor, *centerYAnchor;
@property(readonly) NSLayoutDimension *widthAnchor, *heightAnchor;
@property(readonly, copy) NSArray *constraints;
- (void)addConstraint:(NSLayoutConstraint *)constraint;
- (void)removeConstraint:(NSLayoutConstraint *)constraint;
- (void)addConstraints:(NSArray *)constraints;
- (void)removeConstraints:(NSArray *)constraints;
@property(getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property(getter=isMultipleTouchEnabled) BOOL multipleTouchEnabled;
@property(getter=isExclusiveTouch) BOOL exclusiveTouch;
@property(readonly) UIView *superview;
@property(readonly, copy) NSArray *subviews;
@property(readonly) UIWindow *window;
@property(readonly) UIEdgeInsets safeAreaInsets;
@property(copy) NSArray *gestureRecognizers;
@property(copy) NSArray *interactions;
- (instancetype)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)view;
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index;
- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)other;
- (void)insertSubview:(UIView *)view belowSubview:(UIView *)other;
- (void)bringSubviewToFront:(UIView *)view;
- (void)sendSubviewToBack:(UIView *)view;
- (void)removeFromSuperview;
- (BOOL)isDescendantOfView:(UIView *)view;
- (UIView *)viewWithTag:(NSInteger)tag;
- (void)didAddSubview:(UIView *)view;
- (void)willRemoveSubview:(UIView *)view;
- (void)willMoveToSuperview:(UIView *)view;
- (void)didMoveToSuperview;
- (void)willMoveToWindow:(UIWindow *)window;
- (void)didMoveToWindow;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)layoutSubviews;
- (CGSize)sizeThatFits:(CGSize)size;
- (void)sizeToFit;
- (void)setNeedsDisplay;
- (void)setNeedsDisplayInRect:(CGRect)rect;
- (void)drawRect:(CGRect)rect;
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event;
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event;
- (CGPoint)convertPoint:(CGPoint)point toView:(UIView *)view;
- (CGPoint)convertPoint:(CGPoint)point fromView:(UIView *)view;
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view;
- (CGRect)convertRect:(CGRect)rect fromView:(UIView *)view;
- (void)addGestureRecognizer:(UIGestureRecognizer *)recognizer;
- (void)removeGestureRecognizer:(UIGestureRecognizer *)recognizer;
- (void)addInteraction:(id<UIInteraction>)interaction;
- (void)removeInteraction:(id<UIInteraction>)interaction;
+ (void)animateWithDuration:(NSTimeInterval)seconds animations:(void (^)(void))animations;
+ (void)animateWithDuration:(NSTimeInterval)seconds
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion;
+ (void)animateWithDuration:(NSTimeInterval)seconds
                      delay:(NSTimeInterval)delay
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion;
+ (void)performWithoutAnimation:(void (^)(void))actions;
+ (void)setAnimationsEnabled:(BOOL)enabled;
+ (BOOL)areAnimationsEnabled;
@end

EXPORT @interface UIWindow : UIView
@property(nonatomic, retain) UIViewController *rootViewController;
@property(retain) UIScreen *screen;
@property CGFloat windowLevel;
@property(readonly, getter=isKeyWindow) BOOL keyWindow;
@property(readonly) BOOL canBecomeKeyWindow;
- (void)makeKeyWindow;
- (void)makeKeyAndVisible;
- (void)becomeKeyWindow;
- (void)resignKeyWindow;
- (void)sendEvent:(UIEvent *)event;
@end

@protocol UIViewControllerTransitionCoordinator <NSObject>
- (BOOL)animateAlongsideTransition:(void (^)(id context))animation completion:(void (^)(id context))completion;
@end
EXPORT @interface UIViewController : UIResponder
@property(nonatomic, retain) UIView *view;
@property(readonly, retain) UIView *viewIfLoaded;
@property(readonly, getter=isViewLoaded) BOOL viewLoaded;
@property(copy) NSString *title;
@property(readonly, copy) NSString *nibName;
@property(readonly, retain) NSBundle *nibBundle;
@property(readonly, weak) UIViewController *parentViewController;
@property(readonly, copy) NSArray *childViewControllers;
@property(readonly) UIViewController *presentedViewController;
@property(readonly) UIViewController *presentingViewController;
@property NSInteger modalPresentationStyle;
@property NSInteger modalTransitionStyle;
@property CGSize preferredContentSize;
@property(readonly) UIInterfaceOrientation interfaceOrientation;
@property(readonly) BOOL shouldAutorotate;
@property(readonly) NSUInteger supportedInterfaceOrientations;
@property(readonly) UIInterfaceOrientation preferredInterfaceOrientationForPresentation;
@property(readonly) BOOL prefersStatusBarHidden;
@property(readonly) NSInteger preferredStatusBarStyle;
@property(readonly) BOOL prefersHomeIndicatorAutoHidden;
@property(readonly) BOOL prefersPointerLocked;
@property(readonly) NSUInteger preferredScreenEdgesDeferringSystemGestures;
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle;
- (void)loadView;
- (void)loadViewIfNeeded;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
- (void)viewDidAppear:(BOOL)animated;
- (void)viewWillDisappear:(BOOL)animated;
- (void)viewDidDisappear:(BOOL)animated;
- (void)viewWillLayoutSubviews;
- (void)viewDidLayoutSubviews;
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)didReceiveMemoryWarning;
- (void)addChildViewController:(UIViewController *)child;
- (void)removeFromParentViewController;
- (void)willMoveToParentViewController:(UIViewController *)parent;
- (void)didMoveToParentViewController:(UIViewController *)parent;
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion;
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(void (^)(void))completion;
- (void)setNeedsStatusBarAppearanceUpdate;
- (void)setNeedsUpdateOfHomeIndicatorAutoHidden;
- (void)setNeedsUpdateOfScreenEdgesDeferringSystemGestures;
- (void)setNeedsUpdateOfPrefersPointerLocked;
- (void)setNeedsUpdateOfSupportedInterfaceOrientations;
@end

// ---- Text ----

@protocol UIKeyInput <NSObject>
@property(readonly) BOOL hasText;
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
@end
@protocol UITextFieldDelegate <NSObject>
@optional
- (BOOL)textFieldShouldBeginEditing:(UITextField *)field;
- (void)textFieldDidBeginEditing:(UITextField *)field;
- (BOOL)textFieldShouldEndEditing:(UITextField *)field;
- (void)textFieldDidEndEditing:(UITextField *)field;
- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text;
- (BOOL)textFieldShouldReturn:(UITextField *)field;
@end
// It takes what the user types, but does not show it. The cursor is always at the
// end.
EXPORT @interface UITextField : UIView <UIKeyInput>
@property(nonatomic, copy) NSString *text;
@property(copy) NSString *placeholder;
@property(weak) id<UITextFieldDelegate> delegate;
@property(readonly, getter=isEditing) BOOL editing;
@property(readonly) id markedTextRange;
@property(getter=isEnabled) BOOL enabled;
@property(retain) UIColor *textColor;
@property NSInteger textAlignment;
@property NSInteger borderStyle, clearButtonMode;
@property(retain) UIFont *font;
@property NSInteger autocapitalizationType;
@property NSInteger autocorrectionType;
@property NSInteger spellCheckingType;
@property NSInteger keyboardType;
@property NSInteger keyboardAppearance;
@property NSInteger returnKeyType;
@property BOOL enablesReturnKeyAutomatically;
@property(getter=isSecureTextEntry) BOOL secureTextEntry;
@property(retain) UIView *inputView;
@property(retain) UIView *inputAccessoryView;
@end

// ---- Alerts ----

typedef enum : NSInteger { UIAlertActionStyleDefault, UIAlertActionStyleCancel, UIAlertActionStyleDestructive } UIAlertActionStyle;
EXPORT @interface UIAlertAction : NSObject
@property(readonly, copy) NSString *title;
@property(readonly) UIAlertActionStyle style;
@property(getter=isEnabled) BOOL enabled;
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *action))handler;
@end
// The computer's desktop shows it as a dialog. Text fields in it do not show.
EXPORT @interface UIAlertController : UIViewController
@property(copy) NSString *message;
@property(readonly) NSInteger preferredStyle;
@property(readonly, copy) NSArray *actions;
@property(retain) UIAlertAction *preferredAction;
@property(readonly, copy) NSArray *textFields;
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(NSInteger)style;
- (void)addAction:(UIAlertAction *)action;
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *field))handler;
@end

// ---- Pointers ----

@protocol UIPointerInteractionDelegate <NSObject>
@optional
- (UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction
                       regionForRequest:(UIPointerRegionRequest *)request
                          defaultRegion:(UIPointerRegion *)region;
- (UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region;
@end
EXPORT @interface UIPointerRegionRequest : NSObject
@property(readonly) CGPoint location;
@property(readonly) NSInteger modifiers;
@end
EXPORT @interface UIPointerRegion : NSObject <NSCopying>
@property(readonly) CGRect rect;
@property(readonly) id identifier;
+ (instancetype)regionWithRect:(CGRect)rect identifier:(id)identifier;
@end
EXPORT @interface UIPointerStyle : NSObject <NSCopying>
+ (instancetype)hiddenPointerStyle;
@end
EXPORT @interface UIPointerInteraction : NSObject <UIInteraction>
@property(readonly, weak) id<UIPointerInteractionDelegate> delegate;
@property(getter=isEnabled) BOOL enabled;
- (instancetype)initWithDelegate:(id<UIPointerInteractionDelegate>)delegate;
- (void)invalidate;
@end

// ---- What is only there to be asked ----

// No recognizer recognizes anything yet.
EXPORT @interface UIGestureRecognizer : NSObject
@property(weak) id delegate;
@property(readonly) NSInteger state;
@property(readonly, weak) UIView *view;
@property(getter=isEnabled) BOOL enabled;
@property BOOL cancelsTouchesInView;
@property BOOL delaysTouchesBegan;
@property BOOL delaysTouchesEnded;
- (instancetype)initWithTarget:(id)target action:(SEL)action;
- (void)addTarget:(id)target action:(SEL)action;
- (CGPoint)locationInView:(UIView *)view;
@end
// Pictures cannot be read yet, so there are none.
EXPORT @interface UIImage : NSObject
+ (UIImage *)imageNamed:(NSString *)name;
+ (UIImage *)imageWithContentsOfFile:(NSString *)path;
+ (UIImage *)imageWithData:(NSData *)data;
@property(readonly) CGSize size;
@property(readonly) CGFloat scale;
@end
EXPORT @interface UIImageView : UIView
@property(retain) UIImage *image;
- (instancetype)initWithImage:(UIImage *)image;
@end
// Storyboards and nib files cannot be read, so asking for one throws, as for one
// that is missing.
EXPORT @interface UIStoryboard : NSObject
+ (UIStoryboard *)storyboardWithName:(NSString *)name bundle:(NSBundle *)bundle;
- (UIViewController *)instantiateInitialViewController;
- (UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier;
@end
