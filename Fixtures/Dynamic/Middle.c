// Library for Tests/Loader.rs. It re-exports Base.

extern int add(int left, int right);
extern void started(int who);

__attribute__((weak)) int shared_inline(void) { return 2; }
int overridden(void) { return 9; }
int (*middle_shared_inline)(void) = shared_inline;

__attribute__((constructor)) static void start(void) { started(2); }
__attribute__((constructor)) static void start_again(void) { started(3); }

int add_three(int a, int b, int c) { return add(add(a, b), c); }
