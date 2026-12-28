// Mach ports and messages. The host keeps the rights and carries the messages
// (Source/Ports.rs), and answers to xnu's traps (osfmk/mach/syscall_sw.h).
#include "LibSystem.h"
#include "Thread.h"

enum {
    KERN_SUCCESS = 0,
    KERN_NO_SPACE = 3,
    KERN_INVALID_ARGUMENT = 4,
    KERN_NOT_SUPPORTED = 46,
    MACH_SEND_INVALID_DEST = 0x10000003,
    MACH_SEND_INTERRUPTED = 0x10000007,
    MACH_SEND_INVALID_RIGHT = 0x1000000a,
    MACH_RCV_INTERRUPTED = 0x10004005,
};
enum { RIGHT_RECEIVE = 1 }; // mach/port.h
// mach/message.h
enum { MOVE_RECEIVE = 16, MOVE_SEND, MOVE_SEND_ONCE, COPY_SEND, MAKE_SEND, MAKE_SEND_ONCE };

// Ports.rs knows names that end like these as send rights that never end.
EXPORT unsigned mach_task_self_ = 0x203;
EXPORT unsigned bootstrap_port = 0x307;
EXPORT unsigned mach_host_self(void) { return 0x107; }

#define CALL(name, number, trap, parameters)                                                       \
    EXPORT __attribute__((naked)) int name parameters {                                            \
        __asm__("mov x16, #" #number "\n svc #" #trap "\n ret");                                   \
    }
CALL(mach_port_allocate, -16, 0x80, (unsigned task, unsigned right, unsigned *name))
CALL(mach_port_deallocate, -18, 0x80, (unsigned task, unsigned name))
CALL(mach_port_mod_refs, -19, 0x80, (unsigned task, unsigned name, unsigned right, int delta))
CALL(mach_port_move_member, -20, 0x80, (unsigned task, unsigned name, unsigned set))
CALL(mach_port_insert_right, -21, 0x80, (unsigned task, unsigned name, unsigned source, unsigned kind))
CALL(mach_port_insert_member, -22, 0x80, (unsigned task, unsigned name, unsigned set))
CALL(mach_port_extract_member, -23, 0x80, (unsigned task, unsigned name, unsigned set))
CALL(mach_port_type, -76, 0x80, (unsigned task, unsigned name, unsigned *type))
CALL(mach_port_request_notification, -77, 0x80,
     (unsigned task, unsigned name, int kind, unsigned count, unsigned notify, unsigned notify_kind, unsigned *previous))
CALL(mach_reply_port, -26, 0x80, (void))
// These are messages to the kernel on macOS.
CALL(mach_port_destroy, 1, 0x5a, (unsigned task, unsigned name))
CALL(mach_port_get_refs, 2, 0x5a, (unsigned task, unsigned name, unsigned right, unsigned *count))
CALL(mach_port_extract_right, 3, 0x5a,
     (unsigned task, unsigned name, unsigned kind, unsigned *right, unsigned *right_kind))
static CALL(check_in, 4, 0x5a, (unsigned task, const char *name, size_t length, unsigned *port))
static CALL(look_up, 5, 0x5a, (unsigned task, const char *name, size_t length, unsigned *port))

// ---- Messages ----

struct message {
    unsigned bits, size, remote, local, voucher;
    int id;
};
enum { SEND = 1, RECEIVE = 2, SEND_INTERRUPT = 0x40, RECEIVE_INTERRUPT = 0x400, IS_COMPLEX = 1u << 31 };

static CALL(message_trap, -31, 0x80,
            (struct message *message, int option, unsigned send_size, unsigned receive_size, unsigned from,
             unsigned timeout, unsigned notify))

// A signal does not end the call, unless the program asks for that.
EXPORT int mach_msg_overwrite(struct message *message, int option, unsigned send_size, unsigned receive_size,
                              unsigned from, unsigned timeout, unsigned notify, struct message *received,
                              unsigned unused) {
    (void)unused;
    int result = KERN_SUCCESS;
    if (option & SEND) {
        do {
            result = message_trap(message, option & ~RECEIVE, send_size, 0, 0, timeout, notify);
        } while (result == MACH_SEND_INTERRUPTED && !(option & SEND_INTERRUPT));
    }
    if (result || !(option & RECEIVE)) return result;
    do {
        result = message_trap(received ? received : message, option & ~SEND, 0, receive_size, from, timeout, notify);
    } while (result == MACH_RCV_INTERRUPTED && !(option & RECEIVE_INTERRUPT));
    return result;
}
EXPORT int mach_msg(struct message *message, int option, unsigned send_size, unsigned receive_size, unsigned from,
                    unsigned timeout, unsigned notify) {
    return mach_msg_overwrite(message, option, send_size, receive_size, from, timeout, notify, NULL, 0);
}
EXPORT int mach_msg_send(struct message *message) {
    return mach_msg(message, SEND, message->size, 0, 0, 0, 0);
}
EXPORT int mach_msg_receive(struct message *message) {
    return mach_msg(message, RECEIVE, 0, message->size, message->local, 0, 0);
}

static void destroy_right(unsigned port, unsigned kind) {
    unsigned self = mach_task_self_;
    if (!port || port == ~0u) return;
    switch (kind) {
    case MOVE_SEND:
    case MOVE_SEND_ONCE: mach_port_deallocate(self, port); break;
    case MOVE_RECEIVE: mach_port_mod_refs(self, port, RIGHT_RECEIVE, -1); break;
    case MAKE_SEND:
    case MAKE_SEND_ONCE:
        // Whoever waits for the last right to go hears of it.
        if (!mach_port_extract_right(self, port, kind, &port, &kind)) mach_port_deallocate(self, port);
        break;
    default: break;
    }
}
// The rights and memory that a message has with it.
EXPORT void mach_msg_destroy(struct message *message) {
    enum { PORT, MEMORY, PORTS, VOLATILE_MEMORY };
    destroy_right(message->remote, message->bits & 0x1f);
    if (!(message->bits & IS_COMPLEX)) return;
    const unsigned char *at = (const unsigned char *)(message + 1);
    unsigned count;
    memcpy(&count, at, sizeof count);
    at += sizeof count;
    while (count--) {
        unsigned kind = at[10], type = at[11], port, size;
        if (type == PORT) {
            memcpy(&port, at, sizeof port);
            destroy_right(port, kind);
            at += 12;
            continue;
        }
        unsigned *memory;
        memcpy(&memory, at, sizeof memory);
        memcpy(&size, at + 12, sizeof size);
        if (type == PORTS) {
            for (unsigned i = 0; i < size; i++) destroy_right(memory[i], kind);
            size *= sizeof port;
        }
        if (type != VOLATILE_MEMORY && at[8] && size) vm_deallocate(mach_task_self_, (uintptr_t)memory, size);
        at += 16;
    }
}

// What code made by MIG needs: how numbers look (mach/ndr.h), and a port for answers.
EXPORT const unsigned char NDR_record[8] = {[4] = 1};
EXPORT unsigned mig_get_reply_port(void) {
    struct thread *self = current_thread();
    if (!self->reply_port) self->reply_port = (unsigned)mach_reply_port();
    return self->reply_port;
}
EXPORT void mig_put_reply_port(unsigned port) { (void)port; }
EXPORT void mig_dealloc_reply_port(unsigned port) {
    struct thread *self = current_thread();
    unsigned own = self->reply_port;
    self->reply_port = 0;
    if (own) mach_port_mod_refs(mach_task_self_, own, RIGHT_RECEIVE, -1);
    if (own && port != own) mach_port_deallocate(mach_task_self_, port);
}
// Vouchers do not exist here, so none is added.
EXPORT int voucher_mach_msg_set(struct message *message) {
    (void)message;
    return 0;
}
struct audit_token {
    unsigned values[8];
};
EXPORT int audit_token_to_pid(struct audit_token token) { return (int)token.values[5]; } // bsm/libbsm.h

// ---- Names that other programs look up (servers/bootstrap.h) ----

EXPORT int bootstrap_check_in(unsigned server, const char *name, unsigned *port) {
    return server == bootstrap_port ? check_in(mach_task_self_, name, strlen(name), port) : MACH_SEND_INVALID_DEST;
}
EXPORT int bootstrap_look_up(unsigned server, const char *name, unsigned *port) {
    return server == bootstrap_port ? look_up(mach_task_self_, name, strlen(name), port) : MACH_SEND_INVALID_DEST;
}

// ---- Errors in words ----

EXPORT const char *mach_error_string(int error) {
    // From the names in mach/kern_return.h.
    static const char *const texts[] = {
        "success", "invalid address", "protection failure", "no space", "invalid argument", "failure",
        "resource shortage", "not receiver", "no access", "memory failure", "memory error", "already in set",
        "not in set", "name exists", "aborted", "invalid name", "invalid task", "invalid right", "invalid value",
        "too many references", "invalid capability", "right exists", "invalid host", "memory present",
        "memory data moved", "memory restart copy", "invalid processor set", "policy limit", "invalid policy",
        "invalid object", "already waiting", "default set", "exception protected", "invalid ledger",
        "invalid memory control", "invalid security", "not depressed", "terminated", "lock set destroyed",
        "lock unstable", "lock owned", "lock owned by self", "semaphore destroyed", "RPC server terminated",
        "RPC terminate orphan", "RPC continue orphan", "not supported", "node down", "not waiting",
        "operation timed out", "code signing error", "policy static", "insufficient buffer size", "denied",
    };
    if (error >= 0 && (size_t)error < sizeof texts / sizeof *texts) return texts[error];
    if ((unsigned)error >> 14 == 0x10000000 >> 14) return "a message could not be sent";
    if ((unsigned)error >> 14 == 0x10004000 >> 14) return "a message could not be received";
    return "unknown error code";
}
EXPORT const char *bootstrap_strerror(int error) {
    switch (error) {
    case 1100: return "Permission denied";
    case 1101:
    case 1103: return "Service name already exists";
    case 1102: return "Unknown service name";
    case 1104: return "Too many names at once";
    case 1105: return "Out of memory";
    default: return mach_error_string(error);
    }
}

// ---- Who is told about crashes (mach/exception_types.h) ----

// The ports are only kept for the program. No exception is sent to them.
enum { TYPE_COUNT = 14, ALL_TYPES = (1 << TYPE_COUNT) - 2, BEHAVIOR_FLAGS = 7u << 29, MOST_BEHAVIOR = 5 };
struct action {
    unsigned port;
    int behavior, flavor;
};
struct lock exceptions_lock; // of `actions`
static struct action actions[TYPE_COUNT];

static int add_reference(unsigned port) {
    return port && port != ~0u ? mach_port_insert_right(mach_task_self_, port, port, COPY_SEND) : KERN_SUCCESS;
}
// ipc_tt.c: types with the same action become one entry.
static void add_entry(const struct action *action, unsigned type, unsigned *masks, unsigned *count, unsigned *ports,
                      int *behaviors, int *flavors, unsigned room) {
    unsigned i = 0;
    while (i < *count && (ports[i] != action->port || behaviors[i] != action->behavior || flavors[i] != action->flavor)) i++;
    if (i < *count) {
        masks[i] |= 1u << type;
    } else if (i < room) {
        add_reference(action->port);
        masks[i] = 1u << type;
        ports[i] = action->port;
        behaviors[i] = action->behavior;
        flavors[i] = action->flavor;
        ++*count;
    }
}
static int check_action(unsigned task, unsigned mask, unsigned port, unsigned behavior) {
    if (task != mach_task_self_) return MACH_SEND_INVALID_DEST;
    if (mask & ~(unsigned)ALL_TYPES) return KERN_INVALID_ARGUMENT;
    if (!port || port == ~0u) return KERN_SUCCESS;
    behavior &= ~BEHAVIOR_FLAGS;
    if (!behavior || behavior > MOST_BEHAVIOR) return KERN_INVALID_ARGUMENT;
    if (add_reference(port)) return MACH_SEND_INVALID_RIGHT;
    mach_port_deallocate(mach_task_self_, port);
    return KERN_SUCCESS;
}
static void replace_action(unsigned type, unsigned port, int behavior, int flavor) {
    unsigned old = actions[type].port;
    add_reference(port);
    actions[type] = (struct action){port, behavior, flavor};
    if (old) mach_port_deallocate(mach_task_self_, old);
}

EXPORT int task_get_exception_ports(unsigned task, unsigned mask, unsigned *masks, unsigned *count, unsigned *ports,
                                    int *behaviors, int *flavors) {
    int result = check_action(task, mask, 0, 0);
    if (result) return result;
    unsigned room = *count;
    *count = 0;
    acquire(&exceptions_lock);
    for (unsigned type = 1; type < TYPE_COUNT; type++) {
        if (mask & 1u << type) add_entry(&actions[type], type, masks, count, ports, behaviors, flavors, room);
    }
    release(&exceptions_lock);
    return KERN_SUCCESS;
}
EXPORT int task_set_exception_ports(unsigned task, unsigned mask, unsigned port, int behavior, int flavor) {
    int result = check_action(task, mask, port, (unsigned)behavior);
    if (result) return result;
    acquire(&exceptions_lock);
    for (unsigned type = 1; type < TYPE_COUNT; type++) {
        if (mask & 1u << type) replace_action(type, port, behavior, flavor);
    }
    release(&exceptions_lock);
    return KERN_SUCCESS;
}
EXPORT int task_swap_exception_ports(unsigned task, unsigned mask, unsigned port, int behavior, int flavor,
                                     unsigned *masks, unsigned *count, unsigned *ports, int *behaviors, int *flavors) {
    int result = check_action(task, mask, port, (unsigned)behavior);
    if (result) return result;
    unsigned room = *count;
    *count = 0;
    acquire(&exceptions_lock);
    for (unsigned type = 1; type < TYPE_COUNT && *count < room; type++) {
        if (!(mask & 1u << type)) continue;
        add_entry(&actions[type], type, masks, count, ports, behaviors, flavors, room);
        replace_action(type, port, behavior, flavor);
    }
    release(&exceptions_lock);
    return KERN_SUCCESS;
}
// The ones of the computer are for root (host_priv), and those of single threads are missing.
#define MISSING(name, result)                                                                      \
    EXPORT int name(void) { return result; }
MISSING(host_get_exception_ports, KERN_INVALID_ARGUMENT)
MISSING(host_set_exception_ports, KERN_INVALID_ARGUMENT)
MISSING(host_swap_exception_ports, KERN_INVALID_ARGUMENT)
MISSING(thread_get_exception_ports, KERN_NOT_SUPPORTED)
MISSING(thread_set_exception_ports, KERN_NOT_SUPPORTED)
MISSING(thread_swap_exception_ports, KERN_NOT_SUPPORTED)

// The host's part of a forked child has no ports. The caller holds the lock.
void forget_ports(void) {
    memset(actions, 0, sizeof actions);
    current_thread()->reply_port = 0;
}

// ---- Memory (mach/vm_map.h) ----

EXPORT int vm_allocate(unsigned task, uintptr_t *address, size_t size, int flags) {
    enum { ANYWHERE = 1 }; // VM_FLAGS_ANYWHERE
    if (task != mach_task_self_) return MACH_SEND_INVALID_DEST;
    if (!size) {
        *address = 0;
        return KERN_SUCCESS;
    }
    uintptr_t wanted = flags & ANYWHERE ? 0 : *address & ~(vm_page_mask);
    int saved = errno;
    void *place = mmap((void *)wanted, size, PROT_READ_WRITE, MAP_PRIVATE_ANON, -1, 0);
    errno = saved;
    if (place == MAP_FAILED) return KERN_NO_SPACE;
    if (!(flags & ANYWHERE) && (uintptr_t)place != wanted) {
        munmap(place, size);
        return KERN_NO_SPACE;
    }
    *address = (uintptr_t)place;
    return KERN_SUCCESS;
}
EXPORT int vm_deallocate(unsigned task, uintptr_t address, size_t size) {
    if (task != mach_task_self_) return MACH_SEND_INVALID_DEST;
    if (!size) return KERN_SUCCESS;
    uintptr_t start = address & ~vm_page_mask;
    int saved = errno, result = munmap((void *)start, address + size - start);
    errno = saved;
    return result ? KERN_INVALID_ARGUMENT : KERN_SUCCESS;
}
EXPORT int mach_vm_allocate(unsigned task, uintptr_t *address, size_t size, int flags) {
    return vm_allocate(task, address, size, flags);
}
EXPORT int mach_vm_deallocate(unsigned task, uintptr_t address, size_t size) {
    return vm_deallocate(task, address, size);
}
EXPORT int host_page_size(unsigned host, size_t *size) {
    (void)host;
    *size = vm_page_size;
    return KERN_SUCCESS;
}
