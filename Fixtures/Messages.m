// NSMethodSignature, NSInvocation, forwarding and NSProxy. The compiler makes the calls and
// the methods, so an argument in a wrong place shows. Returns 42, or 1 after printing the
// line of the check that failed.
#include "../Source/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__
#define THROWN(statement)                                                                          \
    ({                                                                                             \
        NSString *name = nil;                                                                      \
        @try {                                                                                     \
            statement;                                                                             \
        } @catch (NSException * exception) { name = exception.name; }                              \
        name;                                                                                      \
    })

typedef struct { double x, y, width, height; } Rect;
typedef struct { float r, g, b; } Color;
typedef struct { double value; int kind; } Mixed;
typedef struct { char letters[3]; } Tiny;
typedef struct { long numbers[5]; } Large;
typedef struct { struct { float x, y; } from, to; } Line;

@interface Target : NSObject {
    @public
    int value;
}
@end
@implementation Target
- (NSString *)small:(char)a b:(unsigned char)b c:(short)c d:(BOOL)d e:(int)e f:(long)f g:(char)g h:(short)h i:(char)i j:(int)j k:(unsigned short)k l:(long)l {
    return [NSString stringWithFormat:@"%d %d %d %d %d %ld %d %d %d %d %d %ld", a, b, c, d, e, f, g, h, i, j, k, l];
}
- (NSString *)real:(float)a b:(double)b c:(int)c d:(float)d e:(float)e f:(double)f g:(float)g h:(float)h i:(float)i j:(float)j k:(double)k l:(float)l {
    return [NSString stringWithFormat:@"%g %g %d %g %g %g %g %g %g %g %g %g", a, b, c, d, e, f, g, h, i, j, k, l];
}
- (NSString *)shapes:(Rect)a color:(Color)b line:(Line)c tiny:(Tiny)d other:(Color)e last:(double)f {
    return [NSString stringWithFormat:@"%g %g %g %g|%g %g %g|%g %g %g %g|%c%c%c|%g %g %g|%g", a.x, a.y, a.width, a.height, b.r, b.g, b.b,
                                      c.from.x, c.from.y, c.to.x, c.to.y, d.letters[0], d.letters[1], d.letters[2], e.r, e.g, e.b, f];
}
- (NSString *)mixed:(Mixed)a large:(Large)b wide:(__int128)c mixed:(Mixed)d tiny:(Tiny)e number:(int)f {
    NSString *text = [NSString stringWithFormat:@"%g %d|%ld %ld|%ld %ld|%g %d|%c%c|%d", a.value, a.kind, b.numbers[0], b.numbers[4],
                                                (long)(c >> 64), (long)c, d.value, d.kind, e.letters[0], e.letters[2], f];
    b.numbers[0] = -1; // only the method's own copy
    return text;
}
- (Rect)rect:(double)x { return (Rect){x, x + 1, x + 2, x + 3}; }
- (Color)color { return (Color){1, 2, 3}; }
- (Mixed)mixed { return (Mixed){1.5, 7}; }
- (Tiny)tiny { return (Tiny){"abc"}; }
- (Large)large:(long)first { return (Large){{first, 2, 3, 4, 5}}; }
- (char)letter { return -5; }
- (float)half { return 0.5f; }
- (void)set:(int)number { value = number; }
- (id)same:(id)object { return object; }
- (void)fail { [NSException raise:@"Own" format:@"x"]; }
- (oneway void)later {}
- (int)call:(int (^)(int))block with:(const char *)text { return block((int)strlen(text)); }
@end

