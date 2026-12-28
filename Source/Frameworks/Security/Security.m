// Random numbers, from libSystem's system random source.
#include "../Foundation/Foundation.h"

int CCRandomGenerateBytes(void *bytes, size_t count);
enum { errSecParam = -50 };

EXPORT const void *const kSecRandomDefault = NULL;
EXPORT int SecRandomCopyBytes(const void *random, size_t count, void *bytes) {
    if (random != kSecRandomDefault || (!bytes && count)) return errSecParam;
    return CCRandomGenerateBytes(bytes, count);
}
