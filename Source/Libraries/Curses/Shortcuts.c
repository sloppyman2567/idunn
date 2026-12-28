// The short forms of functions with a window: for the standard screen, and
// after moving the cursor. The headers often have macros for them, but programs
// can use these too.
#include "Curses.h"

#define LIST(...) __VA_ARGS__
// `name` for the standard screen, from the one with a w.
#define ON_SCREEN(type, name, PARAMETERS, ...)                                                     \
    type w##name(WINDOW *window __VA_OPT__(, ) LIST PARAMETERS);                                   \
    API(type, name)(LIST PARAMETERS) { return w##name(stdscr __VA_OPT__(, ) __VA_ARGS__); }
// Also mvname and mvwname.
#define EVERYWHERE(type, name, PARAMETERS, ...)                                                    \
    ON_SCREEN(type, name, PARAMETERS, __VA_ARGS__)                                                 \
    API(type, mvw##name)(WINDOW * window, int y, int x __VA_OPT__(, ) LIST PARAMETERS) {           \
        return wmove(window, y, x) == ERR ? (type)ERR : w##name(window __VA_OPT__(, ) __VA_ARGS__); \
    }                                                                                              \
    API(type, mv##name)(int y, int x __VA_OPT__(, ) LIST PARAMETERS) {                             \
        return mvw##name(stdscr, y, x __VA_OPT__(, ) __VA_ARGS__);                                 \
    }
// The form without a size, which takes everything up to the end.
#define WITHOUT_SIZE(name, sized, type)                                                            \
    int w##sized(WINDOW *window, type text, int size);                                             \
    API(int, w##name)(WINDOW * window, type text) { return w##sized(window, text, -1); }           \
    EVERYWHERE(int, name, (type text), text)                                                       \
    EVERYWHERE(int, sized, (type text, int size), text, size)

typedef const struct wide_cell *wide;

WITHOUT_SIZE(addstr, addnstr, const char *)
WITHOUT_SIZE(addchstr, addchnstr, const chtype *)
WITHOUT_SIZE(addwstr, addnwstr, const int *)
WITHOUT_SIZE(add_wchstr, add_wchnstr, wide)
WITHOUT_SIZE(insstr, insnstr, const char *)
WITHOUT_SIZE(ins_wstr, ins_nwstr, const int *)
WITHOUT_SIZE(instr, innstr, char *)
WITHOUT_SIZE(inwstr, innwstr, int *)
WITHOUT_SIZE(inchstr, inchnstr, chtype *)
WITHOUT_SIZE(in_wchstr, in_wchnstr, struct wide_cell *)
WITHOUT_SIZE(getstr, getnstr, char *)
WITHOUT_SIZE(get_wstr, getn_wstr, int *)

EVERYWHERE(int, addch, (chtype character), character)
EVERYWHERE(int, add_wch, (wide character), character)
EVERYWHERE(int, insch, (chtype character), character)
EVERYWHERE(int, ins_wch, (wide character), character)
EVERYWHERE(int, delch, ())
EVERYWHERE(int, getch, ())
EVERYWHERE(int, get_wch, (int *result), result)
EVERYWHERE(chtype, inch, ())
EVERYWHERE(int, in_wch, (struct wide_cell * result), result)
EVERYWHERE(int, hline, (chtype character, int count), character, count)
EVERYWHERE(int, vline, (chtype character, int count), character, count)
EVERYWHERE(int, hline_set, (wide character, int count), character, count)
EVERYWHERE(int, vline_set, (wide character, int count), character, count)
EVERYWHERE(int, chgat, (int count, attr_t attributes, short pair, const void *extra), count,
           attributes, pair, extra)

ON_SCREEN(int, move, (int y, int x), y, x)
ON_SCREEN(int, refresh, ())
ON_SCREEN(int, erase, ())
ON_SCREEN(int, clear, ())
ON_SCREEN(int, clrtobot, ())
ON_SCREEN(int, clrtoeol, ())
ON_SCREEN(int, insdelln, (int count), count)
ON_SCREEN(int, scrl, (int count), count)
ON_SCREEN(int, setscrreg, (int top, int bottom), top, bottom)
ON_SCREEN(int, attron, (int attributes), attributes)
ON_SCREEN(int, attroff, (int attributes), attributes)
ON_SCREEN(int, attrset, (int attributes), attributes)
ON_SCREEN(int, attr_on, (attr_t attributes, void *extra), attributes, extra)
ON_SCREEN(int, attr_off, (attr_t attributes, void *extra), attributes, extra)
ON_SCREEN(int, attr_set, (attr_t attributes, short pair, void *extra), attributes, pair, extra)
ON_SCREEN(int, color_set, (short pair, void *extra), pair, extra)
ON_SCREEN(int, standout, ())
ON_SCREEN(int, standend, ())
ON_SCREEN(int, bkgd, (chtype character), character)
ON_SCREEN(int, bkgrnd, (wide character), character)
ON_SCREEN(int, echochar, (chtype character), character)
ON_SCREEN(int, echo_wchar, (wide character), character)
ON_SCREEN(int, border,
          (chtype left, chtype right, chtype top, chtype bottom, chtype a, chtype b, chtype c,
           chtype d),
          left, right, top, bottom, a, b, c, d)
ON_SCREEN(int, border_set,
          (wide left, wide right, wide top, wide bottom, wide a, wide b, wide c, wide d), left,
          right, top, bottom, a, b, c, d)

int wattr_get(const WINDOW *window, attr_t *attributes, short *pair, void *extra);
API(int, attr_get)(attr_t *attributes, short *pair, void *extra) {
    return wattr_get(stdscr, attributes, pair, extra);
}
void wbkgdset(WINDOW *window, chtype character);
API(void, bkgdset)(chtype character) { wbkgdset(stdscr, character); }
void wbkgrndset(WINDOW *window, wide character);
API(void, bkgrndset)(wide character) { wbkgrndset(stdscr, character); }
int wgetbkgrnd(const WINDOW *window, struct wide_cell *result);
API(int, getbkgrnd)(struct wide_cell *result) { return wgetbkgrnd(stdscr, result); }
void wtimeout(WINDOW *window, int milliseconds);
API(void, timeout)(int milliseconds) { wtimeout(stdscr, milliseconds); }
_Bool wmouse_trafo(const WINDOW *window, int *y, int *x, _Bool to_screen);
API(_Bool, mouse_trafo)(int *y, int *x, _Bool to_screen) {
    return wmouse_trafo(stdscr, y, x, to_screen);
}

int winsdelln(WINDOW *window, int count);
API(int, wdeleteln)(WINDOW *window) { return winsdelln(window, -1); }
API(int, winsertln)(WINDOW *window) { return winsdelln(window, 1); }
API(int, deleteln)(void) { return winsdelln(stdscr, -1); }
API(int, insertln)(void) { return winsdelln(stdscr, 1); }
