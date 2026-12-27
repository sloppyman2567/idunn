// Universally unique identifiers (RFC 9562), 16 bytes in the order in which they
// are written.
#include "LibSystem.h"

typedef unsigned char uuid_t[16];

EXPORT void uuid_clear(uuid_t uuid) { memset(uuid, 0, sizeof(uuid_t)); }
EXPORT void uuid_copy(uuid_t to, const uuid_t from) { memcpy(to, from, sizeof(uuid_t)); }
EXPORT int uuid_compare(const uuid_t left, const uuid_t right) { return memcmp(left, right, sizeof(uuid_t)); }
EXPORT int uuid_is_null(const uuid_t uuid) {
    for (int i = 0; i < 16; i++) {
        if (uuid[i]) return 0;
    }
    return 1;
}

EXPORT void uuid_generate_random(uuid_t uuid) {
    arc4random_buf(uuid, sizeof(uuid_t));
    uuid[6] = (uuid[6] & 0x0f) | 0x40; // version 4
    uuid[8] = (uuid[8] & 0x3f) | 0x80;
}
EXPORT void uuid_generate(uuid_t uuid) { uuid_generate_random(uuid); }

static void unparse(const uuid_t uuid, char *text, const char *digits) {
    for (int i = 0; i < 16; i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) *text++ = '-';
        *text++ = digits[uuid[i] >> 4];
        *text++ = digits[uuid[i] & 15];
    }
    *text = 0;
}
EXPORT void uuid_unparse_upper(const uuid_t uuid, char *text) { unparse(uuid, text, "0123456789ABCDEF"); }
EXPORT void uuid_unparse_lower(const uuid_t uuid, char *text) { unparse(uuid, text, "0123456789abcdef"); }
EXPORT void uuid_unparse(const uuid_t uuid, char *text) { uuid_unparse_upper(uuid, text); } // so on macOS

// Leaves `uuid` alone if the text is not exactly one.
EXPORT int uuid_parse(const char *text, uuid_t uuid) {
    uuid_t result;
    for (int i = 0; i < 16; i++) {
        if ((i == 4 || i == 6 || i == 8 || i == 10) && *text++ != '-') return -1;
        int value = 0;
        for (int digit = 0; digit < 2; digit++, text++) {
            int c = *text | 0x20;
            if (*text >= '0' && *text <= '9') value = value * 16 + *text - '0';
            else if (c >= 'a' && c <= 'f') value = value * 16 + c - 'a' + 10;
            else return -1;
        }
        result[i] = (unsigned char)value;
    }
    if (*text) return -1;
    uuid_copy(uuid, result);
    return 0;
}
