// CommonCrypto in libSystem. Returns 42, or 1 after printing the line of the check that failed.
#include <stddef.h>
#include <stdint.h>

int printf(const char *pattern, ...);
int snprintf(char *text, size_t size, const char *pattern, ...);
int memcmp(const void *left, const void *right, size_t size);
void *memset(void *to, int value, size_t size);

// The sizes of the contexts in CommonDigest.h.
typedef struct { uint32_t words[23]; } CC_MD5_CTX;
typedef struct { uint32_t words[24]; } CC_SHA1_CTX;
typedef struct { uint32_t words[26]; } CC_SHA256_CTX;
typedef struct { uint64_t words[26]; } CC_SHA512_CTX;
#define DIGEST(name, context)                                                                      \
    int CC_##name##_Init(context *), CC_##name##_Update(context *, const void *, uint32_t);        \
    int CC_##name##_Final(uint8_t *, context *);                                                   \
    uint8_t *CC_##name(const void *, uint32_t, uint8_t *);
DIGEST(MD5, CC_MD5_CTX) DIGEST(SHA1, CC_SHA1_CTX) DIGEST(SHA224, CC_SHA256_CTX) DIGEST(SHA256, CC_SHA256_CTX)
DIGEST(SHA384, CC_SHA512_CTX) DIGEST(SHA512, CC_SHA512_CTX)
void CCHmac(uint32_t kind, const void *key, size_t key_size, const void *data, size_t size, void *result);
typedef struct cryptor *Cryptor;
int CCCrypt(uint32_t, uint32_t, uint32_t, const void *, size_t, const void *, const void *, size_t, void *, size_t, size_t *);
int CCCryptorCreate(uint32_t, uint32_t, uint32_t, const void *, size_t, const void *, Cryptor *);
int CCCryptorCreateWithMode(uint32_t, uint32_t, uint32_t, uint32_t, const void *, const void *, size_t, const void *, size_t, int, uint32_t, Cryptor *);
int CCCryptorUpdate(Cryptor, const void *, size_t, void *, size_t, size_t *), CCCryptorFinal(Cryptor, void *, size_t, size_t *);
int CCCryptorRelease(Cryptor);

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s\n", __LINE__, #condition);                                         \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)

static int is(const uint8_t *bytes, const char *expected) {
    char text[3];
    for (size_t i = 0; expected[2 * i]; i++) {
        snprintf(text, sizeof text, "%02x", bytes[i]);
        if (memcmp(text, expected + 2 * i, 2)) return 0;
    }
    return 1;
}

