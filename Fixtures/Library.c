// The parts of libSystem that real programs needed: dates, math, users, paths,
// temporary files, open folders, semaphores, locale objects and malloc zones. The first argument is an
// empty folder. Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
int memset_s(void *to, size_t room, int value, size_t size);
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
struct entry { // struct dirent
    unsigned long number, place;
    unsigned short size, name_size;
    unsigned char kind;
    char name[1024];
};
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
int mkstemp(char *path), pipe(int *ends), close(int fd), access(const char *path, int mode), fclose(FILE *stream), fputs(const char *text, FILE *stream);
int statfs(const char *path, void *result), fstatfs(int fd, void *result), fseek(FILE *stream, long offset, int from), fgetc(FILE *stream);
char *realpath(const char *path, char *result), *getcwd(char *buffer, size_t size);
FILE *tmpfile(void), *freopen(const char *path, const char *mode, FILE *stream), *fopen(const char *path, const char *mode);
void qsort_r(void *data, size_t count, size_t size, void *argument, int (*order)(void *, const void *, const void *));
void *newlocale(int mask, const char *name, void *base), *uselocale(void *locale), free(void *pointer);
struct zone *malloc_default_zone(void);
int *__error(void);
void *dispatch_semaphore_create(long value);
long dispatch_semaphore_wait(void *semaphore, unsigned long timeout);
long dispatch_semaphore_signal(void *semaphore);
void dispatch_release(void *object);
unsigned long dispatch_time(unsigned long when, long delta);
unsigned long dispatch_walltime(const void *when, long delta);
int CCRandomGenerateBytes(void *bytes, size_t count);
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(void *thread, void **result);
int usleep(unsigned microseconds);
int open(const char *path, int flags, ...);
int openat(int folder, const char *path, int flags, ...);
int rename(const char *from, const char *to);
int renameat(int from_folder, const char *from, int to_folder, const char *to);
int renameatx_np(int from_folder, const char *from, int to_folder, const char *to, unsigned flags);
int linkat(int from_folder, const char *from, int to_folder, const char *to, int flags);
int faccessat(int folder, const char *path, int mode, int flags);
int fchmodat(int folder, const char *path, unsigned short mode, int flags);
int fstatat(int folder, const char *path, void *status, int flags);
int utimensat(int folder, const char *path, const long times[4], int flags);
int unlinkat(int folder, const char *path, int flags);
long readlinkat(int folder, const char *path, char *target, size_t size);
int symlinkat(const char *target, int folder, const char *path);
int mkdirat(int folder, const char *path, unsigned short mode);
int flock(int fd, int operation);
void *fdopendir(int fd);
int readdir_r(void *folder, struct entry *entry, struct entry **result);
int closedir(void *folder);
unsigned wctype(const char *name);
int iswctype(int c, unsigned kind);
size_t mbsrtowcs(int *wide, const char **text, size_t count, void *state);
size_t wcsrtombs(char *text, const int **wide, size_t size, void *state);
int wcsncasecmp(const int *left, const int *right, size_t count);
long long strtonum(const char *text, long long least, long long most, const char **error);
int stravis(char **to, const char *from, int flags);
int strunvis(char *to, const char *from);
int fnmatch(const char *pattern, const char *text, int flags);
typedef int comparison(const void *left, const void *right);
void *tsearch(const void *key, void **root, comparison *compare);
void *tfind(const void *key, void *const *root, comparison *compare);
void *tdelete(const void *key, void **root, comparison *compare);
void twalk(const void *root, void (*action)(const void *node, int when, int depth));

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
    // An open file without a name is still on a file system.
    unsigned long same[271] = {0};
    fd = open(name, 0);
    CHECK(fd >= 0 && statfs(name, system) == 0 && unlinkat(-2, name, 0) == 0 && fstatfs(fd, same) == 0 && close(fd) == 0);
    CHECK(same[1] == system[1] && strcmp((char *)(same + 11), (char *)(system + 11)) == 0);
    // A pipe is on none: our own, and the one that the test reads our output from.
    int ends[2];
    CHECK(pipe(ends) == 0 && fstatfs(ends[0], same) == -1 && *__error() == 22 && close(ends[0]) == 0 && close(ends[1]) == 0);
    CHECK(fstatfs(1, same) == -1 && *__error() == 22);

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

