// The keyboard layout that the user has, for TISGetInputSourceProperty and UCKeyTranslate. The facts are from
// TextInputSources.h, Keyboards.h and Events.h.
#include "InputSource.h"

#define TEXT(name) EXPORT NSString *const k##name = @ #name
TEXT(TISPropertyUnicodeKeyLayoutData);
TEXT(TISPropertyInputSourceLanguages);
EXPORT NSString *const kTISNotifySelectedKeyboardInputSourceChanged = LAYOUT_CHANGED;

@interface IdunnInputSource : NSObject {
    @package
    NSData *layout;
}
@end
@implementation IdunnInputSource
@end

// Linux has no list of these. This is always the layout that is active now, and it stays as it is when the user takes
// another one.
static const void *copy_current(void) {
    IdunnInputSource *source = [IdunnInputSource new];
    uint32_t table[KEY_TABLE];
    if (idunn_input.read_keys && idunn_input.read_keys(table)) source->layout = carbon_layout(table);
    return (__bridge_retained const void *)source;
}
EXPORT const void *TISCopyCurrentKeyboardInputSource(void) { return copy_current(); }
EXPORT const void *TISCopyCurrentKeyboardLayoutInputSource(void) { return copy_current(); }

// "May return NULL if the specified property is missing or invalid for the specified input source."
EXPORT const void *TISGetInputSourceProperty(IdunnInputSource *source, NSString *key) {
    return source && [key isEqual:kTISPropertyUnicodeKeyLayoutData] ? (__bridge const void *)source->layout : NULL;
}

// The virtual key codes that AppKit gives are those of a keyboard with the American shape. Its number is our choice:
// Apple's headers do not list them, and only say to pass it on.
enum { KEYBOARD_TYPE = 40, kKeyboardANSI = 'ANSI' };
EXPORT uint8_t LMGetKbdType(void) { return KEYBOARD_TYPE; }
EXPORT uint8_t LMGetKbdLast(void) { return KEYBOARD_TYPE; }
EXPORT uint32_t KBGetLayoutType(short keyboard) { return kKeyboardANSI; }
