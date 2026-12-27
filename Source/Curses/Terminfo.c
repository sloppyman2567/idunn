// Descriptions of terminals: finding and reading them (term(5)), and the
// functions of terminfo and termcap that look into them.
#include "Curses.h"

#define LIST(type, field) EXPORT const char *const type##field[]
#define BOOLEAN(name, info, cap) info,
#define NUMBER(name, info, cap)
#define STRING(name, info, cap, key)
LIST(bool, names) = {
#include "Capabilities.def"
    NULL};
#undef BOOLEAN
#define BOOLEAN(name, info, cap) cap,
LIST(bool, codes) = {
#include "Capabilities.def"
    NULL};
#undef BOOLEAN
#define BOOLEAN(name, info, cap) #name,
LIST(bool, fnames) = {
#include "Capabilities.def"
    NULL};
#undef BOOLEAN
#undef NUMBER
#define BOOLEAN(name, info, cap)
#define NUMBER(name, info, cap) info,
LIST(num, names) = {
#include "Capabilities.def"
    NULL};
#undef NUMBER
#define NUMBER(name, info, cap) cap,
LIST(num, codes) = {
#include "Capabilities.def"
    NULL};
#undef NUMBER
#define NUMBER(name, info, cap) #name,
LIST(num, fnames) = {
#include "Capabilities.def"
    NULL};
#undef NUMBER
#undef STRING
#define NUMBER(name, info, cap)
#define STRING(name, info, cap, key) info,
LIST(str, names) = {
#include "Capabilities.def"
    NULL};
#undef STRING
#define STRING(name, info, cap, key) cap,
LIST(str, codes) = {
#include "Capabilities.def"
    NULL};
#undef STRING
#define STRING(name, info, cap, key) #name,
LIST(str, fnames) = {
#include "Capabilities.def"
    NULL};

EXPORT struct terminal *cur_term;
EXPORT char ttytype[256];
static _Bool uses_environment = 1;

API(void, use_env)(_Bool on) { uses_environment = on; }
API(void, use_tioctl)(_Bool on) { (void)on; } // the terminal is always asked
API(int, use_extended_names)(_Bool on) {
    (void)on;
    return 1;
}

// A file in memory with a position. Every read stays inside.
struct file {
    const unsigned char *bytes;
    size_t size, at;
    _Bool wide; // numbers have 32 bits
};
static int read_short(struct file *file) {
    if (file->at + 2 > file->size) {
        file->at = file->size + 1; // too short
        return -1;
    }
    const unsigned char *bytes = file->bytes + file->at;
    file->at += 2;
    return (short)(bytes[0] | bytes[1] << 8);
}
static int read_number(struct file *file) {
    if (!file->wide) return read_short(file);
    int low = read_short(file), high = read_short(file);
    int number = (int)((unsigned)high << 16 | (unsigned short)low);
    return number > SHRT_MAX ? SHRT_MAX : number; // as much as a program can see
}

// Room for `known` standard capabilities and the extended ones behind them.
struct header {
    int booleans, numbers, strings, offsets, text;
};
static int read_header(struct file *file, struct header *header, _Bool extended) {
    file->at += file->at & 1;
    header->booleans = read_short(file);
    header->numbers = read_short(file);
    header->strings = read_short(file);
    header->offsets = extended ? read_short(file) : header->strings;
    header->text = read_short(file);
    return file->at <= file->size && header->booleans >= 0 && header->numbers >= 0 &&
           header->strings >= 0 && header->text >= 0;
}

static struct terminal *parse(const unsigned char *bytes, size_t size) {
    struct file file = {bytes, size, 0, 0};
    struct header first, more = {0};
    int magic = read_short(&file), name_size = read_short(&file);
    file.wide = magic == 01036;
    if ((magic != 0432 && !file.wide) || name_size < 0 || !read_header(&file, &first, 0) ||
        first.booleans > BOOLEAN_COUNT || first.numbers > NUMBER_COUNT ||
        first.strings > STRING_COUNT)
        return NULL;
    size_t number_size = file.wide ? 4 : 2;
    size_t names = file.at, booleans = names + (size_t)name_size;
    size_t numbers = booleans + (size_t)first.booleans;
    numbers += numbers & 1;
    size_t strings = numbers + (size_t)first.numbers * number_size;
    size_t text = strings + (size_t)first.strings * 2;
    size_t end = text + (size_t)first.text;
    if (end > size) return NULL;
    file.at = end;
    if (end + (end & 1) + 10 > size || !read_header(&file, &more, 1)) more = (struct header){0};
    size_t more_booleans = file.at, more_numbers = more_booleans + (size_t)more.booleans;
    more_numbers += more_numbers & 1;
    size_t more_strings = more_numbers + (size_t)more.numbers * number_size;
    int more_names = more.booleans + more.numbers + more.strings;
    size_t more_text = more_strings + (size_t)(more.strings + more_names) * 2;
    if (more_text + (size_t)more.text > size) more = (struct header){0}, more_names = 0;

