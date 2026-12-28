// Windows: making them, moving and erasing in them, and copying between them.
// A subwindow uses the cells of its parent. `changed` cells are those that the
// next refresh has to copy.
#include "Curses.h"

EXPORT int LINES, COLS, TABSIZE = 8;

void touch(WINDOW *window, int line, int first, int last) {
    struct line *changed = &window->_line[line];
    if (changed->first < 0 || first < changed->first) changed->first = (short)first;
    if (last > changed->last) changed->last = (short)last;
}

static void fill(struct cell *cells, struct cell cell, int count) {
    for (int i = 0; i < count; i++) cells[i] = cell;
}
// Half of a wide character is left at the ends of a part that was replaced.
void mend_wide(struct cell *cells, int count, int first, int last) {
    if (first > 0 && cells[first].text[0] != TAIL && width_of(cells[first - 1].text[0]) == 2)
        cells[first - 1] = blank;
    if (last + 1 < count && cells[last + 1].text[0] == TAIL && width_of(cells[last].text[0]) != 2)
        cells[last + 1] = blank;
}

WINDOW *new_window(int lines, int columns, int y, int x, int flags) {
    WINDOW *window = calloc(1, sizeof *window);
    if (!window) return NULL;
    window->_line = calloc((size_t)lines, sizeof *window->_line);
    if (!window->_line) {
        free(window);
        return NULL;
    }
    window->_maxy = (short)(lines - 1);
    window->_maxx = (short)(columns - 1);
    window->_begy = (short)y;
    window->_begx = (short)x;
    window->_flags = (short)flags;
    window->_delay = -1;
    window->_regbottom = window->_maxy;
    window->_parx = window->_pary = -1;
    window->_idcok = 1;
    window->_bkgd = ' ';
    window->background = blank;
    window->_bkgrnd = to_wide(&blank);
    for (int i = 0; i < lines; i++) {
        window->_line[i] = (struct line){NULL, 0, (short)(columns - 1)};
        if (flags & SUBWINDOW) continue;
        struct cell *cells = malloc((size_t)columns * sizeof *cells);
        if (!cells) {
            free_window(window);
            return NULL;
        }
        fill(cells, blank, columns);
        window->_line[i].cells = cells;
    }
    if (screen) {
        window->next = screen->windows;
        screen->windows = window;
    }
    return window;
}
void free_window(WINDOW *window) {
    if (screen) {
        WINDOW **place = &screen->windows;
        while (*place && *place != window) place = &(*place)->next;
        if (*place) *place = window->next;
    }
    if (!(window->_flags & SUBWINDOW))
        for (int i = 0; i <= window->_maxy; i++) free(window->_line[i].cells);
    free(window->_line);
    free(window);
}
static void point_to_parent(WINDOW *window) {
    for (int i = 0; i <= window->_maxy; i++)
        window->_line[i].cells = window->_parent->_line[window->_pary + i].cells + window->_parx;
}

