// readline and editline on a pseudo-terminal that this program opens itself.
// Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
typedef struct file FILE;
typedef struct line_editor EditLine;
typedef struct history History;
typedef struct {
    int number;
    const char *text;
} HistEvent;
extern FILE *__stdinp, *__stdoutp, *__stderrp;
int printf(const char *pattern, ...);
int snprintf(char *text, size_t size, const char *pattern, ...);
int fflush(FILE *stream);
char *strstr(const char *text, const char *part);
int strcmp(const char *left, const char *right);
int strncmp(const char *left, const char *right, size_t size);
size_t strlen(const char *text);
char *strdup(const char *text);
int setenv(const char *name, const char *value, int replace);
int unlink(const char *path);
void _exit(int status);
long read(int fd, void *buffer, size_t size);
long write(int fd, const void *buffer, size_t size);
int waitpid(int process, int *status, int options);
int forkpty(int *main, char *name, const void *settings, const void *size);
char *readline(const char *prompt);
int add_history(const char *line);
void clear_history(void);
int history_expand(char *text, char **result);
int read_history(const char *path);
int write_history(const char *path);
char **rl_completion_matches(const char *text, char *(*complete)(const char *, int));
int rl_bind_key(int key, int (*function)(int, int));
int rl_insert_text(const char *text);
extern char **(*rl_attempted_completion_function)(const char *text, int start, int end);
extern int history_length, rl_point;
EditLine *el_init(const char *name, FILE *in, FILE *out, FILE *error);
void el_end(EditLine *editor);
const char *el_gets(EditLine *editor, int *count);
int el_set(EditLine *editor, int operation, ...);
History *history_init(void);
void history_end(History *history);
int history(History *history, HistEvent *event, int operation, ...);