    struct terminal *terminal = calloc(1, sizeof *terminal);
    if (!terminal) return NULL;
    terminal->num_Booleans = (unsigned short)(BOOLEAN_COUNT + more.booleans);
    terminal->num_Numbers = (unsigned short)(NUMBER_COUNT + more.numbers);
    terminal->num_Strings = (unsigned short)(STRING_COUNT + more.strings);
    terminal->ext_Booleans = (unsigned short)more.booleans;
    terminal->ext_Numbers = (unsigned short)more.numbers;
    terminal->ext_Strings = (unsigned short)more.strings;
    // One more byte each, so that every text ends.
    terminal->str_table = calloc(1, (size_t)(name_size + first.text) + 2);
    terminal->ext_str_table = calloc(1, (size_t)more.text + 1);
    terminal->Booleans = calloc(terminal->num_Booleans, 1);
    terminal->Numbers = calloc(terminal->num_Numbers, sizeof(short));
    terminal->Strings = calloc(terminal->num_Strings, sizeof(char *));
    terminal->ext_Names = calloc((size_t)more_names + 1, sizeof(char *));
    if (!terminal->str_table || !terminal->ext_str_table || !terminal->Booleans ||
        !terminal->Numbers || !terminal->Strings || !terminal->ext_Names) {
        free_terminal(terminal);
        return NULL;
    }
    terminal->term_names = terminal->str_table;
    memcpy(terminal->term_names, bytes + names, (size_t)name_size);
    char *own_text = terminal->str_table + name_size + 1;
    memcpy(own_text, bytes + text, (size_t)first.text);
    if (more.text) memcpy(terminal->ext_str_table, bytes + more_text, (size_t)more.text);

    // Without a value: false, -1 and NULL, also if an entry took it away.
    for (int i = 0; i < NUMBER_COUNT; i++) terminal->Numbers[i] = -1;
    for (int i = 0; i < first.booleans; i++)
        terminal->Booleans[i] = bytes[booleans + (size_t)i] == 1;
    for (int i = 0; i < more.booleans; i++)
        terminal->Booleans[BOOLEAN_COUNT + i] = bytes[more_booleans + (size_t)i] == 1;
    file.at = numbers;
    for (int i = 0; i < first.numbers; i++) {
        int number = read_number(&file);
        terminal->Numbers[i] = (short)(number < 0 ? -1 : number);
    }
    file.at = more_numbers;
    for (int i = 0; i < more.numbers; i++) {
        int number = read_number(&file);
        terminal->Numbers[NUMBER_COUNT + i] = (short)(number < 0 ? -1 : number);
    }
    file.at = strings;
    for (int i = 0; i < first.strings; i++) {
        int offset = read_short(&file);
        if (offset >= 0 && offset < first.text) terminal->Strings[i] = own_text + offset;
    }
    // The names of the extended ones follow their texts.
    file.at = more_strings;
    int name_text = 0;
    for (int i = 0; i < more.strings; i++) {
        int offset = read_short(&file);
        if (offset < 0 || offset >= more.text) continue;
        terminal->Strings[STRING_COUNT + i] = terminal->ext_str_table + offset;
        int text_end = offset + (int)strlen(terminal->ext_str_table + offset) + 1;
        if (text_end > name_text) name_text = text_end;
    }
    for (int i = 0; i < more_names; i++) {
        int offset = read_short(&file) + name_text;
        terminal->ext_Names[i] =
            terminal->ext_str_table + (offset >= 0 && offset < more.text ? offset : more.text);
    }
    return terminal;
}

void free_terminal(struct terminal *terminal) {
    if (!terminal) return;
    free(terminal->str_table);
    free(terminal->ext_str_table);
    free(terminal->Booleans);
    free(terminal->Numbers);
    free(terminal->Strings);
    free(terminal->ext_Names);
    free(terminal->_termname);
    free(terminal);
}

static struct terminal *read_description(const char *folder, size_t size, const char *name) {
    enum { LARGEST = 32768 };
    char path[PATH_SIZE];
    if (!size || snprintf(path, sizeof path, "%.*s/%c/%s", (int)size, folder, *name, name) >=
                     (int)sizeof path)
        return NULL;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    unsigned char *bytes = malloc(LARGEST);
    ssize_t got = bytes ? read(fd, bytes, LARGEST) : -1;
    close(fd);
    struct terminal *terminal = got > 0 ? parse(bytes, (size_t)got) : NULL;
    free(bytes);
    return terminal;
}

