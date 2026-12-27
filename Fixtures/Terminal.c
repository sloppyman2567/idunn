// Terminal settings and job control, on pseudo-terminals that this program
// opens itself. Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
struct settings {
    unsigned long input, output, control, local;
    unsigned char characters[20];
    unsigned long input_speed, output_speed;
};
struct size {
    unsigned short rows, columns, width, height;
};
struct signal_action {
    void (*handler)(int signal);
    unsigned mask;
    int flags;
};
int printf(const char *pattern, ...);
int snprintf(char *text, size_t size, const char *pattern, ...);
char *strstr(const char *text, const char *part);
int strcmp(const char *left, const char *right);
int *__error(void);
void _exit(int status);
long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
int open(const char *path, int flags, ...);
int close(int fd);
int ioctl(int fd, unsigned long request, ...);
int isatty(int fd);
char *ttyname(int fd);
int system(const char *command);
int fork(void);
unsigned getpid(void);
int setpgid(int process, int group);
int waitpid(int process, int *status, int options);
int pselect(int count, void *reading, void *writing, void *exceptions, const long *time,
            const unsigned *mask);
int kill(int process, int signal);
int raise(int signal);
int sigaction(int signal, const struct signal_action *new, struct signal_action *old);
int sigprocmask(int how, const unsigned *set, unsigned *old);
int tcgetattr(int fd, struct settings *settings);
int tcsetattr(int fd, int when, const struct settings *settings);
void cfmakeraw(struct settings *settings);
int cfsetspeed(struct settings *settings, unsigned long speed);
unsigned long cfgetospeed(const struct settings *settings);
int tcflush(int fd, int which);
int tcdrain(int fd);
int tcgetpgrp(int fd);
int tcsetpgrp(int fd, int group);
int openpty(int *main, int *other, char *name, const struct settings *settings,
            const struct size *size);
int forkpty(int *main, char *name, const struct settings *settings, const struct size *size);

enum { SIGINT = 2, SIGCONT = 19, SIGTTIN = 21, SIGTTOU = 22, SIGWINCH = 28 };
enum { ECHO = 8, ISIG = 0x80, ICANON = 0x100, IXON = 0x200, ICRNL = 0x100, ONLCR = 2 };
enum { VEOF = 0, VERASE = 3, VINTR = 8, VMIN = 16, VTIME = 17, DISABLED = 0xff };
enum { WUNTRACED = 2, TERMINAL = 0, EINTR = 4 };

