// The pointer and the keys, apart from events.
#include "Input.h"

EXPORT struct idunn_input idunn_input;

enum { kCGErrorSuccess = 0, kCGErrorCannotComplete = 1004 }; // CGError.h

EXPORT int CGAssociateMouseAndMouseCursorPosition(uint32_t connected) {
    BOOL is_done = idunn_input.hold_mouse && idunn_input.hold_mouse(!connected);
    return is_done ? kCGErrorSuccess : kCGErrorCannotComplete;
}
EXPORT int CGWarpMouseCursorPosition(CGPoint point) {
    BOOL is_done = idunn_input.put_mouse && idunn_input.put_mouse(point);
    return is_done ? kCGErrorSuccess : kCGErrorCannotComplete;
}
// There is one state for all sources, as a program cannot post events here.
EXPORT _Bool CGEventSourceKeyState(int source, unsigned short key) { return idunn_input.is_key_down && idunn_input.is_key_down(key); }
