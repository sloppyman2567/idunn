// CommonCrypto's ciphers (CommonCryptor.h): AES (FIPS 197) in the modes ECB, CBC and CTR
// of NIST SP 800-38A. Every ARM64 processor of Apple has the instructions for AES.
#include "LibSystem.h"

#include <arm_neon.h>

#define WITH_AES __attribute__((target("aes")))

// CommonCryptoError.h and CommonCryptor.h.
enum { SUCCESS, WRONG_ARGUMENT = -4300, TOO_SMALL = -4301, NO_MEMORY = -4302, NOT_ALIGNED = -4303, NOT_DECODED = -4304, NOT_THERE = -4305, WRONG_KEY_SIZE = -4310 };
enum { AES, LAST_ALGORITHM = 6 };
enum { WITH_PADDING = 1, WITH_ECB = 2 };
enum { ECB = 1, CBC, CFB, CTR, OFB = 7, XTS, RC4, CFB8 };
enum { BLOCK = 16 };

struct cryptor {
    uint8x16_t keys[15], chain; // the last block of CBC, or the counter
    unsigned rounds, mode, held;
    int decrypts, is_padded;
    uint8_t bytes[BLOCK]; // input that waits for the rest, or what is left of a block of CTR
};

// ---- Blocks ----

WITH_AES static uint32_t substitute(uint32_t word) {
    // The instruction also moves bytes between the columns, which are the same here.
    return vgetq_lane_u32(vreinterpretq_u32_u8(vaeseq_u8(vreinterpretq_u8_u32(vdupq_n_u32(word)), vdupq_n_u8(0))), 0);
}
WITH_AES static void expand_key(struct cryptor *cryptor, const uint8_t *key, size_t size) {
    uint32_t words[60];
    unsigned count = (unsigned)size / 4, constant = 1;
    cryptor->rounds = count + 6;
    memcpy(words, key, size);
    for (unsigned i = count; i < 4 * (cryptor->rounds + 1); i++) {
        uint32_t word = words[i - 1];
        if (i % count == 0) {
            word = substitute(word >> 8 | word << 24) ^ constant;
            constant = constant << 1 ^ (constant >> 7) * 0x11b;
        } else if (count == 8 && i % 8 == 4) {
            word = substitute(word);
        }
        words[i] = words[i - count] ^ word;
    }
    // Decryption with these instructions takes them backwards, and those in the middle changed.
    int backwards = cryptor->decrypts && cryptor->mode != CTR;
    for (unsigned i = 0; i <= cryptor->rounds; i++) {
        uint8x16_t round = vreinterpretq_u8_u32(vld1q_u32(words + 4 * (backwards ? cryptor->rounds - i : i)));
        cryptor->keys[i] = backwards && i && i < cryptor->rounds ? vaesimcq_u8(round) : round;
    }
    memset(words, 0, sizeof words);
    __asm__ volatile("" : : "r"(words) : "memory"); // so that the compiler keeps this
}
WITH_AES static uint8x16_t encrypt(const struct cryptor *cryptor, uint8x16_t block) {
    unsigned last = cryptor->rounds - 1;
    for (unsigned i = 0; i < last; i++) block = vaesmcq_u8(vaeseq_u8(block, cryptor->keys[i]));
    return veorq_u8(vaeseq_u8(block, cryptor->keys[last]), cryptor->keys[last + 1]);
}
WITH_AES static uint8x16_t decrypt(const struct cryptor *cryptor, uint8x16_t block) {
    unsigned last = cryptor->rounds - 1;
    for (unsigned i = 0; i < last; i++) block = vaesimcq_u8(vaesdq_u8(block, cryptor->keys[i]));
    return veorq_u8(vaesdq_u8(block, cryptor->keys[last]), cryptor->keys[last + 1]);
}
// One block of ECB or CBC, where `chain` is all zeros for ECB.
static uint8x16_t convert(const struct cryptor *cryptor, uint8x16_t block, uint8x16_t *chain) {
    uint8x16_t result = cryptor->decrypts ? veorq_u8(decrypt(cryptor, block), *chain) : encrypt(cryptor, veorq_u8(block, *chain));
    if (cryptor->mode == CBC) *chain = cryptor->decrypts ? block : result;
    return result;
}

static void count_up(struct cryptor *cryptor) {
    uint8_t counter[BLOCK];
    vst1q_u8(counter, cryptor->chain);
    for (int i = BLOCK - 1; i >= 0 && !++counter[i]; i--) {
    }
    cryptor->chain = vld1q_u8(counter);
}
static void stream(struct cryptor *cryptor, const uint8_t *in, size_t size, uint8_t *out) {
    for (size_t i = 0; i < size; i++) {
        if (!cryptor->held) {
            uint8x16_t next = encrypt(cryptor, cryptor->chain);
            count_up(cryptor);
            if (size - i >= BLOCK) {
                vst1q_u8(out + i, veorq_u8(vld1q_u8(in + i), next));
                i += BLOCK - 1;
                continue;
            }
            vst1q_u8(cryptor->bytes, next);
            cryptor->held = BLOCK;
        }
        out[i] = in[i] ^ cryptor->bytes[BLOCK - cryptor->held--];
    }
}

// ---- The interface ----

