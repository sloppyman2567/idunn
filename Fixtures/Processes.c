// Starts other processes: copies of itself, which are Mac programs again, and
// the computer's own shell. The first argument is an empty folder. Returns 42,
// or 1 after printing the line of a failed check.
typedef unsigned long size_t;
typedef struct file FILE;
struct signal_action {
    void (*handler)(int signal);
    unsigned mask;
    int flags;
};
int printf(const char *pattern, ...);
int fflush(FILE *stream);
int fputs(const char *text, FILE *stream);
char *fgets(char *text, int size, FILE *stream);
int strcmp(const char *left, const char *right);
size_t strlen(const char *text);
int atoi(const char *text);
char *getenv(const char *name);
int setenv(const char *name, const char *value, int replace);
char *getcwd(char *path, size_t size);
int *__error(void);
void _exit(int status);
void exit(int status);
int atexit(void (*function)(void));
void *malloc(size_t size);
void free(void *memory);
int open(const char *path, int flags, ...);
int close(int fd);
long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
int pipe(int fds[2]);
int dup2(int from, int to);
int fcntl(int fd, int command, ...);
int ioctl(int fd, unsigned long request, ...);
int chdir(const char *path);
int chmod(const char *path, unsigned short mode);
unsigned getpid(void);
unsigned getppid(void);
int fork(void);
int execv(const char *path, char *const arguments[]);
int execve(const char *path, char *const arguments[], char *const environment[]);
int execlp(const char *name, const char *first, ...);
int waitpid(int process, int *status, int options);
int select(int count, void *reading, void *writing, void *exceptions, void *time);
int pselect(int count, void *reading, void *writing, void *exceptions, const long time[2],
            const unsigned *mask);
int mkfifo(const char *path, unsigned short mode);
size_t confstr(int name, char *text, size_t size);
int getloadavg(double *averages, int count);
char *ttyname(int fd);
int wait(int *status);
int kill(int process, int signal);
int pause(void);
int setsid(void);
int getsid(int process);
int getpgid(int process);
int sigaction(int signal, const struct signal_action *new, struct signal_action *old);
int sigprocmask(int how, const unsigned *set, unsigned *old);
int system(const char *command);
FILE *popen(const char *command, const char *mode);
int pclose(FILE *stream);
int posix_spawn(int *process, const char *path, void *const *actions, void *const *attributes,
                char *const arguments[], char *const environment[]);
int posix_spawnp(int *process, const char *name, void *const *actions, void *const *attributes,
                 char *const arguments[], char *const environment[]);
int posix_spawn_file_actions_init(void **actions);
int posix_spawn_file_actions_destroy(void **actions);
int posix_spawn_file_actions_adddup2(void **actions, int fd, int new_fd);
int posix_spawn_file_actions_addclose(void **actions, int fd);
int posix_spawn_file_actions_addopen(void **actions, int fd, const char *path, int flags,
                                     unsigned short mode);
int posix_spawn_file_actions_addchdir_np(void **actions, const char *path);
int posix_spawnattr_init(void **attributes);
int posix_spawnattr_destroy(void **attributes);
int posix_spawnattr_setflags(void **attributes, short flags);
int posix_spawnattr_setpgroup(void **attributes, int group);
int posix_spawnattr_setsigmask(void **attributes, const unsigned *set);
int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void));
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(void *thread, void **result);
int pthread_mutex_lock(void *mutex);
int pthread_mutex_unlock(void *mutex);
extern char **environ;

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s (error %d)\n", __LINE__, #condition, *__error());                  \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)
#define EXITED(status, code) ((status) == (code) << 8)
enum { SIGKILL = 9, SIGTERM = 15, SIGSTOP = 17, SIGCONT = 19, SIGCHLD = 20 };
enum { CLOSE_ON_EXEC = 0x1000000, CREATE_AND_WRITE = 0x601, NONBLOCK = 4 };

static char *program;
static const unsigned term_bit = 1u << (SIGTERM - 1);

// ---- What the copies do ----

