// GNU readline's interface, as far as editline has it.
#include "Edit.h"

typedef struct {
    int length;
} HIST_STATE;
typedef char *completer(const char *text, int state);
typedef char **chooser(const char *text, int start, int end);

EXPORT const char *rl_library_version = "EditLine wrapper";
EXPORT int rl_readline_version = 0x0402;
EXPORT char *rl_readline_name = "", *rl_terminal_name, *rl_prompt;
EXPORT FILE *rl_instream, *rl_outstream;
EXPORT char *rl_line_buffer;
EXPORT int rl_point, rl_end, rl_done, rl_already_prompted;
EXPORT int history_base = 1, history_length, max_input_history, history_offset;
EXPORT char history_expansion_char = '!', history_subst_char = '^';
EXPORT char *rl_basic_word_break_characters = " \t\n\"\\'`@$><=;|&{(";
EXPORT char *rl_completer_word_break_characters, *rl_completer_quote_characters;
EXPORT char *rl_special_prefixes;
EXPORT char *(*rl_completion_word_break_hook)(void);
EXPORT completer *rl_completion_entry_function;
EXPORT chooser *rl_attempted_completion_function;
EXPORT int rl_attempted_completion_over, rl_completion_type, rl_completion_query_items = 100;
EXPORT int rl_completion_append_character = ' ', rl_inhibit_completion;
EXPORT int rl_filename_completion_desired, rl_ignore_completion_duplicates;
EXPORT int _rl_print_completions_horizontally, readline_echoing_p = 1, rl_catch_signals = 1;
EXPORT int (*rl_pre_input_hook)(void), (*rl_startup_hook)(void), (*rl_event_hook)(void);
EXPORT int (*rl_getc_function)(FILE *stream);
EXPORT void (*rl_redisplay_function)(void), (*rl_prep_term_function)(int);
EXPORT void (*rl_deprep_term_function)(void);
EXPORT void (*rl_completion_display_matches_hook)(char **matches, int count, int longest);

static struct editor *editor;
static struct history *lines;
static int stifled = -1;

static const char *recall(struct editor *unused, int back) {
    (void)unused;
    return back <= lines->count ? lines->entries[lines->count - back].line : NULL;
}

// The program reads and changes the line through variables.
static void publish(void) {
    rl_line_buffer = editor->line;
    rl_point = (int)editor->cursor;
    rl_end = (int)editor->size;
}
static void take_back(void) {
    if (rl_point >= 0 && rl_point <= (int)editor->size) editor->cursor = (size_t)rl_point;
}

// Completing the word before the cursor.
static int compare_texts(const void *left, const void *right) {
    return strcmp(*(char *const *)left, *(char *const *)right);
}
// All answers, after what they have in common.
EXPORT char **rl_completion_matches(const char *text, completer *complete) {
    char **matches = calloc(2, sizeof *matches), *next;
    size_t count = 0;
    while (matches && (next = complete(text, (int)count))) {
        char **more = realloc(matches, (count + 3) * sizeof *matches);
        if (!more) break;
        matches = more;
        matches[++count] = next;
    }
    if (!matches || !count) {
        free(matches);
        return NULL;
    }
    matches[count + 1] = NULL;
    size_t common = strlen(matches[1]);
    for (size_t i = 2; i <= count; i++)
        for (size_t j = 0; j < common; j++)
            if (matches[1][j] != matches[i][j]) common = j;
    matches[0] = calloc(1, common + 1);
    if (matches[0]) memcpy(matches[0], matches[1], common);
    return matches;
}
EXPORT char **completion_matches(const char *text, completer *complete) {
    return rl_completion_matches(text, complete);
}
EXPORT void rl_display_match_list(char **matches, int count, int longest) {
    int rows, columns;
    window_size(editor, &rows, &columns);
    int width = longest + 2, across = columns / width > 0 ? columns / width : 1;
    int down = (count + across - 1) / across;
    qsort(matches + 1, (size_t)count, sizeof *matches, compare_texts);
    for (int row = 0; row < down; row++) {
        for (int i = row; i < count; i += down) {
            fputs(matches[i + 1], editor->out);
            for (int left = i + down < count ? width - (int)strlen(matches[i + 1]) : 0; left-- > 0;)
                fputc(' ', editor->out);
        }
        fputs("\r\n", editor->out);
    }
}