static struct terminal *find_in(const char *folders, const char *name);
static struct terminal *find_usual(const char *name) {
    return find_in("/etc/terminfo:/lib/terminfo:/usr/share/terminfo:/usr/lib/terminfo:"
                   "/usr/local/share/terminfo:/run/current-system/sw/share/terminfo",
                   name);
}
// A list with colons. An empty name in it means the usual places.
static struct terminal *find_in(const char *folders, const char *name) {
    for (;;) {
        const char *end = strchr(folders, ':');
        size_t size = end ? (size_t)(end - folders) : strlen(folders);
        struct terminal *found = size ? read_description(folders, size, name) : find_usual(name);
        if (found || !end) return found;
        folders = end + 1;
    }
}
static struct terminal *find_terminal(const char *name) {
    if (!*name || strchr(name, '/') || *name == '.') return NULL;
    struct terminal *found = NULL;
    const char *folder = getenv("TERMINFO"), *home = getenv("HOME"), *more;
    if (folder) found = read_description(folder, strlen(folder), name);
    if (!found && home) {
        char path[PATH_SIZE];
        if (snprintf(path, sizeof path, "%s/.terminfo", home) < (int)sizeof path)
            found = read_description(path, strlen(path), name);
    }
    if (!found && (more = getenv("TERMINFO_DIRS"))) found = find_in(more, name);
    return found ? found : find_usual(name);
}

// The size from the environment, the terminal, and its description, in turn.
void window_size(int fd, int *lines, int *columns) {
    *lines = *columns = 0;
    const char *text;
    if (uses_environment && (text = getenv("LINES"))) *lines = (int)strtol(text, NULL, 10);
    if (uses_environment && (text = getenv("COLUMNS"))) *columns = (int)strtol(text, NULL, 10);
    unsigned short size[4] = {0};
    if ((*lines <= 0 || *columns <= 0) && ioctl(fd, TIOCGWINSZ, size) == 0) {
        if (*lines <= 0) *lines = size[0];
        if (*columns <= 0) *columns = size[1];
    }
    if (*lines <= 0) *lines = VALUE(lines) > 0 ? VALUE(lines) : 24;
    if (*columns <= 0) *columns = VALUE(columns) > 0 ? VALUE(columns) : 80;
}

NORETURN static void give_up(const char *name, const char *problem) {
    char text[300];
    int size = snprintf(text, sizeof text, "'%.200s': %s\n", name, problem);
    write(2, text, (size_t)size);
    exit(1);
}

API(int, setupterm)(const char *name, int fd, int *error) {
    if (!name) name = getenv("TERM");
    if (!name || !*name) name = "unknown";
    struct terminal *terminal = find_terminal(name);
    int state = 1, result = OK;
    const char *problem = NULL;
    if (!terminal) {
        problem = "unknown terminal type.";
        state = 0;
    } else if (terminal->Booleans[CAP_generic_type] > 0 &&
               !(terminal->Strings[CAP_cursor_address] && terminal->Strings[CAP_clear_screen])) {
        problem = "I need something more specific.";
        state = 0;
    } else if (terminal->Booleans[CAP_hard_copy] > 0) {
        problem = "I can't handle hardcopy terminals.";
    }
    if (problem) {
        if (!error) give_up(name, problem);
        result = ERR;
    }
    if (error) *error = state;
    if (!terminal || result == ERR) {
        free_terminal(terminal);
        return ERR;
    }
    if (fd == 1 && !isatty(fd)) fd = 2;
    terminal->Filedes = (short)fd;
    terminal->_termname = strdup(name);
    cur_term = terminal;
    size_t size = strnlen(terminal->term_names, sizeof ttytype - 1);
    memcpy(ttytype, terminal->term_names, size);
    ttytype[size] = 0;
    window_size(fd, &LINES, &COLS);
    if (def_shell_mode() == OK) def_prog_mode();
    terminal->_baudrate = (int)terminal->Ottyb.output_speed;
    return OK;
}
API(struct terminal *, set_curterm)(struct terminal *terminal) {
    struct terminal *old = cur_term;
    cur_term = terminal;
    return old;
}
API(int, del_curterm)(struct terminal *terminal) {
    if (!terminal) return ERR;
    if (terminal == cur_term) cur_term = NULL;
    free_terminal(terminal);
    return OK;
}
API(int, restartterm)(const char *name, int fd, int *error) { return setupterm(name, fd, error); }

