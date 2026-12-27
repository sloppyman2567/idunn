// Hash tables with linear probing, and what every file needs.
#include "Runtime.h"

void *allocate(size_t size) {
    void *memory = calloc(1, size);
    if (!memory) fatal("out of memory");
    return memory;
}

void fatal(const char *pattern, ...) {
    char text[512];
    va_list arguments;
    va_start(arguments, pattern);
    int vsnprintf(char *restrict, size_t, const char *restrict, va_list);
    vsnprintf(text, sizeof text, pattern, arguments);
    va_end(arguments);
    fprintf(__stderrp, "objc[%u]: %s\n", getpid(), text);
    abort();
}

static uint64_t mix(uint64_t value) {
    value *= 0x9e3779b97f4a7c15ull;
    return value ^ value >> 32;
}
static uint64_t hash_pointer(const void *key) { return mix((uint64_t)key); }
static uint64_t hash_text(const void *key) {
    uint64_t hash = 0;
    for (const char *at = key; *at; at++) hash = hash * 31 + (unsigned char)*at;
    return mix(hash);
}
static BOOL same_pointer(const void *left, const void *right) { return left == right; }
static BOOL same_text(const void *left, const void *right) { return strcmp(left, right) == 0; }

// How keys are compared.
struct keys {
    uint64_t (*hash)(const void *key);
    BOOL (*same)(const void *left, const void *right);
};
static const struct keys pointers = {hash_pointer, same_pointer};
static const struct keys texts = {hash_text, same_text};

// The entry of the key, or the free one where it would go.
static struct map_entry *probe(const struct map *map, const struct keys *keys, const void *key) {
    size_t at = keys->hash(key) & (map->capacity - 1);
    while (map->entries[at].key && !keys->same(map->entries[at].key, key)) {
        at = (at + 1) & (map->capacity - 1);
    }
    return &map->entries[at];
}

static void **find(const struct map *map, const struct keys *keys, const void *key) {
    if (!map->count) return NULL;
    struct map_entry *entry = probe(map, keys, key);
    return entry->key ? &entry->value : NULL;
}

static void **add(struct map *map, const struct keys *keys, const void *key) {
    if (4 * (map->count + 1) > 3 * map->capacity) {
        struct map old = *map;
        map->capacity = old.capacity ? 2 * old.capacity : 4;
        map->entries = allocate(map->capacity * sizeof *map->entries);
        for (size_t i = 0; i < old.capacity; i++) {
            if (old.entries[i].key) *probe(map, keys, old.entries[i].key) = old.entries[i];
        }
        free(old.entries);
    }
    struct map_entry *entry = probe(map, keys, key);
    if (!entry->key) {
        entry->key = key;
        map->count++;
    }
    return &entry->value;
}

static void *take(struct map *map, const struct keys *keys, const void *key) {
    if (!map->count) return NULL;
    struct map_entry *entry = probe(map, keys, key);
    if (!entry->key) return NULL;
    void *value = entry->value;
    map->count--;
    // Close the gap, or later entries would not be found any more.
    size_t mask = map->capacity - 1, gap = (size_t)(entry - map->entries);
    for (size_t at = (gap + 1) & mask; map->entries[at].key; at = (at + 1) & mask) {
        size_t home = keys->hash(map->entries[at].key) & mask;
        if (((at - home) & mask) >= ((at - gap) & mask)) {
            map->entries[gap] = map->entries[at];
            gap = at;
        }
    }
    map->entries[gap] = (struct map_entry){NULL, NULL};
    return value;
}

void **map_find(const struct map *map, const void *key) { return find(map, &pointers, key); }
void **map_add(struct map *map, const void *key) { return add(map, &pointers, key); }
void *map_remove(struct map *map, const void *key) { return take(map, &pointers, key); }
void map_free(struct map *map) {
    free(map->entries);
    *map = (struct map){0};
}

void **names_find(const struct names *names, const char *name) {
    return find(&names->map, &texts, name);
}
void **names_add(struct names *names, const char *name) { return add(&names->map, &texts, name); }
void names_remove(struct names *names, const char *name) { take(&names->map, &texts, name); }
