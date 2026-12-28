// Keys and the mouse, the modes of the terminal, and the signals that belong
// to it.
#include "Curses.h"

EXPORT int ESCDELAY = 1000;
API(int, set_escdelay)(int milliseconds) {
    if (milliseconds < 0) return ERR;
    ESCDELAY = milliseconds;
    return OK;
}
API(int, get_escdelay)(void) { return ESCDELAY; }
API(int, set_tabsize)(int size) {
    if (size <= 0) return ERR;
    TABSIZE = size;
    return OK;
}

API(int, napms)(int milliseconds) {
    struct timespec time = {milliseconds / 1000, milliseconds % 1000 * 1000000L};
    nanosleep(&time, NULL);
    return OK;
}

// The keys of the terminal. Those with modifiers only have extended names, and
// get codes after the usual ones.
static void add_key(const char *text, int code, _Bool ours) {
    struct key *keys = realloc(screen->keys, (size_t)(screen->key_count + 1) * sizeof *keys);
    if (!keys) return;
    keys[screen->key_count++] = (struct key){text, code, ours, 0};
    screen->keys = keys;
}
void read_keys(void) {
    static const short codes[] = {
#define BOOLEAN(name, info, cap)
#define NUMBER(name, info, cap)
#define STRING(name, info, cap, key) key,
#include "Capabilities.def"
    };
    for (int i = 0; i < STRING_COUNT; i++)
        if (codes[i] && TEXT_AT(i) && *TEXT_AT(i)) add_key(TEXT_AT(i), codes[i], 0);
    char **names = cur_term->ext_Names + cur_term->ext_Booleans + cur_term->ext_Numbers;
    for (int i = 0; i < cur_term->ext_Strings; i++) {
        const char *text = TEXT_AT(STRING_COUNT + i);
        if (names[i][0] == 'k' && text && *text) add_key(text, KEY_MAX + 1 + i, 0);
    }
}
// Removes the key with this text or code.
static int remove_keys(const char *text, int code) {
    int kept = 0, count = screen->key_count;
    for (int i = 0; i < count; i++) {
        struct key key = screen->keys[i];
        if (text ? !strcmp(key.text, text) : key.code == code) {
            if (key.ours) free((char *)key.text);
        } else {
            screen->keys[kept++] = key;
        }
    }
    screen->key_count = kept;
    return kept < count ? OK : ERR;
}
API(int, define_key)(const char *text, int code) {
    if (!screen || (!text && code <= 0)) return ERR;
    if (!text) return remove_keys(NULL, code);
    int removed = remove_keys(text, 0);
    if (code <= 0) return removed;
    char *copy = strdup(text);
    if (!copy) return ERR;
    add_key(copy, code, 1);
    return OK;
}
API(int, key_defined)(const char *text) {
    if (!screen || !text) return ERR;
    int longer = 0;
    for (int i = 0; i < screen->key_count; i++) {
        if (!strcmp(screen->keys[i].text, text)) return screen->keys[i].code;
        if (!strncmp(screen->keys[i].text, text, strlen(text))) longer = -1;
    }
    return longer;
}
API(int, keyok)(int code, _Bool on) {
    int result = ERR;
    for (int i = 0; screen && i < screen->key_count; i++)
        if (screen->keys[i].code == code) screen->keys[i].off = !on, result = OK;
    return result;
}
API(int, has_key)(int code) {
    for (int i = 0; screen && i < screen->key_count; i++)
        if (screen->keys[i].code == code) return 1;
    return 0;
}
API(char *, keybound)(int code, int count) {
    for (int i = 0; screen && i < screen->key_count; i++)
        if (screen->keys[i].code == code && !count--) return strdup(screen->keys[i].text);
    return NULL;
}