// MD5, SHA-1, SHA-224, SHA-256, SHA-384 and SHA-512 of "abc" (RFC 1321 and FIPS 180).
static const char *const of_abc[] = {
    "900150983cd24fb0d6963f7d28e17f72",
    "a9993e364706816aba3e25717850c26c9cd0d89d",
    "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7",
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
    "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
};
// Of 1,000 times the letter a, in pieces of every size.
static const char *const of_many[] = {
    "cabe45dcc9ae5b66ba86600cca6b8ba8",
    "291e9a6c66994949b57ba5e650361e98fc36b1ba",
    "4e8f0ce90b64661a2b5e84be6d93a7d9b76871062f1814433d04a03d",
    "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3",
    "f54480689c6b0b11d0303285d9a81b21a93bca6ba5a1b4472765dca4da45ee328082d469c650cd3b61b16d3266ab8ced",
    "67ba5535a46e3f86dbfbed8cbbaf0125c76ed549ff8b0b9e03e0c88cf90fa634fa7b12b47d77b694de488ace8d9a65967dc96df599727d3292a8d9d447709c97",
};
// Of the results for 0 to 200 times the letter a, one after the other.
static const char *const of_lengths[] = {
    "d2a4f9fd5d451c0381f758277052e173",
    "f6f332e8f89c35ee3df74d34ef8fda777d9647b9",
    "b4f78556c927d77560b36854b254bc7c7b7d1a8d2eaa3adefae563ce",
    "1be2d7d291484baf4c78d463a65b40a26c255b1946e5205eac8edad606a76fdd",
    "dafd7e1fc31a08ef2bd8d91c33ba9d9eed32dc194766bc1e344108ad078b69816a5bc149fa3e5b0570ef7846cbc7a0a8",
    "99edc1c2f06372650e1a60627261ea206bf1eaa7dead990ff22d9092cd86b95b18b0a04ba6397c9ef433dc2e990a750171db10f39ecf6a8c773f37f5c0f9f43e",
};
// RFC 2202 and RFC 4231, cases 2 and 6 (its key is used for the older functions too).
static const char *const of_jefe[] = {
    "750c783e6ab0b503eaa86e310a5db738",
    "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79",
    "a30e01098bc6dbbf45690f3a7e9e6d0f8bbea2a39e6148008fd05e44",
    "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
    "af45d2e376484031617f78d2b58a6b1b9c7ef464f5a01b47e42ec3736322445e8e2240ca5e69e2c78b3239ecfab21649",
    "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737",
};
static const char *const of_long_key[] = {
    "bfecaf4efff90a3a668f3922fec3762d",
    "90d0dace1c1bdc957339307803160335bde6df2b",
    "95e9a0db962095adaebe9b2d6f0dbce2d499f112f2d2b7273fa6870e",
    "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54",
    "4ece084485813e9088d2c63a041bc5b44f9ef1012a2b588f3cd11f05033ac4c60c2ef6ab4030fe8296248df163f44952",
    "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f3526b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598",
};

