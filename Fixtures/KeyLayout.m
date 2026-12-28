// The keyboard layout. Each line that it prints asks the test for something, as in Mouse.m. How UCKeyTranslate reads its
// tables is from UnicodeUtilities.h and Apple's page of it, and what the keys type is from the layouts "us" and "de" of
// xkeyboard-config. Returns 42, or 1 after printing the line of the failed check.
#include "../Source/Frameworks/AppKit/AppKit.h"

int printf(const char *pattern, ...);
int fflush(void *file);
void exit(int code);
const void *TISCopyCurrentKeyboardLayoutInputSource(void);
const void *TISGetInputSourceProperty(const void *source, NSString *key);
extern NSString *const kTISPropertyUnicodeKeyLayoutData, *const kTISPropertyInputSourceLanguages, *const kTISNotifySelectedKeyboardInputSourceChanged;
uint8_t LMGetKbdType(void);
uint32_t KBGetLayoutType(short keyboard);
int UCKeyTranslate(const void *layout, uint16_t key, uint16_t action, uint32_t modifiers, uint32_t keyboard, uint32_t options, uint32_t *dead_state,
                   unsigned long room, unsigned long *size, uint16_t *text);
const void *CFDataCreateCopy(const void *allocator, const void *data);
const void *CFNotificationCenterGetDistributedCenter(void);
void CFNotificationCenterAddObserver(const void *center, const void *observer, void (*call)(const void *, const void *, NSString *, const void *, const void *),
                                     NSString *name, const void *object, long suspended);
void CFNotificationCenterRemoveEveryObserver(const void *center, const void *observer);
void CFRelease(const void *object);

enum { DOWN = 0, DISPLAY = 3, NO_DEAD_KEYS = 1 };
enum { SHIFT = 2, CAPS_LOCK = 4, OPTION = 8, CONTROL = 0x10 };
// By their places on an American keyboard (Events.h)
enum { KEY_A = 0, KEY_X = 7, KEY_Q = 12, KEY_E = 14, KEY_Y = 16, KEY_RETURN = 36, KEY_SLASH = 44, KEY_SPACE = 49, KEY_GRAVE = 50, KEY_PAD_5 = 87, KEY_LEFT = 123 };

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

static uint32_t dead;
static NSString *types(const void *layout, uint16_t key, uint32_t modifiers, uint32_t options) {
    uint16_t text[8];
    unsigned long size = 0;
    const int status = UCKeyTranslate(layout, key, DISPLAY, modifiers, LMGetKbdType(), options, &dead, 8, &size, text);
    return status ? [NSString stringWithFormat:@"error %d", status] : [NSString stringWithCharacters:text length:size];
}
#define TYPES(layout, key, modifiers, text) CHECK([types(layout, key, modifiers, 0) isEqual:text])

// As Roblox does it: a copy of the data.
static NSData *current(void) {
    const void *source = TISCopyCurrentKeyboardLayoutInputSource();
    CHECK(source && !TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages));
    const void *data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
    CHECK(data);
    data = CFDataCreateCopy(NULL, data);
    CFRelease(source);
    return (__bridge_transfer NSData *)data;
}

// A layout with what ours never has: ranges, states after states, and two types of keyboards. Three keys: "a" with
// an entry for the states 2 to 4, one that starts state 2 and turns state 2 into 5, and a text of three characters.
static const struct {
    uint16_t format, version;
    uint32_t features, count, types[2][7];
    uint16_t modifiers[2];
    uint32_t modifier_count;
    uint8_t tables[4];
    uint16_t characters[2];
    uint32_t table_count, offsets[2];
    uint16_t outputs[2][4], states[2];
    uint32_t state_offsets[2];
    uint16_t first[4], range[4], second[4], other_range[4];
    uint16_t terminators[2], ends[6], sequences[2], sequence_offsets[2], text[4];
} own = {
#define AT(member) offsetof(__typeof__(own), member)
    0x1002, 0x100, 0, 2,
    {{0, 0, AT(modifiers), AT(characters), AT(states), AT(terminators), AT(sequences)}, {7, 9, AT(modifiers), AT(characters), 0, 0, 0}},
    {0x3001, 1}, 2, {0, 1},
    {0x4001, 4}, 2, {AT(outputs[0]), AT(outputs[1])},
    {{0x4000, 0x4001, 0x8000, 0xffff}, {'A', 'B', 0x8001, 'D'}},
    {0x5001, 2}, {AT(first), AT(second)},
    {'a', 0, 1, 2}, {2, 2 | 3 << 8, 'p', 0}, {0xffff, 2, 1, 2}, {2, 0, 0xffff, 5},
    {0x6001, 6}, {'1', '2', '3', '4', '5', '6'}, {0x7001, 1}, {8, 14}, {'x', 'y', 'z', 0},
};

