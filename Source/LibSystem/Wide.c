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

// The forms with a limit for the input as well.
EXPORT size_t mbsnrtowcs(int *restrict wide, const char **restrict text, size_t size, size_t count,
                         void *restrict state) {
    (void)state;
    size_t length = strnlen(*text, size), i = 0;
    if (!wide) return length;
    for (; i < length && i < count; i++) wide[i] = (unsigned char)(*text)[i];
    if (i < size && i < count) {
        wide[i] = 0;
        *text = NULL;
    } else {
        *text += i;
    }
    return i;
}
EXPORT size_t wcsnrtombs(char *restrict text, const int **restrict wide, size_t count, size_t size,
                         void *restrict state) {
    (void)state;
    const int *from = *wide;
    for (size_t i = 0;; i++) {
        if (i == count || (text && i == size)) {
            if (text) *wide = from + i;
            return i;
        }
        if (from[i] < 0 || from[i] > 255) {
            if (text) *wide = from + i;
            errno = EILSEQ;
            return INVALID;
        }
        if (text) text[i] = (char)from[i];
        if (!from[i]) {
            if (text) *wide = NULL;
            return i;
        }
    }
}

EXPORT int wmemcmp(const int *left, const int *right, size_t count) {
    for (; count; left++, right++, count--) {
        if (*left != *right) return *left < *right ? -1 : 1;
    }
    return 0;
}
EXPORT int wcscmp(const int *left, const int *right) {
    for (; *left && *left == *right; left++, right++) {}
    return (*left > *right) - (*left < *right);
}
EXPORT int wcscoll(const int *left, const int *right) { return wcscmp(left, right); }
EXPORT int *wcsncpy(int *restrict to, const int *restrict from, size_t count) {
    size_t i = 0;
    for (; i < count && from[i]; i++) to[i] = from[i];
    for (; i < count; i++) to[i] = 0;
    return to;
}
EXPORT int *wcsdup(const int *text) {
    size_t size = (wcslen(text) + 1) * sizeof *text;
    int *copy = malloc(size);
    return copy ? memcpy(copy, text, size) : NULL;
}
EXPORT size_t wcsxfrm(int *restrict to, const int *restrict from, size_t size) {
    size_t length = wcslen(from);
    if (size > length) wmemcpy(to, from, length + 1);
    return length;
}

// ---- Numbers ----

// A copy as bytes of all that a number could be made of, up to the first
// character that is not ASCII. The caller frees it.
static char *narrow(const int *wide) {
    size_t size = 0;
    while (wide[size] > 0 && wide[size] < 128) size++;
    char *text = malloc(size + 1);
    if (!text) return NULL;
    for (size_t i = 0; i < size; i++) text[i] = (char)wide[i];
    text[size] = 0;
    return text;
}
#define NUMBER(type, name, narrow_name, parameters, arguments)                                     \
    EXPORT type name parameters {                                                                  \
        char *text = narrow(wide), *stop = text;                                                   \
        type value = text ? narrow_name arguments : 0;                                             \
        if (end) *end = (int *)wide + (stop - text);                                               \
        free(text);                                                                                \
        return value;                                                                              \
    }
#define REAL(type, name, narrow_name)                                                              \
    NUMBER(type, name, narrow_name, (const int *restrict wide, int **restrict end), (text, &stop))
#define WHOLE(type, name, narrow_name)                                                             \
    NUMBER(type, name, narrow_name, (const int *restrict wide, int **restrict end, int base),      \
           (text, &stop, base))
long double strtold(const char *restrict text, char **restrict end);
long long strtoll(const char *restrict text, char **restrict end, int base);
unsigned long long strtoull(const char *restrict text, char **restrict end, int base);
REAL(float, wcstof, strtof)
REAL(double, wcstod, strtod)
REAL(long double, wcstold, strtold)
WHOLE(long, wcstol, strtol)
WHOLE(long long, wcstoll, strtoll)
WHOLE(unsigned long, wcstoul, strtoul)
WHOLE(unsigned long long, wcstoull, strtoull)

// ---- Output and streams ----

int vasprintf(char **restrict result, const char *restrict pattern, va_list arguments);
// The pattern and the arguments have to be ASCII.
EXPORT int vswprintf(int *restrict text, size_t size, const int *restrict pattern,
                     va_list arguments) {
    char *narrow_pattern = narrow(pattern), *result = NULL;
    int length = -1;
    if (narrow_pattern && !pattern[strlen(narrow_pattern)]) {
        length = vasprintf(&result, narrow_pattern, arguments);
    } else {
        errno = narrow_pattern ? EILSEQ : ENOMEM;
    }
    free(narrow_pattern);
    if (length < 0) return -1;
    size_t copied = 0;
    for (; copied < size && copied <= (size_t)length; copied++) {
        text[copied] = (unsigned char)result[copied];
    }
    free(result);
    if ((size_t)length < size) return length;
    if (size) text[size - 1] = 0;
    errno = EOVERFLOW;
    return -1;
}
EXPORT int swprintf(int *restrict text, size_t size, const int *restrict pattern, ...)
    VARIADIC(pattern, vswprintf(text, size, pattern, arguments))

EXPORT int fgetwc(FILE *stream) { return fgetc(stream); }
EXPORT int getwc(FILE *stream) { return fgetc(stream); }
EXPORT int fputwc(int wide, FILE *stream) {
    if (wide >= 0 && wide <= 255) return fputc(wide, stream);
    errno = EILSEQ;
    return EOF;
}
EXPORT int putwc(int wide, FILE *stream) { return fputwc(wide, stream); }
EXPORT int ungetwc(int wide, FILE *stream) {
    return wide >= 0 && wide <= 255 ? ungetc(wide, stream) : EOF;
}
