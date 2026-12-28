#pragma once
#include <_types.h>
typedef struct {
    unsigned long long __fpsr, __fpcr;
} fenv_t;
typedef unsigned short fexcept_t;
#define FE_INVALID 1
#define FE_DIVBYZERO 2
#define FE_OVERFLOW 4
#define FE_UNDERFLOW 8
#define FE_INEXACT 16
#define FE_ALL_EXCEPT 31
#define FE_TONEAREST 0
#define FE_UPWARD 0x400000
#define FE_DOWNWARD 0x800000
#define FE_TOWARDZERO 0xc00000
__BEGIN_DECLS
extern const fenv_t _FE_DFL_ENV;
int feclearexcept(int exceptions), feraiseexcept(int exceptions), fetestexcept(int exceptions);
int fegetexceptflag(fexcept_t *flags, int exceptions), fesetexceptflag(const fexcept_t *flags, int exceptions);
int fegetround(void), fesetround(int mode);
int fegetenv(fenv_t *state), fesetenv(const fenv_t *state), feholdexcept(fenv_t *state), feupdateenv(const fenv_t *state);
__END_DECLS
#define FE_DFL_ENV (&_FE_DFL_ENV)
