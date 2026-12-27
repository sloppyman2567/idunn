// Idunn's libiconv for the guest. Every program written in Rust names this
// library, but hardly any calls it. No conversion exists yet, so programs that
// ask for one get the answer for an encoding that is not known.
#include "../LibSystem/LibSystem.h"

EXPORT void *iconv_open(const char *to, const char *from) {
    (void)to;
    (void)from;
    errno = EINVAL;
    return (void *)-1;
}

// No descriptor is valid, because iconv_open never returns one.
EXPORT size_t iconv(void *conversion, char **restrict in, size_t *restrict in_left,
                    char **restrict out, size_t *restrict out_left) {
    (void)conversion, (void)in, (void)in_left, (void)out, (void)out_left;
    errno = EBADF;
    return (size_t)-1;
}
EXPORT int iconv_close(void *conversion) {
    (void)conversion;
    errno = EBADF;
    return -1;
}
