// NSMethodSignature, NSInvocation, forwarding and NSProxy. The compiler makes the calls and
// the methods, so an argument in a wrong place shows. Then reading, setting and observing
// values by key, with the values of Apple's guides about these. Returns 42, or 1 after
// printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
Class object_getClass(id object);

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

// ---- Values by key ----

@interface Payment : NSObject
@property(copy) NSString *payee;
@property(retain) NSNumber *amount;
@property double rate;
@property Rect frame;
@property BOOL isOpen;
@end
@implementation Payment
+ (NSArray *)all { // table 4-1 of the guide
    static const struct { const char *payee; int amount; } table[] = {
        {"Green Power", 120}, {"Green Power", 150}, {"Green Power", 170}, {"Car Loan", 250}, {"Car Loan", 250}, {"Car Loan", 250}, {"General Cable", 120},
        {"General Cable", 155}, {"General Cable", 120}, {"Mortgage", 1250}, {"Mortgage", 1250}, {"Mortgage", 1250}, {"Animal Hospital", 600}};
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < 13; i++) {
        Payment *payment = [Payment new];
        payment.payee = [NSString stringWithUTF8String:table[i].payee];
        payment.amount = @(table[i].amount);
        [all addObject:payment];
    }
    return all;
}
@end

@interface Account : NSObject {
    @public
    int _hidden;
    Rect area;
    NSMutableArray *list;
    int inserted;
}
@property(retain) Payment *payment;
@property(copy) NSString *first, *last;
@property(retain) NSArray *plain;
@property(readonly) NSString *full;
@property int manual;
@end
@implementation Account
+ (NSSet *)keyPathsForValuesAffectingFull { return [NSSet setWithArray:@[ @"first", @"last" ]]; }
+ (BOOL)automaticallyNotifiesObserversOfManual { return NO; }
- (NSString *)full { return [NSString stringWithFormat:@"%@ %@", self.first, self.last]; }
- (NSUInteger)countOfItems { return list.count; }
- (id)objectInItemsAtIndex:(NSUInteger)index { return list[index]; }
- (void)insertObject:(id)object inItemsAtIndex:(NSUInteger)index {
    inserted++;
    [list insertObject:object atIndex:index];
}
- (void)removeObjectFromItemsAtIndex:(NSUInteger)index { [list removeObjectAtIndex:index]; }
- (BOOL)validateFirst:(id *)value error:(NSError **)error { return [*value length] < 4; }
@end

