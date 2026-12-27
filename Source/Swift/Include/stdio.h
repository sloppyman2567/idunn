#pragma once
#include_next <stdio.h>
// Swift only shows types whose size is known. This is the size on macOS.
struct __sFILE {
    void *contents[19];
};
__BEGIN_DECLS
long getline(char **line, size_t *size, FILE *stream);
int asprintf(char **result, const char *format, ...);
int vdprintf(int file, const char *format, va_list arguments);
__END_DECLS
