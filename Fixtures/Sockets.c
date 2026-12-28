// Sockets, names and interfaces of libSystem. Everything happens on this computer. The
// expected results are from xnu's uipc_syscalls.c, uipc_socket.c and uipc_usrreq.c, from
// Libinfo's si_getaddrinfo.c and from Libc's inet_ntop.c.
#include <stddef.h>
#include <stdint.h>

int printf(const char *pattern, ...), snprintf(char *, size_t, const char *, ...);
void exit(int code);
int *__error(void);
#define errno (*__error())
size_t strlen(const char *);
int strcmp(const char *, const char *), memcmp(const void *, const void *, size_t);
void *memset(void *, int, size_t);
char *strcpy(char *, const char *);
long read(int, void *, size_t), write(int, const void *, size_t);
int open(const char *, int, ...), close(int), pipe(int *), unlink(const char *), dup2(int, int);
int fcntl(int, int, ...), ioctl(int, unsigned long, ...), poll(void *, unsigned, int);
int fork(void), waitpid(int, int *, int), getpid(void), usleep(unsigned);
unsigned getuid(void), alarm(unsigned);
int execv(const char *, char *const *);
long lseek(int, long, int);
int sigaction(int, const void *, void *);
int pthread_create(void **, const void *, void *(*)(void *), void *), pthread_join(void *, void **);
int fstat(int, void *);

int socket(int, int, int), socketpair(int, int, int, int *), bind(int, const void *, unsigned);
int connect(int, const void *, unsigned), listen(int, int), accept(int, void *, unsigned *);
int shutdown(int, int), getsockname(int, void *, unsigned *), getpeername(int, void *, unsigned *);
int setsockopt(int, int, int, const void *, unsigned), getsockopt(int, int, int, void *, unsigned *);
long send(int, const void *, size_t, int), recv(int, void *, size_t, int);
long sendto(int, const void *, size_t, int, const void *, unsigned);
long recvfrom(int, void *, size_t, int, void *, unsigned *);
long sendmsg(int, const void *, int), recvmsg(int, void *, int);
long readv(int, const void *, int), writev(int, const void *, int);
int getpeereid(int, unsigned *, unsigned *);

enum { AF_UNSPEC, AF_UNIX, AF_INET, AF_ROUTE = 17, AF_LINK, AF_INET6 = 30 };
enum { SOCK_STREAM = 1, SOCK_DGRAM, SOCK_SEQPACKET = 5 };
enum { EINTR = 4, EBADF = 9, EFAULT = 14, EINVAL = 22, ESPIPE = 29, EPIPE = 32, EDOM, EAGAIN = 35 };
enum { EINPROGRESS = 36, ENOTSOCK = 38, EMSGSIZE = 40, EPROTOTYPE, ENOPROTOOPT, EPROTONOSUPPORT };
enum { EAFNOSUPPORT = 47, EADDRINUSE, ECONNRESET = 54, EISCONN = 56, ENOTCONN, ECONNREFUSED = 61 };
enum { EOPNOTSUPP = 102 };
enum { SOL_SOCKET = 0xffff, SO_REUSEADDR = 4, SO_KEEPALIVE = 8, SO_LINGER = 0x80 };
enum { SO_TIMESTAMP = 0x400, SO_LINGER_SEC = 0x1080 };
enum { SO_SNDBUF = 0x1001, SO_RCVTIMEO = 0x1006, SO_ERROR, SO_TYPE, SO_NOSIGPIPE = 0x1022 };
enum { MSG_PEEK = 2, MSG_TRUNC = 0x10, MSG_CTRUNC = 0x20, MSG_WAITALL = 0x40 };
enum { MSG_DONTWAIT = 0x80, MSG_NOSIGNAL = 0x80000 };
enum { F_GETFL = 3, F_SETFL, O_RDWR = 2, O_NONBLOCK = 4, SIGPIPE = 13, SIGALRM, SA_RESTART = 2 };
enum { POLLIN = 1, POLLOUT = 4 };

struct sockaddr_in {
    uint8_t length, family;
    uint16_t port;
    uint32_t address;
    char zeros[8];
};
struct sockaddr_un {
    uint8_t length, family;
    char path[104];
};
struct iovec {
    void *base;
    size_t size;
};
struct msghdr {
    void *name;
    unsigned name_size;
    struct iovec *parts;
    int count;
    void *control;
    unsigned control_size;
    int flags;
};
struct timeval {
    long seconds;
    int micros;
};
struct sigaction {
    void (*handler)(int);
    uint32_t mask;
    int flags;
};

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s (errno %d)\n", __LINE__, #__VA_ARGS__, errno);                     \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
#define FAILS(error, ...) CHECK((errno = 0, (__VA_ARGS__) == -1) && errno == (error))