typedef struct folder DIR;
struct item { // struct dirent
    uint64_t number, offset;
    unsigned short record, size;
    unsigned char type;
    char name[1024];
};
DIR *opendir(const char *path);
struct item *readdir(DIR *folder);
int closedir(DIR *folder);
struct user { // struct passwd
    char *name, *password;
    unsigned user, group;
    long change;
    char *class, *full_name, *home;
};
struct user *getpwnam(const char *name);
struct user *getpwent(void);
void endpwent(void);

EXPORT char *tilde_expand(char *path) {
    if (*path != '~') return strdup(path);
    size_t size = strcspn(path, "/");
    const char *home = getenv("HOME");
    if (size > 1) {
        char name[256];
        snprintf(name, sizeof name, "%.*s", (int)(size - 1), path + 1);
        struct user *user = getpwnam(name);
        home = user ? user->home : NULL;
    }
    if (!home) return strdup(path);
    size_t room = strlen(home) + strlen(path + size) + 1;
    char *result = malloc(room);
    if (result) snprintf(result, room, "%s%s", home, path + size);
    return result;
}
EXPORT char *rl_filename_completion_function(const char *text, int state) {
    static DIR *folder;
    static const char *name;
    if (!state) {
        if (folder) closedir(folder);
        name = strrchr(text, '/');
        name = name ? name + 1 : text;
        char *start = strdup(text);
        if (!start) return NULL;
        start[name - text] = 0;
        char *path = tilde_expand(start);
        folder = path ? opendir(*path ? path : ".") : NULL;
        free(path);
        free(start);
    }
    struct item *item;
    while (folder && (item = readdir(folder))) {
        size_t size = strlen(name);
        if (strncmp(item->name, name, size)) continue;
        if (*item->name == '.' && (!size || !strcmp(item->name, ".") || !strcmp(item->name, "..")))
            continue;
        size_t room = (size_t)(name - text) + strlen(item->name) + 1;
        char *result = malloc(room);
        if (result) snprintf(result, room, "%.*s%s", (int)(name - text), text, item->name);
        return result;
    }
    if (folder) closedir(folder);
    folder = NULL;
    return NULL;
}
EXPORT char *filename_completion_function(const char *text, int state) {
    return rl_filename_completion_function(text, state);
}
EXPORT char *username_completion_function(const char *text, int state) {
    struct user *user;
    if (*text == '~') text++;
    if (!state) endpwent();
    while ((user = getpwent()))
        if (!strncmp(user->name, text, strlen(text))) return strdup(user->name);
    endpwent();
    return NULL;
}

static _Bool is_folder(const char *text) {
    unsigned short status[72]; // struct stat, with the mode in the third number
    int stat(const char *path, void *status);
    char *path = tilde_expand((char *)text);
    _Bool result = path && !stat(path, status) && (status[2] & 0170000) == 0040000;
    free(path);
    return result;
}
EXPORT int rl_complete(int count, int key) {
    (void)count;
    if (rl_inhibit_completion) {
        insert_text(editor, (char[]){(char)key}, 1);
        return 0;
    }
    char *breaks = rl_completion_word_break_hook ? rl_completion_word_break_hook() : NULL;
    if (!breaks) breaks = rl_completer_word_break_characters;
    if (!breaks) breaks = rl_basic_word_break_characters;
    size_t start = editor->cursor;
    while (start && !strchr(breaks, editor->line[start - 1])) start--;
    if (start && rl_special_prefixes && strchr(rl_special_prefixes, editor->line[start - 1])) start--;
    size_t size = editor->cursor - start;
    char *text = malloc(size + 1);
    if (!text) return 1;
    memcpy(text, editor->line + start, size);
    text[size] = 0;

    char **matches = NULL;
    _Bool files = 0;
    publish();
    rl_attempted_completion_over = 0;
    rl_completion_type = '\t';
    if (rl_attempted_completion_function)
        matches = rl_attempted_completion_function(text, (int)start, (int)editor->cursor);
    if (!matches && !rl_attempted_completion_over) {
        completer *entry = rl_completion_entry_function;
        files = !entry && !rl_attempted_completion_function;
        matches = rl_completion_matches(text, entry ? entry : rl_filename_completion_function);
    }
    free(text);
    if (!matches || !matches[0]) {
        free(matches);
        beep_at(editor);
        return 1;
    }
    int found = 0, longest = 0;
    while (matches[found + 1]) {
        int length = (int)strlen(matches[++found]);
        if (length > longest) longest = length;
    }
    size_t common = strlen(matches[0]);
    // An answer can also change what was typed, but not to less.
    if (common && (common > size || found <= 1)) {
        delete_text(editor, start, editor->cursor);
        editor->cursor = start;
        insert_text(editor, matches[0], common);
    }
    if (found <= 1) {
        char last = (char)rl_completion_append_character;
        if (files || rl_filename_completion_desired)
            if (is_folder(matches[0])) last = '/';
        if (last) insert_text(editor, &last, 1);
    } else if (common <= size && editor->last_key != key) {
        beep_at(editor); // the second time shows them all
    } else if (common <= size) {
        leave_line(editor);
        if (rl_completion_display_matches_hook) {
            rl_completion_display_matches_hook(matches, found, longest);
        } else {
            rl_display_match_list(matches, found, longest);
        }
    }
    for (int i = 0; matches[i]; i++) free(matches[i]);
    free(matches);
    return 0;
}
static unsigned char complete_word(struct editor *unused, int key) {
    (void)unused;
    rl_complete(1, key);
    return CC_REFRESH;
}

