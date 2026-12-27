// editline's own interface (histedit.h).
#include "Edit.h"

struct line_editor;
typedef const char *prompt_function(struct line_editor *editor);
struct line_editor {
    struct editor *core;
    char *name, *text;
    prompt_function *prompt, *right_prompt;
    char right_marker;
    int (*history)(void *history, HistEvent *event, int operation, ...);
    void *history_data, *client_data;
    void (*resized)(struct line_editor *editor, void *data);
    void *resized_data;
    unsigned char (*functions[256])(struct line_editor *editor, int key);
    struct {
        char *name;
        unsigned char (*function)(struct line_editor *editor, int key);
    } added[32];
    int added_count;
    _Bool unbuffered, off;
    struct {
        const char *buffer, *cursor, *end;
    } info;
};

static const char *no_prompt(struct line_editor *editor) {
    (void)editor;
    return "? ";
}
static const char *recall(struct editor *core, int back) {
    enum { H_FIRST = 3, H_NEXT = 6 };
    struct line_editor *editor = core->owner;
    HistEvent event;
    if (!editor->history || editor->history(editor->history_data, &event, H_FIRST) < 0) return NULL;
    while (--back)
        if (editor->history(editor->history_data, &event, H_NEXT) < 0) return NULL;
    // What was entered ends with a new line.
    size_t size = strlen(event.text);
    if (size && event.text[size - 1] == '\n') size--;
    free(editor->text);
    editor->text = malloc(size + 1);
    if (!editor->text) return NULL;
    memcpy(editor->text, event.text, size);
    editor->text[size] = 0;
    return editor->text;
}

EXPORT struct line_editor *el_init(const char *name, FILE *in, FILE *out, FILE *error) {
    struct line_editor *editor = calloc(1, sizeof *editor);
    if (!editor) return NULL;
    editor->core = new_editor(in, out, error);
    editor->name = strdup(name);
    editor->prompt = no_prompt;
    if (!editor->core || !editor->name) {
        free(editor);
        return NULL;
    }
    editor->core->owner = editor;
    editor->core->recall = recall;
    return editor;
}
EXPORT void el_end(struct line_editor *editor) {
    if (!editor) return;
    free_editor(editor->core);
    for (int i = 0; i < editor->added_count; i++) free(editor->added[i].name);
    free(editor->name);
    free(editor->text);
    free(editor);
}
EXPORT void el_reset(struct line_editor *editor) {
    set_raw_mode(editor->core, 0);
    delete_text(editor->core, 0, editor->core->size);
}

// Returns the line with its new line, or NULL at the end.
EXPORT const char *el_gets(struct line_editor *editor, int *count) {
    struct editor *core = editor->core;
    int result = CC_NORM, unused;
    if (!count) count = &unused;
    core->prompt = editor->prompt(editor);
    if (editor->unbuffered) {
        // One key at a time. The program looks at the line after each.
        if (!core->in_raw_mode) begin_line(core);
        result = handle_key(core);
    } else {
        result = edit_line(core);
    }
    if (result == CC_NEWLINE) {
        core->cursor = core->size;
        insert_text(core, "\n", 1);
    }
    *count = result == CC_EOF || result == CC_FATAL ? (errno == EINTR ? -1 : 0) : (int)core->size;
    if (*count <= 0) return NULL;
    return core->line;
}

// Functions of the program for keys.
static unsigned char call_function(struct editor *core, int key) {
    struct line_editor *editor = core->owner;
    return editor->functions[key](editor, key);
}
// A key as `bind` writes it: ^R, \t, \e or the character itself.
static int parse_key(const char *text) {
    if (text[0] == '^' && text[1]) return text[1] == '?' ? 127 : text[1] & 31;
    if (text[0] != '\\' || !text[1]) return text[1] ? -1 : (unsigned char)text[0];
    static const char letters[] = "abefnrtv", values[] = "\a\b\33\f\n\r\t\v";
    const char *found = strchr(letters, text[1]);
    if (found) return values[found - letters];
    return isdigit((unsigned char)text[1]) ? (int)strtol(text + 1, NULL, 8) & 255 : -1;
}
static int bind(struct line_editor *editor, const char *key, const char *name) {
    int code = key ? parse_key(key) : -1;
    if (code < 0 || !name) return key && !name ? 0 : -1;
    for (int i = 0; i < editor->added_count; i++) {
        if (strcmp(editor->added[i].name, name)) continue;
        editor->functions[code] = editor->added[i].function;
        editor->core->own[code].function = call_function;
        return 0;
    }
    // Commands of editline itself stay on their usual keys.
    return 0;
}

