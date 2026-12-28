// File name patterns (fnmatch.h).
#include "LibSystem.h"

enum { NO_MATCH = 1, NOESCAPE = 1, PATHNAME = 2, PERIOD = 4, LEADING_DIR = 8, CASEFOLD = 16 };

static int fold(int c, int flags) { return flags & CASEFOLD ? tolower(c) : c; }

// A class such as [:alpha:]. Returns -1 if there is no such name.
static int in_class(const char *name, size_t size, int c) {
    int isalpha(int c), isblank(int c), iscntrl(int c), isgraph(int c), islower(int c);
    int isprint(int c), ispunct(int c), isupper(int c), isxdigit(int c);
    static const struct {
        const char *name;
        int (*test)(int c);
    } classes[] = {{"alnum", isalnum}, {"alpha", isalpha}, {"blank", isblank}, {"cntrl", iscntrl},
                   {"digit", isdigit}, {"graph", isgraph}, {"lower", islower}, {"print", isprint},
                   {"punct", ispunct}, {"space", isspace}, {"upper", isupper}, {"xdigit", isxdigit}};
    for (size_t i = 0; i < sizeof classes / sizeof *classes; i++)
        if (strlen(classes[i].name) == size && !strncmp(classes[i].name, name, size))
            return classes[i].test(c) != 0;
    return -1;
}

// Match one character with the set after a `[`. Returns what follows the set,
// or NULL if it has no end, which makes the `[` an ordinary character.
static const char *match_set(const char *at, int c, int flags, int *matches) {
    int negated = *at == '!' || *at == '^', found = 0;
    if (negated) at++;
    const char *start = at;
    for (; *at != ']' || at == start; at++) {
        if (at[0] == '[' && at[1] == ':') {
            const char *end = at + 2;
            while (*end && !(end[0] == ':' && end[1] == ']')) end++;
            int result = *end ? in_class(at + 2, (size_t)(end - at - 2), c) : -1;
            if (result >= 0) {
                found |= result;
                at = end + 1;
                continue;
            }
        }
        if (*at == '\\' && !(flags & NOESCAPE) && at[1]) at++;
        if (!*at || (*at == '/' && flags & PATHNAME)) return NULL;
        int low = fold((unsigned char)*at, flags), high = low;
        if (at[1] == '-' && at[2] && at[2] != ']') {
            at += 2;
            if (*at == '\\' && !(flags & NOESCAPE) && at[1]) at++;
            high = fold((unsigned char)*at, flags);
        }
        int folded = fold(c, flags);
        found |= folded >= low && folded <= high;
    }
    *matches = found != negated;
    return at + 1;
}

EXPORT int fnmatch(const char *pattern, const char *text, int flags) {
    const char *start = text, *after_star = NULL, *star_text = NULL;
    for (;;) {
        // A dot at the start has to be written out.
        _Bool hidden = flags & PERIOD && *text == '.' &&
                       (text == start || (flags & PATHNAME && text[-1] == '/'));
        unsigned char c = (unsigned char)*text, p = (unsigned char)*pattern;
        _Bool slash = c == '/' && flags & PATHNAME;
        if (p == '*' && !hidden) {
            while (*pattern == '*') pattern++;
            after_star = pattern;
            star_text = text;
            continue;
        }
        if (!p && (!c || (c == '/' && flags & LEADING_DIR))) return 0;
        const char *next = pattern + 1;
        int matches = 0;
        if (c && p == '?') {
            matches = !slash && !hidden;
        } else if (c && p == '[' && !slash && !hidden) {
            const char *end = match_set(pattern + 1, c, flags, &matches);
            if (end) {
                next = end;
            } else {
                matches = c == '[';
            }
        } else if (c && p) {
            if (p == '\\' && !(flags & NOESCAPE) && *next) p = (unsigned char)*next++;
            matches = fold(p, flags) == fold(c, flags);
        }
        if (matches) {
            pattern = next;
            text++;
            continue;
        }
        // Let the last star take one character more.
        if (!after_star || !*star_text || (*star_text == '/' && flags & PATHNAME)) return NO_MATCH;
        pattern = after_star;
        text = ++star_text;
    }
}