// The settings of the terminal for the program and for the shell.
static int remember(struct termios *settings) {
    return cur_term && tcgetattr(cur_term->Filedes, settings) == 0 ? OK : ERR;
}
static int restore(const struct termios *settings) {
    return cur_term && tcsetattr(cur_term->Filedes, 1, settings) == 0 ? OK : ERR;
}
API(int, def_shell_mode)(void) { return cur_term ? remember(&cur_term->Ottyb) : ERR; }
API(int, def_prog_mode)(void) { return cur_term ? remember(&cur_term->Nttyb) : ERR; }
API(int, reset_shell_mode)(void) {
    if (screen) flush_output();
    return cur_term ? restore(&cur_term->Ottyb) : ERR;
}
API(int, reset_prog_mode)(void) { return cur_term ? restore(&cur_term->Nttyb) : ERR; }

API(char *, termname)(void) { return cur_term ? cur_term->_termname : NULL; }
API(char *, longname)(void) {
    char *last = strrchr(ttytype, '|');
    return last ? last + 1 : ttytype;
}
API(int, baudrate)(void) { return cur_term ? cur_term->_baudrate : ERR; }
static int character(int index, int otherwise) {
    int value = cur_term ? cur_term->Ottyb.characters[index] : 255;
    return value == 255 ? otherwise : value;
}
API(char, erasechar)(void) { return (char)character(3, 127); }
API(char, killchar)(void) { return (char)character(5, 21); }
API(int, erasewchar)(int *result) {
    *result = erasechar();
    return cur_term ? OK : ERR;
}
API(int, killwchar)(int *result) {
    *result = killchar();
    return cur_term ? OK : ERR;
}

// Find a name in one of the lists, or behind them among the extended ones.
static int find(const char *name, const char *const *known, int count, int skipped, int more) {
    for (int i = 0; i < count; i++) {
        if (!strcmp(known[i], name)) return i;
    }
    for (int i = 0; i < more; i++) {
        if (!strcmp(cur_term->ext_Names[skipped + i], name)) return count + i;
    }
    return -1;
}
static int find_string(const char *name, const char *const *known) {
    return find(name, known, STRING_COUNT, cur_term->ext_Booleans + cur_term->ext_Numbers,
                cur_term->ext_Strings);
}
int find_extension(const char *name) {
    int index = cur_term ? find_string(name, strnames) : -1;
    return index >= STRING_COUNT ? index : -1;
}
static int flag(const char *name, const char *const *known) {
    int index = cur_term ? find(name, known, BOOLEAN_COUNT, 0, cur_term->ext_Booleans) : -1;
    return index < 0 ? -1 : cur_term->Booleans[index];
}
static int number(const char *name, const char *const *known) {
    int index = cur_term ? find(name, known, NUMBER_COUNT, cur_term->ext_Booleans,
                                cur_term->ext_Numbers)
                         : -1;
    return index < 0 ? -2 : cur_term->Numbers[index];
}
API(int, tigetflag)(const char *name) { return flag(name, boolnames); }
API(int, tigetnum)(const char *name) { return number(name, numnames); }
API(char *, tigetstr)(const char *name) {
    int index = cur_term ? find_string(name, strnames) : -1;
    return index < 0 ? (char *)-1 : cur_term->Strings[index];
}

// The termcap interface. A name has two letters.
EXPORT char PC, *UP, *BC;
EXPORT short ospeed;
API(int, tgetent)(char *buffer, const char *name) {
    (void)buffer;
    int error;
    if (setupterm(name, 1, &error)) return error;
    PC = TEXT(pad_char) ? *TEXT(pad_char) : 0;
    UP = TEXT(cursor_up);
    BC = TEXT(cursor_left);
    // The numbers of the old speeds: 13 is 9600, and 15 the fastest.
    static const int speeds[] = {0,   50,  75,   110,  134,  150,  200,  300,
                                 600, 1200, 1800, 2400, 4800, 9600, 19200};
    for (ospeed = 0; ospeed < 15 && speeds[ospeed] < cur_term->_baudrate; ospeed++) {}
    return 1;
}
struct code {
    char text[3];
};
static struct code code(const char *id) {
    return (struct code){{id[0], id[0] ? id[1] : (char)0, 0}};
}
API(int, tgetflag)(const char *id) { return flag(code(id).text, boolcodes) > 0; }
API(int, tgetnum)(const char *id) {
    int value = number(code(id).text, numcodes);
    return value < 0 ? -1 : value;
}
API(char *, tgetstr)(const char *id, char **area) {
    int index = cur_term ? find_string(code(id).text, strcodes) : -1;
    char *text = index < 0 ? NULL : cur_term->Strings[index];
    if (!text || !area || !*area) return text;
    size_t size = strlen(text) + 1;
    char *copy = memcpy(*area, text, size);
    *area += size;
    return copy;
}
