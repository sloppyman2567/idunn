// Characters: how they get into the cells of a window and out of them.
#include "Curses.h"

const struct cell blank = {0, {' '}, 0};

// The terminal takes UTF-8 if the environment says so. A program may leave out
// setlocale, and its text would still be meant as UTF-8.
int is_unicode(void) {
    static int known;
    if (!known) {
        static const char *const names[] = {"LC_ALL", "LC_CTYPE", "LANG"};
        const char *locale = NULL;
        for (int i = 0; i < 3 && !(locale && *locale); i++) locale = getenv(names[i]);
        known = locale && (strcasestr(locale, "UTF-8") || strcasestr(locale, "UTF8")) ? 1 : -1;
    }
    return known > 0;
}

int width_of(int character) {
    static const struct {
        int first, last, columns;
    } others[] = {
#define WIDTH(first, last, columns) {first, last, columns},
#include "Widths.def"
    };
    if (character < 0xa0) return 1;
    int low = 0, high = sizeof others / sizeof *others;
    while (low < high) {
        int middle = (low + high) / 2;
        if (character > others[middle].last) {
            low = middle + 1;
        } else if (character < others[middle].first) {
            high = middle;
        } else {
            return others[middle].columns;
        }
    }
    return 1;
}

// Returns -1 if the bytes are not UTF-8.
int decode(const unsigned char *bytes, int size, int *character) {
    static const int least[] = {0, 0, 0x80, 0x800, 0x10000};
    int length = bytes[0] < 0x80   ? 1
                 : bytes[0] < 0xc2 ? -1
                 : bytes[0] < 0xe0 ? 2
                 : bytes[0] < 0xf0 ? 3
                 : bytes[0] < 0xf5 ? 4
                                   : -1;
    if (length < 0) return -1;
    int value = length == 1 ? bytes[0] : bytes[0] & (0x7f >> length);
    for (int i = 1; i < length; i++) {
        if (i == size) return 0;
        if ((bytes[i] & 0xc0) != 0x80) return -1;
        value = value << 6 | (bytes[i] & 0x3f);
    }
    if (value < least[length] || value > 0x10ffff || (value >= 0xd800 && value < 0xe000)) return -1;
    *character = value;
    return length;
}
int encode(int character, char *bytes) {
    unsigned value = (unsigned)character;
    if (value < 0x80) {
        bytes[0] = (char)value;
        return 1;
    }
    int length = value < 0x800 ? 2 : value < 0x10000 ? 3 : 4;
    for (int i = length - 1; i; i--, value >>= 6) bytes[i] = (char)(0x80 | (value & 0x3f));
    bytes[0] = (char)((0xf00 >> length) | value);
    return length;
}

struct cell from_chtype(chtype character) {
    return (struct cell){character & A_ATTRIBUTES & ~A_COLOR,
                         {(int)(character & A_CHARTEXT)},
                         (int)((character & A_COLOR) >> 8)};
}
chtype to_chtype(const struct cell *cell) {
    int text = cell->text[0];
    return (chtype)(text >= 0 && text < 256 ? text : ' ') | cell->attributes |
           COLOR_PAIR(cell->pair);
}
struct cell from_wide(const struct wide_cell *wide) {
    struct cell cell = {wide->attributes & ~(A_COLOR | A_CHARTEXT), {0},
                        (int)((wide->attributes & A_COLOR) >> 8)};
    memcpy(cell.text, wide->text, sizeof cell.text);
    return cell;
}
struct wide_cell to_wide(const struct cell *cell) {
    struct wide_cell wide = {cell->attributes | COLOR_PAIR(cell->pair), {0}};
    if (cell->text[0] != TAIL) memcpy(wide.text, cell->text, sizeof wide.text);
    return wide;
}

// A character with the attributes of its window and of the background. A plain
// blank shows the background itself.
struct cell render(const WINDOW *window, struct cell cell) {
    const struct cell *background = &window->background;
    if (cell.text[0] == ' ' && !cell.text[1] && !cell.attributes && !cell.pair)
        memcpy(cell.text, background->text, sizeof cell.text);
    if (!cell.pair) cell.pair = window->_color ? window->_color : background->pair;
    cell.attributes |= (window->_attrs & ~A_COLOR) | background->attributes;
    return cell;
}