API(WINDOW *, newwin)(int lines, int columns, int y, int x) {
    if (!screen || lines < 0 || columns < 0 || y < 0 || x < 0) return NULL;
    if (!lines) lines = screen->lines - y;
    if (!columns) columns = screen->columns - x;
    return lines > 0 && columns > 0 ? new_window(lines, columns, y, x, 0) : NULL;
}
API(WINDOW *, newpad)(int lines, int columns) {
    return lines > 0 && columns > 0 ? new_window(lines, columns, 0, 0, IS_PAD) : NULL;
}
API(WINDOW *, derwin)(WINDOW *parent, int lines, int columns, int y, int x) {
    if (!parent || y < 0 || x < 0 || lines < 0 || columns < 0) return NULL;
    if (!lines) lines = parent->_maxy + 1 - y;
    if (!columns) columns = parent->_maxx + 1 - x;
    if (lines <= 0 || columns <= 0 || y + lines > parent->_maxy + 1 ||
        x + columns > parent->_maxx + 1)
        return NULL;
    WINDOW *window = new_window(lines, columns, parent->_begy + y, parent->_begx + x,
                                SUBWINDOW | (parent->_flags & IS_PAD));
    if (!window) return NULL;
    window->_parent = parent;
    window->_pary = y;
    window->_parx = x;
    window->_attrs = parent->_attrs;
    window->_color = parent->_color;
    window->_bkgd = parent->_bkgd;
    window->_bkgrnd = parent->_bkgrnd;
    window->background = parent->background;
    point_to_parent(window);
    return window;
}
API(WINDOW *, subwin)(WINDOW *parent, int lines, int columns, int y, int x) {
    return parent ? derwin(parent, lines, columns, y - parent->_begy, x - parent->_begx) : NULL;
}
API(WINDOW *, subpad)(WINDOW *parent, int lines, int columns, int y, int x) {
    return parent && parent->_flags & IS_PAD ? derwin(parent, lines, columns, y, x) : NULL;
}
API(int, delwin)(WINDOW *window) {
    if (!window) return ERR;
    for (WINDOW *other = screen ? screen->windows : NULL; other; other = other->next)
        if (other->_parent == window) return ERR;
    if (window->_parent) {
        wtouchln(window->_parent, 0, window->_parent->_maxy + 1, 1);
    } else if (screen && screen->current && !(window->_flags & IS_PAD)) {
        wtouchln(screen->current, 0, screen->current->_maxy + 1, 1);
    }
    free_window(window);
    return OK;
}
API(int, mvwin)(WINDOW *window, int y, int x) {
    if (!window || !screen || window->_flags & IS_PAD || y < 0 || x < 0 ||
        y + window->_maxy >= screen->lines || x + window->_maxx >= screen->columns)
        return ERR;
    window->_begy = (short)y;
    window->_begx = (short)x;
    return wtouchln(window, 0, window->_maxy + 1, 1);
}
API(int, mvderwin)(WINDOW *window, int y, int x) {
    if (!window || !window->_parent || y < 0 || x < 0 ||
        y + window->_maxy > window->_parent->_maxy || x + window->_maxx > window->_parent->_maxx)
        return ERR;
    window->_pary = y;
    window->_parx = x;
    point_to_parent(window);
    return OK;
}
API(WINDOW *, dupwin)(WINDOW *window) {
    if (!window) return NULL;
    WINDOW *copy = new_window(window->_maxy + 1, window->_maxx + 1, window->_begy, window->_begx,
                              window->_flags & ~SUBWINDOW);
    if (!copy) return NULL;
    struct line *lines = copy->_line;
    WINDOW *next = copy->next;
    *copy = *window;
    copy->_line = lines;
    copy->next = next;
    copy->_flags &= ~SUBWINDOW;
    copy->_parent = NULL;
    copy->_parx = copy->_pary = -1;
    for (int i = 0; i <= window->_maxy; i++) {
        memcpy(lines[i].cells, window->_line[i].cells,
               (size_t)(window->_maxx + 1) * sizeof(struct cell));
        lines[i].first = window->_line[i].first;
        lines[i].last = window->_line[i].last;
    }
    return copy;
}

