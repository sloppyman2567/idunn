// The hash table behind NSDictionary and NSSet, with linear probing. At most
// three quarters of it are in use, so a search always ends.
#include "Foundation.h"

static NSUInteger hash_of(id key) {
    NSUInteger hash = [key hash] * 0x9e3779b97f4a7c15ul;
    return hash ^ hash >> 32;
}

// The place of the key, or the free one where it would go.
static NSUInteger probe(const struct table *table, id key, NSUInteger hash) {
    NSUInteger at = hash & (table->capacity - 1);
    while (table->keys[at]) {
        if (table->hashes[at] == hash && (table->keys[at] == key || [table->keys[at] isEqual:key])) break;
        at = (at + 1) & (table->capacity - 1);
    }
    return at;
}

id idunn_table_key(const struct table *table, id key) {
    return table->count && key ? table->keys[probe(table, key, hash_of(key))] : nil;
}
id idunn_table_value(const struct table *table, id key) {
    return table->count && key ? table->values[probe(table, key, hash_of(key))] : nil;
}

// Move a reference to a free place without counting.
static void move(__strong id *to, __strong id *from) { memcpy((void *)to, (void *)from, sizeof *to); }

static void grow(struct table *table, BOOL has_values) {
    struct table old = *table;
    table->capacity = old.capacity ? 2 * old.capacity : 4;
    table->keys = (__strong id *)idunn_allocate(table->capacity * sizeof(id));
    table->hashes = idunn_allocate(table->capacity * sizeof(NSUInteger));
    if (has_values) table->values = (__strong id *)idunn_allocate(table->capacity * sizeof(id));
    for (NSUInteger i = 0; i < old.capacity; i++) {
        if (!old.keys[i]) continue;
        NSUInteger at = old.hashes[i] & (table->capacity - 1);
        while (table->keys[at]) at = (at + 1) & (table->capacity - 1);
        move(&table->keys[at], &old.keys[i]);
        if (has_values) move(&table->values[at], &old.values[i]);
        table->hashes[at] = old.hashes[i];
    }
    free((void *)old.keys);
    free((void *)old.values);
    free(old.hashes);
}

void idunn_table_set(struct table *table, id key, id value, BOOL has_values) {
    if (4 * (table->count + 1) > 3 * table->capacity) grow(table, has_values);
    NSUInteger hash = hash_of(key), at = probe(table, key, hash);
    if (!table->keys[at]) {
        table->keys[at] = key;
        table->hashes[at] = hash;
        table->count++;
        table->changes++;
    }
    if (has_values) table->values[at] = value;
}

void idunn_table_remove(struct table *table, id key) {
    if (!table->count || !key) return;
    NSUInteger mask = table->capacity - 1, gap = probe(table, key, hash_of(key));
    if (!table->keys[gap]) return;
    // They are released last, when the table is in order again.
    id old_key = table->keys[gap], old_value = table->values ? table->values[gap] : nil;
    table->count--;
    table->changes++;
    for (NSUInteger at = (gap + 1) & mask; table->keys[at]; at = (at + 1) & mask) {
        if (((at - table->hashes[at]) & mask) < ((at - gap) & mask)) continue;
        table->keys[gap] = table->keys[at];
        table->hashes[gap] = table->hashes[at];
        if (table->values) table->values[gap] = table->values[at];
        gap = at;
    }
    table->keys[gap] = nil;
    if (table->values) table->values[gap] = nil;
    (void)old_key;
    (void)old_value;
}

void idunn_table_clear(struct table *table) {
    struct table old = *table;
    *table = (struct table){.changes = old.changes + 1};
    for (NSUInteger i = 0; i < old.capacity; i++) {
        old.keys[i] = nil;
        if (old.values) old.values[i] = nil;
    }
    free((void *)old.keys);
    free((void *)old.values);
    free(old.hashes);
}

id idunn_table_next(const struct table *table, NSUInteger *position, id *value) {
    while (*position < table->capacity) {
        NSUInteger at = (*position)++;
        if (!table->keys[at]) continue;
        if (value) *value = table->values[at];
        return table->keys[at];
    }
    return nil;
}

NSUInteger idunn_table_enumerate(struct table *table, NSFastEnumerationState *state,
                                 __unsafe_unretained id *buffer, NSUInteger size) {
    NSUInteger count = 0;
    state->itemsPtr = buffer;
    state->mutationsPtr = &table->changes;
    for (; count < size && state->state < table->capacity; state->state++) {
        if (table->keys[state->state]) buffer[count++] = table->keys[state->state];
    }
    return count;
}
