// Text from a format: %@ and what printf knows. libSystem's snprintf converts
// the numbers.
#include "Text.h"

void idunn_append(struct units *out, unichar unit) {
    if (out->count == out->room) {
        out->room = 2 * out->room + 32;
        out->units = idunn_grow(out->units, out->room * sizeof *out->units);
    }
    out->units[out->count++] = unit;
}

void idunn_append_string(struct units *out, NSString *string) {
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) idunn_append(out, idunn_unit(&text, i));
}

// How an argument is passed.
enum kind { NONE, INT, LONG, DOUBLE, POINTER };
union argument {
    long number;
    double real;
    void *pointer;
};

struct specification {
    char flags[8];
    int width, precision;                   // -1 if there is none
    int width_argument, precision_argument; // -1, or their numbers
    int argument;
    char size; // 'l' for long ones, 'h', 'H' for hh, or 0
    unichar conversion;
};

struct reader {
    const struct text *text;
    NSUInteger at;
    int next; // the number of the next argument without one
};

static unichar peek(const struct reader *reader) {
    return reader->at < reader->text->length ? idunn_unit(reader->text, reader->at) : 0;
}
static int read_number(struct reader *reader) {
    int value = 0;
    for (; peek(reader) >= '0' && peek(reader) <= '9'; reader->at++) {
        if (value < 100000) value = value * 10 + peek(reader) - '0';
    }
    return value;
}
// "3$" chooses the third argument.
static int read_position(struct reader *reader) {
    NSUInteger start = reader->at;
    int number = read_number(reader);
    if (number > 0 && peek(reader) == '$') {
        reader->at++;
        return number - 1;
    }
    reader->at = start;
    return -1;
}
// A number, or a star for one of the arguments.
static int read_size(struct reader *reader, int *argument) {
    if (peek(reader) != '*') return read_number(reader);
    reader->at++;
    *argument = read_position(reader);
    if (*argument < 0) *argument = reader->next++;
    return -1;
}

// Read what follows a '%'.
static struct specification read_specification(struct reader *reader) {
    struct specification result = {.width = -1, .precision = -1, .width_argument = -1,
                                   .precision_argument = -1, .argument = -1};
    int position = read_position(reader);
    for (size_t count = 0; peek(reader) && peek(reader) < 0x80 && strchr("-+ #0'", peek(reader)); reader->at++) {
        if (count < sizeof result.flags - 1) result.flags[count++] = (char)peek(reader);
    }
    if (peek(reader) == '*' || (peek(reader) >= '1' && peek(reader) <= '9')) {
        result.width = read_size(reader, &result.width_argument);
    }
    if (peek(reader) == '.') {
        reader->at++;
        result.precision = read_size(reader, &result.precision_argument);
    }
    for (; peek(reader) && peek(reader) < 0x80 && strchr("hlqLzjt", peek(reader)); reader->at++) {
        char size = (char)peek(reader);
        result.size = size != 'h' ? 'l' : result.size == 'h' ? 'H' : 'h';
    }
    result.conversion = peek(reader);
    if (result.conversion) reader->at++;
    if (result.conversion != '%') result.argument = position >= 0 ? position : reader->next++;
    return result;
}

static enum kind kind_of(const struct specification *specification) {
    unichar c = specification->conversion;
    if (c < 0x80 && c) {
        if (strchr("@sSpn", c)) return POINTER;
        if (strchr("aAeEfFgG", c)) return DOUBLE;
        if (strchr("DOU", c)) return LONG;
        if (strchr("dioxXu", c)) return specification->size == 'l' ? LONG : INT;
        if (strchr("cC", c)) return INT;
    }
    return NONE;
}

static void pad(struct units *out, int count) {
    for (; count > 0; count--) idunn_append(out, ' ');
}

static void put_text(struct units *out, const struct specification *specification, NSString *string) {
    OPEN(string, text);
    NSUInteger length = text.length;
    if (specification->precision >= 0 && length > (NSUInteger)specification->precision) {
        length = (NSUInteger)specification->precision;
    }
    int room = specification->width - (int)length;
    BOOL left = strchr(specification->flags, '-') != NULL;
    if (!left) pad(out, room);
    for (NSUInteger i = 0; i < length; i++) idunn_append(out, idunn_unit(&text, i));
    if (left) pad(out, room);
}

static void put_number(struct units *out, const struct specification *specification,
                       union argument argument) {
    char pattern[24], small[128], *text = small;
    unichar c = specification->conversion;
    BOOL real = strchr("aAeEfFgG", c) != NULL, pointer = c == 'p';
    if (c == 'D' || c == 'U' || c == 'O') c += 32;
    snprintf(pattern, sizeof pattern, "%%%s*.*%s%c", specification->flags,
             real || pointer ? "" : "l", (char)c);
    int width = specification->width < 0 ? 0 : specification->width;
    for (size_t room = sizeof small;;) {
        int size;
        if (real) {
            size = snprintf(text, room, pattern, width, specification->precision, argument.real);
        } else if (pointer) {
            size = snprintf(text, room, pattern, width, specification->precision, argument.pointer);
        } else {
            size = snprintf(text, room, pattern, width, specification->precision, argument.number);
        }
        if (size < 0) break;
        if ((size_t)size < room) {
            for (int i = 0; i < size; i++) idunn_append(out, (unsigned char)text[i]);
            break;
        }
        room = (size_t)size + 1;
        text = idunn_allocate(room);
    }
    if (text != small) free(text);
}

