// The line editor: keys, and showing the line on the terminal.
#include "Edit.h"
#include "../Curses/Unicode.h"

int setupterm(const char *name, int fd, int *error);
char *tigetstr(const char *name);
char *tparm(const char *text, ...);
int tputs(const char *text, int lines, int (*put)(int));

#define CONTROL(letter) ((letter) & 31)
enum { ESCAPE = 27, DELETE = 127 };
// Keys that take several bytes.
enum { UP = 256, DOWN, RIGHT, LEFT, HOME, END, REMOVE, OTHER, META = 512 };

struct editor *new_editor(FILE *in, FILE *out, FILE *error) {
    struct editor *editor = calloc(1, sizeof *editor);
    if (!editor) return NULL;
    editor->in = in;
    editor->out = out;
    editor->error = error;
    editor->line = calloc(1, editor->room = 128);
    editor->plain = !isatty(fileno(in));
    if (editor->line) return editor;
    free(editor);
    return NULL;
}
void free_editor(struct editor *editor) {
    if (!editor) return;
    set_raw_mode(editor, 0);
    for (int i = 0; i < 256; i++) free(editor->own[i].name);
    free(editor->line);
    free(editor->killed);
    free(editor->new_line);
    free(editor->pushed);
    free(editor);
}

// The text.
size_t after(const struct editor *editor, size_t at) {
    int character;
    if (at >= editor->size) return editor->size;
    int size = decode_utf8((unsigned char *)editor->line + at, (int)(editor->size - at), &character);
    return at + (size > 0 ? (size_t)size : 1);
}
size_t before(const struct editor *editor, size_t at) {
    if (!at) return 0;
    size_t start = at - 1;
    while (start && at - start < 4 && (editor->line[start] & 0xc0) == 0x80) start--;
    return after(editor, start) == at ? start : at - 1;
}
void insert_text(struct editor *editor, const char *text, size_t size) {
    if (editor->size + size + 1 > editor->room) {
        size_t room = (editor->size + size + 1) * 2;
        char *line = realloc(editor->line, room);
        if (!line) return;
        editor->line = line;
        editor->room = room;
    }
    char *place = editor->line + editor->cursor;
    memmove(place + size, place, editor->size - editor->cursor + 1);
    memcpy(place, text, size);
    editor->size += size;
    editor->cursor += size;
}
void delete_text(struct editor *editor, size_t from, size_t to) {
    if (to > editor->size) to = editor->size;
    if (from >= to) return;
    memmove(editor->line + from, editor->line + to, editor->size - to + 1);
    editor->size -= to - from;
    if (editor->cursor >= to) {
        editor->cursor -= to - from;
    } else if (editor->cursor > from) {
        editor->cursor = from;
    }
}
void set_line(struct editor *editor, const char *text) {
    delete_text(editor, 0, editor->size);
    insert_text(editor, text, strlen(text));
}
static void cut(struct editor *editor, size_t from, size_t to) {
    if (from >= to) return;
    char *killed = malloc(to - from + 1);
    if (killed) {
        memcpy(killed, editor->line + from, to - from);
        killed[to - from] = 0;
        free(editor->killed);
        editor->killed = killed;
    }
    delete_text(editor, from, to);
}
static _Bool in_word(const struct editor *editor, size_t at) {
    unsigned char c = (unsigned char)editor->line[at];
    return isalnum(c) || c == '_' || c >= 128;
}
static size_t word_start(const struct editor *editor, _Bool any_text) {
    size_t at = editor->cursor;
    while (at && (any_text ? isspace((unsigned char)editor->line[at - 1]) : !in_word(editor, at - 1)))
        at--;
    while (at && (any_text ? !isspace((unsigned char)editor->line[at - 1]) : in_word(editor, at - 1)))
        at--;
    return at;
}
static size_t word_end(const struct editor *editor) {
    size_t at = editor->cursor;
    while (at < editor->size && !in_word(editor, at)) at++;
    while (at < editor->size && in_word(editor, at)) at++;
    return at;
}

// The terminal. What a very simple one lacks is not sent.
void window_size(struct editor *editor, int *lines, int *columns) {
    unsigned short size[4] = {0};
    ioctl(fileno(editor->out), TIOCGWINSZ, size);
    *lines = size[0] ? size[0] : 24;
    *columns = size[1] ? size[1] : 80;
}
static FILE *target;
static int put_target(int byte) { return fputc(byte, target); }
static const char *capability(const char *name) {
    static int state;
    if (!state) {
        int error;
        state = setupterm(NULL, fileno(target), &error) == 0 ? 1 : -1;
    }
    const char *text = state > 0 ? tigetstr(name) : NULL;
    return text == (char *)-1 ? NULL : text;
}
static void send(struct editor *editor, const char *name, int count) {
    target = editor->out;
    const char *text = capability(name);
    if (text && count > 0) tputs(tparm(text, (long)count), 1, put_target);
}
static _Bool has(struct editor *editor, const char *name) {
    target = editor->out;
    return capability(name) != NULL;
}
void beep_at(struct editor *editor) {
    fputc(7, editor->out);
    fflush(editor->out);
}