static const struct {
    short code;
    char name[14];
} key_names[] = {
    {0401, "BREAK"},     {0402, "DOWN"},      {0403, "UP"},        {0404, "LEFT"},
    {0405, "RIGHT"},     {0406, "HOME"},      {0407, "BACKSPACE"}, {0510, "DL"},
    {0511, "IL"},        {0512, "DC"},        {0513, "IC"},        {0514, "EIC"},
    {0515, "CLEAR"},     {0516, "EOS"},       {0517, "EOL"},       {0520, "SF"},
    {0521, "SR"},        {0522, "NPAGE"},     {0523, "PPAGE"},     {0524, "STAB"},
    {0525, "CTAB"},      {0526, "CATAB"},     {0527, "ENTER"},     {0530, "SRESET"},
    {0531, "RESET"},     {0532, "PRINT"},     {0533, "LL"},        {0534, "A1"},
    {0535, "A3"},        {0536, "B2"},        {0537, "C1"},        {0540, "C3"},
    {0541, "BTAB"},      {0542, "BEG"},       {0543, "CANCEL"},    {0544, "CLOSE"},
    {0545, "COMMAND"},   {0546, "COPY"},      {0547, "CREATE"},    {0550, "END"},
    {0551, "EXIT"},      {0552, "FIND"},      {0553, "HELP"},      {0554, "MARK"},
    {0555, "MESSAGE"},   {0556, "MOVE"},      {0557, "NEXT"},      {0560, "OPEN"},
    {0561, "OPTIONS"},   {0562, "PREVIOUS"},  {0563, "REDO"},      {0564, "REFERENCE"},
    {0565, "REFRESH"},   {0566, "REPLACE"},   {0567, "RESTART"},   {0570, "RESUME"},
    {0571, "SAVE"},      {0572, "SBEG"},      {0573, "SCANCEL"},   {0574, "SCOMMAND"},
    {0575, "SCOPY"},     {0576, "SCREATE"},   {0577, "SDC"},       {0600, "SDL"},
    {0601, "SELECT"},    {0602, "SEND"},      {0603, "SEOL"},      {0604, "SEXIT"},
    {0605, "SFIND"},     {0606, "SHELP"},     {0607, "SHOME"},     {0610, "SIC"},
    {0611, "SLEFT"},     {0612, "SMESSAGE"},  {0613, "SMOVE"},     {0614, "SNEXT"},
    {0615, "SOPTIONS"},  {0616, "SPREVIOUS"}, {0617, "SPRINT"},    {0620, "SREDO"},
    {0621, "SREPLACE"},  {0622, "SRIGHT"},    {0623, "SRSUME"},    {0624, "SSAVE"},
    {0625, "SSUSPEND"},  {0626, "SUNDO"},     {0627, "SUSPEND"},   {0630, "UNDO"},
    {0631, "MOUSE"},     {0632, "RESIZE"},
};
API(const char *, keyname)(int code) {
    // Programs keep the texts, so each key has its own.
    static char bytes[256][6], functions[64][12], others[sizeof key_names / sizeof *key_names][18];
    if (code < 0) return code == ERR ? "-1" : NULL;
    if (code < 256) {
        const char *plain = unctrl((chtype)code & 127), *mark = code < 128 ? "" : "M-";
        snprintf(bytes[code], sizeof *bytes, "%s%s", mark, plain);
        return bytes[code];
    }
    int function = code - KEY_F0;
    if (function >= 0 && function < 64) {
        snprintf(functions[function], sizeof *functions, "KEY_F(%d)", function);
        return functions[function];
    }
    for (size_t i = 0; i < sizeof key_names / sizeof *key_names; i++) {
        if (key_names[i].code != code) continue;
        snprintf(others[i], sizeof *others, "KEY_%s", key_names[i].name);
        return others[i];
    }
    int more = code - KEY_MAX - 1;
    if (cur_term && more >= 0 && more < cur_term->ext_Strings)
        return cur_term->ext_Names[cur_term->ext_Booleans + cur_term->ext_Numbers + more];
    return NULL;
}
API(const char *, key_name)(int character) {
    static char text[5];
    if (character < 128) return keyname(character);
    text[encode(character, text)] = 0;
    return text;
}

