// The screen: setting the terminal up, and bringing it up to date with as
// little output as possible. `current` holds what the terminal shows, and
// `wanted` what it should show.
#include "Curses.h"

EXPORT SCREEN *SP;
SCREEN *screen;
EXPORT WINDOW *stdscr, *curscr, *newscr;

// Output is collected, so that an update appears at once.
void flush_output(void) {
    size_t written = 0;
    while (written < screen->used) {
        ssize_t count = write(screen->out, screen->output + written, screen->used - written);
        if (count > 0) {
            written += (size_t)count;
        } else if (errno == EAGAIN) {
            struct {
                int fd;
                short events, happened;
            } wait = {screen->out, 4, 0}; // POLLOUT
            int poll(void *files, unsigned count, int timeout);
            poll(&wait, 1, -1);
        } else if (errno != EINTR) {
            break;
        }
    }
    screen->used = 0;
}
static void send_bytes(const char *bytes, size_t size) {
    if (screen->used + size > sizeof screen->output) flush_output();
    memcpy(screen->output + screen->used, bytes, size);
    screen->used += size;
}
static int send_byte(int byte) {
    send_bytes((char[]){(char)byte}, 1);
    return byte;
}
void send(const char *text) {
    for (; *text; text++) send_byte(*text);
}
void send_capability(const char *text) {
    if (text) tputs(text, 1, send_byte);
}

void go_to(int y, int x) {
    if (y == screen->y && x == screen->x) return;
    if (y == screen->y && !x && TEXT(carriage_return)) {
        send_capability(TEXT(carriage_return));
    } else if (TEXT(cursor_address)) {
        send_capability(tparm(TEXT(cursor_address), (long)y, (long)x));
    } else {
        // A terminal that can only go forward.
        if (screen->x) send("\r");
        for (int i = screen->y; i < y; i++) send("\n");
        for (int i = 0; i < x; i++) send(" ");
    }
    screen->y = y;
    screen->x = x;
}

