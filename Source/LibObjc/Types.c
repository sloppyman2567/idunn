// The text that describes a method's types, such as "v24@0:8@16": the result,
// the size of the arguments, and each argument with its offset.
#include "Runtime.h"

static const char *skip_group(const char *at, char open, char close) {
    int depth = 0;
    BOOL quoted = 0;
    for (; *at; at++) {
        if (*at == '"') quoted = !quoted;
        if (quoted) continue;
        if (*at == open) depth++;
        if (*at == close && --depth == 0) return at + 1;
    }
    return at;
}

static const char *skip_type(const char *at) {
    while (*at && strchr("rnNoORVAj^+", *at)) at++; // qualifiers and pointers
    switch (*at) {
    case 0: return at;
    case '@':
        at++;
        if (*at == '?') { // a block, maybe with its own types
            at++;
            return *at == '<' ? skip_group(at, '<', '>') : at;
        }
        if (*at != '"') return at;
        at = strchr(at + 1, '"');
        return at ? at + 1 : "";
    case '{': return skip_group(at, '{', '}');
    case '(': return skip_group(at, '(', ')');
    case '[': return skip_group(at, '[', ']');
    case 'b':
        for (at++; isdigit(*at);) at++;
        return at;
    default: return at + 1;
    }
}

static const char *skip_offset(const char *at) {
    if (*at == '-' || *at == '+') at++;
    while (isdigit(*at)) at++;
    return at;
}

// Where the type with this number is; 0 is the result.
static const char *find_type(const char *types, unsigned index, size_t *size) {
    const char *at = types ? types : "";
    for (; *at; index--) {
        const char *end = skip_type(at);
        if (index == 0) {
            *size = (size_t)(end - at);
            return at;
        }
        at = skip_offset(end);
    }
    *size = 0;
    return NULL;
}

EXPORT unsigned method_getNumberOfArguments(Method method) {
    if (!method) return 0;
    unsigned count = 0;
    size_t size;
    while (find_type(method->types, count + 1, &size)) count++;
    return count;
}

static char *copy_type(Method method, unsigned index) {
    size_t size;
    const char *type = method ? find_type(method->types, index, &size) : NULL;
    if (!type) return NULL;
    char *copy = allocate(size + 1);
    return memcpy(copy, type, size);
}
EXPORT char *method_copyReturnType(Method method) { return copy_type(method, 0); }
EXPORT char *method_copyArgumentType(Method method, unsigned index) {
    return index < UINT_MAX ? copy_type(method, index + 1) : NULL;
}

// Filled up with zeros, like strncpy.
static void get_type(Method method, unsigned index, char *text, size_t room) {
    if (!text || !room) return;
    size_t size;
    const char *type = method ? find_type(method->types, index, &size) : NULL;
    if (!type) size = 0;
    if (size > room) size = room;
    if (size) memcpy(text, type, size);
    memset(text + size, 0, room - size);
}
EXPORT void method_getReturnType(Method method, char *text, size_t room) {
    get_type(method, 0, text, room);
}
EXPORT void method_getArgumentType(Method method, unsigned index, char *text, size_t room) {
    get_type(method, index + 1, text, room);
}