// Calls whose paths start in an open folder.
static int check_open_folders(const char *folder) {
    enum { NO_FOLLOW = 0x20, REMOVE_FOLDER = 0x80, EXCLUSIVE = 4, SWAP = 2, NEW_FILE = 0x201 };
    struct entry entry, *found;
    char target[16], status[144], link[144];
    long times[4] = {100, 5, 200, 6};
    CHECK(mkdir("one", 0755) == 0 && mkdir("two", 0755) == 0);
    int one = open("one", 0), two = open("two", 0), file = openat(one, "file", NEW_FILE, 0600);
    CHECK(one >= 0 && two >= 0 && file >= 0 && access("one/file", 0) == 0);
    // The folder itself counts, not its name.
    CHECK(rename("one", "moved") == 0 && faccessat(one, "file", 4, 0) == 0 && faccessat(one, "../two", 0, 0) == 0);
    CHECK(openat(file, "x", 0) == -1 && *__error() == 20 && openat(99, "x", 0) == -1 && *__error() == 9);
    CHECK(openat(one, "", 0) == -1 && *__error() == 2 && faccessat(99, folder, 0, 0) == 0);
    CHECK(faccessat(-2, "moved/file", 0, 0) == 0 && faccessat(one, "file", 0, 0x800) == -1 && *__error() == 22);
    CHECK(symlinkat("file", one, "link") == 0 && readlinkat(one, "link", target, 16) == 4 && target[0] == 'f');
    CHECK(fstatat(one, "link", status, 0) == 0 && fstatat(one, "link", link, NO_FOLLOW) == 0);
    CHECK((status[5] & 0xf0) == 0x80 && (link[5] & 0xf0) == 0xa0); // the kind in st_mode
    CHECK(fchmodat(one, "link", 0640, 0) == 0 && utimensat(one, "file", times, 0) == 0);
    CHECK(fstatat(one, "file", status, 0) == 0 && *(unsigned short *)(status + 4) == 0100640);
    CHECK(((long *)status)[4] == 100 && ((long *)status)[6] == 200 && ((long *)status)[7] == 6);
    CHECK(linkat(one, "file", two, "same", 0) == 0 && mkdirat(two, "deep", 0755) == 0);
    CHECK(renameatx_np(one, "file", two, "same", EXCLUSIVE) == -1 && *__error() == 17);
    CHECK(renameatx_np(one, "link", two, "deep", SWAP) == 0 && access("moved/link", 0) == 0);
    CHECK(renameat(one, "file", two, "new") == 0 && access("two/new", 0) == 0);
    CHECK(unlinkat(one, "link", 0) == -1 && *__error() == 1 && unlinkat(one, "link", REMOVE_FOLDER) == 0);
    CHECK(unlinkat(two, "same", 0) == 0 && access("two/same", 0) == -1);

    void *list = fdopendir(two);
    int names = 0;
    while (readdir_r(list, &entry, &found) == 0 && found) names += found == &entry;
    CHECK(names == 4 && !found && closedir(list) == 0); // ".", "..", "deep" and "new"

    // Two openings of one file do not share a lock.
    int again = open("two/new", 0);
    CHECK(flock(file, 2) == 0 && flock(again, 2 | 4) == -1 && *__error() == 35);
    CHECK(flock(file, 8) == 0 && flock(again, 2) == 0 && close(again) == 0 && close(file) == 0);
    return 1;
}

static int check_wide_classes(void) {
    const char *text = "ab";
    int wide[4];
    CHECK(iswctype('7', wctype("digit")) && !iswctype('x', wctype("digit")) && !wctype("none"));
    CHECK(mbsrtowcs(wide, &text, 2, 0) == 2 && *text == 0 && mbsrtowcs(wide + 2, &text, 2, 0) == 0);
    CHECK(!text && wide[1] == 'b' && wide[2] == 0);
    return 1;
}

static void *signal_later(void *semaphore) {
    usleep(20000);
    dispatch_semaphore_signal(semaphore);
    return 0;
}
static int check_semaphores(void) {
    void *semaphore = dispatch_semaphore_create(1), *thread;
    CHECK(!dispatch_semaphore_create(-1) && dispatch_semaphore_wait(semaphore, 0) == 0);
    CHECK(dispatch_semaphore_wait(semaphore, 0) != 0); // DISPATCH_TIME_NOW
    CHECK(dispatch_semaphore_wait(semaphore, dispatch_time(0, 10000000)) != 0);
    CHECK(dispatch_semaphore_wait(semaphore, dispatch_walltime(0, 10000000)) != 0);
    CHECK(dispatch_semaphore_signal(semaphore) == 0 && dispatch_semaphore_wait(semaphore, ~0ul) == 0);
    CHECK(dispatch_time(~0ul, -5) == ~0ul && dispatch_time(0, 0x7fffffffffffffff) == ~0ul);
    CHECK(pthread_create(&thread, 0, signal_later, semaphore) == 0);
    CHECK(dispatch_semaphore_wait(semaphore, dispatch_time(0, 30000000000)) == 0);
    CHECK(pthread_join(thread, 0) == 0);
    dispatch_release(semaphore);
    unsigned char bytes[600] = {0};
    int different = 0;
    CHECK(CCRandomGenerateBytes(bytes, 600) == 0);
    for (int i = 1; i < 600; i++) different += bytes[i] != bytes[i - 1];
    CHECK(different > 500);
    return 1;
}

