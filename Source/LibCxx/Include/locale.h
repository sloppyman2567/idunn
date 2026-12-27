#pragma once
#include <_types.h>
#define LC_ALL 0
#define LC_COLLATE 1
#define LC_CTYPE 2
#define LC_MONETARY 3
#define LC_NUMERIC 4
#define LC_TIME 5
#define LC_MESSAGES 6
#define LC_COLLATE_MASK 1
#define LC_CTYPE_MASK 2
#define LC_MESSAGES_MASK 4
#define LC_MONETARY_MASK 8
#define LC_NUMERIC_MASK 16
#define LC_TIME_MASK 32
#define LC_ALL_MASK 63
__BEGIN_DECLS
char *setlocale(int category, const char *name);
struct lconv *localeconv(void), *localeconv_l(locale_t locale);
locale_t newlocale(int mask, const char *name, locale_t base), uselocale(locale_t locale);
int freelocale(locale_t locale);
__END_DECLS