struct place {
    int row, column, columns;
};
// Write a character, or only count how much place it takes. Control characters
// look like ^A.
static size_t show_character(struct editor *editor, const char *text, size_t size,
                             struct place *place, _Bool write_it) {
    int character = (unsigned char)*text;
    char shown[4] = {*text};
    size_t used = 1, length = 1;
    int width = 1;
    if (character < 32 || character == 127) {
        shown[0] = '^';
        shown[1] = (char)(character ^ 64);
        length = 2;
        width = 2;
    } else if (character >= 128 && takes_utf8()) {
        int bytes = decode_utf8((const unsigned char *)text, (int)size, &character);
        if (bytes > 0) {
            used = length = (size_t)bytes;
            memcpy(shown, text, used);
            width = columns_of(character);
        }
    }
    if (place->column + width > place->columns) {
        place->row++;
        place->column = 0;
    }
    place->column += width;
    if (write_it) fwrite(shown, 1, length, editor->out);
    return used;
}
static void show_prompt(struct editor *editor, const char *prompt, struct place *place) {
    _Bool hidden = 0;
    for (size_t left = strlen(prompt); left;) {
        size_t used = 1;
        if (*prompt == editor->marker || *prompt == 1 || *prompt == 2) {
            hidden = *prompt == editor->marker ? !hidden : *prompt == 1;
        } else if (hidden || (unsigned char)*prompt < 32) {
            fputc(*prompt, editor->out);
            if (*prompt == '\n') fputc('\r', editor->out), place->row++;
            if (*prompt == '\n' || *prompt == '\r') place->column = 0;
        } else {
            used = show_character(editor, prompt, left, place, 1);
        }
        prompt += used;
        left -= used;
    }
}
// Write the prompt and the line again, and put the cursor into it.
static void show_with(struct editor *editor, const char *prompt) {
    struct place place = {0}, cursor;
    int lines;
    window_size(editor, &lines, &place.columns);
    fputc('\r', editor->out);
    send(editor, "cuu", editor->cursor_row);
    if (has(editor, "ed")) {
        send(editor, "ed", 1);
    } else {
        send(editor, "el", 1);
    }
    // Lines of the prompt before the last one stay where they are.
    show_prompt(editor, prompt, &place);
    cursor = place;
    for (size_t at = 0; at < editor->size;) {
        if (at == editor->cursor) cursor = place;
        at += show_character(editor, editor->line + at, editor->size - at, &place, 1);
    }
    if (editor->cursor == editor->size) cursor = place;
    // After the last column the terminal has not moved to the next row yet.
    if (place.column == place.columns) {
        fputs(" \r", editor->out);
        place.row++;
        place.column = 0;
    }
    if (cursor.column == cursor.columns) {
        cursor.row++;
        cursor.column = 0;
    }
    if (cursor.row != place.row || cursor.column != place.column) {
        send(editor, "cuu", place.row - cursor.row);
        fputc('\r', editor->out);
        if (has(editor, "cuf")) {
            send(editor, "cuf", cursor.column);
        } else {
            // Write what is there once more.
            place = (struct place){0, 0, place.columns};
            show_prompt(editor, prompt, &place);
            for (size_t at = 0; at < editor->cursor;)
                at += show_character(editor, editor->line + at, editor->size - at, &place, 1);
        }
    }
    editor->cursor_row = cursor.row;
    editor->last_row = place.row;
    fflush(editor->out);
}
void show_line(struct editor *editor) {
    show_with(editor, editor->prompt ? editor->prompt : "");
}
void leave_line(struct editor *editor) {
    send(editor, "cud", editor->last_row - editor->cursor_row);
    fputs("\r\n", editor->out);
    fflush(editor->out);
    editor->cursor_row = editor->last_row = 0;
}
// Put a character that was typed at the end of the line. Most need no more
// than this. Returns false if the line has to be shown again.
static _Bool append(struct editor *editor, const char *text, size_t size) {
    struct place place = {0};
    int lines;
    if (editor->cursor != editor->size || editor->last_row || (unsigned char)*text < 32) return 0;
    window_size(editor, &lines, &place.columns);
    size_t width = strlen(editor->prompt ? editor->prompt : "") + editor->size + size;
    if (width >= (size_t)place.columns) return 0;
    insert_text(editor, text, size);
    fwrite(text, 1, size, editor->out);
    fflush(editor->out);
    return 1;
}

