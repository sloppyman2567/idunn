// The messages of os_log. Nothing on this computer collects them. As on macOS they
// appear on the error output if OS_ACTIVITY_DT_MODE is set, and OS_ACTIVITY_MODE adds
// those of the levels "info" and "debug" (LLDB's PlatformDarwin.cpp and
// StructuredDataDarwinLog.cpp).
#include "Dispatch.h"

struct log {
    struct object object;
    char *subsystem, *category;
};
#define FOREVER {log_class, STATIC_OBJECT, LOG, NULL, NULL, NULL}
EXPORT struct log _os_log_default = {.object = FOREVER}, _os_log_disabled = {.object = FOREVER};

EXPORT struct log *os_log_create(const char *subsystem, const char *category) {
    struct log *log = new_object(LOG, sizeof *log);
    log->subsystem = strdup(subsystem ? subsystem : "");
    log->category = strdup(category ? category : "");
    if (!log->subsystem || !log->category) abort();
    return log;
}
void dispose_log(void *pointer) {
    struct log *log = pointer;
    free(log->subsystem);
    free(log->category);
}

enum { INFO = 1, DEBUG = 2 }; // xnu os/log.h; the others are more important
EXPORT _Bool os_log_type_enabled(struct log *log, uint8_t type) {
    enum { KNOWN = 1, IS_SHOWN = 2, HAS_INFO = 4, HAS_DEBUG = 8 };
    static int known_levels;
    int levels = __atomic_load_n(&known_levels, __ATOMIC_RELAXED);
    if (!levels) {
        const char *mode = getenv("OS_ACTIVITY_MODE");
        levels = KNOWN;
        if (getenv("OS_ACTIVITY_DT_MODE")) levels |= IS_SHOWN;
        if (mode && !strcmp(mode, "debug")) levels |= HAS_INFO | HAS_DEBUG;
        if (mode && !strcmp(mode, "info")) levels |= HAS_INFO;
        __atomic_store_n(&known_levels, levels, __ATOMIC_RELAXED);
    }
    if (!log || log == &_os_log_disabled || !(levels & IS_SHOWN)) return 0;
    if (type == INFO) return (levels & HAS_INFO) != 0;
    return type != DEBUG || levels & HAS_DEBUG;
}

// ---- Text ----

struct line {
    struct sink sink;
    char *text;
    size_t size, room;
};
static void write_line(struct sink *base, const char *text, size_t size) {
    struct line *line = (struct line *)base;
    if (size > line->room - line->size) {
        line->room = (line->size + size) * 2;
        line->text = realloc(line->text, line->room);
        if (!line->text) abort();
    }
    memcpy(line->text + line->size, text, size);
    line->size += size;
}
static void add(void *line, const char *pattern, ...) {
    va_list arguments;
    va_start(arguments, pattern);
    format(line, pattern, arguments);
    va_end(arguments);
}
static void add_text(void *line, const char *text) { add(line, "%s", text); }

// ---- Values ----

// The compiler packs the values: a summary and the number of items, and then for each
// one its kind and privacy, its size and its bytes (Clang's AST/OSLog.h).
enum item_kind { SCALAR, COUNT, STRING, BYTES, OBJECT, WIDE_STRING, ERROR, MASK };
struct item {
    enum item_kind kind;
    uint8_t size;
    const uint8_t *bytes;
};
struct items {
    const uint8_t *next, *end;
};
static _Bool next_item(struct items *items, struct item *item) {
    if (items->end - items->next < 2) return 0;
    *item = (struct item){items->next[0] >> 4, items->next[1], items->next + 2};
    if (items->end - item->bytes < item->size) return 0;
    items->next = item->bytes + item->size;
    return 1;
}
// The first `size` bytes as a number.
static uint64_t whole(const struct item *item, size_t size) {
    uint64_t value = 0;
    if (size > item->size) size = item->size;
    memcpy(&value, item->bytes, size < sizeof value ? size : sizeof value);
    return value;
}
static int64_t with_sign(const struct item *item, size_t size) {
    if (size > item->size) size = item->size;
    int unused = size && size < 8 ? 64 - 8 * (int)size : 0;
    return (int64_t)(whole(item, size) << unused) >> unused;
}

// As UTF-8.
static void add_wide(struct line *line, const uint32_t *text, int limit) {
    for (; limit && *text; text++, limit--) {
        int more = *text < 0x80 ? 0 : *text < 0x800 ? 1 : *text < 0x10000 ? 2 : 3;
        static const uint8_t first[] = {0, 0xc0, 0xe0, 0xf0};
        char bytes[4] = {(char)(first[more] | *text >> 6 * more)};
        for (int i = 1; i <= more; i++) bytes[i] = (char)(0x80 | (*text >> 6 * (more - i) & 0x3f));
        if (*text < 0x110000) write_line(&line->sink, bytes, (size_t)more + 1);
    }
}

