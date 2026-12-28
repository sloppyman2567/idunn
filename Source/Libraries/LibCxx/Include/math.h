#pragma once
#include <_types.h>
#define HUGE_VAL __builtin_huge_val()
#define HUGE_VALF __builtin_huge_valf()
#define HUGE_VALL __builtin_huge_vall()
#define INFINITY HUGE_VALF
#define NAN __builtin_nanf("0x7fc00000")
#define FP_NAN 1
#define FP_INFINITE 2
#define FP_ZERO 3
#define FP_NORMAL 4
#define FP_SUBNORMAL 5
#define FP_ILOGB0 (-2147483647 - 1)
#define FP_ILOGBNAN (-2147483647 - 1)
#define MATH_ERRNO 1
#define MATH_ERREXCEPT 2
#define math_errhandling MATH_ERREXCEPT
// In C++ these are functions of libc++.
#ifndef __cplusplus
#define isnan(x) __builtin_isnan(x)
#define isinf(x) __builtin_isinf(x)
#define signbit(x) __builtin_signbit(x)
#endif
typedef float float_t;
typedef double double_t;

#define ONE(name)                                                                                                      \
    double name(double x);                                                                                             \
    float name##f(float x);                                                                                            \
    long double name##l(long double x);
#define TWO(name)                                                                                                      \
    double name(double x, double y);                                                                                   \
    float name##f(float x, float y);                                                                                   \
    long double name##l(long double x, long double y);
#define WHOLE(type, name)                                                                                              \
    type name(double x);                                                                                               \
    type name##f(float x);                                                                                             \
    type name##l(long double x);
__BEGIN_DECLS
ONE(acos) ONE(asin) ONE(atan) ONE(cos) ONE(sin) ONE(tan) ONE(acosh) ONE(asinh) ONE(atanh) ONE(cosh) ONE(sinh)
ONE(tanh) ONE(exp) ONE(exp2) ONE(expm1) ONE(log) ONE(log10) ONE(log1p) ONE(log2) ONE(logb) ONE(cbrt) ONE(fabs)
ONE(sqrt) ONE(erf) ONE(erfc) ONE(lgamma) ONE(tgamma) ONE(ceil) ONE(floor) ONE(nearbyint) ONE(rint) ONE(round)
ONE(trunc)
TWO(atan2) TWO(pow) TWO(hypot) TWO(fmod) TWO(remainder) TWO(copysign) TWO(nextafter) TWO(fdim) TWO(fmax) TWO(fmin)
WHOLE(int, ilogb) WHOLE(long, lrint) WHOLE(long, lround) WHOLE(long long, llrint) WHOLE(long long, llround)
double frexp(double x, int *exponent), ldexp(double x, int exponent), scalbn(double x, int exponent);
float frexpf(float x, int *exponent), ldexpf(float x, int exponent), scalbnf(float x, int exponent);
long double frexpl(long double x, int *exponent), ldexpl(long double x, int exponent), scalbnl(long double x, int exponent);
double scalbln(double x, long exponent), modf(double x, double *whole), nan(const char *text);
float scalblnf(float x, long exponent), modff(float x, float *whole), nanf(const char *text);
long double scalblnl(long double x, long exponent), modfl(long double x, long double *whole), nanl(const char *text);
double fma(double x, double y, double z), remquo(double x, double y, int *quotient), nexttoward(double x, long double y);
float fmaf(float x, float y, float z), remquof(float x, float y, int *quotient), nexttowardf(float x, long double y);
long double fmal(long double x, long double y, long double z), remquol(long double x, long double y, int *quotient);
long double nexttowardl(long double x, long double y);
__END_DECLS
#undef ONE
#undef TWO
#undef WHOLE