static int signals;
static void count_signal(int signal) {
    (void)signal;
    signals++;
}
static void handle(int signal, int flags) {
    struct sigaction action = {count_signal, 0, flags};
    CHECK(sigaction(signal, &action, NULL) == 0);
}
static struct sockaddr_in local(uint16_t port) {
    return (struct sockaddr_in){sizeof(struct sockaddr_in), AF_INET, port, 0x0100007f, {0}};
}
static int option(int fd, int level, int name) {
    int value = -1;
    unsigned size = sizeof value;
    CHECK(getsockopt(fd, level, name, &value, &size) == 0 && size == sizeof value);
    return value;
}
// A listening socket on a free port.
static int serve(struct sockaddr_in *address) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    unsigned size = sizeof *address;
    *address = local(0);
    CHECK(fd >= 0 && bind(fd, address, sizeof *address) == 0 && listen(fd, 5) == 0);
    CHECK(getsockname(fd, address, &size) == 0 && size == 16);
    CHECK(address->length == 16 && address->family == AF_INET && address->port);
    CHECK(address->address == 0x0100007f);
    return fd;
}

static void makes_sockets(void) {
    FAILS(EAFNOSUPPORT, socket(99, SOCK_STREAM, 0));
    FAILS(EAFNOSUPPORT, socket(10, SOCK_STREAM, 0)); // AF_INET6 of Linux
    FAILS(EPROTONOSUPPORT, socket(AF_INET, 77, 0));
    FAILS(EPROTONOSUPPORT, socket(AF_UNIX, SOCK_SEQPACKET, 0));
    FAILS(EPROTOTYPE, socket(AF_INET, SOCK_DGRAM, 6));
    int fds[2], fd = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(fd > 2 && fcntl(fd, F_GETFL) == O_RDWR);
    FAILS(ESPIPE, lseek(fd, 0, 0));
    char byte;
    FAILS(ENOTCONN, recv(fd, &byte, 1, 0));
    struct sockaddr_in address;
    unsigned size = sizeof address;
    FAILS(ENOTCONN, getpeername(fd, &address, &size));
    FAILS(EINVAL, accept(fd, NULL, NULL));
    FAILS(EFAULT, bind(fd, (void *)8, sizeof address));
    address = local(0);
    FAILS(EINVAL, bind(fd, &address, 15));
    address.family = AF_INET6;
    FAILS(EAFNOSUPPORT, bind(fd, &address, sizeof address));
    uint16_t stat[72] = {0};
    CHECK(fstat(fd, stat) == 0 && (stat[2] & 0170000) == 0140000);
    CHECK(close(fd) == 0);
    FAILS(EBADF, listen(fd, 1));
    CHECK(pipe(fds) == 0);
    FAILS(ENOTSOCK, listen(fds[0], 1));
    FAILS(ENOTSOCK, send(fds[1], "x", 1, 0));
    FAILS(EOPNOTSUPP, socketpair(AF_INET, SOCK_STREAM, 0, fds + 0));
    close(fds[0]);
    close(fds[1]);
}

