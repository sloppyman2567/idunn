// strtod and its relatives. The result is always the nearest number to the
// exact decimal value, with ties to even, however many digits there are.
#include "LibSystem.h"

// A whole number in base 2^32 with the least significant part first.
// 800 digits and the smallest double need about 4100 bits.
struct big {
    uint32_t parts[160];
    int count;
};

struct shape {
    int precision; // bits of the mantissa
    int minimum;   // exponent of the smallest normal number
    int maximum;   // exponent of the largest number
};
static const struct shape double_shape = {53, -1022, 1023}, float_shape = {24, -126, 127};

static void multiply_add(struct big *number, uint32_t factor, uint32_t extra) {
    uint64_t carry = extra;
    for (int i = 0; i < number->count; i++) {
        carry += (uint64_t)number->parts[i] * factor;
        number->parts[i] = (uint32_t)carry;
        carry >>= 32;
    }
    if (carry) number->parts[number->count++] = (uint32_t)carry;
}

static uint32_t divide(struct big *number, uint32_t divisor) {
    uint64_t rest = 0;
    for (int i = number->count - 1; i >= 0; i--) {
        rest = rest << 32 | number->parts[i];
        number->parts[i] = (uint32_t)(rest / divisor);
        rest %= divisor;
    }
    while (number->count && number->parts[number->count - 1] == 0) number->count--;
    return (uint32_t)rest;
}

static void shift_left(struct big *number, int bits) {
    for (; bits >= 31; bits -= 31) multiply_add(number, 1u << 31, 0);
    multiply_add(number, 1u << bits, 0);
}

static int bit_length(const struct big *number) {
    if (!number->count) return 0;
    return number->count * 32 - __builtin_clz(number->parts[number->count - 1]);
}

static uint32_t power_of_ten(int exponent) {
    uint32_t power = 1;
    while (exponent--) power *= 10;
    return power;
}

// Multiply by a power of two. The callers pass only exact results.
static double scale(double value, int exponent) {
    while (exponent > 0) {
        int step = exponent < 1000 ? exponent : 1000;
        uint64_t bits = (uint64_t)(1023 + step) << 52;
        double factor;
        __builtin_memcpy(&factor, &bits, sizeof factor);
        value *= factor;
        exponent -= step;
    }
    while (exponent < 0) {
        int step = exponent > -1000 ? -exponent : 1000;
        uint64_t bits = (uint64_t)(1023 - step) << 52;
        double factor;
        __builtin_memcpy(&factor, &bits, sizeof factor);
        value *= factor;
        exponent += step;
    }
    return value;
}

// Round number * 2^exponent. `more` tells that the exact value is larger by
// less than one unit of `number`.
static double round_to(const struct big *number, int exponent, int more,
                       const struct shape *shape) {
    int length = bit_length(number);
    int top = length - 1 + exponent;
    int precision = shape->precision;
    if (top < shape->minimum) precision -= shape->minimum - top; // subnormal
    if (precision < 0) {
        errno = ERANGE;
        return 0;
    }
    uint64_t mantissa = 0;
    int half = 0, rest = more;
    for (int i = 0; i < length || i <= precision; i++) {
        int at = length - 1 - i;
        int bit = at >= 0 && (number->parts[at / 32] >> (at % 32) & 1);
        if (i < precision) {
            mantissa = mantissa << 1 | (unsigned)bit;
        } else if (i == precision) {
            half = bit;
        } else if (bit) {
            rest = 1;
            break;
        }
    }
    if (half && (rest || mantissa & 1)) mantissa++;
    int unit = top - precision + 1;
    if ((half || rest) && precision < shape->precision) errno = ERANGE;
    if (top > shape->maximum || (top == shape->maximum && mantissa >> precision)) {
        errno = ERANGE;
        return __builtin_inf();
    }
    return scale((double)mantissa, unit);
}

static int read_exponent(const char **text, char letter) {
    const char *at = *text;
    if (tolower((unsigned char)*at) != letter) return 0;
    at++;
    int minus = *at == '-';
    if (*at == '-' || *at == '+') at++;
    if (!isdigit((unsigned char)*at)) return 0;
    int value = 0;
    for (; isdigit((unsigned char)*at); at++) {
        if (value < 100000) value = value * 10 + (*at - '0');
    }
    *text = at;
    return minus ? -value : value;
}

