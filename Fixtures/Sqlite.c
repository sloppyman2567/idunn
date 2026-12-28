// The SQLite that programs find as /usr/lib/libsqlite3.dylib. Takes an empty folder.
// Returns 42, or 1 after printing the line of the check that failed.
#include "../External/sqlite/sqlite3.h"

#include <stddef.h>

int printf(const char *pattern, ...);
int snprintf(char *text, __SIZE_TYPE__ size, const char *pattern, ...);
int strcmp(const char *left, const char *right);
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(void *thread, void **result);

// Parts of the interface that need a setting in the program.
int sqlite3_snapshot_get(sqlite3 *database, const char *schema, sqlite3_snapshot **snapshot);
int sqlite3_snapshot_open(sqlite3 *database, const char *schema, sqlite3_snapshot *snapshot);
void sqlite3_snapshot_free(sqlite3_snapshot *snapshot);
typedef struct sqlite3_session sqlite3_session;
int sqlite3session_create(sqlite3 *database, const char *schema, sqlite3_session **session);
int sqlite3session_attach(sqlite3_session *session, const char *table);
int sqlite3session_changeset(sqlite3_session *session, int *size, void **changes);
void sqlite3session_delete(sqlite3_session *session);
int sqlite3changeset_apply(sqlite3 *database, int size, void *changes, int (*filter)(void *, const char *),
                           int (*conflict)(void *, int, void *), void *context);
const char *sqlite3_column_table_name(sqlite3_stmt *statement, int column);

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s\n", __LINE__, #condition);                                         \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)

// The first value of the first row as text, or the error.
static const char *get(sqlite3 *database, const char *sql) {
    static _Thread_local char text[256];
    sqlite3_stmt *statement;
    if (sqlite3_prepare_v2(database, sql, -1, &statement, NULL)) return sqlite3_errmsg(database);
    int result = sqlite3_step(statement);
    const unsigned char *value = result == SQLITE_ROW ? sqlite3_column_text(statement, 0) : (const unsigned char *)"";
    snprintf(text, sizeof text, "%s", result == SQLITE_ROW || result == SQLITE_DONE ? value ? (const char *)value : "NULL" : sqlite3_errmsg(database));
    sqlite3_finalize(statement);
    return text;
}
static int is(sqlite3 *database, const char *sql, const char *expected) {
    const char *found = get(database, sql);
    if (strcmp(found, expected) == 0) return 1;
    printf("%s gives %s\n", sql, found);
    return 0;
}
static int run(sqlite3 *database, const char *sql) { return sqlite3_exec(database, sql, NULL, NULL, NULL); }

static int check_features(void) {
    CHECK(strcmp(sqlite3_libversion(), SQLITE_VERSION) == 0 && sqlite3_threadsafe() == 2);
    sqlite3 *database;
    CHECK(sqlite3_open(":memory:", &database) == SQLITE_OK);
    CHECK(is(database, "SELECT json_extract('{\"a\":[1,{\"b\":2.5}]}', '$.a[1].b')", "2.5"));
    CHECK(is(database, "SELECT printf('%.3f|%s|%lld', 2.0005, 'x', 1 << 40)", "2.001|x|1099511627776"));
    CHECK(is(database, "SELECT datetime(1767225600, 'unixepoch')", "2026-01-01 00:00:00"));
    CHECK(is(database, "SELECT datetime('2026-01-01', 'localtime') = datetime('2026-01-01', 'localtime', '+0 days')", "1"));
    CHECK(is(database, "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000) SELECT sum(i) FROM n", "500500"));
    CHECK(run(database, "CREATE VIRTUAL TABLE new USING fts5(t); INSERT INTO new VALUES ('the quick fox'), ('a slow snail')") == SQLITE_OK);
    CHECK(is(database, "SELECT highlight(new, 0, '[', ']') FROM new WHERE new MATCH 'quick AND fo*'", "the [quick] [fox]"));
    CHECK(run(database, "CREATE VIRTUAL TABLE old USING fts4(t); INSERT INTO old VALUES ('one two'), ('two three')") == SQLITE_OK);
    CHECK(is(database, "SELECT count(*) FROM old WHERE old MATCH '(one OR three) AND two'", "2")); // parentheses are a setting
    CHECK(run(database, "CREATE VIRTUAL TABLE box USING rtree(id, x0, x1); INSERT INTO box VALUES (1, 0, 2), (2, 5, 9)") == SQLITE_OK);
    CHECK(is(database, "SELECT id FROM box WHERE x0 > 3 AND x1 < 10", "2"));
    CHECK(is(database, "SELECT count(*) > 0 FROM dbstat", "1"));
    CHECK(is(database, "SELECT load_extension('x')", "no such function: load_extension"));

    sqlite3_stmt *statement;
    CHECK(run(database, "CREATE TABLE t(a INTEGER PRIMARY KEY, b)") == SQLITE_OK);
    CHECK(sqlite3_prepare_v2(database, "SELECT b AS c FROM t WHERE a = ?100000", -1, &statement, NULL) == SQLITE_OK);
    CHECK(strcmp(sqlite3_column_table_name(statement, 0), "t") == 0 && sqlite3_bind_parameter_count(statement) == 100000);
    CHECK(sqlite3_finalize(statement) == SQLITE_OK);

    // The changes of a session, applied to another database.
    sqlite3_session *session;
    sqlite3 *other;
    void *changes;
    int size;
    CHECK(sqlite3session_create(database, "main", &session) == SQLITE_OK && sqlite3session_attach(session, "t") == SQLITE_OK);
    CHECK(run(database, "INSERT INTO t VALUES (7, 'seven')") == SQLITE_OK && sqlite3session_changeset(session, &size, &changes) == SQLITE_OK);
    CHECK(sqlite3_open(":memory:", &other) == SQLITE_OK && run(other, "CREATE TABLE t(a INTEGER PRIMARY KEY, b)") == SQLITE_OK);
    CHECK(sqlite3changeset_apply(other, size, changes, NULL, NULL, NULL) == SQLITE_OK && is(other, "SELECT b FROM t WHERE a = 7", "seven"));
    sqlite3session_delete(session);
    sqlite3_free(changes);
    CHECK(sqlite3_close(other) == SQLITE_OK && sqlite3_close(database) == SQLITE_OK);
    return 1;
}

