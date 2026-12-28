// The printf engine. Floating-point numbers are converted exactly and rounded
// half to even, so every precision prints the right digits.
//
// Not supported, and reported as an error: numbered arguments ("%2$d") and
// wide characters ("%ls", "%lc").
#include "LibSystem.h"

struct spec {
    int left, plus, space, alternate, zero;
    int width;
    int precision; // -1 if there is none
    char conversion;
};

static void put(struct sink *sink, const char *text, size_t size) {
    if (size) sink->write(sink, text, size);
    sink->total += size;
}

static void put_repeated(struct sink *sink, char value, long count) {
    char block[32];
    memset(block, value, sizeof block);
    while (count > 0) {
        size_t part = count < (long)sizeof block ? (size_t)count : sizeof block;
        put(sink, block, part);
        count -= (long)part;
    }
}

// Write the padding and the sign or 0x in front of a body of `size`
// characters. Returns the padding that must follow the body.
static long put_prefix(struct sink *sink, const struct spec *spec, const char *prefix, long size,
                       int zero_padding) {
    long length = (long)strlen(prefix);
    long padding = spec->width - length - size;
    if (padding < 0) padding = 0;
    if (!spec->left && !zero_padding) put_repeated(sink, ' ', padding);
    put(sink, prefix, (size_t)length);
    if (!spec->left && zero_padding) put_repeated(sink, '0', padding);
    return spec->left ? padding : 0;
}

static void put_text(struct sink *sink, const struct spec *spec, const char *text, size_t size) {
    long after = put_prefix(sink, spec, "", (long)size, spec->zero);
    put(sink, text, size);
    put_repeated(sink, ' ', after);
}

static const char *sign_text(const struct spec *spec, int negative) {
    return negative ? "-" : spec->plus ? "+" : spec->space ? " " : "";
}

static void put_integer(struct sink *sink, const struct spec *spec, uint64_t value,
                        const char *prefix) {
    unsigned base = 10;
    const char *symbols = "0123456789abcdef";
    switch (spec->conversion) {
    case 'X':
        symbols = "0123456789ABCDEF";
        __attribute__((fallthrough));
    case 'x':
    case 'p':
        base = 16;
        break;
    case 'o':
        base = 8;
        break;
    }
    char digits[24];
    long count = 0;
    for (uint64_t rest = value; rest; rest /= base) {
        digits[sizeof digits - ++count] = symbols[rest % base];
    }
    long zeros = (spec->precision < 0 ? 1 : spec->precision) - count;
    if (spec->conversion == 'o' && spec->alternate && zeros <= 0) zeros = 1;
    if (zeros < 0) zeros = 0;
    long after = put_prefix(sink, spec, prefix, zeros + count, spec->zero && spec->precision < 0);
    put_repeated(sink, '0', zeros);
    put(sink, digits + sizeof digits - count, (size_t)count);
    put_repeated(sink, ' ', after);
}

// A decimal number: 0.DIGITS times ten to the power `point`. The largest
// double has 309 digits and the smallest 1074 decimal places.
struct decimal {
    char digits[1500];
    int count;
    int point;
};

#define BILLION 1000000000u

static void to_decimal(double value, struct decimal *result) {
    uint64_t bits;
    __builtin_memcpy(&bits, &value, sizeof bits);
    int exponent = (int)(bits >> 52 & 0x7ff);
    uint64_t mantissa = bits & 0xfffffffffffff;
    if (exponent) mantissa |= (uint64_t)1 << 52;
    exponent = (exponent ? exponent : 1) - 1075; // value = mantissa * 2^exponent

    // Base 10^9 with the most significant part first. `units` parts are the
    // whole number, and multiplying needs room in front.
    enum { FRONT = 36 };
    uint32_t parts[FRONT + 124];
    int first = FRONT, last = FRONT;
    do {
        parts[--first] = (uint32_t)(mantissa % BILLION);
        mantissa /= BILLION;
    } while (mantissa);

    while (exponent > 0) {
        int shift = exponent < 29 ? exponent : 29;
        uint64_t carry = 0;
        for (int i = last - 1; i >= first; i--) {
            carry += (uint64_t)parts[i] << shift;
            parts[i] = (uint32_t)(carry % BILLION);
            carry /= BILLION;
        }
        if (carry) parts[--first] = (uint32_t)carry;
        exponent -= shift;
    }
    while (exponent < 0) {
        // 10^9 is a multiple of 2^9, so the remainder always fits exactly.
        int shift = exponent > -9 ? -exponent : 9;
        uint32_t rest = 0;
        for (int i = first; i < last; i++) {
            uint64_t part = parts[i] + (uint64_t)rest * BILLION;
            parts[i] = (uint32_t)(part >> shift);
            rest = (uint32_t)(part & ((1u << shift) - 1));
        }
        if (rest) parts[last++] = rest * (BILLION >> shift);
        exponent += shift;
    }

    result->count = 0;
    result->point = (FRONT - first) * 9;
    for (int i = first; i < last; i++) {
        uint32_t part = parts[i];
        for (uint32_t unit = BILLION / 10; unit; unit /= 10) {
            char digit = (char)('0' + part / unit % 10);
            if (digit == '0' && result->count == 0) {
                result->point--;
            } else {
                result->digits[result->count++] = digit;
            }
        }
    }
    while (result->count && result->digits[result->count - 1] == '0') result->count--;
    if (result->count == 0) result->point = 1; // zero has the exponent 0
}

