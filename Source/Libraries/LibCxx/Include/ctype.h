#pragma once
#include <_types.h>
// The classes in the table of characters, which are also the wctype_t.
#define _CTYPE_A 0x100L
#define _CTYPE_C 0x200L
#define _CTYPE_D 0x400L
#define _CTYPE_G 0x800L
#define _CTYPE_L 0x1000L
#define _CTYPE_P 0x2000L
#define _CTYPE_S 0x4000L
#define _CTYPE_U 0x8000L
#define _CTYPE_X 0x10000L
#define _CTYPE_B 0x20000L
#define _CTYPE_R 0x40000L

typedef struct {
    int __min, __max, __map;
    uint32_t *__types;
} _RuneEntry;
typedef struct {
    int __nranges;
    _RuneEntry *__ranges;
} _RuneRange;
typedef struct {
    char __magic[8], __encoding[32];
    void *__sgetrune, *__sputrune;
    int __invalid_rune;
    uint32_t __runetype[256];
    int __maplower[256], __mapupper[256];
    _RuneRange __runetype_ext, __maplower_ext, __mapupper_ext;
    void *__variable;
    int __variable_len, __ncharclasses;
    void *__charclasses;
} _RuneLocale;

__BEGIN_DECLS
extern _RuneLocale _DefaultRuneLocale;
int __maskrune(int c, unsigned long classes), __maskrune_l(int c, unsigned long classes, locale_t locale);
int __tolower(int c), __toupper(int c), ___tolower_l(int c, locale_t locale), ___toupper_l(int c, locale_t locale);

#define __INLINE static inline __attribute__((__always_inline__, __unused__))
__INLINE int __istype(int c, unsigned long classes) {
    return !!(c >= 0 && c < 128 ? (int)(_DefaultRuneLocale.__runetype[c] & classes) : __maskrune(c, classes));
}
#define __CLASS(name, classes)                                                                                         \
    __INLINE int is##name(int c) { return __istype(c, classes); }
__CLASS(alnum, _CTYPE_A | _CTYPE_D)
__CLASS(alpha, _CTYPE_A)
__CLASS(blank, _CTYPE_B)
__CLASS(cntrl, _CTYPE_C)
__CLASS(digit, _CTYPE_D)
__CLASS(graph, _CTYPE_G)
__CLASS(lower, _CTYPE_L)
__CLASS(print, _CTYPE_R)
__CLASS(punct, _CTYPE_P)
__CLASS(space, _CTYPE_S)
__CLASS(upper, _CTYPE_U)
__CLASS(xdigit, _CTYPE_X)
#undef __CLASS
__INLINE int tolower(int c) { return __tolower(c); }
__INLINE int toupper(int c) { return __toupper(c); }
__INLINE int tolower_l(int c, locale_t locale) { return ___tolower_l(c, locale); }
__INLINE int toupper_l(int c, locale_t locale) { return ___toupper_l(c, locale); }
__END_DECLS