// Adds the value for the conversion after a "%". Returns where the text goes on.
static const char *add_value(struct line *line, const char *pattern, struct items *items, int error) {
    const char *start = pattern;
    if (*pattern == '{') { // privacy, which matters only for what is kept, and meanings
        while (*pattern && *pattern != '}') pattern++;
        if (*pattern) pattern++;
    }
    char spec[24] = "%";
    size_t length = 1;
    for (; *pattern && strchr("-+ #0'", *pattern); pattern++) {
        if (length < 12 && *pattern != '\'') spec[length++] = *pattern;
    }
    int width = 0, precision = -1, shorts = 0;
    _Bool needs_width = *pattern == '*', needs_precision = 0;
    if (needs_width) pattern++;
    for (; isdigit(*pattern); pattern++) width = width < 10000 ? width * 10 + *pattern - '0' : width;
    if (*pattern == '.') {
        precision = 0;
        needs_precision = *++pattern == '*';
        if (needs_precision) pattern++;
        for (; isdigit(*pattern); pattern++) precision = precision < 10000 ? precision * 10 + *pattern - '0' : precision;
    }
    for (; *pattern && strchr("hlqjztL", *pattern); pattern++) shorts += *pattern == 'h';
    char conversion = *pattern;
    if (!conversion || !strchr("dioDOUuxXcCaAeEfFgGpsS@Pm", conversion)) {
        add_text(line, "%");
        return start;
    }
    pattern++;

    struct item item;
    for (;;) {
        if (!next_item(items, &item)) {
            add_text(line, "<missing>");
            return pattern;
        }
        if (item.kind == COUNT) precision = (int)whole(&item, 4);
        else if (item.kind == SCALAR && needs_width) width = (int)whole(&item, 4), needs_width = 0;
        else if (item.kind == SCALAR && needs_precision) precision = (int)whole(&item, 4), needs_precision = 0;
        else if (item.kind != MASK) break;
    }
    size_t size = shorts ? shorts > 1 ? 1 : 2 : 8;
    void *pointer = (void *)whole(&item, 8);
    memcpy(spec + length, "*.*", 4);
    length += 3;
    switch (conversion) {
    case 'D':
    case 'd':
    case 'i':
        memcpy(spec + length, "lld", 4);
        add(line, spec, width, precision, with_sign(&item, size));
        break;
    case 'O':
    case 'U':
        conversion = (char)tolower(conversion);
        // fall through
    case 'o':
    case 'u':
    case 'x':
    case 'X':
        memcpy(spec + length, (char[]){'l', 'l', conversion, 0}, 4);
        add(line, spec, width, precision, whole(&item, size));
        break;
    case 'c':
    case 'C': {
        uint32_t text[] = {(uint32_t)whole(&item, conversion == 'c' ? 1 : 4), 0};
        add_wide(line, text, 1);
        break;
    }
    case 'p': add(line, "0x%llx", whole(&item, 8)); break;
    case 's':
        memcpy(spec + length, "s", 2);
        add(line, spec, width, precision, pointer);
        break;
    case 'S':
        if (pointer) add_wide(line, pointer, precision);
        else add_text(line, "(null)");
        break;
    case '@': describe_object(pointer, add_text, line); break;
    case 'P':
        for (int i = 0; pointer && i < precision; i++) add(line, "%02x", ((const uint8_t *)pointer)[i]);
        break;
    case 'm': add_text(line, strerror(item.size ? (int)whole(&item, 4) : error)); break;
    default: {
        double value = 0;
        if (item.size == sizeof value) memcpy(&value, item.bytes, sizeof value);
        memcpy(spec + length, (char[]){conversion, 0}, 2);
        add(line, spec, width, precision, value);
    }
    }
    return pattern;
}

EXPORT void _os_log_impl(void *image, struct log *log, uint8_t type, const char *pattern, const uint8_t *values, uint32_t size) {
    (void)image;
    if (!os_log_type_enabled(log, type)) return;
    int error = errno;
    struct line line = {.sink.write = write_line};
    // Like NSLog.
    char date[32];
    long now = time(NULL);
    struct tm utc;
    strftime(date, sizeof date, "%F %T", gmtime_r(&now, &utc));
    add(&line, "%s %s[%d] ", date, getprogname(), getpid());
    if (log->subsystem) add(&line, "[%s:%s] ", log->subsystem, log->category);
    struct items items = {values + 2, values + (size < 2 ? 2 : size)};
    while (*pattern) {
        const char *percent = strchr(pattern, '%');
        size_t plain = percent ? (size_t)(percent - pattern) : strlen(pattern);
        write_line(&line.sink, pattern, plain);
        pattern += plain;
        if (!percent) break;
        if (pattern[1] == '%') {
            write_line(&line.sink, "%", 1);
            pattern += 2;
        } else {
            pattern = add_value(&line, pattern + 1, &items, error);
        }
    }
    write_line(&line.sink, "\n", 1);
    for (size_t done = 0; done < line.size;) {
        ssize_t written = write(2, line.text + done, line.size - done);
        if (written <= 0 && errno != EINTR) break;
        if (written > 0) done += (size_t)written;
    }
    free(line.text);
    errno = error;
}
// The macros of os/log.h call these for their levels.
#define SAME_FOR(level)                                                                                                \
    EXPORT void _os_log_##level##_impl(void *image, struct log *log, uint8_t type, const char *pattern,                \
                                       const uint8_t *values, uint32_t size) {                                         \
        _os_log_impl(image, log, type, pattern, values, size);                                                         \
    }
SAME_FOR(debug)
SAME_FOR(error)
SAME_FOR(fault)