// Keys with a function of the program.
typedef int key_function(int count, int key);
static key_function *functions[256];
static unsigned char call_function(struct editor *unused, int key) {
    (void)unused;
    publish();
    rl_done = 0;
    functions[key](1, key);
    take_back();
    return rl_done ? CC_NEWLINE : CC_REFRESH;
}
EXPORT int rl_insert(int count, int key) {
    while (count-- > 0) insert_text(editor, (char[]){(char)key}, 1);
    publish();
    return 0;
}
EXPORT int rl_newline(int count, int key) {
    (void)count, (void)key;
    rl_done = 1;
    return 0;
}

EXPORT int rl_initialize(void) {
    extern FILE *__stdinp, *__stdoutp, *__stderrp;
    if (!lines) lines = history_init();
    if (editor) return 0;
    if (!rl_instream) rl_instream = __stdinp;
    if (!rl_outstream) rl_outstream = __stdoutp;
    editor = new_editor(rl_instream, rl_outstream, __stderrp);
    if (!editor || !lines) return -1;
    editor->recall = recall;
    editor->complete = complete_word;
    publish();
    return 0;
}
static struct history *old_lines(void) {
    if (!lines) lines = history_init();
    return lines;
}

EXPORT int rl_bind_key(int key, key_function *function) {
    if (rl_initialize() || key < 0 || key > 255) return -1;
    functions[key] = function;
    editor->own[key].function = function ? call_function : NULL;
    return 0;
}
EXPORT int rl_set_prompt(const char *prompt) {
    free(rl_prompt);
    rl_prompt = strdup(prompt ? prompt : "");
    if (editor) editor->prompt = rl_prompt;
    return rl_prompt ? 0 : -1;
}

static _Bool start(const char *prompt) {
    if (rl_initialize() || rl_set_prompt(prompt)) return 0;
    // The program may have changed these.
    editor->in = rl_instream;
    editor->out = rl_outstream;
    editor->catch_signals = rl_catch_signals != 0;
    editor->plain = !isatty(fileno(rl_instream));
    if (rl_startup_hook) rl_startup_hook();
    begin_line(editor);
    publish();
    if (rl_pre_input_hook) {
        rl_pre_input_hook();
        take_back();
        if (!editor->plain) show_line(editor);
    }
    return 1;
}
static char *finish(int result) {
    end_line(editor, result);
    publish();
    return result == CC_NEWLINE ? strdup(editor->line) : NULL;
}
EXPORT char *readline(const char *prompt) {
    int result;
    if (!start(prompt)) return NULL;
    while ((result = handle_key(editor)) == CC_NORM) {}
    return finish(result);
}

// The program waits for input itself, and calls us when there is some.
static void (*line_handler)(char *line);
EXPORT void rl_callback_handler_install(const char *prompt, void (*handler)(char *)) {
    line_handler = handler;
    start(prompt);
}
EXPORT void rl_callback_handler_remove(void) {
    if (line_handler) set_raw_mode(editor, 0);
    line_handler = NULL;
}
EXPORT void rl_callback_read_char(void) {
    if (!line_handler) return;
    int result = handle_key(editor);
    publish();
    if (result == CC_NORM) return;
    line_handler(finish(result));
    if (line_handler) begin_line(editor);
}

