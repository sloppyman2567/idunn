// Unwinding the stack for exceptions: the _Unwind_* functions of the Itanium
// C++ ABI. Mach-O describes most functions in __unwind_info
// (mach-o/compact_unwind_encoding.h) and the others in __eh_frame, as DWARF.
#include "LibSystem.h"

struct header;
uint32_t _dyld_image_count(void);
const struct header *_dyld_get_image_header(uint32_t index);
void *getsectiondata(const struct header *header, const char *segment, const char *section,
                     unsigned long *size);
void *getsegmentdata(const struct header *header, const char *segment, unsigned long *size);

// Results and actions of a personality function.
enum {
    FOREIGN_EXCEPTION = 1,
    FATAL_IN_SECOND_PHASE = 2,
    FATAL_IN_FIRST_PHASE = 3,
    END_OF_STACK = 5,
    HANDLER_FOUND = 6,
    INSTALL_CONTEXT = 7,
    CONTINUE_UNWIND = 8,

    SEARCH_PHASE = 1,
    CLEANUP_PHASE = 2,
    HANDLER_FRAME = 4,
};

// DWARF's register numbers. x0 to x30 come first.
enum { FP = 29, LR = 30, SP = 31, FIRST_D = 72, LAST_D = 79, REGISTER_COUNT = 80 };

struct context {
    uint64_t x[32]; // x0 to x30 and sp
    uint64_t d[8];  // d8 to d15
    uint64_t pc;
    struct function {
        uint64_t start;
        uint64_t personality, tables; // zero without them
        uint32_t encoding;
        const struct header *image;
        const uint8_t *fde; // if DWARF describes it
    } function;
};

struct exception {
    uint64_t class;
    void (*cleanup)(int reason, struct exception *exception);
    uint64_t stop;    // not used
    uint64_t handler; // the stack pointer of the frame that catches it
};
typedef int personality_function(int version, int actions, uint64_t class,
                                 struct exception *exception, struct context *context);

// ---- __unwind_info ----

struct unwind_info {
    uint32_t version;
    uint32_t encodings, encoding_count; // places are offsets in the section
    uint32_t personalities, personality_count;
    uint32_t index, index_count;
};
struct index_entry {
    uint32_t function, page, tables;
};
struct page {
    uint32_t kind;
    uint16_t entries, entry_count;
    uint16_t encodings, encoding_count; // of a compressed page
};
struct pair {
    uint32_t function, value;
};
enum {
    REGULAR = 2,
    COMPRESSED = 3,
    HAS_TABLES = 0x40000000,
    MODE_MASK = 0x0f000000,
    MODE_FRAMELESS = 0x02000000,
    MODE_DWARF = 0x03000000,
    MODE_FRAME = 0x04000000,
};

static const struct header *find_image(uint64_t address) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct header *header = _dyld_get_image_header(i);
        unsigned long size;
        uint64_t text = (uint64_t)getsegmentdata(header, "__TEXT", &size);
        if (text && address - text < size) return header;
    }
    return NULL;
}

// The last of `count` entries, `step` words apart, whose first word (or its
// part in `mask`) is not above `offset`. There is at least one.
static uint32_t find_last(const uint32_t *entries, uint32_t count, uint32_t step, uint32_t mask,
                          uint32_t offset) {
    uint32_t low = 0, high = count;
    while (high - low > 1) {
        uint32_t middle = low + (high - low) / 2;
        if ((entries[middle * step] & mask) <= offset) {
            low = middle;
        } else {
            high = middle;
        }
    }
    return low;
}

static int read_fde(struct function *function, const uint8_t *fde);

