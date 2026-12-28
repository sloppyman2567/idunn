// A program whose library is gone, for --stub-missing. With GONE defined this is
// the library. Returns 42, or the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

typedef struct {
    double x, y, width, height;
} Rectangle;

__attribute__((visibility("default"))) @interface GoneView : NSObject {
    @public
    int gone_variable;
}
@property(retain) NSString *title;
+ (GoneView *)sharedView;
- (instancetype)initWithNumber:(int)number;
- (Rectangle)frame;
@end
extern EXPORT NSString *const GoneNotification, *const GoneOtherNotification;
extern EXPORT int gone_function(int number);
extern EXPORT double gone_number(void);
extern EXPORT int gone_weak(void) __attribute__((weak_import));

#ifdef GONE
NSString *const GoneNotification = @"a", *const GoneOtherNotification = @"b";
int gone_function(int number) { return number; }
double gone_number(void) { return 1; }
int gone_weak(void) { return 1; }
@implementation GoneView
+ (GoneView *)sharedView {
    return [self new];
}
- (instancetype)initWithNumber:(int)number {
    return [self init];
}
- (Rectangle)frame {
    return (Rectangle){1, 2, 3, 4};
}
@end
#else

#define CHECK(...)                                                                                                     \
    if (!(__VA_ARGS__)) return __LINE__

@interface View : GoneView {
    int own;
}
@end
@implementation View
- (instancetype)initWithNumber:(int)number {
    if ((self = [super initWithNumber:number])) own = number;
    return self;
}
- (int)number {
    return own;
}
@end

int main(void) {
    @autoreleasepool {
        CHECK(gone_function(7) == 0 && gone_function(8) == 0 && gone_number() == 0);
        // Nobody looks if a function of a library that is always there exists.
        CHECK(gone_weak() == 0);
        // Taking the address first must not make a difference.
        int (*volatile function)(int) = gone_function;
        CHECK(function(9) == 0);
        CHECK([GoneNotification isEqualToString:@"GoneNotification"]);
        CHECK(![GoneNotification isEqual:GoneOtherNotification] && GoneOtherNotification.length == 21);

        CHECK(![GoneView sharedView]);
        GoneView *plain = [[GoneView alloc] initWithNumber:5];
        CHECK(plain && [plain class] == [GoneView class] && [plain isKindOfClass:[NSObject class]]);
        Rectangle frame = [plain frame];
        CHECK(frame.x == 0 && frame.y == 0 && frame.width == 0 && frame.height == 0);
        plain.title = @"nothing keeps it";
        CHECK(!plain.title && ![plain respondsToSelector:@selector(title)]);

        View *view = [[View alloc] initWithNumber:6];
        CHECK(view.number == 6 && [view isKindOfClass:[GoneView class]] && [View superclass] == [GoneView class]);
        CHECK([NSStringFromClass([GoneView class]) isEqualToString:@"GoneView"]);
    }
    return 42;
}
#endif
