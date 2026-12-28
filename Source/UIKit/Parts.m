// The small classes and functions.
#include "Host.h"

double strtod(const char *text, char **end);

// ---- Rectangles as text and as objects ----

// The numbers in a text such as "{{1, 2}, {3, 4}}".
static void read_numbers(NSString *text, CGFloat *numbers, int count) {
    const char *at = text.UTF8String;
    for (int i = 0; i < count; i++) numbers[i] = 0;
    for (int i = 0; at && i < count; i++) {
        while (*at == '{' || *at == ' ' || *at == ',') at++;
        char *end;
        numbers[i] = strtod(at, &end);
        if (end == at) return;
        while (*end == '}') end++;
        at = end;
    }
}
CGSize CGSizeFromString(NSString *text) {
    CGFloat numbers[2];
    read_numbers(text, numbers, 2);
    return CGSizeMake(numbers[0], numbers[1]);
}
CGPoint CGPointFromString(NSString *text) {
    CGFloat numbers[2];
    read_numbers(text, numbers, 2);
    return CGPointMake(numbers[0], numbers[1]);
}
CGRect CGRectFromString(NSString *text) {
    CGFloat numbers[4];
    read_numbers(text, numbers, 4);
    return CGRectMake(numbers[0], numbers[1], numbers[2], numbers[3]);
}
NSString *NSStringFromCGSize(CGSize size) { return [NSString stringWithFormat:@"{%.17g, %.17g}", size.width, size.height]; }
NSString *NSStringFromCGPoint(CGPoint point) { return [NSString stringWithFormat:@"{%.17g, %.17g}", point.x, point.y]; }
NSString *NSStringFromCGRect(CGRect rect) {
    return [NSString stringWithFormat:@"{%@, %@}", NSStringFromCGPoint(rect.origin), NSStringFromCGSize(rect.size)];
}

@implementation NSValue (UIKit)
#define VALUE(type)                                                                                                    \
    +(NSValue *)valueWith##type : (type)value { return [self valueWithBytes:&value objCType:@encode(type)]; }          \
    -(type)type##Value {                                                                                               \
        type value = {0};                                                                                              \
        if (!strcmp(self.objCType, @encode(type))) [self getValue:&value];                                             \
        return value;                                                                                                  \
    }
VALUE(CGPoint)
VALUE(CGSize)
VALUE(CGRect)
@end

// Font attributes can be stored and copied before there is a renderer.
NSString *const NSFontAttributeName = @"NSFont";
@implementation UIFont {
    CGFloat weight;
}
+ (CGFloat)systemFontSize { return 14; }
+ (instancetype)systemFontOfSize:(CGFloat)size {
    return [self systemFontOfSize:size weight:0];
}
+ (instancetype)boldSystemFontOfSize:(CGFloat)size {
    return [self systemFontOfSize:size weight:0.4];
}
+ (instancetype)systemFontOfSize:(CGFloat)size weight:(CGFloat)value {
    UIFont *font = [self new];
    font->_pointSize = size > 0 ? size : self.systemFontSize;
    font->weight = value;
    return font;
}
- (UIFont *)fontWithSize:(CGFloat)size {
    return [UIFont systemFontOfSize:size weight:weight];
}
// There is no font behind it. The names are ours.
- (NSString *)familyName { return @"System"; }
- (NSString *)fontName { return weight >= 0.4 ? @"System-Bold" : @"System"; }
- (id)copyWithZone:(void *)zone { return self; }
@end

