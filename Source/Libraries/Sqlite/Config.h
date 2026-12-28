// How Idunn builds SQLite (External/sqlite). The compiler reads this before sqlite3.c.
// The features are from what `PRAGMA compile_options` lists on iOS 11, as a developer
// published it (gist.github.com/zydeco/ea9fe47d2c3f70a29a3cbec5eec13b9f). What is left out
// is under "SQLite" in Docs/Architecture.md.
#pragma once

#define SQLITE_API __attribute__((visibility("default")))
#define SQLITE_THREADSAFE 2
#define SQLITE_ENABLE_API_ARMOR 1
#define SQLITE_ENABLE_COLUMN_METADATA 1
#define SQLITE_ENABLE_DBSTAT_VTAB 1
#define SQLITE_ENABLE_FTS3 1
#define SQLITE_ENABLE_FTS3_PARENTHESIS 1
#define SQLITE_ENABLE_FTS3_TOKENIZER 1
#define SQLITE_ENABLE_FTS4 1
#define SQLITE_ENABLE_FTS5 1
#define SQLITE_ENABLE_PREUPDATE_HOOK 1
#define SQLITE_ENABLE_RTREE 1
#define SQLITE_ENABLE_SESSION 1
#define SQLITE_ENABLE_SNAPSHOT 1
#define SQLITE_MAX_LENGTH 2147483645
#define SQLITE_MAX_VARIABLE_NUMBER 500000
#define SQLITE_OMIT_LOAD_EXTENSION 1
#define SQLITE_SUBSTR_COMPATIBILITY 1
#define SQLITE_USE_URI 1
#define HAVE_ISNAN 1

// Different from Apple's: locks for file servers of macOS, and its memory zones.
#define SQLITE_ENABLE_LOCKING_STYLE 0
#define SQLITE_WITHOUT_ZONEMALLOC 1
#define HAVE_GETHOSTUUID 0
#define HAVE_LOCALTIME_R 1
#define HAVE_USLEEP 1
#define HAVE_STDINT_H 1
