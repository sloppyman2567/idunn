// The way out of the guest: Source/HostSdl.rs answers this trap.
#include "Sdl2.h"

struct pair host_call(long number, const long *arguments, char *text, size_t size) {
    register long x0 __asm__("x0") = arguments[0];
    register long x1 __asm__("x1") = arguments[1];
    register long x2 __asm__("x2") = arguments[2];
    register long x3 __asm__("x3") = arguments[3];
    register long x4 __asm__("x4") = arguments[4];
    register long x5 __asm__("x5") = arguments[5];
    register char *x6 __asm__("x6") = text;
    register size_t x7 __asm__("x7") = size;
    register long x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x4d"
                     : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x6), "r"(x7), "r"(x16)
                     : "memory", "cc");
    return (struct pair){(unsigned long)x0, (unsigned long)x1};
}
