// Lists of old lines, their files, and the functions of histedit.h for them.
#include "Edit.h"

EXPORT struct history *history_init(void) {
    struct history *history = calloc(1, sizeof *history);
    if (history) history->limit = INT_MAX;
    return history;
}
EXPORT void history_end(struct history *history) {
    if (!history) return;
    clear_entries(history);
    free(history->entries);
    free(history);
}

void remove_entry(struct history *history, int index) {
    free(history->entries[index].line);
    history->count--;
    memmove(history->entries + index, history->entries + index + 1,
            (size_t)(history->count - index) * sizeof *history->entries);
    if (history->at > index) history->at--;
}
void clear_entries(struct history *history) {
    while (history->count) remove_entry(history, history->count - 1);
    history->last_number = history->at = 0;
}
void limit_entries(struct history *history, int limit) {
    history->limit = limit < 0 ? 0 : limit;
    while (history->count > history->limit) remove_entry(history, 0);
}
int enter(struct history *history, const char *line) {
    if (history->unique && history->count &&
        !strcmp(history->entries[history->count - 1].line, line))
        return 0;
    struct entry *entries =
        realloc(history->entries, (size_t)(history->count + 1) * sizeof *entries);
    char *copy = strdup(line);
    if (entries) history->entries = entries;
    if (!entries || !copy) {
        free(copy);
        return -1;
    }
    entries[history->count++] = (struct entry){copy, NULL, ++history->last_number};
    limit_entries(history, history->limit);
    history->at = history->count - 1;
    return 1;
}

// The file starts with this line. The others have strange bytes written out.
static const char mark[] = "_HiStOrY_V2_\n";
int load_history(struct history *history, const char *path) {
    FILE *file = fopen(path, "r");
    if (!file) return -1;
    char *line = NULL;
    size_t room = 0;
    ssize_t size = getline(&line, &room, file);
    int count = 0;
    if (size <= 0 || strcmp(line, mark)) {
        errno = EINVAL;
        count = -1;
    }
    while (count >= 0 && (size = getline(&line, &room, file)) > 0) {
        if (line[size - 1] == '\n') line[size - 1] = 0;
        char *text = malloc((size_t)size + 1);
        if (!text) break;
        if (strunvis(text, line) >= 0 && enter(history, text) >= 0) count++;
        free(text);
    }
    free(line);
    fclose(file);
    return count;
}
int save_history(struct history *history, const char *path) {
    enum { VIS_WHITE = 0x1c, USER_ONLY = 0600 };
    int fchmod(int fd, unsigned short mode);
    FILE *file = fopen(path, "w");
    if (!file) return -1;
    fchmod(fileno(file), USER_ONLY);
    fputs(mark, file);
    for (int i = 0; i < history->count; i++) {
        const char *line = history->entries[i].line;
        char *text = malloc(strlen(line) * 4 + 1);
        if (!text) break;
        strvis(text, line, VIS_WHITE);
        fputs(text, file);
        fputc('\n', file);
        free(text);
    }
    return fclose(file) ? -1 : history->count;
}

enum operation {
    H_FUNC,
    H_SETSIZE,
    H_GETSIZE,
    H_FIRST,
    H_LAST,
    H_PREV,
    H_NEXT,
    H_SET,
    H_CURR,
    H_ADD,
    H_ENTER,
    H_APPEND,
    H_END,
    H_NEXT_STR,
    H_PREV_STR,
    H_NEXT_EVENT,
    H_PREV_EVENT,
    H_LOAD,
    H_SAVE,
    H_CLEAR,
    H_SETUNIQUE,
    H_GETUNIQUE,
    H_DEL,
};
static int found(struct history *history, HistEvent *event, int index) {
    // Error numbers and texts are editline's.
    if (index < 0 || index >= history->count) {
        *event = !history->count ? (HistEvent){5, "empty list"}
                 : index < 0     ? (HistEvent){6, "no next event"}
                                 : (HistEvent){7, "no previous event"};
        return -1;
    }
    history->at = index;
    *event = (HistEvent){history->entries[index].number, history->entries[index].line};
    return 0;
}
// Look for a number, or for a text that starts with `text`, from the current
// entry on.
static int seek(struct history *history, HistEvent *event, int step, const char *text, int number) {
    for (int i = history->at; i >= 0 && i < history->count; i += step) {
        const struct entry *entry = &history->entries[i];
        if (text ? !strncmp(entry->line, text, strlen(text)) : entry->number == number)
            return found(history, event, i);
    }
    *event = (HistEvent){9, "event not found"};
    return -1;
}
// The newest entry is the first, and the next one is older.
EXPORT int history(struct history *history, HistEvent *event, int operation, ...) {
    va_list arguments;
    va_start(arguments, operation);
    int result = 0, last = history->count - 1;
    *event = (HistEvent){0, "OK"};
    switch (operation) {
        case H_SETSIZE:
        case H_SETUNIQUE: {
            int value = va_arg(arguments, int);
            if (operation == H_SETUNIQUE) {
                history->unique = value != 0;
            } else {
                limit_entries(history, value);
            }
            break;
        }
        case H_GETSIZE: event->number = history->count; break;
        case H_GETUNIQUE: event->number = history->unique; break;
        case H_FIRST: result = found(history, event, last); break;
        case H_LAST: result = found(history, event, history->count ? 0 : -1); break;
        case H_NEXT: result = found(history, event, history->at - 1); break;
        case H_PREV: result = found(history, event, history->at + 1); break;
        case H_CURR: result = found(history, event, history->at); break;
        case H_ENTER:
            result = enter(history, va_arg(arguments, const char *));
            if (result >= 0 && history->count) found(history, event, history->count - 1);
            break;
        case H_ADD:
        case H_APPEND: {
            const char *text = va_arg(arguments, const char *);
            int index = operation == H_ADD ? history->at : last;
            if (last < 0) {
                result = enter(history, text);
                found(history, event, 0);
                break;
            }
            char *line = history->entries[index].line;
            size_t size = strlen(line), more = strlen(text);
            line = realloc(line, size + more + 1);
            if (!line) {
                result = -1;
                break;
            }
            memcpy(line + size, text, more + 1);
            history->entries[index].line = line;
            found(history, event, index);
            break;
        }
        case H_NEXT_STR: result = seek(history, event, -1, va_arg(arguments, const char *), 0); break;
        case H_PREV_STR: result = seek(history, event, 1, va_arg(arguments, const char *), 0); break;
        case H_NEXT_EVENT: result = seek(history, event, -1, NULL, va_arg(arguments, int)); break;
        case H_PREV_EVENT: result = seek(history, event, 1, NULL, va_arg(arguments, int)); break;
        case H_SET: {
            int number = va_arg(arguments, int);
            history->at = last;
            result = seek(history, event, -1, NULL, number);
            break;
        }
        case H_DEL: {
            int number = va_arg(arguments, int);
            history->at = last;
            result = seek(history, event, -1, NULL, number);
            if (!result) {
                event->text = strdup(event->text); // the program frees it
                remove_entry(history, history->at);
            }
            break;
        }
        case H_LOAD: result = load_history(history, va_arg(arguments, const char *)); break;
        case H_SAVE: result = save_history(history, va_arg(arguments, const char *)); break;
        case H_CLEAR: clear_entries(history); break;
        case H_END: history_end(history); break;
        default:
            *event = (HistEvent){1, "unknown error"};
            result = -1;
    }
    va_end(arguments);
    return result;
}
