// NSKeyedArchiver and NSKeyedUnarchiver. Returns 42, or 1 after printing the line of the
// check that failed. `mac_archive` has the layout that archives of a Mac have among the
// tests of swift-corelibs-foundation.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)
// The name of the exception that `statement` throws.
#define THROWN(statement)                                                                          \
    ({                                                                                             \
        NSString *name = nil;                                                                      \
        @try {                                                                                     \
            statement;                                                                             \
        } @catch (NSException * exception) {                                                       \
            name = exception.name;                                                                 \
        }                                                                                          \
        name;                                                                                      \
    })
#define ROOT NSKeyedArchiveRootObjectKey

@interface Player : NSObject <NSSecureCoding>
@property(copy) NSString *name;
@property int level;
@property long long coins;
@property double speed;
@property float luck;
@property BOOL is_best;
@property(strong) NSMutableArray *friends;
@property(weak) Player *leader;
@end
@implementation Player
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_name forKey:@"name"];
    [coder encodeInt:_level forKey:@"$level"]; // the archive has keys with a dollar sign too
    [coder encodeInt64:_coins forKey:@"coins"];
    [coder encodeDouble:_speed forKey:@"speed"];
    [coder encodeFloat:_luck forKey:@"luck"];
    [coder encodeBool:_is_best forKey:@"is_best"];
    [coder encodeObject:_friends forKey:@"friends"];
    [coder encodeConditionalObject:_leader forKey:@"leader"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [super init])) return nil;
    _name = [coder decodeObjectOfClass:[NSString class] forKey:@"name"];
    _level = [coder decodeIntForKey:@"$level"];
    _coins = [coder decodeInt64ForKey:@"coins"];
    _speed = [coder decodeDoubleForKey:@"speed"];
    _luck = [coder decodeFloatForKey:@"luck"];
    _is_best = [coder decodeBoolForKey:@"is_best"];
    _friends = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSMutableArray class], [Player class], nil] forKey:@"friends"];
    _leader = [coder decodeObjectOfClass:[Player class] forKey:@"leader"];
    return self;
}
@end
// Can be archived, but not securely.
@interface Old : NSObject <NSCoding>
@end
@implementation Old
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:@"first"], [coder encodeObject:@2]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [[coder decodeObject] isEqual:@"first"] && [[coder decodeObject] isEqual:@2] && ![coder decodeObject] ? self : nil;
}
@end

@interface Watcher : NSObject <NSKeyedArchiverDelegate, NSKeyedUnarchiverDelegate>
@property int encoded, decoded, ends;
@end
@implementation Watcher
- (id)archiver:(NSKeyedArchiver *)archiver willEncodeObject:(id)object { return [object isEqual:@"secret"] ? @"hidden" : object; }
- (void)archiver:(NSKeyedArchiver *)archiver didEncodeObject:(id)object { _encoded++; }
- (void)archiverWillFinish:(NSKeyedArchiver *)archiver { _ends++; }
- (void)archiverDidFinish:(NSKeyedArchiver *)archiver { _ends++; }
- (Class)unarchiver:(NSKeyedUnarchiver *)unarchiver cannotDecodeObjectOfClassName:(NSString *)name originalClasses:(NSArray *)names {
    return [name isEqualToString:@"Gone"] ? [Old class] : Nil;
}
- (id)unarchiver:(NSKeyedUnarchiver *)unarchiver didDecodeObject:(id)object {
    _decoded++;
    return [object isEqual:@"hidden"] ? @"shown" : object;
}
@end

static NSData *archive(id object, NSPropertyListFormat format) {
    NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    archiver.outputFormat = format;
    [archiver encodeObject:object forKey:ROOT];
    return archiver.encodedData;
}

