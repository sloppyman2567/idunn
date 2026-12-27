// Wide characters in the C locale, where each byte is one character.
#include "LibSystem.h"

#define INVALID ((size_t)-1)

EXPORT size_t mbrtowc(int *restrict wide, const char *restrict text, size_t size, void *state) {
    (void)state;
    if (!text) return 0;
    if (!size) return (size_t)-2;
    if (wide) *wide = (unsigned char)*text;
    return *text != 0;
}
EXPORT int mbtowc(int *restrict wide, const char *restrict text, size_t size) {
    return text ? size ? (int)mbrtowc(wide, text, size, NULL) : -1 : 0;
}
EXPORT size_t mbrlen(const char *restrict text, size_t size, void *state) {
    return mbrtowc(NULL, text, size, state);
}
EXPORT int mblen(const char *text, size_t size) { return mbtowc(NULL, text, size); }
EXPORT int mbsinit(const void *state) {
    (void)state;
    return 1;
}
EXPORT size_t wcrtomb(char *restrict text, int wide, void *state) {
    (void)state;
    if (!text) return 1;
    if (wide < 0 || wide > 255) {
        errno = EILSEQ;
        return INVALID;
    }
    *text = (char)wide;
    return 1;
}
EXPORT int wctomb(char *text, int wide) { return text ? (int)wcrtomb(text, wide, NULL) : 0; }

EXPORT size_t mbstowcs(int *restrict wide, const char *restrict text, size_t count) {
    size_t i = 0;
    if (!wide) return strlen(text);
    for (; i < count && (wide[i] = (unsigned char)text[i]); i++) {}
    return i;
}
EXPORT size_t mbsrtowcs(int *restrict wide, const char **restrict text, size_t count,
                        void *restrict state) {
    (void)state;
    size_t size = mbstowcs(wide, *text, count);
    if (wide) *text = size < count ? NULL : *text + size;
    return size;
}
EXPORT size_t wcstombs(char *restrict text, const int *restrict wide, size_t size) {
    size_t i = 0;
    for (; !text || i < size; i++) {
        if (wide[i] < 0 || wide[i] > 255) {
            errno = EILSEQ;
            return INVALID;
        }
        if (text) text[i] = (char)wide[i];
        if (!wide[i]) break;
    }
    return i;
}
EXPORT size_t wcsrtombs(char *restrict text, const int **restrict wide, size_t size,
                        void *restrict state) {
    (void)state;
    size_t written = wcstombs(text, *wide, size);
    if (text && written != INVALID) *wide = written < size ? NULL : *wide + written;
    return written;
}
EXPORT int btowc(int byte) { return byte >= 0 && byte < 256 ? byte : EOF; }
EXPORT int wctob(int wide) { return btowc(wide); }

// The largest size of a character, as a variable and as a function.
EXPORT int __mb_cur_max = 1;
EXPORT int ___mb_cur_max(void) { return 1; }
EXPORT int ___mb_cur_max_l(void *locale) {
    (void)locale;
    return 1;
}

EXPORT int *wmemcpy(int *restrict to, const int *restrict from, size_t count) {
    return memcpy(to, from, count * sizeof *to);
}
EXPORT int *wmemmove(int *to, const int *from, size_t count) {
    return memmove(to, from, count * sizeof *to);
}
EXPORT int *wmemchr(const int *text, int wide, size_t count) {
    for (; count; text++, count--) {
        if (*text == wide) return (int *)text;
    }
    return NULL;
}
EXPORT int *wcschr(const int *text, int wide) {
    for (;; text++) {
        if (*text == wide) return (int *)text;
        if (!*text) return NULL;
    }
}
EXPORT int *wcscpy(int *restrict to, const int *restrict from) {
    for (size_t i = 0; (to[i] = from[i]); i++) {}
    return to;
}
EXPORT size_t wcslen(const int *text) {
    size_t size = 0;
    while (text[size]) size++;
    return size;
}

// The columns that a terminal uses.
EXPORT int wcwidth(int wide) { return wide == 0 ? 0 : wide >= 32 && wide < 127 ? 1 : -1; }
EXPORT int wcswidth(const int *text, size_t count) {
    int columns = 0;
    for (size_t i = 0; i < count && text[i]; i++) {
        int width = wcwidth(text[i]);
        if (width < 0) return -1;
        columns += width;
    }
    return columns;
}
EXPORT int *wcscat(int *restrict to, const int *restrict from) {
    wcscpy(to + wcslen(to), from);
    return to;
}

static int compare_wide(const int *left, const int *right, size_t count) {
    for (; count; left++, right++, count--) {
        int a = *left < 128 ? tolower(*left) : *left, b = *right < 128 ? tolower(*right) : *right;
        if (a != b || !a) return a - b;
    }
    return 0;
}
EXPORT int wcsncasecmp(const int *left, const int *right, size_t count) {
    return compare_wide(left, right, count);
}
EXPORT int wcscasecmp(const int *left, const int *right) {
    return compare_wide(left, right, SIZE_MAX);
}
