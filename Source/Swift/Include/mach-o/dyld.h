#pragma once
#include <_types.h>
#include <mach-o/loader.h>
__BEGIN_DECLS
void _dyld_register_func_for_add_image(void (*function)(const struct mach_header *header, intptr_t slide));
uint32_t _dyld_image_count(void);
const struct mach_header *_dyld_get_image_header(uint32_t index);
const char *_dyld_get_image_name(uint32_t index);
int _NSGetExecutablePath(char *path, uint32_t *size);
__END_DECLS
