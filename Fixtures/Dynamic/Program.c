// Program for Tests/Loader.rs. It returns 42 if the optional library is
// there, 43 if it is missing, and a smaller number for the check that failed.

extern int start_order[], start_count, start_argc;
extern int numbers[], *hidden_pointer, zeroed[];
extern int add(int left, int right); // Base, through Middle
extern int add_three(int a, int b, int c);
extern int call_overridden(void);
extern int (*middle_shared_inline)(void);
extern void started(int who);
extern int optional_value(void) __attribute__((weak_import));

__attribute__((weak)) int shared_inline(void) { return 3; }
__attribute__((weak)) int overridden(void) { return 3; }

// Not static, so the compiler has to load them.
int local = 5;
int *const local_pointer = &local; // rebase, read-only later
int *near_number = &numbers[1];    // addend in the pointer
int *far_number = &numbers[150];   // over 255, so in the import table
int (*add_pointer)(int, int) = add;

__attribute__((constructor)) static void start(void) { started(4); }

int main(int argc, char **argv) {
    if (start_count != 4 || start_argc != argc || argc != 2) return 1;
    for (int i = 0; i < 4; i++) {
        if (start_order[i] != i + 1) return 2;
    }
    if (*(int *volatile *)&local_pointer != &local || local != 5) return 3;
    if (*near_number != 11 || *far_number != 22) return 4;
    if (*hidden_pointer != 33) return 5;
    if (add_pointer(1, 2) != 3 || add(3, 4) != 7) return 6;
    if (add_three(1, 2, 3) != 6) return 7;
    if (shared_inline() != middle_shared_inline()) return 8;
    if (shared_inline != middle_shared_inline) return 9;
    if (call_overridden() != 9) return 10;
    if (zeroed[8191] != 0) return 11;
    zeroed[8191] = 1;
    numbers[1] = 12;
    if (*near_number != 12 || zeroed[8191] != 1) return 12;
    if (argv[1][0] == 'w') {
        *(int *volatile *)&local_pointer = 0; // must fault: __DATA_CONST
        return 13;
    }
    if (!optional_value) return 43;
    return optional_value() == 7 ? 42 : 14;
}
