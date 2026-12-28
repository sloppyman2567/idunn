// The registers that a call can have arguments in, for code that gets any call and passes it on.
#pragma once

#include "Foundation.h"

struct frame {
    uint64_t integers[9]; // x0 to x8
    uint64_t unused;
    struct {
        _Alignas(16) char bytes[16];
    } vectors[8]; // q0 to q7
};
_Static_assert(sizeof(struct frame) == 208 && offsetof(struct frame, vectors) == 80, "the assembler has these numbers");

// The start of a naked function. Then the frame is at sp, and the caller's stack at x29 + 16.
#define SAVE_FRAME                                                                                 \
    "stp x29, x30, [sp, #-16]!\n\t"                                                                \
    "mov x29, sp\n\t"                                                                              \
    ".cfi_def_cfa w29, 16\n\t"                                                                     \
    ".cfi_offset w30, -8\n\t"                                                                      \
    ".cfi_offset w29, -16\n\t"                                                                     \
    "sub sp, sp, #208\n\t"                                                                         \
    "stp x0, x1, [sp]\n\t"                                                                         \
    "stp x2, x3, [sp, #16]\n\t"                                                                    \
    "stp x4, x5, [sp, #32]\n\t"                                                                    \
    "stp x6, x7, [sp, #48]\n\t"                                                                    \
    "str x8, [sp, #64]\n\t"                                                                        \
    "stp q0, q1, [sp, #80]\n\t"                                                                    \
    "stp q2, q3, [sp, #112]\n\t"                                                                   \
    "stp q4, q5, [sp, #144]\n\t"                                                                   \
    "stp q6, q7, [sp, #176]\n\t"
// It leaves x9 to x17.
#define LOAD_FRAME                                                                                 \
    "ldp x0, x1, [sp]\n\t"                                                                         \
    "ldp x2, x3, [sp, #16]\n\t"                                                                    \
    "ldp x4, x5, [sp, #32]\n\t"                                                                    \
    "ldp x6, x7, [sp, #48]\n\t"                                                                    \
    "ldr x8, [sp, #64]\n\t"                                                                        \
    "ldp q0, q1, [sp, #80]\n\t"                                                                    \
    "ldp q2, q3, [sp, #112]\n\t"                                                                   \
    "ldp q4, q5, [sp, #144]\n\t"                                                                   \
    "ldp q6, q7, [sp, #176]\n\t"