static int check_keys(void) {
    NSArray *payments = [Payment all];
    CHECK([[payments valueForKeyPath:@"@sum.amount"] isEqual:@5935] && [[payments valueForKeyPath:@"@count"] isEqual:@13]);
    CHECK((int)([[payments valueForKeyPath:@"@avg.amount"] doubleValue] * 100) == 45653 && [[payments valueForKeyPath:@"@max.amount"] isEqual:@1250]);
    CHECK([[payments valueForKeyPath:@"@min.payee"] isEqual:@"Animal Hospital"] && [[payments valueForKeyPath:@"@unionOfObjects.payee"] count] == 13);
    CHECK([[payments valueForKeyPath:@"@distinctUnionOfObjects.payee"] count] == 5);
    NSArray *nested = @[ payments, @[ [Payment new] ] ];
    [[nested[1] firstObject] setPayee:@"Second Mortgage"];
    CHECK([[nested valueForKeyPath:@"@distinctUnionOfArrays.payee"] count] == 6 && [[nested valueForKeyPath:@"@unionOfArrays.payee"] count] == 14);
    CHECK([THROWN([nested valueForKeyPath:@"@unionOfArrays.amount"]) isEqual:NSInvalidArgumentException]);

    Payment *payment = payments[0];
    [payment setValue:@"2.5" forKey:@"rate"]; // a string has doubleValue too
    Rect frame = {1, 2, 3, 4}, area;
    [payment setValue:[NSValue valueWithBytes:&frame objCType:@encode(Rect)] forKey:@"frame"];
    CHECK(payment.rate == 2.5 && payment.frame.height == 4 && [[payment valueForKey:@"rate"] isEqual:@2.5]);
    [[payment valueForKey:@"frame"] getValue:&area];
    CHECK(area.y == 2 && [THROWN([payment setValue:@1 forKey:@"frame"]) isEqual:NSInvalidArgumentException]);
    CHECK([THROWN([payment setValue:nil forKey:@"rate"]) isEqual:NSInvalidArgumentException] && [THROWN([payment setValue:@1 forKey:@"none"]) isEqual:NSUndefinedKeyException]);

    Account *account = [Account new];
    account.payment = payment;
    account->list = [NSMutableArray arrayWithObject:@"a"];
    [account setValue:@7 forKey:@"hidden"];
    [account setValue:[NSValue valueWithBytes:&frame objCType:@encode(Rect)] forKey:@"area"];
    [account setValue:@"New" forKeyPath:@"payment.payee"];
    CHECK(account->_hidden == 7 && [[account valueForKey:@"hidden"] isEqual:@7] && account->area.width == 3 && [payment.payee isEqual:@"New"]);
    CHECK(!strcmp([[account valueForKey:@"area"] objCType], @encode(Rect)));
    [account setValuesForKeysWithDictionary:@{@"first" : @"A", @"last" : [NSNull null]}];
    CHECK([account.first isEqual:@"A"] && !account.last && [[account dictionaryWithValuesForKeys:@[ @"first", @"last" ]] isEqual:(@{@"first" : @"A", @"last" : [NSNull null]})]);
    NSArray *items = [account valueForKey:@"items"];
    NSMutableArray *changing = [account mutableArrayValueForKey:@"items"], *whole = [account mutableArrayValueForKey:@"plain"];
    [changing addObject:@"b"];
    [whole addObject:@1];
    [whole addObject:@2];
    [whole removeObjectAtIndex:0];
    CHECK([items isEqual:@[ @"a", @"b" ]] && account->inserted == 1 && [account.plain isEqual:@[ @2 ]]);
    id text = @"long";
    CHECK(![account validateValue:&text forKey:@"first" error:NULL] && [account validateValue:&text forKey:@"last" error:NULL]);
    return 0;
}

// ---- Observing ----

@interface Watcher : NSObject {
    @public
    NSMutableArray *seen;
    void *context;
}
@end
@implementation Watcher
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)given {
    if (!seen) seen = [NSMutableArray array];
    context = given;
    NSMutableDictionary *all = [change mutableCopy];
    all[@"path"] = path;
    [seen addObject:all];
}
- (NSArray *)take {
    NSArray *taken = seen;
    seen = nil;
    return taken;
}
@end