static BOOL check_classes(void) {
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 50)];
    NSCountedSet *counted = [NSCountedSet new];
    for (NSString *word in @[ @"a", @"b", @"a" ]) [counted addObject:word];
    NSDateComponents *day = [NSDateComponents new];
    day.year = 2026;
    day.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierISO8601];
    NSArray *objects = @[
        @"text", @"$null", @"\u00e9\U0001f98a", [NSMutableString stringWithString:@"changeable"], @YES, @-7, @1.5, @(UINT64_MAX), [NSData dataWithBytes:"\0\1" length:2],
        [NSMutableData dataWithLength:3], [NSDate dateWithTimeIntervalSince1970:0.25], [NSNull null], [NSValue valueWithRange:NSMakeRange(3, 4)],
        @[ @1, @[] ], [NSMutableArray arrayWithObject:@2], @{@"a" : @{@"b" : @1}}, [NSMutableDictionary dictionaryWithObject:@1 forKey:@"c"],
        [NSSet setWithObject:@3], [NSMutableSet setWithObject:@4], counted, [NSOrderedSet orderedSetWithObjects:@2, @1, nil], [indexes copy],
        [NSIndexPath indexPathWithIndex:300], [NSUUID UUID], [NSURL URLWithString:@"b?c" relativeToURL:[NSURL URLWithString:@"https://a/"]],
        [NSError errorWithDomain:@"mine" code:-3 userInfo:@{@"k" : @"v"}], [NSLocale localeWithLocaleIdentifier:@"de_AT"],
        [NSTimeZone timeZoneWithName:@"Asia/Tokyo"], day,
    ];
    for (id object in objects) {
        for (NSNumber *format in @[ @(NSPropertyListBinaryFormat_v1_0), @(NSPropertyListXMLFormat_v1_0) ]) {
            NSError *error = nil;
            NSSet *classes = [NSSet setWithObjects:[object classForCoder], [NSURL class], nil];
            id result = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:archive(object, format.unsignedIntegerValue) error:&error];
            BOOL is_right = [result isEqual:object] && [result classForCoder] == [object classForCoder] && !error;
            if (!is_right) printf("%s: %s, %s\n", [[object description] UTF8String], [[result description] UTF8String], [[error.userInfo description] UTF8String]);
            CHECK(is_right);
        }
    }
    CHECK([[NSKeyedUnarchiver unarchiveObjectWithData:archive(counted, NSPropertyListBinaryFormat_v1_0)] countForObject:@"a"] == 2);
    CHECK([objects.lastObject conformsToProtocol:@protocol(NSSecureCoding)] && [@"" conformsToProtocol:@protocol(NSCoding)]);
    return YES;
}

static BOOL check_objects(NSString *folder) {
    Player *me = [Player new], *you = [Player new];
    me.name = @"me";
    me.level = -12;
    me.coins = 1ll << 40;
    me.speed = 4; // a real number even without a fraction
    me.luck = 0.1f;
    me.is_best = YES;
    me.friends = [NSMutableArray arrayWithObjects:you, you, nil];
    me.leader = me;
    you.leader = [Player new]; // nobody archives this one
    NSString *path = [folder stringByAppendingPathComponent:@"player"];
    CHECK([NSKeyedArchiver archiveRootObject:me toFile:path]);
    Player *copy = [NSKeyedUnarchiver unarchiveObjectWithFile:path];
    CHECK([copy.name isEqualToString:@"me"] && copy.level == -12 && copy.coins == 1ll << 40 && copy.speed == 4 && copy.luck == 0.1f && copy.is_best);
    CHECK(copy.leader == copy && copy.friends.count == 2 && copy.friends[0] == copy.friends[1] && ![copy.friends[0] leader]);
    [copy.friends removeLastObject]; // still changeable
    CHECK(![NSKeyedUnarchiver unarchiveObjectWithFile:[folder stringByAppendingPathComponent:@"nothing"]]);

    // The layout.
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:me];
    NSDictionary *list = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    CHECK([list[@"$archiver"] isEqual:@"NSKeyedArchiver"] && [list[@"$version"] intValue] == 100000 && [list[@"$objects"][0] isEqual:@"$null"]);
    NSDictionary *entry = list[@"$objects"][1];
    CHECK([entry[@"$$level"] intValue] == -12 && entry[@"$class"] && [list[@"$objects"][2] isEqual:@"me"] && [[list[@"$top"] allKeys] isEqual:@[ @"root" ]]);

    // A program can give its classes other names, and a delegate can step in.
    Watcher *watcher = [Watcher new];
    NSKeyedArchiver *archiver = [NSKeyedArchiver new];
    archiver.delegate = watcher;
    [archiver setClassName:@"Gone" forClass:[Old class]];
    [archiver encodeObject:@[ [Old new], @"secret" ] forKey:ROOT];
    data = archiver.encodedData;
    CHECK(watcher.encoded == 5 && watcher.ends == 2 && THROWN([archiver encodeInt:1 forKey:@"late"]));
    CHECK([THROWN([NSKeyedUnarchiver unarchiveObjectWithData:data]) isEqualToString:NSInvalidUnarchiveOperationException]);
    NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingWithData:data];
    unarchiver.delegate = watcher;
    NSArray *pair = [unarchiver decodeObjectForKey:ROOT];
    CHECK([pair[0] isKindOfClass:[Old class]] && [pair[1] isEqual:@"shown"] && watcher.decoded == 5);
    [NSKeyedUnarchiver setClass:[Old class] forClassName:@"Gone"];
    CHECK([[NSKeyedUnarchiver unarchiveObjectWithData:data][0] isKindOfClass:[Old class]]);
    [NSKeyedUnarchiver setClass:Nil forClassName:@"Gone"];
    return THROWN([NSKeyedUnarchiver unarchiveObjectWithData:data]) != nil;
}

