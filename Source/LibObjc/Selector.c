// Selectors: one address for each method name.
#include "Runtime.h"

struct selectors selectors;
static struct names known;
static struct lock lock;

// `is_constant` if the text stays valid, so that it need not be copied.
static SEL register_name(const char *name, BOOL is_constant) {
    if (!name) return NULL;
    os_unfair_lock_lock(&lock);
    void **found = names_find(&known, name);
    if (!found) {
        char *kept = is_constant ? (char *)name : strdup(name);
        if (!kept) fatal("out of memory");
        found = names_add(&known, kept);
        *found = kept;
    }
    SEL selector = *found;
    os_unfair_lock_unlock(&lock);
    return selector;
}

EXPORT SEL sel_registerName(const char *name) { return register_name(name, 0); }
EXPORT SEL sel_getUid(const char *name) { return register_name(name, 0); }

EXPORT const char *sel_getName(SEL selector) {
    return selector ? (const char *)selector : "<null selector>";
}
EXPORT BOOL sel_isEqual(SEL left, SEL right) { return left == right; }

EXPORT BOOL sel_isMapped(SEL selector) {
    if (!selector) return 0;
    os_unfair_lock_lock(&lock);
    void **found = names_find(&known, (const char *)selector);
    BOOL result = found && *found == selector;
    os_unfair_lock_unlock(&lock);
    return result;
}

void register_selectors(void) {
#define X(field, name) selectors.field = register_name(name, 1);
    SELECTORS(X)
#undef X
}
