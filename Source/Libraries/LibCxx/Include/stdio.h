#pragma once
#include <_types.h>
typedef struct __sFILE FILE;
typedef off_t fpos_t;
#define EOF (-1)
#define BUFSIZ 1024
#define FILENAME_MAX 1024
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define _IOFBF 0
#define _IOLBF 1
#define _IONBF 2
#define stdin __stdinp
#define stdout __stdoutp
#define stderr __stderrp
__BEGIN_DECLS
extern FILE *__stdinp, *__stdoutp, *__stderrp;
void clearerr(FILE *stream);
int fclose(FILE *stream), feof(FILE *stream), ferror(FILE *stream), fflush(FILE *stream);
int fgetc(FILE *stream), getc(FILE *stream), getchar(void), ungetc(int c, FILE *stream);
int fputc(int c, FILE *stream), putc(int c, FILE *stream), putchar(int c);
int fputs(const char *text, FILE *stream), puts(const char *text);
char *fgets(char *text, int size, FILE *stream);
int fgetpos(FILE *stream, fpos_t *position), fsetpos(FILE *stream, const fpos_t *position);
FILE *fopen(const char *path, const char *mode), *freopen(const char *path, const char *mode, FILE *stream);
FILE *fdopen(int fd, const char *mode), *tmpfile(void);
size_t fread(void *data, size_t size, size_t count, FILE *stream);
size_t fwrite(const void *data, size_t size, size_t count, FILE *stream);
int fseek(FILE *stream, long offset, int whence), fseeko(FILE *stream, off_t offset, int whence);
long ftell(FILE *stream);
off_t ftello(FILE *stream);
void rewind(FILE *stream), perror(const char *text), setbuf(FILE *stream, char *buffer);
int setvbuf(FILE *stream, char *buffer, int mode, size_t size), fileno(FILE *stream);
void flockfile(FILE *stream), funlockfile(FILE *stream);
int getc_unlocked(FILE *stream), putc_unlocked(int c, FILE *stream);
int remove(const char *path), rename(const char *from, const char *to);
char *tmpnam(char *name);
int printf(const char *format, ...), fprintf(FILE *stream, const char *format, ...);
int sprintf(char *text, const char *format, ...), snprintf(char *text, size_t size, const char *format, ...);
int vprintf(const char *format, va_list arguments), vfprintf(FILE *stream, const char *format, va_list arguments);
int vsprintf(char *text, const char *format, va_list arguments);
int vsnprintf(char *text, size_t size, const char *format, va_list arguments);
int vasprintf(char **result, const char *format, va_list arguments);
int scanf(const char *format, ...), fscanf(FILE *stream, const char *format, ...);
int sscanf(const char *text, const char *format, ...), vscanf(const char *format, va_list arguments);
int vfscanf(FILE *stream, const char *format, va_list arguments);
int vsscanf(const char *text, const char *format, va_list arguments);
int snprintf_l(char *text, size_t size, locale_t locale, const char *format, ...);
int asprintf_l(char **result, locale_t locale, const char *format, ...);
__END_DECLS
