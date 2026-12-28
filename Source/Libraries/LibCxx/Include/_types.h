// The C interface of macOS, as far as libc++ and SQLite need it to be compiled. The names
// and sizes of types are those of macOS, because they become part of the names
// and layouts that C++ programs use. Our libSystem has the functions.
#pragma once

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#define __BEGIN_DECLS extern "C" {
#define __END_DECLS }
#else
#define __BEGIN_DECLS
#define __END_DECLS
#endif

typedef long ssize_t;
typedef long long off_t;
typedef int pid_t;
typedef unsigned uid_t, gid_t;
typedef unsigned short mode_t, nlink_t;
typedef int dev_t, blksize_t;
typedef unsigned long long ino_t;
typedef long long blkcnt_t;
typedef unsigned fsblkcnt_t, fsfilcnt_t;
typedef long time_t;
typedef unsigned long clock_t;
typedef int suseconds_t;
typedef int wint_t;
typedef unsigned wctype_t;
typedef int wctrans_t;
typedef unsigned mach_port_t;
typedef union {
    char __mbstate8[128];
    long long _mbstateL;
} __mbstate_t;
typedef __mbstate_t mbstate_t;
typedef struct _xlocale *locale_t;
struct timespec {
    time_t tv_sec;
    long tv_nsec;
};
struct timeval {
    time_t tv_sec;
    suseconds_t tv_usec;
};
struct tm {
    int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
    long tm_gmtoff;
    char *tm_zone;
};
struct lconv {
    char *decimal_point, *thousands_sep, *grouping, *int_curr_symbol, *currency_symbol;
    char *mon_decimal_point, *mon_thousands_sep, *mon_grouping, *positive_sign, *negative_sign;
    char int_frac_digits, frac_digits, p_cs_precedes, p_sep_by_space, n_cs_precedes, n_sep_by_space;
    char p_sign_posn, n_sign_posn, int_p_cs_precedes, int_n_cs_precedes, int_p_sep_by_space;
    char int_n_sep_by_space, int_p_sign_posn, int_n_sign_posn;
};
