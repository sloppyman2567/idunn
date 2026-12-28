// Other processes: fork, exec, posix_spawn, waiting, popen and system. The
// host's side is Source/Processes.rs.
#include "Thread.h"

#define SHELL "/bin/sh"
#define DEFAULT_PATH "/usr/bin:/bin"
#define ENOEXEC 8
#define EACCES 13
#define F_SETFD 2
#define FD_CLOEXEC 1
enum { SIGINT = 2, SIGQUIT = 3, SIGCHLD = 20, SIG_BLOCK = 1, SIG_SETMASK = 3 };

int kernel_fork(long *is_child);
int kernel_spawn(int *process, const char *path, const void *description,
                 char *const arguments[], char *const environment[]);
struct signal_action {
    void *handler;
    uint32_t mask;
    int flags;
};
int sigaction(int signal, const struct signal_action *restrict new,
              struct signal_action *restrict old);
int execve(const char *path, char *const arguments[], char *const environment[]);
int wait4(int process, int *status, int options, void *usage);
int pipe(int fds[2]);
int kill(int process, int signal);
int fclose(FILE *stream);

// ---- fork ----

struct fork_handlers {
    struct fork_handlers *next, *previous;
    void (*prepare)(void), (*parent)(void), (*child)(void);
};
static struct fork_handlers *first_handlers, *last_handlers;
static struct lock handlers_lock;

EXPORT int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void)) {
    struct fork_handlers *new = malloc(sizeof *new);
    if (!new) return ENOMEM;
    acquire(&handlers_lock);
    *new = (struct fork_handlers){NULL, last_handlers, prepare, parent, child};
    *(last_handlers ? &last_handlers->next : &first_handlers) = new;
    last_handlers = new;
    release(&handlers_lock);
    return 0;
}

// The child has only the calling thread. This thread holds our locks meanwhile,
// so that no other one leaves something half done in the child.
EXPORT int fork(void) {
    struct lock *const locks[] = {&exit_lock,        &streams_lock, &zone_lock,
                                  &environment_lock, &keys_lock,    &threads_lock,
                                  &exceptions_lock};
    enum { COUNT = sizeof locks / sizeof *locks };
    for (struct fork_handlers *one = last_handlers; one; one = one->previous) {
        if (one->prepare) one->prepare();
    }
    lock_images();
    acquire(&handlers_lock);
    for (int i = 0; i < COUNT; i++) acquire(locks[i]);
    _malloc_fork_prepare();
    long is_child = 0;
    int process = kernel_fork(&is_child);
    int error = errno;
    if (is_child) {
        process = 0;
        forget_other_threads();
        free_streams_of_other_threads();
        forget_workers();
        forget_ports();
    }
    is_child ? _malloc_fork_child() : _malloc_fork_parent();
    for (int i = COUNT; i--;) release(locks[i]);
    release(&handlers_lock);
    unlock_images();
    for (struct fork_handlers *one = first_handlers; one; one = one->next) {
        void (*after)(void) = is_child ? one->child : one->parent;
        if (after) after();
    }
    errno = error;
    return process;
}
// The parent goes on at once, which programs cannot rely on not to happen.
EXPORT int vfork(void) { return fork(); }

// ---- Finding programs ----

// Call `run` for a name with a slash, or for each place in `search` that may
// have it. `run` returns an error, or 0 if it worked. A place that has no such
// program does not end the search.
struct start {
    int (*run)(struct start *start, const char *path);
    char *const *arguments, *const *environment;
    const void *description;
    int *process;
};

// A file that is no program is a script for the shell, which exec does not know.
static int run_or_interpret(struct start *start, const char *path) {
    int error = start->run(start, path);
    if (error != ENOEXEC) return error;
    size_t count = 0;
    while (start->arguments[count]) count++;
    const char *arguments[count + 3];
    arguments[0] = "sh";
    arguments[1] = path;
    for (size_t i = 1; i < count; i++) arguments[i + 1] = start->arguments[i];
    arguments[count ? count + 1 : 2] = NULL;
    struct start shell = *start;
    shell.arguments = (char *const *)arguments;
    return shell.run(&shell, SHELL);
}