static void check_tables(void) {
    dead = 0;
    TYPES(&own, 0, 0, @"a");
    TYPES(&own, 0, 1, @"A");
    TYPES(&own, 0, 2, @"A"); // the table for all others
    TYPES(&own, 2, 0, @"xyz");
    CHECK([types(&own, 2, 1, 0) characterAtIndex:0] == 0x8001); // no such text
    TYPES(&own, 1, 0, @"");
    CHECK(dead == 2);
    TYPES(&own, 0, 0, @"p");
    CHECK(!dead);
    dead = 4;
    TYPES(&own, 0, 0, @"v"); // two steps of three on
    dead = 6;
    TYPES(&own, 0, 0, @"6a");
    dead = 2;
    TYPES(&own, 1, 0, @"");
    CHECK(dead == 5);
    TYPES(&own, 0, 1, @"5A");
    CHECK([types(&own, 1, 0, NO_DEAD_KEYS) isEqual:@"2"] && !dead);

    uint16_t text[3];
    unsigned long size;
    CHECK(UCKeyTranslate(NULL, 0, DOWN, 0, 0, 0, &dead, 3, &size, text) == -50);
    CHECK(UCKeyTranslate(&own, 4, DOWN, 0, 0, 0, &dead, 3, &size, text) == -50);
    CHECK(UCKeyTranslate(&own, 0, 4, 0, 0, 0, &dead, 3, &size, text) == -50);
    CHECK(UCKeyTranslate(&own, 2, DOWN, 0, 0, 0, &dead, 2, &size, text) == -25340);
    // The second type has no texts.
    CHECK(!UCKeyTranslate(&own, 2, DOWN, 0, 8, 0, &dead, 1, &size, text) && size == 1 && text[0] == 0x8000);
}

static void check_american(const void *layout) {
    dead = 0;
    TYPES(layout, KEY_E, 0, @"e");
    TYPES(layout, KEY_E, SHIFT, @"E");
    TYPES(layout, KEY_E, CAPS_LOCK, @"E");
    TYPES(layout, KEY_E, 0x100, @"e"); // as Roblox asks
    TYPES(layout, KEY_Y, 0, @"y");
    TYPES(layout, KEY_SLASH, 0, @"/");
    TYPES(layout, KEY_SLASH, SHIFT, @"?");
    TYPES(layout, KEY_SLASH, CAPS_LOCK, @"/");
    TYPES(layout, KEY_A, CONTROL, @"\x01");
    TYPES(layout, KEY_PAD_5, 0, @"5");
    TYPES(layout, KEY_RETURN, 0, @"\r");
    TYPES(layout, KEY_LEFT, SHIFT, @"\x1c");
    CHECK(!dead);
}
static void check_german(const void *layout) {
    TYPES(layout, KEY_Y, 0, @"z");
    TYPES(layout, KEY_Q, OPTION, @"@");
    TYPES(layout, KEY_GRAVE, 0, @"");
    CHECK(dead);
    TYPES(layout, KEY_A, 0, @"\u00e2");
    TYPES(layout, KEY_GRAVE, 0, @"");
    TYPES(layout, KEY_A, SHIFT, @"\u00c2");
    TYPES(layout, KEY_GRAVE, 0, @"");
    TYPES(layout, KEY_X, 0, @"^x");
    TYPES(layout, KEY_GRAVE, 0, @"");
    TYPES(layout, KEY_SPACE, 0, @"^");
    CHECK([types(layout, KEY_GRAVE, 0, NO_DEAD_KEYS) isEqual:@"^"] && !dead);
}

static int changes;
static void changed(const void *center, const void *observer, NSString *name, const void *object, const void *info) {
    CHECK(center == CFNotificationCenterGetDistributedCenter() && observer == &changes && [name isEqual:kTISNotifySelectedKeyboardInputSourceChanged]);
    changes++;
}
static BOOL after(const char *what, BOOL (^is_there)(void)) {
    printf("%s\n", what);
    fflush(NULL);
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!is_there()) {
        if ([end timeIntervalSinceNow] < 0) return NO;
        NSEvent *event = [NSApp nextEventMatchingMask:~0ul untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
    return YES;
}

int main(int count, const char **arguments) {
    @autoreleasepool {
        check_tables();
        CHECK(KBGetLayoutType(LMGetKbdType()) == 0x414e5349); // 'ANSI'
        NSApplication *application = [NSApplication sharedApplication];
        [application setActivationPolicy:0];
        [application finishLaunching];
        const void *center = CFNotificationCenterGetDistributedCenter();
        CFNotificationCenterAddObserver(center, &changes, changed, kTISNotifySelectedKeyboardInputSourceChanged, NULL, 4);
        // Before there is a window, as Roblox reads it.
        NSData *american = current();
        check_american(american.bytes);

        NSWindow *window = [[NSWindow alloc] initWithContentRect:CGRectMake(0, 0, 400, 300) styleMask:15 backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Mouse";
        [window makeKeyAndOrderFront:nil];
        CHECK(after("focus", ^{ return (BOOL)(NSApp.keyWindow == window); }));
        CHECK(!changes);
        CHECK(after("layout 1", ^{ return (BOOL)(changes == 1); }));
        check_german(current().bytes);
        check_american(american.bytes); // the program's copy stays
        CFNotificationCenterRemoveEveryObserver(center, &changes);
        CHECK(after("layout 0", ^{ return [types(current().bytes, KEY_Y, 0, 0) isEqual:@"y"]; }) && changes == 1);
    }
    return 42;
}