// Called after every change.
void changed(WINDOW *window) {
    if (window->_immed) wrefresh(window);
    if (window->_sync) wsyncup(window);
}

// To the next line. Returns 0 at the end of a window that does not scroll.
static int next_line(WINDOW *window) {
    if (window->_cury == window->_regbottom) {
        if (!window->_scroll) return 0;
        wscrl(window, 1);
    } else if (window->_cury < window->_maxy) {
        window->_cury++;
    }
    return 1;
}
static int wrap(WINDOW *window) {
    window->_flags |= WRAPPED;
    if (!next_line(window)) {
        window->_curx = window->_maxx;
        return ERR;
    }
    window->_curx = 0;
    return OK;
}

// Put a printable character at the cursor and move on.
int put_cell(WINDOW *window, struct cell cell) {
    int width = width_of(cell.text[0]), y = window->_cury, x = window->_curx;
    if (!width) {
        // It belongs to the character before.
        if (window->_flags & WRAPPED && !x && y) y--, x = window->_maxx + 1;
        if (!x) return OK;
        struct cell *last = &window->_line[y].cells[--x];
        if (last->text[0] == TAIL && x) last--, x--;
        for (int i = 1; i < CELL_CHARACTERS; i++) {
            if (last->text[i]) continue;
            last->text[i] = cell.text[0];
            touch(window, y, x, x);
            break;
        }
        return OK;
    }
    if (width > window->_maxx + 1) return ERR;
    if (x + width > window->_maxx + 1) {
        for (int i = x; i <= window->_maxx; i++) window->_line[y].cells[i] = window->background;
        touch(window, y, x, window->_maxx);
        if (wrap(window) == ERR) return ERR;
        y = window->_cury;
        x = 0;
    }
    window->_flags &= ~WRAPPED;
    cell = render(window, cell);
    struct cell *cells = window->_line[y].cells;
    int last = x + width - 1;
    if (width == 2) {
        cells[last] = cell;
        memset(cells[last].text, 0, sizeof cell.text);
        cells[last].text[0] = TAIL;
    }
    cells[x] = cell;
    mend_wide(cells, window->_maxx + 1, x, last);
    touch(window, y, x, last);
    if (last == window->_maxx) return wrap(window);
    window->_curx = (short)(last + 1);
    return OK;
}

// Each character has its own text, because programs keep them.
EXPORT const char *unctrl(chtype character) {
    static char texts[256][4];
    unsigned char byte = character & A_CHARTEXT;
    char *text = texts[byte], *at = text;
    if (*text) return text;
    if (byte >= 128 && byte < 160) *at++ = '~';
    if (byte < 32 || byte >= 127) {
        if (byte < 128) *at++ = '^';
        if (byte < 160) byte = (byte & 127) ^ 64;
    }
    *at++ = (char)byte;
    *at = 0;
    return text;
}
SECOND_NAME(unctrl)

static int put_control(WINDOW *window, struct cell cell) {
    int x = window->_curx;
    switch (cell.text[0]) {
        case '\t': {
            int next = x + TABSIZE - x % TABSIZE;
            if (next <= window->_maxx || (!window->_scroll && window->_cury == window->_regbottom)) {
                cell.text[0] = ' ';
                for (; x < next && x <= window->_maxx; x++)
                    if (put_cell(window, cell) == ERR) return ERR;
                return OK;
            }
            wclrtoeol(window);
            return wrap(window);
        }
        case '\n':
            wclrtoeol(window);
            if (!next_line(window)) return ERR;
            window->_curx = 0;
            window->_flags &= ~WRAPPED;
            return OK;
        case '\r':
            window->_curx = 0;
            window->_flags &= ~WRAPPED;
            return OK;
        case '\b':
            if (x) window->_curx--;
            window->_flags &= ~WRAPPED;
            return OK;
        default:
            for (const char *at = unctrl((chtype)cell.text[0]); *at; at++) {
                cell.text[0] = *at;
                if (put_cell(window, cell) == ERR) return ERR;
            }
            return OK;
    }
}
static int put_any(WINDOW *window, struct cell cell) {
    int c = cell.text[0];
    _Bool control = (c < 32 || c == 127) && !(cell.attributes & A_ALTCHARSET);
    return control ? put_control(window, cell) : put_cell(window, cell);
}
// One byte of the program's text.
static int put_byte(WINDOW *window, chtype character) {
    struct cell cell = from_chtype(character);
    unsigned char byte = character & A_CHARTEXT;
    if ((byte < 128 && !window->partial_size) || !is_unicode() || cell.attributes & A_ALTCHARSET)
        return put_any(window, cell);
    window->partial[window->partial_size++] = byte;
    int used = decode(window->partial, window->partial_size, &cell.text[0]);
    if (!used) return OK;
    int size = window->partial_size;
    window->partial_size = 0;
    if (used > 0) return put_any(window, cell);
    // Not UTF-8: show the bytes, and take the last one by itself.
    for (int i = 0; i < size; i++) {
        cell.text[0] = i == size - 1 && byte < 128 ? byte : 0xfffd;
        if (put_any(window, cell) == ERR) return ERR;
    }
    return OK;
}

