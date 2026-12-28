// UTF-8 and the width of characters, for ncurses and libedit.
#pragma once

#include "../LibSystem/LibSystem.h"

char *strcasestr(const char *text, const char *part);

// The terminal takes UTF-8 if the environment says so. A program may leave out
// setlocale, and its text would still be meant as UTF-8.
static int takes_utf8(void) {
    static int known;
    if (!known) {
        static const char *const names[] = {"LC_ALL", "LC_CTYPE", "LANG"};
        const char *locale = NULL;
        for (int i = 0; i < 3 && !(locale && *locale); i++) locale = getenv(names[i]);
        known = locale && (strcasestr(locale, "UTF-8") || strcasestr(locale, "UTF8")) ? 1 : -1;
    }
    return known > 0;
}

static int columns_of(int character) {
    static const struct {
        int first, last, columns;
    } others[] = {
#define WIDTH(first, last, columns) {first, last, columns},
#include "Widths.def"
    };
    if (character < 0xa0) return 1;
    int low = 0, high = sizeof others / sizeof *others;
    while (low < high) {
        int middle = (low + high) / 2;
        if (character > others[middle].last) {
            low = middle + 1;
        } else if (character < others[middle].first) {
            high = middle;
        } else {
            return others[middle].columns;
        }
    }
    return 1;
}

// Returns how many bytes a character takes, 0 if some are missing, or -1 if they
// are not UTF-8.
static int decode_utf8(const unsigned char *bytes, int size, int *character) {
    static const int least[] = {0, 0, 0x80, 0x800, 0x10000};
    int length = bytes[0] < 0x80   ? 1
                 : bytes[0] < 0xc2 ? -1
                 : bytes[0] < 0xe0 ? 2
                 : bytes[0] < 0xf0 ? 3
                 : bytes[0] < 0xf5 ? 4
                                   : -1;
    if (length < 0) return -1;
    int value = length == 1 ? bytes[0] : bytes[0] & (0x7f >> length);
    for (int i = 1; i < length; i++) {
        if (i == size) return 0;
        if ((bytes[i] & 0xc0) != 0x80) return -1;
        value = value << 6 | (bytes[i] & 0x3f);
    }
    if (value < least[length] || value > 0x10ffff || (value >= 0xd800 && value < 0xe000)) return -1;
    *character = value;
    return length;
}
__attribute__((unused)) static int encode_utf8(int character, char *bytes) {
    unsigned value = (unsigned)character;
    if (value < 0x80) {
        bytes[0] = (char)value;
        return 1;
    }
    int length = value < 0x800 ? 2 : value < 0x10000 ? 3 : 4;
    for (int i = length - 1; i; i--, value >>= 6) bytes[i] = (char)(0x80 | (value & 0x3f));
    bytes[0] = (char)((0xf00 >> length) | value);
    return length;
}