// Fill `function` for the code at `address`. Returns 0 if nothing describes it.
static int find_function(uint64_t address, struct function *function) {
    *function = (struct function){0};
    const struct header *image = find_image(address);
    unsigned long size;
    const char *section = image ? getsectiondata(image, "__TEXT", "__unwind_info", &size) : NULL;
    if (!section) return 0;
    const struct unwind_info *info = (const struct unwind_info *)section;
    uint32_t offset = (uint32_t)(address - (uint64_t)image);
    const struct index_entry *index = (const struct index_entry *)(section + info->index);
    // The last entry only marks the end.
    if (info->index_count < 2 || offset < index[0].function ||
        offset >= index[info->index_count - 1].function) {
        return 0;
    }
    index += find_last(&index->function, info->index_count - 1, 3, ~0u, offset);
    if (!index->page) return 0;

    const struct page *page = (const struct page *)(section + index->page);
    const uint32_t *entries = (const uint32_t *)((const char *)page + page->entries);
    uint32_t start, encoding;
    if (page->kind == REGULAR) {
        uint32_t at = find_last(entries, page->entry_count, 2, ~0u, offset);
        start = entries[2 * at];
        encoding = entries[2 * at + 1];
    } else if (page->kind == COMPRESSED) {
        uint32_t at = find_last(entries, page->entry_count, 1, 0xffffff, offset - index->function);
        start = index->function + (entries[at] & 0xffffff);
        uint32_t which = entries[at] >> 24;
        const uint32_t *common = (const uint32_t *)(section + info->encodings);
        const uint32_t *own = (const uint32_t *)((const char *)page + page->encodings);
        encoding = which < info->encoding_count ? common[which] : own[which - info->encoding_count];
    } else {
        return 0;
    }
    if (offset < start) return 0;
    function->image = image;
    function->start = (uint64_t)image + start;
    function->encoding = encoding;

    if ((encoding & MODE_MASK) == MODE_DWARF) {
        const uint8_t *frames = getsectiondata(image, "__TEXT", "__eh_frame", &size);
        return frames && read_fde(function, frames + (encoding & 0xffffff));
    }
    uint32_t personality = encoding >> 28 & 3;
    if (personality && personality <= info->personality_count) {
        const uint32_t *personalities = (const uint32_t *)(section + info->personalities);
        function->personality = *(uint64_t *)((uint64_t)image + personalities[personality - 1]);
    }
    if (encoding & HAS_TABLES) {
        const struct pair *tables = (const struct pair *)(section + index[0].tables);
        uint32_t count = (index[1].tables - index[0].tables) / sizeof *tables;
        uint32_t at = count ? find_last(&tables->function, count, 2, ~0u, start) : 0;
        if (count && tables[at].function == start) {
            function->tables = (uint64_t)image + tables[at].value;
        }
    }
    return 1;
}

// Pairs of saved registers lie below `place`, in this order.
static void load_pairs(struct context *context, uint32_t encoding, const uint64_t *place) {
    for (unsigned pair = 0; pair < 5; pair++) {
        if (!(encoding & 1u << pair)) continue;
        context->x[19 + 2 * pair] = *--place;
        context->x[20 + 2 * pair] = *--place;
    }
    for (unsigned pair = 0; pair < 4; pair++) {
        if (!(encoding & 0x100u << pair)) continue;
        context->d[2 * pair] = *--place;
        context->d[2 * pair + 1] = *--place;
    }
}

// ---- DWARF ----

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

#define READ(type, at)                                                                             \
    ({                                                                                             \
        type value;                                                                                \
        memcpy(&value, *(at), sizeof value);                                                       \
        *(at) += sizeof value;                                                                     \
        value;                                                                                     \
    })

// A pointer in one of DWARF's encodings. The low digit is the format.
static uint64_t read_pointer(const uint8_t **at, uint8_t encoding) {
    if (encoding == 0xff) return 0;
    uint64_t place = (uint64_t)*at, value;
    switch (encoding & 0x0f) {
    case 0x1: value = read_unsigned(at); break;
    case 0x2: value = READ(uint16_t, at); break;
    case 0x3: value = READ(uint32_t, at); break;
    case 0x9: value = (uint64_t)read_signed(at); break;
    case 0xa: value = (uint64_t)(int64_t)READ(int16_t, at); break;
    case 0xb: value = (uint64_t)(int64_t)READ(int32_t, at); break;
    default: value = READ(uint64_t, at); break;
    }
    if (!value) return 0;
    if ((encoding & 0x70) == 0x10) value += place; // relative to itself
    return encoding & 0x80 ? *(uint64_t *)value : value;
}