static int find_program(struct start *start, const char *name, const char *search) {
    if (!*name) return ENOENT;
    if (strchr(name, '/')) return run_or_interpret(start, name);
    if (!search) search = DEFAULT_PATH;
    int result = ENOENT;
    for (const char *place = search, *end;; place = end + 1) {
        end = strchr(place, ':');
        size_t size = end ? (size_t)(end - place) : strlen(place);
        char path[PATH_SIZE];
        // An empty place is the current folder.
        int length = snprintf(path, sizeof path, "%.*s/%s", size ? (int)size : 1,
                              size ? place : ".", name);
        if (length < PATH_SIZE) {
            int error = run_or_interpret(start, path);
            if (error == EACCES) {
                result = EACCES; // if no other place has it
            } else if (error != ENOENT && error != ENOTDIR && error != ELOOP &&
                       error != ENAMETOOLONG) {
                return error;
            }
        }
        if (!end) return result;
    }
}

// ---- exec ----

static int run_exec(struct start *start, const char *path) {
    execve(path, start->arguments, start->environment);
    return errno;
}
EXPORT int execvP(const char *name, const char *search, char *const arguments[]) {
    struct start start = {run_exec, arguments, environ, NULL, NULL};
    errno = find_program(&start, name, search);
    return -1;
}
EXPORT int execvp(const char *name, char *const arguments[]) {
    return execvP(name, getenv("PATH"), arguments);
}
EXPORT int execv(const char *path, char *const arguments[]) {
    return execve(path, arguments, environ);
}

// How many there are before the NULL, with the named one.
static size_t count_arguments(va_list arguments) {
    size_t count = 1;
    while (va_arg(arguments, char *)) count++;
    return count;
}
#define COLLECT(last)                                                                              \
    va_list arguments;                                                                             \
    va_start(arguments, last);                                                                     \
    size_t count = last ? count_arguments(arguments) : 0;                                          \
    va_end(arguments);                                                                             \
    char *all[count + 1];                                                                          \
    va_start(arguments, last);                                                                     \
    if (count) all[0] = (char *)(uintptr_t)last;                                                   \
    for (size_t i = 1; i <= count; i++) all[i] = va_arg(arguments, char *);                        \
    all[count] = NULL
EXPORT int execl(const char *path, const char *first, ...) {
    COLLECT(first);
    va_end(arguments);
    return execv(path, all);
}
EXPORT int execlp(const char *name, const char *first, ...) {
    COLLECT(first);
    va_end(arguments);
    return execvp(name, all);
}
EXPORT int execle(const char *path, const char *first, ...) {
    COLLECT(first);
    char *const *environment = va_arg(arguments, char *const *);
    va_end(arguments);
    return execve(path, all, environment);
}

// ---- Waiting ----

EXPORT int waitpid(int process, int *status, int options) {
    return wait4(process, status, options, NULL);
}
EXPORT int wait(int *status) { return wait4(-1, status, 0, NULL); }
EXPORT int wait3(int *status, int options, void *usage) {
    return wait4(-1, status, options, usage);
}
EXPORT int killpg(int group, int signal) {
    if (group == 1) {
        errno = ESRCH;
        return -1;
    }
    return kill(-group, signal);
}

// ---- posix_spawn ----
// The structures are those of the kernel (xnu bsd/sys/spawn_internal.h). The
// public types are pointers to them.

struct attributes {
    short flags, padding;
    uint32_t default_signals, signal_mask;
    int group;
};
enum { ACTION_OPEN, ACTION_CLOSE, ACTION_DUP2, ACTION_INHERIT, ACTION_CHDIR = 5, ACTION_FCHDIR };
struct file_action {
    int kind, fd;
    union {
        struct {
            int flags;
            unsigned short mode;
            char path[PATH_SIZE];
        } open;
        int new_fd;
        char folder[PATH_SIZE];
    };
};
_Static_assert(sizeof(struct file_action) == 1040, "the layout of _psfa_action_t");
struct actions {
    int room, count;
    struct file_action list[];
};
struct description {
    size_t attributes_size;
    const struct attributes *attributes;
    size_t actions_size;
    const struct actions *actions;
    void *others[16]; // sizes and pointers for what only macOS has
};
enum { SETPGROUP = 2, SETSIGDEF = 4, SETSIGMASK = 8 };

EXPORT int posix_spawnattr_init(struct attributes **attributes) {
    *attributes = calloc(1, sizeof **attributes);
    return *attributes ? 0 : ENOMEM;
}
EXPORT int posix_spawnattr_destroy(struct attributes **attributes) {
    free(*attributes);
    *attributes = NULL;
    return 0;
}
#define ATTRIBUTE(name, type, field)                                                               \
    EXPORT int posix_spawnattr_set##name(struct attributes **attributes, type value) {             \
        (*attributes)->field = value;                                                              \
        return 0;                                                                                  \
    }
