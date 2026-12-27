// The way out of the guest: Source/HostZlib.rs answers this trap.
#include "Zlib.h"

struct pair host_call(long number, long a, long b, long c, long d, long e) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x4f"
                     : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x16)
                     : "memory", "cc");
    return (struct pair){x0, x1};
}