static const char mac_archive[] =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict><key>$archiver</key><string>NSKeyedArchiver</string>"
    "<key>$objects</key><array><string>$null</string>"
    "<dict><key>$class</key><dict><key>CF$UID</key><integer>4</integer></dict><key>NS.keys</key><array><dict><key>CF$UID</key><integer>2</integer></dict></array>"
    "<key>NS.objects</key><array><dict><key>CF$UID</key><integer>3</integer></dict></array></dict>"
    "<string>key</string><integer>34545</integer>"
    "<dict><key>$classes</key><array><string>NSDictionary</string><string>NSObject</string></array><key>$classname</key><string>NSDictionary</string></dict></array>"
    "<key>$top</key><dict><key>root</key><dict><key>CF$UID</key><integer>1</integer></dict></dict><key>$version</key><integer>100000</integer></dict></plist>";

static BOOL check_mistakes(void) {
    NSData *mac = [NSData dataWithBytes:mac_archive length:sizeof mac_archive - 1];
    CHECK([[NSKeyedUnarchiver unarchiveObjectWithData:mac] isEqual:@{@"key" : @34545}]);

    // Only the classes that a program names, and those of property lists inside.
    NSError *error = nil;
    NSData *data = archive(@[ [Player new], @"text" ], NSPropertyListBinaryFormat_v1_0);
    CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:[NSArray class] fromData:data error:&error] && error.code == NSCoderReadCorruptError);
    NSSet *both = [NSSet setWithObjects:[NSArray class], [Player class], nil];
    error = nil;
    CHECK([[NSKeyedUnarchiver unarchivedObjectOfClasses:both fromData:data error:&error] count] == 2 && !error);
    CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:[NSNumber class] fromData:archive(@"5", NSPropertyListBinaryFormat_v1_0) error:&error] && error);
    error = nil;
    CHECK(![NSKeyedArchiver archivedDataWithRootObject:[Old new] requiringSecureCoding:YES error:&error] && error.code == NSCoderInvalidValueError);
    CHECK(![NSKeyedArchiver archivedDataWithRootObject:[NSObject new] requiringSecureCoding:NO error:&error]);
    data = [NSKeyedArchiver archivedDataWithRootObject:[Old new] requiringSecureCoding:NO error:NULL];
    CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:[Old class] fromData:data error:&error]);
    CHECK([[NSKeyedUnarchiver unarchiveTopLevelObjectWithData:data error:NULL] isKindOfClass:[Old class]]);

    // Values, as the page of NSKeyedUnarchiver has it.
    NSKeyedArchiver *archiver = [NSKeyedArchiver new];
    [archiver encodeInt64:1ll << 40 forKey:@"large"];
    [archiver encodeDouble:2.5 forKey:@"real"];
    [archiver encodeObject:@"text" forKey:@"text"];
    NSKeyedUnarchiver *values = [[NSKeyedUnarchiver alloc] initForReadingWithData:archiver.encodedData];
    CHECK([values containsValueForKey:@"real"] && ![values containsValueForKey:@"none"] && ![values decodeObjectForKey:@"none"]);
    CHECK([values decodeIntegerForKey:@"none"] == 0 && [values decodeIntegerForKey:@"large"] == 1ll << 40 && [values decodeFloatForKey:@"real"] == 2.5f);
    CHECK([THROWN([values decodeInt32ForKey:@"large"]) isEqualToString:NSRangeException]);
    CHECK([THROWN([values decodeIntegerForKey:@"real"]) isEqualToString:NSInvalidUnarchiveOperationException]);
    CHECK(THROWN([values decodeDoubleForKey:@"large"]) && THROWN([values decodeIntegerForKey:@"text"]) && [[values decodeObjectForKey:@"text"] isEqual:@"text"]);
    values = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:NULL];
    CHECK(values.requiresSecureCoding && values.decodingFailurePolicy == NSDecodingFailurePolicySetErrorAndReturn);
    CHECK([values decodeIntegerForKey:@"real"] == 0 && values.error && ![values decodeObjectForKey:@"text"]); // nothing works after a mistake

    // No archive, and archives with any one byte changed. None may bring the program down.
    CHECK([THROWN([NSKeyedUnarchiver unarchiveObjectWithData:[NSData data]]) isEqualToString:NSInvalidArgumentException]);
    CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:[NSArray class] fromData:nil error:&error]);
    Player *player = [Player new];
    player.friends = [NSMutableArray arrayWithObject:player];
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSetWithIndex:1];
    [indexes addIndex:900];
    data = archive(@[ player, indexes, [NSIndexPath indexPathWithIndexes:(NSUInteger[]){1, 500} length:2], [NSUUID UUID] ], NSPropertyListBinaryFormat_v1_0);
    for (NSUInteger at = 0; at < data.length; at++) {
        for (int change = 1; change < 256; change <<= 1) {
            @autoreleasepool {
                NSMutableData *broken = [data mutableCopy];
                ((unsigned char *)broken.mutableBytes)[at] ^= change;
                THROWN([NSKeyedUnarchiver unarchiveObjectWithData:broken]);
            }
        }
    }
    return YES;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        return check_classes() && check_objects([NSString stringWithUTF8String:arguments[1]]) && check_mistakes() ? 42 : 1;
    }
}
