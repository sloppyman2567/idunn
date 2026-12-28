// Texts for the terminal that contain a small stack language (terminfo(5)),
// and pauses.
#include "Curses.h"

enum { PARAMETERS = 9, DEPTH = 32, WIDEST = 200 };

struct result {
    char *text;
    size_t size, room;
};
static void add(struct result *result, const char *text, size_t size) {
    if (result->size + size + 1 > result->room) {
        size_t room = (result->size + size + 1) * 2;
        char *larger = realloc(result->text, room);
        if (!larger) return;
        result->text = larger;
        result->room = room;
    }
    memcpy(result->text + result->size, text, size);
    result->size += size;
    result->text[result->size] = 0;
}

// Skip the part of a condition that does not count, up to %; or also %e.
static const char *skip(const char *at, _Bool stop_at_else) {
    int depth = 0;
    while (*at) {
        if (*at++ != '%') continue;
        char c = *at;
        if (!c) break;
        at++;
        if (c == '?') depth++;
        if (c == ';' && depth-- == 0) break;
        if (c == 'e' && !depth && stop_at_else) break;
        if (c == '\'' && *at) at += at[1] ? 2 : 1;
    }
    return at;
}

struct stack {
    long values[DEPTH];
    int count;
};
static void push(struct stack *stack, long value) {
    if (stack->count < DEPTH) stack->values[stack->count++] = value;
}
static long pop(struct stack *stack) { return stack->count ? stack->values[--stack->count] : 0; }

static long calculate(char operation, long left, long right) {
    switch (operation) {
        case '+': return left + right;
        case '-': return left - right;
        case '*': return left * right;
        case '/': return right ? left / right : 0;
        case 'm': return right ? left % right : 0;
        case '&': return left & right;
        case '|': return left | right;
        case '^': return left ^ right;
        case '=': return left == right;
        case '<': return left < right;
        case '>': return left > right;
        case 'A': return left && right;
        default: return left || right; // 'O'
    }
}

// Write a number or a text the way printf does. Returns what follows.
static const char *write_value(struct result *result, const char *at, struct stack *stack) {
    char pattern[24] = "%", text[WIDEST + 24];
    size_t used = 1;
    if (*at == ':') at++; // before a flag that would be an operation
    while (*at && strchr("-+# 0123456789.", *at) && used < 16) pattern[used++] = *at++;
    int width = 0;
    for (size_t i = 1; i < used; i++) {
        width = isdigit(pattern[i]) ? width * 10 + pattern[i] - '0' : 0;
        if (width > WIDEST) return *at ? at + 1 : at;
    }
    if (*at == 's') {
        memcpy(pattern + used, "s", 2);
        const char *value = (const char *)pop(stack);
        if (!value) value = "";
        int size = snprintf(text, sizeof text, pattern, value);
        if (size < (int)sizeof text) {
            add(result, text, (size_t)size);
        } else {
            add(result, value, strlen(value));
        }
    } else if (*at && strchr("doxX", *at)) {
        char end[] = {'l', *at, 0};
        memcpy(pattern + used, end, sizeof end);
        int size = snprintf(text, sizeof text, pattern, pop(stack));
        add(result, text, (size_t)size);
    }
    return *at ? at + 1 : at;
}

