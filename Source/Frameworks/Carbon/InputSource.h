#pragma once

#include "../CoreGraphics/Input.h"

// The keyboard layout as a 'uchr' for UCKeyTranslate.
NSData *carbon_layout(const uint32_t table[KEY_TABLE]);
