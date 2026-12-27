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
