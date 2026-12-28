// Sending messages. The common case finds the code in the class's cache and
// jumps there with every argument register as it was.
#include "Runtime.h"

// x16 has the class and x1 the selector. Jumps to the method, or to the
// label "miss" with x16 as it was. It may change x9 to x15 and x17.
#define JUMP_TO_CACHED_METHOD                                                                      \
    "ldr x15, [x16, #16]\n\t" /* the cache */                                                      \
    "ldr x10, [x15], #16\n\t" /* its mask; the entries follow */                                   \
    "eor x11, x1, x1, lsr #7\n"                                                                    \
    "1: and x11, x11, x10\n\t"                                                                     \
    "add x12, x15, x11, lsl #4\n\t"                                                                \
    "ldar x13, [x12]\n\t" /* the code belongs to it, see fill_cache */                             \
    "cmp x13, x1\n\t"                                                                              \
    "b.ne 2f\n\t"                                                                                  \
    "ldr x17, [x12, #8]\n\t"                                                                       \
    "br x17\n"                                                                                     \
    "2: add x11, x11, #1\n\t"                                                                      \
    "cbnz x13, 1b\n\t"

// Look the method up with find_code, keep all argument registers, and go to it.
__attribute__((naked, used)) static void find_and_jump(void) __asm__("_idunn_objc_miss");
static void find_and_jump(void) {
    // +initialize may throw, so the unwinder needs to know the frame.
    __asm__("stp x29, x30, [sp, #-16]!\n\t"
            "mov x29, sp\n\t"
            ".cfi_def_cfa w29, 16\n\t"
            ".cfi_offset w30, -8\n\t"
            ".cfi_offset w29, -16\n\t"
            "sub sp, sp, #208\n\t"
            "stp x0, x1, [sp]\n\t"
            "stp x2, x3, [sp, #16]\n\t"
            "stp x4, x5, [sp, #32]\n\t"
            "stp x6, x7, [sp, #48]\n\t"
            "str x8, [sp, #64]\n\t"
            "stp q0, q1, [sp, #80]\n\t"
            "stp q2, q3, [sp, #112]\n\t"
            "stp q4, q5, [sp, #144]\n\t"
            "stp q6, q7, [sp, #176]\n\t"
            "mov x2, x16\n\t"
            "bl _idunn_objc_find_code\n\t"
            "mov x17, x0\n\t"
            "ldp x0, x1, [sp]\n\t"
            "ldp x2, x3, [sp, #16]\n\t"
            "ldp x4, x5, [sp, #32]\n\t"
            "ldp x6, x7, [sp, #48]\n\t"
            "ldr x8, [sp, #64]\n\t"
            "ldp q0, q1, [sp, #80]\n\t"
            "ldp q2, q3, [sp, #112]\n\t"
            "ldp q4, q5, [sp, #144]\n\t"
            "ldp q6, q7, [sp, #176]\n\t"
            "mov sp, x29\n\t"
            "ldp x29, x30, [sp], #16\n\t"
            "br x17");
}

// A message to nil returns zero in every register that can hold a result.
EXPORT __attribute__((naked)) void objc_msgSend(void) {
    __asm__("cbz x0, 3f\n\t"
            "ldr x16, [x0]\n\t"
            "and x16, x16, #0x7ffffffffff8\n\t" // ISA_CLASS
            JUMP_TO_CACHED_METHOD
            "b _idunn_objc_miss\n"
            "3: mov x1, #0\n\t"
            "movi d0, #0\n\t"
            "movi d1, #0\n\t"
            "movi d2, #0\n\t"
            "movi d3, #0\n\t"
            "ret");
}

// x0 points to the receiver and the class to start in.
EXPORT __attribute__((naked)) void objc_msgSendSuper(void) {
    __asm__("ldp x0, x16, [x0]\n\t" JUMP_TO_CACHED_METHOD "b _idunn_objc_miss");
}

// The same with the class whose superclass is meant.
EXPORT __attribute__((naked)) void objc_msgSendSuper2(void) {
    __asm__("ldp x0, x16, [x0]\n\t"
            "ldr x16, [x16, #8]\n\t" JUMP_TO_CACHED_METHOD "b _idunn_objc_miss");
}

// method_invoke(object, method, ...) calls the method with its own selector.
EXPORT __attribute__((naked)) void method_invoke(void) {
    __asm__("ldr x17, [x1, #16]\n\t"
            "ldr x1, [x1]\n\t"
            "br x17");
}

NORETURN static void not_recognized(id object, SEL selector) {
    Class class = object_getClass(object);
    fatal("%c[%s %s]: unrecognized selector sent to %p", is_meta(class) ? '+' : '-',
          class_getName(class), sel_getName(selector), (void *)object);
}

// What an unknown selector leads to. A library can replace it.
void *forward_handler __asm__("_idunn_objc_forward") = (void *)not_recognized;
EXPORT void objc_setForwardHandler(void *handler, void *for_structures) {
    (void)for_structures; // ARM64 has no other way to return structures
    forward_handler = handler;
}

EXPORT __attribute__((naked)) void _objc_msgForward(void) {
    __asm__("adrp x17, _idunn_objc_forward@PAGE\n\t"
            "ldr x17, [x17, _idunn_objc_forward@PAGEOFF]\n\t"
            "br x17");
}