// The attributes of the terminal, and what turns them on.
static const struct {
    attr_t attribute;
    int capability;
} modes[] = {
    {A_STANDOUT, CAP_enter_standout_mode},     {A_UNDERLINE, CAP_enter_underline_mode},
    {A_REVERSE, CAP_enter_reverse_mode},       {A_BLINK, CAP_enter_blink_mode},
    {A_DIM, CAP_enter_dim_mode},               {A_BOLD, CAP_enter_bold_mode},
    {A_INVIS, CAP_enter_secure_mode},          {A_PROTECT, CAP_enter_protected_mode},
    {A_ITALIC, CAP_enter_italics_mode},        {A_ALTCHARSET, CAP_enter_alt_charset_mode},
};
static void set_color(int color, int ansi, int other) {
    // The older capabilities count the colors with red and blue swapped.
    static const char swapped[] = {0, 4, 2, 6, 1, 5, 3, 7};
    if (TEXT_AT(ansi)) {
        send_capability(tparm(TEXT_AT(ansi), (long)color));
    } else if (TEXT_AT(other)) {
        send_capability(tparm(TEXT_AT(other), (long)(color < 8 ? swapped[color] : color)));
    }
}
void set_attributes(attr_t attributes, int pair) {
    if (screen->attributes & ~attributes) {
        // Turning off resets everything.
        if (screen->attributes & A_ALTCHARSET) send_capability(TEXT(exit_alt_charset_mode));
        send_capability(TEXT(exit_attribute_mode));
        screen->attributes = 0;
        screen->foreground = screen->background = -1;
    }
    attr_t added = attributes & ~screen->attributes;
    for (size_t i = 0; added && i < sizeof modes / sizeof *modes; i++)
        if (added & modes[i].attribute) send_capability(TEXT_AT(modes[i].capability));
    screen->attributes = attributes;
    if (!screen->has_colors) return;
    struct color_pair color =
        pair > 0 && pair < screen->pair_count ? screen->pairs[pair] : screen->standard_pair;
    if ((color.foreground < 0 && screen->foreground >= 0) ||
        (color.background < 0 && screen->background >= 0)) {
        send_capability(TEXT(orig_pair));
        screen->foreground = screen->background = -1;
    }
    if (color.foreground != screen->foreground)
        set_color(color.foreground, CAP_set_a_foreground, CAP_set_foreground);
    if (color.background != screen->background)
        set_color(color.background, CAP_set_a_background, CAP_set_background);
    screen->foreground = color.foreground;
    screen->background = color.background;
}
API(int, vid_puts)(attr_t attributes, short pair, void *extra, int (*put)(int)) {
    (void)extra;
    if (!cur_term) return ERR;
    tputs(TEXT(exit_attribute_mode), 1, put);
    for (size_t i = 0; i < sizeof modes / sizeof *modes; i++)
        if (attributes & modes[i].attribute) tputs(TEXT_AT(modes[i].capability), 1, put);
    if (screen && screen->has_colors && pair > 0 && pair < screen->pair_count) {
        struct color_pair color = screen->pairs[pair];
        if (color.foreground >= 0)
            tputs(tparm(TEXT(set_a_foreground), (long)color.foreground), 1, put);
        if (color.background >= 0)
            tputs(tparm(TEXT(set_a_background), (long)color.background), 1, put);
    }
    return OK;
}
API(int, vidputs)(chtype attributes, int (*put)(int)) {
    return vid_puts(attributes, (short)((attributes & A_COLOR) >> 8), NULL, put);
}
API(int, vid_attr)(attr_t attributes, short pair, void *extra) {
    (void)extra;
    if (!screen) return ERR;
    set_attributes(attributes & ~A_COLOR, pair);
    return OK;
}
API(int, vidattr)(chtype attributes) {
    return vid_attr(attributes, (short)((attributes & A_COLOR) >> 8), NULL);
}
API(attr_t, term_attrs)(void) {
    attr_t all = 0;
    for (size_t i = 0; cur_term && i < sizeof modes / sizeof *modes; i++)
        if (TEXT_AT(modes[i].capability)) all |= modes[i].attribute;
    return all;
}
API(chtype, termattrs)(void) {
    chtype all = term_attrs();
    return cur_term && VALUE(max_colors) > 0 ? all | A_COLOR : all;
}

// Lines, corners and arrows. Programs name them by the letters of the VT100.
EXPORT chtype acs_map[128];
static struct wide_cell wide_shapes[128];
EXPORT struct wide_cell *_nc_wacs;
static char own_shapes[128]; // the terminal's letters for them
static const struct {
    char letter, plain;
    unsigned short character;
} shapes[] = {
    {'l', '+', 0x250c}, {'m', '+', 0x2514},  {'k', '+', 0x2510}, {'j', '+', 0x2518},
    {'t', '+', 0x251c}, {'u', '+', 0x2524},  {'v', '+', 0x2534}, {'w', '+', 0x252c},
    {'q', '-', 0x2500}, {'x', '|', 0x2502},  {'n', '+', 0x253c}, {'o', '~', 0x23ba},
    {'s', '_', 0x23bd}, {'`', '+', 0x25c6},  {'a', ':', 0x2592}, {'f', '\'', 0xb0},
    {'g', '#', 0xb1},   {'~', 'o', 0xb7},    {',', '<', 0x2190}, {'+', '>', 0x2192},
    {'.', 'v', 0x2193}, {'-', '^', 0x2191},  {'h', '#', 0x2592}, {'i', '#', 0x2603},
    {'0', '#', 0x25ae}, {'p', '-', 0x23bb},  {'r', '-', 0x23bc}, {'y', '<', 0x2264},
    {'z', '>', 0x2265}, {'{', '*', 0x3c0},   {'|', '!', 0x2260}, {'}', 'f', 0xa3},
};
static void set_up_shapes(void) {
    const char *pairs = TEXT(acs_chars);
    memset(own_shapes, 0, sizeof own_shapes);
    for (; pairs && pairs[0] && pairs[1]; pairs += 2) own_shapes[pairs[0] & 127] = pairs[1];
    for (chtype i = 0; i < 128; i++) {
        acs_map[i] = i ? i | A_ALTCHARSET : 0;
        wide_shapes[i] = (struct wide_cell){0, {(int)i}};
    }
    for (size_t i = 0; i < sizeof shapes / sizeof *shapes; i++)
        wide_shapes[(int)shapes[i].letter].text[0] =
            is_unicode() ? shapes[i].character : shapes[i].plain;
    _nc_wacs = wide_shapes;
}

