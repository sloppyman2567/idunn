// Shared declarations of Idunn's libedit: a line editor, and the interfaces of
// editline (histedit.h) and GNU readline on top of it.
#pragma once

#include "../LibSystem/LibSystem.h"

// What a function of the program tells the editor to do (histedit.h).
enum {
    CC_NORM,
    CC_NEWLINE,
    CC_EOF,
    CC_ARGHACK,
    CC_REFRESH,
    CC_CURSOR,
    CC_ERROR,
    CC_FATAL,
    CC_REDISPLAY,
    CC_REFRESH_BEEP,
};

struct termios {
    unsigned long input, output, control, local;
    unsigned char characters[20];
    unsigned long input_speed, output_speed;
};

struct editor;
typedef unsigned char command(struct editor *editor, int key);

// A line that the user edits, in bytes. The cursor never is inside a character.
struct editor {
    FILE *in, *out, *error;
    char *line;
    size_t size, room, cursor;
    char *killed; // what ^Y brings back
    const char *prompt;
    char marker; // starts and ends a part of the prompt that takes no place
    // Functions of the program for keys, with their names for `bind`.
    struct {
        command *function;
        char *name;
    } own[256];
    // Gives the entry of the history that is `back` lines old, or NULL.
    const char *(*recall)(struct editor *editor, int back);
    int back; // which one is shown, 0 for the new line
    char *new_line;
    command *complete; // for the tab key
    int last_key;
    _Bool catch_signals, plain, in_raw_mode;
    struct termios usual;
    char *pushed; // text that comes before the keys
    size_t pushed_at;
    int cursor_row, last_row; // from the start of the prompt
    void *owner;
};

// Editor.c
struct editor *new_editor(FILE *in, FILE *out, FILE *error);
void free_editor(struct editor *editor);
void begin_line(struct editor *editor);
int handle_key(struct editor *editor); // CC_NORM, or how the line ends
void end_line(struct editor *editor, int result);
int edit_line(struct editor *editor); // all three
int read_key(struct editor *editor);  // or -1
void insert_text(struct editor *editor, const char *text, size_t size);
void delete_text(struct editor *editor, size_t from, size_t to);
void set_line(struct editor *editor, const char *text);
void show_line(struct editor *editor);
void leave_line(struct editor *editor); // to a new line, to print something
int show_history(struct editor *editor, int back);
void push_text(struct editor *editor, const char *text);
void beep_at(struct editor *editor);
void set_raw_mode(struct editor *editor, _Bool on);
size_t before(const struct editor *editor, size_t at);
size_t after(const struct editor *editor, size_t at);
void window_size(struct editor *editor, int *lines, int *columns);

// History.c: a list with the newest entry at the end.
struct entry {
    char *line; // the first two fields are readline's HIST_ENTRY
    void *data;
    int number;
};
struct history {
    struct entry *entries;
    int count, limit, last_number, at;
    _Bool unique;
};
typedef struct {
    int number;
    const char *text;
} HistEvent;
struct history *history_init(void);
void history_end(struct history *history);
int enter(struct history *history, const char *line);
void remove_entry(struct history *history, int index);
void clear_entries(struct history *history);
void limit_entries(struct history *history, int limit);
int load_history(struct history *history, const char *path);
int save_history(struct history *history, const char *path);

int tcgetattr(int fd, struct termios *settings);
int tcsetattr(int fd, int when, const struct termios *settings);
int fileno(FILE *stream);
int fflush(FILE *stream);
int fputs(const char *restrict text, FILE *restrict stream);
int fputc(int byte, FILE *stream);
int fgetc(FILE *stream);
int fclose(FILE *stream);
FILE *fopen(const char *restrict path, const char *restrict mode);
size_t fwrite(const void *restrict data, size_t size, size_t count, FILE *restrict stream);
ssize_t getline(char **restrict line, size_t *restrict room, FILE *restrict stream);
char *strstr(const char *text, const char *part);
int snprintf(char *text, size_t size, const char *pattern, ...);
int strvis(char *to, const char *from, int flags);
int strunvis(char *to, const char *from);
void qsort(void *data, size_t count, size_t size, int (*compare)(const void *, const void *));
size_t strcspn(const char *text, const char *stop);
size_t strspn(const char *text, const char *accepted);
char *strcat(char *restrict to, const char *restrict from);
