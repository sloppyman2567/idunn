// Autorelease pools: a stack of objects for each thread, in linked pages. A
// pool begins with an empty entry, whose address is its token.
#include "Runtime.h"

enum { PAGE_SIZE = 4096 };
struct page {
    struct page *previous, *next; // `next` is a spare page that is empty
    id *end;                      // after the last entry
    id entries[(PAGE_SIZE - 3 * sizeof(void *)) / sizeof(id)];
};
_Static_assert(sizeof(struct page) == PAGE_SIZE, "a page");
#define ENTRY_COUNT (sizeof((struct page *)0)->entries / sizeof(id))

static _Thread_local struct page *top;
// The object that objc_autoreleaseReturnValue added last, and where it returned.
static _Thread_local id handed_over;
static _Thread_local uintptr_t handed_to;

static void free_pages(void *unused);
static unsigned long thread_end;
void start_pools(void) { pthread_key_create(&thread_end, free_pages); }

static id *push(id object) {
    struct page *page = top;
    if (!page || page->end == page->entries + ENTRY_COUNT) {
        struct page *next = page ? page->next : NULL;
        if (!next) {
            next = malloc(sizeof *next);
            if (!next) fatal("out of memory");
            next->previous = page;
            next->next = NULL;
            next->end = next->entries;
            if (page) {
                page->next = next;
            } else {
                pthread_setspecific(thread_end, next); // any value that is not NULL
            }
        }
        top = page = next;
    }
    *page->end = object;
    return page->end++;
}

// The last entry leaves. An empty page stays as the spare one.
static id take_last(void) {
    while (top->end == top->entries && top->previous) {
        free(top->next);
        top->next = NULL;
        top = top->previous;
    }
    return *--top->end;
}

static BOOL is_in_pools(const id *token) {
    for (struct page *page = top; page; page = page->previous) {
        if (token >= page->entries && token < page->end) return !*token;
    }
    return 0;
}

EXPORT void *objc_autoreleasePoolPush(void) { return push(NULL); }

EXPORT void objc_autoreleasePoolPop(void *token) {
    if (!is_in_pools(token)) fatal("an autorelease pool ends twice, or in another thread");
    // Releasing an object can add others, which end with this pool too.
    for (;;) {
        id object = take_last();
        if (top->end == (id *)token) return;
        objc_release(object); // pools inside this one leave an empty entry
    }
}

static void free_pages(void *unused) {
    (void)unused;
    while (top && (top->previous || top->end > top->entries)) objc_release(take_last());
    if (top) free(top->next);
    free(top);
    top = NULL;
}

id root_autorelease(id object) {
    push(object);
    return object;
}

// ---- Returned objects ----

// A method returns an object that its caller retains. Both compilers' output
// calls objc_retainAutoreleasedReturnValue right after the method, so if that
// call comes from there, the object need not wait in the pool at all.

EXPORT id objc_autoreleaseReturnValue(id object) {
    uintptr_t caller = (uintptr_t)__builtin_return_address(0);
    objc_autorelease(object);
    handed_over = object;
    handed_to = caller;
    return object;
}

EXPORT id objc_retainAutoreleaseReturnValue(id object) {
    uintptr_t caller = (uintptr_t)__builtin_return_address(0);
    objc_autorelease(objc_retain(object));
    handed_over = object;
    handed_to = caller;
    return object;
}

// Whether the pool's last entry is `object`, for the code that goes on at
// `caller`. If so it leaves the pool, and the caller owns it.
static BOOL take_over(id object, uintptr_t caller) {
    BOOL is_mine = object && handed_over == object && caller - handed_to <= 8;
    handed_over = NULL;
    if (!is_mine || !top || top->end == top->entries || top->end[-1] != object) return 0;
    top->end--;
    return 1;
}

EXPORT id objc_retainAutoreleasedReturnValue(id object) {
    return take_over(object, (uintptr_t)__builtin_return_address(0)) ? object
                                                                     : objc_retain(object);
}
EXPORT id objc_claimAutoreleasedReturnValue(id object) {
    return take_over(object, (uintptr_t)__builtin_return_address(0)) ? object
                                                                     : objc_retain(object);
}
EXPORT id objc_unsafeClaimAutoreleasedReturnValue(id object) {
    if (take_over(object, (uintptr_t)__builtin_return_address(0))) objc_release(object);
    return object;
}

// NSAutoreleasePool and older programs use these names.
EXPORT void *_objc_autoreleasePoolPush(void) { return push(NULL); }
EXPORT void _objc_autoreleasePoolPop(void *token) { objc_autoreleasePoolPop(token); }
