// The way out of the guest: Source/HostWindow.rs answers this trap.
#include "Host.h"

word appkit_call(word number, const word *arguments) {
    register word x0 __asm__("x0") = arguments[0];
    register word x1 __asm__("x1") = arguments[1];
    register word x2 __asm__("x2") = arguments[2];
    register word x3 __asm__("x3") = arguments[3];
    register word x4 __asm__("x4") = arguments[4];
    register word x5 __asm__("x5") = arguments[5];
    register word x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x51" : "+r"(x0), "+r"(x1) : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16) : "memory", "cc");
    return x0;
}

void NSBeep(void) { HOST(window_beep, 0); }

void appkit_post(NSString *name, id object, id delegate, SEL selector) {
    NSNotification *notification = [NSNotification notificationWithName:name object:object];
    if (delegate && [delegate respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(delegate, selector, notification);
    }
    [[NSNotificationCenter defaultCenter] postNotification:notification];
}
