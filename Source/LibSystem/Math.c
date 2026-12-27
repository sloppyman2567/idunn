// <math.h>. What takes one instruction or only moves bits is done here. The
// rest is computed by the host's math library: Source/HostMath.rs answers the
// trap. As on macOS, nothing sets errno, and long double is double.
#include "LibSystem.h"

#define NOT_A_NUMBER __builtin_nan("")

enum {
#define ONE(name) HOST_##name,
#define TWO(name) HOST_##name,
#define WHOLE(name) HOST_##name,
#include "Math.def"
#undef ONE
#undef TWO
#undef WHOLE
    HOST_lgamma, // the sign is a second result, so it is not in the list
};

static uint64_t bits_of(double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof bits);
    return bits;
}
static double from_bits(uint64_t bits) {
    double value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static double call_host(long number, uint64_t first, uint64_t second) {
    register uint64_t x0 __asm__("x0") = first;
    register uint64_t x1 __asm__("x1") = second;
    register long x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x4e" : "+r"(x0) : "r"(x1), "r"(x16) : "cc");
    return from_bits(x0);
}

// Every function also exists for float and long double.
#define ONE_NUMBER(name, value)                                                                    \
    EXPORT double name(double x) { return value; }                                                 \
    EXPORT float name##f(float number) {                                                           \
        double x = number;                                                                         \
        return (float)(value);                                                                     \
    }                                                                                              \
    EXPORT long double name##l(long double number) {                                               \
        double x = (double)number;                                                                 \
        return value;                                                                              \
    }
#define TWO_NUMBERS(name, value)                                                                   \
    EXPORT double name(double x, double y) { return value; }                                       \
    EXPORT float name##f(float first, float second) {                                              \
        double x = first, y = second;                                                              \
        return (float)(value);                                                                     \
    }                                                                                              \
    EXPORT long double name##l(long double first, long double second) {                            \
        double x = (double)first, y = (double)second;                                              \
        return value;                                                                              \
    }

