// What clang's own library has for @available, which Apple's SDK would bring.
#include <stdint.h>

struct build_version {
    uint32_t platform, version;
};
extern "C" bool _availability_version_check(uint32_t count, const build_version versions[]);

#define HIDDEN extern "C" __attribute__((visibility("hidden")))
HIDDEN int32_t __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch) {
    build_version one = {platform, (major & 0xffff) << 16 | (minor & 0xff) << 8 | (patch & 0xff)};
    return _availability_version_check(1, &one);
}
// The second platform is Catalyst, which Idunn does not have.
HIDDEN int32_t __isPlatformOrVariantPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch,
                                                           uint32_t, uint32_t, uint32_t, uint32_t) {
    return __isPlatformVersionAtLeast(platform, major, minor, patch);
}
