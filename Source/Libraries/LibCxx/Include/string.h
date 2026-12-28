#pragma once
#include <_types.h>
__BEGIN_DECLS
void *memchr(const void *data, int value, size_t size);
int memcmp(const void *left, const void *right, size_t size);
void *memcpy(void *to, const void *from, size_t size);
void *memmove(void *to, const void *from, size_t size);
void *memset(void *to, int value, size_t size);
int memset_s(void *to, size_t room, int value, size_t size);
char *strcat(char *to, const char *from);
char *strchr(const char *text, int c);
int strcmp(const char *left, const char *right);
int strcoll(const char *left, const char *right);
char *strcpy(char *to, const char *from);
size_t strcspn(const char *text, const char *set);
char *strdup(const char *text);
char *strerror(int error);
int strerror_r(int error, char *text, size_t size);
size_t strlen(const char *text);
char *strncat(char *to, const char *from, size_t limit);
int strncmp(const char *left, const char *right, size_t limit);
char *strncpy(char *to, const char *from, size_t limit);
char *strpbrk(const char *text, const char *set);
char *strrchr(const char *text, int c);
size_t strspn(const char *text, const char *set);
char *strstr(const char *text, const char *part);
char *strtok(char *text, const char *separators);
size_t strxfrm(char *to, const char *from, size_t size);
int strcoll_l(const char *left, const char *right, locale_t locale);
size_t strxfrm_l(char *to, const char *from, size_t size, locale_t locale);
__END_DECLS