static void show_cell(const struct cell *cell) {
    attr_t attributes = cell->attributes;
    int text[CELL_CHARACTERS];
    memcpy(text, cell->text, sizeof text);
    if (attributes & A_ALTCHARSET && text[0] < 128) {
        size_t i = 0, count = sizeof shapes / sizeof *shapes;
        while (i < count && shapes[i].letter != text[0]) i++;
        if (is_unicode()) {
            if (i < count) text[0] = shapes[i].character;
            attributes &= ~A_ALTCHARSET;
        } else if (own_shapes[text[0]]) {
            text[0] = own_shapes[text[0]];
        } else {
            if (i < count) text[0] = shapes[i].plain;
            attributes &= ~A_ALTCHARSET;
        }
    }
    set_attributes(attributes, cell->pair);
    for (int i = 0; i < CELL_CHARACTERS && (text[i] || !i); i++) {
        char bytes[4] = {text[i] ? (char)text[i] : ' '};
        send_bytes(bytes, is_unicode() && text[i] ? (size_t)encode(text[i], bytes) : 1);
    }
}

static _Bool same(const struct cell *a, const struct cell *b) {
    return !memcmp(a, b, sizeof *a);
}
// True if the terminal's own erasing leaves such a cell.
static _Bool can_be_erased(const struct cell *cell) {
    if (cell->text[0] != ' ' || cell->text[1] || cell->attributes) return 0;
    return FLAG(back_color_erase) || !cell->pair || !screen->has_colors ||
           (cell->pair < screen->pair_count && screen->pairs[cell->pair].background < 0);
}
static void update_line(int y) {
    int count = screen->columns, end = count;
    struct cell *old = screen->current->_line[y].cells, *new = screen->wanted->_line[y].cells;
    // Where the rest of the line can be erased, and is not empty yet.
    int rest = count;
    if (TEXT(clr_eol) && can_be_erased(&new[count - 1])) {
        while (rest && same(&new[rest - 1], &new[count - 1])) rest--;
        int differing = 0;
        for (int x = rest; x < count; x++) differing += !same(&old[x], &new[x]);
        if (differing > 4) end = rest;
    }
    for (int x = 0; x < end; x++) {
        if (same(&old[x], &new[x])) continue;
        if (new[x].text[0] == TAIL && x) x--;
        int width = width_of(new[x].text[0]);
        // Writing the last place of the screen would scroll some terminals.
        if (y == screen->lines - 1 && x + width == count && FLAG(auto_right_margin) &&
            !FLAG(eat_newline_glitch))
            break;
        go_to(y, x);
        show_cell(&new[x]);
        screen->x += width;
        if (screen->x >= count) screen->x = screen->y = -1;
        // What overlapped a wide character is gone from the terminal.
        if (x + width < count && old[x + width].text[0] == TAIL) old[x + width] = blank;
        for (int i = 0; i < width; i++) old[x + i] = new[x + i];
        x += width - 1;
    }
    if (end == count) return;
    go_to(y, rest);
    set_attributes(0, new[count - 1].pair);
    send_capability(TEXT(clr_eol));
    for (int x = rest; x < count; x++) old[x] = new[x];
}
static void clear_terminal(void) {
    set_attributes(0, 0);
    if (TEXT(clear_screen)) {
        send_capability(TEXT(clear_screen));
        screen->y = screen->x = 0;
    } else {
        screen->y = screen->x = -1;
    }
    for (int y = 0; y < screen->lines; y++)
        for (int x = 0; x < screen->columns; x++) screen->current->_line[y].cells[x] = blank;
}

