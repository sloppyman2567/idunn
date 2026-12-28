// Division of 128-bit integers, which clang calls functions for.
#include "LibSystem.h"

typedef unsigned __int128 wide;
typedef __int128 signed_wide;

static int leading_zeros(wide value) {
    uint64_t high = (uint64_t)(value >> 64), low = (uint64_t)value;
    return high ? __builtin_clzll(high) : low ? 64 + __builtin_clzll(low) : 128;
}

EXPORT wide __udivmodti4(wide value, wide by, wide *rest) {
    wide result = 0;
    if (value >> 64 == 0 && by >> 64 == 0) {
        // Division by zero gives 0 here, as the processor's own does.
        uint64_t low = (uint64_t)by ? (uint64_t)value / (uint64_t)by : 0;
        if (rest) *rest = (uint64_t)value - low * (uint64_t)by;
        return low;
    }
    if (by && by <= value) {
        for (int shift = leading_zeros(by) - leading_zeros(value); shift >= 0; shift--) {
            if (by << shift > value) continue;
            value -= by << shift;
            result |= (wide)1 << shift;
        }
    }
    if (rest) *rest = value;
    return result;
}
EXPORT wide __udivti3(wide value, wide by) { return __udivmodti4(value, by, NULL); }
EXPORT wide __umodti3(wide value, wide by) {
    wide rest;
    __udivmodti4(value, by, &rest);
    return rest;
}

static wide size_of(signed_wide value) { return value < 0 ? -(wide)value : (wide)value; }
EXPORT signed_wide __divti3(signed_wide value, signed_wide by) {
    wide result = __udivti3(size_of(value), size_of(by));
    return (signed_wide)((value < 0) != (by < 0) ? -result : result);
}
EXPORT signed_wide __modti3(signed_wide value, signed_wide by) {
    wide rest = __umodti3(size_of(value), size_of(by));
    return (signed_wide)(value < 0 ? -rest : rest);
}
