// The mouse and the keyboard of the screen, which are AppKit's here: without it a program has no windows, and Linux
// does not tell it about the keys of others.
#pragma once

#include "Canvas.h"

struct idunn_input {
    // Whether the desktop did it.
    BOOL (*hold_mouse)(BOOL holds);
    BOOL (*put_mouse)(CGPoint point); // from the top left corner of the main screen
    BOOL (*is_key_down)(unsigned short key);
};
EXPORT extern struct idunn_input idunn_input;
