// UIViewController, and the alerts that the host shows as dialogs.
#include "Host.h"

@implementation UIViewController {
    NSMutableArray *children;
    BOOL is_visible;
}
@synthesize view = _view;
- (instancetype)init {
    return [self initWithNibName:nil bundle:nil];
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if ((self = [super init])) {
        children = [NSMutableArray array];
        _nibName = [name copy];
        _nibBundle = bundle;
    }
    return self;
}
- (UIResponder *)nextResponder {
    return _view.superview;
}

// ---- The view ----

- (UIView *)view {
    [self loadViewIfNeeded];
    return _view;
}
- (UIView *)viewIfLoaded {
    return _view;
}
- (BOOL)isViewLoaded {
    return _view != nil;
}
- (void)setView:(UIView *)view {
    if (_view == view) return;
    if (_view.controller == self) _view.controller = nil;
    _view = view;
    view.controller = self;
}
- (void)loadViewIfNeeded {
    if (_view) return;
    [self loadView];
    if (_view) [self viewDidLoad];
}
- (void)loadView {
    self.view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    _view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
}
- (void)appear:(BOOL)appears {
    if (is_visible == appears) return;
    is_visible = appears;
    appears ? [self viewWillAppear:NO] : [self viewWillDisappear:NO];
    for (UIViewController *child in self.childViewControllers) [child appear:appears];
    appears ? [self viewDidAppear:NO] : [self viewDidDisappear:NO];
}
- (void)viewDidLoad {
}
- (void)viewWillAppear:(BOOL)animated {
}
- (void)viewDidAppear:(BOOL)animated {
}
- (void)viewWillDisappear:(BOOL)animated {
}
- (void)viewDidDisappear:(BOOL)animated {
}
- (void)viewWillLayoutSubviews {
}
- (void)viewDidLayoutSubviews {
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
}
- (void)didReceiveMemoryWarning {
}

// ---- Other controllers ----

- (NSArray *)childViewControllers {
    return [children copy];
}
- (void)addChildViewController:(UIViewController *)child {
    if (child.parentViewController == self) return;
    [child removeFromParentViewController];
    [child willMoveToParentViewController:self];
    child.parentViewController = self;
    [children addObject:child];
    if (is_visible) [child appear:YES];
}
- (void)removeFromParentViewController {
    UIViewController *parent = self.parentViewController, *kept = self;
    if (!parent) return;
    [self appear:NO];
    self.parentViewController = nil;
    [parent->children removeObjectIdenticalTo:kept];
    [self didMoveToParentViewController:nil];
}
- (void)willMoveToParentViewController:(UIViewController *)parent {
}
- (void)didMoveToParentViewController:(UIViewController *)parent {
}
// It covers everything, whatever the style is.
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    if (_presentedViewController) {
        NSLog(@"%@ already presents %@", self, _presentedViewController);
        return;
    }
    _presentedViewController = controller;
    controller.presentingViewController = self;
    if ([controller isKindOfClass:[UIAlertController class]]) {
        [[UIApplication sharedApplication] ask:(UIAlertController *)controller];
    } else {
        UIWindow *window = self.view.window;
        controller.view.frame = window.bounds;
        controller.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [window addSubview:controller.view];
        [controller appear:YES];
    }
    if (completion) uikit_later(completion);
}
// The controller that presents another one, or the other one itself.
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(void (^)(void))completion {
    UIViewController *shown = _presentedViewController;
    if (!shown) {
        UIViewController *owner = self.presentingViewController;
        if (owner) return [owner dismissViewControllerAnimated:animated completion:completion];
        if (completion) uikit_later(completion);
        return;
    }
    [shown->_presentedViewController dismissViewControllerAnimated:NO completion:nil];
    [shown appear:NO];
    [shown.viewIfLoaded removeFromSuperview];
    shown.presentingViewController = nil;
    _presentedViewController = nil;
    if (completion) uikit_later(completion);
}

// ---- What the system asks. The program overrides these ----

- (UIInterfaceOrientation)interfaceOrientation {
    return uikit_orientation();
}
- (BOOL)shouldAutorotate {
    return YES;
}
- (NSUInteger)supportedInterfaceOrientations {
    return uikit_is_pad() ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskAllButUpsideDown;
}
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
    return uikit_orientation();
}
- (BOOL)prefersStatusBarHidden {
    return NO;
}
- (NSInteger)preferredStatusBarStyle {
    return 0;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
    return NO;
}
- (BOOL)prefersPointerLocked {
    return NO;
}
- (NSUInteger)preferredScreenEdgesDeferringSystemGestures {
    return 0;
}
// There is no status bar and no home indicator, and the pointer is never locked.
- (void)setNeedsStatusBarAppearanceUpdate {
}
- (void)setNeedsUpdateOfHomeIndicatorAutoHidden {
}
- (void)setNeedsUpdateOfScreenEdgesDeferringSystemGestures {
}
- (void)setNeedsUpdateOfPrefersPointerLocked {
}
- (void)setNeedsUpdateOfSupportedInterfaceOrientations {
}
@end

// ---- Alerts ----

@implementation UIAlertAction {
    @package
    void (^handler)(UIAlertAction *action);
}
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *action))handler {
    UIAlertAction *action = [self new];
    action->_title = [title copy];
    action->_style = style;
    action->_enabled = YES;
    action->handler = [handler copy];
    return action;
}
@end

@implementation UIAlertController {
    NSMutableArray *actions, *fields;
}
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(NSInteger)style {
    UIAlertController *alert = [self new];
    alert.title = title;
    alert.message = message;
    alert->_preferredStyle = style;
    alert->actions = [NSMutableArray array];
    alert->fields = [NSMutableArray array];
    return alert;
}
- (NSArray *)actions {
    return [actions copy];
}
- (void)addAction:(UIAlertAction *)action {
    [actions addObject:action];
}
- (NSArray *)textFields {
    return fields.count ? [fields copy] : nil;
}
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *field))handler {
    UITextField *field = [UITextField new];
    [fields addObject:field];
    if (handler) handler(field);
}
// In lines, for the host. An alert without a button could never be closed.
- (NSString *)buttonNames {
    if (!actions.count) return @"OK";
    NSMutableString *names = [NSMutableString string];
    for (UIAlertAction *action in actions) {
        NSString *name = [action.title ? action.title : @"" stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        [names appendFormat:@"%@%@", names.length ? @"\n" : @"", name];
    }
    return names;
}
- (NSUInteger)cancelButton {
    for (NSUInteger i = 0; i < actions.count; i++) {
        if (((UIAlertAction *)actions[i]).style == UIAlertActionStyleCancel) return i;
    }
    return actions.count ? actions.count - 1 : 0;
}
- (void)answer:(NSUInteger)button {
    UIAlertAction *action = button < actions.count ? actions[button] : nil;
    [self.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    if (action && action->handler) action->handler(action);
}
@end