#define CHECK(condition)                                                                           \
    if (!(condition)) return printf("line %d: %s, error %d\n", __LINE__, #condition, *__error()), 0

// What the computer's own stty says about a terminal.
static int stty_says(const char *name, const char *words) {
    char command[200];
    snprintf(command, sizeof command, "stty -a < %s | tr -s ' ;\\n' ' ' | grep -q -e '%s'", name,
             words);
    return system(command) == 0;
}

static int check_settings(void) {
    int main, other;
    char name[128], text[16] = {0};
    struct size size = {33, 101, 0, 0}, found;
    struct settings settings, again;
    CHECK(openpty(&main, &other, name, 0, &size) == 0 && isatty(main) && isatty(other));
    CHECK(!strcmp(ttyname(other), name) && stty_says(name, "rows 33 columns 101"));
    CHECK(tcgetattr(other, &settings) == 0);
    CHECK((settings.local & (ECHO | ISIG | ICANON)) == (ECHO | ISIG | ICANON));
    CHECK((settings.input & (ICRNL | IXON)) == (ICRNL | IXON) && settings.output & ONLCR);
    CHECK((settings.control & 0x300) == 0x300 && cfgetospeed(&settings) == 38400);
    CHECK(settings.characters[VINTR] == 3 && settings.characters[VEOF] == 4);

    settings.local &= ~(unsigned long)ECHO;
    settings.input &= ~(unsigned long)IXON;
    settings.characters[VERASE] = 8;
    settings.characters[VINTR] = DISABLED;
    CHECK(cfsetspeed(&settings, 9600) == 0 && tcsetattr(other, 1, &settings) == 0);
    CHECK(stty_says(name, "speed 9600 baud") && stty_says(name, "erase = ^H"));
    CHECK(stty_says(name, "intr = <undef>") && stty_says(name, " -echo "));
    CHECK(stty_says(name, " -ixon ") && stty_says(name, " icrnl "));
    CHECK(tcgetattr(other, &again) == 0 && again.local == settings.local);
    CHECK(again.input == settings.input && again.output == settings.output);
    CHECK(again.control == settings.control && again.characters[VINTR] == DISABLED);
    CHECK(again.output_speed == 9600 && again.input_speed == 9600);

    // Raw: bytes arrive one at a time and as they are.
    cfmakeraw(&settings);
    CHECK(tcsetattr(other, 2, &settings) == 0 && stty_says(name, " -icanon "));
    CHECK(stty_says(name, " -isig ") && stty_says(name, "min = 1") && stty_says(name, " cs8 "));
    CHECK(write(main, "\r\003", 2) == 2 && read(other, text, 16) == 2);
    CHECK(text[0] == '\r' && text[1] == 3);
    // Without a wait: nothing is there. After TCIFLUSH neither.
    settings.characters[VMIN] = 0;
    settings.characters[VTIME] = 0;
    CHECK(tcsetattr(other, TERMINAL, &settings) == 0 && read(other, text, 16) == 0);
    CHECK(write(main, "lost", 4) == 4 && tcflush(other, 1) == 0 && read(other, text, 16) == 0);
    CHECK(tcsetattr(other, 7, &settings) == -1 && *__error() == 22 && tcdrain(other) == 0);

    size.rows = 50;
    CHECK(ioctl(main, 0x80087467, &size) == 0 && ioctl(other, 0x40087468, &found) == 0);
    CHECK(found.rows == 50 && found.columns == 101);
    CHECK(tcgetpgrp(other) == -1 && *__error() == 25); // it is not our terminal
    CHECK(close(main) == 0 && close(other) == 0);
    int ordinary = open("/dev/null", 2);
    return tcgetattr(ordinary, &settings) == -1 && *__error() == 25 && close(ordinary) == 0;
}

static volatile int handled;
static void note(int signal) { handled = signal; }

// How a member of a background group reaches the terminal.
enum manner { USUAL, IGNORING, BLOCKING, HANDLING, READING, READING_BLOCKED };

static int background(enum manner manner) {
    struct settings settings;
    struct signal_action action = {.handler = manner == IGNORING ? (void (*)(int))1 : note};
    unsigned blocked = 1u << (SIGTTOU - 1) | 1u << (SIGTTIN - 1);
    char byte;
    setpgid(0, 0);
    if (manner == IGNORING || manner == HANDLING) sigaction(SIGTTOU, &action, 0);
    if (manner == BLOCKING || manner == READING_BLOCKED) sigprocmask(1, &blocked, 0);
    if (tcgetattr(TERMINAL, &settings)) return 2;
    if (manner == READING) return read(TERMINAL, &byte, 1) == 1 && byte == 'b' ? 0 : 3;
    if (manner == READING_BLOCKED)
        return read(TERMINAL, &byte, 1) == -1 && *__error() == 5 ? 0 : 4;
    settings.characters[VERASE] = (unsigned char)(10 + manner);
    int result = tcsetattr(TERMINAL, 0, &settings);
    if (manner == HANDLING)
        return result == -1 && *__error() == EINTR && handled == SIGTTOU ? 0 : 5;
    return result ? 6 : 0;
}

// The leader of the terminal's session: a small shell.
static int leader(void) {
    struct settings settings;
    struct signal_action action = {.handler = note}, ignore = {.handler = (void (*)(int))1};
    int status, own = (int)getpid();
    CHECK(tcgetpgrp(TERMINAL) == own && isatty(0) && isatty(2));
    CHECK(sigaction(SIGTTOU, &ignore, 0) == 0);
    for (int manner = USUAL; manner <= READING_BLOCKED; manner++) {
        int child = fork();
        if (!child) {
            struct signal_action usual = {0};
            sigaction(SIGTTOU, &usual, 0);
            _exit(background((enum manner)manner));
        }
        setpgid(child, child);
        CHECK(waitpid(child, &status, WUNTRACED) == child);
        if (manner == USUAL || manner == READING) {
            // It stopped, and goes on once it has the terminal.
            int signal = manner == USUAL ? SIGTTOU : SIGTTIN;
            CHECK((status & 0xff) == 0x7f && status >> 8 == signal);
            CHECK(tcsetpgrp(TERMINAL, child) == 0 && tcgetpgrp(TERMINAL) == child);
            if (manner == READING) CHECK(write(1, "ready\n", 6) == 6);
            CHECK(kill(-child, SIGCONT) == 0 && waitpid(child, &status, 0) == child);
            CHECK(tcsetpgrp(TERMINAL, own) == 0);
        }
        CHECK(status == 0 || (printf("manner %d: status %d\n", manner, status), 0));
        CHECK(tcgetattr(TERMINAL, &settings) == 0);
        if (manner <= BLOCKING) CHECK(settings.characters[VERASE] == 10 + manner);
    }
    CHECK(tcsetpgrp(TERMINAL, 0x7ffffff0) == -1 && *__error() == 22);

    // The keys and the size of the window reach the group in the foreground.
    unsigned blocked = 1u << (SIGINT - 1) | 1u << (SIGWINCH - 1), none = 0;
    CHECK(sigaction(SIGINT, &action, 0) == 0 && sigaction(SIGWINCH, &action, 0) == 0);
    CHECK(sigprocmask(1, &blocked, 0) == 0 && write(1, "keys\n", 5) == 5);
    CHECK(pselect(0, 0, 0, 0, 0, &none) == -1 && handled == SIGINT);
    CHECK(write(1, "size\n", 5) == 5);
    CHECK(pselect(0, 0, 0, 0, 0, &none) == -1 && handled == SIGWINCH);
    return 1;
}

// Answers what the session writes, as a person at the terminal would.
static int check_jobs(void) {
    int main, status;
    size_t used = 0;
    char text[4000];
    long got;
    int child = forkpty(&main, 0, 0, 0);
    if (!child) _exit(leader() ? 0 : 1);
    CHECK(child > 0);
    struct size size = {10, 20, 0, 0};
    const char *asked[] = {"ready", "keys", "size"};
    int step = 0;
    while (used < sizeof text - 1 && (got = read(main, text + used, sizeof text - 1 - used)) > 0) {
        used += (size_t)got;
        text[used] = 0;
        while (step < 3 && strstr(text, asked[step])) {
            if (step == 0) CHECK(write(main, "b\n", 2) == 2);
            if (step == 1) CHECK(write(main, "\003", 1) == 1);
            if (step == 2) CHECK(ioctl(main, 0x80087467, &size) == 0);
            step++;
        }
    }
    CHECK(waitpid(child, &status, 0) == child);
    if (status) printf("the session: status %d\n%s", status, text);
    return status == 0 && step == 3 && close(main) == 0;
}

int main(void) { return check_settings() && check_jobs() ? 42 : 1; }