struct cie {
    uint64_t code_factor;
    int64_t data_factor;
    uint8_t pointer_encoding, tables_encoding;
    uint64_t personality;
    const uint8_t *program, *end;
};

static int read_cie(struct cie *cie, const uint8_t *at) {
    *cie = (struct cie){.tables_encoding = 0xff};
    uint32_t size = READ(uint32_t, &at);
    cie->end = at + size;
    at += 5; // its number and the version
    const char *augmentation = (const char *)at;
    at += strlen(augmentation) + 1;
    cie->code_factor = read_unsigned(&at);
    cie->data_factor = read_signed(&at);
    read_unsigned(&at); // the register with the return address
    if (*augmentation == 'z') {
        uint64_t extra = read_unsigned(&at);
        cie->program = at + extra;
        for (augmentation++; *augmentation; augmentation++) {
            if (*augmentation == 'P') {
                uint8_t encoding = *at++;
                cie->personality = read_pointer(&at, encoding);
            } else if (*augmentation == 'L') {
                cie->tables_encoding = *at++;
            } else if (*augmentation == 'R') {
                cie->pointer_encoding = *at++;
            } else {
                break;
            }
        }
        return 1;
    }
    cie->program = at;
    return *augmentation == 0;
}

// Read an FDE, which has the start, size and program of one function. Returns
// its program, or NULL.
static const uint8_t *open_fde(const uint8_t *fde, struct cie *cie, uint64_t *start,
                               uint64_t *tables, const uint8_t **end) {
    const uint8_t *at = fde;
    uint32_t size = READ(uint32_t, &at);
    *end = at + size;
    const uint8_t *place = at;
    uint32_t distance = READ(uint32_t, &at);
    if (!distance || !read_cie(cie, place - distance)) return NULL;
    *start = read_pointer(&at, cie->pointer_encoding);
    read_pointer(&at, cie->pointer_encoding & 0x0f); // its size
    *tables = 0;
    uint64_t extra = read_unsigned(&at);
    const uint8_t *program = at + extra;
    if (extra) *tables = read_pointer(&at, cie->tables_encoding);
    return program;
}

static int read_fde(struct function *function, const uint8_t *fde) {
    struct cie cie;
    const uint8_t *end;
    if (!open_fde(fde, &cie, &function->start, &function->tables, &end)) return 0;
    function->personality = cie.personality;
    function->fde = fde;
    return 1;
}

// Where the registers of the caller are, at one place of a function.
struct rules {
    uint64_t base_register;
    int64_t base_offset;
    struct {
        enum { UNCHANGED, AT_OFFSET, IN_REGISTER } kind;
        int64_t value;
    } registers[REGISTER_COUNT];
};

