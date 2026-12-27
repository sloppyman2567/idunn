#pragma once
#include_next <stdio.h>
__BEGIN_DECLS
long getline(char **line, size_t *size, FILE *stream);
int asprintf(char **result, const char *format, ...);
__END_DECLS
