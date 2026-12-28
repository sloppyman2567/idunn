// CommonCrypto's digests (CommonDigest.h) and HMAC (CommonHMAC.h): MD5 of RFC 1321, the
// SHA functions of FIPS 180-4 and RFC 2104.
#include "LibSystem.h"

// CCHmacContext has only the alignment of 32-bit words.
typedef uint64_t word64 __attribute__((aligned(4)));

// The first 64 bits after the point of the cube roots of the first 80 prime numbers. SHA-1
// has its own, and those of SHA-256 are the upper halves of the first 64.
static const uint64_t cube_roots[80] = {
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
    0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
    0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
    0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
    0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
    0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
    0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
    0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
    0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
    0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
    0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
};
// The same of the square roots of the first 8, and of the next 8.
static const uint64_t start_512[8] = {
    0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
    0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
};
static const uint64_t start_384[8] = {
    0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939,
    0x67332667ffc00b31, 0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4,
};
static const uint32_t start_sha1[5] = {0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0}; // MD5 has the first four
// 2^32 times the sines of 1 to 64.
static const uint32_t sines[64] = {
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
};

#define LEFT(x, n) ((x) << (n) | (x) >> (32 - (n)))
#define RIGHT(x, n) ((x) >> (n) | (x) << (8 * sizeof(x) - (n)))
#define CHOOSE(x, y, z) (((x) & (y)) ^ (~(x) & (z)))
#define MOST(x, y, z) (((x) & (y)) ^ ((x) & (z)) ^ ((y) & (z)))

static void add_md5(void *to, const uint8_t *block) {
    static const uint8_t turns[4][4] = {{7, 12, 17, 22}, {5, 9, 14, 20}, {4, 11, 16, 23}, {6, 10, 15, 21}};
    uint32_t *state = to, a = state[0], b = state[1], c = state[2], d = state[3], words[16];
    memcpy(words, block, sizeof words);
    for (unsigned i = 0; i < 64; i++) {
        uint32_t mixed = i < 16 ? CHOOSE(b, c, d) : i < 32 ? CHOOSE(d, b, c) : i < 48 ? b ^ c ^ d : c ^ (b | ~d);
        unsigned from = (i < 16 ? i : i < 32 ? 5 * i + 1 : i < 48 ? 3 * i + 5 : 7 * i) % 16;
        uint32_t sum = a + mixed + sines[i] + words[from];
        a = d, d = c, c = b;
        b += LEFT(sum, turns[i / 16][i % 4]);
    }
    state[0] += a, state[1] += b, state[2] += c, state[3] += d;
}

static void add_sha1(void *to, const uint8_t *block) {
    static const uint32_t constants[4] = {0x5a827999, 0x6ed9eba1, 0x8f1bbcdc, 0xca62c1d6};
    uint32_t *state = to, words[80], a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
    memcpy(words, block, 64);
    for (unsigned i = 0; i < 80; i++) {
        words[i] = i < 16 ? __builtin_bswap32(words[i]) : LEFT(words[i - 3] ^ words[i - 8] ^ words[i - 14] ^ words[i - 16], 1);
        uint32_t mixed = i < 20 ? CHOOSE(b, c, d) : i >= 40 && i < 60 ? MOST(b, c, d) : b ^ c ^ d;
        uint32_t sum = LEFT(a, 5) + mixed + e + constants[i / 20] + words[i];
        e = d, d = c, c = LEFT(b, 30), b = a, a = sum;
    }
    state[0] += a, state[1] += b, state[2] += c, state[3] += d, state[4] += e;
}

