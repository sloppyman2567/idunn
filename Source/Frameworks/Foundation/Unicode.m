// Unicode's normal forms, from the host's ICU (Source/HostRegex.rs), and folding.
#include "Text.h"

enum form { FORM_D, FORM_C, FORM_KD, FORM_KC };
enum { NORMALIZE = 4 };

static NSInteger normalize(enum form form, const unichar *text, NSUInteger length, unichar *out, NSUInteger room) {
    register NSUInteger x0 __asm__("x0") = form;
    register const unichar *x1 __asm__("x1") = text;
    register NSUInteger x2 __asm__("x2") = length;
    register unichar *x3 __asm__("x3") = out;
    register NSUInteger x4 __asm__("x4") = room;
    register NSUInteger x16 __asm__("x16") = NORMALIZE;
    __asm__ volatile("svc #0x54" : "+r"(x0), "+r"(x1) : "r"(x2), "r"(x3), "r"(x4), "r"(x16) : "memory", "cc");
    return (NSInteger)x0;
}

static NSString *in_form(NSString *string, enum form form) {
    NSUInteger length = string.length, room = length + length / 2 + 16;
    unichar *units = idunn_allocate((length + 1) * sizeof *units);
    [string getCharacters:units range:NSMakeRange(0, length)];
    NSUInteger i = 0;
    while (i < length && units[i] < 0x80) i++;
    // ASCII is the same in every form.
    NSString *result = i == length ? [string copy] : nil;
    while (!result) {
        unichar *out = idunn_allocate(room * sizeof *out);
        NSInteger count = normalize(form, units, length, out, room);
        if (count < 0 || (NSUInteger)count <= room) {
            result = count < 0 ? [string copy] : [NSString stringWithCharacters:out length:(NSUInteger)count];
        } else {
            room = (NSUInteger)count;
        }
        free(out);
    }
    free(units);
    return result;
}

// The marks of Unicode's Grapheme_Extend that go on letters of more than one script or
// on Cyrillic ones.
static BOOL is_mark(unichar unit) {
    return (unit >= 0x300 && unit <= 0x36f) || (unit >= 0x483 && unit <= 0x489) || (unit >= 0x1ab0 && unit <= 0x1aff) || (unit >= 0x1dc0 && unit <= 0x1dff) ||
           (unit >= 0x20d0 && unit <= 0x20ff) || (unit >= 0xfe20 && unit <= 0xfe2f);
}

static NSString *without_marks(NSString *string) {
    enum { FIRST_OTHER_LETTER = 0x510 };
    OPEN(in_form(string, FORM_D), text);
    struct units out = {0};
    unichar letter = FIRST_OTHER_LETTER; // a mark without a letter stays
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar unit = idunn_unit(&text, i);
        if (!is_mark(unit)) letter = unit;
        else if (letter < FIRST_OTHER_LETTER) continue;
        idunn_append(&out, unit);
    }
    NSString *result = in_form([NSString stringWithCharacters:out.units length:out.count], FORM_C);
    free(out.units);
    return result;
}

static BOOL has_width(unichar unit) { return unit >= 0xff00 && unit <= 0xffef; }
static NSString *with_usual_width(NSString *string) {
    OPEN(string, text);
    struct units out = {0};
    for (NSUInteger i = 0, end; i < text.length; i = end) {
        BOOL is_wide = has_width(idunn_unit(&text, i));
        for (end = i + 1; end < text.length && has_width(idunn_unit(&text, end)) == is_wide;) end++;
        NSString *part = [string substringWithRange:NSMakeRange(i, end - i)];
        idunn_append_string(&out, is_wide ? in_form(part, FORM_KD) : part);
    }
    NSString *result = [NSString stringWithCharacters:out.units length:out.count];
    free(out.units);
    return result;
}

@implementation NSString (Unicode)
- (NSString *)decomposedStringWithCanonicalMapping {
    return in_form(self, FORM_D);
}
- (NSString *)precomposedStringWithCanonicalMapping {
    return in_form(self, FORM_C);
}
- (NSString *)decomposedStringWithCompatibilityMapping {
    return in_form(self, FORM_KD);
}
- (NSString *)precomposedStringWithCompatibilityMapping {
    return in_form(self, FORM_KC);
}
// As CFString.c of swift-corelibs-foundation: letters below U+0510, which are Latin,
// Greek and Cyrillic, lose their marks, and only U+FF00 to U+FFEF have a width. No
// language has rules of its own here, and one letter stays one: "ß" does not become "ss".
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)options locale:(NSLocale *)locale {
    NSString *string = self;
    if (options & NSWidthInsensitiveSearch) string = with_usual_width(string);
    if (options & NSDiacriticInsensitiveSearch) string = without_marks(string);
    return options & NSCaseInsensitiveSearch ? string.lowercaseString : [string copy];
}
@end