// Keep the first `keep` digits.
static void round_decimal(struct decimal *number, long keep) {
    if (keep >= number->count) return;
    if (keep < 0) {
        number->count = 0;
        return;
    }
    char next = number->digits[keep];
    int odd = keep > 0 && (number->digits[keep - 1] - '0') % 2;
    int up = next > '5' || (next == '5' && (number->count > keep + 1 || odd));
    number->count = (int)keep;
    if (up) {
        while (number->count && number->digits[number->count - 1] == '9') number->count--;
        if (number->count) {
            number->digits[number->count - 1]++;
        } else {
            number->digits[number->count++] = '1';
            number->point++;
        }
    }
    while (number->count && number->digits[number->count - 1] == '0') number->count--;
}

// Write `count` digits from position `from`; all others are zeros.
static void put_digits(struct sink *sink, const struct decimal *number, long from, long count) {
    if (from < 0) {
        long zeros = count < -from ? count : -from;
        put_repeated(sink, '0', zeros);
        from += zeros;
        count -= zeros;
    }
    long real = number->count - from;
    if (real > count) real = count;
    if (real > 0) {
        put(sink, number->digits + from, (size_t)real);
        count -= real;
    }
    put_repeated(sink, '0', count);
}

static int exponent_text(char *text, char letter, int exponent, int minimum_digits) {
    char digits[8];
    int count = 0, size = 0;
    unsigned rest = (unsigned)(exponent < 0 ? -exponent : exponent);
    while (rest || count < minimum_digits) {
        digits[count++] = (char)('0' + rest % 10);
        rest /= 10;
    }
    text[size++] = letter;
    text[size++] = exponent < 0 ? '-' : '+';
    while (count) text[size++] = digits[--count];
    return size;
}

static void put_decimal(struct sink *sink, const struct spec *spec, double value,
                        const char *sign) {
    struct decimal number;
    to_decimal(value, &number);
    int upper = spec->conversion < 'a';
    char style = (char)(spec->conversion | 0x20);
    long precision = spec->precision < 0 ? 6 : spec->precision;

    if (style == 'g') {
        if (precision == 0) precision = 1;
        round_decimal(&number, precision);
        int exponent = number.count ? number.point - 1 : 0;
        style = exponent >= -4 && exponent < precision ? 'f' : 'e';
        precision = style == 'f' ? precision - 1 - exponent : precision - 1;
        if (!spec->alternate) { // no zeros at the end
            long used = style == 'f' ? number.count - number.point : number.count - 1;
            if (number.count == 0 || used < 0) used = 0;
            if (precision > used) precision = used;
        }
    } else {
        round_decimal(&number, style == 'f' ? number.point + precision : precision + 1);
    }

    int exponent = number.count ? number.point - 1 : 0;
    long whole = style == 'f' && number.count && number.point > 0 ? number.point : 1;
    char tail[8];
    int tail_size = style == 'e' ? exponent_text(tail, upper ? 'E' : 'e', exponent, 2) : 0;
    int dot = precision > 0 || spec->alternate;
    // The position of the first written digit: 'f' starts at the units place.
    long start = 0;
    if (number.count == 0) {
        start = 0;
    } else if (style == 'f' && number.point <= 0) {
        start = number.point - 1;
    }

    long after =
        put_prefix(sink, spec, sign, whole + dot + precision + tail_size, spec->zero);
    put_digits(sink, &number, start, whole);
    if (dot) put(sink, ".", 1);
    put_digits(sink, &number, start + whole, precision);
    put(sink, tail, (size_t)tail_size);
    put_repeated(sink, ' ', after);
}

