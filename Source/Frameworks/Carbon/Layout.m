// Builds a 'uchr' from what the keys of the desktop's layout type.
#include "../CoreServices/KeyLayout.h"
#include "InputSource.h"

// Those of KEY_TABLE, and one for Control.
enum { PLAIN, SHIFTED, LOCKED, WITH_OPTION, WITH_BOTH, WITH_CONTROL, TABLES };
// The modifiers of an event record, shifted right by 8 (UCKeyTranslate's page, and Events.h). Command changes nothing.
enum { SHIFT = 1 << 1 | 1 << 5, CAPS_LOCK = 1 << 2, OPTION = 1 << 3 | 1 << 6, CONTROL = 1 << 4 | 1 << 7, MODIFIERS = 256 };

// Keys that type no text have the characters of Events.h, such as kHomeCharCode.
static const struct {
    uint8_t key, character;
} OTHERS[] = {
    {36, 13}, {48, 9}, {51, 8}, {53, 27}, {71, 27}, {76, 3}, {114, 5}, {115, 1}, {116, 11}, {117, 127}, {119, 4}, {121, 12}, {123, 28}, {124, 29}, {125, 31}, {126, 30},
    // F1 to F15
    {122, 16}, {120, 16}, {99, 16}, {118, 16}, {96, 16}, {97, 16}, {98, 16}, {100, 16}, {101, 16}, {109, 16}, {103, 16}, {111, 16}, {105, 16}, {107, 16}, {113, 16},
};
// The accents that Source/HostKeyboard.rs knows, and how they look alone. Unicode's data has the first as a part of the second.
static const uint16_t ALONE[][2] = {
    {0x300, '`'}, {0x301, 0xb4}, {0x302, '^'}, {0x303, '~'}, {0x304, 0xaf}, {0x306, 0x2d8}, {0x307, 0x2d9},
    {0x308, 0xa8}, {0x30a, 0x2da}, {0x30b, 0x2dd}, {0x30c, 0x2c7}, {0x327, 0xb8}, {0x328, 0x2db},
};
enum { ACCENTS = sizeof(ALONE) / sizeof(*ALONE) };

@interface CarbonLayout : NSObject {
    @package
    NSMutableData *data;
    NSMutableArray *states, *sequences; // the characters that have a record, and texts
    int accents[ACCENTS];               // their places in ALONE, by their states from 1
    int accent_count;
}
@end
@implementation CarbonLayout
- (instancetype)init {
    if (!(self = [super init])) return nil;
    data = [NSMutableData data];
    states = [NSMutableArray array];
    sequences = [NSMutableArray array];
    return self;
}
- (uint32_t)begin {
    data.length = (data.length + 3) & ~3ul;
    return (uint32_t)data.length;
}
- (void)add:(uint16_t)number {
    [data appendBytes:&number length:sizeof(number)];
}
- (void)addLong:(uint32_t)number {
    [data appendBytes:&number length:sizeof(number)];
}
- (void)setLong:(uint32_t)number at:(NSUInteger)place {
    memcpy((char *)data.mutableBytes + place, &number, sizeof(number));
}
// One unit, or the number of a text where the unit would mean something else.
- (uint16_t)output:(uint32_t)character {
    if (!character) return NO_CHARACTER;
    if (character < IS_STATE || (character >= INDEX_KIND && character < 0xfffe)) return (uint16_t)character;
    NSNumber *text = @(character);
    if (![sequences containsObject:text]) [sequences addObject:text];
    return (uint16_t)(IS_SEQUENCE | [sequences indexOfObject:text]);
}
// The state after a key for an accent, or 0 for one that is not known.
- (int)stateOf:(uint32_t)accent {
    for (int i = 0; i < accent_count; i++) {
        if (ALONE[accents[i]][0] == accent) return i + 1;
    }
    for (int i = 0; i < ACCENTS; i++) {
        if (ALONE[i][0] != accent) continue;
        accents[accent_count++] = i;
        return accent_count;
    }
    return 0;
}
// A character with an accent, or 0 if there is no single one.
static uint16_t composed(uint32_t character, int accent) {
    if (character == ' ') return ALONE[accent][1];
    if (character > 0xffff || (character >= 0xd800 && character < 0xe000)) return 0;
    const unichar parts[] = {(unichar)character, ALONE[accent][0]};
    NSString *whole = [NSString stringWithCharacters:parts length:2].precomposedStringWithCanonicalMapping;
    return whole.length == 1 ? [whole characterAtIndex:0] : 0;
}
- (BOOL)takesAccent:(uint32_t)character {
    for (int i = 0; i < accent_count; i++) {
        if (composed(character, accents[i])) return YES;
    }
    return NO;
}
- (uint16_t)keyOutput:(uint32_t)character {
    const BOOL is_dead = (character & KEY_IS_DEAD) != 0;
    if (is_dead ? ![self stateOf:character & ~KEY_IS_DEAD] : !character || ![self takesAccent:character]) return [self output:is_dead ? 0 : character];
    NSNumber *record = @(character);
    if (![states containsObject:record]) [states addObject:record];
    return (uint16_t)(IS_STATE | [states indexOfObject:record]);
}
- (void)addState:(uint32_t)character {
    if (character & KEY_IS_DEAD) {
        [self add:NO_CHARACTER];
        [self add:(uint16_t)[self stateOf:character & ~KEY_IS_DEAD]];
        [self add:0];
        [self add:TERMINAL_FORMAT];
        return;
    }
    [self add:[self output:character]];
    [self add:0];
    const NSUInteger count_at = data.length;
    [self add:0];
    [self add:TERMINAL_FORMAT];
    uint16_t count = 0;
    for (int i = 0; i < accent_count; i++) {
        const uint16_t whole = composed(character, accents[i]);
        if (!whole) continue;
        [self add:(uint16_t)(i + 1)];
        [self add:[self output:whole]];
        count++;
    }
    memcpy((char *)data.mutableBytes + count_at, &count, sizeof(count));
}
@end