static void has_options(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0), on = 7;
    CHECK(option(fd, SOL_SOCKET, SO_TYPE) == SOCK_STREAM && option(fd, SOL_SOCKET, SO_ERROR) == 0);
    int flags[] = {SO_REUSEADDR, SO_KEEPALIVE};
    for (int i = 0; i < 2; i++) {
        CHECK(option(fd, SOL_SOCKET, flags[i]) == 0);
        CHECK(setsockopt(fd, SOL_SOCKET, flags[i], &on, sizeof on) == 0);
        // The option's own number.
        CHECK(option(fd, SOL_SOCKET, flags[i]) == flags[i]);
    }
    int size = 20000;
    CHECK(setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof size) == 0);
    CHECK(option(fd, SOL_SOCKET, SO_SNDBUF) == size);
    size = 0;
    FAILS(EINVAL, setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof size));
    FAILS(EINVAL, setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &size, 2));
    FAILS(EFAULT, setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, NULL, 4));
    FAILS(ENOPROTOOPT, setsockopt(fd, SOL_SOCKET, 0x7777, &on, sizeof on));
    int linger[2] = {1, 3}, got[2];
    unsigned length = sizeof got;
    CHECK(setsockopt(fd, SOL_SOCKET, SO_LINGER_SEC, linger, sizeof linger) == 0);
    CHECK(getsockopt(fd, SOL_SOCKET, SO_LINGER_SEC, got, &length) == 0 && length == 8);
    CHECK(got[0] == 1 && got[1] == 3);
    CHECK(getsockopt(fd, SOL_SOCKET, SO_LINGER, got, &length) == 0 && got[1] == 300);
    struct timeval time = {2, 500000}, result = {0, 0};
    CHECK(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, sizeof time) == 0);
    length = sizeof result;
    CHECK(getsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &result, &length) == 0 && length == 16);
    CHECK(result.seconds == 2 && result.micros == 500000);
    time.micros = 1000000;
    FAILS(EDOM, setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, sizeof time));
    // TCP_NODELAY, TCP_KEEPALIVE, TCP_KEEPINTVL and IP_TTL
    int numbers[][3] = {{6, 1, 1}, {6, 0x10, 77}, {6, 0x101, 11}, {0, 4, 33}};
    for (int i = 0; i < 4; i++) {
        int *number = numbers[i];
        CHECK(setsockopt(fd, number[0], number[1], number + 2, sizeof *number) == 0);
        CHECK(option(fd, number[0], number[1]) == number[2]);
    }
    // Only as much as there is room for.
    uint8_t half[4] = {9, 9, 9, 9};
    length = 2;
    CHECK(getsockopt(fd, SOL_SOCKET, SO_TYPE, half, &length) == 0 && length == 2);
    CHECK(half[0] == 1 && half[1] == 0 && half[2] == 9);
    close(fd);
}

static void *connect_later(void *argument) {
    usleep(50000);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(connect(fd, argument, sizeof(struct sockaddr_in)) == 0);
    CHECK(write(fd, "one", 3) == 3);
    usleep(50000);
    CHECK(write(fd, "two", 3) == 3);
    return (void *)(long)fd;
}
static void connects(void) {
    struct sockaddr_in address, peer, name;
    unsigned size = sizeof peer;
    int server = serve(&address), on = 1;
    CHECK(setsockopt(server, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) == 0);
    void *thread, *result;
    CHECK(pthread_create(&thread, NULL, connect_later, &address) == 0);
    int fd = accept(server, &peer, &size);
    CHECK(fd >= 0 && size == 16 && peer.family == AF_INET && peer.address == address.address);
    CHECK(fcntl(fd, F_GETFL) == O_RDWR && option(fd, SOL_SOCKET, SO_NOSIGPIPE) == 1);
    char bytes[16] = {0};
    CHECK(recv(fd, bytes, 1, MSG_PEEK) == 1 && bytes[0] == 'o');
    CHECK(recv(fd, bytes, 6, MSG_WAITALL) == 6 && !memcmp(bytes, "onetwo", 6));
    CHECK(pthread_join(thread, &result) == 0);
    int client = (int)(long)result;
    size = sizeof name;
    CHECK(getpeername(client, &name, &size) == 0 && name.port == address.port);
    CHECK(getsockname(client, &name, &size) == 0 && name.port == peer.port);
    FAILS(EISCONN, connect(client, &address, sizeof address));

    // Nothing is there, with a flag, with O_NONBLOCK, and until a time is over.
    FAILS(EAGAIN, recv(fd, bytes, 1, MSG_DONTWAIT));
    struct timeval time = {0, 50000};
    CHECK(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, sizeof time) == 0);
    FAILS(EAGAIN, recv(fd, bytes, 1, 0));
    CHECK(fcntl(fd, F_SETFL, O_NONBLOCK) == 0 && fcntl(fd, F_GETFL) == (O_RDWR | O_NONBLOCK));
    FAILS(EAGAIN, read(fd, bytes, 1));
    // More than fits.
    static char many[1 << 23];
    long sent = write(fd, many, sizeof many);
    CHECK(sent > 0 && sent < (long)sizeof many);
    FAILS(EAGAIN, write(fd, many, sizeof many));
    long total = 0;
    while (total < sent) {
        long count = read(client, many, sizeof many);
        CHECK(count > 0);
        total += count;
    }
    CHECK(total == sent);

    struct iovec parts[] = {{"abc", 3}, {"", 0}, {"defg", 4}}, into[] = {{bytes, 2}, {bytes + 8, 9}};
    CHECK(writev(client, parts, 3) == 7 && readv(fd, into, 2) == 7);
    CHECK(!memcmp(bytes, "ab", 2) && !memcmp(bytes + 8, "cdefg", 5));
    int waiting = 0;
    CHECK(write(client, "12345", 5) == 5 && ioctl(fd, 0x4004667f, &waiting) == 0 && waiting == 5);

    // The end, and writing after it.
    CHECK(shutdown(client, 1) == 0 && read(fd, bytes, 16) == 5 && read(fd, bytes, 16) == 0);
    handle(SIGPIPE, 0);
    signals = 0;
    FAILS(EPIPE, send(client, "x", 1, MSG_NOSIGNAL));
    CHECK(signals == 0);
    FAILS(EPIPE, send(client, "x", 1, 0));
    CHECK(signals == 1);
    FAILS(EPIPE, write(client, "x", 1));
    CHECK(signals == 2);
    CHECK(setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) == 0);
    FAILS(EPIPE, write(client, "x", 1));
    CHECK(signals == 2);
    close(client);
    close(fd);

    // A new socket is like the listening one.
    CHECK(fcntl(server, F_SETFL, O_NONBLOCK) == 0);
    FAILS(EAGAIN, accept(server, NULL, NULL));
    client = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(connect(client, &address, sizeof address) == 0);
    fd = accept(server, NULL, NULL);
    CHECK(fd >= 0 && fcntl(fd, F_GETFL) == (O_RDWR | O_NONBLOCK));
    close(fd);
    close(client);
    close(server);

    // Nobody listens any more.
    client = socket(AF_INET, SOCK_STREAM, 0);
    FAILS(ECONNREFUSED, connect(client, &address, sizeof address));
    close(client);
    client = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(fcntl(client, F_SETFL, O_NONBLOCK) == 0);
    FAILS(EINPROGRESS, connect(client, &address, sizeof address));
    struct {
        int fd;
        short events, results;
    } wait = {client, POLLOUT, 0};
    CHECK(poll(&wait, 1, 5000) == 1 && option(client, SOL_SOCKET, SO_ERROR) == ECONNREFUSED);
    CHECK(option(client, SOL_SOCKET, SO_ERROR) == 0);
    close(client);
}

