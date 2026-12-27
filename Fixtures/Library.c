// The parts of libSystem that real programs needed: dates, math, users, paths,
// temporary files, locale objects and malloc zones. The first argument is an
// empty folder. Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
struct tm {
    int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
    long tm_gmtoff;
    const char *tm_zone;
};
struct passwd {
    char *pw_name, *pw_passwd;
    unsigned pw_uid, pw_gid;
    long pw_change;
    char *pw_class, *pw_gecos, *pw_dir, *pw_shell;
    long pw_expire;
};
struct zone {
    void *reserved[2];
    size_t (*size)(struct zone *zone, const void *pointer);
    void *(*malloc)(struct zone *zone, size_t size);
};
typedef struct file FILE;
int printf(const char *pattern, ...);
int strcmp(const char *left, const char *right);
size_t strlen(const char *text);
int setenv(const char *name, const char *value, int replace);
struct tm *localtime_r(const long *time, struct tm *out);
struct tm *gmtime_r(const long *time, struct tm *out);
long mktime(struct tm *date);
long timegm(struct tm *date);
size_t strftime(char *text, size_t size, const char *pattern, const struct tm *date);
char *strptime(const char *text, const char *pattern, struct tm *date);
double sin(double x), pow(double x, double y), frexp(double x, int *exponent), ldexp(double x, int exponent);
double modf(double x, double *whole), nextafter(double x, double y), lgamma_r(double x, int *sign), jn(int n, double x);
float sinf(float x);
long lround(double x);
struct passwd *getpwuid(unsigned id);
struct passwd *getpwnam(const char *name);
int getpwuid_r(unsigned id, struct passwd *result, char *buffer, size_t size, struct passwd **found);
int chdir(const char *path), symlink(const char *to, const char *from), mkdir(const char *path, unsigned short mode);
int mkstemp(char *path), close(int fd), access(const char *path, int mode), fclose(FILE *stream), fputs(const char *text, FILE *stream);
int statfs(const char *path, void *result), fseek(FILE *stream, long offset, int from), fgetc(FILE *stream);
char *realpath(const char *path, char *result), *getcwd(char *buffer, size_t size);
FILE *tmpfile(void), *freopen(const char *path, const char *mode, FILE *stream), *fopen(const char *path, const char *mode);
void qsort_r(void *data, size_t count, size_t size, void *argument, int (*order)(void *, const void *, const void *));
void *newlocale(int mask, const char *name, void *base), *uselocale(void *locale), free(void *pointer);
struct zone *malloc_default_zone(void);
int *__error(void);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)

static int check_dates(void) {
    // Zones as rules, so that the test needs no zone files.
    static const struct {
        const char *zone;
        long time;
        const char *text;
    } dates[] = {
        {"UTC", 0, "1970-01-01 00:00:00 UTC +0000 4 001 1970-W01"},
        {"UTC", -694696133, "1947-12-27 12:51:07 UTC +0000 6 361 1947-W52"},
        {"UTC", 253402300799, "9999-12-31 23:59:59 UTC +0000 5 365 9999-W52"},
        {"CET-1CEST,M3.5.0,M10.5.0/3", 1711846799, "2024-03-31 01:59:59 CET +0100 7 091 2024-W13"},
        {"CET-1CEST,M3.5.0,M10.5.0/3", 1711846800, "2024-03-31 03:00:00 CEST +0200 7 091 2024-W13"},
        {"CET-1CEST,M3.5.0,M10.5.0/3", 1729990800, "2024-10-27 02:00:00 CET +0100 7 301 2024-W43"},
        {"AEST-10AEDT,M10.1.0,M4.1.0/3", 1704067200, "2024-01-01 11:00:00 AEDT +1100 1 001 2024-W01"},
        {"<+0330>-3:30", 1609459200, "2021-01-01 03:30:00 +0330 +0330 5 001 2020-W53"},
    };
    char text[100];
    struct tm date;
    for (size_t i = 0; i < sizeof dates / sizeof *dates; i++) {
        setenv("TZ", dates[i].zone, 1);
        CHECK(localtime_r(&dates[i].time, &date));
        strftime(text, sizeof text, "%F %T %Z %z %u %j %G-W%V", &date);
        if (strcmp(text, dates[i].text)) printf("got %s\n", text);
        CHECK(strcmp(text, dates[i].text) == 0);
        CHECK(mktime(&date) == dates[i].time);
    }
    setenv("TZ", "CET-1CEST,M3.5.0,M10.5.0/3", 1);
    // The hour that comes twice, the one that is skipped, and fields that overflow.
    date = (struct tm){.tm_year = 124, .tm_mon = 9, .tm_mday = 27, .tm_hour = 2, .tm_min = 30, .tm_isdst = 1};
    CHECK(mktime(&date) == 1729989000);
    date.tm_isdst = 0;
    CHECK(mktime(&date) == 1729992600);
    date = (struct tm){.tm_year = 124, .tm_mon = 2, .tm_mday = 31, .tm_hour = 2, .tm_min = 30, .tm_isdst = -1};
    CHECK(mktime(&date) == 1711848600 && date.tm_hour == 3 && date.tm_isdst == 1);
    date = (struct tm){.tm_year = 123, .tm_mon = 13, .tm_mday = 30, .tm_sec = -1};
    CHECK(timegm(&date) == 1709251199 && date.tm_mon == 1 && date.tm_mday == 29);
    date = (struct tm){0};
    const char *rest = strptime("Thu, 05 Mar 2015 11:51:47 PM +0130!", "%a, %d %b %Y %I:%M:%S %p %z", &date);
    CHECK(rest && *rest == '!' && date.tm_hour == 23 && date.tm_yday == 63 && date.tm_wday == 4 && date.tm_gmtoff == 5400);
    CHECK(!strptime("2015-13", "%Y-%m", &date) && strftime(text, 4, "%Y", &date) == 0);
    long far = 0x7fffffffffffffff;
    CHECK(!gmtime_r(&far, &date) && *__error() == 84);
    return 1;
}

