// Metal source for Bragi's compiler. `check` has a small test for each number, and
// pixel n is green if test n holds. The expected results follow Metal's specification.
// The numbers come from a buffer, so that nothing can be known before it runs.
#include <metal_stdlib>
#include <simd/simd.h>
using namespace metal;

#define FOUR 4
#if defined(FROM_OPTIONS) && FROM_OPTIONS == 3
constant bool has_option = true;
#else
constant bool has_option = false;
#endif
#ifndef __METAL_VERSION__
#error no version
#endif

constant bool is_on [[function_constant(0)]];
constant uint slots [[function_constant(1)]];
constant uint slot = (slots >> 4) & 0xF;
constant float extra [[function_constant(2)]];
constant bool missing [[function_constant(9)]]; // the program gives it no value
constant bool has_missing = is_function_constant_defined(missing);
constant float4 table[] = {float4(1.0), {2.0, 3.0, 4.0, 5.0}, float4(float2(6.0), 7.0, 8.0)};
using Color = half4;

struct Numbers {
    float one;            // 0
    float3 wide;          // 16: 1, 2, 3
    float after;          // 32: 4, because a vector of three takes the room of four
    packed_float3 packed; // 36: 5, 6, 7
    half2 halves;         // 48: 0.5, -2
    uchar bytes[4];       // 52: 200, 100, 7, 255
    short minus;          // 56: -5
    bool yes;             // 58
    float2x2 square;      // 64: 1, 2, 3, 4
    float4 rows[FOUR];    // 80: row n has n, n + 1, ...
    int counts[2];        // 144: -7, 3
    uint big;             // 152: 0x80000001
};
struct Pair {
    float first;
    int2 second;
};

template <typename T> T twice(const T value) { return value + value; }
float optional(float value, float more [[function_constant(missing)]]) { return has_missing ? value + more : value; }
float overload(float) { return 1.0; }
float overload(int) { return 2.0; }
void raise(thread float &value, constant Numbers &numbers) { value += numbers.after; }
int first_over(constant int *values, int limit) {
    for (int i = 0; i < 2; i++) {
        if (values[i] > limit) return i;
    }
    return -1;
}
static bool near(float a, float b) { return abs(a - b) <= 0.0001 * max(1.0, abs(b)); }
static bool near(float3 a, float3 b) { return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z); }