API(int, waddch)(WINDOW *window, chtype character) {
    if (!window) return ERR;
    int result = put_byte(window, character);
    changed(window);
    return result;
}
API(int, waddnstr)(WINDOW *window, const char *text, int size) {
    if (!window || !text) return ERR;
    int result = OK;
    for (; size && *text && result == OK; text++, size--)
        result = put_byte(window, (unsigned char)*text);
    changed(window);
    return result;
}
// Cells without a meaning for control characters, and the cursor stays.
API(int, waddchnstr)(WINDOW *window, const chtype *text, int size) {
    if (!window || !text) return ERR;
    int y = window->_cury, x = window->_curx;
    for (; size && *text && x <= window->_maxx; text++, size--, x++) {
        window->_line[y].cells[x] = render(window, from_chtype(*text));
        mend_wide(window->_line[y].cells, window->_maxx + 1, x, x);
        touch(window, y, x, x);
    }
    changed(window);
    return OK;
}
static int add_cells(WINDOW *window, const void *text, int size, size_t step) {
    if (!window || !text) return ERR;
    short y = window->_cury, x = window->_curx;
    for (; size; size--, text = (const char *)text + step) {
        struct cell cell = from_wide(text);
        if (!cell.text[0] || window->_curx + width_of(cell.text[0]) > window->_maxx + 1) break;
        int ends = window->_curx + width_of(cell.text[0]) > window->_maxx;
        _Bool scrolls = window->_scroll;
        window->_scroll = 0;
        put_cell(window, cell);
        window->_scroll = scrolls;
        if (ends) break;
    }
    window->_cury = y;
    window->_curx = x;
    window->_flags &= ~WRAPPED;
    changed(window);
    return OK;
}
EXPORT int wadd_wchnstr(WINDOW *window, const struct wide_cell *text, int size) {
    return add_cells(window, text, size, sizeof *text);
}

API(int, wadd_wch)(WINDOW *window, const struct wide_cell *wide) {
    if (!window || !wide) return ERR;
    int result = put_any(window, from_wide(wide));
    changed(window);
    return result;
}
API(int, waddnwstr)(WINDOW *window, const int *text, int size) {
    if (!window || !text) return ERR;
    int result = OK;
    for (; size && *text && result == OK; text++, size--)
        result = put_any(window, (struct cell){0, {*text}, 0});
    changed(window);
    return result;
}