static int check_observing(void) {
    enum { NEW = 1, OLD = 2, INITIAL = 4, PRIOR = 8 };
    Account *account = [Account new];
    Class class = object_getClass(account);
    Watcher *watcher = [Watcher new];
    int here;
    account.first = @"a";
    [account addObserver:watcher forKeyPath:@"first" options:NEW | OLD context:&here];
    account.first = @"b";
    CHECK(watcher->context == &here && [[watcher take] isEqual:@[ @{@"kind" : @1, @"old" : @"a", @"new" : @"b", @"path" : @"first"} ]]);
    CHECK([account class] == class && object_getClass(account) != class && [account isKindOfClass:class] && [account.first isEqual:@"b"]);
    [account setValue:nil forKey:@"first"];
    CHECK([[watcher take] isEqual:@[ @{@"kind" : @1, @"old" : @"b", @"new" : [NSNull null], @"path" : @"first"} ]]);
    Account *other = [Account new];
    other.first = @"x";
    CHECK(![watcher take]);
    [account removeObserver:watcher forKeyPath:@"first" context:&here];
    account.first = @"c";
    CHECK(![watcher take] && [THROWN([account removeObserver:watcher forKeyPath:@"first"]) isEqual:NSRangeException]);

    // A key that depends on two others, before and after.
    [account addObserver:watcher forKeyPath:@"full" options:NEW | OLD | PRIOR | INITIAL context:NULL];
    CHECK([[watcher take] isEqual:@[ @{@"kind" : @1, @"new" : @"c (null)", @"path" : @"full"} ]]);
    account.last = @"d";
    NSArray *both = @[ @{@"kind" : @1, @"notificationIsPrior" : @YES, @"old" : @"c (null)", @"path" : @"full"},
                       @{@"kind" : @1, @"old" : @"c (null)", @"new" : @"c d", @"path" : @"full"} ];
    CHECK([[watcher take] isEqual:both]);
    [account removeObserver:watcher forKeyPath:@"full"];

    // Through another object, also after that is a new one.
    Payment *before = [Payment new], *after = [Payment new];
    account.payment = before;
    [account addObserver:watcher forKeyPath:@"payment.rate" options:NEW context:NULL];
    before.rate = 1;
    after.rate = 2;
    account.payment = after;
    before.rate = 3;
    after.rate = 4;
    account.payment = nil;
    CHECK([[[watcher take] valueForKey:@"new"] isEqual:@[ @1, @2, @4, [NSNull null] ]]);
    [account removeObserver:watcher forKeyPath:@"payment.rate"];

    // Structures and numbers go through the setters unchanged.
    [before addObserver:watcher forKeyPath:@"frame" options:0 context:NULL];
    [before addObserver:watcher forKeyPath:@"isOpen" options:NEW context:NULL];
    before.frame = (Rect){5, 6, 7, 8};
    before.isOpen = YES;
    CHECK(before.frame.x == 5 && before.frame.height == 8 && before.isOpen && [[watcher take] count] == 2);
    [before removeObserver:watcher forKeyPath:@"frame"];
    [before removeObserver:watcher forKeyPath:@"isOpen"];

    // Parts of a collection.
    account->list = [NSMutableArray array];
    [account addObserver:watcher forKeyPath:@"items" options:NEW | OLD context:NULL];
    NSMutableArray *items = [account mutableArrayValueForKey:@"items"];
    [items addObject:@"p"];
    [items removeObjectAtIndex:0];
    NSIndexSet *zero = [NSIndexSet indexSetWithIndex:0];
    NSArray *parts = @[ @{@"kind" : @2, @"new" : @[ @"p" ], @"indexes" : zero, @"path" : @"items"}, @{@"kind" : @3, @"old" : @[ @"p" ], @"indexes" : zero, @"path" : @"items"} ];
    CHECK([[watcher take] isEqual:parts]);
    [account removeObserver:watcher forKeyPath:@"items"];

    // Changes that the program tells itself, and a variable without a setter.
    [account addObserver:watcher forKeyPath:@"manual" options:NEW context:NULL];
    account.manual = 1;
    CHECK(![watcher take]);
    [account willChangeValueForKey:@"manual"];
    account.manual = 2;
    [account didChangeValueForKey:@"manual"];
    CHECK([[[watcher take] valueForKey:@"new"] isEqual:@[ @2 ]]);
    [account addObserver:watcher forKeyPath:@"hidden" options:NEW context:NULL];
    [account setValue:@9 forKey:@"hidden"];
    CHECK([[[watcher take] valueForKey:@"new"] isEqual:@[ @9 ]]);

    // Either side can go first.
    __weak id gone;
    @autoreleasepool {
        Account *short_lived = [Account new];
        gone = short_lived;
        short_lived.payment = after;
        [short_lived addObserver:watcher forKeyPath:@"payment.rate" options:NEW context:NULL];
    }
    after.rate = 5;
    CHECK(!gone && ![watcher take]);
    @autoreleasepool {
        [after addObserver:[Watcher new] forKeyPath:@"rate" options:NEW context:NULL];
    }
    after.rate = 6;
    CHECK(after.rate == 6);
    NSObject *deaf = [NSObject new];
    [after addObserver:deaf forKeyPath:@"payee" options:0 context:NULL];
    CHECK([THROWN(after.payee = @"x") isEqual:NSInternalInconsistencyException]);
    CHECK([THROWN([@[ @1 ] addObserver:watcher forKeyPath:@"count" options:0 context:NULL]) isEqual:NSInvalidArgumentException]);
    return 0;
}

int main(void) {
    @autoreleasepool {
        int line = check_messages();
        if (!line) line = check_keys();
        if (!line) line = check_observing();
        if (line) printf("line %d\n", line);
        return line ? 1 : 42;
    }
}