static void put_hexadecimal(struct sink *sink, const struct spec *spec, double value,
                            const char *sign) {
    int upper = spec->conversion == 'A';
    uint64_t bits;
    __builtin_memcpy(&bits, &value, sizeof bits);
    int exponent = (int)(bits >> 52 & 0x7ff);
    uint64_t mantissa = bits & 0xfffffffffffff;
    if (exponent) {
        mantissa |= (uint64_t)1 << 52;
        exponent -= 1023;
    } else if (mantissa) { // subnormal numbers get a leading 1 too
        int shift = __builtin_clzll(mantissa) - 11;
        mantissa <<= shift;
        exponent = -1022 - shift;
    }

    long precision = spec->precision;
    if (precision < 0) {
        precision = 13;
        while (precision && (mantissa >> (52 - 4 * precision) & 15) == 0) precision--;
    } else if (precision < 13) {
        unsigned dropped = (unsigned)(52 - 4 * precision);
        uint64_t half = (uint64_t)1 << (dropped - 1);
        uint64_t rest = mantissa & (2 * half - 1);
        mantissa >>= dropped;
        if (rest > half || (rest == half && mantissa & 1)) mantissa++;
        mantissa <<= dropped;
    }

    const char *symbols = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    char prefix[4], digits[13], tail[8];
    long prefix_size = (long)strlen(sign);
    memcpy(prefix, sign, (size_t)prefix_size);
    memcpy(prefix + prefix_size, upper ? "0X" : "0x", 3);
    char first = symbols[mantissa >> 52];
    for (int i = 0; i < 13; i++) digits[i] = symbols[mantissa >> (48 - 4 * i) & 15];
    long real = precision < 13 ? precision : 13;
    int dot = precision > 0 || spec->alternate;
    int tail_size = exponent_text(tail, upper ? 'P' : 'p', exponent, 1);

    long after = put_prefix(sink, spec, prefix, 1 + dot + precision + tail_size, spec->zero);
    put(sink, &first, 1);
    if (dot) put(sink, ".", 1);
    put(sink, digits, (size_t)real);
    put_repeated(sink, '0', precision - real);
    put(sink, tail, (size_t)tail_size);
    put_repeated(sink, ' ', after);
}

static void put_real(struct sink *sink, struct spec *spec, double value) {
    int negative = __builtin_signbit(value) && !__builtin_isnan(value);
    const char *sign = sign_text(spec, negative);
    if (__builtin_isnan(value) || __builtin_isinf(value)) {
        int upper = spec->conversion < 'a';
        const char *name = __builtin_isnan(value) ? (upper ? "NAN" : "nan") : upper ? "INF" : "inf";
        if (__builtin_isnan(value)) sign = "";
        long after = put_prefix(sink, spec, sign, 3, 0);
        put(sink, name, 3);
        put_repeated(sink, ' ', after);
    } else if ((spec->conversion | 0x20) == 'a') {
        put_hexadecimal(sink, spec, value, sign);
    } else {
        put_decimal(sink, spec, value, sign);
    }
}

enum length { CHAR, SHORT, INT, LONG };

static int64_t next_signed(va_list *arguments, enum length length) {
    if (length == LONG) return va_arg(*arguments, long);
    int value = va_arg(*arguments, int);
    return length == CHAR ? (signed char)value : length == SHORT ? (short)value : value;
}

static uint64_t next_unsigned(va_list *arguments, enum length length) {
    if (length == LONG) return va_arg(*arguments, unsigned long);
    unsigned value = va_arg(*arguments, unsigned);
    return length == CHAR ? (unsigned char)value : length == SHORT ? (unsigned short)value : value;
}

// Read a number or a `*`. Returns -1 if it does not fit an int.
static int read_count(const char **pattern, va_list *arguments, int *count) {
    if (**pattern == '*') {
        ++*pattern;
        *count = va_arg(*arguments, int);
        return 0;
    }
    long value = 0;
    while (isdigit(**pattern)) {
        value = value * 10 + (*(*pattern)++ - '0');
        if (value > INT_MAX) return -1;
    }
    *count = (int)value;
    return 0;
}

static int fail(int error) {
    errno = error;
    return -1;
}