EXPORT int CCCryptorCreateWithMode(uint32_t decrypts, uint32_t mode, uint32_t algorithm, uint32_t padding, const void *start,
                                   const void *key, size_t key_size, const void *tweak, size_t tweak_size, int rounds, uint32_t options,
                                   struct cryptor **result) {
    (void)tweak, (void)tweak_size, (void)rounds, (void)options;
    if (!result || !key) return WRONG_ARGUMENT;
    *result = NULL;
    if (algorithm > LAST_ALGORITHM || decrypts > 1) return WRONG_ARGUMENT;
    if (algorithm != AES || (mode != ECB && mode != CBC && mode != CTR)) return NOT_THERE;
    if (key_size != 16 && key_size != 24 && key_size != 32) return WRONG_KEY_SIZE;
    struct cryptor *cryptor = malloc(sizeof *cryptor);
    if (!cryptor) return NO_MEMORY;
    memset(cryptor, 0, sizeof *cryptor);
    cryptor->mode = mode;
    cryptor->decrypts = decrypts != 0;
    cryptor->is_padded = padding == WITH_PADDING && mode != CTR;
    if (start && mode != ECB) cryptor->chain = vld1q_u8(start);
    expand_key(cryptor, key, key_size);
    *result = cryptor;
    return SUCCESS;
}
EXPORT int CCCryptorCreate(uint32_t decrypts, uint32_t algorithm, uint32_t options, const void *key, size_t key_size, const void *start,
                           struct cryptor **result) {
    return CCCryptorCreateWithMode(decrypts, options & WITH_ECB ? ECB : CBC, algorithm, options & WITH_PADDING, start, key, key_size, NULL, 0, 0, 0, result);
}
EXPORT int CCCryptorRelease(struct cryptor *cryptor) {
    if (!cryptor) return SUCCESS;
    memset(cryptor, 0, sizeof *cryptor);
    __asm__ volatile("" : : "r"(cryptor) : "memory");
    free(cryptor);
    return SUCCESS;
}

// The most bytes that come out for `size` more bytes of input.
EXPORT size_t CCCryptorGetOutputLength(struct cryptor *cryptor, size_t size, _Bool is_last) {
    if (!cryptor || cryptor->mode == CTR) return size;
    size_t total = cryptor->held + size;
    if (is_last) return cryptor->is_padded && !cryptor->decrypts ? total / BLOCK * BLOCK + BLOCK : total;
    // The last block has the padding, so it waits until the end.
    if (cryptor->is_padded && cryptor->decrypts && total) total--;
    return total / BLOCK * BLOCK;
}
EXPORT int CCCryptorUpdate(struct cryptor *cryptor, const void *data, size_t size, void *result, size_t room, size_t *moved) {
    const uint8_t *in = data;
    uint8_t *out = result;
    if (moved) *moved = 0;
    if (!cryptor) return WRONG_ARGUMENT;
    if (!size) return SUCCESS;
    size_t ready = CCCryptorGetOutputLength(cryptor, size, 0);
    if (moved) *moved = ready;
    if (ready > room) return TOO_SMALL;
    if (cryptor->mode == CTR) {
        stream(cryptor, in, size, out);
        return SUCCESS;
    }
    for (size_t done = 0; done < ready; done += BLOCK) {
        unsigned taken = BLOCK - cryptor->held;
        memcpy(cryptor->bytes + cryptor->held, in, taken);
        in += taken, size -= taken;
        cryptor->held = 0;
        vst1q_u8(out + done, convert(cryptor, vld1q_u8(cryptor->bytes), &cryptor->chain));
    }
    memcpy(cryptor->bytes + cryptor->held, in, size);
    cryptor->held += (unsigned)size;
    return SUCCESS;
}
EXPORT int CCCryptorFinal(struct cryptor *cryptor, void *result, size_t room, size_t *moved) {
    if (moved) *moved = 0;
    if (!cryptor || cryptor->mode == CTR) return SUCCESS;
    if (!cryptor->is_padded) return cryptor->held ? NOT_ALIGNED : SUCCESS;
    uint8_t block[BLOCK];
    uint8x16_t chain = cryptor->chain; // nothing changes if there is too little room
    unsigned size = BLOCK;
    if (cryptor->decrypts) {
        if (cryptor->held % BLOCK) return NOT_ALIGNED;
        if (!cryptor->held) return NOT_DECODED;
        vst1q_u8(block, convert(cryptor, vld1q_u8(cryptor->bytes), &chain));
        unsigned added = block[BLOCK - 1], wrong = added == 0 || added > BLOCK;
        for (unsigned i = 0; i < BLOCK; i++) wrong |= i < added && block[BLOCK - 1 - i] != added;
        if (wrong) return NOT_DECODED;
        size -= added;
    } else {
        memcpy(block, cryptor->bytes, cryptor->held);
        memset(block + cryptor->held, (int)(BLOCK - cryptor->held), BLOCK - cryptor->held);
        vst1q_u8(block, convert(cryptor, vld1q_u8(block), &chain));
    }
    if (size > room) return TOO_SMALL;
    if (result) memcpy(result, block, size);
    if (moved) *moved = size;
    cryptor->chain = chain;
    cryptor->held = 0;
    return SUCCESS;
}
EXPORT int CCCrypt(uint32_t decrypts, uint32_t algorithm, uint32_t options, const void *key, size_t key_size, const void *start, const void *data,
                   size_t size, void *result, size_t room, size_t *moved) {
    struct cryptor *cryptor;
    int error = CCCryptorCreate(decrypts, algorithm, options, key, key_size, start, &cryptor);
    if (error) return error;
    size_t needed = CCCryptorGetOutputLength(cryptor, size, 1), first = 0, last = 0;
    if (moved) *moved = needed;
    if (needed > room) {
        error = TOO_SMALL;
    } else if (!(error = CCCryptorUpdate(cryptor, data, size, result, room, &first))) {
        error = CCCryptorFinal(cryptor, (uint8_t *)result + first, room - first, &last);
        if (moved) *moved = first + last;
    }
    CCCryptorRelease(cryptor);
    return error;
}
