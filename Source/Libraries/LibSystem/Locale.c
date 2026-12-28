// Functions that take a locale. There is only the C locale, so each one is the
// function without it. libc++ uses these for its streams.
#include "LibSystem.h"

struct tm;
int __maskrune(int c, unsigned long classes), ___tolower(int c), ___toupper(int c);
struct lconv *localeconv(void);
char *nl_langinfo(int item);
int strcoll(const char *left, const char *right);
int strcasecmp(const char *left, const char *right);
int strncasecmp(const char *left, const char *right, size_t limit);
long double strtold(const char *restrict text, char **restrict end);
long long strtoll(const char *restrict text, char **restrict end, int base);
unsigned long long strtoull(const char *restrict text, char **restrict end, int base);
size_t strftime(char *restrict text, size_t size, const char *restrict pattern,
                const struct tm *restrict date);
int vasprintf(char **restrict result, const char *restrict pattern, va_list arguments);
int vsnprintf(char *restrict text, size_t size, const char *restrict pattern, va_list arguments);
int vsscanf(const char *restrict text, const char *restrict pattern, va_list arguments);
int btowc(int byte), wctob(int wide);
int mbtowc(int *restrict wide, const char *restrict text, size_t size);
size_t mbrlen(const char *restrict text, size_t size, void *state);
size_t mbrtowc(int *restrict wide, const char *restrict text, size_t size, void *state);
size_t wcrtomb(char *restrict text, int wide, void *state);
size_t mbsrtowcs(int *restrict wide, const char **restrict text, size_t count, void *restrict state);
size_t mbsnrtowcs(int *restrict wide, const char **restrict text, size_t size, size_t count,
                  void *restrict state);
size_t wcsnrtombs(char *restrict text, const int **restrict wide, size_t count, size_t size,
                  void *restrict state);
int wcscoll(const int *left, const int *right);
size_t wcsxfrm(int *restrict to, const int *restrict from, size_t size);

#define UNUSED __attribute__((unused)) void *locale
#define WITH1(type, name, A)                                                                       \
    EXPORT type name##_l(A a, UNUSED) { return name(a); }
#define WITH2(type, name, A, B)                                                                    \
    EXPORT type name##_l(A a, B b, UNUSED) { return name(a, b); }
#define WITH3(type, name, A, B, C)                                                                 \
    EXPORT type name##_l(A a, B b, C c, UNUSED) { return name(a, b, c); }
#define WITH4(type, name, A, B, C, D)                                                              \
    EXPORT type name##_l(A a, B b, C c, D d, UNUSED) { return name(a, b, c, d); }
#define WITH5(type, name, A, B, C, D, E)                                                           \
    EXPORT type name##_l(A a, B b, C c, D d, E e, UNUSED) { return name(a, b, c, d, e); }

WITH2(int, __maskrune, int, unsigned long)
WITH1(int, ___tolower, int)
WITH1(int, ___toupper, int)
WITH1(char *, nl_langinfo, int)
WITH2(int, strcoll, const char *, const char *)
WITH2(int, strcasecmp, const char *, const char *)
WITH3(int, strncasecmp, const char *, const char *, size_t)
WITH2(float, strtof, const char *, char **)
WITH2(double, strtod, const char *, char **)
WITH2(long double, strtold, const char *, char **)
WITH3(long, strtol, const char *, char **, int)
WITH3(long long, strtoll, const char *, char **, int)
WITH3(unsigned long, strtoul, const char *, char **, int)
WITH3(unsigned long long, strtoull, const char *, char **, int)
WITH4(size_t, strftime, char *, size_t, const char *, const struct tm *)
WITH1(int, btowc, int)
WITH1(int, wctob, int)
WITH3(int, mbtowc, int *, const char *, size_t)
WITH3(size_t, mbrlen, const char *, size_t, void *)
WITH4(size_t, mbrtowc, int *, const char *, size_t, void *)
WITH3(size_t, wcrtomb, char *, int, void *)
WITH4(size_t, mbsrtowcs, int *, const char **, size_t, void *)
WITH5(size_t, mbsnrtowcs, int *, const char **, size_t, size_t, void *)
WITH5(size_t, wcsnrtombs, char *, const int **, size_t, size_t, void *)
WITH2(int, wcscoll, const int *, const int *)
WITH3(size_t, wcsxfrm, int *, const int *, size_t)

EXPORT struct lconv *localeconv_l(UNUSED) { return localeconv(); }

EXPORT int vsnprintf_l(char *restrict text, size_t size, UNUSED, const char *restrict pattern,
                       va_list arguments) {
    return vsnprintf(text, size, pattern, arguments);
}
EXPORT int snprintf_l(char *restrict text, size_t size, UNUSED, const char *restrict pattern, ...)
    VARIADIC(pattern, vsnprintf(text, size, pattern, arguments))
EXPORT int asprintf_l(char **restrict text, UNUSED, const char *restrict pattern, ...)
    VARIADIC(pattern, vasprintf(text, pattern, arguments))
EXPORT int sscanf_l(const char *restrict text, UNUSED, const char *restrict pattern, ...)
    VARIADIC(pattern, vsscanf(text, pattern, arguments))

// Text in the order of the locale: this one compares bytes, so the key for a
// text is the text itself.
EXPORT size_t strxfrm(char *restrict to, const char *restrict from, size_t size) {
    size_t length = strlen(from);
    if (size > length) memcpy(to, from, length + 1);
    return length;
}
WITH3(size_t, strxfrm, char *, const char *, size_t)

// Catalogs of messages (nl_types.h). There are none, so programs show the text
// that they bring themselves.
EXPORT void *catopen(const char *name, int flags) {
    (void)name;
    (void)flags;
    errno = ENOENT;
    return (void *)-1;
}
EXPORT char *catgets(void *catalog, int set, int message, const char *text) {
    (void)catalog;
    (void)set;
    (void)message;
    return (char *)text;
}
EXPORT int catclose(void *catalog) {
    (void)catalog;
    errno = EBADF;
    return -1;
}