// The modes of the terminal.
enum { VMIN = 16, VTIME = 17, ISIG = 0x80, ICANON = 0x100, IEXTEN = 0x400 };
enum { BRKINT = 2, PARMRK = 8, ICRNL = 0x100, IXON = 0x200, ONLCR = 2 };
static int apply(void) { return reset_prog_mode(); }
static int set_waiting(int mode) {
    if (!screen) return ERR;
    struct termios *settings = &cur_term->Nttyb;
    screen->cbreak = mode;
    if (mode) {
        settings->local &= ~(unsigned long)ICANON;
        settings->characters[VMIN] = 1;
        settings->characters[VTIME] = 0;
    } else {
        settings->local |= ICANON;
        settings->characters[VMIN] = cur_term->Ottyb.characters[VMIN];
        settings->characters[VTIME] = cur_term->Ottyb.characters[VTIME];
    }
    return apply();
}
API(int, cbreak)(void) {
    if (screen) cur_term->Nttyb.input &= ~(unsigned long)ICRNL;
    return set_waiting(1);
}
API(int, nocbreak)(void) {
    if (screen) cur_term->Nttyb.input |= ICRNL; // or Enter would not end a line
    return set_waiting(0);
}
API(int, halfdelay)(int tenths) {
    return tenths < 1 || tenths > 255 ? ERR : set_waiting(tenths + 1);
}
API(int, raw)(void) {
    if (!screen) return ERR;
    screen->raw = 1;
    cur_term->Nttyb.local &= ~(unsigned long)(ISIG | IEXTEN);
    cur_term->Nttyb.input &= ~(unsigned long)(IXON | BRKINT | PARMRK);
    return set_waiting(1);
}
API(int, noraw)(void) {
    if (!screen) return ERR;
    screen->raw = 0;
    cur_term->Nttyb.local |= ISIG | (cur_term->Ottyb.local & IEXTEN);
    cur_term->Nttyb.input |= cur_term->Ottyb.input & (IXON | BRKINT | PARMRK);
    return set_waiting(0);
}
#define SWITCH(name, field, value)                                                                 \
    API(int, name)(void) {                                                                         \
        if (!screen) return ERR;                                                                   \
        screen->field = value;                                                                     \
        return OK;                                                                                 \
    }
SWITCH(echo, echo, 1)
SWITCH(noecho, echo, 0)
SWITCH(nl, newline, 1)
SWITCH(nonl, newline, 0)
API(int, meta)(WINDOW *window, _Bool on) {
    (void)window;
    if (!screen) return ERR;
    screen->meta = on;
    return OK;
}
API(int, intrflush)(WINDOW *window, _Bool on) {
    enum { NOFLSH = 0x80000000u };
    (void)window;
    if (!screen) return ERR;
    if (on) {
        cur_term->Nttyb.local &= ~(unsigned long)NOFLSH;
    } else {
        cur_term->Nttyb.local |= NOFLSH;
    }
    return apply();
}
API(void, qiflush)(void) { intrflush(NULL, 1); }
API(void, noqiflush)(void) { intrflush(NULL, 0); }
API(int, savetty)(void) {
    if (!screen) return ERR;
    screen->saved = cur_term->Nttyb;
    return OK;
}
API(int, resetty)(void) {
    if (!screen) return ERR;
    cur_term->Nttyb = screen->saved;
    return apply();
}
void set_keypad(_Bool on) {
    if (screen->keypad == on) return;
    screen->keypad = on;
    send_capability(on ? TEXT(keypad_xmit) : TEXT(keypad_local));
    flush_output();
}
API(int, keypad)(WINDOW *window, _Bool on) {
    if (!window || !screen) return ERR;
    window->_use_keypad = on;
    if (!screen->ended) {
        set_keypad(on);
    } else {
        screen->keypad = on;
    }
    return OK;
}
API(int, typeahead)(int fd) {
    (void)fd; // an update is never cut short
    return screen ? OK : ERR;
}
API(int, flushinp)(void) {
    int tcflush(int fd, int which);
    if (!screen) return ERR;
    screen->queued = 0;
    tcflush(screen->in, 1);
    return OK;
}

// Signals. A handler only notes a new size; getch acts on it.
struct action {
    void (*handler)(int);
    uint32_t mask;
    int flags;
};
int sigaction(int signal, const struct action *new, struct action *old);
int kill(int process, int signal);
enum { SIGINT = 2, SIGTERM = 15, SIGTSTP = 18, SIGTTOU = 22, SIGWINCH = 28 };
enum { SIG_BLOCK = 1, SIG_UNBLOCK = 2, SIG_SETMASK = 3 };
static volatile int size_changed;