static void show_cursor(int state) {
    int capability = state == 0   ? CAP_cursor_invisible
                     : state == 1 ? CAP_cursor_normal
                                  : CAP_cursor_visible;
    send_capability(TEXT_AT(capability));
}
API(int, curs_set)(int state) {
    if (!screen || state < 0 || state > 2) return ERR;
    int old = screen->cursor;
    int capability = state == 0   ? CAP_cursor_invisible
                     : state == 1 ? CAP_cursor_normal
                                  : CAP_cursor_visible;
    if (!TEXT_AT(capability)) return ERR;
    if (state != old) show_cursor(state);
    screen->cursor = state;
    flush_output();
    return old < 0 ? 1 : old;
}

// Take the terminal for the program, at the start and after endwin.
static void enter(void) {
    send_capability(TEXT(enter_ca_mode));
    if (screen->keypad) send_capability(TEXT(keypad_xmit));
    if (screen->cursor >= 0 && screen->cursor != 1) show_cursor(screen->cursor);
    if (screen->mouse_mask) show_mouse(1);
    screen->attributes = ~A_ALTCHARSET; // not known
    screen->foreground = screen->background = 0;
    screen->y = screen->x = -1;
    screen->ended = 0;
    screen->current->_clear = 1;
}
API(int, endwin)(void) {
    if (!screen) return ERR;
    if (!screen->ended) {
        set_attributes(0, 0);
        if (screen->mouse_mask) show_mouse(0);
        go_to(screen->lines - 1, 0);
        if (screen->cursor >= 0 && screen->cursor != 1) show_cursor(1);
        if (screen->keypad) send_capability(TEXT(keypad_local));
        send_capability(TEXT(orig_pair));
        send_capability(TEXT(exit_ca_mode));
        if (!TEXT(exit_ca_mode)) send("\r\n");
        screen->ended = 1;
    }
    return reset_shell_mode();
}
API(_Bool, isendwin)(void) { return screen && screen->ended; }

API(int, doupdate)(void) {
    if (!screen) return ERR;
    WINDOW *wanted = screen->wanted;
    if (screen->ended) {
        reset_prog_mode();
        enter();
    }
    if (screen->current->_clear || wanted->_clear) {
        clear_terminal();
        screen->current->_clear = wanted->_clear = 0;
        wtouchln(wanted, 0, screen->lines, 1);
    }
    for (int y = 0; y < screen->lines; y++) {
        // A deleted window leaves marks in the current screen.
        if (wanted->_line[y].first >= 0 || screen->current->_line[y].first >= 0) update_line(y);
        wanted->_line[y].first = wanted->_line[y].last = -1;
        screen->current->_line[y].first = screen->current->_line[y].last = -1;
    }
    if (!wanted->_leaveok) go_to(wanted->_cury, wanted->_curx);
    screen->current->_cury = wanted->_cury;
    screen->current->_curx = wanted->_curx;
    set_attributes(0, 0);
    flush_output();
    return OK;
}