// Reads numbers from descriptor 0 and writes their sum. Descriptor 9 has to be
// closed.
static int add(void) {
    char text[64];
    long size = read(0, text, sizeof text - 1);
    if (size < 0 || write(9, "x", 1) != -1 || *__error() != 9) return 3;
    text[size] = 0;
    char *second = text;
    while (*second && *second++ != ' ') {}
    printf("%d", atoi(text) + atoi(second));
    return 7;
}
static int show_surroundings(char *expected_folder) {
    char path[1024];
    unsigned mask;
    if (!getcwd(path, sizeof path) || strcmp(path + strlen(path) - strlen(expected_folder), expected_folder)) return 3;
    if (sigprocmask(1, 0, &mask) || mask != term_bit) return 4;
    if (getpgid(0) != (int)getpid()) return 5;
    // The mask from the parent has to hold back the signal, and then give it.
    kill(getpid(), SIGTERM);
    mask = 0;
    sigprocmask(3, &mask, 0);
    return 6; // not reached
}
static int run_copy(char **arguments) {
    if (!strcmp(arguments[1], "add")) return add();
    if (!strcmp(arguments[1], "surroundings")) return show_surroundings(arguments[2]);
    if (!strcmp(arguments[1], "name")) return strcmp(arguments[0], "another name") ? 3 : 8;
    if (!strcmp(arguments[1], "variable")) return getenv("ONLY") && !getenv("PATH") ? 9 : 3;
    return 2;
}

// ---- Checks ----

static int order;
static void before(void) { order = order * 10 + 1; }
static void in_parent(void) { order = order * 10 + 2; }
static void in_child(void) { order = order * 10 + 3; }
static volatile int children_ended;
static void note_child(int signal) { children_ended += signal == SIGCHLD; }
static void end_child(void) { _exit(11); }

int mach_port_allocate(unsigned task, unsigned right, unsigned *name);
int mach_port_type(unsigned task, unsigned name, unsigned *type);
extern unsigned mach_task_self_;
int close_nocancel(int fd) __asm__("_close$NOCANCEL");
static int check_ports(void) {
    unsigned port, type;
    CHECK(!mach_port_allocate(mach_task_self_, 1, &port) && !mach_port_type(mach_task_self_, port, &type));
    int status, child = fork();
    // The child has none of its parent's rights (xnu's ipc_task_init), but can make its own.
    if (!child) _exit(mach_port_type(mach_task_self_, port, &type) == 15 && !mach_port_allocate(mach_task_self_, 1, &port) ? 5 : 6);
    CHECK(waitpid(child, &status, 0) == child && status == 5 << 8 && !mach_port_type(mach_task_self_, port, &type));
    int ends[2];
    CHECK(!pipe(ends) && !close_nocancel(ends[0]) && close(ends[0]) == -1 && !close(ends[1]));
    return 1;
}

static int check_fork(void) {
    int ends[2], status;
    char text[8] = "";
    static int number = 1;
    CHECK(pthread_atfork(before, in_parent, in_child) == 0 && pipe(ends) == 0);
    unsigned parent = getpid();
    int child = fork();
    if (!child) {
        // The child's memory and descriptors are its own, but the pipe is one.
        number = 2;
        close(ends[0]);
        int right = order == 13 && getppid() == parent && getpid() != parent;
        write(ends[1], right ? "child" : "wrong", 5);
        exit(5); // through exit handlers
    }
    CHECK(child > 0 && order == 12 && close(ends[1]) == 0);
    CHECK(read(ends[0], text, 8) == 5 && !strcmp(text, "child") && read(ends[0], text, 8) == 0);
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 5) && number == 1);
    CHECK(waitpid(child, &status, 0) == -1 && *__error() == 10 && close(ends[0]) == 0);

    // The reader is another process, so the pipe stays whole without ours.
    CHECK(pipe(ends) == 0);
    child = fork();
    if (!child) {
        close(ends[1]);
        _exit(read(ends[0], text, 4) == 4 ? 6 : 3);
    }
    CHECK(close(ends[0]) == 0 && write(ends[1], "here", 4) == 4 && close(ends[1]) == 0);
    CHECK(wait(&status) == child && EXITED(status, 6));

    // A handler and a grandchild work in the child as well.
    child = fork();
    if (!child) {
        struct signal_action action = {.handler = note_child, .flags = 2};
        sigaction(SIGCHLD, &action, 0);
        int grandchild = fork();
        if (!grandchild) _exit(1);
        waitpid(grandchild, &status, 0);
        while (!children_ended) {}
        atexit(end_child);
        exit(0);
    }
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 11) && !children_ended);
    return 1;
}

