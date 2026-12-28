// Character classes of the C locale. The macOS headers read the table below
// directly, so its layout and the class bits are the ones in runetype.h.
#include "LibSystem.h"

enum {
    ALPHA = 0x100,
    CONTROL = 0x200,
    DIGIT = 0x400,
    GRAPH = 0x800,
    LOWER = 0x1000,
    PUNCT = 0x2000,
    SPACE = 0x4000,
    UPPER = 0x8000,
    HEX = 0x10000,
    BLANK = 0x20000,
    PRINT = 0x40000,
    WIDTH_1 = 0x40000000,
};

struct rune_locale {
    char magic[8];
    char encoding[32];
    void *functions[2];
    int invalid;
    uint32_t types[256];
    int lower[256];
    int upper[256];
    struct {
        int count;
        void *ranges;
    } extensions[3];
    void *variable;
    int variable_size;
    int class_count;
    void *classes;
};

EXPORT struct rune_locale _DefaultRuneLocale = {.magic = {'R', 'u', 'n', 'e', 'M', 'a', 'g', 'A'}, .encoding = "NONE"};
EXPORT struct rune_locale *_CurrentRuneLocale = &_DefaultRuneLocale;

static int between(int c, int first, int last) { return c >= first && c <= last; }

static uint32_t classify(int c) {
    if (c >= 128) return 0;
    if (c == 127) return CONTROL;
    if (c == '\t') return CONTROL | SPACE | BLANK;
    if (between(c, '\n', '\r')) return CONTROL | SPACE;
    if (c < ' ') return CONTROL;
    if (c == ' ') return SPACE | BLANK | PRINT | WIDTH_1;
    uint32_t type = GRAPH | PRINT | WIDTH_1;
    // The low bits hold the value of a digit.
    if (between(c, '0', '9')) return type | DIGIT | HEX | (uint32_t)(c - '0');
    int letter = c | 0x20;
    if (!between(letter, 'a', 'z')) return type | PUNCT;
    type |= ALPHA | (c == letter ? LOWER : UPPER);
    return letter <= 'f' ? type | HEX | (uint32_t)(letter - 'a' + 10) : type;
}

void fill_rune_table(void) {
    for (int c = 0; c < 256; c++) {
        _DefaultRuneLocale.types[c] = classify(c);
        _DefaultRuneLocale.lower[c] = between(c, 'A', 'Z') ? c + 32 : c;
        _DefaultRuneLocale.upper[c] = between(c, 'a', 'z') ? c - 32 : c;
    }
}

EXPORT int __maskrune(int c, unsigned long classes) {
    return between(c, 0, 255) ? (int)(_DefaultRuneLocale.types[c] & (uint32_t)classes) : 0;
}
EXPORT int __tolower(int c) { return between(c, 0, 255) ? _DefaultRuneLocale.lower[c] : c; }
EXPORT int __toupper(int c) { return between(c, 0, 255) ? _DefaultRuneLocale.upper[c] : c; }
EXPORT int ___tolower(int c) { return __tolower(c); }
EXPORT int ___toupper(int c) { return __toupper(c); }
EXPORT int tolower(int c) { return __tolower(c); }
EXPORT int toupper(int c) { return __toupper(c); }

#define CLASS(name, classes)                                                                       \
    EXPORT int name(int c) { return __maskrune(c, classes) != 0; }
CLASS(isalnum, ALPHA | DIGIT)
CLASS(isalpha, ALPHA)
CLASS(isblank, BLANK)
CLASS(iscntrl, CONTROL)
CLASS(isdigit, DIGIT)
CLASS(isgraph, GRAPH)
CLASS(islower, LOWER)
CLASS(isprint, PRINT)
CLASS(ispunct, PUNCT)
CLASS(isspace, SPACE)
CLASS(isupper, UPPER)
CLASS(isxdigit, HEX)
EXPORT int isascii(int c) { return between(c, 0, 127); }
EXPORT int toascii(int c) { return c & 127; }

// The number of a class is its bits in the table, as on macOS.
EXPORT unsigned wctype(const char *name) {
    static const struct {
        const char *name;
        unsigned classes;
    } all[] = {{"alnum", ALPHA | DIGIT}, {"alpha", ALPHA}, {"blank", BLANK}, {"cntrl", CONTROL},
               {"digit", DIGIT}, {"graph", GRAPH}, {"lower", LOWER}, {"print", PRINT},
               {"punct", PUNCT}, {"space", SPACE}, {"upper", UPPER}, {"xdigit", HEX}};
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
        if (strcmp(name, all[i].name) == 0) return all[i].classes;
    }
    return 0;
}
EXPORT int iswctype(int c, unsigned classes) { return __maskrune(c, classes); }