static void *interrupt_accept(void *argument) {
    long result = accept(*(int *)argument, NULL, NULL);
    return (void *)(result < 0 ? (long)errno : 0);
}
static void stops_for_signals(void) {
    struct sockaddr_in address;
    int server = serve(&address);
    char byte;
    handle(SIGALRM, 0);
    signals = 0;
    alarm(1);
    FAILS(EINTR, accept(server, NULL, NULL));
    CHECK(signals == 1);
    // With SA_RESTART the call goes on, and gets what comes after the signal.
    int pair[2];
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    handle(SIGALRM, SA_RESTART);
    int child = fork();
    if (!child) {
        usleep(1300000);
        write(pair[1], "z", 1);
        exit(0);
    }
    alarm(1);
    CHECK(read(pair[0], &byte, 1) == 1 && byte == 'z' && signals == 2);
    int status;
    CHECK(waitpid(child, &status, 0) == child && status == 0);
    // The end of the process does not wait for this one.
    static int listening;
    listening = server;
    void *thread;
    CHECK(pthread_create(&thread, NULL, interrupt_accept, &listening) == 0);
    close(pair[0]);
    close(pair[1]);
}

static void sends_datagrams(void) {
    int one = socket(AF_INET, SOCK_DGRAM, 0), two = socket(AF_INET, SOCK_DGRAM, 17), on = 1;
    struct sockaddr_in from = local(0), to = local(0), peer;
    unsigned size = sizeof from;
    CHECK(bind(one, &from, sizeof from) == 0 && getsockname(one, &from, &size) == 0);
    CHECK(bind(two, &to, sizeof to) == 0 && getsockname(two, &to, &size) == 0);
    FAILS(EOPNOTSUPP, accept(one, NULL, NULL));
    CHECK(sendto(one, "hello", 5, 0, &to, sizeof to) == 5 && sendto(one, "", 0, 0, &to, 16) == 0);
    char bytes[128];
    CHECK(recvfrom(two, bytes, sizeof bytes, 0, &peer, &size) == 5 && size == 16);
    CHECK(peer.family == AF_INET && peer.port == from.port && !memcmp(bytes, "hello", 5));
    CHECK(recv(two, bytes, sizeof bytes, 0) == 0);
    static char large[70000];
    FAILS(EMSGSIZE, sendto(one, large, sizeof large, 0, &to, sizeof to));

    // One datagram from several parts, into too little room, with its time.
    CHECK(setsockopt(two, SOL_SOCKET, SO_TIMESTAMP, &on, sizeof on) == 0);
    struct iovec parts[] = {{"abc", 3}, {"def", 3}}, into[] = {{bytes, 1}, {bytes + 8, 3}};
    struct msghdr message = {&to, sizeof to, parts, 2, NULL, 0, 0};
    CHECK(sendmsg(one, &message, 0) == 6);
    uint32_t control[16] = {0};
    message = (struct msghdr){&peer, sizeof peer, into, 2, control, sizeof control, 0};
    CHECK(recvmsg(two, &message, 0) == 4 && bytes[0] == 'a' && !memcmp(bytes + 8, "bcd", 3));
    CHECK(message.flags == MSG_TRUNC && message.name_size == 16 && peer.port == from.port);
    // The header has 12 bytes, SCM_TIMESTAMP is 2, and the time has 16 bytes.
    CHECK(message.control_size == 28 && control[0] == 28 && control[1] == SOL_SOCKET);
    CHECK(control[2] == 2 && control[3] > 1700000000 && control[5] < 1000000);
    message.count = 0;
    FAILS(EMSGSIZE, recvmsg(two, &message, 0));

    CHECK(connect(one, &to, sizeof to) == 0 && send(one, "x", 1, 0) == 1);
    FAILS(EISCONN, sendto(one, "x", 1, 0, &to, sizeof to));
    struct sockaddr_in none = {16, AF_UNSPEC, 0, 0, {0}};
    CHECK(connect(one, &none, sizeof none) == 0);
    FAILS(ENOTCONN, getpeername(one, &peer, &size));
    close(one);
    close(two);
}