static int check_digests(void) {
    uint8_t result[65], many[1000];
    int i = 0;
    memset(many, 'a', sizeof many);
#define TRY(name, context, size)                                                                   \
    result[size] = 0x5a;                                                                           \
    CHECK(CC_##name("abc", 3, result) == result && is(result, of_abc[i]) && result[size] == 0x5a); \
    for (uint32_t piece = 1; piece <= 150; piece++) {                                              \
        struct { context context; uint32_t after; } it = {.after = 7};                             \
        CHECK(CC_##name##_Init(&it.context) == 1);                                                 \
        for (uint32_t at = 0; at < 1000; at += piece) {                                            \
            CHECK(CC_##name##_Update(&it.context, many + at, 1000 - at < piece ? 1000 - at : piece) == 1); \
        }                                                                                          \
        CHECK(CC_##name##_Final(result, &it.context) == 1 && is(result, of_many[i]) && it.after == 7); \
    }                                                                                              \
    {                                                                                              \
        context all;                                                                               \
        CC_##name##_Init(&all);                                                                    \
        for (uint32_t length = 0; length <= 200; length++) CC_##name##_Update(&all, CC_##name(many, length, result), size); \
        CHECK(CC_##name##_Final(result, &all) == 1 && is(result, of_lengths[i]));                  \
    }                                                                                              \
    i++;
    TRY(MD5, CC_MD5_CTX, 16)
    TRY(SHA1, CC_SHA1_CTX, 20)
    TRY(SHA224, CC_SHA256_CTX, 28)
    TRY(SHA256, CC_SHA256_CTX, 32)
    TRY(SHA384, CC_SHA512_CTX, 48)
    TRY(SHA512, CC_SHA512_CTX, 64)
    CHECK(is(CC_MD5(NULL, 0, result), "d41d8cd98f00b204e9800998ecf8427e"));
    uint8_t key[131];
    memset(key, 0xaa, sizeof key);
    static const uint32_t kinds[] = {1, 0, 5, 2, 3, 4};
    const char *text = "Test Using Larger Than Block-Size Key - Hash Key First";
    for (i = 0; i < 6; i++) {
        CCHmac(kinds[i], "Jefe", 4, "what do ya want for nothing?", 28, result);
        CHECK(is(result, of_jefe[i]));
        CCHmac(kinds[i], key, sizeof key, text, 54, result);
        CHECK(is(result, of_long_key[i]));
    }
    return 1;
}

// NIST SP 800-38A, appendix F.
static const uint8_t text[64] = {
    0x6b, 0xc1, 0xbe, 0xe2, 0x2e, 0x40, 0x9f, 0x96, 0xe9, 0x3d, 0x7e, 0x11, 0x73, 0x93, 0x17, 0x2a,
    0xae, 0x2d, 0x8a, 0x57, 0x1e, 0x03, 0xac, 0x9c, 0x9e, 0xb7, 0x6f, 0xac, 0x45, 0xaf, 0x8e, 0x51,
    0x30, 0xc8, 0x1c, 0x46, 0xa3, 0x5c, 0xe4, 0x11, 0xe5, 0xfb, 0xc1, 0x19, 0x1a, 0x0a, 0x52, 0xef,
    0xf6, 0x9f, 0x24, 0x45, 0xdf, 0x4f, 0x9b, 0x17, 0xad, 0x2b, 0x41, 0x7b, 0xe6, 0x6c, 0x37, 0x10,
};
#define KEY_128 "\x2b\x7e\x15\x16\x28\xae\xd2\xa6\xab\xf7\x15\x88\x09\xcf\x4f\x3c"
#define KEY_192 "\x8e\x73\xb0\xf7\xda\x0e\x64\x52\xc8\x10\xf3\x2b\x80\x90\x79\xe5\x62\xf8\xea\xd2\x52\x2c\x6b\x7b"
#define KEY_256 "\x60\x3d\xeb\x10\x15\xca\x71\xbe\x2b\x73\xae\xf0\x85\x7d\x77\x81\x1f\x35\x2c\x07\x3b\x61\x08\xd7\x2d\x98\x10\xa3\x09\x14\xdf\xf4"
enum { ENCRYPT, DECRYPT, AES = 0, DES = 1, PADDING = 1, ECB_MODE = 2, CTR = 4, CFB = 3 };
enum { WRONG_ARGUMENT = -4300, TOO_SMALL = -4301, NOT_ALIGNED = -4303, NOT_DECODED = -4304, NOT_THERE = -4305, WRONG_KEY_SIZE = -4310 };

static int check_ciphers(void) {
    static const char cbc[] = "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b273bed6b8e3c1743b7116e69e222295163ff1caa1681fac09120eca307586e1a7";
    static const char ecb[] = "bd334f1d6e45f25ff712a214571fa5cc974104846d0ad3ad7734ecb3ecee4eefef7afd2270e2e60adce0ba2face6444e9a4b41ba738d6c72fb16691603c18e0e";
    static const char ctr[] = "601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c52b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6";
    static const char padded[] = "f58c4c04d6e5f1ba779eabfb5f7bfbd684354e280bfa27ef071b563dc89d0364"; // 20 bytes, by OpenSSL
    uint8_t start[16], counter[16], out[80], back[80];
    size_t moved = 0;
    for (int i = 0; i < 16; i++) start[i] = (uint8_t)i, counter[i] = (uint8_t)(0xf0 + i);

    CHECK(CCCrypt(ENCRYPT, AES, 0, KEY_128, 16, start, text, 64, out, 64, &moved) == 0 && moved == 64 && is(out, cbc));
    CHECK(CCCrypt(DECRYPT, AES, 0, KEY_128, 16, start, out, 64, out, 64, &moved) == 0 && moved == 64 && !memcmp(out, text, 64)); // in place
    CHECK(CCCrypt(ENCRYPT, AES, ECB_MODE, KEY_192, 24, start, text, 64, out, 64, &moved) == 0 && is(out, ecb));
    CHECK(CCCrypt(DECRYPT, AES, ECB_MODE, KEY_192, 24, NULL, out, 64, back, 64, &moved) == 0 && !memcmp(back, text, 64));

    CHECK(CCCrypt(ENCRYPT, AES, PADDING, KEY_256, 32, start, text, 20, out, 31, &moved) == TOO_SMALL && moved == 32);
    CHECK(CCCrypt(ENCRYPT, AES, PADDING, KEY_256, 32, start, text, 20, out, 32, &moved) == 0 && moved == 32 && is(out, padded));
    CHECK(CCCrypt(DECRYPT, AES, PADDING, KEY_256, 32, start, out, 32, back, 32, &moved) == 0 && moved == 20 && !memcmp(back, text, 20));
    CHECK(CCCrypt(DECRYPT, AES, PADDING, KEY_256, 32, start, out, 31, back, 32, &moved) == NOT_ALIGNED);
    CHECK(CCCrypt(DECRYPT, AES, PADDING, KEY_256, 32, start, out, 16, back, 32, &moved) == NOT_DECODED);
    CHECK(CCCrypt(ENCRYPT, AES, 0, KEY_256, 32, start, text, 20, out, 32, &moved) == NOT_ALIGNED);
    CHECK(CCCrypt(ENCRYPT, AES, PADDING, KEY_256, 32, NULL, text, 48, out, 64, &moved) == 0 && moved == 64); // a whole block of padding

    // In pieces of every size, forwards and backwards.
    for (int kind = 0; kind < 3; kind++) {
        for (size_t piece = 1; piece <= 40; piece++) {
            for (int way = ENCRYPT; way <= DECRYPT; way++) {
                Cryptor cryptor;
                size_t size = way == ENCRYPT ? 61 : moved, done = 0;
                if (kind == 2) CHECK(CCCryptorCreateWithMode((uint32_t)way, CTR, AES, 0, counter, KEY_256, 32, NULL, 0, 0, 2, &cryptor) == 0);
                else CHECK(CCCryptorCreate((uint32_t)way, AES, kind ? PADDING | ECB_MODE : PADDING, KEY_128, 16, start, &cryptor) == 0);
                for (size_t at = 0; at < size; at += piece) {
                    size_t taken = size - at < piece ? size - at : piece;
                    CHECK(CCCryptorUpdate(cryptor, (way == ENCRYPT ? text : out) + at, taken, (way == ENCRYPT ? out : back) + done, 80 - done, &moved) == 0);
                    done += moved;
                }
                if (kind != 2) CHECK(CCCryptorFinal(cryptor, back, 0, &moved) == TOO_SMALL);
                CHECK(CCCryptorFinal(cryptor, (way == ENCRYPT ? out : back) + done, 80 - done, &moved) == 0 && CCCryptorRelease(cryptor) == 0);
                moved += done;
                if (way == ENCRYPT) CHECK(moved == (kind == 2 ? 61 : 64));
                else CHECK(moved == 61 && !memcmp(back, text, 61));
            }
        }
    }
    Cryptor cryptor;
    CHECK(CCCryptorCreateWithMode(ENCRYPT, CTR, AES, 0, counter, KEY_256, 32, NULL, 0, 0, 2, &cryptor) == 0);
    CHECK(CCCryptorUpdate(cryptor, text, 64, out, 64, &moved) == 0 && moved == 64 && is(out, ctr) && CCCryptorRelease(cryptor) == 0);

    CHECK(CCCryptorCreate(ENCRYPT, AES, 0, KEY_128, 15, start, &cryptor) == WRONG_KEY_SIZE && !cryptor);
    CHECK(CCCryptorCreate(ENCRYPT, AES, 0, NULL, 16, start, &cryptor) == WRONG_ARGUMENT);
    CHECK(CCCryptorCreate(ENCRYPT, DES, 0, KEY_128, 8, start, &cryptor) == NOT_THERE);
    CHECK(CCCryptorCreateWithMode(ENCRYPT, CFB, AES, 0, start, KEY_128, 16, NULL, 0, 0, 0, &cryptor) == NOT_THERE);
    CHECK(CCCryptorRelease(NULL) == 0 && CCCryptorUpdate(NULL, text, 1, out, 1, &moved) == WRONG_ARGUMENT);
    return 1;
}

int main(void) { return check_digests() && check_ciphers() ? 42 : 1; }