// Inserting before the cursor. The rest of the line moves right.
static void insert(WINDOW *window, struct cell cell) {
    int width = width_of(cell.text[0]), x = window->_curx, count = window->_maxx + 1;
    struct cell *cells = window->_line[window->_cury].cells;
    if (!width || x + width > count) return;
    memmove(cells + x + width, cells + x, (size_t)(count - x - width) * sizeof *cells);
    cells[x] = render(window, cell);
    if (width == 2) {
        cells[x + 1] = cells[x];
        cells[x + 1].text[0] = TAIL;
    }
    if (width_of(cells[count - 1].text[0]) == 2) cells[count - 1] = window->background;
    touch(window, window->_cury, x, window->_maxx);
}
// The cursor stays before what was inserted.
static int insert_all(WINDOW *window, const int *text, int count, attr_t attributes, int pair) {
    short x = window->_curx, y = window->_cury;
    for (int i = 0; i < count && window->_curx <= window->_maxx; i++) {
        struct cell cell = {attributes, {text[i]}, pair};
        if (text[i] >= 32 && text[i] != 127) {
            insert(window, cell);
            window->_curx = (short)(window->_curx + width_of(text[i]));
            continue;
        }
        if (text[i] == '\n') break;
        const char *shown = text[i] == '\t' ? " " : unctrl((chtype)text[i]);
        for (; *shown && window->_curx <= window->_maxx; shown++, window->_curx++) {
            cell.text[0] = *shown;
            insert(window, cell);
        }
    }
    window->_curx = x;
    window->_cury = y;
    changed(window);
    return OK;
}
API(int, winsch)(WINDOW *window, chtype character) {
    if (!window) return ERR;
    struct cell cell = from_chtype(character);
    return insert_all(window, cell.text, 1, cell.attributes, cell.pair);
}
API(int, wins_wch)(WINDOW *window, const struct wide_cell *wide) {
    if (!window || !wide) return ERR;
    struct cell cell = from_wide(wide);
    return insert_all(window, cell.text, 1, cell.attributes, cell.pair);
}
API(int, wins_nwstr)(WINDOW *window, const int *text, int size) {
    if (!window || !text) return ERR;
    int count = 0;
    while (count != size && text[count]) count++;
    return insert_all(window, text, count, 0, 0);
}
API(int, winsnstr)(WINDOW *window, const char *text, int size) {
    if (!window || !text) return ERR;
    size_t length = size < 0 ? strlen(text) : strnlen(text, (size_t)size);
    int *wide = malloc((length + 1) * sizeof *wide), count = 0;
    if (!wide) return ERR;
    for (size_t at = 0; at < length;) {
        const unsigned char *bytes = (const unsigned char *)text + at;
        int used = is_unicode() ? decode(bytes, (int)(length - at), &wide[count]) : -1;
        if (used <= 0) {
            wide[count] = *bytes;
            used = 1;
        }
        count++;
        at += (size_t)used;
    }
    int result = insert_all(window, wide, count, 0, 0);
    free(wide);
    return result;
}
API(int, wdelch)(WINDOW *window) {
    if (!window) return ERR;
    int x = window->_curx, count = window->_maxx + 1;
    struct cell *cells = window->_line[window->_cury].cells;
    int width = x + 1 < count && cells[x + 1].text[0] == TAIL ? 2 : 1;
    memmove(cells + x, cells + x + width, (size_t)(count - x - width) * sizeof *cells);
    for (int i = count - width; i < count; i++) cells[i] = window->background;
    mend_wide(cells, count, x, count - 1);
    touch(window, window->_cury, x, window->_maxx);
    changed(window);
    return OK;
}

// Reading what a window shows.
static const struct cell *here(const WINDOW *window) {
    return &window->_line[window->_cury].cells[window->_curx];
}
API(chtype, winch)(const WINDOW *window) { return window ? to_chtype(here(window)) : (chtype)ERR; }
API(int, win_wch)(const WINDOW *window, struct wide_cell *result) {
    if (!window || !result) return ERR;
    *result = to_wide(here(window));
    return OK;
}
API(int, winchnstr)(const WINDOW *window, chtype *result, int size) {
    if (!window || !result) return ERR;
    int count = window->_maxx + 1 - window->_curx, i = 0;
    for (; i < count && i != size; i++) result[i] = to_chtype(here(window) + i);
    if (i != size) result[i] = 0;
    return i;
}
static int read_cells(const WINDOW *window, void *result, int size, size_t step) {
    if (!window || !result) return ERR;
    int count = window->_maxx + 1 - window->_curx, written = 0;
    char *out = result;
    for (int i = 0; i < count && written != size; i++) {
        const struct cell *cell = here(window) + i;
        if (cell->text[0] == TAIL) continue;
        struct wide_cell_60 wide = {to_wide(cell), cell->pair};
        memcpy(out + (size_t)written++ * step, &wide, step);
    }
    if (written != size) memset(out + (size_t)written * step, 0, step);
    return OK;
}
EXPORT int win_wchnstr(const WINDOW *window, struct wide_cell *result, int size) {
    return read_cells(window, result, size, sizeof *result);
}
// Newer programs have larger cells, which counts in a row of them.
int win_wchnstr_60(const WINDOW *window, struct wide_cell_60 *result,
                   int size) __asm__("_win_wchnstr$NCURSES60");