// Another size. What fits stays, and the rest is background.
void resize_cells(WINDOW *window, int lines, int columns) {
    int old_lines = window->_maxy + 1, old_columns = window->_maxx + 1;
    if (lines == old_lines && columns == old_columns) return;
    _Bool sub = window->_flags & SUBWINDOW;
    if (sub) {
        // Only as much as the parent has.
        WINDOW *parent = window->_parent;
        if (window->_pary > parent->_maxy) window->_pary = parent->_maxy;
        if (window->_parx > parent->_maxx) window->_parx = parent->_maxx;
        if (lines > parent->_maxy + 1 - window->_pary) lines = parent->_maxy + 1 - window->_pary;
        if (columns > parent->_maxx + 1 - window->_parx)
            columns = parent->_maxx + 1 - window->_parx;
    }
    struct line *new = calloc((size_t)lines, sizeof *new);
    if (!new) return;
    for (int i = 0; i < lines && !sub; i++) {
        new[i].cells = malloc((size_t)columns * sizeof(struct cell));
        if (!new[i].cells) {
            while (i--) free(new[i].cells);
            free(new);
            return;
        }
        int kept = i < old_lines ? old_columns < columns ? old_columns : columns : 0;
        if (kept) memcpy(new[i].cells, window->_line[i].cells, (size_t)kept * sizeof(struct cell));
        fill(new[i].cells + kept, window->background, columns - kept);
        if (kept) mend_wide(new[i].cells, kept, 0, kept - 1);
        if (kept && width_of(new[i].cells[kept - 1].text[0]) == 2) new[i].cells[kept - 1] = blank;
    }
    if (!sub)
        for (int i = 0; i < old_lines; i++) free(window->_line[i].cells);
    free(window->_line);
    window->_line = new;
    if (window->_regbottom >= old_lines - 1 || window->_regbottom >= lines)
        window->_regbottom = (short)(lines - 1);
    if (window->_regtop > window->_regbottom) window->_regtop = 0;
    window->_maxy = (short)(lines - 1);
    window->_maxx = (short)(columns - 1);
    if (window->_cury > window->_maxy) window->_cury = window->_maxy;
    if (window->_curx > window->_maxx) window->_curx = window->_maxx;
    if (sub) point_to_parent(window);
    wtouchln(window, 0, lines, 1);
    // The cells of the parent moved.
    for (WINDOW *other = screen ? screen->windows : NULL; other; other = other->next) {
        if (other->_parent != window) continue;
        int room_y = lines - other->_pary, room_x = columns - other->_parx;
        int height = other->_maxy + 1, width = other->_maxx + 1;
        if (height > room_y) height = room_y > 0 ? room_y : 1;
        if (width > room_x) width = room_x > 0 ? room_x : 1;
        resize_cells(other, height, width);
        point_to_parent(other);
    }
}
API(int, wresize)(WINDOW *window, int lines, int columns) {
    if (!window || lines <= 0 || columns <= 0) return ERR;
    resize_cells(window, lines, columns);
    return window->_maxy + 1 == lines && window->_maxx + 1 == columns ? OK : ERR;
}

// Changed lines.
API(int, wtouchln)(WINDOW *window, int first, int count, int is_changed) {
    if (!window || count < 0 || first < 0 || first > window->_maxy) return ERR;
    for (int i = first; i < first + count && i <= window->_maxy; i++) {
        window->_line[i].first = is_changed ? 0 : -1;
        window->_line[i].last = is_changed ? window->_maxx : -1;
    }
    return OK;
}
API(int, touchwin)(WINDOW *window) {
    return window ? wtouchln(window, 0, window->_maxy + 1, 1) : ERR;
}
API(int, untouchwin)(WINDOW *window) {
    return window ? wtouchln(window, 0, window->_maxy + 1, 0) : ERR;
}
API(int, touchline)(WINDOW *window, int first, int count) {
    return wtouchln(window, first, count, 1);
}
API(_Bool, is_linetouched)(WINDOW *window, int line) {
    return window && line >= 0 && line <= window->_maxy && window->_line[line].first >= 0;
}
EXPORT int is_wintouched(const WINDOW *window) {
    for (int i = 0; window && i <= window->_maxy; i++)
        if (window->_line[i].first >= 0) return 1;
    return 0;
}
SECOND_NAME(is_wintouched)
API(void, wsyncup)(WINDOW *window) {
    for (; window && window->_parent; window = window->_parent)
        for (int i = 0; i <= window->_maxy; i++)
            if (window->_line[i].first >= 0)
                touch(window->_parent, window->_pary + i, window->_line[i].first + window->_parx,
                      window->_line[i].last + window->_parx);
}
API(void, wsyncdown)(WINDOW *window) {
    if (!window || !window->_parent) return;
    WINDOW *parent = window->_parent;
    wsyncdown(parent);
    for (int i = 0; i <= window->_maxy; i++) {
        struct line *above = &parent->_line[window->_pary + i];
        int first = above->first - window->_parx, last = above->last - window->_parx;
        if (above->first < 0 || last < 0 || first > window->_maxx) continue;
        touch(window, i, first < 0 ? 0 : first, last > window->_maxx ? window->_maxx : last);
    }
}
API(void, wcursyncup)(WINDOW *window) {
    for (; window && window->_parent; window = window->_parent)
        wmove(window->_parent, window->_pary + window->_cury, window->_parx + window->_curx);
}