// What functions of the program do with the line.
EXPORT int rl_insert_text(const char *text) {
    if (rl_initialize()) return 0;
    take_back();
    insert_text(editor, text, strlen(text));
    publish();
    return (int)strlen(text);
}
EXPORT int rl_kill_text(int from, int to) {
    if (from >= 0 && to >= from) delete_text(editor, (size_t)from, (size_t)to);
    publish();
    return 0;
}
EXPORT int rl_delete_text(int from, int to) { return rl_kill_text(from, to); }
EXPORT void rl_replace_line(const char *text, int unused) {
    (void)unused;
    if (rl_initialize()) return;
    set_line(editor, text);
    publish();
}
EXPORT void rl_redisplay(void) {
    if (!editor || editor->plain) return;
    take_back();
    show_line(editor);
}
EXPORT void rl_forced_update_display(void) { rl_redisplay(); }
EXPORT int rl_on_new_line(void) {
    if (editor) editor->cursor_row = editor->last_row = 0;
    return 0;
}
EXPORT int rl_crlf(void) {
    if (editor) fputs("\r\n", editor->out);
    return 0;
}
EXPORT int rl_ding(void) {
    if (editor) beep_at(editor);
    return 0;
}
EXPORT int rl_get_previous_history(int count, int key) {
    (void)key;
    if (show_history(editor, editor->back + count) == CC_ERROR) return 1;
    publish();
    return 0;
}
EXPORT int rl_read_key(void) { return rl_initialize() ? -1 : read_key(editor); }
EXPORT void rl_stuff_char(int byte) {
    if (!rl_initialize()) push_text(editor, (char[]){(char)byte, 0});
}
EXPORT int _rl_abort_internal(void) {
    beep_at(editor);
    return -1;
}
EXPORT void rl_prep_terminal(int unused) {
    (void)unused;
    if (!rl_initialize()) set_raw_mode(editor, 1);
}
EXPORT void rl_deprep_terminal(void) {
    if (editor) set_raw_mode(editor, 0);
}
EXPORT void rl_reset_terminal(const char *name) { (void)name; }
EXPORT void rl_cleanup_after_signal(void) { rl_deprep_terminal(); }
EXPORT void rl_free_line_state(void) {}
EXPORT void rl_get_screen_size(int *rows, int *columns) {
    int height = 24, width = 80;
    if (!rl_initialize()) window_size(editor, &height, &width);
    if (rows) *rows = height;
    if (columns) *columns = width;
}
EXPORT void rl_set_screen_size(int rows, int columns) { (void)rows, (void)columns; }
// Settings of the user are not read, so there is nothing that these change.
EXPORT int rl_read_init_file(const char *path) {
    (void)path;
    return 0;
}
EXPORT int rl_parse_and_bind(const char *text) {
    (void)text;
    return 0;
}
EXPORT int rl_variable_bind(const char *name, const char *value) {
    (void)name, (void)value;
    return 0;
}
EXPORT int rl_add_defun(const char *name, key_function *function, int key) {
    (void)name;
    return key < 0 ? 0 : rl_bind_key(key, function);
}