EXPORT int win_wchnstr_60(const WINDOW *window, struct wide_cell_60 *result, int size) {
    return read_cells(window, result, size, sizeof *result);
}
int wadd_wchnstr_60(WINDOW *window, const struct wide_cell_60 *text,
                    int size) __asm__("_wadd_wchnstr$NCURSES60");
EXPORT int wadd_wchnstr_60(WINDOW *window, const struct wide_cell_60 *text, int size) {
    return add_cells(window, text, size, sizeof *text);
}
API(int, winnwstr)(const WINDOW *window, int *result, int size) {
    if (!window || !result) return ERR;
    int count = window->_maxx + 1 - window->_curx, written = 0;
    for (int i = 0; i < count; i++) {
        const int *text = here(window)[i].text;
        for (int j = 0; text[0] != TAIL && j < CELL_CHARACTERS && text[j] && written != size; j++)
            result[written++] = text[j];
    }
    if (written != size) result[written] = 0;
    return written;
}
API(int, winnstr)(const WINDOW *window, char *result, int size) {
    if (!window || !result) return ERR;
    int count = window->_maxx + 1 - window->_curx, written = 0;
    for (int i = 0; i < count; i++) {
        const int *text = here(window)[i].text;
        for (int j = 0; text[0] != TAIL && j < CELL_CHARACTERS && text[j]; j++) {
            char bytes[4] = {(char)text[j]};
            int length = is_unicode() ? encode(text[j], bytes) : 1;
            if (size >= 0 && written + length > size) {
                result[written] = 0;
                return written;
            }
            memcpy(result + written, bytes, (size_t)length);
            written += length;
        }
    }
    result[written] = 0;
    return written;
}

// Attributes of the window's next characters.
API(int, wattr_on)(WINDOW *window, attr_t attributes, void *extra) {
    (void)extra;
    if (!window) return ERR;
    if (attributes & A_COLOR) window->_color = (int)((attributes & A_COLOR) >> 8);
    window->_attrs = ((window->_attrs | attributes) & ~A_COLOR) | COLOR_PAIR(window->_color);
    return OK;
}
API(int, wattr_off)(WINDOW *window, attr_t attributes, void *extra) {
    (void)extra;
    if (!window) return ERR;
    if (attributes & A_COLOR) window->_color = 0;
    window->_attrs = (window->_attrs & ~(attributes | A_COLOR)) | COLOR_PAIR(window->_color);
    return OK;
}
API(int, wattr_set)(WINDOW *window, attr_t attributes, short pair, void *extra) {
    (void)extra;
    if (!window) return ERR;
    window->_color = pair;
    window->_attrs = (attributes & ~A_COLOR) | COLOR_PAIR(pair);
    return OK;
}
API(int, wattr_get)(const WINDOW *window, attr_t *attributes, short *pair, void *extra) {
    (void)extra;
    if (!window) return ERR;
    if (attributes) *attributes = window->_attrs;
    if (pair) *pair = (short)window->_color;
    return OK;
}
API(int, wcolor_set)(WINDOW *window, short pair, void *extra) {
    return window && pair >= 0 ? wattr_set(window, window->_attrs, pair, extra) : ERR;
}
API(int, wattron)(WINDOW *window, int attributes) {
    return wattr_on(window, (attr_t)attributes, NULL);
}
API(int, wattroff)(WINDOW *window, int attributes) {
    return wattr_off(window, (attr_t)attributes, NULL);
}
API(int, wattrset)(WINDOW *window, int attributes) {
    return wattr_set(window, (attr_t)attributes, (short)(((attr_t)attributes & A_COLOR) >> 8), NULL);
}
API(int, wstandout)(WINDOW *window) { return wattron(window, (int)A_STANDOUT); }
API(int, wstandend)(WINDOW *window) { return wattrset(window, 0); }
API(int, wchgat)(WINDOW *window, int count, attr_t attributes, short pair, const void *extra) {
    (void)extra;
    if (!window) return ERR;
    int x = window->_curx, end = window->_maxx + 1;
    if (count >= 0 && x + count < end) end = x + count;
    struct cell *cells = window->_line[window->_cury].cells;
    for (int i = x; i < end; i++) {
        cells[i].attributes = attributes & ~(A_COLOR | A_CHARTEXT);
        cells[i].pair = pair;
    }
    if (end > x) touch(window, window->_cury, x, end - 1);
    return OK;
}