static void note_size(int signal) {
    (void)signal;
    size_changed = 1;
}
static void leave(int signal) {
    (void)signal;
    if (screen && !screen->ended) endwin();
    _exit(1);
}
// Ctrl-Z: give the terminal back, stop, and take it again.
static void stop(int signal) {
    int saved = errno;
    struct action usual = {0}, old;
    uint32_t mask = 1u << (signal - 1), before, output = 1u << (SIGTTOU - 1);
    _Bool ended = !screen || screen->ended;
    // The shell may have the terminal already, and that must not stop us here.
    sigprocmask(SIG_BLOCK, &output, &before);
    if (!ended) endwin();
    sigprocmask(SIG_SETMASK, &before, NULL);
    sigaction(signal, &usual, &old);
    sigprocmask(SIG_UNBLOCK, &mask, &before);
    kill((int)getpid(), signal);
    sigprocmask(SIG_SETMASK, &before, NULL);
    sigaction(signal, &old, NULL);
    if (!ended) {
        size_changed = 1;
        doupdate();
    }
    errno = saved;
}
static void handle(int signal, void (*handler)(int)) {
    struct action old, new = {handler, 0, 0};
    if (sigaction(signal, NULL, &old) == 0 && !old.handler) sigaction(signal, &new, NULL);
}
void handle_signals(void) {
    handle(SIGINT, leave);
    handle(SIGTERM, leave);
    handle(SIGTSTP, stop);
    handle(SIGWINCH, note_size);
}
static void check_size(void) {
    if (!size_changed) return;
    size_changed = 0;
    unsigned short size[4];
    if (ioctl(screen->out, TIOCGWINSZ, size) == 0 && size[0] && size[1])
        resizeterm(size[0], size[1]);
}

// The queue. New bytes go to the end, and ungetch puts codes at the front.
static void enqueue(int code) {
    if (screen->queued < QUEUE_SIZE) screen->queue[screen->queued++] = code;
}
static int dequeue(int count) {
    int first = screen->queue[0];
    screen->queued -= count;
    memmove(screen->queue, screen->queue + count, (size_t)screen->queued * sizeof(int));
    return first;
}
enum { BYTE = 1 << 24 }; // from the terminal, so it can be a part of a key
API(int, ungetch)(int code) {
    if (!screen || screen->queued == QUEUE_SIZE) return ERR;
    memmove(screen->queue + 1, screen->queue, (size_t)screen->queued++ * sizeof(int));
    screen->queue[0] = code;
    return OK;
}
API(int, unget_wch)(int character) {
    if (is_unicode() && character >= 128) {
        char bytes[4];
        int size = encode(character, bytes);
        while (size--)
            if (ungetch((unsigned char)bytes[size]) == ERR) return ERR;
        return OK;
    }
    return ungetch(character);
}

// Wait for bytes, for at most this time or for good with -1. Returns 0 if
// nothing came.
static int fetch(int milliseconds) {
    struct {
        int fd;
        short events, happened;
    } wait = {screen->in, 1, 0}; // POLLIN
    int poll(void *files, unsigned count, int timeout);
    if (size_changed || poll(&wait, 1, milliseconds) <= 0) return 0;
    unsigned char bytes[64];
    size_t room = (size_t)(QUEUE_SIZE - screen->queued);
    ssize_t count = read(screen->in, bytes, room < sizeof bytes ? room : sizeof bytes);
    for (ssize_t i = 0; i < count; i++) enqueue(bytes[i] | BYTE);
    return count > 0;
}

// Find the key that the queue starts with. Returns its code and size, or 0,
// and tells whether more bytes could make one.
static int match(int *size, _Bool *longer) {
    int best = 0;
    *longer = 0;
    *size = 0;
    for (int i = 0; i < screen->key_count; i++) {
        const struct key *key = &screen->keys[i];
        int at = 0;
        if (key->off) continue;
        while (key->text[at] && at < screen->queued &&
               screen->queue[at] == ((unsigned char)key->text[at] | BYTE))
            at++;
        if (!key->text[at]) {
            if (at > *size) *size = at, best = key->code;
        } else if (at == screen->queued) {
            *longer = 1;
        }
    }
    return best;
}