// The history. Numbers start with `history_base`.
static void count_lines(void) {
    history_length = lines->count;
    history_base = lines->count ? lines->entries[0].number : 1;
}
EXPORT void using_history(void) { history_offset = old_lines() ? lines->count : 0; }
EXPORT int add_history(const char *line) {
    if (!old_lines() || enter(lines, line) < 0) return 0;
    count_lines();
    history_offset = lines->count;
    return 0;
}
EXPORT void clear_history(void) {
    if (!old_lines()) return;
    clear_entries(lines);
    count_lines();
    history_offset = 0;
}
EXPORT void stifle_history(int limit) {
    if (!old_lines()) return;
    max_input_history = stifled = limit;
    limit_entries(lines, limit);
    count_lines();
}
EXPORT int unstifle_history(void) {
    int old = stifled;
    if (old_lines()) lines->limit = INT_MAX;
    stifled = -1;
    max_input_history = 0;
    return old;
}
EXPORT int history_is_stifled(void) { return stifled >= 0; }
static struct entry *entry_at(int index) {
    return old_lines() && index >= 0 && index < lines->count ? &lines->entries[index] : NULL;
}
EXPORT int where_history(void) { return history_offset; }
EXPORT int history_set_pos(int offset) {
    if (offset < 0 || offset > old_lines()->count) return 0;
    history_offset = offset;
    return 1;
}
EXPORT struct entry *current_history(void) { return entry_at(history_offset); }
EXPORT struct entry *previous_history(void) {
    return history_offset ? entry_at(--history_offset) : NULL;
}
EXPORT struct entry *next_history(void) {
    return entry_at(history_offset) ? entry_at(++history_offset) : NULL;
}
EXPORT struct entry *history_get(int number) { return entry_at(number - history_base); }
EXPORT struct entry *remove_history(int index) {
    struct entry *old = entry_at(index), *copy = old ? malloc(sizeof *copy) : NULL;
    if (!copy) return NULL;
    *copy = (struct entry){strdup(old->line), old->data, old->number}; // the program frees it
    remove_entry(lines, index);
    history_length = lines->count;
    return copy;
}
EXPORT void *free_history_entry(struct entry *entry) {
    void *data = entry ? entry->data : NULL;
    if (entry) free(entry->line);
    free(entry);
    return data;
}
EXPORT struct entry *replace_history_entry(int index, const char *line, void *data) {
    struct entry *old = entry_at(index), *copy = old ? malloc(sizeof *copy) : NULL;
    if (!copy) return NULL;
    *copy = *old;
    old->line = strdup(line);
    old->data = data;
    return copy;
}
EXPORT int history_total_bytes(void) {
    size_t bytes = 0;
    for (int i = 0; i < old_lines()->count; i++) bytes += strlen(lines->entries[i].line);
    return (int)bytes;
}
EXPORT HIST_STATE *history_get_history_state(void) {
    HIST_STATE *state = malloc(sizeof *state);
    if (state) state->length = old_lines()->count;
    return state;
}
// Returns the place of the text in the line, which becomes the current one.
static int search(const char *text, int direction, _Bool at_start) {
    int index = history_offset;
    if (index >= old_lines()->count) index = lines->count - 1;
    for (; index >= 0 && index < lines->count; index += direction < 0 ? -1 : 1) {
        const char *line = lines->entries[index].line, *found = strstr(line, text);
        if (!found || (at_start && strncmp(line, text, strlen(text)))) continue;
        history_offset = index;
        return at_start ? 0 : (int)(found - line);
    }
    return -1;
}
EXPORT int history_search(const char *text, int direction) { return search(text, direction, 0); }
EXPORT int history_search_prefix(const char *text, int direction) {
    return search(text, direction, 1);
}
EXPORT int history_search_pos(const char *text, int direction, int offset) {
    int old = history_offset;
    history_offset = offset < 0 ? 0 : offset;
    int result = search(text, direction, 0), found = history_offset;
    history_offset = old;
    return result < 0 ? -1 : found;
}
static const char *usual_path(char *path) {
    const char *home = getenv("HOME");
    if (home) snprintf(path, PATH_SIZE, "%s/.history", home);
    return home ? path : NULL;
}
EXPORT int read_history(const char *path) {
    char usual[PATH_SIZE];
    if (!path) path = usual_path(usual);
    if (!path || !old_lines() || load_history(lines, path) < 0) return path && errno ? errno : EINVAL;
    count_lines();
    history_offset = lines->count;
    return 0;
}
EXPORT int write_history(const char *path) {
    char usual[PATH_SIZE];
    if (!path) path = usual_path(usual);
    return !path || !old_lines() || save_history(lines, path) < 0 ? (errno ? errno : EINVAL) : 0;
}
EXPORT int history_truncate_file(const char *path, int limit) {
    struct history *file = history_init();
    char usual[PATH_SIZE];
    if (!path) path = usual_path(usual);
    if (!file || !path || load_history(file, path) < 0) {
        history_end(file);
        return errno ? errno : EINVAL;
    }
    limit_entries(file, limit);
    int result = save_history(file, path) < 0 ? errno : 0;
    history_end(file);
    return result;
}

// Words, with quotes around some of them.
static size_t word_size(const char *text) {
    size_t size = 0;
    char quote = 0;
    for (; text[size] && (quote || !strchr(" \t\n", text[size])); size++) {
        if (text[size] == '\\' && text[size + 1]) {
            size++;
        } else if (quote ? text[size] == quote : strchr("'\"`", text[size]) != NULL) {
            quote = quote ? 0 : text[size];
        }
    }
    return size;
}
EXPORT char **history_tokenize(const char *text) {
    char **words = calloc(1, sizeof *words);
    for (size_t count = 0; words;) {
        text += strspn(text, " \t\n");
        size_t size = word_size(text);
        if (!size) break;
        char **more = realloc(words, (count + 2) * sizeof *words);
        char *word = malloc(size + 1);
        if (!more || !word) return more ? more : words;
        words = more;
        memcpy(word, text, size);
        word[size] = 0;
        words[count++] = word;
        words[count] = NULL;
        text += size;
    }
    return words;
}
// The words from `first` to `last`. `$` is the last one.
EXPORT char *history_arg_extract(int first, int last, const char *text) {
    char **words = history_tokenize(text), *result = NULL;
    int count = 0;
    size_t size = 1;
    while (words && words[count]) size += strlen(words[count++]) + 1;
    if (first == '$') first = count - 1;
    if (last == '$') last = count - 1;
    if (first >= 0 && last < count && first <= last && (result = calloc(1, size))) {
        for (int i = first; i <= last; i++) {
            strcat(result, words[i]);
            if (i < last) strcat(result, " ");
        }
    }
    for (int i = 0; i < count; i++) free(words[i]);
    free(words);
    return result;
}

