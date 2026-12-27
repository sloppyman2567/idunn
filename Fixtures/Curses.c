// curses on a small terminal that this program describes itself, so that the
// output does not depend on the computer. The first argument is an empty
// folder. Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
typedef unsigned chtype;
typedef struct window WINDOW;
typedef struct screen SCREEN;
typedef struct file FILE;
extern WINDOW *stdscr;
extern int LINES, COLS, COLORS, ESCDELAY;
extern chtype acs_map[];
int printf(const char *pattern, ...);
int snprintf(char *text, size_t size, const char *pattern, ...);
int strcmp(const char *left, const char *right);
size_t strlen(const char *text);
void *memcpy(void *to, const void *from, size_t size);
int setenv(const char *name, const char *value, int replace);
int unsetenv(const char *name);
int open(const char *path, int flags, ...);
int close(int fd);
int pipe(int fds[2]);
int fcntl(int fd, int command, ...);
int mkdir(const char *path, unsigned short mode);
long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
FILE *fdopen(int fd, const char *mode);
SCREEN *newterm(const char *type, FILE *out, FILE *in);
int endwin(void);
int cbreak(void);
int noecho(void);
int echo(void);
int nonl(void);
int start_color(void);
int init_pair(short pair, short foreground, short background);
int keypad(WINDOW *window, _Bool on);
int refresh(void);
int wrefresh(WINDOW *window);
int move(int y, int x);
int addch(chtype character);
int addstr(const char *text);
int mvaddstr(int y, int x, const char *text);
int mvprintw(int y, int x, const char *pattern, ...);
int mvinnstr(int y, int x, char *text, int size);
chtype mvinch(int y, int x);
int attron(int attributes);
int attrset(int attributes);
int clrtoeol(void);
int erase(void);
int scrollok(WINDOW *window, _Bool on);
int mvdelch(int y, int x);
int mvinsstr(int y, int x, const char *text);
int getch(void);
int get_wch(int *character);
int getnstr(char *text, int size);
int ungetch(int code);
void timeout(int milliseconds);
WINDOW *newwin(int lines, int columns, int y, int x);
WINDOW *derwin(WINDOW *window, int lines, int columns, int y, int x);
WINDOW *newpad(int lines, int columns);
int prefresh(WINDOW *pad, int from_y, int from_x, int y, int x, int last_y, int last_x);
int box(WINDOW *window, chtype side, chtype top);
int waddstr(WINDOW *window, const char *text);
int mvwaddstr(WINDOW *window, int y, int x, const char *text);
int delwin(WINDOW *window);
int getmaxx(const WINDOW *window);
int resizeterm(int lines, int columns);
const char *keyname(int code);
int tigetnum(const char *name);
char *tigetstr(const char *name);
char *tparm(const char *text, ...);
char *tgoto(const char *text, int column, int line);