// Lines and frames. The cursor stays.
static void put_at(WINDOW *window, int y, int x, struct cell cell) {
    window->_line[y].cells[x] = render(window, cell);
    mend_wide(window->_line[y].cells, window->_maxx + 1, x, x);
    touch(window, y, x, x);
}
static struct cell or_line(const struct cell *cell, char line) {
    return cell && cell->text[0] ? *cell : (struct cell){A_ALTCHARSET, {line}, 0};
}
static int draw_line(WINDOW *window, const struct cell *given, char line, int count, _Bool down) {
    if (!window) return ERR;
    struct cell cell = or_line(given, line);
    if (given && !given->text[0]) cell.attributes |= given->attributes, cell.pair = given->pair;
    int room = down ? window->_maxy + 1 - window->_cury : window->_maxx + 1 - window->_curx;
    for (int i = 0; i < count && i < room; i++)
        put_at(window, window->_cury + (down ? i : 0), window->_curx + (down ? 0 : i), cell);
    changed(window);
    return OK;
}
API(int, whline)(WINDOW *window, chtype character, int count) {
    struct cell cell = from_chtype(character);
    return draw_line(window, &cell, 'q', count, 0);
}
API(int, wvline)(WINDOW *window, chtype character, int count) {
    struct cell cell = from_chtype(character);
    return draw_line(window, &cell, 'x', count, 1);
}
API(int, whline_set)(WINDOW *window, const struct wide_cell *wide, int count) {
    struct cell cell = wide ? from_wide(wide) : (struct cell){0};
    return draw_line(window, &cell, 'q', count, 0);
}
API(int, wvline_set)(WINDOW *window, const struct wide_cell *wide, int count) {
    struct cell cell = wide ? from_wide(wide) : (struct cell){0};
    return draw_line(window, &cell, 'x', count, 1);
}
// Left, right, top, bottom, and the corners from the top left on.
static int draw_border(WINDOW *window, const struct cell given[8]) {
    static const char lines[] = "xxqqlkmj";
    if (!window) return ERR;
    struct cell cells[8];
    for (int i = 0; i < 8; i++) cells[i] = or_line(&given[i], lines[i]);
    int bottom = window->_maxy, right = window->_maxx;
    for (int x = 0; x <= right; x++) {
        put_at(window, 0, x, cells[2]);
        put_at(window, bottom, x, cells[3]);
    }
    for (int y = 0; y <= bottom; y++) {
        put_at(window, y, 0, cells[0]);
        put_at(window, y, right, cells[1]);
    }
    put_at(window, 0, 0, cells[4]);
    put_at(window, 0, right, cells[5]);
    put_at(window, bottom, 0, cells[6]);
    put_at(window, bottom, right, cells[7]);
    changed(window);
    return OK;
}
API(int, wborder)(WINDOW *window, chtype left, chtype right, chtype top, chtype bottom, chtype a,
                  chtype b, chtype c, chtype d) {
    struct cell cells[] = {from_chtype(left),   from_chtype(right), from_chtype(top),
                           from_chtype(bottom), from_chtype(a),     from_chtype(b),
                           from_chtype(c),      from_chtype(d)};
    return draw_border(window, cells);
}
API(int, wborder_set)(WINDOW *window, const struct wide_cell *left, const struct wide_cell *right,
                      const struct wide_cell *top, const struct wide_cell *bottom,
                      const struct wide_cell *a, const struct wide_cell *b,
                      const struct wide_cell *c, const struct wide_cell *d) {
    const struct wide_cell *given[] = {left, right, top, bottom, a, b, c, d};
    struct cell cells[8] = {0};
    for (int i = 0; i < 8; i++)
        if (given[i]) cells[i] = from_wide(given[i]);
    return draw_border(window, cells);
}
API(int, box)(WINDOW *window, chtype side, chtype top) {
    return wborder(window, side, side, top, top, 0, 0, 0, 0);
}
API(int, box_set)(WINDOW *window, const struct wide_cell *side, const struct wide_cell *top) {
    return wborder_set(window, side, side, top, top, NULL, NULL, NULL, NULL);
}