static double parse_decimal(const char **text, const struct shape *shape) {
    const char *at = *text;
    struct big number = {.count = 0};
    int kept = 0, exponent = 0, more = 0, point = 0;
    uint32_t group = 0;
    int group_size = 0;
    for (;; at++) {
        if (*at == '.' && !point) {
            point = 1;
            continue;
        }
        if (!isdigit((unsigned char)*at)) break;
        int digit = *at - '0';
        if (kept || digit) {
            if (kept < 800) { // no halfway case has more digits
                kept++;
                group = group * 10 + (uint32_t)digit;
                if (++group_size == 9) {
                    multiply_add(&number, 1000000000, group);
                    group = 0;
                    group_size = 0;
                }
                if (point) exponent--;
                continue;
            }
            more |= digit != 0;
            if (!point) exponent++;
        } else if (point) {
            exponent--;
        }
    }
    multiply_add(&number, power_of_ten(group_size), group);
    exponent += read_exponent(&at, 'e');
    *text = at;

    if (!kept) return 0;
    if (kept + exponent > 400) {
        errno = ERANGE;
        return __builtin_inf();
    }
    if (kept + exponent < -400) {
        errno = ERANGE;
        return 0;
    }
    int shift = 0;
    if (exponent >= 0) {
        for (; exponent >= 9; exponent -= 9) multiply_add(&number, 1000000000, 0);
        multiply_add(&number, power_of_ten(exponent), 0);
    } else {
        // Shift first, so that at least 64 bits remain after the division.
        shift = -exponent * 3402 / 1024 + 68 - bit_length(&number);
        if (shift < 0) shift = 0;
        shift_left(&number, shift);
        for (; exponent <= -9; exponent += 9) more |= divide(&number, 1000000000) != 0;
        more |= divide(&number, power_of_ten(-exponent)) != 0;
    }
    return round_to(&number, -shift, more, shape);
}

static int hex_digit(char c) {
    int lower = tolower((unsigned char)c);
    return isdigit(lower) ? lower - '0' : lower >= 'a' && lower <= 'f' ? lower - 'a' + 10 : -1;
}

static double parse_hexadecimal(const char **text, const struct shape *shape) {
    const char *at = *text + 2;
    uint64_t value = 0;
    int exponent = 0, more = 0, point = 0;
    for (;; at++) {
        if (*at == '.' && !point) {
            point = 1;
            continue;
        }
        int digit = hex_digit(*at);
        if (digit < 0) break;
        if (value >> 60) {
            more |= digit != 0;
            if (!point) exponent += 4;
        } else {
            value = value << 4 | (unsigned)digit;
            if (point) exponent -= 4;
        }
    }
    exponent += read_exponent(&at, 'p');
    *text = at;
    if (!value) return 0;
    struct big number = {{(uint32_t)value, (uint32_t)(value >> 32)}, value >> 32 ? 2 : 1};
    return round_to(&number, exponent, more, shape);
}

static int starts_with(const char *text, const char *word) {
    while (*word) {
        if (tolower((unsigned char)*text++) != *word++) return 0;
    }
    return 1;
}

static double parse_real(const char *text, char **end, const struct shape *shape) {
    const char *at = text;
    while (isspace((unsigned char)*at)) at++;
    int minus = *at == '-';
    if (*at == '-' || *at == '+') at++;
    double value;
    if (starts_with(at, "inf")) {
        value = __builtin_inf();
        at += starts_with(at, "infinity") ? 8 : 3;
    } else if (starts_with(at, "nan")) {
        value = __builtin_nan("");
        at += 3;
        if (*at == '(') {
            const char *close = at + 1;
            while (isalnum((unsigned char)*close) || *close == '_') close++;
            if (*close == ')') at = close + 1;
        }
    } else if (at[0] == '0' && (at[1] | 0x20) == 'x' &&
               (hex_digit(at[2]) >= 0 || (at[2] == '.' && hex_digit(at[3]) >= 0))) {
        value = parse_hexadecimal(&at, shape);
    } else if (isdigit((unsigned char)*at) || (*at == '.' && isdigit((unsigned char)at[1]))) {
        value = parse_decimal(&at, shape);
    } else {
        at = text;
        value = 0;
        minus = 0;
    }
    if (end) *end = (char *)at;
    return minus ? -value : value;
}

EXPORT double strtod(const char *restrict text, char **restrict end) {
    return parse_real(text, end, &double_shape);
}
EXPORT float strtof(const char *restrict text, char **restrict end) {
    return (float)parse_real(text, end, &float_shape);
}
EXPORT long double strtold(const char *restrict text, char **restrict end) {
    return strtod(text, end); // the same type on arm64 macOS
}
EXPORT double atof(const char *text) { return strtod(text, NULL); }
