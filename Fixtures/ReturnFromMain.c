// Real ARM64 Mach-O test program for Tests/RealProgram.rs.
// main returns instead of calling exit, and at -O0 the loop runs several
// million instructions, more than one interpreter budget slice.

int main(void) {
    volatile unsigned long total = 0;
    for (unsigned long i = 0; i < 500000; i++) {
        total += i;
    }
    return total == 124999750000UL ? 42 : 1;
}