// Neither has the methods, so every message becomes an invocation.
@interface Relay : NSObject {
    @public
    id target;
    int count;
}
@end
@implementation Relay
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *own = [super methodSignatureForSelector:selector];
    return own ? own : [target methodSignatureForSelector:selector];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    if (![target respondsToSelector:invocation.selector]) return [super forwardInvocation:invocation];
    count++;
    [invocation invokeWithTarget:target];
}
@end
@interface Stand : NSProxy {
    @public
    id target;
}
@end
@implementation Stand
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [target methodSignatureForSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation { [invocation invokeWithTarget:target]; }
@end
@interface Bare : NSProxy
@end
@implementation Bare
@end

static int check_calls(Target *one, Target *relayed) {
#define SAME(message) CHECK([[one message] isEqual:[relayed message]])
    SAME(small:-1 b:200 c:-300 d:YES e:-5 f:1l << 40 g:-7 h:-8 i:-9 j:-10 k:60000 l:-12);
    SAME(real:1.5f b:2.5 c:3 d:4.5f e:5.5f f:6.5 g:7.5f h:8.5f i:9.5f j:10.5f k:11.5 l:12.5f);
    SAME(shapes:((Rect){1, 2, 3, 4}) color:((Color){5, 6, 7}) line:((Line){{8, 9}, {10, 11}}) tiny:((Tiny){"xyz"}) other:((Color){12, 13, 14}) last:15);
    __int128 wide = (__int128)-3 * ((__int128)1 << 64) + 9;
    SAME(mixed:((Mixed){1.5, 2}) large:((Large){{3, 4, 5, 6, 7}}) wide:wide mixed:((Mixed){8.5, 9}) tiny:((Tiny){"pqr"}) number:10);
    Rect rect = [relayed rect:4];
    Color color = [relayed color];
    Mixed mixed = [relayed mixed];
    Tiny tiny = [relayed tiny];
    Large large = [relayed large:-9];
    CHECK(rect.x == 4 && rect.height == 7 && color.r == 1 && color.b == 3 && mixed.value == 1.5 && mixed.kind == 7);
    CHECK(tiny.letters[0] == 'a' && tiny.letters[2] == 'c' && large.numbers[0] == -9 && large.numbers[4] == 5);
    CHECK([relayed letter] == -5 && [relayed half] == 0.5f && [relayed same:one] == one && ![relayed same:nil]);
    int add = 3;
    CHECK([relayed call:^(int length) { return length + add; } with:"four"] == 7);
    CHECK([THROWN([relayed fail]) isEqual:@"Own"]);
    return 0;
}

static int check_messages(void) {
    NSMethodSignature *signature = [Target instanceMethodSignatureForSelector:@selector(mixed:large:wide:mixed:tiny:number:)];
    CHECK(signature.numberOfArguments == 8 && !strcmp(signature.methodReturnType, "@") && signature.methodReturnLength == 8);
    CHECK(!strcmp([signature getArgumentTypeAtIndex:1], ":") && !strcmp([signature getArgumentTypeAtIndex:7], "i") && !signature.isOneway);
    CHECK([[Target instanceMethodSignatureForSelector:@selector(later)] isOneway]);
    CHECK([Target instanceMethodSignatureForSelector:@selector(rect:)].methodReturnLength == 32);
    CHECK(![NSObject instanceMethodSignatureForSelector:@selector(rect:)] && [NSObject methodSignatureForSelector:@selector(alloc)]);
    CHECK([THROWN([signature getArgumentTypeAtIndex:8]) isEqual:NSInvalidArgumentException]);
    signature = [NSMethodSignature signatureWithObjCTypes:"v@:{A=b1b7b1c[3s]}@\"NSString\"@?<v@?i>r^{B=@\"x\"i}(C=id)"];
    CHECK(signature.numberOfArguments == 7 && !strcmp([signature getArgumentTypeAtIndex:4], "@?<v@?i>") && !strcmp([signature getArgumentTypeAtIndex:6], "(C=id)"));

    Target *target = [Target new];
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:[target methodSignatureForSelector:@selector(set:)]];
    int number = 12;
    invocation.selector = @selector(set:);
    [invocation setArgument:&number atIndex:2];
    [invocation invoke]; // to nil
    [invocation invokeWithTarget:target];
    CHECK(target->value == 12 && invocation.target == target && invocation.selector == @selector(set:));
    CHECK([THROWN([invocation setArgument:&number atIndex:3]) isEqual:NSInvalidArgumentException]);

    // The method changed only its own copy, so a second call gets the same.
    invocation = [NSInvocation invocationWithMethodSignature:[target methodSignatureForSelector:@selector(mixed:large:wide:mixed:tiny:number:)]];
    Large large = {{3, 4, 5, 6, 7}};
    invocation.target = target;
    invocation.selector = @selector(mixed:large:wide:mixed:tiny:number:);
    [invocation setArgument:&large atIndex:3];
    __unsafe_unretained NSString *first, *second;
    [invocation invoke];
    [invocation getReturnValue:&first];
    [invocation invoke];
    [invocation getReturnValue:&second];
    CHECK([first isEqual:second] && [first hasPrefix:@"0 0|3 7|"]);

    // Kept arguments outlive their owners.
    invocation = [NSInvocation invocationWithMethodSignature:[target methodSignatureForSelector:@selector(same:)]];
    __weak id seen;
    CHECK(!invocation.argumentsRetained);
    @autoreleasepool {
        id object = [NSObject new];
        seen = object;
        invocation.target = target;
        invocation.selector = @selector(same:);
        [invocation setArgument:&object atIndex:2];
        [invocation retainArguments];
    }
    CHECK(seen && invocation.argumentsRetained);
    @autoreleasepool {
        id nothing = nil;
        [invocation setArgument:&nothing atIndex:2];
    }
    CHECK(!seen);

    Relay *relay = [Relay new];
    relay->target = target;
    int line = check_calls(target, (Target *)relay);
    if (line) return line;
    CHECK(relay->count > 12);
    CHECK([THROWN([(id)relay count]) isEqual:NSInvalidArgumentException]);

    Stand *stand = [Stand alloc];
    stand->target = target;
    line = check_calls(target, (Target *)stand);
    if (line) return line;
    CHECK(stand.isProxy && !target.isProxy && [stand isKindOfClass:[Target class]] && [stand respondsToSelector:@selector(letter)]);
    CHECK([stand class] == [Stand class] && [stand isEqual:stand] && [[stand description] hasPrefix:@"<Stand: 0x"]);
    CHECK([Stand respondsToSelector:@selector(alloc)] && ![Stand respondsToSelector:@selector(letter)]);
    __weak id gone;
    @autoreleasepool {
        id passing = [Bare alloc];
        gone = passing;
        CHECK(gone && [THROWN([passing letter]) isEqual:NSInvalidArgumentException]);
    }
    CHECK(!gone);
    return 0;
}

int main(void) {
    @autoreleasepool {
        int line = check_messages();
        if (line) printf("line %d\n", line);
        return line ? 1 : 42;
    }
}