// The mouse. xterm sends the button, column and line as three characters, or
// as numbers after a `<`, with an M or m at the end.
void show_mouse(_Bool on) {
    int index = find_extension("XM");
    if (index >= 0 && TEXT_AT(index)) {
        send_capability(tparm(TEXT_AT(index), (long)on));
    } else {
        send(on ? "\33[?1000h" : "\33[?1000l");
    }
    flush_output();
}
enum { RELEASED = 1, PRESSED = 2, CLICKED = 4, DOUBLE = 8, TRIPLE = 16, MOTION = 8 };
// Events have five bits for each button, and shift and so on behind the fifth.
// Older programs have six bits, and four buttons.
static uint32_t button_mask(int button, int event) { return (uint32_t)event << ((button - 1) * 5); }
static int next_byte(int at) {
    while (at >= screen->queued)
        if (!fetch(ESCDELAY)) return -1;
    return screen->queue[at] & 255;
}
static int read_mouse(const char *start, int used, struct mouse_event *event, int *event_kind) {
    int values[3] = {0}, last = 0;
    if (start[strlen(start) - 1] == '<') {
        for (int i = 0; i < 3;) {
            int byte = next_byte(used++);
            if (byte < 0) return 0;
            if (isdigit(byte)) {
                values[i] = values[i] * 10 + byte - '0';
            } else {
                last = byte;
                i++;
            }
        }
    } else {
        for (int i = 0; i < 3; i++) {
            int byte = next_byte(used++);
            if (byte < 0) return 0;
            values[i] = byte - 32;
        }
    }
    dequeue(used);
    int code = values[0], button = (code & 3) + 1;
    *event_kind = last == 'm' ? RELEASED : PRESSED;
    if (code & 64) button += 3; // the wheel: the fourth button up, the fifth down
    if (!(code & 64) && button == 4) {
        // Older protocol: any button was released.
        button = screen->pressed.id ? screen->pressed.id : 1;
        *event_kind = RELEASED;
    }
    *event = (struct mouse_event){0, values[1] - 1, values[2] - 1, 0, 0};
    event->buttons = code & 32 ? button_mask(6, MOTION) : button_mask(button, *event_kind);
    event->buttons |= button_mask(6, (code & 16) >> 4 | (code & 4) >> 1 | (code & 8) >> 1);
    if (*event_kind == PRESSED && !(code & 32)) screen->pressed.id = (short)button;
    return button;
}
static const char *mouse_start(void) {
    return TEXT(key_mouse) ? TEXT(key_mouse) : "\33[M";
}
static _Bool mouse_waits(void) {
    int size;
    _Bool longer;
    while (match(&size, &longer) != KEY_MOUSE) {
        if (size || !longer || !fetch(screen->click_time)) {
            if (!screen->queued && fetch(screen->click_time)) continue;
            return 0;
        }
    }
    return 1;
}
// Returns whether the program wants to know about what the mouse did.
static _Bool take_mouse(int size) {
    struct mouse_event event, next;
    int kind, next_kind, clicks = 0;
    int button = read_mouse(mouse_start(), size, &event, &kind);
    if (!button) return 0;
    uint32_t clicking = button_mask(button, CLICKED | DOUBLE | TRIPLE) & screen->mouse_mask;
    uint32_t modifiers = event.buttons & button_mask(6, 7);
    // Press and release within a moment are a click.
    while (kind == PRESSED && button <= 3 && clicking && clicks < 3 && mouse_waits()) {
        read_mouse(mouse_start(), (int)strlen(mouse_start()), &next, &next_kind);
        if (next_kind != RELEASED) break;
        clicks++;
        if (clicks == 3 || !(clicking & button_mask(button, clicks == 1 ? DOUBLE | TRIPLE : TRIPLE)) ||
            !mouse_waits())
            break;
        read_mouse(mouse_start(), (int)strlen(mouse_start()), &next, &next_kind);
    }
    if (clicks) event.buttons = button_mask(button, CLICKED << (clicks - 1)) | modifiers;
    if (!(event.buttons & ~modifiers & screen->mouse_mask)) return 0;
    if (screen->event_count == EVENTS) {
        memmove(screen->events, screen->events + 1, (EVENTS - 1) * sizeof event);
        screen->event_count--;
    }
    screen->events[screen->event_count++] = event;
    return 1;
}
// Between our bits and those of older programs.
static uint32_t to_old(uint32_t mask) {
    uint32_t old = 0;
    for (int i = 0; i < 4; i++) old |= (mask >> i * 5 & 31) << i * 6;
    return old | (mask >> 25 & 15) << 24;
}
static uint32_t from_old(uint32_t mask) {
    uint32_t new = 0;
    for (int i = 0; i < 4; i++) new |= (mask >> i * 6 & 31) << i * 5;
    return new | (mask >> 24 & 15) << 25;
}
static uint32_t choose_events(uint32_t mask) {
    uint32_t old = screen->mouse_mask;
    screen->mouse_mask = mask;
    if (!old != !mask) show_mouse(mask != 0);
    return old;
}
static int take_event(struct mouse_event *event) {
    if (!screen || !event || !screen->event_count) return ERR;
    *event = screen->events[0];
    memmove(screen->events, screen->events + 1, (size_t)--screen->event_count * sizeof *event);
    return OK;
}
static int return_event(const struct mouse_event *event) {
    if (!screen || !event || screen->event_count == EVENTS) return ERR;
    memmove(screen->events + 1, screen->events, (size_t)screen->event_count++ * sizeof *event);
    screen->events[0] = *event;
    return ungetch(KEY_MOUSE);
}
EXPORT uint32_t mousemask(uint32_t mask, uint32_t *old) {
    if (!screen) return 0;
    uint32_t before = to_old(choose_events(from_old(mask)));
    if (old) *old = before;
    return mask;
}
EXPORT int getmouse(struct mouse_event *event) {
    if (take_event(event) == ERR) return ERR;
    event->buttons = to_old(event->buttons);
    return OK;
}
EXPORT int ungetmouse(struct mouse_event *event) {
    if (!event) return ERR;
    struct mouse_event new = *event;
    new.buttons = from_old(new.buttons);
    return return_event(&new);
}
uint32_t mousemask_60(uint32_t mask, uint32_t *old) __asm__("_mousemask$NCURSES60");
EXPORT uint32_t mousemask_60(uint32_t mask, uint32_t *old) {
    if (!screen) return 0;
    uint32_t before = choose_events(mask);
    if (old) *old = before;
    return mask;
}
int getmouse_60(struct mouse_event *event) __asm__("_getmouse$NCURSES60");
EXPORT int getmouse_60(struct mouse_event *event) { return take_event(event); }
int ungetmouse_60(struct mouse_event *event) __asm__("_ungetmouse$NCURSES60");
EXPORT int ungetmouse_60(struct mouse_event *event) { return return_event(event); }
API(_Bool, has_mouse)(void) { return screen && TEXT(key_mouse); }
API(int, mouseinterval)(int milliseconds) {
    if (!screen) return ERR;
    int old = screen->click_time;
    if (milliseconds >= 0) screen->click_time = milliseconds;
    return old;
}