enum operation {
    EL_PROMPT,
    EL_TERMINAL,
    EL_EDITOR,
    EL_SIGNAL,
    EL_BIND,
    EL_TELLTC,
    EL_SETTC,
    EL_ECHOTC,
    EL_SETTY,
    EL_ADDFN,
    EL_HIST,
    EL_EDITMODE,
    EL_RPROMPT,
    EL_GETCFN,
    EL_CLIENTDATA,
    EL_UNBUFFERED,
    EL_PREP_TERM,
    EL_GETTC,
    EL_GETFP,
    EL_SETFP,
    EL_REFRESH,
    EL_PROMPT_ESC,
    EL_RPROMPT_ESC,
    EL_RESIZE,
};
EXPORT int el_set(struct line_editor *editor, int operation, ...) {
    va_list arguments;
    if (!editor) return -1;
    struct editor *core = editor->core;
    int result = 0;
    va_start(arguments, operation);
    switch (operation) {
        case EL_PROMPT:
        case EL_PROMPT_ESC: {
            prompt_function *prompt = va_arg(arguments, prompt_function *);
            editor->prompt = prompt ? prompt : no_prompt;
            core->marker = operation == EL_PROMPT_ESC ? (char)va_arg(arguments, int) : 0;
            break;
        }
        case EL_RPROMPT:
        case EL_RPROMPT_ESC: // kept, but not shown
            editor->right_prompt = va_arg(arguments, prompt_function *);
            if (operation == EL_RPROMPT_ESC) editor->right_marker = (char)va_arg(arguments, int);
            break;
        case EL_SIGNAL: core->catch_signals = va_arg(arguments, int) != 0; break;
        case EL_BIND: {
            const char *key = va_arg(arguments, const char *);
            result = bind(editor, key, key ? va_arg(arguments, const char *) : NULL);
            break;
        }
        case EL_ADDFN: {
            const char *name = va_arg(arguments, const char *);
            va_arg(arguments, const char *); // what it does
            if (editor->added_count == 32) {
                result = -1;
                break;
            }
            editor->added[editor->added_count].name = strdup(name);
            editor->added[editor->added_count++].function =
                va_arg(arguments, unsigned char (*)(struct line_editor *, int));
            break;
        }
        case EL_HIST:
            editor->history = va_arg(arguments, int (*)(void *, HistEvent *, int, ...));
            editor->history_data = va_arg(arguments, void *);
            break;
        case EL_EDITMODE:
            editor->off = !va_arg(arguments, int);
            core->plain = editor->off || !isatty(fileno(core->in));
            break;
        case EL_GETCFN:
            // Keys always come from the stream.
            if (va_arg(arguments, void *)) result = -1;
            break;
        case EL_CLIENTDATA: editor->client_data = va_arg(arguments, void *); break;
        case EL_UNBUFFERED:
            editor->unbuffered = va_arg(arguments, int) != 0;
            if (!editor->unbuffered) set_raw_mode(core, 0);
            break;
        case EL_PREP_TERM: set_raw_mode(core, va_arg(arguments, int) != 0); break;
        case EL_REFRESH: show_line(core); break;
        case EL_SETFP: {
            int which = va_arg(arguments, int);
            FILE *stream = va_arg(arguments, FILE *);
            if (which == 0) core->in = stream;
            if (which == 1) core->out = stream;
            if (which == 2) core->error = stream;
            if (which < 0 || which > 2) result = -1;
            core->plain = editor->off || !isatty(fileno(core->in));
            break;
        }
        case EL_RESIZE:
            editor->resized = va_arg(arguments, void (*)(struct line_editor *, void *));
            editor->resized_data = va_arg(arguments, void *);
            break;
        // The keys are always those of emacs, and the terminal is as it is.
        case EL_EDITOR:
        case EL_TERMINAL:
        case EL_SETTY:
        case EL_SETTC:
        case EL_TELLTC:
        case EL_ECHOTC: break;
        default: result = -1;
    }
    va_end(arguments);
    return result;
}
EXPORT int el_get(struct line_editor *editor, int operation, ...) {
    va_list arguments;
    if (!editor) return -1;
    va_start(arguments, operation);
    int which = operation == EL_GETFP ? va_arg(arguments, int) : 0, result = 0;
    void *out = va_arg(arguments, void *);
    struct editor *core = editor->core;
    switch (operation) {
        case EL_PROMPT:
        case EL_PROMPT_ESC: *(prompt_function **)out = editor->prompt; break;
        case EL_RPROMPT:
        case EL_RPROMPT_ESC: *(prompt_function **)out = editor->right_prompt; break;
        case EL_EDITOR: *(const char **)out = "emacs"; break;
        case EL_TERMINAL: *(const char **)out = getenv("TERM"); break;
        case EL_SIGNAL: *(int *)out = core->catch_signals; break;
        case EL_EDITMODE: *(int *)out = !editor->off; break;
        case EL_UNBUFFERED: *(int *)out = editor->unbuffered; break;
        case EL_CLIENTDATA: *(void **)out = editor->client_data; break;
        case EL_GETCFN: *(void **)out = NULL; break;
        case EL_GETFP:
            *(FILE **)out = which == 0 ? core->in : which == 1 ? core->out : core->error;
            break;
        default: result = -1;
    }
    va_end(arguments);
    return result;
}

