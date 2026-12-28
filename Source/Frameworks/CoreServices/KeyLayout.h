// A 'uchr' keyboard layout, as UnicodeUtilities.h describes it: tables that find each other by offsets from the beginning.
// Every number is little-endian here.
#pragma once

#include <stdint.h>

struct layout_tables { // UCKeyboardTypeHeader
    uint32_t first_type, last_type;
    uint32_t modifiers, characters; // required
    uint32_t states, terminators, sequences; // or 0
};
struct layout { // UCKeyboardLayout
    uint16_t format, version;
    uint32_t features, type_count;
    struct layout_tables types[]; // the first one is for all types without one of their own
};
struct layout_features { // UCKeyLayoutFeatureInfo
    uint16_t format, reserved;
    uint32_t longest;
};
struct layout_modifiers { // UCKeyModifiersToTableNum
    uint16_t format, other; // the table for numbers behind the end
    uint32_t count;
    uint8_t tables[];
};
struct layout_characters { // UCKeyToCharTableIndex
    uint16_t format, key_count;
    uint32_t count;
    uint32_t offsets[]; // each leads to `key_count` outputs
};
struct layout_states { // UCKeyStateRecordsIndex
    uint16_t format, count;
    uint32_t offsets[];
};
struct layout_state { // UCKeyStateRecord
    uint16_t character, next, count, entry_format;
    uint16_t entries[]; // of one of the two kinds below
};
struct layout_terminal { // UCKeyStateEntryTerminal
    uint16_t state, character;
};
struct layout_range { // UCKeyStateEntryRange
    uint16_t state;
    uint8_t size, step;
    uint16_t character, next;
};
struct layout_terminators { // UCKeyStateTerminators
    uint16_t format, count;
    uint16_t characters[]; // the first one is for state 1
};
struct layout_sequences { // UCKeySequenceDataIndex
    uint16_t format, count;
    uint16_t offsets[]; // one more than `count`, in bytes from the beginning of this table
};
enum {
    LAYOUT_FORMAT = 0x1002,
    FEATURES_FORMAT = 0x2001,
    MODIFIERS_FORMAT = 0x3001,
    CHARACTERS_FORMAT = 0x4001,
    STATES_FORMAT = 0x5001,
    TERMINATORS_FORMAT = 0x6001,
    SEQUENCES_FORMAT = 0x7001,
    TERMINAL_FORMAT = 1,
    RANGE_FORMAT = 2,
};
// What the two upper bits of an output say about the others.
enum { IS_STATE = 0x4000, IS_SEQUENCE = 0x8000, INDEX_KIND = 0xc000, INDEX = 0x3fff, NO_CHARACTER = 0xffff };