static bool check(int number, constant Numbers &n, texture2d<float> picture, texture2d<uint, access::read> whole, sampler smooth_sampler) {
    constexpr sampler exact(coord::normalized, address::repeat, filter::nearest);
    switch (number) {
    case 0: return all(n.wide == float3(1, 2, 3)) && n.after == 4 && all(float3(n.packed) == float3(5, 6, 7));
    case 1: {
        float4 v = float4(n.wide.zyx, n.one);
        v.xz = v.zx;
        v.w += 1.0;
        v.yw *= 2.0;
        return all(v == float4(1, 4, 3, 4));
    }
    case 2: return all(n.square * float2(1, 10) == float2(31, 42)) && all(float2(1, 10) * n.square == float2(21, 43));
    case 3: return n.halves.x == 0.5h && n.halves.y == -2.0h && n.yes && n.minus == -5;
    case 4: {
        uchar small = n.bytes[0];
        small += n.bytes[1]; // 300
        return small == 44 && n.bytes[0] + n.bytes[1] == 300 && uchar3(n.bytes[3]).z == 255 && short(n.bytes[0] * 1000) == 3392;
    }
    case 5: {
        float sum = 0.0;
        for (uint i = 0; i < FOUR; ++i) sum += n.rows[i][i];
        return sum == 0 + 2 + 4 + 6;
    }
    case 6: {
        int rounds = 0, i = 0;
        while (true) {
            i++;
            if (i % 2 == 0) continue;
            if (i > 8) break;
            rounds += i;
        }
        do rounds++;
        while (rounds < int(n.after));
        return rounds == 1 + 3 + 5 + 7 + 1;
    }
    case 7: {
        int calls = 0;
        bool no = n.one > 2.0 && ++calls > 0;
        bool is = n.one < 2.0 || ++calls > 0;
        return !no && is && calls == 0;
    }
    case 8: {
        float value = n.one > 0.5 ? length(n.wide) : sqrt(-n.one);
        return near(value * value, 14);
    }
    case 9: return twice(n.after) == 8 && all(twice(int2(n.counts[1])) == 6);
    case 10: {
        float4 value = 1.0;
        raise(value.y, n);
        return value.x == 1 && value.y == 5;
    }
    case 11: return n.counts[0] / 2 == -3 && n.counts[0] % 4 == -3 && n.counts[0] >> 1 == -4 && n.big >> 31 == 1 && (n.big << 1) == 2;
    case 12: return int(-2.7 * n.one) == -2 && uint(n.after + 0.9) == 4 && float(n.big) == 2147483648.0 && int3(n.wide * 1.5).z == 4;
    case 13: return clamp(n.after, 0.0, 1.0) == 1 && min(n.counts[0], n.counts[1]) == -7 && max(n.big, 5u) == n.big && mix(2.0, 4.0, n.halves.x) == 3;
    case 14: return round(-2.5 * n.one) == -3 && rint(2.5 * n.one) == 2 && trunc(-1.5 * n.one) == -1 && floor(-1.5 * n.one) == -2 && fract(n.after + 0.25) == 0.25;
    case 15: return as_type<uint>(n.one) == 0x3f800000u && as_type<float>(0x40000000) == 2 && as_type<int2>(float2(n.one)).y == 0x3f800000;
    case 16: return all(select(n.wide, float3(9), n.wide > 1.5) == float3(1, 9, 9)) && any(n.wide == 3.0) && !all(bool2(n.yes, !n.yes));
    case 17: return dot(n.wide, float3(n.packed)) == 38 && near(cross(n.wide, float3(n.packed)), float3(-4, 8, -4)) && near(length(normalize(n.wide)), 1);
    case 18: return near(reflect(float3(1, -1, 0) * n.one, float3(0, n.after, 0)), float3(1, 1, 0)) && near(distance(n.wide, float3(1, 2, 5)), 2);
    case 19: return near(pow(n.after, 1.5), 8) && near(exp2(n.after), 16) && near(log2(n.after), 2) && near(rsqrt(n.after), 0.5) && near(exp10(n.one), 10);
    case 20: return table[n.counts[1] - 1].w == 8 && table[int(n.one)].y == 3;
    case 21: return first_over(n.counts, 0) == 1 && first_over(&n.counts[1], 5) == -1;
    case 22: {
        float3x3 turn = float3x3(float3(0, 1, 0), float3(-1, 0, 0), float3(0, 0, n.one));
        return all(turn * float3(1, 0, 0) == float3(0, 1, 0)) && transpose(turn)[0][1] == -1 && determinant(turn) == 1 && (turn * 2.0)[2][2] == 2;
    }
    case 23: {
        int steps = 0;
        switch (n.counts[1]) {
        case 1: steps += 100;
        case 2:
        case 3: steps += 1;
        case 4: steps += 10; break;
        default: steps += 1000;
        }
        return steps == 11;
    }
    case 24: {
        Pair pair = {.second = {n.counts[1], 2}};
        Pair other = pair;
        other.second.x = 9;
        return pair.first == 0 && pair.second.x == 3 && other.second.y == 2 && other.second.x == 9;
    }
    case 25: return overload(n.one) == 1 && overload(n.counts[1]) == 2;
    case 26: {
        int i = 5, j = i++ + ++i;
        i ^= 3;
        return j == 12 && i == 4 && (i, j) == 12 && -i == ~3;
    }
    case 27: return has_option;
    case 28: {
        if (is_on) return extra == 2.5;
        return false;
    }
    case 29: return picture.get_width() == 2 && picture.get_height() == 2 && all(picture.read(uint2(1, 0)) == float4(0, 1, 0, 1));
    case 30: return whole.read(uint2(1, 1)).x == 77 && whole.read(uint2(0, 0)).x == 5;
    case 31: return all(picture.sample(exact, float2(2.25, -0.25)) == float4(0, 0, 1, 1));
    case 32: return near(picture.sample(smooth_sampler, float2(0.25), int2(0, 1)).b, 1);
    case 33: return fmod(-7.5 * n.one, 2.0) == -1.5 && copysign(3.0, n.halves.y) == -3 && saturate(n.after) == 1 && sign(n.halves.y) == -1 && smoothstep(0.0, 2.0, n.one) == 0.5;
    case 34: return abs(picture.sample(smooth_sampler, float2(0.5), level(0)).r - 0.5) < 0.01; // filters are not exact
    case 35: return !has_missing && optional(n.one, 5.0) == 1;
    case 36: return near(fast::sin(M_PI_2_F * n.one), 1) && near(precise::cos(M_PI_F * n.one), -1) && n.one < INFINITY && isnan(NAN * n.one) && M_PI_H > 3.1h;
    default: return false;
    }
}

struct Corner {
    float2 place [[attribute(0)]];
    Color color [[attribute(3)]];
};
struct Between {
    float4 place [[position]];
    half4 color [[user(tint)]];
    float2 part;
    uint count [[flat]];
};
// The same values in another order, and one that nobody gives.
struct Arrived {
    float2 part;
    uint count [[flat]];
    float4 pixel [[position]];
    half4 color [[user(tint)]];
};
// A color that is alone needs no number, and what a missing constant names is not there.
struct Lone {
    float4 color;
    float4 other [[color(1), function_constant(missing)]];
};
struct Colors {
    half4 color [[color(slot)]];
};

