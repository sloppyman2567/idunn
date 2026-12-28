// Memory blocks: mem* and the older b* functions.
#include "LibSystem.h"

typedef uint8_t vector __attribute__((vector_size(16)));

static vector load(const unsigned char *from) {
    vector value;
    __builtin_memcpy(&value, from, sizeof value);
    return value;
}

static void store(unsigned char *to, vector value) { __builtin_memcpy(to, &value, sizeof value); }

EXPORT void *memmove(void *to_start, const void *from_start, size_t size) {
    unsigned char *to = to_start;
    const unsigned char *from = from_start;
    // Unsigned distance: true when `to` is before `from` or after its end.
    if ((uintptr_t)to - (uintptr_t)from >= size) {
        for (; size >= 16; size -= 16, to += 16, from += 16) store(to, load(from));
        while (size--) *to++ = *from++;
    } else {
        for (; size >= 16; size -= 16) store(to + size - 16, load(from + size - 16));
        while (size--) to[size] = from[size];
    }
    return to_start;
}

// As on macOS, memcpy also works for ranges that overlap.
EXPORT void *memcpy(void *restrict to, const void *restrict from, size_t size) {
    return memmove(to, from, size);
}

EXPORT void *memset(void *to_start, int value, size_t size) {
    unsigned char *to = to_start;
    vector fill = (vector){0} + (uint8_t)value;
    for (; size >= 16; size -= 16, to += 16) store(to, fill);
    while (size--) *to++ = (unsigned char)value;
    return to_start;
}

// clang calls these for loops that fill an array.
static void fill_pattern(unsigned char *to, const unsigned char *pattern, size_t period,
                         size_t size) {
    for (size_t i = 0; i < size; i++) to[i] = pattern[i % period];
}
EXPORT void memset_pattern4(void *to, const void *pattern, size_t size) {
    fill_pattern(to, pattern, 4, size);
}
EXPORT void memset_pattern8(void *to, const void *pattern, size_t size) {
    fill_pattern(to, pattern, 8, size);
}
EXPORT void memset_pattern16(void *to, const void *pattern, size_t size) {
    fill_pattern(to, pattern, 16, size);
}

EXPORT int memcmp(const void *left_start, const void *right_start, size_t size) {
    const unsigned char *left = left_start, *right = right_start;
    for (size_t i = 0; i < size; i++) {
        if (left[i] != right[i]) return left[i] - right[i];
    }
    return 0;
}

EXPORT void *memchr(const void *data, int value, size_t size) {
    const unsigned char *bytes = data;
    for (size_t i = 0; i < size; i++) {
        if (bytes[i] == (unsigned char)value) return (void *)(bytes + i);
    }
    return NULL;
}

EXPORT void *memccpy(void *restrict to, const void *restrict from, int stop, size_t size) {
    const unsigned char *end = memchr(from, stop, size);
    size_t count = end ? (size_t)(end - (const unsigned char *)from) + 1 : size;
    memcpy(to, from, count);
    return end ? (unsigned char *)to + count : NULL;
}

EXPORT void *memmem(const void *data, size_t size, const void *part, size_t part_size) {
    const unsigned char *bytes = data;
    if (part_size == 0) return (void *)data;
    for (size_t i = 0; part_size <= size && i <= size - part_size; i++) {
        if (memcmp(bytes + i, part, part_size) == 0) return (void *)(bytes + i);
    }
    return NULL;
}

// C11 K.3.7.4.1, with the errors of Libc's memset_s.c. It fills what it can also after an error.
EXPORT int memset_s(void *to, size_t room, int value, size_t size) {
    enum { E2BIG = 7 };
    const size_t most = SIZE_MAX >> 1; // RSIZE_MAX
    if (!to) return EINVAL;
    if (room > most) return E2BIG;
    memset(to, value, size < room ? size : room);
    // The compiler must not leave it out for memory that nobody reads again.
    __asm__ volatile("" : : "r"(to) : "memory");
    return size > most ? E2BIG : size > room ? EOVERFLOW : 0;
}
EXPORT void bzero(void *to, size_t size) { memset(to, 0, size); }
EXPORT void bcopy(const void *from, void *to, size_t size) { memmove(to, from, size); }
EXPORT int bcmp(const void *left, const void *right, size_t size) {
    return memcmp(left, right, size);
}

// The macOS headers pass the size of the target, as far as the compiler
// knows it. An overflow stops the program.
static void check(size_t needed, size_t available) {
    if (needed > available) abort();
}
EXPORT void *__memcpy_chk(void *to, const void *from, size_t size, size_t available) {
    check(size, available);
    return memmove(to, from, size);
}
EXPORT void *__memmove_chk(void *to, const void *from, size_t size, size_t available) {
    check(size, available);
    return memmove(to, from, size);
}
EXPORT void *__memset_chk(void *to, int value, size_t size, size_t available) {
    check(size, available);
    return memset(to, value, size);
}
EXPORT void *__memccpy_chk(void *to, const void *from, int stop, size_t size, size_t available) {
    check(size, available);
    return memccpy(to, from, stop, size);
}

// Takes the same time wherever the difference is.
EXPORT int timingsafe_bcmp(const void *left_start, const void *right_start, size_t size) {
    const volatile unsigned char *left = left_start, *right = right_start;
    unsigned char difference = 0;
    while (size--) difference |= *left++ ^ *right++;
    return difference != 0;
}
