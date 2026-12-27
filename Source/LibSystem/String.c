// NUL-terminated strings.
#include "LibSystem.h"

EXPORT size_t strlen(const char *text) {
    const char *end = text;
    for (; (uintptr_t)end % 8; end++) {
        if (!*end) return (size_t)(end - text);
    }
    // An aligned word never crosses into a page the string does not reach.
    const uint64_t ones = 0x0101010101010101, highs = 0x8080808080808080;
    for (;; end += 8) {
        uint64_t word;
        __builtin_memcpy(&word, end, sizeof word);
        uint64_t zeros = (word - ones) & ~word & highs;
        if (zeros) return (size_t)(end - text) + (size_t)__builtin_ctzll(zeros) / 8;
    }
}

EXPORT size_t strnlen(const char *text, size_t limit) {
    const char *end = memchr(text, 0, limit);
    return end ? (size_t)(end - text) : limit;
}

EXPORT char *stpcpy(char *restrict to, const char *restrict from) {
    size_t size = strlen(from);
    memcpy(to, from, size + 1);
    return to + size;
}

EXPORT char *strcpy(char *restrict to, const char *restrict from) {
    stpcpy(to, from);
    return to;
}

EXPORT char *stpncpy(char *restrict to, const char *restrict from, size_t limit) {
    size_t size = strnlen(from, limit);
    memcpy(to, from, size);
    memset(to + size, 0, limit - size);
    return to + size;
}

EXPORT char *strncpy(char *restrict to, const char *restrict from, size_t limit) {
    stpncpy(to, from, limit);
    return to;
}

EXPORT char *strcat(char *restrict to, const char *restrict from) {
    strcpy(to + strlen(to), from);
    return to;
}

EXPORT char *strncat(char *restrict to, const char *restrict from, size_t limit) {
    size_t size = strnlen(from, limit);
    char *end = to + strlen(to);
    memcpy(end, from, size);
    end[size] = 0;
    return to;
}

EXPORT size_t strlcpy(char *restrict to, const char *restrict from, size_t size) {
    size_t length = strlen(from);
    if (size) {
        size_t count = length < size ? length : size - 1;
        memcpy(to, from, count);
        to[count] = 0;
    }
    return length;
}

EXPORT size_t strlcat(char *restrict to, const char *restrict from, size_t size) {
    size_t start = strnlen(to, size);
    return start + strlcpy(to + start, from, size - start);
}

EXPORT int strncmp(const char *left, const char *right, size_t limit) {
    for (size_t i = 0; i < limit; i++) {
        unsigned char a = (unsigned char)left[i], b = (unsigned char)right[i];
        if (a != b) return a - b;
        if (!a) return 0;
    }
    return 0;
}

EXPORT int strcmp(const char *left, const char *right) { return strncmp(left, right, SIZE_MAX); }

// The C locale is the only one, so characters sort by their value.
EXPORT int strcoll(const char *left, const char *right) { return strcmp(left, right); }

EXPORT int strncasecmp(const char *left, const char *right, size_t limit) {
    for (size_t i = 0; i < limit; i++) {
        int a = tolower((unsigned char)left[i]), b = tolower((unsigned char)right[i]);
        if (a != b) return a - b;
        if (!a) return 0;
    }
    return 0;
}

EXPORT int strcasecmp(const char *left, const char *right) {
    return strncasecmp(left, right, SIZE_MAX);
}

EXPORT char *strchr(const char *text, int value) {
    return memchr(text, value, strlen(text) + 1);
}

EXPORT char *strrchr(const char *text, int value) {
    for (size_t i = strlen(text) + 1; i-- > 0;) {
        if (text[i] == (char)value) return (char *)(text + i);
    }
    return NULL;
}

EXPORT char *strnstr(const char *text, const char *part, size_t limit) {
    size_t size = strlen(part);
    for (size_t left = strnlen(text, limit); left >= size; left--, text++) {
        if (memcmp(text, part, size) == 0) return (char *)text;
    }
    return NULL;
}

EXPORT char *strstr(const char *text, const char *part) { return strnstr(text, part, SIZE_MAX); }

EXPORT char *strcasestr(const char *text, const char *part) {
    size_t size = strlen(part);
    for (size_t left = strlen(text) + 1; left > size; left--, text++) {
        if (strncasecmp(text, part, size) == 0) return (char *)text;
    }
    return NULL;
}

// Length of the start of `text` whose characters are (or are not) in `set`.
static size_t span(const char *text, const char *set, int in_set) {
    size_t length = 0;
    while (text[length] && (strchr(set, text[length]) != NULL) == in_set) length++;
    return length;
}
EXPORT size_t strspn(const char *text, const char *set) { return span(text, set, 1); }
EXPORT size_t strcspn(const char *text, const char *set) { return span(text, set, 0); }

EXPORT char *strpbrk(const char *text, const char *set) {
    text += strcspn(text, set);
    return *text ? (char *)text : NULL;
}

EXPORT char *strsep(char **next, const char *separators) {
    char *token = *next;
    if (!token) return NULL;
    char *end = token + strcspn(token, separators);
    *next = *end ? end + 1 : NULL;
    *end = 0;
    return token;
}

EXPORT char *strtok_r(char *restrict text, const char *restrict separators, char **restrict next) {
    if (text) *next = text;
    if (!*next) return NULL;
    *next += strspn(*next, separators);
    if (!**next) {
        *next = NULL;
        return NULL;
    }
    return strsep(next, separators);
}

EXPORT char *strtok(char *restrict text, const char *restrict separators) {
    static char *next;
    return strtok_r(text, separators, &next);
}

EXPORT char *strndup(const char *text, size_t limit) {
    size_t size = strnlen(text, limit);
    char *copy = malloc(size + 1);
    if (!copy) return NULL;
    memcpy(copy, text, size);
    copy[size] = 0;
    return copy;
}

EXPORT char *strdup(const char *text) { return strndup(text, SIZE_MAX); }

// The checked forms, see Memory.c.
static void check(size_t needed, size_t available) {
    if (needed > available) abort();
}
EXPORT char *__strcpy_chk(char *to, const char *from, size_t available) {
    check(strlen(from) + 1, available);
    return strcpy(to, from);
}
EXPORT char *__stpcpy_chk(char *to, const char *from, size_t available) {
    check(strlen(from) + 1, available);
    return stpcpy(to, from);
}
EXPORT char *__strncpy_chk(char *to, const char *from, size_t limit, size_t available) {
    check(limit, available);
    return strncpy(to, from, limit);
}
EXPORT char *__stpncpy_chk(char *to, const char *from, size_t limit, size_t available) {
    check(limit, available);
    return stpncpy(to, from, limit);
}
EXPORT char *__strcat_chk(char *to, const char *from, size_t available) {
    check(strlen(to) + strlen(from) + 1, available);
    return strcat(to, from);
}
EXPORT char *__strncat_chk(char *to, const char *from, size_t limit, size_t available) {
    check(strlen(to) + strnlen(from, limit) + 1, available);
    return strncat(to, from, limit);
}
EXPORT size_t __strlcpy_chk(char *to, const char *from, size_t size, size_t available) {
    check(size, available);
    return strlcpy(to, from, size);
}
EXPORT size_t __strlcat_chk(char *to, const char *from, size_t size, size_t available) {
    check(size, available);
    return strlcat(to, from, size);
}
