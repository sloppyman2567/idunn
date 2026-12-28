#pragma once
#include <_types.h>
#define EXIT_FAILURE 1
#define EXIT_SUCCESS 0
#define RAND_MAX 0x7fffffff
#define MB_CUR_MAX __mb_cur_max
#define MB_CUR_MAX_L(locale) ___mb_cur_max_l(locale)
typedef struct {
    int quot, rem;
} div_t;
typedef struct {
    long quot, rem;
} ldiv_t;
typedef struct {
    long long quot, rem;
} lldiv_t;
__BEGIN_DECLS
extern int __mb_cur_max;
int ___mb_cur_max_l(locale_t locale);
__attribute__((noreturn)) void abort(void), exit(int status), _Exit(int status), quick_exit(int status);
int atexit(void (*function)(void)), at_quick_exit(void (*function)(void));
void *malloc(size_t size), *calloc(size_t count, size_t size), *realloc(void *memory, size_t size);
void *aligned_alloc(size_t alignment, size_t size), free(void *memory);
int posix_memalign(void **result, size_t alignment, size_t size);
int abs(int value);
long labs(long value);
long long llabs(long long value);
div_t div(int value, int by);
ldiv_t ldiv(long value, long by);
lldiv_t lldiv(long long value, long long by);
int atoi(const char *text);
long atol(const char *text);
long long atoll(const char *text);
double atof(const char *text);
double strtod(const char *text, char **end);
float strtof(const char *text, char **end);
long double strtold(const char *text, char **end);
long strtol(const char *text, char **end, int base);
long long strtoll(const char *text, char **end, int base);
unsigned long strtoul(const char *text, char **end, int base);
unsigned long long strtoull(const char *text, char **end, int base);
double strtod_l(const char *text, char **end, locale_t locale);
float strtof_l(const char *text, char **end, locale_t locale);
long double strtold_l(const char *text, char **end, locale_t locale);
int rand(void);
void srand(unsigned seed);
uint32_t arc4random(void);
char *getenv(const char *name);
char *realpath(const char *path, char *result) __asm__("_realpath$DARWIN_EXTSN");
int system(const char *command);
void *bsearch(const void *key, const void *data, size_t count, size_t size,
              int (*compare)(const void *, const void *));
void qsort(void *data, size_t count, size_t size, int (*compare)(const void *, const void *));
int mblen(const char *text, size_t size), mbtowc(wchar_t *wide, const char *text, size_t size);
int wctomb(char *text, wchar_t wide);
size_t mbstowcs(wchar_t *wide, const char *text, size_t count);
size_t wcstombs(char *text, const wchar_t *wide, size_t size);
__END_DECLS