// The next key: a byte, or a code above 255. `wide` puts the bytes of a
// character together.
static int next_key(WINDOW *window, _Bool wide) {
    if (is_wintouched(window) || window->_flags & HAS_MOVED)
        if (!(window->_flags & IS_PAD)) wrefresh(window);
    flush_output();
    int delay = window->_delay;
    if (delay < 0 && screen->cbreak > 1) delay = (screen->cbreak - 1) * 100;
    for (;;) {
        if (!screen->queued && !fetch(delay)) {
            check_size();
            if (!screen->queued) return ERR;
        }
        int first = screen->queue[0];
        if (!(first & BYTE)) return dequeue(1);
        first &= 255;
        if (window->_use_keypad) {
            int size;
            _Bool longer;
            int code = match(&size, &longer);
            while (longer && fetch(window->_notimeout ? -1 : ESCDELAY)) code = match(&size, &longer);
            if (code == KEY_MOUSE && screen->mouse_mask) {
                if (take_mouse(size)) return code;
                continue;
            }
            if (code) {
                dequeue(size);
                return code;
            }
        }
        if (wide && is_unicode() && first >= 128) {
            unsigned char bytes[4];
            int count = 0, character, used = 0;
            while (!used && count < 4) {
                int byte = next_byte(count);
                if (byte < 0) break;
                bytes[count++] = (unsigned char)byte;
                used = decode(bytes, count, &character);
            }
            if (used > 0) {
                dequeue(used);
                return character | BYTE;
            }
        }
        dequeue(1);
        if (!screen->meta) first &= 127;
        if (first == '\r' && screen->newline) first = '\n';
        return wide ? first | BYTE : first;
    }
}
static void show_key(WINDOW *window, int character) {
    if (!screen->echo || window->_flags & IS_PAD) return;
    if (character < 128) {
        waddch(window, (chtype)character);
    } else {
        char bytes[5] = {(char)character};
        if (is_unicode()) encode(character, bytes);
        waddnstr(window, bytes, -1);
    }
    wrefresh(window);
}
API(int, wgetch)(WINDOW *window) {
    if (!window || !screen) return ERR;
    int code = next_key(window, 0);
    if (code >= 0 && code < 256 && code != 0) {
        // One byte of a larger character is not shown before the rest.
        if (code < 128 || !is_unicode()) {
            show_key(window, code);
        } else if (screen->echo) {
            waddch(window, (chtype)code);
        }
    }
    return code;
}
API(int, wget_wch)(WINDOW *window, int *result) {
    if (!window || !screen) return ERR;
    int code = next_key(window, 1);
    if (code == ERR) return ERR;
    if (code & BYTE) {
        *result = code & ~BYTE;
        show_key(window, *result);
        return OK;
    }
    *result = code;
    return code >= 256 ? 0400 : OK; // KEY_CODE_YES
}

