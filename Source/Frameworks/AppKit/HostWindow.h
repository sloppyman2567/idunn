// The way from the guest's AppKit and UIKit to the host's windows. The host's half
// is Source/HostWindow.rs, which answers this trap.
#pragma once

#include "../QuartzCore/QuartzCore.h"

enum {
#define BRIDGED(name, signature) number_##name,
#include "Bridge.def"
#undef BRIDGED
};
static inline word window_call(word number, const word *arguments) {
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
#define HOST(name, ...) window_call(number_##name, (const word[6]){__VA_ARGS__})

// The icon of all windows: one for their titlebars, and a larger one for the desktop. Nil for none.
static inline void show_icon(IdunnCanvas *icon, CGFloat radius) {
    HOST(window_icon, 0);
    if (!icon) return;
    for (NSUInteger side = 48; side <= 128; side += 80) {
        NSData *pixels = idunn_square_pixels(icon, side, radius);
        if (pixels) HOST(window_icon, (word)pixels.bytes, side, pixels.length);
    }
}

// For window_set. Source/HostWindow.rs has the same numbers.
enum host_setting {
    HOST_SIZE,
    HOST_VISIBLE,
    HOST_STYLE,
    HOST_FULL_SCREEN,
    HOST_ZOOMED,
    HOST_MINIATURIZED,
    HOST_CLOSED,
    HOST_HIDES_POINTER,
};
// Kinds of events. The ones below 100 are those of NSEvent.
enum {
    EVENT_LEFT_DOWN = 1,
    EVENT_LEFT_UP,
    EVENT_RIGHT_DOWN,
    EVENT_RIGHT_UP,
    EVENT_MOVED,
    EVENT_LEFT_DRAGGED,
    EVENT_RIGHT_DRAGGED,
    EVENT_ENTERED,
    EVENT_EXITED,
    EVENT_KEY_DOWN,
    EVENT_KEY_UP,
    EVENT_FLAGS,
    EVENT_OTHER_DOWN = 25,
    EVENT_OTHER_UP,
    EVENT_OTHER_DRAGGED,
    EVENT_CLOSE = 100,
    EVENT_RESIZED,
    EVENT_ACTIVE,
    EVENT_INACTIVE,
    EVENT_SCALED,
    EVENT_STATE,
    EVENT_ANSWERED, // to a dialog
    EVENT_LAYOUT_CHANGED, // of the keyboard, for no window
};
enum { EVENT_REPEATED = 1, EVENT_PRECISE = 2, EVENT_HELD = 4 };

struct host_event {
    word kind, window;
    // From the top left corner of the content.
    double x, y;
    word button, clicks, key, modifiers;
    // How far the wheel turned or, with EVENT_HELD, how far the mouse moved while the pointer stayed.
    double scroll_x, scroll_y;
    word flags;
    double seconds;
    word character, plain_character, width, height;
};
struct host_screen {
    double x, y, width, height, scale, refresh_rate;
};
