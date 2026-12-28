// The names of Mach ports in this program, and its rights to them. Results follow xnu's
// mach_port.c and ipc_right.c. A port has one name, for its receive right and all send rights
// together, and each send-once right has a name of its own. There are no messages yet.
#include "LibSystem.h"

enum {
    KERN_SUCCESS = 0,
    KERN_RESOURCE_SHORTAGE = 6,
    KERN_ALREADY_IN_SET = 11,
    KERN_NOT_IN_SET = 12,
    KERN_NAME_EXISTS = 13,
    KERN_INVALID_NAME = 15,
    KERN_INVALID_RIGHT = 17,
    KERN_INVALID_VALUE = 18,
    KERN_INVALID_CAPABILITY = 20,
    KERN_RIGHT_EXISTS = 21,
    KERN_NOT_SUPPORTED = 46,
    MACH_SEND_INVALID_DEST = 0x10000003,
};
// mach/port.h
enum { RIGHT_SEND, RIGHT_RECEIVE, RIGHT_SEND_ONCE, RIGHT_PORT_SET, RIGHT_DEAD_NAME, RIGHT_COUNT = 6 };
#define TYPE(right) (0x10000u << (right))
enum { MOST_REFERENCES = 0xffff };
static const unsigned DEAD = ~0u; // MACH_PORT_DEAD
// mach/message.h
enum { MOVE_RECEIVE = 16, MOVE_SEND, MOVE_SEND_ONCE, COPY_SEND, MAKE_SEND, MAKE_SEND_ONCE };

// A name has a bit that no thread or semaphore has, the place in the table, and a number that
// changes when the place is used again.
enum { NAME = 0x20000000, OTHERS = 0x40000000, USES = 0x100, MOST_PLACES = 0x10000 };

struct port {
    unsigned name; // 0 if the place is free
    unsigned type;
    unsigned references; // to send rights or a dead name
    unsigned target;     // the name of the port that a send-once right is for
    unsigned uses;
};
struct member {
    unsigned port, set;
};
struct lock ports_lock; // of all below
static struct port *ports;
static struct member *members;
static unsigned place_count, member_count, member_room;

static struct port *find(unsigned name) {
    unsigned place = (name & ~(unsigned)NAME) / USES;
    return name & NAME && place < place_count && ports[place].name == name ? &ports[place] : NULL;
}
// The names of this program, its threads and semaphores are not in the table. They are send
// rights that nobody counts.
static int is_other(unsigned name) {
    enum { THREAD_BITS = 3 }; // Process.rs
    return name != DEAD && (name & OTHERS || (name && !(name & NAME) && (name & (USES - 1)) == THREAD_BITS));
}

// Pointers to other places are not valid afterwards.
static int add_port(unsigned type, unsigned target, unsigned *name) {
    unsigned place = 0;
    while (place < place_count && ports[place].name) place++;
    if (place == place_count) {
        unsigned count = place_count ? 2 * place_count : 64;
        struct port *more = count <= MOST_PLACES ? realloc(ports, count * sizeof *more) : NULL;
        if (!more) return KERN_RESOURCE_SHORTAGE;
        memset(more + place_count, 0, (count - place_count) * sizeof *more);
        ports = more;
        place_count = count;
    }
    struct port *port = &ports[place];
    *name = NAME | place * USES | port->uses++ % USES;
    *port = (struct port){.name = *name, .type = type, .references = 1, .target = target, .uses = port->uses};
    return KERN_SUCCESS;
}
static void remove_port(struct port *port) { port->name = port->type = 0; }