// Run a program up to `target`. Returns 0 for something it does not know.
static int run_program(const uint8_t *at, const uint8_t *end, const struct cie *cie,
                       uint64_t place, uint64_t target, struct rules *rules,
                       const struct rules *initial) {
    struct rules saved[4];
    unsigned saved_count = 0;
    while (at < end && place <= target) {
        uint8_t code = *at++;
        uint64_t number = code & 0x3f, offset;
        switch (code >> 6) {
        case 1: place += number * cie->code_factor; continue;
        case 2:
            offset = read_unsigned(&at);
            goto at_offset;
        case 3: goto restore;
        }
        switch (code) {
        case 0x00: continue; // nop
        case 0x02: place += READ(uint8_t, &at) * cie->code_factor; continue;
        case 0x03: place += READ(uint16_t, &at) * cie->code_factor; continue;
        case 0x04: place += READ(uint32_t, &at) * cie->code_factor; continue;
        case 0x05: // offset_extended
            number = read_unsigned(&at);
            offset = read_unsigned(&at);
            goto at_offset;
        case 0x11: // offset_extended_sf
            number = read_unsigned(&at);
            offset = (uint64_t)read_signed(&at);
            goto at_offset;
        case 0x06: // restore_extended
            number = read_unsigned(&at);
            goto restore;
        case 0x07: // undefined
        case 0x08: // same_value
            number = read_unsigned(&at);
            if (number < REGISTER_COUNT) rules->registers[number].kind = UNCHANGED;
            continue;
        case 0x09: // register
            number = read_unsigned(&at);
            offset = read_unsigned(&at);
            if (number >= REGISTER_COUNT || offset > SP) return 0;
            rules->registers[number].kind = IN_REGISTER;
            rules->registers[number].value = (int64_t)offset;
            continue;
        case 0x0a: // remember_state
            if (saved_count == 4) return 0;
            saved[saved_count++] = *rules;
            continue;
        case 0x0b: // restore_state
            if (!saved_count) return 0;
            *rules = saved[--saved_count];
            continue;
        case 0x0c: // def_cfa
            rules->base_register = read_unsigned(&at);
            rules->base_offset = (int64_t)read_unsigned(&at);
            continue;
        case 0x12: // def_cfa_sf
            rules->base_register = read_unsigned(&at);
            rules->base_offset = read_signed(&at) * cie->data_factor;
            continue;
        case 0x0d: rules->base_register = read_unsigned(&at); continue;
        case 0x0e: rules->base_offset = (int64_t)read_unsigned(&at); continue;
        case 0x13: rules->base_offset = read_signed(&at) * cie->data_factor; continue;
        case 0x2e: read_unsigned(&at); continue; // the size of pushed arguments
        default: return 0; // expressions, which no compiler uses for ARM64 macOS
        }
    at_offset:
        if (number >= REGISTER_COUNT) return 0;
        rules->registers[number].kind = AT_OFFSET;
        rules->registers[number].value = (int64_t)offset * cie->data_factor;
        continue;
    restore:
        if (number >= REGISTER_COUNT || !initial) return 0;
        rules->registers[number] = initial->registers[number];
    }
    return 1;
}

static int step_dwarf(struct context *context) {
    struct cie cie;
    uint64_t start, tables;
    const uint8_t *end;
    const uint8_t *program = open_fde(context->function.fde, &cie, &start, &tables, &end);
    struct rules rules = {.base_register = SP}, initial;
    if (!program || !run_program(cie.program, cie.end, &cie, 0, 0, &rules, NULL)) return 0;
    initial = rules;
    // The call is before the address where the function goes on.
    if (!run_program(program, end, &cie, start, context->pc - 1, &rules, &initial)) return 0;
    if (rules.base_register > SP) return 0;

    struct context old = *context;
    uint64_t base = old.x[rules.base_register] + (uint64_t)rules.base_offset;
    context->x[SP] = base;
    for (unsigned number = 0; number < REGISTER_COUNT; number++) {
        if (rules.registers[number].kind == UNCHANGED) continue;
        int64_t value = rules.registers[number].value;
        uint64_t loaded = rules.registers[number].kind == AT_OFFSET
                              ? *(uint64_t *)(base + (uint64_t)value)
                              : old.x[value];
        if (number <= SP) {
            context->x[number] = loaded;
        } else if (number >= FIRST_D && number <= LAST_D) {
            context->d[number - FIRST_D] = loaded;
        }
    }
    context->pc = context->x[LR];
    return 1;
}

// ---- Walking ----

// Find the function that `pc` returns to. Returns 0 at the end of the stack,
// where `main` returns to the start of `exit`.
static int find_frame(struct context *context) {
    return context->pc && context->pc != (uint64_t)exit && find_function(context->pc - 1, &context->function);
}

