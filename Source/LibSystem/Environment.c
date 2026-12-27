// Environment variables and the locale, of which there is only "C".
#include "LibSystem.h"

// The array the program started with belongs to the stack. The first change
// moves it to the heap.
static char **own_array;
static struct lock environment_lock;

EXPORT char **environ;

static char **find(const char *name, size_t size) {
    for (char **entry = environ; entry && *entry; entry++) {
        if (strncmp(*entry, name, size) == 0 && (*entry)[size] == '=') return entry;
    }
    return NULL;
}

static int is_bad_name(const char *name) {
    if (name && *name && !strchr(name, '=')) return 0;
    errno = EINVAL;
    return 1;
}

EXPORT char *getenv(const char *name) {
    size_t size = strlen(name);
    acquire(&environment_lock);
    char **entry = find(name, size);
    char *value = entry ? *entry + size + 1 : NULL;
    release(&environment_lock);
    return value;
}

// Put "NAME=value" itself into the environment. Old entries are not freed:
// the program may still use a pointer from getenv.
static int put(char *entry, size_t name_size) {
    char **old = find(entry, name_size);
    if (old) {
        *old = entry;
        return 0;
    }
    size_t count = 0;
    while (environ && environ[count]) count++;
    int is_own = own_array && environ == own_array;
    char **array = realloc(is_own ? own_array : NULL, (count + 2) * sizeof *array);
    if (!array) return -1;
    if (!is_own) memcpy(array, environ, count * sizeof *array);
    array[count] = entry;
    array[count + 1] = NULL;
    environ = own_array = array;
    return 0;
}

EXPORT int putenv(char *entry) {
    char *equals = strchr(entry, '=');
    if (!equals) {
        errno = EINVAL;
        return -1;
    }
    acquire(&environment_lock);
    int result = put(entry, (size_t)(equals - entry));
    release(&environment_lock);
    return result;
}

EXPORT int setenv(const char *name, const char *value, int replace) {
    if (is_bad_name(name)) return -1;
    size_t name_size = strlen(name), value_size = strlen(value);
    char *entry = malloc(name_size + value_size + 2);
    if (!entry) return -1;
    memcpy(entry, name, name_size);
    entry[name_size] = '=';
    memcpy(entry + name_size + 1, value, value_size + 1);
    acquire(&environment_lock);
    int keep = !replace && find(name, name_size);
    int result = keep ? 0 : put(entry, name_size);
    release(&environment_lock);
    if (keep || result) free(entry);
    return result;
}

EXPORT int unsetenv(const char *name) {
    if (is_bad_name(name)) return -1;
    acquire(&environment_lock);
    for (char **entry; (entry = find(name, strlen(name)));) {
        for (; *entry; entry++) entry[0] = entry[1];
    }
    release(&environment_lock);
    return 0;
}

struct lconv {
    char *decimal_point, *thousands_sep, *grouping;
    char *monetary[7];
    char unknown[14]; // CHAR_MAX: not available in this locale
};

EXPORT struct lconv *localeconv(void) {
    static struct lconv values = {
        ".", "", "", {"", "", "", "", "", "", ""},
        {CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX,
         CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX, CHAR_MAX},
    };
    return &values;
}

EXPORT char *setlocale(int category, const char *name) {
    if (category < 0 || category > 6) return NULL;
    if (!name || !*name || strcmp(name, "C") == 0 || strcmp(name, "POSIX") == 0) return "C";
    return NULL;
}
