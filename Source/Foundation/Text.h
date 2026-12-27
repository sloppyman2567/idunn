// Direct access to the text of strings, for the files that go through it unit
// by unit. The units are UTF-16, or ASCII in a narrow text.
#pragma once

#include "Foundation.h"

struct text {
    const char *narrow; // one of these two is NULL
    const unichar *wide;
    NSUInteger length;
};
static inline unichar idunn_unit(const struct text *text, NSUInteger index) {
    return text->narrow ? (unsigned char)text->narrow[index] : text->wide[index];
}

@interface NSString (Text)
// Our own classes give their text. Others return NO.
- (BOOL)idunnGetText:(struct text *)text;
@end

// Returns YES if `wide` has to be freed.
BOOL idunn_open_text(NSString *string, struct text *text);
struct open_text {
    unichar *owned;
};
static inline void idunn_close_text(struct open_text *open) { free(open->owned); }

// Declare `name` as the text of a string that does not change meanwhile. The
// string lives until the end of the block.
#define OPEN(string, name)                                                                         \
    __attribute__((objc_precise_lifetime)) NSString *name##_string = string;                       \
    struct text name = {0};                                                                        \
    __attribute__((cleanup(idunn_close_text))) struct open_text name##_open = {NULL};              \
    if (name##_string && idunn_open_text(name##_string, &name)) {                                  \
        name##_open.owned = (unichar *)name.wide;                                                  \
    }

unichar idunn_lower(unichar unit);
unichar idunn_upper(unichar unit);

// Text that grows (Format.m).
struct units {
    unichar *units;
    NSUInteger count, room;
};
void idunn_append(struct units *out, unichar unit);
void idunn_append_string(struct units *out, NSString *string);
void idunn_format(struct units *out, NSString *format, va_list arguments);
