// @throw, @try and @catch. libSystem's Unwind.c walks the stack; here is what
// an exception holds and which @catch takes it.
#include "Runtime.h"

struct context;
void *dlsym(void *handle, const char *name);
#define RTLD_DEFAULT ((void *)-2)
struct unwind_exception {
    uint64_t class;
    void (*cleanup)(int reason, struct unwind_exception *exception);
    uint64_t private[2];
};
int _Unwind_RaiseException(struct unwind_exception *exception);
void _Unwind_DeleteException(struct unwind_exception *exception);
uint64_t _Unwind_GetIP(struct context *context);
void _Unwind_SetIP(struct context *context, uint64_t value);
void _Unwind_SetGR(struct context *context, int number, uint64_t value);
uint64_t _Unwind_GetRegionStart(struct context *context);
uint64_t _Unwind_GetLanguageSpecificData(struct context *context);

#define OBJC_EXCEPTION 0x4944554e4f424a43ull // "IDUNOBJC"
struct exception {
    id object;
    struct exception *next; // in the thread's list of caught ones
    int handlers;           // @catch blocks that have it; negative after a rethrow
    struct unwind_exception *foreign; // of another language, instead of `unwind`
    struct unwind_exception unwind;
};

// What a @catch names. The compiler makes one for each class.
struct exception_type {
    const void *const *functions;
    const char *name;
    Class class;
};
EXPORT const void *const objc_ehtype_vtable[4] = {0};
EXPORT const struct exception_type OBJC_EHTYPE_id = {objc_ehtype_vtable + 2, "id", NULL};

// The newest first.
static _Thread_local struct exception *caught;

static id (*preprocessor)(id object);
static void (*uncaught_handler)(id object);
EXPORT void *objc_setExceptionPreprocessor(id (*function)(id)) {
    void *old = (void *)preprocessor;
    preprocessor = function;
    return old;
}
EXPORT void *objc_setUncaughtExceptionHandler(void (*function)(id)) {
    void *old = (void *)uncaught_handler;
    uncaught_handler = function;
    return old;
}

static struct exception *exception_of(struct unwind_exception *unwind) {
    return (struct exception *)((char *)unwind - offsetof(struct exception, unwind));
}

static void destroy(struct exception *exception) {
    objc_release(exception->object);
    free(exception);
}
static void clean_up(int reason, struct unwind_exception *unwind) {
    (void)reason;
    destroy(exception_of(unwind));
}

NORETURN static void nobody_catches(id object) {
    if (uncaught_handler) uncaught_handler(object);
    fatal("nobody catches an exception of class %s", object_getClassName(object));
}

// C++ knows what it threw, and says so.
NORETURN static void nobody_catches_foreign(struct unwind_exception *unwind) {
    void *(*begin_catch)(void *) = (void *(*)(void *))dlsym(RTLD_DEFAULT, "__cxa_begin_catch");
    void (*terminate)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "_ZSt9terminatev");
    if (begin_catch && terminate) {
        begin_catch(unwind);
        terminate();
    }
    fatal("nobody catches an exception of another language");
}

EXPORT NORETURN void objc_exception_throw(id object) {
    struct exception *exception = allocate(sizeof *exception);
    objc_retain(object);
    if (preprocessor) object = preprocessor(object);
    exception->object = object;
    exception->unwind.class = OBJC_EXCEPTION;
    exception->unwind.cleanup = clean_up;
    _Unwind_RaiseException(&exception->unwind);
    nobody_catches(object);
}

EXPORT id objc_begin_catch(struct unwind_exception *unwind) {
    struct exception *exception;
    if (unwind->class == OBJC_EXCEPTION) {
        exception = exception_of(unwind);
    } else if (caught && caught->foreign == unwind) {
        exception = caught;
    } else {
        exception = allocate(sizeof *exception);
        exception->foreign = unwind;
    }
    int handlers = exception->handlers;
    exception->handlers = (handlers < 0 ? -handlers : handlers) + 1;
    if (caught != exception) {
        exception->next = caught;
        caught = exception;
    }
    return exception->object;
}

EXPORT void objc_end_catch(void) {
    struct exception *exception = caught;
    if (!exception) return;
    // After a rethrow it is on its way already and must stay.
    BOOL was_rethrown = exception->handlers < 0;
    exception->handlers += was_rethrown ? 1 : -1;
    if (exception->handlers) return;
    caught = exception->next;
    if (exception->foreign) {
        if (!was_rethrown) _Unwind_DeleteException(exception->foreign);
        free(exception);
    } else if (!was_rethrown) {
        destroy(exception);
    }
}

EXPORT NORETURN void objc_exception_rethrow(void) {
    struct exception *exception = caught;
    if (!exception) fatal("there is no exception to throw again");
    exception->handlers = -exception->handlers;
    _Unwind_RaiseException(exception->foreign ? exception->foreign : &exception->unwind);
    if (exception->foreign) nobody_catches_foreign(exception->foreign);
    nobody_catches(exception->object);
}

EXPORT NORETURN void objc_terminate(void) {
    fatal("an exception reached code that cannot have one");
}

// ---- The compiler's tables ----

