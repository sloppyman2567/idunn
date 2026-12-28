//! What the keys type with the keyboard layout of the desktop, for programs that show keys or
//! translate them on their own.
//!
//! Everything here belongs to GTK's thread.

use std::ffi::{c_int, c_uint, c_void};
use std::ptr;
use std::slice;
use std::sync::OnceLock;

use crate::host_library::{BridgeError, HostLibrary};
use crate::host_window::{GDK_LOCK, GDK_SHIFT, GTK_LIBRARY, Object, gdk_key, host_functions};

/// `GdkKeymapKey`.
#[repr(C)]
#[derive(Clone, Copy)]
struct KeymapKey {
    code: c_uint,
    group: c_int,
    level: c_int,
}

host_functions! { Keyboard in GTK_LIBRARY:
    g_free(*mut c_void);
    gdk_display_map_keycode(Object, c_uint, *mut *mut KeymapKey, *mut *mut c_uint, *mut c_int) -> c_int;
    gdk_display_translate_key(Object, c_uint, c_uint, c_int, *mut c_uint, *mut c_int, *mut c_int, *mut c_uint) -> c_int;
    gdk_keyval_to_unicode(c_uint) -> u32;
}
// Since GTK 4.18.
host_functions! { ActiveLayout in GTK_LIBRARY:
    gdk_device_get_active_layout_index(Object) -> c_int;
}

/// The tables: nothing pressed, Shift, Caps Lock, Option, and Option with Shift.
const TABLES: usize = 5;
const KEYS: usize = 128;
/// For each table the character of each key of macOS, or 0. `KEY_TABLE` in
/// `Source/Frameworks/CoreGraphics/Input.h`.
pub type KeyTable = [u32; TABLES * KEYS];
/// The key adds an accent to the next one. The rest is the accent, as a combining character.
const DEAD: u32 = 1 << 31;

/// The keys `dead_grave` to `dead_ogonek` of xkbcommon-keysyms.h, from 0xfe50.
const FIRST_ACCENT: c_uint = 0xfe50;
const ACCENTS: [u32; 13] = [
    0x300, 0x301, 0x302, 0x303, 0x304, 0x306, 0x307, 0x308, 0x30a, 0x30b, 0x30c, 0x327, 0x328,
];

fn keyboard() -> Option<&'static Keyboard> {
    static FUNCTIONS: OnceLock<Option<Keyboard>> = OnceLock::new();
    FUNCTIONS.get_or_init(|| Keyboard::open().ok()).as_ref()
}

/// The number of the layout that a keyboard (a `GdkDevice`) has now. `None` with an older GTK, or
/// if the desktop does not tell.
pub fn active_layout(device: Object) -> Option<c_int> {
    static FUNCTIONS: OnceLock<Option<ActiveLayout>> = OnceLock::new();
    let functions = FUNCTIONS.get_or_init(|| ActiveLayout::open().ok());
    let functions = functions.as_ref().filter(|_| !device.is_null())?;
    // SAFETY: the caller has the device of an open display.
    let index = unsafe { (functions.gdk_device_get_active_layout_index)(device) };
    (index >= 0).then_some(index)
}

fn character(gtk: &Keyboard, value: c_uint) -> u32 {
    let accent = value.checked_sub(FIRST_ACCENT);
    if let Some(accent) = accent.and_then(|accent| ACCENTS.get(accent as usize)) {
        return DEAD | accent;
    }
    // SAFETY: it only looks at the number.
    unsafe { (gtk.gdk_keyval_to_unicode)(value) }
}

/// What a key types, in the order of the tables.
fn characters(
    gtk: &Keyboard,
    display: Object,
    code: c_uint,
    layout: c_int,
    is_on_keypad: bool,
) -> [u32; TABLES] {
    // GTK's modifiers have none for AltGr, but the levels of a key are there: with it they are the
    // third and the fourth, by the usual key types of XKB.
    let mut group = layout;
    let mut with = |modifiers: c_uint| {
        let mut value = 0;
        // SAFETY: the display is open, and NULL is allowed for what does not matter.
        let is_known = unsafe {
            (gtk.gdk_display_translate_key)(
                display,
                code,
                modifiers,
                layout,
                &mut value,
                &mut group,
                ptr::null_mut(),
                ptr::null_mut(),
            )
        };
        if is_known == 0 {
            0
        } else {
            character(gtk, value)
        }
    };
    let (plain, shifted, locked) = (with(0), with(GDK_SHIFT), with(GDK_LOCK));
    let mut found = [plain, shifted, locked, 0, 0];
    let (mut keys, mut values, mut count) = (ptr::null_mut(), ptr::null_mut(), 0);
    // SAFETY: GTK gives two arrays of `count` parts, which are ours to free.
    unsafe {
        if (gtk.gdk_display_map_keycode)(display, code, &mut keys, &mut values, &mut count) != 0 {
            let size = count.max(0) as usize;
            let both = slice::from_raw_parts(keys, size)
                .iter()
                .zip(slice::from_raw_parts(values, size));
            for (key, value) in both.filter(|(key, _)| key.group == group) {
                let character = character(gtk, *value);
                match key.level {
                    // With Num Lock. A keypad of macOS has only that.
                    1 if is_on_keypad && character != 0 => found = [character; TABLES],
                    2 | 3 => found[key.level as usize + 1] = character,
                    _ => {}
                }
            }
        }
        (gtk.g_free)(keys.cast());
        (gtk.g_free)(values.cast());
    }
    // As events have it: a key without a third level types the same with Option.
    for (option, other) in [(3, 0), (4, 1)] {
        if found[option] == 0 {
            found[option] = found[other];
        }
    }
    found
}

pub fn key_table(display: Object, layout: c_int) -> Option<Box<KeyTable>> {
    let gtk = keyboard()?;
    let mut table = Box::new([0; TABLES * KEYS]);
    for key in 0..KEYS {
        let Some(code) = gdk_key(key as u64) else {
            continue;
        };
        let is_on_keypad = (65..=92).contains(&key);
        let found = characters(gtk, display, code, layout, is_on_keypad);
        for (number, character) in found.into_iter().enumerate() {
            table[number * KEYS + key] = character;
        }
    }
    // Before the desktop has sent a layout, no key types anything.
    table
        .iter()
        .any(|character| *character != 0)
        .then_some(table)
}