static uint32_t with_control(uint32_t character) {
    if (character >= 'a' && character <= 'z') character -= 0x20;
    return character >= '@' && character <= '_' ? character & 0x1f : character & KEY_IS_DEAD ? 0 : character;
}

NSData *carbon_layout(const uint32_t table[KEY_TABLE]) {
    uint32_t characters[TABLES][KEYS];
    memcpy(characters, table, KEY_TABLE * sizeof(*table));
    for (int key = 0; key < KEYS; key++) characters[WITH_CONTROL][key] = with_control(characters[PLAIN][key]);
    for (unsigned i = 0; i < sizeof(OTHERS) / sizeof(*OTHERS); i++) {
        for (int number = 0; number < TABLES; number++) characters[number][OTHERS[i].key] = OTHERS[i].character;
    }
    CarbonLayout *layout = [CarbonLayout new];
    // The accents come first, because the other keys depend on them.
    for (int i = 0; i < TABLES * KEYS; i++) {
        const uint32_t character = characters[i / KEYS][i % KEYS];
        if (character & KEY_IS_DEAD) [layout stateOf:character & ~KEY_IS_DEAD];
    }

    [layout add:LAYOUT_FORMAT];
    [layout add:0x0100]; // the version of this data
    const NSUInteger features_at = layout->data.length;
    [layout addLong:0];
    [layout addLong:1];
    const NSUInteger tables_at = layout->data.length;
    layout->data.length += sizeof(struct layout_tables);
#define BEGIN(member) [layout setLong:[layout begin] at:tables_at + offsetof(struct layout_tables, member)]

    [layout setLong:[layout begin] at:features_at];
    [layout add:FEATURES_FORMAT];
    [layout add:0];
    [layout addLong:3]; // an accent alone, and a character of two units

    BEGIN(modifiers);
    [layout add:MODIFIERS_FORMAT];
    [layout add:PLAIN];
    [layout addLong:MODIFIERS];
    uint8_t numbers[MODIFIERS];
    for (int i = 0; i < MODIFIERS; i++) {
        // Shift and Caps Lock type what Shift does.
        numbers[i] = i & CONTROL ? WITH_CONTROL : i & OPTION ? (i & SHIFT ? WITH_BOTH : WITH_OPTION) : i & SHIFT ? SHIFTED : i & CAPS_LOCK ? LOCKED : PLAIN;
    }
    [layout->data appendBytes:numbers length:sizeof(numbers)];

    BEGIN(characters);
    [layout add:CHARACTERS_FORMAT];
    [layout add:KEYS];
    [layout addLong:TABLES];
    const uint32_t first = (uint32_t)layout->data.length + TABLES * sizeof(uint32_t);
    for (uint32_t i = 0; i < TABLES; i++) [layout addLong:first + i * KEYS * sizeof(uint16_t)];
    for (int i = 0; i < TABLES * KEYS; i++) [layout add:[layout keyOutput:characters[i / KEYS][i % KEYS]]];

    if (layout->states.count) {
        BEGIN(states);
        [layout add:STATES_FORMAT];
        [layout add:(uint16_t)layout->states.count];
        const NSUInteger offsets_at = layout->data.length;
        layout->data.length += layout->states.count * sizeof(uint32_t);
        for (NSUInteger i = 0; i < layout->states.count; i++) {
            [layout setLong:[layout begin] at:offsets_at + i * sizeof(uint32_t)];
            [layout addState:[layout->states[i] unsignedIntValue]];
        }
        BEGIN(terminators);
        [layout add:TERMINATORS_FORMAT];
        [layout add:(uint16_t)layout->accent_count];
        for (int i = 0; i < layout->accent_count; i++) [layout add:ALONE[layout->accents[i]][1]];
    }
    if (layout->sequences.count) {
        BEGIN(sequences);
        [layout add:SEQUENCES_FORMAT];
        [layout add:(uint16_t)layout->sequences.count];
        NSUInteger at = sizeof(struct layout_sequences) + (layout->sequences.count + 1) * sizeof(uint16_t);
        for (NSNumber *text in layout->sequences) {
            [layout add:(uint16_t)at];
            at += text.unsignedIntValue < 0x10000 ? 2 : 4;
        }
        [layout add:(uint16_t)at];
        for (NSNumber *text in layout->sequences) {
            const uint32_t character = text.unsignedIntValue;
            if (character >= 0x10000) [layout add:(uint16_t)(0xd800 | (character - 0x10000) >> 10)];
            [layout add:(uint16_t)(character < 0x10000 ? character : 0xdc00 | ((character - 0x10000) & 0x3ff))];
        }
    }
    [layout begin];
    return [layout->data copy];
}
