// What Swift's source uses of it.
#pragma once
#include <_types.h>
#define OS_ENUM(name, type, ...) typedef enum : type { __VA_ARGS__ } name##_t
#define OS_EXPECT(value, expected) __builtin_expect((value), (expected))
#define OS_ALWAYS_INLINE __attribute__((always_inline))
#define OS_NOINLINE __attribute__((noinline))
#define OS_MALLOC __attribute__((malloc))
