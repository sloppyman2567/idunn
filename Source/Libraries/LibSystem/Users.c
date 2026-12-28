// Users and groups, from the host's /etc/passwd and /etc/group. Users that
// only a network service knows are not found.
#include "LibSystem.h"
#include "Thread.h"

struct passwd {
    char *pw_name, *pw_passwd;
    unsigned pw_uid, pw_gid;
    long pw_change;
    char *pw_class, *pw_gecos, *pw_dir, *pw_shell;
    long pw_expire;
};
struct group {
    char *gr_name, *gr_passwd;
    unsigned gr_gid;
    char **gr_mem;
};
unsigned getuid(void);
FILE *fopen(const char *restrict path, const char *restrict mode);
char *fgets(char *restrict text, int size, FILE *restrict stream);
void rewind(FILE *stream);
int fclose(FILE *stream);

enum { LINE = 4096, MOST_FIELDS = 7 };

// A file with one entry in each line, and the way from a line to a result.
struct source {
    const char *path;
    int field_count;
    // Returns 0, or ERANGE without enough room behind the line.
    int (*parse)(void *result, char *fields[MOST_FIELDS], char *room, char *end);
};

static int parse_user(void *result, char *fields[MOST_FIELDS], char *room, char *end) {
    (void)room;
    (void)end;
    *(struct passwd *)result = (struct passwd){
        .pw_name = fields[0], .pw_passwd = fields[1], .pw_uid = (unsigned)strtoul(fields[2], NULL, 10),
        .pw_gid = (unsigned)strtoul(fields[3], NULL, 10), .pw_class = "", .pw_gecos = fields[4],
        .pw_dir = fields[5], .pw_shell = fields[6]};
    return 0;
}
static int parse_group(void *result, char *fields[MOST_FIELDS], char *room, char *end) {
    char **members = (char **)(((uintptr_t)room + 7) & ~(uintptr_t)7);
    size_t count = 0;
    *(struct group *)result = (struct group){fields[0], fields[1], (unsigned)strtoul(fields[2], NULL, 10), members};
    for (char *at = fields[3]; at && *at; count++) {
        if ((char *)(members + count + 2) > end) return ERANGE;
        members[count] = at;
        at = strchr(at, ',');
        if (at) *at++ = 0;
    }
    if ((char *)(members + count + 1) > end) return ERANGE;
    members[count] = NULL;
    return 0;
}
static const struct source users = {"/etc/passwd", 7, parse_user}, groups = {"/etc/group", 4, parse_group};

// Read the next entry into `buffer`. Returns 1, 0 at the end, or -ERANGE.
static int read_entry(const struct source *source, FILE *file, void *result, char *buffer, size_t size) {
    while (fgets(buffer, size > INT_MAX ? INT_MAX : (int)size, file)) {
        size_t length = strlen(buffer);
        if (length && buffer[length - 1] == '\n') {
            buffer[--length] = 0;
        } else if (length + 1 >= size) {
            return -ERANGE;
        }
        char *fields[MOST_FIELDS], *at = buffer;
        int count = 0;
        while (count < source->field_count && at) {
            fields[count++] = at;
            at = strchr(at, ':');
            if (at) *at++ = 0;
        }
        if (count < source->field_count || !*fields[0]) continue;
        return source->parse(result, fields, buffer + length + 1, buffer + size) ? -ERANGE : 1;
    }
    return 0;
}

// Find an entry by name, or by number if there is none. The name comes first
// in both structures. Returns an error, or 0 with *found, maybe NULL.
static int find(const struct source *source, const char *name, unsigned number, void *result,
                char *buffer, size_t size, void **found) {
    *found = NULL;
    FILE *file = fopen(source->path, "r");
    if (!file) return errno;
    int state;
    while ((state = read_entry(source, file, result, buffer, size)) > 0) {
        unsigned own = source == &users ? ((struct passwd *)result)->pw_uid : ((struct group *)result)->gr_gid;
        if (name ? strcmp(*(char **)result, name) == 0 : own == number) {
            *found = result;
            break;
        }
    }
    fclose(file);
    return state < 0 ? -state : 0;
}

// As in Libinfo, each thread has its last result of each call.
struct entry {
    union {
        struct passwd user;
        struct group group;
    } result;
    char buffer[LINE];
};
static void *find_for_thread(int kind, const struct source *source, const char *name, unsigned number) {
    struct entry **entry = (struct entry **)&current_thread()->entries[kind];
    if (!*entry && !(*entry = malloc(sizeof **entry))) return NULL;
    void *found;
    int error = find(source, name, number, &(*entry)->result, (*entry)->buffer, LINE, &found);
    if (error) errno = error;
    return found;
}

#define LOOKUPS(type, source, KIND, by_name, by_number, next, start, stop)                         \
    EXPORT int by_name##_r(const char *name, struct type *result, char *buffer, size_t size,       \
                           struct type **found) {                                                  \
        return find(&source, name, 0, result, buffer, size, (void **)found);                       \
    }                                                                                              \
    EXPORT int by_number##_r(unsigned number, struct type *result, char *buffer, size_t size,      \
                             struct type **found) {                                                \
        return find(&source, NULL, number, result, buffer, size, (void **)found);                  \
    }                                                                                              \
    static struct type source##_result;                                                            \
    static char source##_buffer[LINE];                                                             \
    static FILE *source##_file;                                                                    \
    EXPORT struct type *by_name(const char *name) {                                                \
        return find_for_thread(KIND##_BY_NAME, &source, name, 0);                                  \
    }                                                                                              \
    EXPORT struct type *by_number(unsigned number) {                                               \
        return find_for_thread(KIND##_BY_NUMBER, &source, NULL, number);                           \
    }                                                                                              \
    EXPORT struct type *next(void) {                                                               \
        if (!source##_file && !(source##_file = fopen(source.path, "r"))) return NULL;             \
        int state = read_entry(&source, source##_file, &source##_result, source##_buffer, LINE);   \
        return state > 0 ? &source##_result : NULL;                                                \
    }                                                                                              \
    EXPORT void stop(void) {                                                                       \
        if (source##_file) fclose(source##_file);                                                  \
        source##_file = NULL;                                                                      \
    }                                                                                              \
    EXPORT void start(void) { stop(); }
LOOKUPS(passwd, users, USER, getpwnam, getpwuid, getpwent, setpwent, endpwent)
LOOKUPS(group, groups, GROUP, getgrnam, getgrgid, getgrent, setgrent, endgrent)

EXPORT char *getlogin(void) {
    struct passwd *user = getpwuid(getuid());
    return user ? user->pw_name : NULL;
}