// Keys arrive one by one, and output is changed as usual.
static void make_raw(struct editor *editor) {
    enum { ECHO = 8, ECHONL = 0x10, ICANON = 0x100, IEXTEN = 0x400, ICRNL = 0x100, INLCR = 0x40 };
    enum { IXON = 0x200, VMIN = 16, VTIME = 17 };
    struct termios raw = editor->usual;
    raw.local &= ~(unsigned long)(ECHO | ECHONL | ICANON | IEXTEN);
    raw.input &= ~(unsigned long)(ICRNL | INLCR | IXON);
    raw.characters[VMIN] = 1;
    raw.characters[VTIME] = 0;
    tcsetattr(fileno(editor->in), 1, &raw);
}
void set_raw_mode(struct editor *editor, _Bool on) {
    if (on == editor->in_raw_mode || editor->plain) return;
    if (!on) {
        tcsetattr(fileno(editor->in), 1, &editor->usual);
    } else {
        if (tcgetattr(fileno(editor->in), &editor->usual)) return;
        make_raw(editor);
    }
    editor->in_raw_mode = on;
}

// Signals. While a line is read, they first bring the terminal back.
struct action {
    void (*handler)(int);
    uint32_t mask;
    int flags;
};
int sigaction(int signal, const struct action *new, struct action *old);
int kill(int process, int signal);
enum { SIGWINCH = 28 };
static const int caught[] = {1, 2, 3, 15, 18, SIGWINCH}; // HUP, INT, QUIT, TERM, TSTP
enum { CAUGHT = sizeof caught / sizeof *caught };
static struct action old_actions[CAUGHT];
static volatile int arrived;
static void note(int signal) { arrived = signal; }
static void catch_signals(_Bool on) {
    static _Bool catching;
    if (on == catching) return;
    catching = on;
    for (int i = 0; i < CAUGHT; i++) {
        struct action new = {note, 0, 0};
        sigaction(caught[i], on ? &new : &old_actions[i], on ? &old_actions[i] : NULL);
        // What the program ignores stays ignored.
        if (on && old_actions[i].handler == (void (*)(int))1)
            sigaction(caught[i], &old_actions[i], NULL);
    }
}
static void act_on_signal(struct editor *editor) {
    enum { SIGTTOU = 22, SIG_BLOCK = 1, SIG_SETMASK = 3 };
    int tcgetpgrp(int fd), getpgrp(void);
    int signal = arrived, fd = fileno(editor->in);
    uint32_t mask = 1u << (SIGTTOU - 1), old;
    arrived = 0;
    if (signal != SIGWINCH) {
        // After ^Z a shell may have the terminal already. Then its settings are
        // the shell's, and this process must not be stopped for them.
        sigprocmask(SIG_BLOCK, &mask, &old);
        if (tcgetpgrp(fd) == getpgrp()) tcsetattr(fd, 1, &editor->usual);
        sigprocmask(SIG_SETMASK, &old, NULL);
        catch_signals(0);
        kill((int)getpid(), signal);
        catch_signals(1);
        make_raw(editor);
        editor->cursor_row = 0;
    }
    show_line(editor);
}

static int read_byte(struct editor *editor) {
    if (editor->pushed) {
        int byte = (unsigned char)editor->pushed[editor->pushed_at];
        if (byte) {
            editor->pushed_at++;
            return byte;
        }
        free(editor->pushed);
        editor->pushed = NULL;
    }
    if (editor->plain) return fgetc(editor->in);
    for (;;) {
        if (arrived) act_on_signal(editor);
        unsigned char byte;
        ssize_t count = read(fileno(editor->in), &byte, 1);
        if (count == 1) return byte;
        if (!count || errno != EINTR || !editor->catch_signals) return -1;
    }
}
int read_key(struct editor *editor) { return read_byte(editor); }
void push_text(struct editor *editor, const char *text) {
    const char *rest = editor->pushed ? editor->pushed + editor->pushed_at : "";
    size_t size = strlen(text), more = strlen(rest);
    char *all = malloc(size + more + 1);
    if (!all) return;
    memcpy(all, text, size);
    memcpy(all + size, rest, more + 1);
    free(editor->pushed);
    editor->pushed = all;
    editor->pushed_at = 0;
}