static void leave_sets(unsigned name) {
    unsigned kept = 0;
    for (unsigned i = 0; i < member_count; i++) {
        if (members[i].port != name && members[i].set != name) members[kept++] = members[i];
    }
    member_count = kept;
}
// Nobody receives any more, so all rights to send are dead names.
static void end_receiving(struct port *port) {
    leave_sets(port->name);
    for (unsigned i = 0; i < place_count; i++) {
        if (ports[i].type == TYPE(RIGHT_SEND_ONCE) && ports[i].target == port->name) ports[i].type = TYPE(RIGHT_DEAD_NAME);
    }
    if (port->type & TYPE(RIGHT_SEND)) {
        port->type = TYPE(RIGHT_DEAD_NAME);
    } else {
        remove_port(port);
    }
}

// Changes the number of send rights or dead names. A count at its limit stays there.
static int change_references(struct port *port, unsigned right, int delta) {
    if (delta > MOST_REFERENCES || delta < -MOST_REFERENCES) return KERN_INVALID_VALUE;
    int count = (int)port->references;
    if (count == MOST_REFERENCES) {
        if (delta != -MOST_REFERENCES) return KERN_SUCCESS;
    } else if (count + delta < 0) {
        return KERN_INVALID_VALUE;
    }
    count += delta;
    port->references = count < MOST_REFERENCES ? (unsigned)count : MOST_REFERENCES;
    if (count) return KERN_SUCCESS;
    port->type &= ~TYPE(right);
    if (!port->type) remove_port(port);
    return KERN_SUCCESS;
}
static int change_rights(struct port *port, unsigned right, int delta) {
    if (right > RIGHT_DEAD_NAME || !(port->type & TYPE(right))) return KERN_INVALID_RIGHT;
    if (right == RIGHT_SEND || right == RIGHT_DEAD_NAME) return change_references(port, right, delta);
    if (delta > 0 || delta < -1) return KERN_INVALID_VALUE;
    if (!delta) return KERN_SUCCESS;
    if (right == RIGHT_RECEIVE) {
        end_receiving(port);
    } else {
        if (right == RIGHT_PORT_SET) leave_sets(port->name);
        remove_port(port);
    }
    return KERN_SUCCESS;
}
static void add_send_right(struct port *port) {
    if (!(port->type & TYPE(RIGHT_SEND))) {
        port->type |= TYPE(RIGHT_SEND);
        port->references = 1;
    } else if (port->references < MOST_REFERENCES) {
        port->references++;
    }
}
// Whether a right can be made, copied or moved out of a port, as in ipc_right_copyin.
static int can_take(const struct port *port, unsigned kind) {
    static const unsigned char needed[] = {
        [MOVE_RECEIVE - MOVE_RECEIVE] = RIGHT_RECEIVE,     [MOVE_SEND - MOVE_RECEIVE] = RIGHT_SEND,
        [MOVE_SEND_ONCE - MOVE_RECEIVE] = RIGHT_SEND_ONCE, [COPY_SEND - MOVE_RECEIVE] = RIGHT_SEND,
        [MAKE_SEND - MOVE_RECEIVE] = RIGHT_RECEIVE,        [MAKE_SEND_ONCE - MOVE_RECEIVE] = RIGHT_RECEIVE,
    };
    return (port->type & TYPE(needed[kind - MOVE_RECEIVE])) != 0;
}
static int is_kind(unsigned kind) { return kind >= MOVE_RECEIVE && kind <= MAKE_SEND_ONCE; }

// ---- What programs call ----