static char *expand(const char *text, long parameters[PARAMETERS]) {
    static struct result result;
    static long fixed[26];
    long variables[26] = {0};
    struct stack stack = {.count = 0};
    result.size = 0;
    add(&result, "", 0);
    if (!text) return NULL;
    // A text from termcap has no %p and takes the parameters in order.
    if (!strstr(text, "%p"))
        for (int i = PARAMETERS; i--;) push(&stack, parameters[i]);
    while (*text) {
        const char *next = strchr(text, '%');
        size_t plain = next ? (size_t)(next - text) : strlen(text);
        add(&result, text, plain);
        if (!next || !next[1]) break;
        text = next + 2;
        long value;
        char c = next[1], byte;
        switch (c) {
            case '%': add(&result, "%", 1); break;
            case 'c':
                byte = (char)pop(&stack);
                if (!byte) byte = (char)0x80; // a NUL would end the text
                add(&result, &byte, 1);
                break;
            case 'p':
                if (*text >= '1' && *text <= '9') push(&stack, parameters[*text - '1']);
                if (*text) text++;
                break;
            case 'P':
            case 'g': {
                long *place = *text >= 'a' && *text <= 'z'   ? &variables[*text - 'a']
                              : *text >= 'A' && *text <= 'Z' ? &fixed[*text - 'A']
                                                             : NULL;
                if (place && c == 'P') *place = pop(&stack);
                if (place && c == 'g') push(&stack, *place);
                if (*text) text++;
                break;
            }
            case '\'':
                push(&stack, (unsigned char)*text);
                if (*text) text += text[1] ? 2 : 1;
                break;
            case '{': {
                char *end;
                push(&stack, strtol(text, &end, 10));
                text = *end ? end + 1 : end;
                break;
            }
            case 'l': {
                const char *string = (const char *)pop(&stack);
                push(&stack, string ? (long)strlen(string) : 0);
                break;
            }
            case 'i':
                parameters[0]++;
                parameters[1]++;
                break;
            case '!': push(&stack, !pop(&stack)); break;
            case '~': push(&stack, ~pop(&stack)); break;
            case '?':
            case ';': break;
            case 't':
                if (!pop(&stack)) text = skip(text, 1);
                break;
            case 'e': text = skip(text, 0); break;
            default:
                if (strchr("+-*/m&|^=<>AO", c)) {
                    value = pop(&stack);
                    push(&stack, calculate(c, pop(&stack), value));
                } else {
                    text = write_value(&result, next + 1, &stack);
                }
        }
    }
    return result.text;
}

static char *expand_list(const char *text, va_list arguments) {
    long parameters[PARAMETERS];
    // Those that the caller left out are never used.
    for (int i = 0; i < PARAMETERS; i++) parameters[i] = va_arg(arguments, long);
    return expand(text, parameters);
}
#define WITH_LIST(name)                                                                            \
    API(char *, name)(const char *text, ...) {                                                     \
        va_list arguments;                                                                         \
        va_start(arguments, text);                                                                 \
        char *result = expand_list(text, arguments);                                               \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }
WITH_LIST(tparm)
WITH_LIST(tiparm)
WITH_LIST(tparm_varargs)

// Position in a text from termcap: %d, %2, %3, %., %+c, %i and %r.
API(char *, tgoto)(const char *text, int column, int line) {
    if (!text) return NULL;
    if (strstr(text, "%p")) return tparm(text, (long)line, (long)column);
    static struct result result;
    int values[2] = {line, column}, next = 0;
    result.size = 0;
    add(&result, "", 0);
    for (; *text; text++) {
        if (*text != '%' || !text[1]) {
            add(&result, text, 1);
            continue;
        }
        char number[16], byte = 0;
        int value = values[next & 1];
        switch (*++text) {
            case 'i':
                values[0]++;
                values[1]++;
                continue;
            case 'r':
                value = values[0];
                values[0] = values[1];
                values[1] = value;
                continue;
            case '%': add(&result, "%", 1); continue;
            case '+':
                if (text[1]) byte = *++text;
                // fall through
            case '.':
                byte = (char)(byte + value);
                add(&result, &byte, 1);
                break;
            default: {
                const char *pattern = *text == '2' ? "%02d" : *text == '3' ? "%03d" : "%d";
                add(&result, number, (size_t)snprintf(number, sizeof number, pattern, value));
            }
        }
        next++;
    }
    return result.text;
}

// Write a text through a function of the program. `$<100/>` in it is a pause.
// Pauses that the terminal only needs on a slow line have no slash.
API(int, tputs)(const char *text, int lines, int (*put)(int)) {
    if (!text || text == (char *)-1) return ERR;
    while (*text) {
        if (text[0] == '$' && text[1] == '<' && (isdigit(text[2]) || text[2] == '.')) {
            char *end;
            double time = strtod(text + 2, &end);
            _Bool needed = 0;
            for (; *end == '*' || *end == '/'; end++) {
                if (*end == '*') time *= lines;
                if (*end == '/') needed = 1;
            }
            if (*end == '>') {
                if (needed) {
                    if (screen) flush_output();
                    napms((int)time);
                }
                text = end + 1;
                continue;
            }
        }
        put((unsigned char)*text++);
    }
    return OK;
}
static int put_out(int byte) {
    char c = (char)byte;
    if (screen && !screen->ended) {
        send((char[]){c, 0});
        return byte;
    }
    int putchar(int byte);
    return putchar(byte);
}
API(int, putp)(const char *text) { return tputs(text, 1, put_out); }
API(int, delay_output)(int milliseconds) { return napms(milliseconds); }