@implementation UIColor {
    CGFloat parts[4];
}
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    if ((self = [super init])) {
        parts[0] = red;
        parts[1] = green;
        parts[2] = blue;
        parts[3] = alpha;
    }
    return self;
}
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    return [[self alloc] initWithRed:red green:green blue:blue alpha:alpha];
}
+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    return [self colorWithRed:white green:white blue:white alpha:alpha];
}
+ (UIColor *)clearColor {
    return [self colorWithWhite:0 alpha:0];
}
+ (UIColor *)blackColor {
    return [self colorWithWhite:0 alpha:1];
}
+ (UIColor *)whiteColor {
    return [self colorWithWhite:1 alpha:1];
}
- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha {
    CGFloat *to[] = {red, green, blue, alpha};
    for (int i = 0; i < 4; i++) {
        if (to[i]) *to[i] = parts[i];
    }
    return YES;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

NSString *const UIPasteboardChangedNotification = @"UIPasteboardChangedNotification";
@implementation UIPasteboard
+ (UIPasteboard *)generalPasteboard {
    static UIPasteboard *board;
    if (!board) board = [self new];
    return board;
}
- (void)setString:(NSString *)string {
    _string = [string copy];
    _changeCount++;
    [[NSNotificationCenter defaultCenter] postNotificationName:UIPasteboardChangedNotification object:self];
}
- (BOOL)hasStrings {
    return _string != nil;
}
@end

// ---- Pointers ----

@implementation UIPointerRegionRequest
- (instancetype)initWithLocation:(CGPoint)location modifiers:(NSInteger)modifiers {
    if ((self = [super init])) {
        _location = location;
        _modifiers = modifiers;
    }
    return self;
}
@end
@implementation UIPointerRegion
+ (instancetype)regionWithRect:(CGRect)rect identifier:(id)identifier {
    UIPointerRegion *region = [self new];
    region->_rect = rect;
    region->_identifier = identifier;
    return region;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end
@implementation UIPointerStyle
// The only style there is. Every other one is the usual pointer.
+ (instancetype)hiddenPointerStyle {
    static UIPointerStyle *hidden;
    if (!hidden) hidden = [self new];
    return hidden;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end
@implementation UIPointerInteraction
@synthesize view = _view;
- (instancetype)initWithDelegate:(id<UIPointerInteractionDelegate>)delegate {
    if ((self = [super init])) {
        _delegate = delegate;
        _enabled = YES;
    }
    return self;
}
- (void)willMoveToView:(UIView *)view {
}
- (void)didMoveToView:(UIView *)view {
    _view = view;
}
- (void)invalidate {
}
- (BOOL)pointerIsAt:(CGPoint)point modifiers:(NSInteger)modifiers {
    id<UIPointerInteractionDelegate> delegate = self.delegate;
    if (!_enabled) return NO;
    UIPointerRegion *region = [UIPointerRegion regionWithRect:self.view.bounds identifier:nil];
    if ([delegate respondsToSelector:@selector(pointerInteraction:regionForRequest:defaultRegion:)]) {
        UIPointerRegionRequest *request = [[UIPointerRegionRequest alloc] initWithLocation:point modifiers:modifiers];
        region = [delegate pointerInteraction:self regionForRequest:request defaultRegion:region];
    }
    if (!region || ![delegate respondsToSelector:@selector(pointerInteraction:styleForRegion:)]) return NO;
    return [delegate pointerInteraction:self styleForRegion:region] == [UIPointerStyle hiddenPointerStyle];
}
@end

// ---- What is only there to be asked ----

@implementation UIGestureRecognizer
- (instancetype)initWithTarget:(id)target action:(SEL)action {
    if ((self = [super init])) _enabled = _cancelsTouchesInView = _delaysTouchesEnded = YES;
    return self;
}
- (void)addTarget:(id)target action:(SEL)action {
}
- (CGPoint)locationInView:(UIView *)view {
    return CGPointMake(0, 0);
}
@end
@implementation UIImage
+ (UIImage *)imageNamed:(NSString *)name {
    return nil;
}
+ (UIImage *)imageWithContentsOfFile:(NSString *)path {
    return nil;
}
+ (UIImage *)imageWithData:(NSData *)data {
    return nil;
}
- (CGFloat)scale {
    return 1;
}
@end
@implementation UIImageView
- (instancetype)initWithImage:(UIImage *)image {
    if ((self = [super initWithFrame:CGRectMake(0, 0, image.size.width, image.size.height)])) _image = image;
    return self;
}
@end
@implementation UIStoryboard
+ (UIStoryboard *)storyboardWithName:(NSString *)name bundle:(NSBundle *)bundle {
    [NSException raise:NSInvalidArgumentException format:@"Idunn cannot read storyboards, so there is none named %@", name];
    return nil;
}
- (UIViewController *)instantiateInitialViewController {
    return nil;
}
- (UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier {
    return nil;
}
@end
@implementation NSBundle (UIKit)
- (NSArray *)loadNibNamed:(NSString *)name owner:(id)owner options:(NSDictionary *)options {
    [NSException raise:NSInternalInconsistencyException format:@"Idunn cannot read nib files, so there is none named %@", name];
    return nil;
}
@end