#define ATTRIBUTE_GETTER(name, type, field)                                                        \
    EXPORT int posix_spawnattr_get##name(const struct attributes **attributes, type *value) {      \
        *value = (*attributes)->field;                                                             \
        return 0;                                                                                  \
    }
#define SIGNAL_ATTRIBUTE(name, field)                                                              \
    EXPORT int posix_spawnattr_set##name(struct attributes **attributes, const uint32_t *set) {    \
        (*attributes)->field = *set;                                                               \
        return 0;                                                                                  \
    }
ATTRIBUTE(flags, short, flags)
ATTRIBUTE_GETTER(flags, short, flags)
ATTRIBUTE(pgroup, int, group)
ATTRIBUTE_GETTER(pgroup, int, group)
SIGNAL_ATTRIBUTE(sigdefault, default_signals)
ATTRIBUTE_GETTER(sigdefault, uint32_t, default_signals)
SIGNAL_ATTRIBUTE(sigmask, signal_mask)
ATTRIBUTE_GETTER(sigmask, uint32_t, signal_mask)

EXPORT int posix_spawn_file_actions_init(struct actions **actions) {
    enum { FIRST_ROOM = 2 };
    *actions = calloc(1, sizeof **actions + FIRST_ROOM * sizeof(struct file_action));
    if (!*actions) return ENOMEM;
    (*actions)->room = FIRST_ROOM;
    return 0;
}
EXPORT int posix_spawn_file_actions_destroy(struct actions **actions) {
    free(*actions);
    *actions = NULL;
    return 0;
}

// Returns an error. *new is an empty action at the end of the list.
static int add_action(struct actions **actions, int kind, int fd, struct file_action **new) {
    enum { MOST_FILES = 10240 };
    if (fd < 0 || fd >= MOST_FILES) return EBADF;
    struct actions *all = *actions;
    if (all->count == all->room) {
        int room = 2 * all->room;
        all = realloc(all, sizeof *all + (size_t)room * sizeof(struct file_action));
        if (!all) return ENOMEM;
        all->room = room;
        *actions = all;
    }
    *new = &all->list[all->count++];
    memset(*new, 0, sizeof **new);
    (*new)->kind = kind;
    (*new)->fd = fd;
    return 0;
}
static int set_path(struct actions *actions, char *to, const char *path) {
    size_t size = strlen(path) + 1;
    if (size > PATH_SIZE) {
        actions->count--;
        return ENAMETOOLONG;
    }
    memcpy(to, path, size);
    return 0;
}
EXPORT int posix_spawn_file_actions_addopen(struct actions **actions, int fd,
                                            const char *restrict path, int flags,
                                            unsigned short mode) {
    struct file_action *new;
    int error = add_action(actions, ACTION_OPEN, fd, &new);
    if (error) return error;
    new->open.flags = flags;
    new->open.mode = mode;
    return set_path(*actions, new->open.path, path);
}
EXPORT int posix_spawn_file_actions_addclose(struct actions **actions, int fd) {
    struct file_action *new;
    return add_action(actions, ACTION_CLOSE, fd, &new);
}
EXPORT int posix_spawn_file_actions_adddup2(struct actions **actions, int fd, int new_fd) {
    struct file_action *new;
    if (new_fd < 0) return EBADF;
    int error = add_action(actions, ACTION_DUP2, fd, &new);
    if (!error) new->new_fd = new_fd;
    return error;
}
EXPORT int posix_spawn_file_actions_addinherit_np(struct actions **actions, int fd) {
    struct file_action *new;
    return add_action(actions, ACTION_INHERIT, fd, &new);
}
EXPORT int posix_spawn_file_actions_addchdir_np(struct actions **actions, const char *path) {
    struct file_action *new;
    int error = add_action(actions, ACTION_CHDIR, 0, &new);
    return error ? error : set_path(*actions, new->folder, path);
}
EXPORT int posix_spawn_file_actions_addfchdir_np(struct actions **actions, int fd) {
    struct file_action *new;
    return add_action(actions, ACTION_FCHDIR, fd, &new);
}

static struct description describe(struct actions *const *actions,
                                   struct attributes *const *attributes) {
    struct description description = {0};
    if (attributes && *attributes) {
        description.attributes = *attributes;
        description.attributes_size = sizeof **attributes;
    }
    if (actions && *actions && (*actions)->count) {
        description.actions = *actions;
        description.actions_size =
            sizeof **actions + (size_t)(*actions)->count * sizeof(struct file_action);
    }
    return description;
}
EXPORT int posix_spawn(int *restrict process, const char *restrict path,
                       struct actions *const *actions, struct attributes *const *attributes,
                       char *const arguments[], char *const environment[]) {
    struct description description = describe(actions, attributes);
    return kernel_spawn(process, path, &description, arguments, environment);
}
static int run_spawn(struct start *start, const char *path) {
    return kernel_spawn(start->process, path, start->description, start->arguments,
                        start->environment);
}
EXPORT int posix_spawnp(int *restrict process, const char *restrict name,
                        struct actions *const *actions, struct attributes *const *attributes,
                        char *const arguments[], char *const environment[]) {
    struct description description = describe(actions, attributes);
    struct start start = {run_spawn, arguments, environment, &description, process};
    return find_program(&start, name, getenv("PATH"));
}