static int check_files(const char *folder) {
    char path[1024];
    snprintf(path, sizeof path, "%s/data.sqlite", folder);
    sqlite3 *one, *two;
    CHECK(sqlite3_open(path, &one) == SQLITE_OK && sqlite3_open(path, &two) == SQLITE_OK);
    CHECK(run(one, "CREATE TABLE t(a); INSERT INTO t VALUES (1)") == SQLITE_OK && is(two, "SELECT a FROM t", "1"));

    // One writes at a time.
    CHECK(run(one, "BEGIN IMMEDIATE; UPDATE t SET a = 2") == SQLITE_OK && run(two, "BEGIN IMMEDIATE") == SQLITE_BUSY);
    CHECK(is(two, "SELECT a FROM t", "1") && run(one, "ROLLBACK") == SQLITE_OK && is(one, "SELECT a FROM t", "1"));
    CHECK(run(two, "UPDATE t SET a = 3") == SQLITE_OK && is(one, "SELECT a FROM t", "3"));

    // With a log others read while one writes, also an older state.
    sqlite3_snapshot *snapshot;
    CHECK(is(one, "PRAGMA journal_mode = WAL", "wal") && run(one, "UPDATE t SET a = 4") == SQLITE_OK);
    CHECK(run(two, "BEGIN") == SQLITE_OK && is(two, "SELECT a FROM t", "4") && sqlite3_snapshot_get(two, "main", &snapshot) == SQLITE_OK);
    CHECK(run(one, "UPDATE t SET a = 5") == SQLITE_OK && is(two, "SELECT a FROM t", "4"));
    CHECK(run(two, "COMMIT") == SQLITE_OK && is(two, "SELECT a FROM t", "5"));
    CHECK(run(two, "BEGIN") == SQLITE_OK && sqlite3_snapshot_open(two, "main", snapshot) == SQLITE_OK && is(two, "SELECT a FROM t", "4"));
    sqlite3_snapshot_free(snapshot);
    CHECK(run(two, "COMMIT; PRAGMA fullfsync = 1; PRAGMA mmap_size = 1000000; UPDATE t SET a = 6") == SQLITE_OK);
    CHECK(is(one, "PRAGMA integrity_check", "ok") && sqlite3_close(two) == SQLITE_OK && sqlite3_close(one) == SQLITE_OK);

    char address[1100];
    snprintf(address, sizeof address, "file:%s?mode=ro", path);
    CHECK(sqlite3_open(address, &one) == SQLITE_OK && is(one, "SELECT a FROM t", "6"));
    CHECK(run(one, "DELETE FROM t") == SQLITE_READONLY && sqlite3_close(one) == SQLITE_OK);
    return 1;
}

enum { THREADS = 4, ROWS = 100 };
static char shared_path[1024];
static void *add_rows(void *number) {
    sqlite3 *database;
    if (sqlite3_open(shared_path, &database)) return "open";
    sqlite3_busy_timeout(database, 20000);
    char sql[64];
    for (int i = 0; i < ROWS; i++) {
        snprintf(sql, sizeof sql, "INSERT INTO t VALUES (%d)", (int)(__INTPTR_TYPE__)number * ROWS + i);
        if (run(database, sql)) return "insert";
    }
    return sqlite3_close(database) ? "close" : NULL;
}
static int check_threads(const char *folder) {
    snprintf(shared_path, sizeof shared_path, "%s/threads.sqlite", folder);
    sqlite3 *database;
    void *threads[THREADS], *problem;
    CHECK(sqlite3_open(shared_path, &database) == SQLITE_OK && run(database, "PRAGMA journal_mode = WAL; CREATE TABLE t(a UNIQUE)") == SQLITE_OK);
    for (__INTPTR_TYPE__ i = 0; i < THREADS; i++) CHECK(pthread_create(&threads[i], NULL, add_rows, (void *)i) == 0);
    for (int i = 0; i < THREADS; i++) CHECK(pthread_join(threads[i], &problem) == 0 && !problem);
    CHECK(is(database, "SELECT count(*) || ' ' || sum(a) FROM t", "400 79800") && is(database, "PRAGMA integrity_check", "ok"));
    return sqlite3_close(database) == SQLITE_OK;
}

int main(int count, char **arguments) {
    return count > 1 && check_features() && check_files(arguments[1]) && check_threads(arguments[1]) ? 42 : 1;
}
