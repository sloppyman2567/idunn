// The scanf family. Not supported, and ending the scan: numbered arguments
// ("%2$d") and wide characters ("%ls", "%lc").
#include "LibSystem.h"

struct source {
    const char *text; // NULL to read from the stream
    FILE *stream;
    size_t count;
};

static int next(struct source *source) {
    int c;
    if (source->stream) {
        c = fgetc(source->stream);
    } else {
        c = *source->text ? (unsigned char)*source->text++ : EOF;
    }
    if (c != EOF) source->count++;
    return c;
}

static void put_back(struct source *source, int c) {
    if (c == EOF) return;
    source->count--;
    if (source->stream) {
        ungetc(c, source->stream);
    } else {
        source->text--;
    }
}

static int skip_space(struct source *source) {
    int c;
    while (isspace(c = next(source))) {}
    put_back(source, c);
    return c;
}

// The text of one number while it is read.
struct token {
    char text[512];
    int size, limit;
    struct source *source;
};

// Take the next character if it is in `set`, in either case.
static int accept(struct token *token, const char *set) {
    if (token->size >= token->limit) return 0;
    int c = next(token->source);
    if (c == EOF || !strchr(set, tolower(c)) || c == 0) {
        put_back(token->source, c);
        return 0;
    }
    token->text[token->size++] = (char)c;
    return 1;
}

static int accept_all(struct token *token, const char *set) {
    int count = 0;
    while (accept(token, set)) count++;
    return count;
}

// Drop the last character again.
static void take_back(struct token *token) {
    put_back(token->source, (unsigned char)token->text[--token->size]);
}

#define DIGITS "0123456789"
#define HEX_DIGITS "0123456789abcdef"

static int read_integer(struct token *token, int base) {
    accept(token, "+-");
    const char *digits = base == 8 ? "01234567" : base == 16 ? HEX_DIGITS : DIGITS;
    int count = 0;
    if ((base == 0 || base == 16) && accept(token, "0")) {
        count = 1;
        if (accept(token, "x")) {
            if (accept(token, HEX_DIGITS)) {
                digits = HEX_DIGITS;
            } else {
                take_back(token);
                return 1;
            }
        } else if (base == 0) {
            digits = "01234567";
        }
    }
    return accept_all(token, digits) + count > 0;
}

static int accept_word(struct token *token, const char *word) {
    for (char set[2] = {0}; *word; word++) {
        set[0] = *word;
        if (!accept(token, set)) return 0;
    }
    return 1;
}

static int read_real(struct token *token) {
    accept(token, "+-");
    if (accept(token, "i")) {
        if (!accept_word(token, "nf")) return 0;
        return accept(token, "i") ? accept_word(token, "nity") : 1;
    }
    if (accept(token, "n")) return accept_word(token, "an");
    const char *digits = DIGITS, *exponent = "e";
    int count = 0;
    if (accept(token, "0")) {
        count = 1;
        if (accept(token, "x")) {
            digits = HEX_DIGITS;
            exponent = "p";
            count = 0;
        }
    }
    count += accept_all(token, digits);
    if (accept(token, ".")) count += accept_all(token, digits);
    if (!count) return 0;
    if (accept(token, exponent)) {
        int sign = accept(token, "+-");
        if (!accept_all(token, DIGITS)) { // "1e" is the number 1
            if (sign) take_back(token);
            take_back(token);
        }
    }
    return 1;
}

enum length { CHAR, SHORT, INT, LONG };

static void store(void *result, enum length length, uint64_t value) {
    switch (length) {
    case CHAR: *(uint8_t *)result = (uint8_t)value; break;
    case SHORT: *(uint16_t *)result = (uint16_t)value; break;
    case INT: *(uint32_t *)result = (uint32_t)value; break;
    case LONG: *(uint64_t *)result = value; break;
    }
}

// Read a set such as "[^a-z]" after its bracket. Returns the end of it.
static const char *read_set(const char *pattern, unsigned char members[256]) {
    int include = 1;
    if (*pattern == '^') {
        include = 0;
        pattern++;
    }
    memset(members, !include, 256);
    const char *start = pattern;
    for (; *pattern && (*pattern != ']' || pattern == start); pattern++) {
        unsigned char first = (unsigned char)*pattern, last = first;
        if (pattern[1] == '-' && pattern[2] && pattern[2] != ']' &&
            (unsigned char)pattern[2] >= first) {
            last = (unsigned char)pattern[2];
            pattern += 2;
        }
        for (int c = first; c <= last; c++) members[c] = (unsigned char)include;
    }
    return *pattern ? pattern + 1 : pattern;
}

