// Library for Tests/Loader.rs. Middle.c and Program.c use it.

int start_order[8];
int start_count;
int start_argc;

int numbers[200] = {[1] = 11, [150] = 22};
static int hidden = 33;
int *hidden_pointer = &hidden;
int zeroed[8192]; // zero-filled memory after the file's bytes

// Both libraries define this one, and all images must use the first.
__attribute__((weak)) int shared_inline(void) { return 1; }
// Middle.c has an ordinary definition, which wins over the ones before it.
__attribute__((weak)) int overridden(void) { return 1; }
int call_overridden(void) { return overridden(); }

void started(int who) { start_order[start_count++] = who; }

__attribute__((constructor)) static void start(int argc) {
    start_argc = argc;
    started(1);
}

int add(int left, int right) { return left + right; }