static int check_signals(void) {
    int status, child = fork();
    if (!child) {
        for (;;) pause();
    }
    CHECK(waitpid(child, &status, 1) == 0 && kill(child, SIGSTOP) == 0); // WNOHANG
    CHECK(waitpid(child, &status, 2) == child && status == (SIGSTOP << 8 | 0x7f)); // WUNTRACED
    CHECK(kill(child, SIGCONT) == 0);
    CHECK(waitpid(child, &status, 0x10) == child && status == (0x13 << 8 | 0x7f)); // WCONTINUED
    CHECK(kill(child, SIGTERM) == 0 && waitpid(-1, &status, 0) == child && status == SIGTERM);
    // A child that runs guest code without a system call still ends.
    child = fork();
    if (!child) {
        for (volatile int i = 0;; i++) {}
    }
    CHECK(kill(child, SIGTERM) == 0 && waitpid(child, &status, 0) == child && status == SIGTERM);
    child = fork();
    if (!child) _exit(setsid() == (int)getpid() && getsid(0) == (int)getpid() ? 12 : 3);
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 12));
    return 1;
}

static int check_exec(const char *folder) {
    int status, child = fork();
    char *name[] = {"another name", "name", 0}, *variable[] = {program, "variable", 0};
    char *only[] = {"ONLY=1", 0};
    if (!child) _exit(execv(program, name));
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 8));
    child = fork();
    if (!child) _exit(execve(program, variable, only));
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 9));

    // After a failed exec, everything is as before, also a descriptor whose
    // number one of Idunn's own files has.
    CHECK(execv("/none", name) == -1 && *__error() == 2 && execv(folder, name) == -1 && *__error() == 13);
    char path[1024], huge[] = "x";
    int file = open("script", CREATE_AND_WRITE, 0700);
    CHECK(file >= 0 && write(file, "exit $(($1 + 1))\n", 17) == 17 && close(file) == 0);
    char *script[] = {"script", "12", 0}, **many = malloc(8 * 600001);
    CHECK(execv("script", script) == -1 && *__error() == 8);
    for (int i = 0; i < 600000; i++) many[i] = huge;
    many[600000] = 0;
    CHECK(execv(program, many) == -1 && *__error() == 7 && getcwd(path, sizeof path));
    free(many);

    // The shell runs a file without `#!`. A script can name a Mac program.
    child = fork();
    if (!child) _exit(execlp("./script", "script", "12", (char *)0));
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 13));
    file = open("named", CREATE_AND_WRITE, 0700);
    CHECK(write(file, "#!", 2) == 2 && write(file, program, strlen(program)) > 0);
    CHECK(write(file, " name\n", 6) == 6 && close(file) == 0);
    CHECK(system("exit 14") == 14 << 8 && system("kill -9 $$") == SIGKILL);
    char *named[] = {"another name", 0};
    CHECK(posix_spawn(&child, "named", 0, 0, named, environ) == 0);
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 3)); // not that name, but it ran
    return 1;
}

static int check_ioctl(void) {
    const unsigned long close_at_exec = 0x20006601, keep = 0x20006602;
    const unsigned long count_bytes = 0x4004667f, set_nonblocking = 0x8004667e;
    int ends[2], number = 1;
    char byte;
    CHECK(pipe(ends) == 0 && ioctl(ends[0], close_at_exec) == 0 && fcntl(ends[0], 1) == 1);
    CHECK(ioctl(ends[0], keep) == 0 && fcntl(ends[0], 1) == 0); // F_GETFD
    CHECK(ioctl(ends[0], set_nonblocking, &number) == 0 && fcntl(ends[0], 3) == NONBLOCK);
    CHECK(read(ends[0], &byte, 1) == -1 && *__error() == 35 && write(ends[1], "abc", 3) == 3);
    CHECK(ioctl(ends[0], count_bytes, &number) == 0 && number == 3);
    number = 0;
    CHECK(ioctl(ends[0], set_nonblocking, &number) == 0 && fcntl(ends[0], 3) == 0);
    CHECK(close(ends[0]) == 0 && close(ends[1]) == 0 && ioctl(ends[0], keep) == -1 && *__error() == 9);
    return 1;
}