// SHA-256 and SHA-512 differ in the size of words, the rounds and how far bits turn.
#define SHA2(name, word, stored, rounds, swap, constant, A, B, C, D, E, F, G, H, I, J, K, L)                     \
    static void name(void *to, const uint8_t *block) {                                                           \
        stored *state = to;                                                                                      \
        word words[rounds], v[8];                                                                                \
        memcpy(words, block, 16 * sizeof(word));                                                                 \
        for (unsigned i = 0; i < 8; i++) v[i] = state[i];                                                        \
        for (unsigned i = 0; i < rounds; i++) {                                                                  \
            if (i < 16) {                                                                                        \
                words[i] = swap(words[i]);                                                                       \
            } else {                                                                                             \
                word x = words[i - 15], y = words[i - 2];                                                        \
                words[i] = words[i - 16] + (RIGHT(x, G) ^ RIGHT(x, H) ^ x >> I) + words[i - 7] +                 \
                           (RIGHT(y, J) ^ RIGHT(y, K) ^ y >> L);                                                 \
            }                                                                                                    \
            word a = v[0], e = v[4];                                                                             \
            word one = v[7] + (RIGHT(e, D) ^ RIGHT(e, E) ^ RIGHT(e, F)) + CHOOSE(e, v[5], v[6]) +                \
                       (word)(constant) + words[i];                                                              \
            word two = (RIGHT(a, A) ^ RIGHT(a, B) ^ RIGHT(a, C)) + MOST(a, v[1], v[2]);                          \
            for (unsigned k = 7; k; k--) v[k] = v[k - 1];                                                        \
            v[4] += one;                                                                                         \
            v[0] = one + two;                                                                                    \
        }                                                                                                        \
        for (unsigned i = 0; i < 8; i++) state[i] += v[i];                                                       \
    }
SHA2(add_sha256, uint32_t, uint32_t, 64, __builtin_bswap32, cube_roots[i] >> 32, 2, 13, 22, 6, 11, 25, 7, 18, 3, 17, 19, 10)
SHA2(add_sha512, uint64_t, word64, 80, __builtin_bswap64, cube_roots[i], 28, 34, 39, 14, 18, 41, 1, 8, 7, 19, 61, 6)

// ---- All of them ----

struct digest {
    unsigned words, result; // of the state, and bytes of the result
    int is_wide, is_md5;
    void (*add)(void *state, const uint8_t *block);
};
static const struct digest md5 = {4, 16, 0, 1, add_md5}, sha1 = {5, 20, 0, 0, add_sha1}, sha224 = {8, 28, 0, 0, add_sha256},
                           sha256 = {8, 32, 0, 0, add_sha256}, sha384 = {8, 48, 1, 0, add_sha512}, sha512 = {8, 64, 1, 0, add_sha512};

// Programs have the memory of a context, with the sizes in CommonDigest.h. There are the
// number of bytes so far, the state, and the bytes of a block that is not full.
struct parts {
    uint8_t *state, *block;
    unsigned size; // of a block
};
static struct parts parts(const struct digest *kind, void *context) {
    uint8_t *state = (uint8_t *)context + (kind->is_wide ? 16 : 8);
    return (struct parts){state, state + kind->words * (kind->is_wide ? 8 : 4), kind->is_wide ? 128 : 64};
}
static void start(const struct digest *kind, void *context) {
    struct parts to = parts(kind, context);
    memset(context, 0, (size_t)(to.block - (uint8_t *)context));
    for (unsigned i = 0; i < kind->words; i++) {
        uint64_t wide = kind == &sha224 || kind == &sha384 ? start_384[i] : start_512[i];
        uint32_t narrow = kind == &sha224 ? (uint32_t)wide : (uint32_t)(wide >> 32);
        if (kind->words < 8) narrow = start_sha1[i];
        if (kind->is_wide) memcpy(to.state + 8 * i, &wide, 8);
        else memcpy(to.state + 4 * i, &narrow, 4);
    }
}
static void add(const struct digest *kind, void *context, const void *data, size_t size) {
    struct parts to = parts(kind, context);
    const uint8_t *bytes = data;
    uint64_t count;
    memcpy(&count, context, sizeof count);
    unsigned held = count % to.size;
    count += size;
    memcpy(context, &count, sizeof count);
    if (held) {
        size_t taken = size < to.size - held ? size : to.size - held;
        memcpy(to.block + held, bytes, taken);
        bytes += taken, size -= taken;
        if (held + taken < to.size) return;
        kind->add(to.state, to.block);
    }
    for (; size >= to.size; bytes += to.size, size -= to.size) kind->add(to.state, bytes);
    if (size) memcpy(to.block, bytes, size);
}
static void finish(const struct digest *kind, void *context, uint8_t *result) {
    struct parts to = parts(kind, context);
    unsigned length = kind->is_wide ? 16 : 8;
    uint64_t count;
    memcpy(&count, context, sizeof count);
    unsigned held = count % to.size;
    to.block[held++] = 0x80;
    memset(to.block + held, 0, to.size - held);
    if (held > to.size - length) {
        kind->add(to.state, to.block);
        memset(to.block, 0, to.size);
    }
    uint64_t bits = kind->is_md5 ? count << 3 : __builtin_bswap64(count << 3);
    memcpy(to.block + to.size - 8, &bits, sizeof bits);
    if (kind->is_wide) to.block[to.size - 9] = (uint8_t)(count >> 61);
    kind->add(to.state, to.block);
    unsigned turned = kind->is_md5 ? 0 : kind->is_wide ? 7 : 3; // the first byte of a word is its highest
    for (unsigned i = 0; i < kind->result; i++) result[i] = to.state[i ^ turned];
    memset(context, 0, (size_t)(to.block + to.size - (uint8_t *)context));
}

