#include "Host.h"

void NSBeep(void) { HOST(window_beep, 0); }

void appkit_post(NSString *name, id object, id delegate, SEL selector) {
    NSNotification *notification = [NSNotification notificationWithName:name object:object];
    if (delegate && [delegate respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(delegate, selector, notification);
    }
    [[NSNotificationCenter defaultCenter] postNotification:notification];
}