// A signal that is blocked except in pselect, as programs wait for children.
static int check_select(void) {
    int ends[2], full[2], status;
    unsigned reading[32] = {0}, writing[32] = {0}, block = 1u << (SIGCHLD - 1), before, none = 0;
    long now[2] = {0, 0}, soon[2] = {0, 20000000}, later[2] = {30, 0}, wrong[2] = {0, 1000000000};
    struct signal_action action = {.handler = note_child}, old;
    CHECK(pipe(ends) == 0 && pipe(full) == 0);
    unsigned in = 1u << ends[0], out = 1u << ends[1];
    reading[0] = in;
    writing[0] = out | in;
    CHECK(select(ends[1] + 1, reading, writing, 0, 0) == 1 && !reading[0] && writing[0] == out);
    reading[0] = in;
    CHECK(select(ends[1] + 1, reading, 0, 0, now) == 0 && !reading[0]);
    reading[0] = in;
    CHECK(pselect(ends[1] + 1, reading, 0, 0, soon, 0) == 0 && write(ends[1], "x", 1) == 1);
    reading[0] = in;
    CHECK(pselect(ends[0] + 1, reading, 0, 0, 0, 0) == 1 && reading[0] == in);
    CHECK(pselect(0, 0, 0, 0, wrong, 0) == -1 && *__error() == 22 && select(-1, 0, 0, 0, now) == -1);
    reading[0] = 1u << 31;
    CHECK(select(32, reading, 0, 0, now) == -1 && *__error() == 9);

    children_ended = 0;
    CHECK(sigaction(SIGCHLD, &action, &old) == 0 && sigprocmask(1, &block, &before) == 0);
    int child = fork();
    if (!child) _exit(0);
    CHECK(waitpid(child, &status, 0) == child && !children_ended);
    CHECK(pselect(0, 0, 0, 0, later, &none) == -1 && *__error() == 4 && children_ended == 1);
    unsigned after;
    CHECK(sigprocmask(3, &before, &after) == 0 && after == (before | block));
    CHECK(sigaction(SIGCHLD, &old, 0) == 0 && close(ends[1]) == 0 && read(ends[0], &status, 1) == 1);
    reading[0] = in;
    CHECK(select(ends[0] + 1, reading, 0, 0, 0) == 1); // the end is news too
    CHECK(close(ends[0]) == 0 && close(full[0]) == 0);
    writing[0] = 1u << full[1];
    CHECK(select(full[1] + 1, 0, writing, 0, 0) == 1 && close(full[1]) == 0);

    CHECK(mkfifo("fifo", 0640) == 0 && mkfifo("fifo", 0640) == -1 && *__error() == 17);
    CHECK(system("(echo through > fifo) & read line < fifo; test \"$line\" = through") == 0);
    char path[8];
    double loads[3] = {-1, -1, -1};
    CHECK(confstr(1, 0, 0) == 30 && confstr(1, path, 8) == 30 && !strcmp(path, "/usr/bi"));
    CHECK(getloadavg(loads, 3) == 3 && loads[0] >= 0 && loads[2] >= 0);
    return !ttyname(child = open("fifo", 2)) && *__error() == 25 && close(child) == 0;
}

static int check_spawn(void) {
    int in[2], out[2], child, status;
    char text[16] = "";
    void *actions, *attributes;
    char *arguments[] = {program, "add", 0};
    CHECK(pipe(in) == 0 && pipe(out) == 0 && dup2(out[1], 9) == 9);
    CHECK(fcntl(9, 2, 1) == 0 && fcntl(in[1], 2, 1) == 0); // FD_CLOEXEC
    // Our side of the pipe does not wait. The child's still does.
    CHECK(posix_spawn_file_actions_init(&actions) == 0);
    CHECK(posix_spawn_file_actions_adddup2(&actions, in[0], 0) == 0);
    CHECK(posix_spawn_file_actions_adddup2(&actions, out[1], 1) == 0);
    CHECK(posix_spawn_file_actions_addclose(&actions, out[0]) == 0);
    CHECK(posix_spawn(&child, program, &actions, 0, arguments, environ) == 0);
    CHECK(close(in[0]) == 0 && close(out[1]) == 0 && close(9) == 0);
    CHECK(write(in[1], "40 2", 4) == 4 && read(out[0], text, 16) == 2 && !strcmp(text, "42"));
    CHECK(waitpid(child, &status, 0) == child && EXITED(status, 7));
    CHECK(close(in[1]) == 0 && close(out[0]) == 0 && posix_spawn_file_actions_destroy(&actions) == 0);

    // A folder, a file, a group and a mask.
    CHECK(system("mkdir inner") == 0 && posix_spawn_file_actions_init(&actions) == 0);
    CHECK(posix_spawn_file_actions_addchdir_np(&actions, "inner") == 0);
    CHECK(posix_spawn_file_actions_addopen(&actions, 1, "output", CREATE_AND_WRITE, 0600) == 0);
    CHECK(posix_spawnattr_init(&attributes) == 0 && posix_spawnattr_setflags(&attributes, 2 | 8) == 0);
    CHECK(posix_spawnattr_setpgroup(&attributes, 0) == 0);
    CHECK(posix_spawnattr_setsigmask(&attributes, &term_bit) == 0);
    char *surroundings[] = {program, "surroundings", "/inner", 0};
    CHECK(posix_spawn(&child, program, &actions, &attributes, surroundings, environ) == 0);
    CHECK(waitpid(child, &status, 0) == child && status == SIGTERM);
    char *pwd[] = {"sh", "-c", "pwd", 0};
    CHECK(posix_spawnp(&child, "sh", &actions, 0, pwd, environ) == 0);
    CHECK(waitpid(child, &status, 0) == child && status == 0);
    CHECK(system("grep -q '/inner$' inner/output") == 0);
    CHECK(posix_spawnattr_destroy(&attributes) == 0 && posix_spawn_file_actions_destroy(&actions) == 0);
    CHECK(posix_spawnp(&child, "no such program", 0, 0, pwd, environ) == 2);
    CHECK(posix_spawn_file_actions_init(&actions) == 0);
    CHECK(posix_spawn_file_actions_addclose(&actions, 77) == 0);
    CHECK(posix_spawnp(&child, "sh", &actions, 0, pwd, environ) == 9);
    return posix_spawn_file_actions_destroy(&actions) == 0;
}