#define DIGEST(name, kind)                                                                                       \
    EXPORT int CC_##name##_Init(void *context) {                                                                 \
        start(&kind, context);                                                                                   \
        return 1;                                                                                                \
    }                                                                                                            \
    EXPORT int CC_##name##_Update(void *context, const void *data, uint32_t size) {                              \
        add(&kind, context, data, size);                                                                         \
        return 1;                                                                                                \
    }                                                                                                            \
    EXPORT int CC_##name##_Final(uint8_t *result, void *context) {                                               \
        finish(&kind, context, result);                                                                          \
        return 1;                                                                                                \
    }                                                                                                            \
    EXPORT uint8_t *CC_##name(const void *data, uint32_t size, uint8_t *result) {                                \
        uint64_t context[26];                                                                                    \
        if (!result) return NULL;                                                                                \
        start(&kind, context);                                                                                   \
        add(&kind, context, data, size);                                                                         \
        finish(&kind, context, result);                                                                          \
        return result;                                                                                           \
    }
DIGEST(MD5, md5)
DIGEST(SHA1, sha1)
DIGEST(SHA224, sha224)
DIGEST(SHA256, sha256)
DIGEST(SHA384, sha384)
DIGEST(SHA512, sha512)

// ---- HMAC ----

// In the 384 bytes of a CCHmacContext.
struct hmac {
    uint32_t kind;
    uint8_t outer[128]; // the key for the second digest
    uint32_t inner[52];
};
_Static_assert(sizeof(struct hmac) <= 384, "CommonHMAC.h");
static const struct digest *const kinds[] = {&sha1, &md5, &sha256, &sha384, &sha512, &sha224}; // kCCHmacAlg...

EXPORT void CCHmacInit(struct hmac *hmac, uint32_t kind, const void *key, size_t size) {
    hmac->kind = kind;
    if (kind >= sizeof kinds / sizeof *kinds) return;
    const struct digest *digest = kinds[kind];
    unsigned block = parts(digest, hmac->inner).size;
    uint8_t inner[128];
    memset(hmac->outer, 0, sizeof hmac->outer);
    if (size > block) {
        start(digest, hmac->inner);
        add(digest, hmac->inner, key, size);
        finish(digest, hmac->inner, hmac->outer);
    } else if (size) {
        memcpy(hmac->outer, key, size);
    }
    for (unsigned i = 0; i < block; i++) {
        inner[i] = hmac->outer[i] ^ 0x36;
        hmac->outer[i] ^= 0x5c;
    }
    start(digest, hmac->inner);
    add(digest, hmac->inner, inner, block);
}
EXPORT void CCHmacUpdate(struct hmac *hmac, const void *data, size_t size) {
    if (hmac->kind < sizeof kinds / sizeof *kinds) add(kinds[hmac->kind], hmac->inner, data, size);
}
EXPORT void CCHmacFinal(struct hmac *hmac, void *result) {
    if (hmac->kind >= sizeof kinds / sizeof *kinds) return;
    const struct digest *digest = kinds[hmac->kind];
    uint8_t first[64];
    finish(digest, hmac->inner, first);
    start(digest, hmac->inner);
    add(digest, hmac->inner, hmac->outer, parts(digest, hmac->inner).size);
    add(digest, hmac->inner, first, digest->result);
    finish(digest, hmac->inner, result);
    memset(hmac, 0, sizeof *hmac);
}
EXPORT void CCHmac(uint32_t kind, const void *key, size_t key_size, const void *data, size_t size, void *result) {
    struct hmac hmac;
    CCHmacInit(&hmac, kind, key, key_size);
    CCHmacUpdate(&hmac, data, size);
    CCHmacFinal(&hmac, result);
}
