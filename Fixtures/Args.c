// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// Checks the dyld-style startup: main receives argc, argv, envp and apple in
// x0..x3, argv has a NULL terminator, and apple[0] is the executable path.

static int str_eq(const char *left, const char *right) {
    while (*left && *left == *right) {
        left++;
        right++;
    }
    return *left == *right;
}

// apple[0] is xnu's "executable_path=" entry (EXECUTABLE_KEY in kern_exec.c).
static int is_executable_path_entry(const char *entry, const char *path) {
    const char prefix[] = "executable_path=";
    for (unsigned long i = 0; i < sizeof(prefix) - 1; i++) {
        if (entry[i] != prefix[i]) {
            return 0;
        }
    }
    return str_eq(entry + sizeof(prefix) - 1, path);
}

int main(int argc, char **argv, char **envp, char **apple) {
    if (argc != 3) {
        return 1;
    }
    if (!str_eq(argv[1], "one")) {
        return 2;
    }
    if (!str_eq(argv[2], "two")) {
        return 3;
    }
    if (argv[3] != 0) {
        return 4;
    }
    if (!is_executable_path_entry(apple[0], argv[0]) || apple[1] != 0) {
        return 5;
    }
    int found = 0;
    for (char **entry = envp; *entry; entry++) {
        if (str_eq(*entry, "MACHCOMPAT_TEST=works")) {
            found = 1;
        }
    }
    if (!found) {
        return 6;
    }
    return 42;
}