static void has_unix_sockets(const char *folder) {
    struct sockaddr_un address = {0, AF_UNIX, ""}, name;
    snprintf(address.path, sizeof address.path, "%s/socket", folder);
    unsigned length = (unsigned)(2 + strlen(address.path)), size = sizeof name;
    int server = socket(AF_UNIX, SOCK_STREAM, 0), client = socket(AF_UNIX, SOCK_STREAM, 0);
    CHECK(getsockname(server, &name, &size) == 0 && size == 16);
    CHECK(name.length == 16 && name.family == AF_UNIX && !name.path[0]);
    struct sockaddr_un empty = {0, AF_UNIX, ""};
    FAILS(2, bind(server, &empty, sizeof empty)); // ENOENT
    CHECK(bind(server, &address, length) == 0 && listen(server, 1) == 0);
    FAILS(EADDRINUSE, bind(client, &address, length));
    CHECK(connect(client, &address, sizeof address) == 0);
    int fd = accept(server, NULL, NULL);
    size = sizeof name;
    CHECK(getpeername(client, &name, &size) == 0 && !strcmp(name.path, address.path));
    CHECK(name.family == AF_UNIX && name.length == size);
    unsigned user = 0, group;
    CHECK(getpeereid(fd, &user, &group) == 0 && user == getuid());
    int process = 0;
    size = sizeof process;
    CHECK(getsockopt(fd, 0, 2, &process, &size) == 0 && process == getpid()); // LOCAL_PEERPID

    // The read end of a pipe goes through the socket.
    int pipes[2];
    CHECK(pipe(pipes) == 0 && write(pipes[1], "through", 7) == 7);
    struct {
        uint32_t size;
        int level, type, fds[2];
    } control = {16, SOL_SOCKET, 1, {pipes[0], 0}};
    struct iovec part = {"!", 1};
    struct msghdr message = {NULL, 0, &part, 1, &control, 16, 0};
    CHECK(sendmsg(client, &message, 0) == 1);
    close(pipes[0]);
    char bytes[16] = {0};
    part = (struct iovec){bytes, sizeof bytes};
    control.fds[0] = -1;
    message.control_size = sizeof control;
    CHECK(recvmsg(fd, &message, 0) == 1 && message.control_size == 16 && message.flags == 0);
    CHECK(control.size == 16 && control.level == SOL_SOCKET && control.type == 1);
    CHECK(read(control.fds[0], bytes, 16) == 7 && !strcmp(bytes, "through"));
    close(control.fds[0]);
    // Without room for it.
    control.fds[0] = pipes[1];
    control.size = 16;
    message.control_size = 16;
    part = (struct iovec){"?", 1};
    CHECK(sendmsg(client, &message, 0) == 1);
    part = (struct iovec){bytes, sizeof bytes};
    message.control_size = 12;
    CHECK(recvmsg(fd, &message, 0) == 1 && message.control_size == 0);
    CHECK(message.flags == MSG_CTRUNC);
    control.fds[0] = 999;
    control.size = message.control_size = 16;
    FAILS(EBADF, sendmsg(client, &message, 0));
    close(pipes[1]);
    close(client);
    CHECK(read(fd, bytes, 1) == 0);
    close(fd);
    close(server);
    CHECK(unlink(address.path) == 0);
}