#define ONE(name) ONE_NUMBER(name, call_host(HOST_##name, bits_of(x), 0))
#define TWO(name) TWO_NUMBERS(name, call_host(HOST_##name, bits_of(x), bits_of(y)))
#define WHOLE(name)                                                                                \
    EXPORT double name(int n, double x) {                                                          \
        return call_host(HOST_##name, (uint64_t)(long)n, bits_of(x));                              \
    }
#include "Math.def"

ONE_NUMBER(ceil, __builtin_ceil(x))
ONE_NUMBER(floor, __builtin_floor(x))
ONE_NUMBER(trunc, __builtin_trunc(x))
ONE_NUMBER(round, __builtin_round(x))
ONE_NUMBER(rint, __builtin_rint(x))
ONE_NUMBER(nearbyint, __builtin_nearbyint(x))
ONE_NUMBER(sqrt, __builtin_sqrt(x))
ONE_NUMBER(fabs, __builtin_fabs(x))
TWO_NUMBERS(fmin, __builtin_fmin(x, y))
TWO_NUMBERS(fmax, __builtin_fmax(x, y))
TWO_NUMBERS(copysign, __builtin_copysign(x, y))
TWO_NUMBERS(fdim, x != x || y != y ? NOT_A_NUMBER : x > y ? x - y : 0)

EXPORT double fma(double x, double y, double z) { return __builtin_fma(x, y, z); }
EXPORT float fmaf(float x, float y, float z) { return __builtin_fmaf(x, y, z); }

EXPORT long lround(double x) { return (long)__builtin_round(x); }
EXPORT long lroundf(float x) { return (long)__builtin_roundf(x); }
EXPORT long long llround(double x) { return lround(x); }
EXPORT long long llroundf(float x) { return lroundf(x); }
EXPORT long lrint(double x) { return (long)__builtin_rint(x); }
EXPORT long lrintf(float x) { return (long)__builtin_rintf(x); }
EXPORT long long llrint(double x) { return lrint(x); }
EXPORT long long llrintf(float x) { return lrintf(x); }

// Powers of ten are exact as far as strtod can read them.
EXPORT double exp10(double x) __asm__("___exp10");
double exp10(double x) {
    if (x == __builtin_rint(x) && x >= -330 && x <= 310) {
        char text[16];
        snprintf(text, sizeof text, "1e%d", (int)x);
        int saved = errno;
        double result = strtod(text, NULL);
        errno = saved;
        return result;
    }
    return pow(10, x);
}
EXPORT float exp10f(float x) __asm__("___exp10f");
float exp10f(float x) { return (float)exp10(x); }

// What compilers make of a sine and a cosine of the same number.
struct pair {
    double sine, cosine;
};
struct float_pair {
    float sine, cosine;
};
EXPORT struct pair __sincos_stret(double x) { return (struct pair){sin(x), cos(x)}; }
EXPORT struct float_pair __sincosf_stret(float x) { return (struct float_pair){sinf(x), cosf(x)}; }

EXPORT int signgam;
EXPORT double lgamma_r(double x, int *sign) {
    *sign = x < 0 && fmod(__builtin_floor(x), 2) != 0 ? -1 : 1;
    if (x == 0) *sign = __builtin_signbit(x) ? -1 : 1;
    return call_host(HOST_lgamma, bits_of(x), 0);
}
EXPORT double lgamma(double x) { return lgamma_r(x, &signgam); }
EXPORT float lgammaf(float x) { return (float)lgamma(x); }
EXPORT float lgammaf_r(float x, int *sign) { return (float)lgamma_r(x, sign); }

// The remainder, and at least the last three bits of the quotient.
EXPORT double remquo(double x, double y, int *quotient) {
    double left = __builtin_fabs(x), right = __builtin_fabs(y);
    if (right <= 0x1p1020) left = fmod(left, 8 * right);
    double rest = remainder(left, right);
    *quotient = 0;
    if (rest != rest || right > __DBL_MAX__) return remainder(x, y);
    int bits = (int)__builtin_rint((left - rest) / right) & 7;
    *quotient = __builtin_signbit(x) != __builtin_signbit(y) ? -bits : bits;
    return __builtin_signbit(x) ? -rest : rest;
}
EXPORT float remquof(float x, float y, int *quotient) { return (float)remquo(x, y, quotient); }

// ---- The parts of a number ----

#define EXPONENT 0x7ff
#define ONE_HALF 1022 // the exponent field of 0.5

EXPORT double frexp(double x, int *exponent) {
    *exponent = 0;
    if (x == 0 || x != x || __builtin_isinf(x)) return x;
    int field = (int)(bits_of(x) >> 52 & EXPONENT);
    if (!field) { // too small for a whole exponent
        x *= 0x1p64;
        field = (int)(bits_of(x) >> 52 & EXPONENT) - 64;
    }
    *exponent = field - ONE_HALF;
    return from_bits((bits_of(x) & ~((uint64_t)EXPONENT << 52)) | (uint64_t)ONE_HALF << 52);
}
EXPORT float frexpf(float x, int *exponent) { return (float)frexp(x, exponent); }
EXPORT long double frexpl(long double x, int *exponent) { return frexp((double)x, exponent); }

// Multiplies in steps, of which only the last one can round.
EXPORT double ldexp(double x, int exponent) {
    for (int i = 0; i < 2 && exponent > 1023; i++, exponent -= 1023) x *= 0x1p1023;
    for (int i = 0; i < 2 && exponent < -1022; i++, exponent += 969) x *= 0x1p-1022 * 0x1p53;
    exponent = exponent > 1023 ? 1023 : exponent < -1022 ? -1022 : exponent;
    return x * from_bits((uint64_t)(exponent + 1023) << 52);
}
EXPORT float ldexpf(float x, int exponent) { return (float)ldexp(x, exponent); }
EXPORT long double ldexpl(long double x, int exponent) { return ldexp((double)x, exponent); }
EXPORT double scalbn(double x, int exponent) { return ldexp(x, exponent); }
EXPORT float scalbnf(float x, int exponent) { return ldexpf(x, exponent); }
EXPORT double scalbln(double x, long exponent) {
    return ldexp(x, exponent > 9999 ? 9999 : exponent < -9999 ? -9999 : (int)exponent);
}
EXPORT double scalb(double x, double exponent) {
    if (exponent != exponent || x != x) return x + exponent;
    if (__builtin_isinf(exponent)) return exponent > 0 ? x * exponent : x / -exponent;
    if (exponent != __builtin_rint(exponent)) return NOT_A_NUMBER;
    return scalbln(x, (long)exponent);
}

EXPORT double logb(double x) {
    if (x == 0) return -__builtin_inf();
    if (x != x || __builtin_isinf(x)) return x * x;
    int exponent;
    frexp(x, &exponent);
    return exponent - 1;
}
EXPORT float logbf(float x) { return (float)logb(x); }
EXPORT int ilogb(double x) {
    if (x == 0 || x != x) return INT_MIN; // FP_ILOGB0 and FP_ILOGBNAN
    return __builtin_isinf(x) ? INT_MAX : (int)logb(x);
}

EXPORT double modf(double x, double *whole) {
    *whole = __builtin_trunc(x);
    return __builtin_copysign(__builtin_isinf(x) ? 0 : x - *whole, x);
}
EXPORT float modff(float x, float *whole) {
    *whole = __builtin_truncf(x);
    return __builtin_copysignf(__builtin_isinf(x) ? 0 : x - *whole, x);
}

EXPORT double nextafter(double x, double y) {
    if (x != x || y != y) return x + y;
    if (x == y) return y;
    if (x == 0) return __builtin_copysign(from_bits(1), y);
    return from_bits(bits_of(x) + ((x < y) == (x > 0) ? 1 : (uint64_t)-1));
}
EXPORT double nexttoward(double x, long double y) { return nextafter(x, (double)y); }
EXPORT float nextafterf(float x, float y) {
    if (x != x || y != y) return x + y;
    if (x == y) return y;
    uint32_t bits;
    memcpy(&bits, &x, sizeof bits);
    bits = x == 0 ? 1 | (y < 0 ? 1u << 31 : 0) : bits + ((x < y) == (x > 0) ? 1 : (uint32_t)-1);
    memcpy(&x, &bits, sizeof x);
    return x;
}

// Which kind of number it is, for the macros of the header.
enum { KIND_NAN = 1, KIND_INFINITE, KIND_ZERO, KIND_NORMAL, KIND_SUBNORMAL };
EXPORT int __fpclassifyd(double x) {
    return __builtin_fpclassify(KIND_NAN, KIND_INFINITE, KIND_NORMAL, KIND_SUBNORMAL, KIND_ZERO, x);
}
EXPORT int __fpclassifyf(float x) {
    return __builtin_fpclassify(KIND_NAN, KIND_INFINITE, KIND_NORMAL, KIND_SUBNORMAL, KIND_ZERO, x);
}
EXPORT double nan(const char *tag) {
    (void)tag;
    return NOT_A_NUMBER;
}
EXPORT float nanf(const char *tag) { return (float)nan(tag); }