static uint64_t read_unsigned(const uint8_t **at) {
    uint64_t value = 0;
    unsigned shift = 0;
    uint8_t byte;
    do {
        byte = *(*at)++;
        if (shift < 64) value |= (uint64_t)(byte & 0x7f) << shift;
        shift += 7;
    } while (byte & 0x80);
    return value;
}
static int64_t read_signed(const uint8_t **at) {
    const uint8_t *start = *at;
    uint64_t value = read_unsigned(at);
    unsigned bits = 7 * (unsigned)(*at - start);
    if (bits < 64 && (*at)[-1] & 0x40) value |= ~0ull << bits;
    return (int64_t)value;
}

enum { OMITTED = 0xff, UNSIGNED_LEB = 0x1, FOUR_BYTES = 0x3, SIGNED_FOUR = 0xb };

static size_t pointer_size(uint8_t encoding) {
    return (encoding & 0x07) == FOUR_BYTES ? 4 : 8;
}
static uint64_t read_pointer(const uint8_t **at, uint8_t encoding) {
    uint64_t place = (uint64_t)*at, value = 0;
    if ((encoding & 0x0f) == UNSIGNED_LEB) return read_unsigned(at);
    memcpy(&value, *at, pointer_size(encoding));
    *at += pointer_size(encoding);
    if ((encoding & 0x0f) == SIGNED_FOUR) value = (uint64_t)(int64_t)(int32_t)value;
    if (!value) return 0;
    if ((encoding & 0x70) == 0x10) value += place; // relative to itself
    return encoding & 0x80 ? *(uint64_t *)value : value;
}

// No type at all is @catch (...), which takes everything.
static BOOL catches(const struct exception_type *type, const struct unwind_exception *unwind) {
    if (!type) return 1;
    if (unwind->class != OBJC_EXCEPTION) return 0;
    if (type == &OBJC_EHTYPE_id) return 1;
    id object = exception_of((struct unwind_exception *)unwind)->object;
    return object && type->class && is_subclass(object_getClass(object), type->class);
}

enum {
    SEARCH_PHASE = 1,
    HANDLER_FRAME = 4,
    FATAL_IN_SECOND_PHASE = 2,
    HANDLER_FOUND = 6,
    INSTALL_CONTEXT = 7,
    CONTINUE_UNWIND = 8,
};

EXPORT int __objc_personality_v0(int version, int actions, uint64_t class,
                                 struct unwind_exception *unwind, struct context *context) {
    (void)version;
    (void)class;
    const uint8_t *at = (const uint8_t *)_Unwind_GetLanguageSpecificData(context);
    if (!at) return CONTINUE_UNWIND;
    uint64_t function = _Unwind_GetRegionStart(context), landing_base = function;
    uint64_t place = _Unwind_GetIP(context) - 1 - function; // in the call itself

    uint8_t encoding = *at++;
    if (encoding != OMITTED) landing_base = read_pointer(&at, encoding);
    uint8_t type_encoding = *at++;
    const uint8_t *types = NULL; // they lie before this place
    if (type_encoding != OMITTED) {
        uint64_t distance = read_unsigned(&at);
        types = at + distance;
    }
    uint8_t site_encoding = *at++;
    uint64_t sites_size = read_unsigned(&at);
    const uint8_t *actions_table = at + sites_size;

    uint64_t landing = 0, action = 0;
    while (at < actions_table) {
        uint64_t start = read_pointer(&at, site_encoding & 0x0f);
        uint64_t size = read_pointer(&at, site_encoding & 0x0f);
        uint64_t pad = read_pointer(&at, site_encoding & 0x0f);
        uint64_t first_action = read_unsigned(&at);
        if (place - start < size) {
            landing = pad;
            action = first_action;
            break;
        }
    }
    if (!landing) return CONTINUE_UNWIND;

    int64_t chosen = 0;
    BOOL has_cleanup = action == 0;
    for (const uint8_t *next = action ? actions_table + action - 1 : NULL; next;) {
        int64_t filter = read_signed(&next);
        const uint8_t *link = next;
        int64_t distance = read_signed(&next);
        next = distance ? link + distance : NULL;
        if (filter == 0) has_cleanup = 1;
        if (filter <= 0 || !types) continue;
        const uint8_t *entry = types - (uint64_t)filter * pointer_size(type_encoding);
        if (catches((const struct exception_type *)read_pointer(&entry, type_encoding), unwind)) {
            chosen = filter;
            break;
        }
    }
    if (actions & SEARCH_PHASE) return chosen ? HANDLER_FOUND : CONTINUE_UNWIND;
    if (actions & HANDLER_FRAME && !chosen) return FATAL_IN_SECOND_PHASE;
    if (!(actions & HANDLER_FRAME)) {
        // A handler here would have been chosen, so only cleanup is left.
        if (!has_cleanup) return CONTINUE_UNWIND;
        chosen = 0;
    }
    _Unwind_SetGR(context, 0, (uint64_t)unwind);
    _Unwind_SetGR(context, 1, (uint64_t)chosen);
    _Unwind_SetIP(context, landing_base + landing);
    return INSTALL_CONTEXT;
}