// A key, also one with several bytes: ESC [ A, ESC O A, ESC [ 3 ~, or Alt.
static int read_whole_key(struct editor *editor) {
    int byte = read_byte(editor);
    if (byte != ESCAPE) return byte;
    byte = read_byte(editor);
    if (byte < 0) return byte;
    if (byte != '[' && byte != 'O') return META | byte;
    int number = 0;
    while ((byte = read_byte(editor)) >= 0 && (isdigit(byte) || byte == ';'))
        number = byte == ';' ? 0 : number * 10 + byte - '0';
    switch (byte) {
        case 'A': return UP;
        case 'B': return DOWN;
        case 'C': return RIGHT;
        case 'D': return LEFT;
        case 'H': return HOME;
        case 'F': return END;
        case '~':
            if (number == 1 || number == 7) return HOME;
            if (number == 4 || number == 8) return END;
            return number == 3 ? REMOVE : OTHER;
        default: return byte < 0 ? byte : OTHER;
    }
}

int show_history(struct editor *editor, int back) {
    const char *text = back > 0 && editor->recall ? editor->recall(editor, back) : NULL;
    if (back < 0 || (back && !text)) return CC_ERROR;
    if (!editor->back) {
        free(editor->new_line);
        editor->new_line = strdup(editor->line);
    }
    set_line(editor, back ? text : editor->new_line ? editor->new_line : "");
    editor->back = back;
    return CC_REFRESH;
}

// ^R: find an older line that contains what is typed.
static int search_history(struct editor *editor) {
    char wanted[128] = "", prompt[200];
    size_t size = 0;
    int back = editor->back, start = back, key;
    char *old_line = strdup(editor->line);
    for (;;) {
        snprintf(prompt, sizeof prompt, "(reverse-i-search)`%s': ", wanted);
        show_with(editor, prompt);
        key = read_whole_key(editor);
        int from = back;
        if (key == CONTROL('R')) {
            from = back + 1;
        } else if ((key == CONTROL('H') || key == DELETE) && size) {
            while (size && (wanted[--size] & 0xc0) == 0x80) {}
            wanted[size] = 0;
            from = start;
        } else if (key >= 32 && key < 256 && key != DELETE && size < sizeof wanted - 1) {
            wanted[size++] = (char)key;
            wanted[size] = 0;
        } else {
            break;
        }
        const char *text = NULL;
        if (from < 1) from = 1;
        while (size && editor->recall && (text = editor->recall(editor, from))) {
            const char *found = strstr(text, wanted);
            if (found) {
                size_t place = (size_t)(found - text);
                show_history(editor, back = from);
                editor->cursor = place;
                break;
            }
            from++;
        }
        if (size && !text) beep_at(editor);
    }
    if (key == CONTROL('G') && old_line) {
        set_line(editor, old_line);
        editor->back = start;
    }
    free(old_line);
    show_line(editor);
    if (key == '\r' || key == '\n') return CC_NEWLINE;
    // Another key ends the search and then does what it always does.
    if (key > 0 && key < 32 && key != CONTROL('G')) push_text(editor, (char[]){(char)key, 0});
    return key < 0 ? CC_EOF : CC_NORM;
}

static int typed(struct editor *editor, int key) {
    // The other bytes of a character come at once.
    char text[4] = {(char)key};
    int size = 1, character;
    while (takes_utf8() && key >= 0xc2 && size < 4 &&
           !decode_utf8((unsigned char *)text, size, &character)) {
        int next = read_byte(editor);
        if (next < 0) break;
        text[size++] = (char)next;
    }
    if (append(editor, text, (size_t)size)) return CC_NORM;
    insert_text(editor, text, (size_t)size);
    return CC_REFRESH;
}
static int move_to(struct editor *editor, size_t place) {
    editor->cursor = place;
    return CC_REFRESH;
}
static int swap_characters(struct editor *editor) {
    size_t right = editor->cursor;
    if (right == editor->size) right = before(editor, right);
    size_t left = before(editor, right), end = after(editor, right);
    if (left == right) return CC_ERROR;
    char moved[4];
    size_t size = end - right;
    memcpy(moved, editor->line + right, size);
    memmove(editor->line + left + size, editor->line + left, right - left);
    memcpy(editor->line + left, moved, size);
    return move_to(editor, end);
}
static int change_word(struct editor *editor, int key) {
    size_t end = word_end(editor);
    _Bool first = 1;
    int toupper(int c);
    for (size_t at = editor->cursor; at < end; at++) {
        int c = (unsigned char)editor->line[at];
        if (!in_word(editor, at)) continue;
        editor->line[at] = (char)(key == 'u' || (key == 'c' && first) ? toupper(c) : tolower(c));
        first = 0;
    }
    return move_to(editor, end);
}

