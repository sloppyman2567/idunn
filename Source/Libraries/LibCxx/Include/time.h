#pragma once
#include <_types.h>
#define CLOCKS_PER_SEC ((clock_t)1000000)
typedef enum { CLOCK_REALTIME = 0, CLOCK_MONOTONIC_RAW = 4, CLOCK_MONOTONIC = 6, CLOCK_UPTIME_RAW = 8 } clockid_t;
#define CLOCK_REALTIME CLOCK_REALTIME
#define CLOCK_MONOTONIC_RAW CLOCK_MONOTONIC_RAW
#define CLOCK_MONOTONIC CLOCK_MONOTONIC
#define CLOCK_UPTIME_RAW CLOCK_UPTIME_RAW
#define TIME_UTC 1
__BEGIN_DECLS
clock_t clock(void);
double difftime(time_t end, time_t start);
time_t mktime(struct tm *date), time(time_t *result);
char *asctime(const struct tm *date), *ctime(const time_t *time);
struct tm *gmtime(const time_t *time), *localtime(const time_t *time);
struct tm *localtime_r(const time_t *time, struct tm *result);
size_t strftime(char *text, size_t size, const char *format, const struct tm *date);
size_t strftime_l(char *text, size_t size, const char *format, const struct tm *date, locale_t locale);
int clock_gettime(clockid_t clock, struct timespec *time);
int clock_getres(clockid_t clock, struct timespec *resolution);
int nanosleep(const struct timespec *time, struct timespec *rest), timespec_get(struct timespec *time, int base);
__END_DECLS