// Moving and erasing.
API(int, wmove)(WINDOW *window, int y, int x) {
    if (!window || y < 0 || x < 0 || y > window->_maxy || x > window->_maxx) return ERR;
    window->_cury = (short)y;
    window->_curx = (short)x;
    window->_flags = (short)((window->_flags & ~WRAPPED) | HAS_MOVED);
    window->partial_size = 0;
    return OK;
}
static void erase_part(WINDOW *window, int y, int first, int last) {
    if (first > last) return;
    fill(window->_line[y].cells + first, window->background, last - first + 1);
    mend_wide(window->_line[y].cells, window->_maxx + 1, first, last);
    touch(window, y, first, last);
}
API(int, wclrtoeol)(WINDOW *window) {
    if (!window) return ERR;
    int x = window->_curx;
    // After the last column the cursor waits on the next line.
    if (window->_flags & WRAPPED && window->_cury < window->_maxy) window->_flags &= ~WRAPPED;
    if (window->_flags & WRAPPED || x > window->_maxx) return ERR;
    erase_part(window, window->_cury, x, window->_maxx);
    changed(window);
    return OK;
}
API(int, wclrtobot)(WINDOW *window) {
    if (!window) return ERR;
    for (int y = window->_cury, x = window->_curx; y <= window->_maxy; y++, x = 0)
        erase_part(window, y, x, window->_maxx);
    changed(window);
    return OK;
}
API(int, werase)(WINDOW *window) {
    if (!window) return ERR;
    for (int y = 0; y <= window->_maxy; y++) erase_part(window, y, 0, window->_maxx);
    window->_cury = window->_curx = 0;
    window->_flags &= ~WRAPPED;
    changed(window);
    return OK;
}
API(int, wclear)(WINDOW *window) {
    if (werase(window) == ERR) return ERR;
    window->_clear = 1;
    return OK;
}

// Move the lines from `top` to `bottom` up, or down if `count` is negative.
static void scroll_part(WINDOW *window, int top, int bottom, int count) {
    int height = bottom - top + 1, distance = count < 0 ? -count : count;
    if (distance > height) distance = height;
    size_t size = (size_t)(window->_maxx + 1) * sizeof(struct cell);
    for (int i = 0; i < height; i++) {
        int to = count > 0 ? top + i : bottom - i, from = count > 0 ? to + distance : to - distance;
        if (i < height - distance) {
            memcpy(window->_line[to].cells, window->_line[from].cells, size);
        } else {
            fill(window->_line[to].cells, window->background, window->_maxx + 1);
        }
        touch(window, to, 0, window->_maxx);
    }
}
API(int, wscrl)(WINDOW *window, int count) {
    if (!window || !window->_scroll) return ERR;
    if (count) scroll_part(window, window->_regtop, window->_regbottom, count);
    changed(window);
    return OK;
}
API(int, scroll)(WINDOW *window) { return wscrl(window, 1); }
API(int, wsetscrreg)(WINDOW *window, int top, int bottom) {
    if (!window || top < 0 || bottom > window->_maxy || bottom <= top) return ERR;
    window->_regtop = (short)top;
    window->_regbottom = (short)bottom;
    return OK;
}
API(int, winsdelln)(WINDOW *window, int count) {
    if (!window) return ERR;
    if (count) scroll_part(window, window->_cury, window->_maxy, -count);
    changed(window);
    return OK;
}