static int scan(struct source *source, const char *pattern, va_list start) {
    va_list arguments;
    va_copy(arguments, start);
    int stored = 0, ended = 0;
    while (*pattern) {
        if (isspace((unsigned char)*pattern)) {
            skip_space(source);
            pattern++;
            continue;
        }
        if (*pattern != '%' || pattern[1] == '%') {
            if (*pattern == '%') {
                skip_space(source);
                pattern++;
            }
            int c = next(source);
            if (c != (unsigned char)*pattern++) {
                put_back(source, c);
                ended = c == EOF;
                break;
            }
            continue;
        }

        pattern++;
        int skip = *pattern == '*';
        if (skip) pattern++;
        long width = 0;
        while (isdigit((unsigned char)*pattern)) {
            if (width < INT_MAX) width = width * 10 + (*pattern - '0');
            pattern++;
        }
        enum length length = INT;
        int wide = 0, is_long = 0;
        switch (*pattern) {
        case 'h':
            length = *++pattern == 'h' ? CHAR : SHORT;
            if (length == CHAR) pattern++;
            break;
        case 'l':
            length = LONG;
            is_long = 1;
            if (*++pattern == 'l') {
                pattern++;
            } else {
                wide = 1;
            }
            break;
        case 'L':
            is_long = 1;
            __attribute__((fallthrough));
        case 'j':
        case 'q':
        case 't':
        case 'z':
            length = LONG;
            pattern++;
            break;
        }

        char conversion = *pattern;
        if (conversion) pattern++;
        unsigned char members[256];
        if (conversion == '[') pattern = read_set(pattern, members);
        if (conversion == 'n') {
            if (!skip) store(va_arg(arguments, void *), length, source->count);
            continue;
        }
        if (conversion != 'c' && conversion != '[') skip_space(source);
        int c = next(source);
        put_back(source, c);
        if (c == EOF) {
            ended = 1;
            break;
        }

        struct token token = {.source = source, .limit = sizeof token.text - 1};
        if (width && width < token.limit) token.limit = (int)width;
        int base = 10;
        switch (conversion) {
        case 'i': base = 0; break;
        case 'o': base = 8; break;
        case 'x':
        case 'X':
        case 'p': base = 16; break;
        }
        switch (conversion) {
        case 'd':
        case 'i':
        case 'u':
        case 'o':
        case 'x':
        case 'X':
        case 'p': {
            if (!read_integer(&token, base)) goto done;
            token.text[token.size] = 0;
            int is_signed = conversion == 'd' || conversion == 'i';
            uint64_t value = is_signed ? (uint64_t)strtol(token.text, NULL, base)
                                       : strtoul(token.text, NULL, base);
            if (skip) continue;
            store(va_arg(arguments, void *), conversion == 'p' ? LONG : length, value);
            break;
        }
        case 'e':
        case 'E':
        case 'f':
        case 'F':
        case 'g':
        case 'G':
        case 'a':
        case 'A':
            if (!read_real(&token)) goto done;
            token.text[token.size] = 0;
            if (skip) continue;
            if (is_long) {
                *va_arg(arguments, double *) = strtod(token.text, NULL);
            } else {
                *va_arg(arguments, float *) = strtof(token.text, NULL);
            }
            break;
        case 'c':
        case 's':
        case '[': {
            if (wide) goto done;
            char *text = skip ? NULL : va_arg(arguments, char *);
            long limit = width ? width : conversion == 'c' ? 1 : LONG_MAX;
            long size = 0;
            for (; size < limit; size++) {
                c = next(source);
                if (c == EOF || (conversion == 's' && isspace(c)) ||
                    (conversion == '[' && !members[c])) {
                    put_back(source, c);
                    break;
                }
                if (text) text[size] = (char)c;
            }
            if (size == 0) goto done;
            if (conversion == 'c' && size < limit) {
                ended = 1;
                goto done;
            }
            if (skip) continue;
            if (conversion != 'c') text[size] = 0;
            break;
        }
        default:
            goto done;
        }
        stored++;
    }
done:
    va_end(arguments);
    return stored == 0 && ended ? EOF : stored;
}

EXPORT int vsscanf(const char *restrict text, const char *restrict pattern, va_list arguments) {
    struct source source = {.text = text};
    return scan(&source, pattern, arguments);
}
EXPORT int vfscanf(FILE *restrict stream, const char *restrict pattern, va_list arguments) {
    struct source source = {.stream = stream};
    flockfile(stream);
    int stored = scan(&source, pattern, arguments);
    funlockfile(stream);
    return stored;
}
EXPORT int vscanf(const char *restrict pattern, va_list arguments) {
    return vfscanf(__stdinp, pattern, arguments);
}

EXPORT int sscanf(const char *restrict text, const char *restrict pattern, ...)
    VARIADIC(pattern, vsscanf(text, pattern, arguments))
EXPORT int fscanf(FILE *restrict stream, const char *restrict pattern, ...)
    VARIADIC(pattern, vfscanf(stream, pattern, arguments))
EXPORT int scanf(const char *restrict pattern, ...)
    VARIADIC(pattern, vscanf(pattern, arguments))