// Copy a part of a window or pad to the wanted screen.
static void show_part(WINDOW *window, int from_y, int from_x, int y, int x, int last_y, int last_x,
                      _Bool everything) {
    WINDOW *wanted = screen->wanted;
    if (last_y > wanted->_maxy) last_y = wanted->_maxy;
    if (last_x > wanted->_maxx) last_x = wanted->_maxx;
    for (int row = y; row <= last_y; row++) {
        struct line *line = &window->_line[from_y + row - y];
        int first = everything ? from_x : line->first, last = everything ? window->_maxx : line->last;
        line->first = line->last = -1;
        if (first < from_x) first = from_x;
        if (first - from_x + x > last_x || first > last) continue;
        if (last - from_x + x > last_x) last = last_x - x + from_x;
        struct cell *target = wanted->_line[row].cells;
        int start = first - from_x + x, end = last - from_x + x;
        memcpy(target + start, line->cells + first, (size_t)(last - first + 1) * sizeof *target);
        if (target[start].text[0] == TAIL) target[start] = window->background;
        if (width_of(target[end].text[0]) == 2 && (end == wanted->_maxx || last == window->_maxx))
            target[end] = window->background;
        mend_wide(target, wanted->_maxx + 1, start, end);
        touch(wanted, row, start, end);
    }
    window->_flags &= ~HAS_MOVED;
    wanted->_leaveok = window->_leaveok;
}
API(int, wnoutrefresh)(WINDOW *window) {
    if (!window || !screen || window->_flags & IS_PAD) return ERR;
    WINDOW *wanted = screen->wanted;
    int top = window->_begy + window->_yoffset;
    show_part(window, 0, 0, top, window->_begx, top + window->_maxy, window->_begx + window->_maxx,
              0);
    if (window->_clear) {
        window->_clear = 0;
        wanted->_clear = 1;
    }
    if (!window->_leaveok) {
        int y = top + window->_cury, x = window->_begx + window->_curx;
        wanted->_cury = (short)(y > wanted->_maxy ? wanted->_maxy : y);
        wanted->_curx = (short)(x > wanted->_maxx ? wanted->_maxx : x);
    }
    return OK;
}
API(int, wrefresh)(WINDOW *window) {
    if (!window || !screen) return ERR;
    if (window == screen->current) {
        // The user wants to see everything again.
        window->_clear = 1;
        return doupdate();
    }
    return wnoutrefresh(window) == ERR ? ERR : doupdate();
}
API(int, pnoutrefresh)(WINDOW *pad, int from_y, int from_x, int y, int x, int last_y, int last_x) {
    if (!pad || !screen || !(pad->_flags & IS_PAD)) return ERR;
    if (from_y < 0) from_y = 0;
    if (from_x < 0) from_x = 0;
    if (y < 0) y = 0;
    if (x < 0) x = 0;
    if (last_y - y > pad->_maxy - from_y) last_y = y + pad->_maxy - from_y;
    if (last_x - x > pad->_maxx - from_x) last_x = x + pad->_maxx - from_x;
    if (from_y > pad->_maxy || from_x > pad->_maxx || last_y < y || last_x < x) return ERR;
    show_part(pad, from_y, from_x, y, x, last_y, last_x, 1);
    pad->_pad.y = (short)from_y;
    pad->_pad.x = (short)from_x;
    pad->_pad.top = (short)y;
    pad->_pad.left = (short)x;
    pad->_pad.bottom = (short)last_y;
    pad->_pad.right = (short)last_x;
    if (!pad->_leaveok && pad->_cury >= from_y && pad->_curx >= from_x &&
        pad->_cury <= from_y + last_y - y && pad->_curx <= from_x + last_x - x)
        wmove(screen->wanted, pad->_cury - from_y + y, pad->_curx - from_x + x);
    return OK;
}
API(int, prefresh)(WINDOW *pad, int from_y, int from_x, int y, int x, int last_y, int last_x) {
    return pnoutrefresh(pad, from_y, from_x, y, x, last_y, last_x) == ERR ? ERR : doupdate();
}
static int show_after(WINDOW *window, int result) {
    if (result == ERR) return ERR;
    if (!(window->_flags & IS_PAD)) return wrefresh(window);
    return prefresh(window, window->_pad.y, window->_pad.x, window->_pad.top, window->_pad.left,
                    window->_pad.bottom, window->_pad.right);
}
int wadd_wch(WINDOW *window, const struct wide_cell *wide);
API(int, wechochar)(WINDOW *window, chtype character) {
    return show_after(window, waddch(window, character));
}
API(int, pechochar)(WINDOW *pad, chtype character) { return wechochar(pad, character); }
API(int, wecho_wchar)(WINDOW *window, const struct wide_cell *wide) {
    return show_after(window, wadd_wch(window, wide));
}
API(int, pecho_wchar)(WINDOW *pad, const struct wide_cell *wide) { return wecho_wchar(pad, wide); }

