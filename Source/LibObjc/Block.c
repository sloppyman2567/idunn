// Blocks as objects, and methods made from blocks.
#include "Runtime.h"

void *_Block_copy(const void *block);
void _Block_release(const void *block);
void _Block_use_RR2(const void *functions);
extern struct objc_class _NSConcreteStackBlock, _NSConcreteMallocBlock, _NSConcreteGlobalBlock;
extern struct objc_class block_class __asm__("_OBJC_CLASS_$_NSBlock");

EXPORT id objc_retainBlock(id block) { return _Block_copy(block); }

static void keep(const void *object) { objc_retain((id)object); }
static void let_go(const void *object) { objc_release((id)object); }
static void destruct(const void *block) { objc_destructInstance((id)block); }

// Every block has one of these as its class.
void start_blocks(void) {
    static struct objc_class metas[3];
    static const struct {
        Class class;
        const char *name;
    } classes[] = {
        {&_NSConcreteStackBlock, "__NSStackBlock__"},
        {&_NSConcreteMallocBlock, "__NSMallocBlock__"},
        {&_NSConcreteGlobalBlock, "__NSGlobalBlock__"},
    };
    Class super = ready(&block_class);
    for (size_t i = 0; i < 3; i++) {
        lock_runtime();
        make_class(classes[i].class, &metas[i], super, classes[i].name);
        *names_add(&class_names, classes[i].name) = classes[i].class;
        add_ready_class(classes[i].class);
        add_ready_class(&metas[i]);
        unlock_runtime();
    }
    static const struct {
        size_t size;
        void (*retain)(const void *);
        void (*release)(const void *);
        void (*destruct)(const void *);
    } functions = {sizeof functions, keep, let_go, destruct};
    _Block_use_RR2(&functions);
}

// ---- imp_implementationWithBlock ----

// The code pages cannot be written, so there is a fixed number of entries.
// Each one finds its block at the same place in `blocks`. A block takes the
// object as its first argument and no selector.
#define ENTRY_COUNT 4096
#define TEXT(value) #value
#define NUMBER(value) TEXT(value)
__attribute__((used)) static id blocks[ENTRY_COUNT] __asm__("_idunn_objc_blocks");
static struct lock blocks_lock;

__attribute__((naked, used)) static void entries(void) __asm__("_idunn_objc_entries");
static void entries(void) {
    __asm__(".rept " NUMBER(ENTRY_COUNT) "\n\t"
            "adr x17, .\n\t"
            "b 1f\n\t"
            ".endr\n"
            "1: adrp x16, _idunn_objc_entries@PAGE\n\t"
            "add x16, x16, _idunn_objc_entries@PAGEOFF\n\t"
            "sub x17, x17, x16\n\t" // eight bytes for each entry, as in `blocks`
            "adrp x16, _idunn_objc_blocks@PAGE\n\t"
            "add x16, x16, _idunn_objc_blocks@PAGEOFF\n\t"
            "mov x1, x0\n\t"
            "ldr x0, [x16, x17]\n\t"
            "ldr x16, [x0, #16]\n\t" // its function
            "br x16");
}

static size_t index_of(IMP code) {
    uintptr_t offset = (uintptr_t)code - (uintptr_t)entries;
    return offset < 8 * ENTRY_COUNT ? offset / 8 : ENTRY_COUNT;
}

EXPORT IMP imp_implementationWithBlock(id block) {
    if (!block) return NULL;
    id copy = _Block_copy(block);
    os_unfair_lock_lock(&blocks_lock);
    static size_t next; // where the last search ended
    for (size_t i = 0; i < ENTRY_COUNT; i++) {
        size_t index = (next + i) % ENTRY_COUNT;
        if (blocks[index]) continue;
        blocks[index] = copy;
        next = index + 1;
        os_unfair_lock_unlock(&blocks_lock);
        return (IMP)((uintptr_t)entries + 8 * index);
    }
    fatal("more than %d methods are made from blocks", ENTRY_COUNT);
}

EXPORT id imp_getBlock(IMP code) {
    size_t index = index_of(code);
    return index < ENTRY_COUNT ? blocks[index] : NULL;
}
EXPORT BOOL imp_removeBlock(IMP code) {
    size_t index = index_of(code);
    if (index == ENTRY_COUNT) return 0;
    os_unfair_lock_lock(&blocks_lock);
    id block = blocks[index];
    blocks[index] = NULL;
    os_unfair_lock_unlock(&blocks_lock);
    _Block_release(block);
    return block != NULL;
}