// ---- The shell ----

static int start_shell(const char *command, struct actions **actions,
                       struct attributes **attributes, int *process) {
    char *const arguments[] = {"sh", "-c", (char *)(uintptr_t)command, NULL};
    return posix_spawn(process, SHELL, actions, attributes, arguments, environ);
}
static int wait_for(int process) {
    int status;
    while (waitpid(process, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return status;
}

EXPORT int system(const char *command) {
    if (!command) return access(SHELL, 1) == 0; // X_OK
    // While the command runs, Ctrl-C is for it and not for this program.
    enum { COUNT = 2 };
    static const int signals[COUNT] = {SIGINT, SIGQUIT};
    const struct signal_action ignore = {.handler = (void *)1};
    struct signal_action old[COUNT];
    struct attributes attributes = {.flags = SETSIGDEF | SETSIGMASK}, *pointer = &attributes;
    for (int i = 0; i < COUNT; i++) {
        sigaction(signals[i], &ignore, &old[i]);
        if (old[i].handler != ignore.handler) {
            attributes.default_signals |= 1u << (signals[i] - 1);
        }
    }
    const uint32_t child = 1u << (SIGCHLD - 1);
    sigprocmask(SIG_BLOCK, &child, &attributes.signal_mask);

    int process, status, error = start_shell(command, NULL, &pointer, &process);
    if (!error) {
        status = wait_for(process);
        error = errno;
    } else {
        // As if the shell had not been found, unless there was no process.
        status = error == EAGAIN || error == ENOMEM ? -1 : 127 << 8;
    }
    for (int i = 0; i < COUNT; i++) sigaction(signals[i], &old[i], NULL);
    sigprocmask(SIG_SETMASK, &attributes.signal_mask, NULL);
    errno = error;
    return status;
}

// Streams of popen and their processes.
struct command {
    struct command *next;
    FILE *stream;
    int process;
};
static struct command *commands;
static struct lock commands_lock;

EXPORT FILE *popen(const char *command, const char *mode) {
    int reading = *mode == 'r';
    // "r+" would need a socket.
    if ((!reading && *mode != 'w') || strchr(mode, '+')) {
        errno = EINVAL;
        return NULL;
    }
    int ends[2];
    struct command *new = malloc(sizeof *new);
    if (!new) return NULL;
    if (pipe(ends)) {
        free(new);
        return NULL;
    }
    int own = ends[!reading], other = ends[reading], standard = reading;
    // Later commands must not hold this pipe open.
    fcntl(own, F_SETFD, FD_CLOEXEC);
    FILE *stream = fdopen(own, reading ? "r" : "w");
    struct actions *actions;
    int error = stream ? posix_spawn_file_actions_init(&actions) : errno;
    if (!error) {
        if (other != standard) {
            posix_spawn_file_actions_adddup2(&actions, other, standard);
            posix_spawn_file_actions_addclose(&actions, other);
        }
        error = start_shell(command, &actions, NULL, &new->process);
        posix_spawn_file_actions_destroy(&actions);
    }
    close(other);
    if (error) {
        if (stream) {
            fclose(stream);
        } else {
            close(own);
        }
        free(new);
        errno = error;
        return NULL;
    }
    new->stream = stream;
    acquire(&commands_lock);
    new->next = commands;
    commands = new;
    release(&commands_lock);
    return stream;
}
EXPORT FILE *popen_extension(const char *command, const char *mode) __asm__("_popen$DARWIN_EXTSN");
FILE *popen_extension(const char *command, const char *mode) { return popen(command, mode); }

EXPORT int pclose(FILE *stream) {
    acquire(&commands_lock);
    struct command **link = &commands;
    while (*link && (*link)->stream != stream) link = &(*link)->next;
    struct command *command = *link;
    if (command) *link = command->next;
    release(&commands_lock);
    if (!command) {
        errno = EINVAL;
        return -1;
    }
    int process = command->process;
    free(command);
    fclose(stream);
    return wait_for(process);
}