static int allocate(unsigned right, unsigned *name) {
    if (right != RIGHT_RECEIVE && right != RIGHT_PORT_SET && right != RIGHT_DEAD_NAME) return KERN_INVALID_VALUE;
    return add_port(TYPE(right), 0, name);
}
static int modify(unsigned name, unsigned right, int delta) {
    if (right >= RIGHT_COUNT) return KERN_INVALID_VALUE;
    if (!name || name == DEAD) return right == RIGHT_SEND || right == RIGHT_SEND_ONCE ? KERN_SUCCESS : KERN_INVALID_NAME;
    if (is_other(name)) return right == RIGHT_SEND ? KERN_SUCCESS : KERN_INVALID_RIGHT;
    struct port *port = find(name);
    return port ? change_rights(port, right, delta) : KERN_INVALID_NAME;
}
static int deallocate(unsigned name) {
    if (!name || name == DEAD || is_other(name)) return KERN_SUCCESS;
    struct port *port = find(name);
    if (!port) return KERN_INVALID_NAME;
    for (unsigned right = RIGHT_SEND; right <= RIGHT_DEAD_NAME; right++) {
        if (right != RIGHT_RECEIVE && port->type & TYPE(right)) return change_rights(port, right, -1);
    }
    return KERN_INVALID_RIGHT;
}
static int destroy(unsigned name) {
    if (!name || name == DEAD || is_other(name)) return KERN_SUCCESS;
    struct port *port = find(name);
    if (!port) return KERN_INVALID_NAME;
    port->type &= ~TYPE(RIGHT_SEND);
    if (port->type & TYPE(RIGHT_RECEIVE)) {
        end_receiving(port);
    } else {
        leave_sets(name);
        remove_port(port);
    }
    return KERN_SUCCESS;
}
static int get_type(unsigned name, unsigned *type) {
    struct port *port = find(name);
    if (!port && name != DEAD && !is_other(name)) return KERN_INVALID_NAME;
    *type = port ? port->type : TYPE(name == DEAD ? RIGHT_DEAD_NAME : RIGHT_SEND);
    return KERN_SUCCESS;
}
static int get_references(unsigned name, unsigned right, unsigned *count) {
    if (right >= RIGHT_COUNT) return KERN_INVALID_VALUE;
    if (!name || name == DEAD) {
        if (right != RIGHT_SEND && right != RIGHT_SEND_ONCE) return KERN_INVALID_NAME;
        *count = 1;
        return KERN_SUCCESS;
    }
    unsigned type;
    int result = get_type(name, &type);
    if (result) return result;
    struct port *port = find(name);
    int is_counted = port && (right == RIGHT_SEND || right == RIGHT_DEAD_NAME);
    *count = !(type & TYPE(right)) ? 0 : is_counted ? port->references : 1;
    return KERN_SUCCESS;
}
static int insert_right(unsigned name, unsigned source, unsigned kind) {
    if (!name || name == DEAD || !is_kind(kind)) return KERN_INVALID_VALUE;
    if (!source || source == DEAD) return KERN_INVALID_CAPABILITY;
    if (is_other(source)) return name == source && kind == COPY_SEND ? KERN_SUCCESS : KERN_INVALID_RIGHT;
    struct port *port = find(source);
    if (!port) return KERN_INVALID_NAME;
    if (!can_take(port, kind)) return KERN_INVALID_RIGHT;
    if (kind == MOVE_SEND_ONCE || kind == MAKE_SEND_ONCE) {
        // A moved right is lost even if it does not arrive. A name of the program's own
        // choice has no place in the table.
        int is_used = find(name) || is_other(name);
        if (kind == MOVE_SEND_ONCE) remove_port(port);
        return is_used ? KERN_NAME_EXISTS : KERN_RESOURCE_SHORTAGE;
    }
    if (name != source) return KERN_RIGHT_EXISTS;
    if (kind == MAKE_SEND || kind == COPY_SEND) add_send_right(port);
    if (kind == MOVE_RECEIVE) leave_sets(name);
    return KERN_SUCCESS;
}
// The right comes back to this program, so only a new one changes something.
static int extract_right(unsigned name, unsigned kind, unsigned *result, unsigned *result_kind) {
    if (!is_kind(kind)) return KERN_INVALID_VALUE;
    if (!name || name == DEAD) return KERN_INVALID_RIGHT;
    struct port *port = find(name);
    if (!port && !is_other(name)) return KERN_INVALID_NAME;
    if (port ? !can_take(port, kind) : kind != MOVE_SEND && kind != COPY_SEND) return KERN_INVALID_RIGHT;
    *result = name;
    *result_kind = kind == MAKE_SEND || kind == COPY_SEND ? MOVE_SEND : kind == MAKE_SEND_ONCE ? MOVE_SEND_ONCE : kind;
    if (!port) return KERN_SUCCESS;
    if (kind == MAKE_SEND_ONCE) return add_port(TYPE(RIGHT_SEND_ONCE), name, result);
    if (kind == MAKE_SEND || kind == COPY_SEND) add_send_right(port);
    if (kind == MOVE_RECEIVE) leave_sets(name);
    return KERN_SUCCESS;
}
static int change_member(unsigned name, unsigned set_name, int is_new) {
    if (!name || name == DEAD || !set_name || set_name == DEAD) return KERN_INVALID_RIGHT;
    struct port *port = find(name), *set = find(set_name);
    if ((!port && !is_other(name)) || (!set && !is_other(set_name))) return KERN_INVALID_NAME;
    if (!port || !(port->type & TYPE(RIGHT_RECEIVE))) return KERN_INVALID_RIGHT;
    if (!set || !(set->type & TYPE(RIGHT_PORT_SET))) return KERN_INVALID_RIGHT;
    unsigned at = 0;
    while (at < member_count && (members[at].port != name || members[at].set != set_name)) at++;
    if (!is_new) {
        if (at == member_count) return KERN_NOT_IN_SET;
        members[at] = members[--member_count];
        return KERN_SUCCESS;
    }
    if (at < member_count) return KERN_ALREADY_IN_SET;
    if (member_count == member_room) {
        unsigned room = member_room ? 2 * member_room : 16;
        struct member *more = realloc(members, room * sizeof *more);
        if (!more) return KERN_RESOURCE_SHORTAGE;
        members = more;
        member_room = room;
    }
    members[member_count++] = (struct member){name, set_name};
    return KERN_SUCCESS;
}

