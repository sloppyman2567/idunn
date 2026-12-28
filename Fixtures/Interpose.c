// Replaced functions and heaps that a program brings along, for Tests/LibSystem.rs. With FIRST and
// SECOND it is a library that replaces functions, and else the program, which returns 42 or
// the line of the check that failed. The rules are those of dyld's buildInterposingTables and
// of malloc.c in libmalloc.
typedef unsigned long size_t;
int getppid(void);
void *malloc(size_t size);

#define REPLACE(new, old)                                                                          \
    __attribute__((used, section("__DATA,__interpose"))) static const void *const new##_pair[] = { \
        (const void *)new, (const void *)old};

#if defined(FIRST) || defined(SECOND)
#ifdef FIRST
#define ADD 1000
int allocations;
static void *counting_malloc(size_t size) {
    allocations++;
    return malloc(size); // the old one, or this never ends
}
REPLACE(counting_malloc, malloc)
int true_parent(void) { return getppid() + 0; }
#else
#define ADD 100000
#endif
static int other_parent(void) { return getppid() + ADD; }
REPLACE(other_parent, getppid)
#else

struct zone {
    void *reserved[2];
    size_t (*size)(struct zone *zone, const void *pointer);
    void *(*malloc)(struct zone *zone, size_t size);
    void *(*calloc)(struct zone *zone, size_t count, size_t size);
    void *(*valloc)(struct zone *zone, size_t size);
    void (*free)(struct zone *zone, void *pointer);
    void *(*realloc)(struct zone *zone, void *pointer, size_t size);
    void (*destroy)(struct zone *zone);
    const char *name;
    void *batch[2];
    const void *introspection;
    unsigned version;
};
extern int allocations;
int true_parent(void), asprintf(char **result, const char *pattern, ...);
int strcmp(const char *left, const char *right);
void *dlsym(void *handle, const char *name);
void free(void *pointer), *realloc(void *pointer, size_t size), *calloc(size_t count, size_t size);
size_t malloc_size(const void *pointer);
struct zone *malloc_default_zone(void), *malloc_zone_from_ptr(const void *pointer);
void malloc_zone_register(struct zone *zone), malloc_zone_unregister(struct zone *zone);
int malloc_get_all_zones(unsigned task, void *read, unsigned long **addresses, unsigned *count);
int malloc_zone_check(struct zone *zone);
int host_statistics(unsigned host, int kind, void *info, unsigned *count), host_statistics64(unsigned host, int kind, void *info, unsigned *count);
unsigned mach_host_self(void);
int sysctlbyname(const char *name, void *old, size_t *room, void *new, size_t size);
int pthread_cpu_number_np(size_t *number), task_info(unsigned task, unsigned kind, void *info, unsigned *count);
extern unsigned mach_task_self_;
long sysconf(int name);
unsigned malloc_zone_batch_malloc(struct zone *zone, size_t size, void **results, unsigned count);
void malloc_zone_batch_free(struct zone *zone, void **pointers, unsigned count);

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__

// A heap that never uses anything twice.
static _Alignas(16) char room[65536];
static size_t used;
static int frees;
static size_t size_in(struct zone *zone, const void *pointer) {
    const char *at = pointer;
    return at >= room && at < room + sizeof room ? 64 : 0;
}
static void *take(struct zone *zone, size_t size) {
    used += 64;
    return size <= 64 ? room + used - 64 : 0;
}
static void *take_zeroed(struct zone *zone, size_t count, size_t size) { return take(zone, count * size); }
static void give(struct zone *zone, void *pointer) { frees += size_in(zone, pointer) != 0; }
static void *change(struct zone *zone, void *pointer, size_t size) { return pointer; }
static int is_good(struct zone *zone) { return 1; }
static const void *const introspection[16] = {[2] = is_good};
static struct zone own = {{0}, size_in, take, take_zeroed, take, give, change, 0, "own", {0}, introspection, 4};