static int put_conversion(struct sink *sink, struct spec *spec, enum length length, int wide,
                          va_list *arguments) {
    switch (spec->conversion) {
    case 'd':
    case 'i': {
        int64_t value = next_signed(arguments, length);
        uint64_t size = value < 0 ? -(uint64_t)value : (uint64_t)value;
        put_integer(sink, spec, size, sign_text(spec, value < 0));
        return 0;
    }
    case 'u':
    case 'o':
        put_integer(sink, spec, next_unsigned(arguments, length), "");
        return 0;
    case 'x':
    case 'X': {
        uint64_t value = next_unsigned(arguments, length);
        const char *prefix = spec->conversion == 'x' ? "0x" : "0X";
        put_integer(sink, spec, value, spec->alternate && value ? prefix : "");
        return 0;
    }
    case 'p':
        put_integer(sink, spec, (uintptr_t)va_arg(*arguments, void *), "0x");
        return 0;
    case 'c': {
        if (wide) return fail(EINVAL);
        char value = (char)va_arg(*arguments, int);
        put_text(sink, spec, &value, 1);
        return 0;
    }
    case 's': {
        if (wide) return fail(EINVAL);
        const char *text = va_arg(*arguments, const char *);
        if (!text) text = "(null)";
        put_text(sink, spec, text,
                 spec->precision < 0 ? strlen(text) : strnlen(text, (size_t)spec->precision));
        return 0;
    }
    case 'f':
    case 'F':
    case 'e':
    case 'E':
    case 'g':
    case 'G':
    case 'a':
    case 'A': // long double is the same as double on arm64 macOS
        put_real(sink, spec, va_arg(*arguments, double));
        return 0;
    case 'n': {
        void *result = va_arg(*arguments, void *);
        switch (length) {
        case CHAR: *(signed char *)result = (signed char)sink->total; break;
        case SHORT: *(short *)result = (short)sink->total; break;
        case INT: *(int *)result = (int)sink->total; break;
        case LONG: *(long *)result = (long)sink->total; break;
        }
        return 0;
    }
    case '%':
        put_text(sink, spec, "%", 1);
        return 0;
    default:
        return fail(EINVAL);
    }
}

// Returns the number of characters, or -1 with errno set.
int format(struct sink *sink, const char *pattern, va_list start) {
    va_list arguments;
    va_copy(arguments, start);
    int result = 0;
    while (*pattern && result == 0) {
        size_t plain = 0;
        while (pattern[plain] && pattern[plain] != '%') plain++;
        put(sink, pattern, plain);
        pattern += plain;
        if (!*pattern) break;
        pattern++;

        struct spec spec = {.precision = -1};
        for (int flag = 1; flag;) {
            switch (*pattern) {
            case '-': spec.left = 1; break;
            case '+': spec.plus = 1; break;
            case ' ': spec.space = 1; break;
            case '#': spec.alternate = 1; break;
            case '0': spec.zero = 1; break;
            case '\'': break; // no thousands separator in the C locale
            default: flag = 0; continue;
            }
            pattern++;
        }
        if (read_count(&pattern, &arguments, &spec.width)) {
            result = fail(EOVERFLOW);
            break;
        }
        if (spec.width < 0) {
            spec.left = 1;
            spec.width = spec.width == INT_MIN ? INT_MAX : -spec.width;
        }
        if (*pattern == '.') {
            pattern++;
            if (read_count(&pattern, &arguments, &spec.precision)) {
                result = fail(EOVERFLOW);
                break;
            }
            if (spec.precision < 0) spec.precision = -1;
        }

        enum length length = INT;
        int wide = 0;
        switch (*pattern) {
        case 'h':
            length = *++pattern == 'h' ? CHAR : SHORT;
            if (length == CHAR) pattern++;
            break;
        case 'l':
            length = LONG;
            if (*++pattern == 'l') {
                pattern++;
            } else {
                wide = 1;
            }
            break;
        case 'j':
        case 'q':
        case 't':
        case 'z':
            length = LONG;
            __attribute__((fallthrough));
        case 'L':
            pattern++;
            break;
        }
        spec.conversion = *pattern;
        if (*pattern) pattern++;
        result = put_conversion(sink, &spec, length, wide, &arguments);
        if (result == 0 && sink->total > INT_MAX) result = fail(EOVERFLOW);
    }
    va_end(arguments);
    if (result == 0 && sink->total > INT_MAX) result = fail(EOVERFLOW);
    return result ? result : (int)sink->total;
}