// A child gets a connection as its standard streams, like a server's program.
static void passes_to_programs(char *program) {
    int pair[2], status;
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    int child = fork();
    if (!child) {
        dup2(pair[1], 0);
        dup2(pair[1], 1);
        close(pair[0]);
        char *arguments[] = {program, "child", NULL};
        execv(program, arguments);
        exit(9);
    }
    close(pair[1]);
    char bytes[16] = {0};
    CHECK(write(pair[0], "ping", 4) == 4 && recv(pair[0], bytes, 4, MSG_WAITALL) == 4);
    CHECK(!strcmp(bytes, "PING") && waitpid(child, &status, 0) == child && status == 0);
    close(pair[0]);
}
static int be_child(void) {
    char bytes[4];
    // Both directions work on each of them.
    if (recv(0, bytes, 4, MSG_WAITALL) != 4) return 1;
    for (int i = 0; i < 4; i++) bytes[i] -= 32;
    return write(0, bytes, 2) == 2 && send(1, bytes + 2, 2, 0) == 2 ? 0 : 2;
}

// ---- Names ----

const char *inet_ntop(int, const void *, char *, unsigned);
int inet_pton(int, const char *, void *), inet_aton(const char *, uint32_t *);
char *inet_ntoa(uint32_t);
uint32_t inet_addr(const char *);
struct addrinfo {
    int flags, family, type, protocol;
    unsigned size;
    char *name;
    struct sockaddr_in *address;
    struct addrinfo *next;
};
int getaddrinfo(const char *, const char *, const struct addrinfo *, struct addrinfo **);
void freeaddrinfo(struct addrinfo *);
const char *gai_strerror(int);
int getnameinfo(const void *, unsigned, char *, unsigned, char *, unsigned, int);
struct hostent {
    char *name, **aliases;
    int family, size;
    char **addresses;
};
struct hostent *gethostbyname(const char *);
extern int h_errno;
struct ifaddrs {
    struct ifaddrs *next;
    char *name;
    unsigned flags;
    struct sockaddr_in *address, *netmask, *destination;
    void *data;
};
int getifaddrs(struct ifaddrs **);
void freeifaddrs(struct ifaddrs *);
unsigned if_nametoindex(const char *);
char *if_indextoname(unsigned, char *);