static int act(struct editor *editor, int key) {
    size_t cursor = editor->cursor, size = editor->size;
    switch (key) {
        case -1: return CC_EOF;
        case '\r':
        case '\n': return CC_NEWLINE;
        case CONTROL('D'):
            if (!size) return CC_EOF;
            // fall through
        case REMOVE:
            if (cursor == size) return CC_ERROR;
            delete_text(editor, cursor, after(editor, cursor));
            return CC_REFRESH;
        case CONTROL('H'):
        case DELETE:
            if (!cursor) return CC_ERROR;
            delete_text(editor, before(editor, cursor), cursor);
            return CC_REFRESH;
        case CONTROL('A'):
        case HOME: return move_to(editor, 0);
        case CONTROL('E'):
        case END: return move_to(editor, size);
        case CONTROL('B'):
        case LEFT: return cursor ? move_to(editor, before(editor, cursor)) : CC_ERROR;
        case CONTROL('F'):
        case RIGHT: return cursor < size ? move_to(editor, after(editor, cursor)) : CC_ERROR;
        case CONTROL('P'):
        case UP: return show_history(editor, editor->back + 1);
        case CONTROL('N'):
        case DOWN: return show_history(editor, editor->back - 1);
        case CONTROL('R'): return search_history(editor);
        case CONTROL('K'): cut(editor, cursor, size); return CC_REFRESH;
        case CONTROL('U'): cut(editor, 0, size); return CC_REFRESH;
        case CONTROL('W'): cut(editor, word_start(editor, 1), cursor); return CC_REFRESH;
        case META | DELETE:
        case META | CONTROL('H'): cut(editor, word_start(editor, 0), cursor); return CC_REFRESH;
        case META | 'd': cut(editor, cursor, word_end(editor)); return CC_REFRESH;
        case META | 'b': return move_to(editor, word_start(editor, 0));
        case META | 'f': return move_to(editor, word_end(editor));
        case META | 'u':
        case META | 'l':
        case META | 'c': return change_word(editor, key & 255);
        case CONTROL('Y'):
            if (!editor->killed) return CC_ERROR;
            insert_text(editor, editor->killed, strlen(editor->killed));
            return CC_REFRESH;
        case CONTROL('T'): return swap_characters(editor);
        case CONTROL('L'):
            send(editor, "clear", 1);
            editor->cursor_row = 0;
            return CC_REFRESH;
        case CONTROL('V'): {
            char byte = (char)read_byte(editor);
            insert_text(editor, &byte, 1);
            return CC_REFRESH;
        }
        case '\t':
            if (editor->complete) return editor->complete(editor, key);
            return typed(editor, key);
        default: return key < 32 || key > 255 ? CC_ERROR : typed(editor, key);
    }
}
int handle_key(struct editor *editor) {
    if (editor->plain) {
        // Not a terminal: take the line as it is.
        int byte = read_byte(editor);
        if (byte < 0) return editor->size ? CC_NEWLINE : CC_EOF;
        if (byte == '\n') return CC_NEWLINE;
        insert_text(editor, (char[]){(char)byte}, 1);
        return CC_NORM;
    }
    int key = read_whole_key(editor);
    command *own = key >= 0 && key < 256 ? editor->own[key].function : NULL;
    int result = own ? own(editor, key) : act(editor, key);
    editor->last_key = key;
    switch (result) {
        case CC_ERROR: beep_at(editor); break;
        case CC_REFRESH_BEEP: beep_at(editor); // fall through
        case CC_REFRESH:
        case CC_CURSOR: show_line(editor); break;
        case CC_REDISPLAY:
            editor->cursor_row = 0;
            show_line(editor);
            break;
        case CC_NEWLINE:
        case CC_EOF:
        case CC_FATAL: return result;
        default: break;
    }
    return CC_NORM;
}

void begin_line(struct editor *editor) {
    fflush(editor->out);
    delete_text(editor, 0, editor->size);
    editor->back = editor->cursor_row = editor->last_row = editor->last_key = 0;
    if (editor->plain) return;
    if (editor->catch_signals) catch_signals(1);
    set_raw_mode(editor, 1);
    show_line(editor);
}
void end_line(struct editor *editor, int result) {
    if (editor->plain) return;
    // At the end of the input, programs go to a new line themselves.
    if (result == CC_NEWLINE) leave_line(editor);
    set_raw_mode(editor, 0);
    if (editor->catch_signals) catch_signals(0);
}
int edit_line(struct editor *editor) {
    int result;
    begin_line(editor);
    while ((result = handle_key(editor)) == CC_NORM) {}
    end_line(editor, result);
    return result;
}