vertex Between corners(Corner corner [[stage_in]], uint vertex_number [[vertex_id]], uint instance [[instance_id]]) {
    Between result;
    result.place = float4(corner.place, 0.0, 1.0);
    result.color = corner.color;
    result.part = corner.place * 0.5 + 0.5;
    result.count = instance + 40;
    if (vertex_number > 100) result.place = 0;
    return result;
}
// `whole` and the sampler have no numbers, so they get the first ones that are free.
[[fragment, early_fragment_tests]] Lone checks(Arrived from [[stage_in]], constant Numbers &numbers [[buffer(2)]], texture2d<float> picture [[texture(1)]],
                                               texture2d<uint, access::read> whole, sampler smooth_sampler, constant float &none [[buffer(2), function_constant(missing)]]) {
    const int number = int(from.pixel.x);
    return {check(number, numbers, picture, whole, smooth_sampler) ? float4(0, 1, 0, 1) : float4(1, 0, float(number) / 255.0, 1)};
}
// Pixels as they are, from the corner on.
vertex float4 everywhere(uint number [[vertex_id]]) { return float4(number == 1 ? 3.0 : -1.0, number == 2 ? 3.0 : -1.0, 0.0, 1.0); }
fragment float4 show(float4 place [[position]], texture2d<float> picture [[texture(0)]]) { return picture.read(uint2(place.xy)); }
fragment Colors paint(Arrived from [[stage_in]], constant Numbers &nobody [[buffer(7)]]) {
    if ((from.part.x > 2.0 ? nobody.one : 0.0) != 0.0 || (from.part.x > 2.0 && nobody.yes)) return {half4(1)};
    if (from.pixel.x < 8.0) discard_fragment();
    // The color, how far right and down, and 40.
    return {half4(from.color.r, half2(from.part), half(from.count) / 255.0h)};
}

struct Written {
    float3 wide;       // 0
    float after;       // 16
    half2 halves;      // 20
    uchar bytes[4];    // 24
    int2 pair;         // 32
    packed_float3 packed; // 40
    short minus;       // 52
    bool yes;          // 54
    float2x2 square;   // 56
    Pair part;         // 72
};
void add_to(device uint *values, uint number) { values[number] += number; }
void swap(device int2 &pair) { pair = pair.yx; }
// Each thread has its own structure, and leaves some of the numbers in it as they were.
[[max_total_threads_per_threadgroup(16)]]
kernel void write_numbers(device Written *all [[buffer(0)]], constant Numbers &from [[buffer(1)]], device uint *counts [[buffer(2)]], uint number [[thread_position_in_grid]]) {
    device Written &own = all[number];
    own.wide = from.wide * float(number + 1);
    own.halves.y = from.halves.y;
    own.bytes[1] = from.bytes[number % 4];
    swap(own.pair);
    own.packed = float3(from.packed);
    own.minus += from.minus;
    own.yes = from.yes;
    own.square = from.square;
    own.part = {from.after, int2(from.counts[0], number)};
    device uint *last = 2 + counts;
    last += number;
    add_to(last - 1u - number, number);
}

struct Place {
    uint2 grid, inside;
    uint index;
    uint2 group, threads, all_threads;
    ushort3 groups;
    uint2 asked;
};
kernel void write_places(device Place *places [[buffer(0)]], uint2 grid [[thread_position_in_grid]], ushort2 inside [[thread_position_in_threadgroup]],
                         uint index [[thread_index_in_threadgroup]], uint2 group [[threadgroup_position_in_grid]], uint2 threads [[threads_per_threadgroup]],
                         uint3 all_threads [[threads_per_grid]], ushort3 groups [[threadgroups_per_grid]], uint2 asked [[dispatch_threads_per_threadgroup]]) {
    places[grid.y * 16 + grid.x] = {grid, uint2(inside), index, group, threads, all_threads.xy, groups, asked};
}

kernel void write_pictures(uint2 at [[thread_position_in_grid]], constant uint2 &offset [[buffer(0)]], const device uchar4 *input [[buffer(1)]],
                           texture2d<float, access::write> plain [[texture(0)]], texture2d<float, access::write> encoded [[texture(1)]],
                           texture3d<float, access::write> volume [[texture(2)]], texture2d_array<float, access::write> layers [[texture(3)]],
                           texture2d<uint, access::read_write> counts [[texture(4)]]) {
    const float4 color = float4(input[at.y * 4 + at.x]) / 255.f;
    plain.write(color, at + offset);
    encoded.write(color, at);
    volume.write(color, uint3(at, 1));
    layers.write(color, at, 1);
    counts.write(counts.read(at) + counts.get_width() * 10 + counts.get_height(), at);
}
