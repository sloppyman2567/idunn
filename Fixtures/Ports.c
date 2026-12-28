// Mach messages: inside one program, and between two that find each other by a name.
// Numbers are from Apple's mach/message.h, mach/notify.h and mach/kern_return.h.
typedef __SIZE_TYPE__ size_t;
typedef __UINTPTR_TYPE__ uintptr_t;
int printf(const char *format, ...);
int snprintf(char *text, size_t size, const char *format, ...);
void *memset(void *to, int byte, size_t size);
int memcmp(const void *left, const void *right, size_t size);
int strcmp(const char *left, const char *right);
int fork(void);
int execv(const char *path, char *const arguments[]);
int waitpid(int process, int *status, int options);
int getpid(void);
int usleep(unsigned time);
void _exit(int status);
typedef struct thread *pthread_t;
int pthread_create(pthread_t *thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(pthread_t thread, void **result);

typedef struct {
    unsigned bits, size, remote, local, voucher;
    int id;
} header;
typedef struct {
    unsigned name, unused, kind; // the disposition in bits 16 to 23
} port_descriptor;
typedef struct {
    void *address;
    unsigned kind, size; // deallocate, copy, disposition and type in a byte each
} __attribute__((packed)) memory_descriptor;
extern unsigned mach_task_self_, bootstrap_port;
int mach_msg(header *message, int option, unsigned size, unsigned room, unsigned from, unsigned timeout, unsigned notify);
void mach_msg_destroy(header *message);
int mach_port_allocate(unsigned task, unsigned right, unsigned *name);
int mach_port_deallocate(unsigned task, unsigned name);
int mach_port_mod_refs(unsigned task, unsigned name, unsigned right, int delta);
int mach_port_get_refs(unsigned task, unsigned name, unsigned right, unsigned *count);
int mach_port_type(unsigned task, unsigned name, unsigned *type);
int mach_port_insert_right(unsigned task, unsigned name, unsigned source, unsigned kind);
int mach_port_insert_member(unsigned task, unsigned name, unsigned set);
int mach_port_request_notification(unsigned task, unsigned name, int kind, unsigned count, unsigned notify,
                                   unsigned notify_kind, unsigned *previous);
int task_set_exception_ports(unsigned task, unsigned mask, unsigned port, int behavior, int flavor);
int task_get_exception_ports(unsigned task, unsigned mask, unsigned *masks, unsigned *count, unsigned *ports,
                             int *behaviors, int *flavors);
int bootstrap_check_in(unsigned server, const char *name, unsigned *port);
int bootstrap_look_up(unsigned server, const char *name, unsigned *port);
unsigned mig_get_reply_port(void);

enum { SEND = 1, RECEIVE = 2, LARGE = 4, SEND_TIMEOUT = 0x10, RECEIVE_TIMEOUT = 0x100, AUDIT = 3 << 24 };
enum { SEND_RIGHT, RECEIVE_RIGHT, SEND_ONCE, PORT_SET, DEAD_NAME };
enum { MOVE_RECEIVE = 16, MOVE_SEND, MOVE_SEND_ONCE, COPY_SEND, MAKE_SEND, MAKE_SEND_ONCE };
enum { PORT_DESTROYED = 69, NO_SENDERS = 70, ONCE_UNUSED = 71, NAME_DIED = 72 };
#define COMPLEX (1u << 31)
#define SELF mach_task_self_
#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s\n", __LINE__, #condition);                                         \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)

typedef struct {
    header head;
    unsigned body[64];
} buffer;

static int send(unsigned port, unsigned kind, int id, unsigned value) {
    buffer message = {.head = {kind, sizeof(header) + 4, port, 0, 0, id}, .body = {value}};
    return mach_msg(&message.head, SEND, message.head.size, 0, 0, 0, 0);
}
static int receive(unsigned port, buffer *message, int milliseconds) {
    memset(message, 0xaa, sizeof *message);
    return mach_msg(&message->head, RECEIVE | RECEIVE_TIMEOUT, 0, sizeof *message, port, (unsigned)milliseconds, 0);
}
static unsigned type_of(unsigned name) {
    unsigned type = 0;
    return mach_port_type(SELF, name, &type) ? 0 : type >> 16;
}
static unsigned new_port(void) {
    unsigned port = 0;
    return mach_port_allocate(SELF, RECEIVE_RIGHT, &port) || mach_port_insert_right(SELF, port, port, MAKE_SEND) ? 0 : port;
}

static int check_simple(void) {
    buffer message;
    unsigned port = new_port(), other = new_port(), count;
    CHECK(port && receive(port, &message, 0) == 0x10004003 && receive(port, &message, 20) == 0x10004003);
    CHECK(!send(port, COPY_SEND, 1, 11) && !send(port, COPY_SEND, 2, 22));
    CHECK(!receive(port, &message, 0) && message.head.id == 1 && message.body[0] == 11);
    CHECK(message.head.size == 28 && message.head.local == port && !message.head.remote && message.head.bits == MOVE_SEND << 8);
    CHECK(message.body[1] == 0 && message.body[2] == 8 && message.body[3] == 0xaaaaaaaa); // the trailer
    // The queue numbers messages, and tells who sent them.
    CHECK(!mach_msg(&message.head, RECEIVE | AUDIT, 0, sizeof message, port, 0, 0) && message.body[0] == 22);
    CHECK(message.body[2] == 52 && message.body[3] == 1 && message.body[6 + 5] == (unsigned)getpid());
    // A reply to a right for one message.
    message.head = (header){COPY_SEND | MAKE_SEND_ONCE << 8, 24, port, other, 0, 3};
    CHECK(!mach_msg(&message.head, SEND, 24, 0, 0, 0, 0) && !receive(port, &message, 0));
    unsigned once = message.head.remote;
    CHECK(message.head.bits == (MOVE_SEND_ONCE | MOVE_SEND << 8) && type_of(once) == 1 << SEND_ONCE);
    CHECK(!send(once, MOVE_SEND_ONCE, 4, 44) && !type_of(once) && !receive(other, &message, 0) && message.body[0] == 44);
    CHECK(message.head.bits == MOVE_SEND_ONCE << 8);
    // Rights that move are gone, and come back under the same name.
    message.head = (header){COPY_SEND | MOVE_SEND << 8, 24, port, other, 0, 5};
    CHECK(!mach_msg(&message.head, SEND, 24, 0, 0, 0, 0) && type_of(other) == 1 << RECEIVE_RIGHT);
    CHECK(!receive(port, &message, 0) && message.head.remote == other && !mach_port_get_refs(SELF, other, SEND_RIGHT, &count) && count == 1);
    // Send and receive at once, on the port for answers that MIG's code uses.
    unsigned reply = mig_get_reply_port();
    CHECK(reply && reply == mig_get_reply_port());
    message.head = (header){MAKE_SEND_ONCE, 24, reply, 0, 0, 6};
    CHECK(!mach_msg(&message.head, SEND | RECEIVE, 24, sizeof message, reply, 0, 0) && message.head.id == 6);
    return 1;
}

static int check_errors(void) {
    buffer message;
    unsigned port = new_port(), dead = new_port();
    CHECK(send(0, COPY_SEND, 1, 1) == 0x10000003 && send(0x20ffff03, COPY_SEND, 1, 1) == 0x10000003);
    CHECK(send(port, 0, 1, 1) == 0x10000010 && send(port, MOVE_SEND_ONCE, 1, 1) == 0x10000003);
    message.head = (header){COPY_SEND, 24, port, 0, 0, 1};
    CHECK(mach_msg(&message.head, SEND, 20, 0, 0, 0, 0) == 0x10000008 && mach_msg((header *)8, SEND, 24, 0, 0, 0, 0) == 0x10000002);
    message.head = (header){COPY_SEND | COPY_SEND << 8, 24, port, 0x20ffff03, 0, 1};
    CHECK(mach_msg(&message.head, SEND, 24, 0, 0, 0, 0) == 0x10000009);
    CHECK(receive(0x20ffff03, &message, 0) == 0x10004002);
    // Too large for the room: lost, or with MACH_RCV_LARGE kept.
    CHECK(!send(port, COPY_SEND, 7, 1) && mach_msg(&message.head, RECEIVE | LARGE, 0, 30, port, 0, 0) == 0x10004004);
    CHECK(message.head.size == 28 && mach_msg(&message.head, RECEIVE, 0, 30, port, 0, 0) == 0x10004004);
    CHECK(receive(port, &message, 0) == 0x10004003);
    // Descriptors that do not fit, or are of no known kind.
    message.head = (header){COPY_SEND | COMPLEX, 40, port, 0, 0, 1};
    message.body[0] = 2, message.body[1] = 0, message.body[3] = 0;
    CHECK(mach_msg(&message.head, SEND, 40, 0, 0, 0, 0) == 0x10000008);
    message.body[0] = 1, message.body[3] = 9u << 24;
    message.head.size = 44;
    CHECK(mach_msg(&message.head, SEND, 44, 0, 0, 0, 0) == 0x1000000f);
    // A full queue.
    int result = 0, sent = 0;
    for (; !result && sent < 100000; sent += !result) {
        message.head = (header){COPY_SEND, 24, port, 0, 0, sent};
        result = mach_msg(&message.head, SEND | SEND_TIMEOUT, 24, 0, 0, 1, 0);
    }
    CHECK(result == 0x10000004 && sent > 0 && !receive(port, &message, 0) && message.head.id == 0);
    // Nobody receives.
    CHECK(!mach_port_mod_refs(SELF, dead, RECEIVE_RIGHT, -1) && send(dead, COPY_SEND, 1, 1) == 0x10000003);
    return 1;
}

static int check_content(void) {
    static unsigned char many[300000];
    for (unsigned i = 0; i < sizeof many; i++) many[i] = (unsigned char)(i * 7 >> 3);
    struct {
        header head;
        unsigned count;
        port_descriptor moved, dead;
        memory_descriptor memory, ports;
        unsigned rest;
    } __attribute__((packed)) message;
    union {
        typeof(message) message;
        buffer room;
    } got;
    unsigned port = new_port(), moved = new_port(), names[2] = {new_port(), 0}, count;
    CHECK(!mach_port_deallocate(SELF, moved)); // the receive right alone
    CHECK(!send(names[0], COPY_SEND, 9, 9));
    message = (typeof(message)){
        {COPY_SEND | COMPLEX, sizeof message, port, 0, 0, 8}, 4, {moved, 0, MOVE_RECEIVE << 16}, {~0u, 0, COPY_SEND << 16},
        {many, 1 << 24, sizeof many}, {names, MOVE_RECEIVE << 16 | 2 << 24, 2}, 1234,
    };
    CHECK(!mach_msg(&message.head, SEND, sizeof message, 0, 0, 0, 0));
    CHECK(!type_of(moved) && type_of(names[0]) == 1 << SEND_RIGHT);
    CHECK(!receive(port, &got.room, 0) && got.message.head.bits == (MOVE_SEND << 8 | COMPLEX) && got.message.count == 4);
    CHECK(type_of(got.message.moved.name) == 1 << RECEIVE_RIGHT && got.message.moved.kind == MOVE_RECEIVE << 16);
    CHECK(got.message.dead.name == ~0u && got.message.rest == 1234);
    CHECK(got.message.memory.size == sizeof many && !memcmp(got.message.memory.address, many, sizeof many));
    CHECK(got.message.memory.address != many && got.message.memory.kind == (1 | 2 << 8 | 1 << 24));
    unsigned *list = got.message.ports.address;
    CHECK(got.message.ports.size == 2 && list[0] == names[0] && !list[1]);
    // What was sent to a port before it moved is still there.
    CHECK(!receive(names[0], &got.room, 0) && got.room.body[0] == 9);
    // All that a message brought can go at once.
    message.moved.name = new_port(), message.memory.kind = 1 << 24, message.ports.size = 0;
    moved = message.moved.name;
    CHECK(!mach_msg(&message.head, SEND, sizeof message, 0, 0, 0, 0) && type_of(moved) == 1 << SEND_RIGHT);
    CHECK(!receive(port, &got.room, 0) && type_of(moved) == (1 << RECEIVE_RIGHT | 1 << SEND_RIGHT));
    mach_msg_destroy(&got.room.head);
    CHECK(type_of(moved) == 1 << DEAD_NAME && !mach_port_get_refs(SELF, moved, DEAD_NAME, &count) && count == 1);
    return 1;
}

static int check_notifications(void) {
    buffer message;
    unsigned port = new_port(), notify = new_port(), previous = 9, name;
    // No send rights, at once and later.
    CHECK(mach_port_request_notification(SELF, 0x20ffff03, NO_SENDERS, 0, notify, MAKE_SEND_ONCE, &previous) == 15);
    CHECK(!receive(notify, &message, 0) && message.head.id == ONCE_UNUSED); // the right was made, and then lost
    CHECK(!mach_port_request_notification(SELF, port, NO_SENDERS, 0, notify, MAKE_SEND_ONCE, &previous) && !previous);
    CHECK(receive(notify, &message, 20) == 0x10004003 && !mach_port_deallocate(SELF, port));
    CHECK(!receive(notify, &message, 5000) && message.head.id == NO_SENDERS && message.head.size == 36 && message.body[2] == 1);
    CHECK(!mach_port_request_notification(SELF, port, NO_SENDERS, 0, notify, MAKE_SEND_ONCE, &previous));
    CHECK(!receive(notify, &message, 0) && message.head.id == NO_SENDERS);
    // The receiver of a send right goes away.
    CHECK(!mach_port_insert_right(SELF, port, port, MAKE_SEND));
    CHECK(!mach_port_request_notification(SELF, port, NAME_DIED, 0, notify, MAKE_SEND_ONCE, &previous));
    CHECK(!mach_port_mod_refs(SELF, port, RECEIVE_RIGHT, -1) && !receive(notify, &message, 5000));
    CHECK(message.head.id == NAME_DIED && message.body[2] == port && type_of(port) == 1 << DEAD_NAME);
    // A right to one message that is not used.
    message.head = (header){COPY_SEND | MAKE_SEND_ONCE << 8, 24, notify, notify, 0, 3};
    CHECK(!mach_msg(&message.head, SEND, 24, 0, 0, 0, 0) && !receive(notify, &message, 0));
    CHECK(!mach_port_deallocate(SELF, message.head.remote) && !receive(notify, &message, 0) && message.head.id == ONCE_UNUSED);
    // A receive right that comes back.
    port = new_port();
    CHECK(!mach_port_request_notification(SELF, port, PORT_DESTROYED, 0, notify, MAKE_SEND_ONCE, &previous));
    CHECK(!send(port, COPY_SEND, 5, 55) && !mach_port_mod_refs(SELF, port, RECEIVE_RIGHT, -1));
    CHECK(!receive(notify, &message, 5000) && message.head.id == PORT_DESTROYED && message.body[0] == 1);
    name = message.body[1];
    CHECK(type_of(name) & 1 << RECEIVE_RIGHT && !receive(name, &message, 0) && message.body[0] == 55);
    return 1;
}

static unsigned waited;
static void *wait_for_message(void *port) {
    buffer message;
    int result = mach_msg(&message.head, RECEIVE, 0, sizeof message, (unsigned)(uintptr_t)port, 0, 0);
    waited = message.head.local;
    return (void *)(uintptr_t)(unsigned)result;
}
static int check_sets(void) {
    unsigned first = new_port(), second = new_port(), set;
    buffer message;
    pthread_t thread;
    void *result;
    CHECK(!mach_port_allocate(SELF, PORT_SET, &set) && !mach_port_insert_member(SELF, first, set));
    // A port that joins while a thread waits.
    CHECK(!pthread_create(&thread, 0, wait_for_message, (void *)(uintptr_t)set) && !usleep(20000));
    CHECK(!mach_port_insert_member(SELF, second, set) && !usleep(1000) && !send(second, COPY_SEND, 1, 1));
    CHECK(!pthread_join(thread, &result) && !result && waited == second);
    // Each gets its turn.
    for (int i = 0; i < 4; i++) CHECK(!send(first, COPY_SEND, 1, 1) && !send(second, COPY_SEND, 2, 2));
    int sum = 0;
    for (int i = 0; i < 4; i++) CHECK(!receive(set, &message, 0) && (sum += message.head.id));
    CHECK(sum == 6);
    // The set goes away under a thread that waits.
    while (!receive(set, &message, 0)) {}
    CHECK(!pthread_create(&thread, 0, wait_for_message, (void *)(uintptr_t)set) && !usleep(20000));
    CHECK(!mach_port_mod_refs(SELF, set, PORT_SET, -1) && !pthread_join(thread, &result) && (uintptr_t)result == 0x10004009);
    return 1;
}

static int check_exceptions(void) {
    unsigned port = new_port(), masks[14], ports[14], count = 14, references;
    int behaviors[14], flavors[14];
    CHECK(!task_get_exception_ports(SELF, 0x3ffe, masks, &count, ports, behaviors, flavors) && count == 1 && masks[0] == 0x3ffe && !ports[0]);
    CHECK(task_set_exception_ports(SELF, 1, port, 1, 0) == 4 && task_set_exception_ports(SELF, 2, port, 9, 0) == 4);
    CHECK(!task_set_exception_ports(SELF, 1 << 10, port, 0x80000003, 5));
    count = 14;
    CHECK(!task_get_exception_ports(SELF, 1 << 10 | 2, masks, &count, ports, behaviors, flavors) && count == 2);
    CHECK(ports[1] == port && masks[1] == 1 << 10 && behaviors[1] == (int)0x80000003 && flavors[1] == 5);
    CHECK(!mach_port_get_refs(SELF, port, SEND_RIGHT, &references) && references == 3);
    CHECK(!task_set_exception_ports(SELF, 1 << 10, 0, 0, 0) && !mach_port_get_refs(SELF, port, SEND_RIGHT, &references) && references == 2);
    return 1;
}

// The other program: gives the server a receive right, answers one message, and ends.
static int be_client(const char *name) {
    unsigned server = 0, port = new_port();
    buffer message = {0};
    if (bootstrap_look_up(bootstrap_port, name, &server)) return 21;
    if (mach_port_mod_refs(SELF, port, SEND_RIGHT, 1)) return 22;
    port_descriptor right = {port, 0, MOVE_RECEIVE << 16};
    message.head = (header){COPY_SEND | COMPLEX | MAKE_SEND_ONCE << 8, sizeof(header) + 16, server, mig_get_reply_port(), 0, 77};
    message.body[0] = 1;
    *(port_descriptor *)&message.body[1] = right;
    if (mach_msg(&message.head, SEND | RECEIVE, message.head.size, sizeof message, mig_get_reply_port(), 0, 0)) return 23;
    if (message.head.id != 78 || message.body[0] != 780) return 24;
    return send(port, COPY_SEND, 79, 790) ? 25 : 5; // to the right that is over there now
}
static int check_two(const char *program) {
    char name[64];
    unsigned server, again, missing;
    int status;
    buffer message;
    snprintf(name, sizeof name, "org.example.idunn-test.%d", getpid());
    CHECK(bootstrap_look_up(bootstrap_port, name, &missing) == 1102);
    CHECK(!bootstrap_check_in(bootstrap_port, name, &server) && type_of(server) == 1 << RECEIVE_RIGHT);
    CHECK(bootstrap_check_in(bootstrap_port, name, &again) == 1103 && bootstrap_check_in(0, name, &again) == 0x10000003);
    int child = fork();
    if (!child) {
        char *arguments[] = {(char *)program, "client", name, 0};
        execv(program, arguments);
        _exit(20);
    }
    CHECK(!mach_msg(&message.head, RECEIVE | AUDIT, 0, sizeof message, server, 0, 0) && message.head.id == 77);
    CHECK(message.body[4 + 5 + 5] == (unsigned)child); // the process in the audit token
    unsigned given = message.body[1], reply = message.head.remote, notify = new_port(), previous;
    CHECK(type_of(given) == 1 << RECEIVE_RIGHT && type_of(reply) == 1 << SEND_ONCE);
    CHECK(!mach_port_request_notification(SELF, given, NO_SENDERS, 0, notify, MAKE_SEND_ONCE, &previous));
    CHECK(receive(notify, &message, 20) == 0x10004003); // the client has a send right
    CHECK(!send(reply, MOVE_SEND_ONCE, 78, 780) && !receive(given, &message, 10000) && message.body[0] == 790);
    // Its rights end with it.
    CHECK(!receive(notify, &message, 10000) && message.head.id == NO_SENDERS);
    CHECK(waitpid(child, &status, 0) == child && status == 5 << 8);
    // And the name ends with the port.
    CHECK(!mach_port_mod_refs(SELF, server, RECEIVE_RIGHT, -1));
    int result;
    for (int i = 0; i < 1000 && (result = bootstrap_look_up(bootstrap_port, name, &missing)) != 1102; i++) usleep(1000);
    CHECK(result == 1102 && !bootstrap_check_in(bootstrap_port, name, &server));
    return 1;
}
int main(int argc, char **argv) {
    if (argc > 2 && !strcmp(argv[1], "client")) return be_client(argv[2]);
    return check_simple() && check_errors() && check_content() && check_notifications() && check_sets() &&
                   check_exceptions() && check_two(argv[0])
               ? 42
               : 1;
}