// Only this program's own ports can be reached.
#define CALL(name, parameters, call)                                                               \
    EXPORT int mach_port_##name parameters {                                                       \
        if (task != mach_task_self_) return MACH_SEND_INVALID_DEST;                                \
        acquire(&ports_lock);                                                                      \
        int result = call;                                                                         \
        release(&ports_lock);                                                                      \
        return result;                                                                             \
    }
CALL(allocate, (unsigned task, unsigned right, unsigned *name), allocate(right, name))
CALL(deallocate, (unsigned task, unsigned name), deallocate(name))
CALL(destroy, (unsigned task, unsigned name), destroy(name))
CALL(mod_refs, (unsigned task, unsigned name, unsigned right, int delta), modify(name, right, delta))
CALL(get_refs, (unsigned task, unsigned name, unsigned right, unsigned *count), get_references(name, right, count))
CALL(type, (unsigned task, unsigned name, unsigned *type), get_type(name, type))
CALL(insert_right, (unsigned task, unsigned name, unsigned source, unsigned kind), insert_right(name, source, kind))
CALL(extract_right, (unsigned task, unsigned name, unsigned kind, unsigned *right, unsigned *right_kind),
     extract_right(name, kind, right, right_kind))
CALL(insert_member, (unsigned task, unsigned name, unsigned set), change_member(name, set, 1))
CALL(extract_member, (unsigned task, unsigned name, unsigned set), change_member(name, set, 0))

// A notification is a message, so nobody can be told.
EXPORT int mach_port_request_notification(unsigned task, unsigned name, int kind, unsigned count, unsigned notify,
                                          unsigned notify_kind, unsigned *previous) {
    (void)task, (void)name, (void)kind, (void)count, (void)notify, (void)notify_kind;
    *previous = 0;
    return KERN_NOT_SUPPORTED;
}

// The child of fork starts without the rights of its parent. The caller holds the lock.
void forget_ports(void) {
    for (unsigned i = 0; i < place_count; i++) remove_port(&ports[i]);
    member_count = 0;
}