// Go from a function to its caller, as if it returned.
static int step(struct context *context) {
    uint32_t encoding = context->function.encoding;
    uint64_t *x = context->x;
    switch (encoding & MODE_MASK) {
    case MODE_FRAME: {
        const uint64_t *frame = (const uint64_t *)x[FP];
        load_pairs(context, encoding, frame);
        x[SP] = (uint64_t)(frame + 2);
        x[LR] = frame[1];
        x[FP] = frame[0];
        break;
    }
    case MODE_FRAMELESS:
        x[SP] += (uint64_t)(encoding >> 12 & 0xfff) * 16;
        load_pairs(context, encoding, (const uint64_t *)x[SP]);
        break;
    case MODE_DWARF: return step_dwarf(context);
    default: return 0;
    }
    context->pc = x[LR];
    return 1;
}

static int ask(int actions, struct exception *exception, struct context *context) {
    personality_function *personality = (personality_function *)context->function.personality;
    if (!personality) return CONTINUE_UNWIND;
    return personality(1, actions, exception->class, exception, context);
}

// Continue at `pc` with these registers.
__attribute__((naked)) static NORETURN void install(const struct context *context) {
    __asm__("ldp d8, d9, [x0, #256]\n\t"
            "ldp d10, d11, [x0, #272]\n\t"
            "ldp d12, d13, [x0, #288]\n\t"
            "ldp d14, d15, [x0, #304]\n\t"
            "ldr x17, [x0, #248]\n\t" // sp
            "ldr x16, [x0, #320]\n\t" // pc
            "ldp x2, x3, [x0, #16]\n\t"
            "ldp x19, x20, [x0, #152]\n\t"
            "ldp x21, x22, [x0, #168]\n\t"
            "ldp x23, x24, [x0, #184]\n\t"
            "ldp x25, x26, [x0, #200]\n\t"
            "ldp x27, x28, [x0, #216]\n\t"
            "ldp x29, x30, [x0, #232]\n\t"
            "ldp x0, x1, [x0]\n\t"
            "mov sp, x17\n\t"
            "br x16");
}
_Static_assert(offsetof(struct context, d) == 256 && offsetof(struct context, pc) == 320,
               "as in install and CAPTURE");

// Run cleanup code until the frame that catches the exception. Each piece ends
// with a call of _Unwind_Resume.
static int clean_up(struct exception *exception, struct context *context) {
    while (find_frame(context)) {
        int is_handler = context->x[SP] == exception->handler;
        int result = ask(CLEANUP_PHASE | (is_handler ? HANDLER_FRAME : 0), exception, context);
        if (result == INSTALL_CONTEXT) install(context);
        if (result != CONTINUE_UNWIND || is_handler) return FATAL_IN_SECOND_PHASE;
        if (!step(context)) return FATAL_IN_SECOND_PHASE;
    }
    return END_OF_STACK;
}

// A naked function that calls `function` with its own argument and a context
// that describes its caller.
#define CAPTURE(function)                                                                          \
    __asm__("sub sp, sp, #400\n\t"                                                                 \
            "stp x19, x20, [sp, #152]\n\t"                                                         \
            "stp x21, x22, [sp, #168]\n\t"                                                         \
            "stp x23, x24, [sp, #184]\n\t"                                                         \
            "stp x25, x26, [sp, #200]\n\t"                                                         \
            "stp x27, x28, [sp, #216]\n\t"                                                         \
            "stp x29, x30, [sp, #232]\n\t"                                                         \
            "add x9, sp, #400\n\t"                                                                 \
            "str x9, [sp, #248]\n\t"                                                               \
            "stp d8, d9, [sp, #256]\n\t"                                                           \
            "stp d10, d11, [sp, #272]\n\t"                                                         \
            "stp d12, d13, [sp, #288]\n\t"                                                         \
            "stp d14, d15, [sp, #304]\n\t"                                                         \
            "str x30, [sp, #320]\n\t"                                                              \
            "str x30, [sp, #384]\n\t" /* the walk changes the context */                           \
            "mov x2, sp\n\t"                                                                       \
            "bl " function "\n\t"                                                                  \
            "ldr x30, [sp, #384]\n\t"                                                              \
            "add sp, sp, #400\n\t"                                                                 \
            "ret")
