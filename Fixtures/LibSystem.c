// Program for Tests/LibSystem.rs. It declares what it uses itself, because
// the macOS headers may not be installed. It returns 42, or the number of the
// check that failed. The test compares the text it prints.

typedef unsigned long size_t;
typedef struct __sFILE FILE;
extern FILE *__stdinp, *__stdoutp, *__stderrp;
int printf(const char *, ...), fprintf(FILE *, const char *, ...), puts(const char *);
int snprintf(char *, size_t, const char *, ...);
int __snprintf_chk(char *, size_t, int, size_t, const char *, ...);
int fclose(FILE *), fputs(const char *, FILE *), fflush(FILE *), remove(const char *);
int getchar(void), ungetc(int, FILE *);
FILE *fopen(const char *, const char *);
char *fgets(char *, int, FILE *), *getenv(const char *), *strerror(int), *strstr(const char *, const char *);
void *malloc(size_t), *calloc(size_t, size_t), *realloc(void *, size_t), free(void *);
int posix_memalign(void **, size_t, size_t);
void *memset(void *, int, size_t), *memmove(void *, const void *, size_t);
int strcmp(const char *, const char *), memcmp(const void *, const void *, size_t);
size_t strlen(const char *);
long strtol(const char *, char **, int), time(long *);
double strtod(const char *, char **);
int sscanf(const char *, const char *, ...), isatty(int);
int mkdir(const char *, unsigned short), rename(const char *, const char *);
int setenv(const char *, const char *, int), putenv(char *);
struct dirent { unsigned long ino, offset; unsigned short size, name_size; unsigned char type; char name[1024]; };
void *opendir(const char *);
struct dirent *readdir(void *);
int closedir(void *);
char *strcat(char *, const char *), *strcpy(char *, const char *);
void qsort(void *, size_t, size_t, int (*)(const void *, const void *));
int atexit(void (*)(void)), isalpha(int), toupper(int), *__error(void);
void exit(int) __attribute__((noreturn));
int _NSGetExecutablePath(char *, unsigned *);

static void last(void) { printf("last at exit"); } // no newline: exit must flush
static void added(void) { puts("added at exit"); }
static void add_another(void) { atexit(added); } // the newest one, so it runs next

static int descending(const void *left, const void *right) {
    return *(const int *)right - *(const int *)left;
}

static int prints(const char *expected, const char *text, int size) {
    return strcmp(expected, text) == 0 && strlen(expected) == (size_t)size;
}

static int check_printf(void) {
    char text[400];
#define CHECK(expected, ...) prints(expected, text, snprintf(text, sizeof text, __VA_ARGS__))
    if (!CHECK("-5|+7| 007|0x1f|017", "%d|%+d|%4.3d|%#x|%#o", -5, 7, 7, 31, 15)) return 1;
    if (!CHECK("ab  |  ab|(null)|%|c", "%-4s|%*.2s|%s|%%|%c", "ab", 4, "abc", (char *)0, 'c')) return 2;
    if (!CHECK("255 -1 9223372036854775807", "%hhu %hd %ld", 511, 65535, 0x7fffffffffffffffL)) return 3;
    if (!CHECK("0.1 1e-05 100000 1e+06 0.0001", "%g %g %g %g %g", 0.1, 0.00001, 1e5, 1e6, 0.0001)) return 4;
    // Halfway cases go to the even digit; 2.675 is just below the half.
    if (!CHECK("0 2 2 4 2.67 1.00000e+06", "%.0f %.0f %.0f %.0f %.2f %#g", 0.5, 1.5, 2.5, 3.5, 2.675, 999999.5)) return 5;
    if (!CHECK("0.1000000000000000055511151231257827021181583404541015625", "%.55f", 0.1)) return 6;
    if (!CHECK("  -inf nan 0x1.8p+0 -0.0", "%06f %f %a %.1f", -__builtin_inf(), __builtin_nan(""), 1.5, -0.0)) return 7;
    if (snprintf(text, 4, "%d", 123456) != 6 || strcmp(text, "123")) return 8;
    if (__snprintf_chk(text, 8, 0, sizeof text, "%s", "fits") != 4) return 9;
    return 0;
}

static int check_heap(void) {
    char *a = malloc(100), *b = malloc(100);
    if (!a || !b || (size_t)a % 16 || (a < b ? b - a : a - b) < 100) return 10;
    memset(a, 'x', 100);
    a = realloc(a, 200000); // moves to a mapping of its own
    if (!a || a[0] != 'x' || a[99] != 'x') return 11;
    a = realloc(a, 50);
    if (!a || a[49] != 'x') return 12;
    free(a);
    free(b);
    char *zeros = calloc(10, 10); // reuses a block that held other data
    for (int i = 0; i < 100; i++) {
        if (zeros[i]) return 13;
    }
    free(zeros);
    void *aligned = 0;
    if (posix_memalign(&aligned, 4096, 10) || (size_t)aligned % 4096) return 14;
    free(aligned);
    if (malloc(~0UL) || calloc(1UL << 40, 1UL << 40) || *__error() != 12) return 15;
    return 0;
}