static int check_math(void) {
    volatile double one = 1, zero = 0; // keep the compiler from knowing the results
    int exponent, sign;
    double whole;
    CHECK(sin(one) == 0x1.aed548f090ceep-1 && sinf(1) == 0x1.aed548p-1f && pow(2 * one, 0.5) == 0x1.6a09e667f3bcdp+0);
    CHECK(frexp(-12 * one, &exponent) == -0.75 && exponent == 4 && frexp(5e-324, &exponent) == 0.5 && exponent == -1073);
    CHECK(ldexp(one, -1074) == 5e-324 && ldexp(one, 2000) == __builtin_inf() && ldexp(0x1p-1074, 2000) == 0x1p926);
    CHECK(modf(-2.5 * one, &whole) == -0.5 && whole == -2 && lround(-2.5 * one) == -3);
    CHECK(nextafter(zero, -1) == -5e-324 && nextafter(-one, 0) == -0x1.fffffffffffffp-1);
    CHECK(lgamma_r(-0.5 * one, &sign) > 1.26 && sign == -1 && jn(2, one) > 0.1149);
    // A new NaN is positive, as on ARM, and not negative, as on x86.
    CHECK(!__builtin_signbit(pow(-one, 0.5)));
    return 1;
}

static int by_place(void *order, const void *left, const void *right) {
    return ((int *)order)[*(const int *)left] - ((int *)order)[*(const int *)right];
}

static int check_files(const char *folder) {
    char path[1024], small[8];
    CHECK(chdir(folder) == 0 && mkdir("a", 0755) == 0 && mkdir("a/b", 0755) == 0);
    CHECK(symlink("a/b", "short") == 0 && symlink("../..", "a/b/up") == 0 && symlink("loop", "loop") == 0);
    CHECK(realpath("short/up/./a//b/", path) && strcmp(path + strlen(folder), "/a/b") == 0);
    CHECK(!realpath("loop", path) && *__error() == 62 && !realpath("none/..", path) && *__error() == 2);
    CHECK(realpath("/..", path) && strcmp(path, "/") == 0);
    char name[] = "a/new.XXXXXX";
    int fd = mkstemp(name);
    CHECK(fd >= 0 && strcmp(name, "a/new.XXXXXX") && access(name, 0) == 0 && close(fd) == 0);
    FILE *file = tmpfile();
    CHECK(file && fputs("xyz", file) >= 0 && fseek(file, 1, 0) == 0 && fgetc(file) == 'y');
    CHECK(freopen(name, "w", file) == file && fputs("new", file) >= 0 && freopen(name, "r", file) && fgetc(file) == 'n');
    CHECK(fclose(file) == 0);
    unsigned long system[271] = {0}; // 2168 bytes
    CHECK(statfs(".", system) == 0 && (unsigned)system[0] >= 512 && system[1] > 0 && strcmp((char *)(system + 9), "apfs") == 0);
    CHECK(((char *)(system + 11))[0] == '/');

    // Every system has this user.
    struct passwd *root = getpwuid(0), user, *found;
    CHECK(root && strcmp(root->pw_name, "root") == 0 && root->pw_dir[0] == '/' && getpwnam("root")->pw_uid == 0);
    CHECK(!getpwnam("nobody has this name") && getpwuid_r(0, &user, small, sizeof small, &found) == 34 && !found);

    int order[] = {2, 0, 3, 1}, places[] = {0, 1, 2, 3};
    qsort_r(places, 4, sizeof *places, order, by_place);
    CHECK(places[0] == 1 && places[1] == 3 && places[2] == 0 && places[3] == 2);
    void *locale = newlocale(63, "C", 0);
    CHECK(locale && uselocale(0) == (void *)-1 && uselocale(locale) == (void *)-1 && uselocale(0) == locale);
    // SQLite calls the functions in the zone itself.
    struct zone *zone = malloc_default_zone();
    void *memory = zone->malloc(zone, 100);
    CHECK(memory && zone->size(zone, memory) >= 100);
    free(memory);
    return 1;
}

int main(int count, char **arguments) {
    return count == 2 && check_dates() && check_math() && check_files(arguments[1]) ? 42 : 1;
}