_Static_assert(sizeof(struct context) <= 384, "as in CAPTURE");

__attribute__((used)) static int throw_from(struct exception *exception, void *unused,
                                            struct context *context) __asm__("_idunn_throw_from");
static int throw_from(struct exception *exception, void *unused, struct context *context) {
    (void)unused;
    // First find who catches it, so that nothing is lost if nobody does.
    struct context search = *context;
    for (;;) {
        if (!find_frame(&search)) return END_OF_STACK;
        int result = ask(SEARCH_PHASE, exception, &search);
        if (result == HANDLER_FOUND) break;
        if (result != CONTINUE_UNWIND) return FATAL_IN_FIRST_PHASE;
        if (!step(&search)) return END_OF_STACK;
    }
    exception->stop = 0;
    exception->handler = search.x[SP];
    return clean_up(exception, context);
}

// Returns only if nobody catches the exception.
EXPORT __attribute__((naked)) int _Unwind_RaiseException(struct exception *exception) {
    CAPTURE("_idunn_throw_from");
}
EXPORT __attribute__((naked)) int _Unwind_Resume_or_Rethrow(struct exception *exception) {
    CAPTURE("_idunn_throw_from");
}

__attribute__((used)) static void resume_from(struct exception *exception, void *unused,
                                              struct context *context) __asm__("_idunn_resume_from");
static void resume_from(struct exception *exception, void *unused, struct context *context) {
    (void)unused;
    clean_up(exception, context);
    abort();
}
EXPORT __attribute__((naked)) void _Unwind_Resume(struct exception *exception) {
    CAPTURE("_idunn_resume_from");
}

EXPORT void _Unwind_DeleteException(struct exception *exception) {
    if (exception->cleanup) exception->cleanup(FOREIGN_EXCEPTION, exception);
}

typedef int trace_function(struct context *context, void *argument);
__attribute__((used)) static int trace_from(trace_function *function, void *argument,
                                            struct context *context) __asm__("_idunn_trace_from");
static int trace_from(trace_function *function, void *argument, struct context *context) {
    while (find_frame(context)) {
        if (function(context, argument)) return FATAL_IN_FIRST_PHASE;
        if (!step(context)) break;
    }
    return END_OF_STACK;
}
EXPORT __attribute__((naked)) int _Unwind_Backtrace(trace_function *function, void *argument) {
    CAPTURE("_idunn_trace_from");
}

// ---- For personality functions ----

EXPORT uint64_t _Unwind_GetGR(struct context *context, int number) {
    return number >= 0 && number <= SP ? context->x[number] : 0;
}
EXPORT void _Unwind_SetGR(struct context *context, int number, uint64_t value) {
    if (number >= 0 && number <= SP) context->x[number] = value;
}
EXPORT uint64_t _Unwind_GetIP(struct context *context) { return context->pc; }
EXPORT uint64_t _Unwind_GetIPInfo(struct context *context, int *is_before) {
    *is_before = 0;
    return context->pc;
}
EXPORT void _Unwind_SetIP(struct context *context, uint64_t value) { context->pc = value; }
EXPORT uint64_t _Unwind_GetCFA(struct context *context) { return context->x[SP]; }
EXPORT uint64_t _Unwind_GetRegionStart(struct context *context) { return context->function.start; }
EXPORT uint64_t _Unwind_GetLanguageSpecificData(struct context *context) {
    return context->function.tables;
}
EXPORT uint64_t _Unwind_GetTextRelBase(struct context *context) {
    return (uint64_t)context->function.image;
}
EXPORT uint64_t _Unwind_GetDataRelBase(struct context *context) {
    (void)context;
    return 0;
}
EXPORT void *_Unwind_FindEnclosingFunction(void *address) {
    struct function function;
    return find_function((uint64_t)address, &function) ? (void *)function.start : NULL;
}
