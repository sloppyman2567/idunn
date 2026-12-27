// Text that shows every byte (vis.h), and the way back.
#include "LibSystem.h"

enum {
    VIS_OCTAL = 0x1,
    VIS_CSTYLE = 0x2,
    VIS_SP = 0x4,
    VIS_TAB = 0x8,
    VIS_NL = 0x10,
    VIS_SAFE = 0x20,
    VIS_NOSLASH = 0x40,
    VIS_GLOB = 0x100,
    VIS_SHELL = 0x2000,
    VIS_DQ = 0x8000,
};
// Letters after a backslash in the style of C, and what they stand for.
static const char letters[] = "abfnrtvs0", values[] = "\a\b\f\n\r\t\v ";

static int stays(unsigned char c, int flags) {
    if (c == ' ') return !(flags & VIS_SP);
    if (c == '\t') return !(flags & VIS_TAB);
    if (c == '\n') return !(flags & VIS_NL);
    if (c == '\a' || c == '\b' || c == '\r') return flags & VIS_SAFE;
    if (c == '"' && flags & VIS_DQ) return 0;
    if (flags & (VIS_GLOB | VIS_SHELL) && c && strchr("*?[#", c)) return 0;
    if (flags & VIS_SHELL && c && strchr("'`\";&<>()|]\\$!^~", c)) return 0;
    return c > ' ' && c < 127;
}

// Write a character and return the end. It takes four bytes at most.
EXPORT char *vis(char *to, int character, int flags, int next) {
    unsigned char c = (unsigned char)character;
    if (stays(c, flags)) {
        if (c == '\\' && !(flags & VIS_NOSLASH)) *to++ = '\\';
        *to++ = (char)c;
        *to = 0;
        return to;
    }
    const char *known = memchr(values, c, sizeof values);
    int octal_follows = next >= '0' && next <= '7';
    if (flags & VIS_CSTYLE && known && (c || !octal_follows)) {
        *to++ = '\\';
        *to++ = letters[known - values];
    } else if (flags & (VIS_OCTAL | VIS_CSTYLE) || (c & 127) == ' ' || (c > ' ' && c < 127)) {
        *to++ = '\\';
        for (int shift = 6; shift >= 0; shift -= 3) *to++ = (char)('0' + (c >> shift & 7));
    } else {
        if (!(flags & VIS_NOSLASH)) *to++ = '\\';
        if (c & 128) *to++ = 'M';
        c &= 127;
        int control = c < ' ' || c == 127;
        *to++ = control ? '^' : '-';
        *to++ = (char)(control ? c ^ 64 : c);
    }
    *to = 0;
    return to;
}

EXPORT int strvisx(char *to, const char *from, size_t size, int flags) {
    char *at = to;
    *at = 0;
    for (size_t i = 0; i < size; i++) at = vis(at, from[i], flags, i + 1 < size ? from[i + 1] : 0);
    return (int)(at - to);
}
EXPORT int strvis(char *to, const char *from, int flags) {
    return strvisx(to, from, strlen(from), flags);
}
EXPORT int stravis(char **to, const char *from, int flags) {
    *to = calloc(strlen(from) + 1, 4);
    return *to ? strvis(*to, from, flags) : -1;
}

// Returns the length, or -1 if a backslash does not start a known sequence.
EXPORT int strunvis(char *to, const char *from) {
    char *start = to;
    while (*from) {
        unsigned char c = (unsigned char)*from++;
        if (c != '\\') {
            *to++ = (char)c;
            continue;
        }
        c = (unsigned char)*from++;
        const char *letter;
        if (c >= '0' && c <= '7') {
            int value = c - '0';
            for (int i = 0; i < 2 && *from >= '0' && *from <= '7'; i++)
                value = value * 8 + *from++ - '0';
            *to++ = (char)value;
        } else if (c && (letter = strchr(letters, c))) {
            *to++ = values[letter - letters];
        } else if (c == '\n' || c == '$') {
            // Only there to break a line, or to show its end.
        } else if (c == '^' && *from) {
            *to++ = (char)(*from++ ^ 64);
        } else if (c == 'M' && from[0] && from[1] && (*from == '-' || *from == '^')) {
            *to++ = (char)(from[1] ^ (*from == '^' ? 64 : 0) | 128);
            from += 2;
        } else if (c && strchr("\\\"#*?['`;&<>()|]$!^~", c)) {
            *to++ = (char)c;
        } else {
            errno = EINVAL;
            *to = 0;
            return -1;
        }
    }
    *to = 0;
    return (int)(to - start);
}