#define CHECK(condition)                                                                           \
    if (!(condition)) return printf("line %d: %s\n", __LINE__, #condition), 0
enum { BOLD = 1 << 21, REVERSE = 1 << 18, ALTERNATE = 1 << 22, PAIR = 1 << 8 };

// The capabilities by their place in a terminfo file.
static const struct {
    int place;
    const char *text;
} strings[] = {
    {5, "<clear>"},          {6, "<el>"},       {10, "<%i%p1%d,%p2%d>"}, {27, "<bold>"},
    {34, "<reverse>"},       {39, "<plain>"},   {55, "\177"},            {87, "\33[A"},
    {297, "<default>"},      {359, "<fg%p1%d>"}, {360, "<bg%p1%d>"},
};
enum { STRINGS = 361, NUMBERS = 15 };

static int describe_terminal(const char *folder) {
    static unsigned char file[3000];
    static const char name[] = "tiny|a small terminal";
    char path[600], text[300];
    short numbers[NUMBERS], places[STRINGS];
    size_t size = 0;
    for (int i = 0; i < NUMBERS; i++) numbers[i] = -1;
    numbers[0] = 20, numbers[2] = 5, numbers[13] = 8, numbers[14] = 64;
    for (int i = 0; i < STRINGS; i++) places[i] = -1;
    for (size_t i = 0; i < sizeof strings / sizeof *strings; i++) {
        places[strings[i].place] = (short)size;
        memcpy(text + size, strings[i].text, strlen(strings[i].text) + 1);
        size += strlen(strings[i].text) + 1;
    }
    short header[] = {0432, sizeof name, 0, NUMBERS, STRINGS, (short)size};
    size_t at = 0;
#define ADD(data, bytes) memcpy(file + at, data, bytes), at += bytes
    ADD(header, sizeof header);
    ADD(name, sizeof name);
    ADD(numbers, sizeof numbers);
    ADD(places, sizeof places);
    ADD(text, size);
    snprintf(path, sizeof path, "%s/t", folder);
    CHECK(mkdir(path, 0755) == 0);
    snprintf(path, sizeof path, "%s/t/tiny", folder);
    int fd = open(path, 0x601, 0644);
    CHECK(fd >= 0 && write(fd, file, at) == (long)at && close(fd) == 0);
    CHECK(setenv("TERMINFO", folder, 1) == 0 && setenv("LC_ALL", "en_US.UTF-8", 1) == 0);
    return unsetenv("LINES") == 0 && unsetenv("COLUMNS") == 0;
}

static int output; // does not wait
// What curses wrote since the last time.
static const char *written(void) {
    static char text[8192];
    long size = read(output, text, sizeof text - 1);
    text[size < 0 ? 0 : size] = 0;
    return text;
}
static int is_written(int line, const char *expected) {
    const char *text = written();
    if (!strcmp(text, expected)) return 1;
    return printf("line %d: wrote %s\n  instead of %s\n", line, text, expected), 0;
}
#define WROTE(expected)                                                                            \
    if (!is_written(__LINE__, expected)) return 0

static int check_screen(void) {
    char text[100];
    CHECK(LINES == 5 && COLS == 20 && refresh() == 0);
    WROTE("<plain><clear>");
    CHECK(mvaddstr(1, 2, "Hello") == 0 && refresh() == 0);
    WROTE("<2,3>Hello");
    // Only what changed is written, and a line is erased in one piece.
    CHECK(mvaddstr(1, 2, "Hallo") == 0 && refresh() == 0);
    WROTE("<2,4>a<2,8>");
    CHECK(move(1, 0) == 0 && clrtoeol() == 0 && refresh() == 0);
    WROTE("<2,1><el>");
    CHECK(start_color() == 0 && COLORS == 8 && init_pair(1, 3, 4) == 0);
    WROTE("");
    CHECK(attron(BOLD | PAIR) == 0 && mvaddstr(0, 0, "ab") == 0 && attrset(0) == 0);
    CHECK(addch('c') == 0 && refresh() == 0);
    WROTE("<default><1,1><bold><fg3><bg4>ab<plain>c");
    CHECK(mvinch(0, 1) == ('b' | BOLD | PAIR) && mvinnstr(0, 0, text, 3) == 3);
    CHECK(!strcmp(text, "abc"));

    // Wrapping, tabs, wide characters and what combines.
    CHECK(erase() == 0 && mvaddstr(0, 17, "wrapped\tx\b!") == 0);
    CHECK(mvinnstr(1, 0, text, 9) == 9 && !strcmp(text, "pped    !"));
    CHECK(mvaddstr(2, 0, "\u4e2de\u0301|") == 0 && mvinch(2, 3) == '|');
    CHECK(mvinnstr(2, 0, text, 7) == 7 && !strcmp(text, "\u4e2de\u0301|"));
    CHECK(mvaddstr(2, 1, "-") == 0 && mvinnstr(2, 0, text, 6) == 6 && !strcmp(text, " -e\u0301|"));
    CHECK(mvdelch(2, 0) == 0 && mvinsstr(2, 1, "12") == 0 && mvinnstr(2, 0, text, 3) == 3);
    CHECK(!strcmp(text, "-12"));
    CHECK(mvaddstr(4, 18, "end") == -1 && scrollok(stdscr, 1) == 0);
    CHECK(mvaddstr(4, 18, "end") == 0 && mvinnstr(3, 18, text, 2) == 2 && !strcmp(text, "en"));

    WINDOW *window = newwin(3, 6, 1, 4), *inner = derwin(window, 1, 4, 1, 1);
    CHECK(window && inner && erase() == 0 && refresh() == 0 && *written());
    CHECK(box(window, 0, 0) == 0 && waddstr(inner, "deep") == -1 && wrefresh(window) == 0);
    WROTE("<2,5>\u250c\u2500\u2500\u2500\u2500\u2510<3,5>\u2502deep\u2502<4,5>\u2514\u2500\u2500"
          "\u2500\u2500\u2518<2,5>");
    CHECK(delwin(window) == -1 && delwin(inner) == 0 && delwin(window) == 0);
    WINDOW *pad = newpad(10, 30);
    CHECK(mvwaddstr(pad, 6, 12, "in the pad") == 0 && erase() == 0 && refresh() == 0 && *written());
    CHECK(prefresh(pad, 6, 14, 0, 0, 1, 4) == 0);
    WROTE("<1,2>the<1,1>");
    return delwin(pad) == 0;
}

static int check_keys(int input) {
    char text[100];
    int character;
    CHECK(keypad(stdscr, 1) == 0 && write(input, "a\33[A\r\177\u00e9\33[", 10) == 10);
    CHECK(getch() == 'a' && getch() == 0403 && !strcmp(keyname(0403), "KEY_UP"));
    CHECK(getch() == '\n' && getch() == 0407 && get_wch(&character) == 0 && character == 0xe9);
    CHECK(getch() == 27 && getch() == '['); // no key after all
    timeout(20);
    CHECK(getch() == -1 && ungetch('u') == 0 && getch() == 'u');
    timeout(-1);
    CHECK(erase() == 0 && echo() == 0 && write(input, "ab\177cdefg\r", 9) == 9);
    CHECK(getnstr(text, 5) == 0 && !strcmp(text, "acdef"));
    CHECK(mvinnstr(0, 0, text, 6) == 6 && !strcmp(text, "acdef "));
    CHECK(resizeterm(4, 30) == 0 && getch() == 0632 && LINES == 4 && getmaxx(stdscr) == 30);
    return 1;
}

static int check_parameters(void) {
    CHECK(tigetnum("cols") == 20 && tigetnum("none") == -2 && tigetstr("none") == (char *)-1);
    CHECK(!tigetstr("bel") && !strcmp(tigetstr("clear"), "<clear>"));
    CHECK(!strcmp(tparm("%i%p1%d;%p2%d", 4l, 9l), "5;10"));
    const char *color = "%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%d%;m";
    CHECK(!strcmp(tparm(color, 3l), "33m") && !strcmp(tparm(color, 12l), "94m"));
    CHECK(!strcmp(tparm(color, 200l), "38;5;200m"));
    CHECK(!strcmp(tparm("%p1%:-4d|%p2%03x|%p3%s|%p3%l%d%%", 7l, 255l, "text"), "7   |0ff|text|4%"));
    return !strcmp(tgoto("\33[%i%d;%dH", 4, 1), "\33[2;5H");
}

int main(int count, char **arguments) {
    int out[2], in[2];
    if (count != 2 || pipe(out) || pipe(in) || !describe_terminal(arguments[1])) return 1;
    output = out[0];
    fcntl(output, 4, 4); // F_SETFL, O_NONBLOCK
    if (!newterm("tiny", fdopen(out[1], "w"), fdopen(in[0], "r"))) return printf("no terminal\n"), 1;
    noecho();
    ESCDELAY = 50;
    int good = check_screen() && check_keys(in[1]) && check_parameters();
    endwin();
    return good ? 42 : 1;
}