// Make a number as wide as the format says.
static long narrow(const struct specification *specification, long value) {
    BOOL is_signed = strchr("diD", specification->conversion) != NULL;
    switch (specification->size) {
    case 'H': return is_signed ? (signed char)value : (unsigned char)value;
    case 'h': return is_signed ? (short)value : (unsigned short)value;
    case 'l': return value;
    }
    if (strchr("DOU", specification->conversion)) return value;
    return is_signed ? (int)value : (long)(unsigned)value;
}

static void put(struct units *out, struct specification specification, const union argument *arguments) {
    if (specification.width_argument >= 0) {
        specification.width = (int)arguments[specification.width_argument].number;
        if (specification.width < 0) { // means the flag '-'
            specification.width = -specification.width;
            size_t count = strlen(specification.flags);
            if (count < sizeof specification.flags - 1) specification.flags[count] = '-';
        }
    }
    if (specification.precision_argument >= 0) {
        specification.precision = (int)arguments[specification.precision_argument].number;
    }
    if (specification.conversion == '%') {
        idunn_append(out, '%');
        return;
    }
    if (kind_of(&specification) == NONE) return;
    union argument argument = arguments[specification.argument];
    switch (specification.conversion) {
    case '@': {
        id object = (__bridge id)argument.pointer;
        NSString *text = object ? [object description] : @"(null)";
        put_text(out, &specification, text ? text : @"(null)");
        break;
    }
    case 's': {
        const char *text = argument.pointer ? argument.pointer : "(null)";
        size_t size = 0;
        while ((specification.precision < 0 || size < (size_t)specification.precision) && text[size]) size++;
        NSString *string = [[NSString alloc] initWithBytes:text length:size encoding:NSUTF8StringEncoding];
        if (!string) {
            string = [[NSString alloc] initWithBytes:text length:size encoding:NSISOLatin1StringEncoding];
        }
        specification.precision = -1;
        put_text(out, &specification, string);
        break;
    }
    case 'S': {
        const unichar *text = argument.pointer;
        NSUInteger length = 0;
        while (text && (specification.precision < 0 || length < (NSUInteger)specification.precision) && text[length]) length++;
        put_text(out, &specification, text ? [NSString stringWithCharacters:text length:length] : @"(null)");
        break;
    }
    case 'c':
    case 'C': {
        unichar unit = (unichar)argument.number;
        put_text(out, &specification, [NSString stringWithCharacters:&unit length:1]);
        break;
    }
    case 'n': break;
    default:
        argument.number = kind_of(&specification) == DOUBLE || specification.conversion == 'p'
                              ? argument.number
                              : narrow(&specification, argument.number);
        put_number(out, &specification, argument);
    }
}

void idunn_format(struct units *out, NSString *format, va_list list) {
    if (!format) [NSException raise:NSInvalidArgumentException format:@"the format is nil"];
    OPEN(format, text);
    // First find out how each argument is passed, because a format can use
    // them in any order.
    enum { MOST = 128 };
    unsigned char kinds[MOST] = {NONE};
    union argument arguments[MOST] = {0};
    int count = 0;
#define NOTE(index, kind)                                                                          \
    do {                                                                                           \
        int which = index;                                                                         \
        if (which >= MOST) [NSException raise:NSInvalidArgumentException format:@"too many arguments"]; \
        if (which >= 0) kinds[which] = kind;                                                       \
        if (which >= count) count = which + 1;                                                     \
    } while (0)
    struct reader reader = {.text = &text};
    while (reader.at < text.length) {
        if (idunn_unit(&text, reader.at++) != '%') continue;
        struct specification specification = read_specification(&reader);
        NOTE(specification.width_argument, INT);
        NOTE(specification.precision_argument, INT);
        NOTE(specification.argument, kind_of(&specification));
    }
    for (int i = 0; i < count; i++) {
        switch (kinds[i]) {
        case DOUBLE: arguments[i].real = va_arg(list, double); break;
        case INT: arguments[i].number = va_arg(list, int); break;
        case LONG: arguments[i].number = va_arg(list, long); break;
        default: arguments[i].pointer = va_arg(list, void *); break;
        }
    }
    reader = (struct reader){.text = &text};
    while (reader.at < text.length) {
        unichar unit = idunn_unit(&text, reader.at++);
        if (unit != '%') {
            idunn_append(out, unit);
            continue;
        }
        put(out, read_specification(&reader), arguments);
    }
}