static int compare_numbers(const void *left, const void *right) {
    return *(const int *)left - *(const int *)right;
}
static int visited, last_visited, in_order;
static void visit(const void *node, int when, int depth) {
    if (when != 1 && when != 3) return; // between the children, or a leaf
    int value = **(int *const *)node;
    in_order += value > last_visited && depth < 60;
    last_visited = value;
    visited++;
}
static int check_search(void) {
    static int numbers[1000];
    void *root = 0;
    for (int i = 0; i < 1000; i++) {
        numbers[i] = i * 7 % 1000 + 1;
        CHECK(**(int **)tsearch(&numbers[i], &root, compare_numbers) == numbers[i]);
    }
    int half = 500, none = 1001;
    CHECK(**(int **)tsearch(&half, &root, compare_numbers) == 500);
    CHECK(tfind(&half, &root, compare_numbers) && !tfind(&none, &root, compare_numbers));
    CHECK(!tdelete(&none, &root, compare_numbers));
    for (int i = 0; i < 1000; i += 2) CHECK(tdelete(&numbers[i], &root, compare_numbers));
    twalk(root, visit);
    CHECK(visited == 500 && in_order == 500);
    for (int i = 1; i < 1000; i += 2) CHECK(tdelete(&numbers[i], &root, compare_numbers));
    return !root;
}
static int check_conversions(void) {
    const char *error;
    CHECK(strtonum(" 42", 0, 50, &error) == 42 && !error);
    CHECK(strtonum("51", 0, 50, &error) == 0 && !strcmp(error, "too large"));
    CHECK(strtonum("-99999999999999999999", -5, 5, &error) == 0 && !strcmp(error, "too small"));
    CHECK(strtonum("4x", 0, 50, &error) == 0 && !strcmp(error, "invalid"));
    char *text, back[16];
    CHECK(stravis(&text, "a\\b\n\x01\x7f\xe9 \r", 0x30) == 19);
    CHECK(!strcmp(text, "a\\\\b\\^J\\^A\\^?\\M-i \r") && strunvis(back, text) == 9);
    CHECK(!strcmp(back, "a\\b\n\x01\x7f\xe9 \r"));
    static const struct {
        const char *pattern, *text;
        int flags, result;
    } names[] = {
        {"*.c", "file.c", 0, 0},          {"*.c", "file.cc", 0, 1},
        {"a*b*c", "a1b2b3c", 0, 0},       {"[a-c]?[!x]", "b.y", 0, 0},
        {"[a-c]?[!x]", "b.x", 0, 1},      {"*", ".hidden", 4, 1},
        {"*/x", "a/b/x", 2, 1},           {"*/x", "a/b/x", 0, 0},
        {"\\*", "*", 0, 0},               {"\\*", "\\x", 1, 0},
        {"[[:digit:]]x", "7x", 0, 0},     {"ABC", "abc", 16, 0},
        {"usr", "usr/lib", 8, 0},         {"[", "[", 0, 0},
        {"[]a]", "]", 0, 0},              {"a?", "a/", 2, 1},
        {"*/.x", "a/.x", 6, 0},           {"", "", 0, 0},
    };
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        int result = fnmatch(names[i].pattern, names[i].text, names[i].flags);
        CHECK(result == names[i].result || (printf("pattern %s\n", names[i].pattern), 0));
    }
    char filled[4] = {1, 1, 1, 1};
    CHECK(memset_s(filled, 3, 5, 2) == 0 && filled[1] == 5 && filled[2] == 1);
    CHECK(memset_s(filled, 3, 6, 9) == 84 && filled[2] == 6 && filled[3] == 1); // EOVERFLOW
    CHECK(memset_s(0, 3, 6, 1) == 22 && memset_s(filled, -1, 7, 1) == 7 && filled[0] == 6);
    const int *wide = L"Hello";
    CHECK(wcsncasecmp(wide, L"hELP", 3) == 0 && wcsncasecmp(wide, L"hELP", 4) < 0);
    CHECK(wcsrtombs(back, &wide, sizeof back, 0) == 5 && !wide && !strcmp(back, "Hello"));
    return 1;
}

int main(int count, char **arguments) {
    return count == 2 && check_dates() && check_math() && check_files(arguments[1]) &&
                   check_open_folders(arguments[1]) && check_wide_classes() && check_semaphores() &&
                   check_search() && check_conversions()
               ? 42
               : 1;
}