EXPORT const void *el_line(struct line_editor *editor) {
    editor->info.buffer = editor->core->line;
    editor->info.cursor = editor->core->line + editor->core->cursor;
    editor->info.end = editor->core->line + editor->core->size;
    return &editor->info;
}
EXPORT int el_insertstr(struct line_editor *editor, const char *text) {
    if (!text || !*text) return -1;
    insert_text(editor->core, text, strlen(text));
    return 0;
}
EXPORT void el_deletestr(struct line_editor *editor, int count) {
    struct editor *core = editor->core;
    size_t from = core->cursor;
    while (count-- > 0) from = before(core, from);
    delete_text(core, from, core->cursor);
}
EXPORT void el_push(struct line_editor *editor, const char *text) { push_text(editor->core, text); }
EXPORT int el_getc(struct line_editor *editor, char *result) {
    set_raw_mode(editor->core, 1);
    int byte = read_key(editor->core);
    if (byte >= 0) *result = (char)byte;
    return byte >= 0;
}
EXPORT void el_beep(struct line_editor *editor) { beep_at(editor->core); }
EXPORT void el_resize(struct line_editor *editor) {
    if (editor->resized) editor->resized(editor, editor->resized_data);
    if (editor->core->in_raw_mode) show_line(editor->core);
}

// Commands of the user, as in ~/.editrc: only `bind` has a meaning here.
EXPORT int el_parse(struct line_editor *editor, int count, const char **words) {
    if (count < 1) return -1;
    const char *name = strchr(words[0], ':');
    if (name && strncmp(words[0], editor->name, (size_t)(name - words[0]))) return 0;
    name = name ? name + 1 : words[0];
    if (!strcmp(name, "bind")) return count > 2 ? bind(editor, words[1], words[2]) : 0;
    return 0;
}
char **history_tokenize(const char *text);
EXPORT int el_source(struct line_editor *editor, const char *path) {
    char usual[PATH_SIZE];
    const char *home = getenv("HOME");
    if (!path) {
        if (!home) return -1;
        snprintf(usual, sizeof usual, "%s/.editrc", home);
        path = usual;
    }
    FILE *file = fopen(path, "r");
    if (!file) return -1;
    char *line = NULL;
    size_t room = 0;
    int result = 0;
    while (getline(&line, &room, file) > 0) {
        char **words = history_tokenize(line);
        int count = 0;
        while (words && words[count]) count++;
        if (count && words[0][0] != '#' && el_parse(editor, count, (const char **)words) < 0)
            result = -1;
        for (int i = 0; i < count; i++) free(words[i]);
        free(words);
    }
    free(line);
    fclose(file);
    return result;
}

// Files as answers to the tab key, for programs that bind these themselves.
char **rl_completion_matches(const char *text, char *(*complete)(const char *, int));
char *rl_filename_completion_function(const char *text, int state);
static unsigned char complete_file(struct line_editor *editor, int key) {
    (void)key;
    struct editor *core = editor->core;
    size_t start = core->cursor;
    while (start && !strchr(" \t\"'`@$><=;|&{(", core->line[start - 1])) start--;
    size_t size = core->cursor - start;
    char *text = malloc(size + 1);
    if (!text) return CC_ERROR;
    memcpy(text, core->line + start, size);
    text[size] = 0;
    char **matches = rl_completion_matches(text, rl_filename_completion_function);
    free(text);
    if (!matches) return CC_ERROR;
    size_t common = strlen(matches[0]);
    if (common > size) insert_text(core, matches[0] + size, common - size);
    unsigned char result = matches[2] && common == size ? CC_REFRESH_BEEP : CC_REFRESH;
    for (int i = 0; matches[i]; i++) free(matches[i]);
    free(matches);
    return result;
}
EXPORT unsigned char _el_fn_complete(struct line_editor *editor, int key) {
    return complete_file(editor, key);
}
EXPORT unsigned char _el_fn_sh_complete(struct line_editor *editor, int key) {
    return complete_file(editor, key);
}
