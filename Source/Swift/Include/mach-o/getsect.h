#pragma once
#include <_types.h>
#include <mach-o/loader.h>
__BEGIN_DECLS
uint8_t *getsectiondata(const struct mach_header_64 *header, const char *segment, const char *section, unsigned long *size);
__END_DECLS
