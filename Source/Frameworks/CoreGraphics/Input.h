// The mouse and the keyboard of the screen, which are AppKit's here: without it a program has no windows, and Linux
// does not tell it about the keys of others.
#pragma once

#include "Canvas.h"

// The characters of 128 virtual key codes, in this order: without modifiers, with Shift, Caps Lock, Option, and Option and
// Shift. A key that adds an accent to the next one has KEY_IS_DEAD and the accent, a combining character.
enum { KEYS = 128, KEY_TABLE = 5 * KEYS };
#define KEY_IS_DEAD (1u << 31)
// Apple does not document the text of kTISNotifySelectedKeyboardInputSourceChanged.
#define LAYOUT_CHANGED @"TISNotifySelectedKeyboardInputSourceChanged"

struct idunn_input {
    // Whether the desktop did it.
    BOOL (*hold_mouse)(BOOL holds);
    BOOL (*put_mouse)(CGPoint point); // from the top left corner of the main screen
    BOOL (*is_key_down)(unsigned short key);
    BOOL (*read_keys)(uint32_t table[KEY_TABLE]); // NO if that is not known
};
EXPORT extern struct idunn_input idunn_input;
const void *CFNotificationCenterGetDistributedCenter(void);