static int check_rest(const char *path, char **argv) {
    char text[64] = "0123456789", *end;
    memmove(text + 2, text, 8);
    if (memcmp(text, "0101234567", 10) || strstr(text, "34") != text + 5) return 20;
    if (strtol(" -0x1Fz", &end, 0) != -31 || *end != 'z') return 21;
    if (strtol("99999999999999999999", 0, 10) != 0x7fffffffffffffffL || *__error() != 34) return 22;
    int numbers[] = {3, 9, 1, 7, 5};
    qsort(numbers, 5, sizeof(int), descending);
    for (int i = 0; i < 5; i++) {
        if (numbers[i] != 9 - 2 * i) return 23;
    }
    if (!isalpha('q') || isalpha('1') || toupper('q') != 'Q') return 24;
    if (time(0) < 1700000000) return 25;
    if (!getenv("MACHCOMPAT_TEST") || strcmp(getenv("MACHCOMPAT_TEST"), "works") || getenv("NOPE")) return 26;
    unsigned size = sizeof text;
    if (size > strlen(argv[0]) && (_NSGetExecutablePath(text, &size) || strcmp(text, argv[0]))) return 27;

    FILE *file = fopen(path, "w+");
    if (!file || fputs("one\ntwo\n", file) || fclose(file)) return 28;
    file = fopen(path, "r");
    if (!fgets(text, sizeof text, file) || strcmp(text, "one\n")) return 29;
    if (!fgets(text, sizeof text, file) || fgets(text, sizeof text, file)) return 30;
    if (fclose(file) || remove(path) || fopen(path, "r")) return 31;
    if (strcmp(strerror(*__error()), "No such file or directory")) return 32;
    return 0;
}

static int check_input(const char *path) {
    char *end;
    // Exactly between two doubles, then a little more.
    if (strtod("9007199254740993", 0) != 9007199254740992.0) return 50;
    if (strtod("9007199254740993.0000000000000000000000001", 0) != 9007199254740994.0) return 51;
    if (strtod("-2.5e-3x", &end) != -0.0025 || *end != 'x' || strtod("0x1.8p1", 0) != 3) return 52;
    if (strtod("4.9406564584124654e-324", 0) != 0x1p-1074 || strtod("1e999", 0) != __builtin_inf()) return 53;
    int number = 0, count = 0;
    char word[8], set[8];
    float real = 0;
    if (sscanf("12:0x1f name=[abc] 1.5e", "%d:%i %5[a-z]=[%3s] %f%n", &number, &count, word, set, &real, &count) != 5) return 54;
    if (number != 12 || strcmp(word, "name") || strcmp(set, "abc") || real != 1.5f || count != 22) return 55;
    if (sscanf("", "%d", &number) != -1 || sscanf("x", "%d", &number) != 0) return 56;

    // Make a folder, move it, and find it and the file in it.
    char first[300], second[300], file[300];
    strcat(strcpy(first, path), ".first");
    strcat(strcpy(second, path), ".second");
    strcat(strcpy(file, second), "/entry");
    if (mkdir(first, 0755) || mkdir(first, 0755) != -1 || *__error() != 17) return 57;
    if (rename(first, second) || opendir(first)) return 58;
    fclose(fopen(file, "w"));
    void *folder = opendir(second);
    if (!folder) return 59;
    int entries = 0, found = 0;
    for (struct dirent *entry; (entry = readdir(folder)); entries++) {
        if (!strcmp(entry->name, "entry") && entry->type == 8 && entry->name_size == 5) found++;
    }
    if (closedir(folder) || entries != 3 || found != 1) return 60;

    static char entry[] = "PUT=entry";
    if (setenv("SET", "one", 1) || setenv("SET", "two", 0) || putenv(entry)) return 61;
    if (strcmp(getenv("SET"), "one") || strcmp(getenv("PUT"), "entry")) return 62;
    if (isatty(0) || *__error() != 25) return 63;
    return 0;
}

int main(int argc, char **argv) {
    int failed = check_printf();
    if (!failed) failed = check_heap();
    if (!failed) failed = check_rest(argv[1], argv);
    if (!failed) failed = check_input(argv[1]);
    if (failed) return failed;

    char line[32];
    int c = getchar();
    ungetc(c, __stdinp);
    if (!fgets(line, sizeof line, __stdinp)) return 40;
    printf("input: %s", line);
    fprintf(__stderrp, "error %d\n", 7);
    atexit(last);
    atexit(add_another);
    if (argc > 2) exit(42);
    return 42;
}
