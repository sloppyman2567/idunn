#pragma once
#include <ctype.h>
#define WEOF ((wint_t)-1)
__BEGIN_DECLS
wctype_t wctype(const char *name);
wctrans_t wctrans(const char *name);
wint_t towctrans(wint_t c, wctrans_t mapping);
// Each class for all characters, and in a locale.
__INLINE int iswctype(wint_t c, wctype_t type) { return __istype(c, type); }
__INLINE int iswctype_l(wint_t c, wctype_t type, locale_t locale) { return !!__maskrune_l(c, type, locale); }
#define __CLASS(name, classes)                                                                                         \
    __INLINE int isw##name(wint_t c) { return __istype(c, classes); }                                                  \
    __INLINE int isw##name##_l(wint_t c, locale_t locale) { return !!__maskrune_l(c, classes, locale); }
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
__INLINE wint_t towlower(wint_t c) { return __tolower(c); }
__INLINE wint_t towupper(wint_t c) { return __toupper(c); }
__INLINE wint_t towlower_l(wint_t c, locale_t locale) { return ___tolower_l(c, locale); }
__INLINE wint_t towupper_l(wint_t c, locale_t locale) { return ___toupper_l(c, locale); }
__END_DECLS
