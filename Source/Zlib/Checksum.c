// Checksums, and joining those of two parts.
#include "Zlib.h"

#define CRC_POLYNOMIAL 0xedb88320u
#define ADLER_MODULUS 65521

EXPORT unsigned long crc32_z(unsigned long value, const unsigned char *data, size_t size) {
    if (!data) return 0;
    return (unsigned long)host_call(CALL_crc32, (long)(value & UINT32_MAX), (long)data, (long)size,
                                    0, 0)
        .first;
}
EXPORT unsigned long crc32(unsigned long value, const unsigned char *data, unsigned size) {
    return crc32_z(value, data, size);
}
EXPORT unsigned long adler32_z(unsigned long value, const unsigned char *data, size_t size) {
    if (!data) return 1;
    return (unsigned long)host_call(CALL_adler32, (long)value, (long)data, (long)size, 0, 0).first;
}
EXPORT unsigned long adler32(unsigned long value, const unsigned char *data, unsigned size) {
    return adler32_z(value, data, size);
}

static uint32_t table[256];
__attribute__((constructor)) static void fill_table(void) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t value = i;
        for (int bit = 0; bit < 8; bit++)
            value = value >> 1 ^ (value & 1 ? CRC_POLYNOMIAL : 0);
        table[i] = value;
    }
}
EXPORT const uint32_t *get_crc_table(void) { return table; }

// A CRC is a polynomial whose highest power is in the lowest bit. This
// multiplies two of them.
static uint32_t multiply(uint32_t left, uint32_t right) {
    uint32_t product = 0;
    for (uint32_t bit = 1u << 31; bit; bit >>= 1) {
        if (left & bit) product ^= right;
        right = right >> 1 ^ (right & 1 ? CRC_POLYNOMIAL : 0);
    }
    return product;
}
// What `size` more bytes multiply a CRC with: x to the power of 8 * size.
EXPORT unsigned long crc32_combine_gen64(long size) {
    uint32_t result = 1u << 31, power = 1u << 23; // 1, and x^8
    for (; size > 0; size >>= 1) {
        if (size & 1) result = multiply(result, power);
        power = multiply(power, power);
    }
    return result;
}
EXPORT unsigned long crc32_combine_gen(long size) { return crc32_combine_gen64(size); }
EXPORT unsigned long crc32_combine_op(unsigned long first, unsigned long second,
                                      unsigned long operation) {
    return multiply((uint32_t)operation, (uint32_t)first) ^ (uint32_t)second;
}
EXPORT unsigned long crc32_combine64(unsigned long first, unsigned long second, long size) {
    return crc32_combine_op(first, second, crc32_combine_gen64(size));
}
EXPORT unsigned long crc32_combine(unsigned long first, unsigned long second, long size) {
    return crc32_combine64(first, second, size);
}

// The low half is 1 plus all bytes, and the high half adds up the low ones.
EXPORT unsigned long adler32_combine64(unsigned long first, unsigned long second, long size) {
    if (size < 0) return UINT32_MAX;
    unsigned long rest = (unsigned long)size % ADLER_MODULUS;
    unsigned long low = first & 0xffff, high = first >> 16 & 0xffff;
    unsigned long sum = (low + (second & 0xffff) + ADLER_MODULUS - 1) % ADLER_MODULUS;
    unsigned long sums =
        (high + (second >> 16 & 0xffff) + rest * low + ADLER_MODULUS - rest) % ADLER_MODULUS;
    return sums << 16 | sum;
}
EXPORT unsigned long adler32_combine(unsigned long first, unsigned long second, long size) {
    return adler32_combine64(first, second, size);
}