// Read a line that the user can correct.
static int read_line(WINDOW *window, int *text, int room) {
    _Bool echo = screen->echo;
    int waiting = screen->cbreak, count = 0, code, result = OK;
    short start_y = window->_cury, start_x = window->_curx;
    screen->echo = 0;
    if (!waiting) cbreak();
    for (;;) {
        int kind = wget_wch(window, &code);
        if (kind == ERR) {
            result = ERR;
            break;
        }
        if (kind == OK && (code == '\n' || code == '\r')) break;
        if (kind != OK && (code == KEY_ENTER || code == KEY_RESIZE)) {
            if (code == KEY_RESIZE) result = KEY_RESIZE;
            break;
        }
        _Bool erase = kind == OK ? code == (unsigned char)erasechar() || code == '\b'
                                 : code == KEY_BACKSPACE || code == KEY_LEFT;
        _Bool kill_all = kind == OK && code == (unsigned char)killchar();
        if (erase || kill_all) {
            if (!count) beep();
            count = kill_all || !count ? 0 : count - 1;
        } else if (kind != OK || (room >= 0 && count == room)) {
            beep();
            continue;
        } else {
            text[count++] = code;
        }
        if (!echo) continue;
        // Show the line again from where it started.
        if (erase || kill_all) {
            short old_y = window->_cury, old_x = window->_curx;
            wmove(window, start_y, start_x);
            waddnwstr(window, text, count);
            short y = window->_cury, x = window->_curx;
            while (window->_cury < old_y || (window->_cury == old_y && window->_curx < old_x))
                if (waddch(window, ' ') == ERR) break;
            wmove(window, y, x);
        } else {
            int y = window->_cury;
            waddnwstr(window, text + count - 1, 1);
            // The window scrolled, and the start with it.
            if (y == window->_cury && window->_curx < start_x && start_y) start_y--;
        }
        wrefresh(window);
    }
    text[count] = 0;
    screen->echo = echo;
    if (!waiting) nocbreak();
    if (echo && result == OK) {
        waddch(window, '\n');
        wrefresh(window);
    }
    return result;
}
API(int, wgetn_wstr)(WINDOW *window, int *text, int size) {
    return window && screen && text ? read_line(window, text, size) : ERR;
}
API(int, wgetnstr)(WINDOW *window, char *text, int size) {
    enum { USUAL = 1023 };
    if (!window || !screen || !text) return ERR;
    int room = size >= 0 ? size : USUAL;
    int *line = malloc(((size_t)room + 1) * sizeof *line);
    if (!line) return ERR;
    int result = read_line(window, line, room), written = 0;
    for (int i = 0; line[i]; i++) {
        char bytes[4] = {(char)line[i]};
        int length = is_unicode() ? encode(line[i], bytes) : 1;
        if (written + length > room) break;
        memcpy(text + written, bytes, (size_t)length);
        written += length;
    }
    text[written] = 0;
    free(line);
    return result;
}