static void reads_addresses(void) {
    // What a text means, and how it is written again.
    static const char *const SAME[][2] = {
        {"::", "::"},
        {"::1", "::1"},
        {"1::", "1::"},
        {"2001:DB8:0:0:1:0:0:1", "2001:db8::1:0:0:1"},
        {"1:0:2:3:4:5:6:7", "1:0:2:3:4:5:6:7"},
        {"0:0:0:0:0:ffff:1.2.3.4", "::ffff:1.2.3.4"},
        {"::1.2.3.4", "::1.2.3.4"},
        {"::2", "::2"},
        {"fe80::1:2%none", "fe80::1:2"},
        {"fec0::1%lo", "fec0::1"},
        {"00001::", "1::"},
        {"1:2:3:4:5:6:7::", "1:2:3:4:5:6:7:0"},
    };
    uint8_t bytes[16];
    char text[64];
    for (size_t i = 0; i < sizeof SAME / sizeof *SAME; i++) {
        CHECK(inet_pton(AF_INET6, SAME[i][0], bytes) == 1);
        CHECK(inet_ntop(AF_INET6, bytes, text, sizeof text) == text);
        if (strcmp(text, SAME[i][1])) printf("%s is %s\n", SAME[i][0], text);
        CHECK(!strcmp(text, SAME[i][1]));
    }
    static const char *const BAD[] = {"", ":", ":::", "1", "1::2::3", "12345::", "1:2:3:4:5:6:7:8:9",
                                      "1:2:3:4:5:6:7:", "::1.2.3", "1:2:3:4:5:6:7:1.2.3.4", "g::", "1%2%lo"};
    for (size_t i = 0; i < sizeof BAD / sizeof *BAD; i++) {
        if (inet_pton(AF_INET6, BAD[i], bytes)) printf("%s is no address\n", BAD[i]);
        CHECK(inet_pton(AF_INET6, BAD[i], bytes) == 0);
    }
    CHECK(inet_pton(AF_INET, "127.0.0.1", bytes) == 1 && bytes[0] == 127 && bytes[3] == 1);
    CHECK(!inet_pton(AF_INET, "127.1", bytes) && !inet_pton(AF_INET, "1.2.3.256", bytes));
    CHECK(!inet_pton(AF_INET, "1.2.3.4 ", bytes) && !inet_pton(AF_INET, "1.2.3", bytes));
    // Decimal, as in Libc's tests/inet_pton.c.
    CHECK(inet_pton(AF_INET, "010.020.030.040", bytes) == 1 && !memcmp(bytes, "\12\24\36\50", 4));
    CHECK(inet_pton(AF_INET6, "fe80::1%lo", bytes) == 1);
    CHECK((bytes[2] << 8 | bytes[3]) == (int)if_nametoindex("lo") && bytes[15] == 1);
    CHECK(inet_pton(AF_INET, "127.0.0.1", bytes) == 1);
    FAILS(EAFNOSUPPORT, inet_pton(99, "1.2.3.4", bytes));
    CHECK(!inet_ntop(AF_INET, bytes, text, 9) && errno == 28); // ENOSPC
    CHECK(inet_ntop(AF_INET, bytes, text, 10) == text);
    CHECK(inet_addr("127.1") == 0x0100007f && inet_addr("0x7f.0.0.010") == 0x0800007f);
    CHECK(inet_addr("1.2.3.4 rest") == 0x04030201 && inet_addr("1.2.3.4.5") == UINT32_MAX);
    CHECK(inet_addr("300.1") == UINT32_MAX && !inet_aton("x", NULL) && inet_aton("1", NULL));
    CHECK(!strcmp(inet_ntoa(0x04030201), "1.2.3.4"));
}