// Find what `!` stands for: !!, !5, !-2, !start or !?part?
EXPORT const char *get_history_event(const char *text, int *at, int quote) {
    int i = *at, count = old_lines()->count, index = -1;
    if (text[i++] != history_expansion_char) return NULL;
    char *end;
    if (text[i] == history_expansion_char || !text[i]) {
        index = count - 1;
        i += text[i] != 0;
    } else if (isdigit((unsigned char)text[i]) ||
               (text[i] == '-' && isdigit((unsigned char)text[i + 1]))) {
        long number = strtol(text + i, &end, 10);
        index = (int)(number < 0 ? count + number : number - history_base);
        i = (int)(end - text);
    } else {
        _Bool inside = text[i] == '?';
        char wanted[256];
        size_t size;
        if (inside) i++;
        size = strcspn(text + i, inside ? "?\n" : " \t\n:");
        if (quote && !inside)
            for (size_t j = 0; j < size; j++)
                if (text[(size_t)i + j] == quote) size = j;
        if (!size || size >= sizeof wanted) return NULL;
        memcpy(wanted, text + i, size);
        wanted[size] = 0;
        i += (int)size;
        if (inside && text[i] == '?') i++;
        for (index = count - 1; index >= 0; index--) {
            const char *line = lines->entries[index].line;
            if (inside ? strstr(line, wanted) != NULL : !strncmp(line, wanted, size)) break;
        }
    }
    struct entry *entry = entry_at(index);
    if (entry) *at = i;
    return entry ? entry->line : NULL;
}
// Returns 1 if something was replaced, 0 if not, and -1 after a message for an
// event that does not exist.
EXPORT int history_expand(char *text, char **result) {
    size_t size = 0, room = strlen(text) + 1;
    char *out = malloc(room);
    char changed[1024];
    int replaced = 0;
    if (!out || rl_initialize()) return -1;
    // ^old^new^ changes the last line.
    if (*text == history_subst_char && old_lines()->count) {
        const char *last = lines->entries[lines->count - 1].line;
        char *old = strdup(text + 1), *new = old ? strchr(old, history_subst_char) : NULL;
        const char *found = NULL;
        if (new) {
            *new++ = 0;
            new[strcspn(new, (char[]){history_subst_char, 0})] = 0;
            found = strstr(last, old);
        }
        if (found)
            snprintf(changed, sizeof changed, "%.*s%s%s", (int)(found - last), last, new,
                     found + strlen(old));
        free(old);
        free(out);
        *result = strdup(found ? changed : last);
        return 1;
    }
    for (int i = 0; text[i];) {
        const char *piece = text + i;
        size_t length = 1;
        char *words = NULL;
        if (text[i] == '\\' && text[i + 1] == history_expansion_char) {
            piece++;
            i += 2;
        } else if (text[i] == history_expansion_char && text[i + 1] &&
                   !strchr(" \t\n=(", text[i + 1])) {
            int next = i;
            if (text[i + 1] == '$' && old_lines()->count) { // !$, the last word
                words = history_arg_extract('$', '$', lines->entries[lines->count - 1].line);
                piece = words;
                next += 2;
            } else {
                piece = get_history_event(text, &next, 0);
            }
            if (!piece) {
                fputs(text + i + 1, rl_outstream);
                fputs(": Event not found\n", rl_outstream);
                *out = 0;
                *result = out;
                return -1;
            }
            length = strlen(piece);
            replaced = 1;
            i = next;
        } else {
            i++;
        }
        if (size + length + 1 > room) {
            char *more = realloc(out, room = (size + length + 1) * 2);
            if (!more) return -1;
            out = more;
        }
        memcpy(out + size, piece, length);
        size += length;
        free(words);
    }
    out[size] = 0;
    *result = out;
    return replaced;
}