// Draw lines again although they did not change, because something else did.
API(int, wredrawln)(WINDOW *window, int first, int count) {
    if (!window || !screen || first < 0) return ERR;
    static const struct cell unknown = {0, {-2}, -2};
    for (int i = first; i < first + count && i <= window->_maxy; i++) {
        int y = window->_begy + i;
        for (int x = window->_begx; y <= screen->current->_maxy && x <= window->_begx + window->_maxx;
             x++)
            if (x <= screen->current->_maxx) screen->current->_line[y].cells[x] = unknown;
    }
    return wtouchln(window, first, count, 1);
}
API(int, redrawwin)(WINDOW *window) {
    return window ? wredrawln(window, 0, window->_maxy + 1) : ERR;
}

static int signal_user(int wished, int otherwise) {
    if (!screen) return ERR;
    const char *text = TEXT_AT(wished) ? TEXT_AT(wished) : TEXT_AT(otherwise);
    send_capability(text);
    flush_output();
    return text ? OK : ERR;
}
API(int, beep)(void) { return signal_user(CAP_bell, CAP_flash_screen); }
API(int, flash)(void) { return signal_user(CAP_flash_screen, CAP_bell); }
API(int, mvcur)(int old_y, int old_x, int y, int x) {
    (void)old_y, (void)old_x;
    if (!screen || y < 0 || x < 0 || y >= screen->lines || x >= screen->columns) return ERR;
    screen->y = screen->x = -1;
    go_to(y, x);
    flush_output();
    return OK;
}

// Starting and ending.
static void use(SCREEN *new) {
    SP = screen = new;
    cur_term = new ? new->terminal : NULL;
    stdscr = new ? new->standard : NULL;
    curscr = new ? new->current : NULL;
    newscr = new ? new->wanted : NULL;
    if (!new) return;
    LINES = new->lines;
    COLS = new->columns;
    COLORS = new->color_count;
    COLOR_PAIRS = new->pair_count;
}
API(SCREEN *, set_term)(SCREEN *new) {
    SCREEN *old = screen;
    use(new);
    return old;
}
API(void, delscreen)(SCREEN *old) {
    if (!old) return;
    SCREEN *other = old == screen ? NULL : screen;
    use(old);
    while (old->windows) {
        WINDOW *window = old->windows;
        // Subwindows go first, because the list starts with the newest.
        free_window(window);
    }
    for (int i = 0; i < old->key_count; i++)
        if (old->keys[i].ours) free((char *)old->keys[i].text);
    free(old->keys);
    free(old->pairs);
    free(old->colors);
    free_terminal(old->terminal);
    free(old);
    use(other);
}
API(SCREEN *, newterm)(const char *name, FILE *out, FILE *in) {
    SCREEN *before = screen;
    int error;
    if (setupterm(name, fileno(out), &error) == ERR) return NULL;
    SCREEN *new = calloc(1, sizeof *new);
    if (!new) return NULL;
    new->terminal = cur_term;
    new->in = fileno(in);
    new->out = fileno(out);
    new->out_stream = out;
    new->lines = LINES;
    new->columns = COLS;
    new->echo = new->newline = new->meta = 1;
    new->cursor = -1;
    new->click_time = 166;
    new->standard_pair = (struct color_pair){-1, -1};
    fflush(out);
    screen = new; // windows register with it
    new->current = new_window(LINES, COLS, 0, 0, 0);
    new->wanted = new_window(LINES, COLS, 0, 0, 0);
    new->standard = new_window(LINES, COLS, 0, 0, 0);
    if (!new->current || !new->wanted || !new->standard) {
        delscreen(new);
        use(before);
        return NULL;
    }
    use(new);
    set_up_shapes();
    read_keys();
    // Keys arrive at once and unchanged, and curses itself shows them.
    enum { ECHO = 8, ECHONL = 0x10, INLCR = 0x40, IGNCR = 0x80, ICRNL = 0x100, ONLCR = 2 };
    struct termios *settings = &cur_term->Nttyb;
    settings->local &= ~(unsigned long)(ECHO | ECHONL);
    settings->input &= ~(unsigned long)(INLCR | IGNCR | ICRNL);
    settings->output &= ~(unsigned long)ONLCR;
    cbreak();
    new->saved = cur_term->Nttyb;
    handle_signals();
    enter();
    flush_output();
    return new;
}
API(WINDOW *, initscr)(void) {
    static _Bool started;
    extern FILE *__stdoutp, *__stdinp;
    if (started && screen) return stdscr;
    started = 1;
    const char *name = getenv("TERM");
    if (!name || !*name) name = "unknown";
    if (!newterm(name, __stdoutp, __stdinp)) {
        char text[300];
        int size = snprintf(text, sizeof text, "Error opening terminal: %.200s.\n", name);
        write(2, text, (size_t)size);
        exit(1);
    }
    // The first update clears the screen, also if nothing was drawn.
    wtouchln(screen->wanted, 0, screen->lines, 1);
    return stdscr;
}

