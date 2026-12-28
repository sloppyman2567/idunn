// UCKeyTranslate: what a key types with a keyboard layout, which can be the program's own. How the tables are read is from
// UnicodeUtilities.h and Apple's page of the function.
#include "KeyLayout.h"
#include <stddef.h>

#define EXPORT __attribute__((visibility("default")))

enum { paramErr = -50, kUCOutputBufferTooSmall = -25340 };
enum { LAST_ACTION = 3, NO_DEAD_KEYS = 1 };

struct output {
    uint16_t *text;
    unsigned long room, size; // `size` also counts what has no room
};
static void put(struct output *out, uint16_t unit) {
    if (out->size < out->room) out->text[out->size] = unit;
    out->size++;
}
// A UCKeyCharSeq: one character, or the number of several.
static void put_characters(struct output *out, const struct layout_sequences *sequences, uint16_t value) {
    if (value >= 0xfffe) return;
    const unsigned index = value & INDEX;
    if ((value & INDEX_KIND) != IS_SEQUENCE || !sequences || index >= sequences->count) {
        put(out, value);
        return;
    }
    const char *start = (const char *)sequences;
    const uint16_t *at = (const uint16_t *)(start + sequences->offsets[index]), *end = (const uint16_t *)(start + sequences->offsets[index + 1]);
    while (at < end) put(out, *at++);
}
// Whether there is an entry for the state. It gives the character and the next state.
static int find_entry(const struct layout_state *record, uint32_t state, uint16_t *character, uint32_t *next) {
    for (unsigned i = 0; i < record->count; i++) {
        if (record->entry_format == TERMINAL_FORMAT) {
            const struct layout_terminal *entry = (const struct layout_terminal *)record->entries + i;
            if (entry->state != state) continue;
            *character = entry->character;
            *next = 0;
            return 1;
        }
        if (record->entry_format != RANGE_FORMAT) return 0;
        const struct layout_range *entry = (const struct layout_range *)record->entries + i;
        if (state < entry->state || state - entry->state > entry->size) continue;
        const unsigned more = (state - entry->state) * entry->step;
        *character = (uint16_t)(entry->character < 0xfffe ? entry->character + more : entry->character);
        *next = entry->next ? entry->next + more : 0;
        return 1;
    }
    return 0;
}

EXPORT int UCKeyTranslate(const struct layout *layout, uint16_t key, uint16_t action, uint32_t modifiers, uint32_t keyboard, uint32_t options,
                          uint32_t *dead_state, unsigned long room, unsigned long *size, uint16_t *text) {
    if (!layout || !dead_state || !size || !text || action > LAST_ACTION) return paramErr;
    if (layout->format != LAYOUT_FORMAT || !layout->type_count) return paramErr;
    const struct layout_tables *tables = layout->types;
    for (uint32_t i = 1; i < layout->type_count; i++) {
        if (keyboard >= layout->types[i].first_type && keyboard <= layout->types[i].last_type) {
            tables = layout->types + i;
            break;
        }
    }
#define TABLE(type, offset) ((offset) ? (const struct type *)((const char *)layout + (offset)) : NULL)
    const struct layout_modifiers *numbers = TABLE(layout_modifiers, tables->modifiers);
    const struct layout_characters *characters = TABLE(layout_characters, tables->characters);
    const struct layout_states *states = TABLE(layout_states, tables->states);
    const struct layout_terminators *terminators = TABLE(layout_terminators, tables->terminators);
    const struct layout_sequences *sequences = TABLE(layout_sequences, tables->sequences);
    if (!numbers || !characters || key >= characters->key_count) return paramErr;
    const uint16_t number = modifiers < numbers->count ? numbers->tables[modifiers] : numbers->other;
    if (number >= characters->count) return paramErr;
    const uint16_t value = ((const uint16_t *)((const char *)layout + characters->offsets[number]))[key];

    struct output out = {text, room, 0};
    const struct layout_state *record = NULL;
    if ((value & INDEX_KIND) == IS_STATE) {
        if (!states || (value & INDEX) >= states->count) return paramErr;
        record = TABLE(layout_state, states->offsets[value & INDEX]);
    }
#define END_STATE(state)                                                                                               \
    if (terminators && (state) - 1 < terminators->count) put_characters(&out, sequences, terminators->characters[(state) - 1])
    uint32_t state = *dead_state, next = 0;
    uint16_t character = record ? record->character : value;
    if (!(state && record && find_entry(record, state, &character, &next))) {
        // A key that types nothing, such as F1, leaves the accent for the next one.
        if (!record && value >= 0xfffe) {
            *size = 0;
            return 0;
        }
        if (state) END_STATE(state);
        next = record ? record->next : 0;
    }
    put_characters(&out, sequences, character);
    if (next && options & NO_DEAD_KEYS) {
        // Then the key types what its accent alone would.
        END_STATE(next);
        next = 0;
    }
    if (out.size > room) return kUCOutputBufferTooSmall;
    *dead_state = next;
    *size = out.size;
    return 0;
}