int main(void) {
    // The second library gets the function of the first one, and that one the old function.
    int parent = true_parent();
    unsigned count;
    CHECK(parent > 0 && getppid() == parent + 1000 + 100000);
    CHECK(((int (*)(void))dlsym((void *)-2, "getppid"))() == getppid());
    // libSystem's own calls are replaced as well.
    int before = allocations;
    char *text;
    CHECK(asprintf(&text, "%d", 5) == 1 && allocations > before);
    free(text);

    // What else allocators ask for. The size is that of mach_task_basic_info.
    size_t cpu = ~0ul, basic[6] = {0};
    CHECK(!pthread_cpu_number_np(&cpu) && cpu < (size_t)sysconf(57) && pthread_cpu_number_np(0) == 22);
    count = 12;
    CHECK(!task_info(mach_task_self_, 20, basic, &count) && count == 12);
    CHECK(basic[0] >= basic[1] && basic[1] > 100000 && basic[2] > 100000);
    CHECK(task_info(mach_task_self_, 999, basic, &count) == 4);
    count = 11;
    CHECK(task_info(mach_task_self_, 20, basic, &count) == 4);

    // TASK_VM_INFO: a program that knows more than we do hears how much there is, and an old one gets no more than it has
    // room for (xnu osfmk/kern/task.c).
    size_t vm[47];
    for (int i = 0; i < 47; i++) vm[i] = 77;
    count = 93;
    CHECK(!task_info(mach_task_self_, 22, vm, &count) && count == 38);
    CHECK(vm[0] >= vm[2] && vm[1] >> 32 == 16384 && vm[2] > 100000 && vm[3] >= vm[2] && vm[18] > 100000 && vm[18] < vm[0] && vm[19] == 77);
    vm[18] = 77;
    count = 36;
    CHECK(!task_info(mach_task_self_, 22, vm, &count) && count == 36 && vm[18] == 77);
    count = 35;
    CHECK(task_info(mach_task_self_, 22, vm, &count) == 4);

    // The computer's memory in pages of 16 KiB. The parts are all of it, and the files are within the used pages.
    size_t total = 0, room = sizeof total;
    CHECK(!sysctlbyname("hw.memsize", &total, &room, 0, 0));
    total /= 16384;
    unsigned host = mach_host_self(), pages[42];
    for (int i = 0; i < 42; i++) pages[i] = 77;
    count = 40;
    CHECK(!host_statistics64(host, 4, pages, &count) && count == 40 && pages[40] == 77);
    size_t sum = (size_t)pages[0] + pages[1] + pages[2] + pages[3];
    CHECK(pages[0] && pages[34] && sum + 3 >= total && sum <= total + 3 && pages[34] <= pages[1] + pages[2] + 2);
    pages[38] = 77;
    count = 39;
    CHECK(!host_statistics64(host, 4, pages, &count) && count == 38 && pages[38] == 77);
    count = 24;
    pages[24] = 77;
    CHECK(!host_statistics64(host, 4, pages, &count) && count == 24 && pages[24] == 77);
    count = 23;
    CHECK(host_statistics64(host, 4, pages, &count) == 5);
    count = 40;
    CHECK(host_statistics64(0, 4, pages, &count) == 22 && host_statistics64(host, 99, pages, &count) == 4);
    unsigned old_pages[16];
    old_pages[15] = 77;
    count = 15;
    CHECK(!host_statistics(host, 2, old_pages, &count) && count == 15 && old_pages[0] && old_pages[15] == 77);
    count = 11;
    CHECK(host_statistics(host, 2, old_pages, &count) == 5);

    struct zone *first = malloc_default_zone();
    void *old = malloc(10), *several[3];
    CHECK(malloc_zone_batch_malloc(first, 20, several, 3) == 3 && malloc_size(several[2]) >= 20);
    malloc_zone_batch_free(first, several, 3);
    malloc_zone_register(&own);
    unsigned long *zones;
    CHECK(!malloc_get_all_zones(0, 0, &zones, &count) && count == 2 && zones[1] == (unsigned long)&own);
    CHECK(malloc_default_zone() == first && malloc_zone_check(0));
    // Each pointer goes back to where it is from.
    char *mine = own.malloc(&own, 5);
    CHECK(malloc_zone_from_ptr(mine) == &own && malloc_zone_from_ptr(old) == first && malloc_size(mine) == 64);
    CHECK(realloc(mine, 9) == mine);
    free(mine);
    free(old);
    CHECK(frees == 1);
    // Now it becomes the first one.
    malloc_zone_unregister(first);
    malloc_zone_register(first);
    CHECK(malloc_default_zone() == &own);
    mine = malloc(5);
    CHECK(malloc_zone_from_ptr(mine) == &own && malloc_zone_from_ptr(calloc(2, 3)) == &own);
    CHECK(asprintf(&text, "%s", "hi") == 2 && malloc_zone_from_ptr(text) == &own && !strcmp(text, "hi"));
    free(text);
    CHECK(frees >= 2);
    return 42;
}
#endif