static void finds_names(void) {
    struct addrinfo hints = {4 | 0x1000, 0, 0, 0, 0, NULL, NULL, NULL}, *list; // only numbers
    CHECK(getaddrinfo("127.0.0.1", "80", &hints, &list) == 0);
    // UDP, and then TCP.
    CHECK(list->type == SOCK_DGRAM && list->protocol == 17 && list->next->type == SOCK_STREAM);
    CHECK(list->next->protocol == 6 && !list->next->next && !list->name);
    CHECK(list->size == 16 && list->family == AF_INET && list->address->length == 16);
    CHECK(list->address->family == AF_INET && list->address->port == 80 << 8);
    CHECK(list->address->address == 0x0100007f);
    freeaddrinfo(list);
    CHECK(getaddrinfo("name.invalid", "80", &hints, &list) == 8 && !list); // EAI_NONAME
    CHECK(getaddrinfo("127.0.0.1", "http", &hints, &list) == 8);
    // Only UDP and TCP, if this computer knows the service.
    if (getaddrinfo("127.0.0.1", "http", NULL, &list) == 0) {
        CHECK(list->next->type == SOCK_STREAM && !list->next->next);
        CHECK(list->next->address->port == 80 << 8);
        freeaddrinfo(list);
    }
    CHECK(getaddrinfo(NULL, NULL, &hints, &list) == 8 && getaddrinfo("", "", NULL, &list) == 8);
    hints.family = 99;
    CHECK(getaddrinfo("127.0.0.1", "80", &hints, &list) == 5); // EAI_FAMILY
    hints.family = AF_INET;
    hints.type = SOCK_STREAM;
    hints.protocol = 17;
    CHECK(getaddrinfo("127.0.0.1", "80", &hints, &list) == 12); // EAI_BADHINTS
    hints = (struct addrinfo){1, AF_INET6, SOCK_STREAM, 0, 0, NULL, NULL, NULL}; // AI_PASSIVE
    CHECK(getaddrinfo(NULL, "443", &hints, &list) == 0);
    CHECK(list->size == 28 && list->address->length == 28 && list->address->family == AF_INET6);
    freeaddrinfo(list);
    CHECK(!strcmp(gai_strerror(8), "nodename nor servname provided, or not known"));
    CHECK(!strcmp(gai_strerror(99), "Unknown error"));

    struct sockaddr_in address = local(80 << 8);
    char name[32], service[8];
    CHECK(getnameinfo(&address, 16, name, sizeof name, service, sizeof service, 2 | 8) == 0);
    CHECK(!strcmp(name, "127.0.0.1") && !strcmp(service, "80"));
    CHECK(getnameinfo(&address, 16, name, 5, NULL, 0, 2) == 14); // EAI_OVERFLOW
    address.family = 99;
    CHECK(getnameinfo(&address, 16, name, sizeof name, NULL, 0, 2) == 5);
    // The zone can be inside of the address, as inet_pton leaves it, or next to it.
    struct {
        uint8_t length, family, port[2], flow[4], address[16];
        uint32_t scope;
    } zone = {28, AF_INET6, {0}, {0}, {0}, 0};
    CHECK(inet_pton(AF_INET6, "fe80::1%lo", zone.address) == 1);
    CHECK(getnameinfo(&zone, 28, name, sizeof name, NULL, 0, 2) == 0 && !strcmp(name, "fe80::1%lo"));
    struct hostent *host = gethostbyname("10.1.2.3");
    CHECK(host && host->family == AF_INET && host->size == 4 && !host->aliases[0]);
    CHECK(!memcmp(host->addresses[0], "\n\1\2\3", 4) && !host->addresses[1]);
}

struct servent {
    char *name, **aliases;
    int port;
    char *protocol;
};
struct servent *getservbyname(const char *, const char *), *getservbyport(int, const char *);
static void finds_services(void) {
    CHECK(!getservbyname("no such service", NULL) && !getservbyname(NULL, "tcp"));
    CHECK(!getservbyport(0, NULL));
    struct servent *service = getservbyname("https", "tcp");
    if (!service) return; // Some computers have no list.
    CHECK(service->port == ((443 & 255) << 8 | 1) && !strcmp(service->protocol, "tcp"));
    CHECK(!getservbyname("https", "none"));
    service = getservbyport((443 & 255) << 8 | 1, "tcp");
    CHECK(service && !strcmp(service->name, "https"));
}

static void finds_interfaces(void) {
    struct ifaddrs *list;
    CHECK(getifaddrs(&list) == 0 && list);
    unsigned index = if_nametoindex("lo");
    char name[16];
    CHECK(index && if_indextoname(index, name) == name && !strcmp(name, "lo"));
    _Bool has_link = 0;
    for (struct ifaddrs *entry = list; entry; entry = entry->next) {
        CHECK(entry->address);
        if (strcmp(entry->name, "lo")) continue;
        const uint8_t *link = (const uint8_t *)entry->address;
        if (entry->address->family == AF_LINK) {
            // sockaddr_dl: the index, IFT_LOOP, and the length of the name
            CHECK(link[2] == (index & 255) && link[4] == 0x18 && link[5] == 2 && link[6] == 0);
            CHECK(!memcmp(link + 8, "lo", 2) && entry->data && entry->flags & 8);
            has_link = 1;
        } else if (entry->address->family == AF_INET && entry->address->address == 0x0100007f) {
            CHECK(entry->address->length == 16 && entry->netmask->address == 0x000000ff);
        }
    }
    CHECK(has_link);
    freeifaddrs(list);
    CHECK(!if_nametoindex("none") && errno == 6); // ENXIO
    errno = 0;
    CHECK(!if_indextoname(999999, name) && errno == 6);
}

int main(int count, char **arguments) {
    CHECK(count == 2);
    if (!strcmp(arguments[1], "child")) return be_child();
    makes_sockets();
    has_options();
    connects();
    sends_datagrams();
    has_unix_sockets(arguments[1]);
    passes_to_programs(arguments[0]);
    reads_addresses();
    finds_names();
    finds_services();
    finds_interfaces();
    stops_for_signals();
    return 42;
}