// Background. Cells that show the old one get the new one.
API(void, wbkgrndset)(WINDOW *window, const struct wide_cell *wide) {
    if (!window) return;
    struct cell new = from_wide(wide);
    if (!new.text[0]) new.text[0] = ' ';
    window->_attrs &= ~(window->background.attributes | A_COLOR);
    if (window->_color == window->background.pair) window->_color = 0;
    window->_attrs |= new.attributes;
    if (new.pair) window->_color = new.pair;
    window->_attrs = (window->_attrs & ~A_COLOR) | COLOR_PAIR(window->_color);
    window->background = new;
    window->_bkgrnd = to_wide(&new);
    window->_bkgd = to_chtype(&new);
}
API(int, wbkgrnd)(WINDOW *window, const struct wide_cell *wide) {
    if (!window) return ERR;
    struct cell old = window->background;
    wbkgrndset(window, wide);
    window->_color = window->background.pair;
    window->_attrs = window->background.attributes | COLOR_PAIR(window->_color);
    for (int y = 0; y <= window->_maxy; y++) {
        for (int x = 0; x <= window->_maxx; x++) {
            struct cell *cell = &window->_line[y].cells[x];
            if (!memcmp(cell, &old, sizeof old)) {
                *cell = window->background;
            } else {
                int tail = cell->text[0] == TAIL;
                cell->attributes &= A_ALTCHARSET; // and its own color
                *cell = render(window, *cell);
                if (tail) cell->text[0] = TAIL;
            }
        }
        touch(window, y, 0, window->_maxx);
    }
    changed(window);
    return OK;
}
API(void, wbkgdset)(WINDOW *window, chtype character) {
    struct cell cell = from_chtype(character);
    struct wide_cell wide = to_wide(&cell);
    wbkgrndset(window, &wide);
}
API(int, wbkgd)(WINDOW *window, chtype character) {
    struct cell cell = from_chtype(character);
    struct wide_cell wide = to_wide(&cell);
    return wbkgrnd(window, &wide);
}
API(chtype, getbkgd)(const WINDOW *window) { return window ? window->_bkgd : 0; }
API(int, wgetbkgrnd)(const WINDOW *window, struct wide_cell *result) {
    if (!window || !result) return ERR;
    *result = window->_bkgrnd;
    return OK;
}

// Copying a rectangle, with or without its blanks.
API(int, copywin)(const WINDOW *from, WINDOW *to, int from_y, int from_x, int y, int x, int last_y,
                  int last_x, int skip_blanks) {
    if (!from || !to || from_y < 0 || from_x < 0 || y < 0 || x < 0 || last_y < y || last_x < x ||
        last_y > to->_maxy || last_x > to->_maxx || from_y + last_y - y > from->_maxy ||
        from_x + last_x - x > from->_maxx)
        return ERR;
    for (int line = y; line <= last_y; line++) {
        struct cell *source = from->_line[from_y + line - y].cells + from_x - x;
        struct cell *target = to->_line[line].cells;
        for (int column = x; column <= last_x; column++) {
            if (skip_blanks && source[column].text[0] == ' ' && !source[column].text[1]) continue;
            if (!memcmp(&target[column], &source[column], sizeof *target)) continue;
            target[column] = source[column];
            touch(to, line, column, column);
        }
        mend_wide(target, to->_maxx + 1, x, last_x);
    }
    changed(to);
    return OK;
}
static int copy_common(const WINDOW *from, WINDOW *to, int skip_blanks) {
    if (!from || !to) return ERR;
    int top = from->_begy > to->_begy ? from->_begy : to->_begy;
    int left = from->_begx > to->_begx ? from->_begx : to->_begx;
    int bottom = from->_begy + from->_maxy, right = from->_begx + from->_maxx;
    if (bottom > to->_begy + to->_maxy) bottom = to->_begy + to->_maxy;
    if (right > to->_begx + to->_maxx) right = to->_begx + to->_maxx;
    return copywin(from, to, top - from->_begy, left - from->_begx, top - to->_begy,
                   left - to->_begx, bottom - to->_begy, right - to->_begx, skip_blanks);
}
API(int, overlay)(const WINDOW *from, WINDOW *to) { return copy_common(from, to, 1); }
API(int, overwrite)(const WINDOW *from, WINDOW *to) { return copy_common(from, to, 0); }

