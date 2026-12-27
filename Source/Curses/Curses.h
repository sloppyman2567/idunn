// Shared declarations of Idunn's libncurses, our own implementation of curses
// and terminfo. Values and structures that programs see through the macros in
// the macOS headers have the macOS layout.
#pragma once

#include "../LibSystem/LibSystem.h"

// macOS 15 gave the functions a second name. Both mean the same function here;
// the few whose structures differ have their own version.
#define SECOND_NAME(name)                                                                          \
    __asm__(".globl _" #name "$NCURSES60\n.set _" #name "$NCURSES60, _" #name);
#define API(type, name)                                                                            \
    SECOND_NAME(name)                                                                              \
    EXPORT type name

#define OK 0
#define ERR (-1)

typedef uint32_t chtype; // a byte, a color pair and attributes
typedef uint32_t attr_t;
#define ATTRIBUTE(bit) (1u << ((bit) + 8))
#define A_CHARTEXT 0xffu
#define A_COLOR 0xff00u
#define A_ATTRIBUTES (~A_CHARTEXT)
#define A_STANDOUT ATTRIBUTE(8)
#define A_UNDERLINE ATTRIBUTE(9)
#define A_REVERSE ATTRIBUTE(10)
#define A_BLINK ATTRIBUTE(11)
#define A_DIM ATTRIBUTE(12)
#define A_BOLD ATTRIBUTE(13)
#define A_ALTCHARSET ATTRIBUTE(14)
#define A_INVIS ATTRIBUTE(15)
#define A_PROTECT ATTRIBUTE(16)
#define A_ITALIC ATTRIBUTE(23)
#define COLOR_PAIR(pair) ((chtype)(pair) << 8 & A_COLOR)

enum { CELL_CHARACTERS = 5 };
// What programs pass as cchar_t. The color pair is part of the attributes.
struct wide_cell {
    attr_t attributes;
    int text[CELL_CHARACTERS];
};
// Newer programs have room for a larger color pair behind it.
struct wide_cell_60 {
    struct wide_cell cell;
    int pair;
};

// One place of a window: a character with what combines with it.
struct cell {
    attr_t attributes; // without the color
    int text[CELL_CHARACTERS];
    int pair;
};
#define TAIL (-1) // the second column of a wide character

struct line {
    struct cell *cells;
    short first, last; // the changed part, or -1
};

enum { SUBWINDOW = 1, IS_PAD = 0x10, HAS_MOVED = 0x20, WRAPPED = 0x40 };
typedef struct window {
    // macOS's struct _win_st.
    short _cury, _curx, _maxy, _maxx, _begy, _begx, _flags;
    attr_t _attrs;
    chtype _bkgd;
    _Bool _notimeout, _clear, _leaveok, _scroll, _idlok, _idcok, _immed, _sync, _use_keypad;
    int _delay;
    struct line *_line;
    short _regtop, _regbottom;
    int _parx, _pary;
    struct window *_parent;
    struct {
        short y, x, top, left, bottom, right;
    } _pad;
    short _yoffset;
    struct wide_cell _bkgrnd;
    int _color;
    // Ours.
    struct cell background;
    unsigned char partial[4]; // bytes of a character that is not complete
    int partial_size;
    struct window *next;
} WINDOW;

struct termios {
    unsigned long input, output, control, local;
    unsigned char characters[20];
    unsigned long input_speed, output_speed;
};
int tcgetattr(int fd, struct termios *settings);
int tcsetattr(int fd, int when, const struct termios *settings);

// The capabilities by their long names (term.h).
enum {
#define BOOLEAN(name, info, cap) CAP_##name,
#define NUMBER(name, info, cap)
#define STRING(name, info, cap, key)
#include "Capabilities.def"
    BOOLEAN_COUNT,
#undef BOOLEAN
#undef NUMBER
#undef STRING
};
enum {
#define BOOLEAN(name, info, cap)
#define NUMBER(name, info, cap) CAP_##name,
#define STRING(name, info, cap, key)
#include "Capabilities.def"
    NUMBER_COUNT,
#undef BOOLEAN
#undef NUMBER
#undef STRING
};
enum {
#define BOOLEAN(name, info, cap)
#define NUMBER(name, info, cap)
#define STRING(name, info, cap, key) CAP_##name,
#include "Capabilities.def"
    STRING_COUNT,
#undef BOOLEAN
#undef NUMBER
#undef STRING
};

// macOS's TERMINAL. Programs reach into it through the macros of term.h.
struct terminal {
    char *term_names, *str_table;
    signed char *Booleans;
    short *Numbers;
    char **Strings;
    char *ext_str_table, **ext_Names;
    unsigned short num_Booleans, num_Numbers, num_Strings;
    unsigned short ext_Booleans, ext_Numbers, ext_Strings;
    short Filedes;
    struct termios Ottyb, Nttyb; // for the shell and for the program
    int _baudrate;
    char *_termname;
};
extern struct terminal *cur_term;
#define FLAG(name) (cur_term->Booleans[CAP_##name] > 0)
#define VALUE(name) ((int)cur_term->Numbers[CAP_##name])
#define TEXT_AT(index) (cur_term->Strings[index])
#define TEXT(name) TEXT_AT(CAP_##name)

struct color_pair {
    short foreground, background; // -1 is the terminal's own
};
struct key {
    const char *text;
    int code;
    _Bool ours, off; // from define_key; switched off by keyok
};
struct mouse_event {
    short id;
    int x, y, z;
    uint32_t buttons;
};
enum { QUEUE_SIZE = 256, EVENTS = 8 };

typedef struct screen {
    struct terminal *terminal;
    int in, out;
    FILE *out_stream;
    WINDOW *current, *wanted, *standard; // curscr, newscr and stdscr
    WINDOW *windows;
    int lines, columns;
    _Bool ended, echo, newline, raw, keypad, meta;
    int cbreak; // more than 1: halfdelay in tenths of a second, plus 1
    struct termios saved;
    // What the terminal shows now.
    int y, x; // -1 if not known
    attr_t attributes;
    int foreground, background, pair, cursor;
    // Colors.
    struct color_pair *pairs;
    short (*colors)[3];
    int color_count, pair_count;
    _Bool has_colors, own_default;
    struct color_pair standard_pair;
    // Input: codes that wait, with bytes from the terminal after `read_at`.
    int queue[QUEUE_SIZE], queued;
    struct key *keys;
    int key_count;
    struct mouse_event events[EVENTS];
    int event_count, click_time;
    uint32_t mouse_mask;
    struct mouse_event pressed;
    // Output that waits.
    char output[8192];
    size_t used;
} SCREEN;
extern SCREEN *screen;
extern WINDOW *stdscr, *curscr, *newscr;
extern int LINES, COLS, COLORS, COLOR_PAIRS, TABSIZE, ESCDELAY;

// Terminfo.c
int find_extension(const char *name); // a string that is not in the list, or -1
int setupterm(const char *name, int fd, int *error);
void window_size(int fd, int *lines, int *columns);
int reset_prog_mode(void);
int reset_shell_mode(void);
int def_shell_mode(void);
int def_prog_mode(void);
void free_terminal(struct terminal *terminal);

// Parameters.c
char *tparm(const char *text, ...);
int tputs(const char *text, int lines, int (*put)(int));

// Text.c
extern const struct cell blank;
int is_unicode(void); // the terminal takes UTF-8
int width_of(int character);
int decode(const unsigned char *bytes, int size, int *character); // bytes used, 0 for more
int encode(int character, char *bytes);
struct cell from_chtype(chtype character);
chtype to_chtype(const struct cell *cell);
struct cell from_wide(const struct wide_cell *wide);
struct wide_cell to_wide(const struct cell *cell);
struct cell render(const WINDOW *window, struct cell cell);
int put_cell(WINDOW *window, struct cell cell);
void changed(WINDOW *window);
int waddnstr(WINDOW *window, const char *text, int size);
int waddch(WINDOW *window, chtype character);
int waddnwstr(WINDOW *window, const int *text, int size);
const char *unctrl(chtype character);

// Window.c
WINDOW *new_window(int lines, int columns, int y, int x, int flags);
void free_window(WINDOW *window);
void resize_cells(WINDOW *window, int lines, int columns);
void touch(WINDOW *window, int line, int first, int last);
void mend_wide(struct cell *cells, int count, int first, int last);
int wmove(WINDOW *window, int y, int x);
int werase(WINDOW *window);
int wclrtoeol(WINDOW *window);
int wscrl(WINDOW *window, int count);
int is_wintouched(const WINDOW *window);
int wtouchln(WINDOW *window, int first, int count, int changed);
void wsyncup(WINDOW *window);

// Screen.c
void send(const char *text);
void send_capability(const char *text);
void flush_output(void);
void go_to(int y, int x);
void set_attributes(attr_t attributes, int pair);
int wrefresh(WINDOW *window);
int wnoutrefresh(WINDOW *window);
int doupdate(void);
int endwin(void);
int resizeterm(int lines, int columns);

// Input.c
void read_keys(void); // the keys of the terminal's description
void set_keypad(_Bool on);
void handle_signals(void);
int cbreak(void);
void show_mouse(_Bool on);
int ungetch(int code);
int napms(int milliseconds);
int beep(void);
char erasechar(void);
char killchar(void);
#define KEY_BACKSPACE 0407
#define KEY_LEFT 0404
#define KEY_ENTER 0527
#define KEY_MOUSE 0631
#define KEY_RESIZE 0632
#define KEY_F0 0410
#define KEY_MAX 0777

int fileno(FILE *stream);
int fflush(FILE *stream);
int snprintf(char *text, size_t size, const char *pattern, ...);
int vsnprintf(char *restrict text, size_t size, const char *restrict pattern, va_list arguments);
int vsscanf(const char *restrict text, const char *restrict pattern, va_list arguments);
char *strcasestr(const char *text, const char *part);
char *strstr(const char *text, const char *part);