// Characters with attributes for the functions with wide characters.
API(int, setcchar)(struct wide_cell *result, const int *text, attr_t attributes, short pair,
                   const void *extra) {
    (void)extra;
    if (!result || !text) return ERR;
    *result = (struct wide_cell){(attributes & ~A_COLOR) | COLOR_PAIR(pair), {0}};
    for (int i = 0; i < CELL_CHARACTERS && text[i] && (!i || !width_of(text[i])); i++)
        result->text[i] = text[i];
    return OK;
}
API(int, getcchar)(const struct wide_cell *wide, int *text, attr_t *attributes, short *pair,
                   void *extra) {
    if (!wide || extra) return ERR;
    int count = 0;
    while (count < CELL_CHARACTERS && wide->text[count]) count++;
    if (!text) return count + 1;
    if (!attributes || !pair) return ERR;
    *attributes = wide->attributes & ~A_COLOR;
    *pair = (short)((wide->attributes & A_COLOR) >> 8);
    memcpy(text, wide->text, (size_t)count * sizeof *text);
    text[count] = 0;
    return OK;
}
API(int *, wunctrl)(const struct wide_cell *wide) {
    static int text[CELL_CHARACTERS + 1];
    memset(text, 0, sizeof text);
    if (wide->text[0] >= 160) {
        memcpy(text, wide->text, sizeof wide->text);
    } else {
        const char *shown = unctrl((chtype)wide->text[0]);
        for (int i = 0; shown[i]; i++) text[i] = shown[i];
    }
    return text;
}

// printf and scanf.
API(int, vw_printw)(WINDOW *window, const char *pattern, va_list arguments) {
    va_list copy;
    va_copy(copy, arguments);
    int size = vsnprintf(NULL, 0, pattern, copy);
    va_end(copy);
    char *text = size < 0 ? NULL : malloc((size_t)size + 1);
    if (!text) return ERR;
    vsnprintf(text, (size_t)size + 1, pattern, arguments);
    int result = waddnstr(window, text, -1);
    free(text);
    return result;
}
API(int, vwprintw)(WINDOW *window, const char *pattern, va_list arguments) {
    return vw_printw(window, pattern, arguments);
}
int wgetnstr(WINDOW *window, char *text, int size);
API(int, vw_scanw)(WINDOW *window, const char *pattern, va_list arguments) {
    char text[1024];
    return wgetnstr(window, text, sizeof text - 1) == ERR ? ERR
                                                          : vsscanf(text, pattern, arguments);
}
API(int, vwscanw)(WINDOW *window, const char *pattern, va_list arguments) {
    return vw_scanw(window, pattern, arguments);
}
#define FORMATTED(verb, letters)                                                                   \
    API(int, w##letters)(WINDOW *window, const char *pattern, ...) {                               \
        va_list arguments;                                                                         \
        va_start(arguments, pattern);                                                              \
        int result = verb(window, pattern, arguments);                                             \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }                                                                                              \
    API(int, letters)(const char *pattern, ...) {                                                  \
        va_list arguments;                                                                         \
        va_start(arguments, pattern);                                                              \
        int result = verb(stdscr, pattern, arguments);                                             \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }                                                                                              \
    API(int, mvw##letters)(WINDOW *window, int y, int x, const char *pattern, ...) {               \
        va_list arguments;                                                                         \
        va_start(arguments, pattern);                                                              \
        int result = wmove(window, y, x) == ERR ? ERR : verb(window, pattern, arguments);          \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }                                                                                              \
    API(int, mv##letters)(int y, int x, const char *pattern, ...) {                                \
        va_list arguments;                                                                         \
        va_start(arguments, pattern);                                                              \
        int result = wmove(stdscr, y, x) == ERR ? ERR : verb(stdscr, pattern, arguments);          \
        va_end(arguments);                                                                         \
        return result;                                                                             \
    }
FORMATTED(vw_printw, printw)
FORMATTED(vw_scanw, scanw)
