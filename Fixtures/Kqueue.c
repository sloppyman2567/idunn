// Waits for all kinds of events with kqueue. The argument is the name of a file to make.
// Numbers are from Apple's sys/event.h and sys/errno.h, and results from xnu's kern_event.c.
typedef __UINTPTR_TYPE__ uintptr_t;
typedef __INTPTR_TYPE__ intptr_t;
int printf(const char *format, ...);
void *memset(void *to, int byte, __SIZE_TYPE__ size);
int *__error(void);
#define errno (*__error())
int pipe(int fds[2]);
int socketpair(int domain, int kind, int protocol, int pair[2]);
long read(int fd, void *buffer, __SIZE_TYPE__ size);
long write(int fd, const void *buffer, __SIZE_TYPE__ size);
int open(const char *path, int flags, ...);
int close(int fd);
int dup2(int from, int to);
int fork(void);
int kill(int process, int signal);
int getpid(void);
int waitpid(int process, int *status, int options);
int usleep(unsigned time);
void _exit(int status);
typedef struct thread *pthread_t;
int pthread_create(pthread_t *thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(pthread_t thread, void **result);
struct pollfd {
    int fd;
    short events, revents;
};
int poll(struct pollfd *fds, unsigned count, int timeout);
struct timespec {
    long seconds, nanoseconds;
};
int clock_gettime(int clock, struct timespec *time);
unsigned long long mach_absolute_time(void);
extern unsigned mach_task_self_;
int mach_port_allocate(unsigned task, unsigned right, unsigned *name);
int mach_port_insert_member(unsigned task, unsigned name, unsigned set);
int mach_port_mod_refs(unsigned task, unsigned name, unsigned right, int delta);
typedef struct {
    unsigned bits, size, remote, local, voucher;
    int id;
    unsigned trailer[2];
} message;
int mach_msg(message *message, int option, unsigned size, unsigned room, unsigned from, unsigned timeout, unsigned notify);

struct kevent {
    uintptr_t ident;
    short filter;
    unsigned short flags;
    unsigned fflags;
    intptr_t data;
    void *udata;
};
struct kevent64_s {
    unsigned long long ident;
    short filter;
    unsigned short flags;
    unsigned fflags;
    long long data;
    unsigned long long udata, more[2];
};
int kqueue(void);
int kevent(int queue, const struct kevent *changes, int change_count, struct kevent *events, int event_count,
           const struct timespec *time);
int kevent64(int queue, const struct kevent64_s *changes, int change_count, struct kevent64_s *events, int event_count,
             unsigned flags, const struct timespec *time);
enum { READ = -1, WRITE = -2, VNODE = -4, PROC = -5, TIMER = -7, MACHPORT = -8, USER = -10 };
enum { ADD = 1, DELETE = 2, ENABLE = 4, DISABLE = 8, ONESHOT = 0x10, CLEAR = 0x20, RECEIPT = 0x40, DISPATCH = 0x80 };
enum { BY_UDATA = 0x100, ERROR = 0x4000, END = 0x8000 };
#define TRIGGER 0x01000000u
#define EXIT 0x80000000u
#define EXIT_STATUS 0x04000000u
enum { ENOENT = 2, ESRCH = 3, EINTR = 4, ENXIO = 6, EBADF = 9, EINVAL = 22, ENOTSUP = 45 };

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s, errno %d\n", __LINE__, #condition, errno);                        \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)

static int queue;
static struct kevent got[8];
static const struct timespec now = {0, 0}, moment = {0, 20000000}, long_time = {10, 0};
static int change(uintptr_t ident, int filter, int flags, unsigned fflags, intptr_t data) {
    struct kevent event = {ident, (short)filter, (unsigned short)flags, fflags, data, (void *)(ident + 5)};
    return kevent(queue, &event, 1, 0, 0, 0) ? errno : 0;
}
static int wait(const struct timespec *time) {
    memset(got, 0xaa, sizeof got);
    return kevent(queue, 0, 0, got, 8, time);
}

static void *append_later(void *path) {
    usleep(20000);
    int file = open(path, 9); // O_WRONLY | O_APPEND
    write(file, "678", 3);
    close(file);
    return 0;
}
static int check_descriptors(const char *path) {
    int ends[2], pair[2], file;
    char bytes[16];
    CHECK(!pipe(ends) && wait(&now) == 0 && wait(&moment) == 0);
    CHECK(!change(ends[0], READ, ADD, 0, 0) && wait(&now) == 0 && write(ends[1], "hello", 5) == 5);
    // It stays until everything is read.
    for (int i = 0; i < 2; i++) {
        CHECK(wait(&long_time) == 1 && got[0].ident == (uintptr_t)ends[0] && got[0].filter == READ && got[0].data == 5);
        CHECK(got[0].udata == (void *)(got[0].ident + 5) && !(got[0].flags & (END | ERROR)));
    }
    CHECK(read(ends[0], bytes, 16) == 5 && wait(&now) == 0);
    // With EV_CLEAR only something new counts.
    CHECK(!change(ends[0], READ, DELETE, 0, 0) && change(ends[0], READ, DELETE, 0, 0) == ENOENT);
    CHECK(!change(ends[0], READ, ADD | CLEAR, 0, 0) && write(ends[1], "one", 3) == 3);
    CHECK(wait(&now) == 1 && wait(&now) == 0 && write(ends[1], "two", 3) == 3 && wait(&now) == 1 && got[0].data == 6);
    // Off and on again.
    CHECK(!change(ends[0], READ, DISABLE, 0, 0) && write(ends[1], "x", 1) == 1 && wait(&now) == 0);
    CHECK(!change(ends[0], READ, ENABLE, 0, 0) && wait(&now) == 1 && got[0].data == 7);
    CHECK(!change(ends[0], READ, DELETE, 0, 0) && !change(ends[0], READ, ADD | DISPATCH, 0, 0));
    CHECK(wait(&now) == 1 && wait(&now) == 0 && !change(ends[0], READ, ENABLE, 0, 0) && wait(&now) == 1);
    CHECK(!change(ends[0], READ, DELETE, 0, 0) && !change(ends[0], READ, ADD | ONESHOT, 0, 0));
    CHECK(wait(&now) == 1 && wait(&now) == 0 && change(ends[0], READ, ENABLE, 0, 0) == ENOENT);
    // The other end closes.
    CHECK(read(ends[0], bytes, 16) == 7 && !change(ends[0], READ, ADD, 0, 0) && !close(ends[1]));
    CHECK(wait(&long_time) == 1 && got[0].flags & END && got[0].data == 0);
    // Closing a descriptor ends its events, and so does dup2 over it.
    CHECK(!close(ends[0]) && wait(&now) == 0 && change(ends[0], READ, DELETE, 0, 0) == ENOENT);
    CHECK(!pipe(ends) && write(ends[1], "x", 1) == 1 && !change(ends[0], READ, ADD, 0, 0) && wait(&now) == 1);
    CHECK(dup2(ends[1], ends[0]) == ends[0] && wait(&now) == 0 && !close(ends[0]) && !close(ends[1]));

    // Reading and writing on the same socket.
    CHECK(!socketpair(1, 1, 0, pair) && !change(pair[0], WRITE, ADD, 0, 0) && !change(pair[0], READ, ADD, 0, 0));
    CHECK(wait(&now) == 1 && got[0].filter == WRITE && got[0].data > 1000 && write(pair[1], "abc", 3) == 3);
    CHECK(wait(&now) == 2 && got[0].filter + got[1].filter == READ + WRITE && kevent(queue, 0, 0, got, 1, &now) == 1);
    CHECK(!close(pair[0]) && !close(pair[1]) && wait(&now) == 0);

    // A file tells how much is left, and nothing at its end.
    CHECK((file = open(path, 0x202, 0600)) >= 0 && write(file, "12345", 5) == 5);
    CHECK(!change(file, READ, ADD, 0, 0) && wait(&moment) == 0);
    CHECK(!change(file, READ, ADD, 0, 0) && !change(file, READ, DISABLE, 0, 0) && !change(file, READ, ENABLE, 0, 0) && wait(&now) == 0);
    // It says so when the file grows, also while a thread waits.
    pthread_t thread;
    CHECK(!pthread_create(&thread, 0, append_later, (void *)path) && wait(&long_time) == 1 && got[0].data == 3);
    CHECK(!pthread_join(thread, 0) && !close(file));
    CHECK((file = open(path, 0)) >= 0 && read(file, bytes, 2) == 2 && !change(file, READ, ADD, 0, 0));
    CHECK(wait(&now) == 1 && got[0].data == 6 && !close(file));
    return 1;
}

static int check_errors(void) {
    struct kevent events[2] = {{77, READ, ADD, 0, 0, 0}, {1, USER, ADD | RECEIPT, 0, 0, 0}};
    int ends[2];
    char byte;
    CHECK(change(77, READ, ADD, 0, 0) == EBADF && change(1, USER, ENABLE, 0, 0) == ENOENT && change(1, 5, ADD, 0, 0) == EINVAL);
    // With room, errors and receipts come as events.
    CHECK(kevent(queue, events, 2, got, 8, 0) == 2 && got[0].flags & ERROR && got[0].data == EBADF);
    CHECK(got[1].ident == 1 && got[1].flags & ERROR && got[1].data == 0 && !change(1, USER, DELETE, 0, 0));
    CHECK(kevent(77, 0, 0, got, 1, &now) == -1 && errno == EBADF && !pipe(ends));
    CHECK(kevent(ends[0], 0, 0, got, 1, &now) == -1 && errno == EBADF && !close(ends[0]) && !close(ends[1]));
    CHECK(read(queue, &byte, 1) == -1 && errno == ENXIO && write(queue, &byte, 1) == -1 && errno == ENXIO);
    CHECK(change(0x7ffffff0, PROC, ADD, EXIT, 0) == ESRCH && change(0x20ffff03, MACHPORT, ADD, 0, 0) == ENOENT);
    return 1;
}

static int check_user(void) {
    CHECK(!change(1, USER, ADD | CLEAR, 0xf, 0) && wait(&now) == 0);
    CHECK(!change(1, USER, 0, TRIGGER | 0x80000000u | 0x30, 9) && wait(&now) == 1 && got[0].fflags == 0x3f && got[0].data == 9);
    CHECK(wait(&now) == 0 && !change(1, USER, DELETE, 0, 0));
    // Without EV_CLEAR it stays.
    CHECK(!change(1, USER, ADD, 0, 0) && !change(1, USER, 0, TRIGGER, 0) && wait(&now) == 1 && wait(&now) == 1);
    CHECK(!change(1, USER, DELETE, 0, 0) && wait(&now) == 0);
    // The same number twice, told apart by udata.
    struct kevent two[2] = {{1, USER, ADD | BY_UDATA, TRIGGER, 0, (void *)1}, {1, USER, ADD | BY_UDATA, TRIGGER, 0, (void *)2}};
    CHECK(!kevent(queue, two, 2, 0, 0, 0) && wait(&now) == 2);
    two[0].flags = two[1].flags = DELETE | BY_UDATA;
    CHECK(!kevent(queue, two, 2, 0, 0, 0));
    return 1;
}

static int check_timers(void) {
    struct timespec time;
    CHECK(!change(1, TIMER, ADD, 0, 10) && wait(&long_time) == 1 && got[0].filter == TIMER && got[0].data >= 1);
    CHECK(wait(&long_time) == 1 && !usleep(50000) && wait(&now) == 1 && got[0].data >= 3 && !change(1, TIMER, DELETE, 0, 0));
    CHECK(!change(2, TIMER, ADD | ONESHOT, 2, 500) && wait(&long_time) == 1 && got[0].data == 1 && wait(&moment) == 0);
    // Points in time: of the calendar, and of mach_absolute_time.
    CHECK(!clock_gettime(0, &time) && !change(3, TIMER, ADD, 8 | 1, time.seconds - 5) && wait(&long_time) == 1);
    CHECK(!change(3, TIMER, ADD, 8 | 1, time.seconds + 1000) && wait(&moment) == 0 && !change(3, TIMER, DELETE, 0, 0));
    unsigned long long start = mach_absolute_time();
    CHECK(!change(4, TIMER, ADD, 8 | 0x100, (intptr_t)start + 30000000) && wait(&long_time) == 1);
    CHECK(mach_absolute_time() - start >= 30000000 && wait(&now) == 0 && change(4, TIMER, DELETE, 0, 0) == ENOENT);
    CHECK(change(5, TIMER, ADD, 3, 1) == EINVAL && change(5, TIMER, ADD, 1, (intptr_t)1 << 60) == 34);
    // Neither does the time of a wait end too early.
    start = mach_absolute_time();
    CHECK(wait(&moment) == 0 && mach_absolute_time() - start >= 20000000);
    return 1;
}

static int check_processes(void) {
    int ends[2], status;
    char byte;
    CHECK(!pipe(ends));
    int child = fork();
    if (!child) {
        // Queues are not inherited (fork(2)).
        int is_gone = kevent(queue, 0, 0, got, 1, &now) == -1 && errno == EBADF;
        close(ends[1]);
        read(ends[0], &byte, 1);
        _exit(is_gone ? 7 : 8);
    }
    CHECK(!change(child, PROC, ADD, EXIT | EXIT_STATUS, 0) && wait(&moment) == 0 && !close(ends[1]));
    CHECK(wait(&long_time) == 1 && got[0].ident == (uintptr_t)child && got[0].data == 7 << 8 && got[0].flags & END);
    CHECK(got[0].fflags == (EXIT | EXIT_STATUS) && wait(&now) == 0 && waitpid(child, &status, 0) == child && status == 7 << 8);
    CHECK(!close(ends[0]) && change(getpid(), PROC, ADD, 0x40000000, 0) == ENOTSUP);
    // Ended by a signal.
    if (!(child = fork())) {
        for (;;) usleep(100000);
    }
    CHECK(!change(child, PROC, ADD, EXIT | EXIT_STATUS, 0) && !kill(child, 9) && wait(&long_time) == 1 && got[0].data == 9);
    CHECK(waitpid(child, &status, 0) == child);
    return 1;
}

static int check_ports(void) {
    unsigned self = mach_task_self_, port, other, set;
    message text = {20, 24, 0, 0, 0, 1, {0, 0}};
    CHECK(!mach_port_allocate(self, 1, &port) && !mach_port_allocate(self, 1, &other) && !mach_port_allocate(self, 3, &set));
    CHECK(!change(set, MACHPORT, ADD | CLEAR, 0, 0) && !mach_port_insert_member(self, port, set) && wait(&now) == 0);
    text.remote = port;
    CHECK(!mach_msg(&text, 1, 24, 0, 0, 0, 0) && wait(&now) == 1 && got[0].ident == set && got[0].data == port && wait(&now) == 0);
    // A port that joins later.
    CHECK(!mach_msg(&text, 2, 0, sizeof text, set, 0, 0) && !mach_port_insert_member(self, other, set));
    text = (message){20, 24, other, 0, 0, 1, {0, 0}};
    CHECK(!mach_msg(&text, 1, 24, 0, 0, 0, 0) && wait(&now) == 1 && got[0].data == other);
    CHECK(!mach_msg(&text, 2, 0, sizeof text, set, 0, 0));
    // A port alone stays until it is empty, and tells when it is gone.
    CHECK(!change(port, MACHPORT, ADD, 0, 0));
    text = (message){20, 24, port, 0, 0, 1, {0, 0}};
    CHECK(!mach_msg(&text, 1, 24, 0, 0, 0, 0) && !change(set, MACHPORT, DELETE, 0, 0) && wait(&now) == 1 && wait(&now) == 1);
    CHECK(!mach_msg(&text, 2, 0, sizeof text, port, 0, 0) && wait(&now) == 0);
    CHECK(!mach_port_mod_refs(self, port, 1, -1) && wait(&long_time) == 1 && got[0].flags & END && wait(&now) == 0);
    return 1;
}

static void *wake_later(void *unused) {
    (void)unused;
    usleep(20000);
    change(1, USER, ADD | ONESHOT, 0, 0);
    usleep(5000);
    change(1, USER, 0, TRIGGER, 0);
    return 0;
}
static int check_threads(void) {
    pthread_t thread;
    CHECK(!pthread_create(&thread, 0, wake_later, 0) && wait(&long_time) == 1 && got[0].filter == USER && !pthread_join(thread, 0));
    // A queue can be polled, and be in another one.
    struct pollfd look = {queue, 1, 0};
    int outer = kqueue(), inner = queue;
    CHECK(outer >= 0 && poll(&look, 1, 0) == 0 && !change(1, USER, ADD, TRIGGER, 0) && poll(&look, 1, 0) == 1);
    queue = outer;
    CHECK(!change(inner, READ, ADD, 0, 0) && wait(&now) == 1 && got[0].ident == (uintptr_t)inner);
    queue = inner;
    CHECK(!change(1, USER, DELETE, 0, 0) && poll(&look, 1, 0) == 0 && !close(outer));
    return 1;
}

static int check_64(void) {
    struct kevent64_s events[2] = {{3, USER, ADD | ONESHOT, TRIGGER, 0, 1ull << 40, {0, 0}}};
    CHECK(kevent64(queue, events, 1, events, 2, 0, &now) == 1 && events[0].udata == 1ull << 40 && events[0].ident == 3);
    CHECK(kevent64(queue, 0, 0, events, 2, 1, 0) == 0 && kevent64(queue, 0, 0, events, 2, 1 << 20, 0) == -1 && errno == EINVAL);
    return 1;
}

int main(int argc, char **argv) {
    queue = kqueue();
    return argc == 2 && queue > 2 && check_descriptors(argv[1]) && check_errors() && check_user() && check_timers() &&
                   check_processes() && check_ports() && check_threads() && check_64() && !close(queue)
               ? 42
               : 1;
}