// A new size of the terminal. Windows that reached its end still do.
static void follow_size(WINDOW *window, int old_lines, int old_columns) {
    int lines = window->_maxy + 1, columns = window->_maxx + 1;
    if (window->_flags & (IS_PAD | SUBWINDOW)) return;
    if (window->_begy + lines >= old_lines) lines = screen->lines - window->_begy;
    if (window->_begx + columns >= old_columns) columns = screen->columns - window->_begx;
    if (lines < 1) {
        lines = window->_maxy + 1 < screen->lines ? window->_maxy + 1 : screen->lines;
        window->_begy = (short)(screen->lines - lines);
    }
    if (columns < 1) {
        columns = window->_maxx + 1 < screen->columns ? window->_maxx + 1 : screen->columns;
        window->_begx = (short)(screen->columns - columns);
    }
    resize_cells(window, lines, columns);
}
API(_Bool, is_term_resized)(int lines, int columns) {
    return screen && lines > 0 && columns > 0 &&
           (lines != screen->lines || columns != screen->columns);
}
API(int, resize_term)(int lines, int columns) {
    if (!screen || lines <= 0 || columns <= 0) return ERR;
    if (!is_term_resized(lines, columns)) return OK;
    int old_lines = screen->lines, old_columns = screen->columns;
    LINES = screen->lines = lines;
    COLS = screen->columns = columns;
    for (WINDOW *window = screen->windows; window; window = window->next)
        follow_size(window, old_lines, old_columns);
    screen->current->_clear = 1;
    screen->y = screen->x = -1;
    return OK;
}
API(int, resizeterm)(int lines, int columns) {
    if (!is_term_resized(lines, columns)) return screen ? OK : ERR;
    if (resize_term(lines, columns) == ERR) return ERR;
    return ungetch(KEY_RESIZE);
}

API(const char *, curses_version)(void) { return "ncurses 6.0.20150808"; }
API(_Bool, has_ic)(void) {
    return cur_term && (TEXT(insert_character) || TEXT(parm_ich) || TEXT(enter_insert_mode)) &&
           (TEXT(delete_character) || TEXT(parm_dch));
}
API(_Bool, has_il)(void) {
    return cur_term && (TEXT(insert_line) || TEXT(parm_insert_line)) &&
           (TEXT(delete_line) || TEXT(parm_delete_line));
}
