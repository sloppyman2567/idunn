#pragma once
#include <stdio.h>
#include <wctype.h>
__BEGIN_DECLS
int fwprintf(FILE *stream, const wchar_t *format, ...), fwscanf(FILE *stream, const wchar_t *format, ...);
int swprintf(wchar_t *text, size_t size, const wchar_t *format, ...), wprintf(const wchar_t *format, ...);
int swscanf(const wchar_t *text, const wchar_t *format, ...), wscanf(const wchar_t *format, ...);
int vfwprintf(FILE *stream, const wchar_t *format, va_list arguments);
int vswprintf(wchar_t *text, size_t size, const wchar_t *format, va_list arguments);
int vwprintf(const wchar_t *format, va_list arguments), vwscanf(const wchar_t *format, va_list arguments);
int vfwscanf(FILE *stream, const wchar_t *format, va_list arguments);
int vswscanf(const wchar_t *text, const wchar_t *format, va_list arguments);
wint_t fgetwc(FILE *stream), getwc(FILE *stream), getwchar(void), ungetwc(wint_t c, FILE *stream);
wint_t fputwc(wchar_t c, FILE *stream), putwc(wchar_t c, FILE *stream), putwchar(wchar_t c);
wchar_t *fgetws(wchar_t *text, int size, FILE *stream);
int fputws(const wchar_t *text, FILE *stream), fwide(FILE *stream, int mode);
double wcstod(const wchar_t *text, wchar_t **end);
float wcstof(const wchar_t *text, wchar_t **end);
long double wcstold(const wchar_t *text, wchar_t **end);
long wcstol(const wchar_t *text, wchar_t **end, int base);
long long wcstoll(const wchar_t *text, wchar_t **end, int base);
unsigned long wcstoul(const wchar_t *text, wchar_t **end, int base);
unsigned long long wcstoull(const wchar_t *text, wchar_t **end, int base);
wchar_t *wcscpy(wchar_t *to, const wchar_t *from), *wcsncpy(wchar_t *to, const wchar_t *from, size_t limit);
wchar_t *wcscat(wchar_t *to, const wchar_t *from), *wcsncat(wchar_t *to, const wchar_t *from, size_t limit);
int wcscmp(const wchar_t *left, const wchar_t *right), wcscoll(const wchar_t *left, const wchar_t *right);
int wcsncmp(const wchar_t *left, const wchar_t *right, size_t limit);
size_t wcsxfrm(wchar_t *to, const wchar_t *from, size_t size);
wchar_t *wcschr(const wchar_t *text, wchar_t c), *wcsrchr(const wchar_t *text, wchar_t c);
wchar_t *wcspbrk(const wchar_t *text, const wchar_t *set), *wcsstr(const wchar_t *text, const wchar_t *part);
size_t wcscspn(const wchar_t *text, const wchar_t *set), wcsspn(const wchar_t *text, const wchar_t *set);
size_t wcslen(const wchar_t *text);
wchar_t *wcstok(wchar_t *text, const wchar_t *separators, wchar_t **rest);
wchar_t *wmemchr(const wchar_t *text, wchar_t c, size_t count);
int wmemcmp(const wchar_t *left, const wchar_t *right, size_t count);
wchar_t *wmemcpy(wchar_t *to, const wchar_t *from, size_t count);
wchar_t *wmemmove(wchar_t *to, const wchar_t *from, size_t count);
wchar_t *wmemset(wchar_t *to, wchar_t c, size_t count);
size_t wcsftime(wchar_t *text, size_t size, const wchar_t *format, const struct tm *date);
wint_t btowc(int c);
int wctob(wint_t c), mbsinit(const mbstate_t *state);
size_t mbrlen(const char *text, size_t size, mbstate_t *state);
size_t mbrtowc(wchar_t *wide, const char *text, size_t size, mbstate_t *state);
size_t wcrtomb(char *text, wchar_t wide, mbstate_t *state);
size_t mbsrtowcs(wchar_t *wide, const char **text, size_t count, mbstate_t *state);
size_t wcsrtombs(char *text, const wchar_t **wide, size_t size, mbstate_t *state);
int wcscoll_l(const wchar_t *left, const wchar_t *right, locale_t locale);
size_t wcsxfrm_l(wchar_t *to, const wchar_t *from, size_t size, locale_t locale);
wint_t btowc_l(int c, locale_t locale);
int wctob_l(wint_t c, locale_t locale);
int mbtowc_l(wchar_t *wide, const char *text, size_t size, locale_t locale);
size_t mbrlen_l(const char *text, size_t size, mbstate_t *state, locale_t locale);
size_t mbrtowc_l(wchar_t *wide, const char *text, size_t size, mbstate_t *state, locale_t locale);
size_t wcrtomb_l(char *text, wchar_t wide, mbstate_t *state, locale_t locale);
size_t mbsrtowcs_l(wchar_t *wide, const char **text, size_t count, mbstate_t *state, locale_t locale);
size_t mbsnrtowcs_l(wchar_t *wide, const char **text, size_t size, size_t count, mbstate_t *state, locale_t locale);
size_t wcsnrtombs_l(char *text, const wchar_t **wide, size_t count, size_t size, mbstate_t *state, locale_t locale);
__END_DECLS