#define CHECK(condition)                                                                           \
    if (!(condition)) return printf("line %d: %s\r\n", __LINE__, #condition), 0

static char *offer(const char *text, int state) {
    static const char *const words[] = {"hello", "help", "world"};
    static int next;
    if (!state) next = 0;
    while (next < 3) {
        const char *word = words[next++];
        if (!strncmp(word, text, strlen(text))) return strdup(word);
    }
    return 0;
}
static char **complete(const char *text, int start, int end) {
    (void)end;
    return start == 0 ? rl_completion_matches(text, offer) : 0;
}
static int put_star(int count, int key) {
    (void)count, (void)key;
    rl_insert_text("*");
    return 0;
}
static int is_next(const char *expected) {
    char *line = readline("> ");
    int same = line && !strcmp(line, expected);
    if (!same) printf("got %s instead of %s\r\n", line ? line : "nothing", expected);
    if (line && *line) add_history(line);
    return same;
}

enum { EL_PROMPT, EL_SIGNAL = 3, EL_HIST = 10 };
enum { H_SETSIZE = 1, H_GETSIZE, H_FIRST, H_LAST, H_PREV, H_NEXT, H_ENTER = 10 };
static const char *prompt(EditLine *editor) {
    (void)editor;
    return "el> ";
}

// What the user types below, and what has to come out.
static const char typed[] = "first\r"
                            "second\001the \005 one\r"          // ^A, ^E
                            "\33[A\33[A!\r"                     // up twice
                            "ab cd ef\33b\33b\004\33d\013\031\r" // back, ^D, a word, ^K, ^Y
                            "gr\303\274\303\237\2\177\r"        // over a letter of two bytes
                            "\022seco\r"                        // ^R
                            "w\t!\r"                            // completed
                            "\030\020x\r"                       // a function, and no older line
                            "from editline\r\33[A\r"
                            "\004";
static int session(void) {
    HistEvent event;
    int count;
    CHECK(is_next("first") && is_next("the second one") && is_next("first!"));
    CHECK(is_next("ab  ef"));
    CHECK(is_next("gr\303\237") && is_next("the second one"));
    rl_attempted_completion_function = complete;
    CHECK(is_next("world !"));
    clear_history();
    CHECK(rl_bind_key(24, put_star) == 0 && is_next("*x"));

    EditLine *editor = el_init("test", __stdinp, __stdoutp, __stderrp);
    History *old = history_init();
    CHECK(editor && old && history(old, &event, H_SETSIZE, 10) == 0);
    CHECK(el_set(editor, EL_PROMPT, prompt) == 0 && el_set(editor, EL_HIST, history, old) == 0);
    const char *line = el_gets(editor, &count);
    CHECK(line && !strcmp(line, "from editline\n") && count == 14);
    CHECK(history(old, &event, H_ENTER, line) >= 0);
    line = el_gets(editor, &count);
    CHECK(line && !strcmp(line, "from editline\n"));
    CHECK(!el_gets(editor, &count) && count == 0);
    el_end(editor);
    history_end(old);
    return 1;
}

static int check_history(const char *path) {
    char *result;
    HistEvent event;
    clear_history();
    CHECK(add_history("make all") == 0 && add_history("ls -l /tmp") == 0 && history_length == 2);
    CHECK(history_expand("!!", &result) == 1 && !strcmp(result, "ls -l /tmp"));
    CHECK(history_expand("sudo !ma x", &result) == 1 && !strcmp(result, "sudo make all x"));
    CHECK(history_expand("cd !$", &result) == 1 && !strcmp(result, "cd /tmp"));
    CHECK(history_expand("^-l^-a^", &result) == 1 && !strcmp(result, "ls -a /tmp"));
    CHECK(history_expand("wow!", &result) == 0 && !strcmp(result, "wow!"));
    CHECK(add_history("tab\there") == 0 && write_history(path) == 0);
    clear_history();
    CHECK(history_length == 0 && read_history(path) == 0 && history_length == 3);
    CHECK(history_expand("!-1", &result) == 1 && !strcmp(result, "tab\there"));
    CHECK(unlink(path) == 0 && read_history(path) == 2);

    History *old = history_init();
    history(old, &event, H_SETSIZE, 2);
    for (int i = 0; i < 3; i++) history(old, &event, H_ENTER, i == 0 ? "a" : i == 1 ? "b" : "c");
    CHECK(history(old, &event, H_GETSIZE) == 0 && event.number == 2);
    CHECK(history(old, &event, H_FIRST) == 0 && !strcmp(event.text, "c") && event.number == 3);
    CHECK(history(old, &event, H_NEXT) == 0 && !strcmp(event.text, "b"));
    CHECK(history(old, &event, H_NEXT) == -1 && history(old, &event, H_PREV) == 0);
    CHECK(!strcmp(event.text, "c") && history(old, &event, H_LAST) == 0 && event.number == 2);
    history_end(old);
    return 1;
}

static int prompts(const char *text) {
    int count = 0;
    for (int new_line = 1; *text; text++) {
        if (*text == '\n') new_line = 1;
        if (new_line && *text == '>' && text[1] == ' ') count++, new_line = 0;
    }
    return count;
}

int main(int count, char **arguments) {
    int terminal, status;
    unsigned short size[4] = {10, 40, 0, 0};
    char text[8000];
    long got;
    size_t used = 0, sent = 0;
    if (count != 2 || !check_history(arguments[1])) return 1;
    setenv("LC_ALL", "en_US.UTF-8", 1);
    setenv("TERM", "no-such-terminal", 1); // the same everywhere
    int child = forkpty(&terminal, 0, 0, size);
    if (!child) {
        int good = session();
        fflush(__stdoutp);
        _exit(good ? 0 : 1);
    }
    // Type one line after each new prompt.
    int lines = 0;
    while (used < sizeof text - 1 && (got = read(terminal, text + used, sizeof text - 1 - used)) > 0) {
        used += (size_t)got;
        text[used] = 0;
        if (prompts(text) == lines) continue;
        size_t end = sent;
        while (end < sizeof typed - 1 && typed[end++] != '\r') {}
        if (end > sent) write(terminal, typed + sent, end - sent);
        sent = end;
        lines++;
    }
    waitpid(child, &status, 0);
    if (status) printf("%s", text);
    return status ? 1 : 42;
}