static int check_streams(void) {
    char text[32];
    FILE *stream = popen("echo one; echo two; exit 3", "r");
    CHECK(stream && fgets(text, 32, stream) && !strcmp(text, "one\n"));
    CHECK(fgets(text, 32, stream) && !fgets(text, 32, stream) && pclose(stream) == 3 << 8);
    stream = popen("cat > written", "w");
    CHECK(stream && fputs("line\n", stream) >= 0 && pclose(stream) == 0);
    CHECK(system("test \"$(cat written)\" = line") == 0 && system(0) == 1);
    CHECK(!popen("true", "x") && *__error() == 22);
    return 1;
}

// Several threads start programs, and the first one forks meanwhile.
static void *start_some(void *result) {
    for (int i = 0; i < 20; i++) {
        int child, status;
        char *arguments[] = {"sh", "-c", "exit 4", 0};
        if (posix_spawnp(&child, "sh", 0, 0, arguments, environ)) return result;
        if (waitpid(child, &status, 0) != child || !EXITED(status, 4)) return result;
    }
    return 0;
}
// A copy of a program with threads can go on without exec: it notices signals
// in a loop without system calls, and starts threads of its own.
static void *add_one(void *number) {
    ++*(int *)number;
    return 0;
}
static int go_on(int ready) {
    struct signal_action action = {.handler = note_child};
    void *thread;
    int number = 11;
    children_ended = 0;
    sigaction(SIGCHLD, &action, 0);
    write(ready, "x", 1);
    while (!children_ended) {}
    if (pthread_create(&thread, 0, add_one, &number) || pthread_join(thread, 0)) return 3;
    return number;
}

static int check_threads(void) {
    void *threads[4], *failed;
    int status;
    for (int i = 0; i < 4; i++) CHECK(pthread_create(&threads[i], 0, start_some, program) == 0);
    for (int i = 0; i < 20; i++) {
        int child = fork();
        if (!child) {
            void *memory = malloc(100000);
            free(memory);
            execlp("sh", "sh", "-c", "exit 5", (char *)0);
            _exit(1);
        }
        CHECK(waitpid(child, &status, 0) == child && EXITED(status, 5));
    }
    for (int i = 0; i < 20; i++) {
        int ready[2];
        char byte;
        CHECK(pipe(ready) == 0);
        int child = fork();
        if (!child) exit(go_on(ready[1]));
        CHECK(read(ready[0], &byte, 1) == 1 && kill(child, SIGCHLD) == 0);
        CHECK(waitpid(child, &status, 0) == child && EXITED(status, 12));
        CHECK(close(ready[0]) == 0 && close(ready[1]) == 0);
    }
    for (int i = 0; i < 4; i++) CHECK(pthread_join(threads[i], &failed) == 0 && !failed);
    return 1;
}

int main(int count, char **arguments) {
    program = arguments[0];
    if (count > 1 && arguments[1][0] != '/') return run_copy(arguments);
    return count == 2 && chdir(arguments[1]) == 0 && check_fork() && check_ports() && check_signals() &&
                   check_exec(arguments[1]) && check_ioctl() && check_select() && check_spawn() && check_streams() && check_threads()
               ? 42
               : 1;
}