// What a window is set to.
#define GET(type, name, value, otherwise)                                                          \
    API(type, name)(const WINDOW *window) { return window ? (type)(value) : (type)(otherwise); }
GET(int, getattrs, window->_attrs, 0)
GET(int, getcurx, window->_curx, ERR)
GET(int, getcury, window->_cury, ERR)
GET(int, getbegx, window->_begx, ERR)
GET(int, getbegy, window->_begy, ERR)
GET(int, getmaxx, window->_maxx + 1, ERR)
GET(int, getmaxy, window->_maxy + 1, ERR)
GET(int, getparx, window->_parx, ERR)
GET(int, getpary, window->_pary, ERR)
GET(WINDOW *, wgetparent, window->_parent, NULL)
GET(_Bool, is_cleared, window->_clear, 0)
GET(_Bool, is_idcok, window->_idcok, 0)
GET(_Bool, is_idlok, window->_idlok, 0)
GET(_Bool, is_immedok, window->_immed, 0)
GET(_Bool, is_keypad, window->_use_keypad, 0)
GET(_Bool, is_leaveok, window->_leaveok, 0)
GET(_Bool, is_nodelay, window->_delay == 0, 0)
GET(_Bool, is_notimeout, window->_notimeout, 0)
GET(_Bool, is_pad, window->_flags & IS_PAD, 0)
GET(_Bool, is_scrollok, window->_scroll, 0)
GET(_Bool, is_subwin, window->_flags & SUBWINDOW, 0)
GET(_Bool, is_syncok, window->_sync, 0)
GET(int, wgetdelay, window->_delay, 0)
API(int, wgetscrreg)(const WINDOW *window, int *top, int *bottom) {
    if (!window) return ERR;
    *top = window->_regtop;
    *bottom = window->_regbottom;
    return OK;
}

#define SET(name, field)                                                                           \
    API(int, name)(WINDOW *window, _Bool on) {                                                     \
        if (!window) return ERR;                                                                   \
        window->field = on;                                                                        \
        return OK;                                                                                 \
    }
SET(clearok, _clear)
SET(idlok, _idlok)
SET(leaveok, _leaveok)
SET(notimeout, _notimeout)
SET(scrollok, _scroll)
SET(syncok, _sync)
API(void, idcok)(WINDOW *window, _Bool on) {
    if (window) window->_idcok = on;
}
API(void, immedok)(WINDOW *window, _Bool on) {
    if (window) window->_immed = on;
}
API(int, nodelay)(WINDOW *window, _Bool on) {
    if (!window) return ERR;
    window->_delay = on ? 0 : -1;
    return OK;
}
API(void, wtimeout)(WINDOW *window, int milliseconds) {
    if (window) window->_delay = milliseconds < 0 ? -1 : milliseconds;
}
API(_Bool, wenclose)(const WINDOW *window, int y, int x) {
    if (!window) return 0;
    y -= window->_yoffset;
    return y >= window->_begy && x >= window->_begx && y <= window->_begy + window->_maxy &&
           x <= window->_begx + window->_maxx;
}
API(_Bool, wmouse_trafo)(const WINDOW *window, int *y, int *x, _Bool to_screen) {
    if (!window || !y || !x) return 0;
    int line = *y, column = *x;
    if (to_screen) {
        line += window->_begy + window->_yoffset;
        column += window->_begx;
    }
    if (!wenclose(window, line, column)) return 0;
    *y = to_screen ? line : line - window->_begy - window->_yoffset;
    *x = to_screen ? column : column - window->_begx;
    return 1;
}
