//! Windows of the guest's AppKit and UIKit (`Source/Frameworks/AppKit/`, `Source/Frameworks/UIKit/`), made
//! with the host's GTK 4.
//!
//! GTK belongs to one thread, which starts with the first call and runs GTK's
//! main loop. Calls of the guest become jobs for it. What happens to a window
//! becomes an event in a queue, and an eventfd tells the guest's run loop. GTK
//! is opened then, so other programs do not need it.
//!
//! A window has a header bar and, below it, an area for the program. A picture
//! lies over the area, stretched to its size, and gets no input.

use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::ffi::{CStr, CString, c_char, c_int, c_uint, c_void};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, mpsc};
use std::time::Duration;
use std::{fs::File, thread};

use crate::host_bridge::HostBridge;
use crate::host_keyboard::{self, KeyTable};
use crate::host_library::{BridgeError, HostLibrary};
use crate::host_metal::SharedPicture;
use crate::host_pointer::{self, Hold};
use crate::machine::lock;
use crate::signals::{self, new_event};
use crate::threads::watched;

pub const SVC_IMMEDIATE: u16 = 0x51;
const LIBRARY: &str = "GTK 4";
pub(crate) const GTK_LIBRARY: (&str, &CStr) = (LIBRARY, c"libgtk-4.so.1");
const FUNCTIONS: &str = include_str!("Frameworks/AppKit/Bridge.def");

pub(crate) type Object = *mut c_void;

/// Functions of a library and those below it, which `dlsym` finds through it.
macro_rules! host_functions {
    ($library:ident in $file:ident: $($name:ident($($argument:ty),*) $(-> $result:ty)?;)*) => {
        #[allow(non_snake_case)]
        struct $library {
            $($name: unsafe extern "C" fn($($argument),*) $(-> $result)?,)*
        }

        impl $library {
            fn open() -> Result<Self, BridgeError> {
                let library = HostLibrary::open($file.0, $file.1)?;
                Ok(Self {
                    $($name: {
                        let function = library.find(stringify!($name));
                        if function.is_null() {
                            return Err(BridgeError::FunctionMissing {
                                library: $file.0,
                                function: stringify!($name),
                            });
                        }
                        // SAFETY: this is its declaration there.
                        unsafe { std::mem::transmute::<*mut c_void, unsafe extern "C" fn($($argument),*) $(-> $result)?>(function) }
                    },)*
                })
            }
        }
    };
}

pub(crate) use host_functions;

host_functions! { Gtk in GTK_LIBRARY:
    g_bytes_new(*const c_void, usize) -> Object;
    g_bytes_unref(Object);
    g_free(*mut c_void);
    g_list_append(Object, Object) -> Object;
    g_list_free(Object);
    g_list_model_get_item(Object, c_uint) -> Object;
    g_main_context_iteration(Object, c_int) -> c_int;
    g_main_context_wakeup(Object);
    g_object_unref(Object);
    g_set_prgname(*const c_char);
    g_signal_connect_data(Object, *const c_char, *const c_void, *mut c_void, *const c_void, c_int) -> u64;
    g_type_name_from_instance(Object) -> *const c_char;
    gdk_button_event_get_button(Object) -> c_uint;
    gdk_clipboard_read_text_async(Object, Object, *const c_void, *mut c_void);
    gdk_clipboard_read_text_finish(Object, Object, *mut Object) -> *mut c_char;
    gdk_clipboard_set_text(Object, *const c_char);
    gdk_cursor_new_from_texture(Object, c_int, c_int, Object) -> Object;
    gdk_display_beep(Object);
    gdk_display_get_clipboard(Object) -> Object;
    gdk_display_get_default() -> Object;
    gdk_display_get_default_seat(Object) -> Object;
    gdk_display_get_monitors(Object) -> Object;
    gdk_display_translate_key(Object, c_uint, c_uint, c_int, *mut c_uint, *mut c_int, *mut c_int, *mut c_uint) -> c_int;
    gdk_event_get_event_type(Object) -> c_int;
    gdk_event_get_modifier_state(Object) -> c_uint;
    gdk_event_get_position(Object, *mut f64, *mut f64) -> c_int;
    gdk_event_get_time(Object) -> u32;
    gdk_key_event_get_keycode(Object) -> c_uint;
    gdk_key_event_get_keyval(Object) -> c_uint;
    gdk_key_event_get_layout(Object) -> c_uint;
    gdk_keyval_to_unicode(c_uint) -> u32;
    gdk_memory_texture_new(c_int, c_int, c_int, Object, usize) -> Object;
    gdk_monitor_get_geometry(Object, *mut Rectangle);
    gdk_monitor_get_refresh_rate(Object) -> c_int;
    gdk_monitor_get_scale_factor(Object) -> c_int;
    gdk_scroll_event_get_deltas(Object, *mut f64, *mut f64);
    gdk_scroll_event_get_direction(Object) -> c_int;
    gdk_scroll_event_get_unit(Object) -> c_int;
    gdk_seat_get_keyboard(Object) -> Object;
    gdk_seat_get_pointer(Object) -> Object;
    gdk_toplevel_set_icon_list(Object, Object);
    gtk_box_append(Object, Object);
    gtk_box_new(c_int, c_int) -> Object;
    gtk_button_new_with_label(*const c_char) -> Object;
    gtk_disable_setlocale();
    gtk_drawing_area_new() -> Object;
    gtk_event_controller_legacy_new() -> Object;
    gtk_get_minor_version() -> c_uint;
    gtk_event_controller_set_propagation_phase(Object, c_int);
    gtk_header_bar_new() -> Object;
    gtk_header_bar_pack_start(Object, Object);
    gtk_header_bar_set_decoration_layout(Object, *const c_char);
    gtk_init_check() -> c_int;
    gtk_image_new() -> Object;
    gtk_image_set_from_paintable(Object, Object);
    gtk_image_set_pixel_size(Object, c_int);
    gtk_label_new(*const c_char) -> Object;
    gtk_label_set_max_width_chars(Object, c_int);
    gtk_label_set_wrap(Object, c_int);
    gtk_native_get_surface(Object) -> Object;
    gtk_native_get_surface_transform(Object, *mut f64, *mut f64);
    gtk_overlay_add_overlay(Object, Object);
    gtk_overlay_new() -> Object;
    gtk_overlay_set_child(Object, Object);
    gtk_picture_new() -> Object;
    gtk_picture_set_content_fit(Object, c_int);
    gtk_picture_set_paintable(Object, Object);
    gtk_widget_add_controller(Object, Object);
    gtk_widget_compute_point(Object, Object, *const [f32; 2], *mut [f32; 2]) -> c_int;
    gtk_widget_get_frame_clock(Object) -> Object;
    gtk_widget_get_height(Object) -> c_int;
    gtk_widget_get_scale_factor(Object) -> c_int;
    gtk_widget_get_width(Object) -> c_int;
    gtk_widget_grab_focus(Object) -> c_int;
    gtk_widget_measure(Object, c_int, c_int, *mut c_int, *mut c_int, *mut c_int, *mut c_int);
    gtk_widget_set_can_target(Object, c_int);
    gtk_widget_set_cursor(Object, Object);
    gtk_widget_set_cursor_from_name(Object, *const c_char);
    gtk_widget_set_focusable(Object, c_int);
    gtk_widget_set_margin_bottom(Object, c_int);
    gtk_widget_set_margin_end(Object, c_int);
    gtk_widget_set_margin_start(Object, c_int);
    gtk_widget_set_margin_top(Object, c_int);
    gtk_widget_set_size_request(Object, c_int, c_int);
    gtk_widget_set_visible(Object, c_int);
    gtk_window_destroy(Object);
    gtk_window_fullscreen(Object);
    gtk_window_is_active(Object) -> c_int;
    gtk_window_is_fullscreen(Object) -> c_int;
    gtk_window_is_maximized(Object) -> c_int;
    gtk_window_maximize(Object);
    gtk_window_minimize(Object);
    gtk_window_new() -> Object;
    gtk_window_present(Object);
    gtk_window_set_child(Object, Object);
    gtk_window_set_decorated(Object, c_int);
    gtk_window_set_default_size(Object, c_int, c_int);
    gtk_window_set_modal(Object, c_int);
    gtk_window_set_resizable(Object, c_int);
    gtk_window_set_title(Object, *const c_char);
    gtk_window_set_titlebar(Object, Object);
    gtk_window_set_transient_for(Object, Object);
    gtk_window_unfullscreen(Object);
    gtk_window_unmaximize(Object);
    gtk_window_unminimize(Object);
}

// Pictures without a copy, since GTK 4.14.
host_functions! { SharedMemory in GTK_LIBRARY:
    g_error_free(Object);
    gdk_display_get_dmabuf_formats(Object) -> Object;
    gdk_dmabuf_formats_contains(Object, u32, u64) -> c_int;
    gdk_dmabuf_formats_get_format(Object, usize, *mut u32, *mut u64);
    gdk_dmabuf_formats_get_n_formats(Object) -> usize;
    gdk_dmabuf_texture_builder_build(Object, *const c_void, *mut c_void, *mut Object) -> Object;
    gdk_dmabuf_texture_builder_new() -> Object;
    gdk_dmabuf_texture_builder_set_display(Object, Object);
    gdk_dmabuf_texture_builder_set_fd(Object, c_uint, c_int);
    gdk_dmabuf_texture_builder_set_fourcc(Object, u32);
    gdk_dmabuf_texture_builder_set_height(Object, c_uint);
    gdk_dmabuf_texture_builder_set_modifier(Object, u64);
    gdk_dmabuf_texture_builder_set_n_planes(Object, c_uint);
    gdk_dmabuf_texture_builder_set_offset(Object, c_uint, c_uint);
    gdk_dmabuf_texture_builder_set_premultiplied(Object, c_int);
    gdk_dmabuf_texture_builder_set_stride(Object, c_uint, c_uint);
    gdk_dmabuf_texture_builder_set_width(Object, c_uint);
    gtk_native_get_renderer(Object) -> Object;
}

// drm_fourcc.h
const DRM_ARGB8888: u32 = u32::from_le_bytes(*b"AR24");
const DRM_XRGB8888: u32 = u32::from_le_bytes(*b"XR24");
const DRM_LINEAR: u64 = 0;

/// Which memory a window can show without a copy. Source/Frameworks/QuartzCore/QuartzCore.h
/// has the same numbers.
const SHARES_NOTHING: u64 = 0;
const SHARES_MAIN_MEMORY: u64 = 1;
const SHARES_ALL: u64 = 2;
/// Until the window is on the screen, when GTK knows how it draws.
const SHARES_UNKNOWN: u64 = 3;

const PHASE_CAPTURE: c_int = 1;
/// Of the icon in a titlebar, in points.
const ICON_SIZE: c_int = 24;
const FIT_FILL: c_int = 0;
const VERTICAL: c_int = 1;
const FORMAT_BGRA_PREMULTIPLIED: c_int = 0;
const FORMAT_BGRX: c_int = 29;
// GdkEventType
const GDK_MOTION: c_int = 1;
const GDK_BUTTON_PRESS: c_int = 2;
const GDK_BUTTON_RELEASE: c_int = 3;
const GDK_KEY_PRESS: c_int = 4;
const GDK_KEY_RELEASE: c_int = 5;
const GDK_ENTER: c_int = 6;
const GDK_LEAVE: c_int = 7;
const GDK_SCROLL: c_int = 15;
// GdkModifierType
pub(crate) const GDK_SHIFT: c_uint = 1;
pub(crate) const GDK_LOCK: c_uint = 1 << 1;
const GDK_CONTROL: c_uint = 1 << 2;
const GDK_ALT: c_uint = 1 << 3;
const GDK_SUPER: c_uint = 1 << 26;
const GDK_META: c_uint = 1 << 28;

// NSEventType
const LEFT_DOWN: u64 = 1;
const RIGHT_DOWN: u64 = 3;
const MOUSE_MOVED: u64 = 5;
const LEFT_DRAGGED: u64 = 6;
const RIGHT_DRAGGED: u64 = 7;
const MOUSE_ENTERED: u64 = 8;
const MOUSE_EXITED: u64 = 9;
const KEY_DOWN: u64 = 10;
const KEY_UP: u64 = 11;
const FLAGS_CHANGED: u64 = 12;
const SCROLL_WHEEL: u64 = 22;
const OTHER_DOWN: u64 = 25;
const OTHER_DRAGGED: u64 = 27;
// Ours, as in Source/Frameworks/AppKit/Host.h.
const CLOSE: u64 = 100;
const RESIZED: u64 = 101;
const ACTIVE: u64 = 102;
const INACTIVE: u64 = 103;
const SCALED: u64 = 104;
const STATE: u64 = 105;
const ANSWERED: u64 = 106;
const LAYOUT_CHANGED: u64 = 107;

// NSEventModifierFlags
const CAPS_LOCK: u64 = 1 << 16;
const SHIFT: u64 = 1 << 17;
const CONTROL: u64 = 1 << 18;
const OPTION: u64 = 1 << 19;
const COMMAND: u64 = 1 << 20;
const NUMERIC_PAD: u64 = 1 << 21;
const FUNCTION: u64 = 1 << 23;

const REPEATED: u64 = 1;
const PRECISE: u64 = 2;
const HELD: u64 = 4;

// NSWindowStyleMask
const TITLED: u64 = 1;
const CLOSABLE: u64 = 2;
const MINIATURIZABLE: u64 = 4;
const RESIZABLE: u64 = 8;

/// Two clicks of the same button within this time and distance belong together.
const CLICK_TIME: u32 = 500;
const CLICK_DISTANCE: f64 = 5.0;

/// Pictures that a window can have before it draws them.
const MOST_UNDRAWN: u64 = 2;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Rectangle {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
}

/// `struct host_event` in `Source/Frameworks/AppKit/HostWindow.h`.
#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Event {
    kind: u64,
    window: u64,
    /// From the top left corner of the area.
    x: f64,
    y: f64,
    button: u64,
    clicks: u64,
    key: u64,
    modifiers: u64,
    /// How far the wheel turned or, with `HELD`, how far the mouse moved.
    scroll_x: f64,
    scroll_y: f64,
    flags: u64,
    seconds: f64,
    character: u64,
    plain_character: u64,
    width: u64,
    height: u64,
}
const _: () = assert!(size_of::<Event>() == 128);

/// `struct host_screen`.
#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Screen {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    scale: f64,
    refresh_rate: f64,
}
const _: () = assert!(size_of::<Screen>() == 48);

#[derive(Clone, Copy)]
struct Wanted {
    area: (c_int, c_int),
    /// The default size of the window that should lead to it.
    window: (c_int, c_int),
}

struct Window {
    window: Object,
    header: Object,
    icon: Object,
    area: Object,
    picture: Object,
    style: u64,
    /// The size that the program asked for, until GTK has given it once.
    wanted: Option<Wanted>,
    /// Pictures that it shows since it was drawn the last time.
    undrawn: u64,
    pace: Arc<Pace>,
    /// Where it was last, in the area.
    mouse: (f64, f64),
    modifiers: u64,
    buttons: HashSet<c_uint>,
    last_click: (c_uint, u32, f64, f64, u64),
}

/// The pictures of a window that the guest sent and the window did not draw yet.
struct Pace {
    undrawn: Mutex<u64>,
    /// Can be read while there are fewer than `MOST_UNDRAWN`.
    is_ready: File,
    /// One of `SHARES_...`.
    shares: AtomicU64,
}

impl Pace {
    fn new() -> io::Result<Self> {
        let pace = Self {
            undrawn: Mutex::new(0),
            is_ready: new_event()?,
            shares: AtomicU64::new(SHARES_UNKNOWN),
        };
        pace.change(|_| 0);
        Ok(pace)
    }

    fn change(&self, change: impl FnOnce(u64) -> u64) {
        let mut undrawn = lock(&self.undrawn);
        *undrawn = change(*undrawn);
        // Neither can block, and a second read finds nothing.
        let _ = if *undrawn < MOST_UNDRAWN {
            (&self.is_ready).write(&1u64.to_ne_bytes())
        } else {
            (&self.is_ready).read(&mut [0; 8])
        };
    }
}

type Job = Box<dyn FnOnce() + Send>;

/// What the threads share.
struct Shared {
    jobs: Mutex<VecDeque<Job>>,
    events: Mutex<VecDeque<Event>>,
    has_events: File,
    paces: Mutex<HashMap<u64, Arc<Pace>>>,
}

static GTK: OnceLock<Gtk> = OnceLock::new();
/// `None` with an older GTK.
static SHARED_MEMORY: OnceLock<Option<SharedMemory>> = OnceLock::new();
/// `None` if there is no display.
static SHARED: OnceLock<Option<Shared>> = OnceLock::new();

/// The keys that are down, by their numbers on macOS. Every thread may look.
static KEYS_DOWN: [AtomicU64; 2] = [AtomicU64::new(0), AtomicU64::new(0)];

fn note_key(key: u64, is_down: bool) {
    let Some(keys) = KEYS_DOWN.get(key as usize / 64) else {
        return;
    };
    let bit = 1 << (key % 64);
    if is_down {
        keys.fetch_or(bit, Ordering::Relaxed);
    } else {
        keys.fetch_and(!bit, Ordering::Relaxed);
    }
}

thread_local! {
    /// The windows, in GTK's thread. GTK calls back while it is called, so
    /// nothing is borrowed then.
    static WINDOWS: RefCell<HashMap<u64, Window>> = RefCell::default();
    static KEYS: RefCell<HashSet<c_uint>> = RefCell::default();
    /// The keyboard layout of the last key, for a GTK that does not tell the active one.
    static LAYOUT: Cell<c_int> = const { Cell::new(0) };
    /// The window that holds the pointer.
    static HOLD: RefCell<Option<(u64, Hold)>> = const { RefCell::new(None) };
    /// The icon of all windows, by its size.
    static ICONS: RefCell<BTreeMap<u64, Object>> = RefCell::default();
    static DIALOGS: RefCell<HashMap<u64, Object>> = RefCell::default();
}

pub fn open() -> Result<HostBridge, BridgeError> {
    if GTK.get().is_none() {
        let _ = GTK.set(Gtk::open()?);
    }
    let functions: [(&str, *const c_void); 23] = [
        ("window_start", window_start as *const c_void),
        ("window_events", window_events as *const c_void),
        ("window_next_event", window_next_event as *const c_void),
        ("window_screens", window_screens as *const c_void),
        ("window_create", window_create as *const c_void),
        ("window_title", window_title as *const c_void),
        ("window_icon", window_icon as *const c_void),
        ("window_cursor", window_cursor as *const c_void),
        ("window_hold_mouse", window_hold_mouse as *const c_void),
        ("window_put_mouse", window_put_mouse as *const c_void),
        ("window_key_state", window_key_state as *const c_void),
        ("window_key_table", window_key_table as *const c_void),
        ("window_set", window_set as *const c_void),
        ("window_scale", window_scale as *const c_void),
        ("window_picture", window_picture as *const c_void),
        ("window_shares", window_shares as *const c_void),
        ("window_show", window_show as *const c_void),
        ("window_ready", window_ready as *const c_void),
        ("window_beep", window_beep as *const c_void),
        ("window_copy", window_copy as *const c_void),
        ("window_paste", window_paste as *const c_void),
        (
            "window_clipboard_count",
            window_clipboard_count as *const c_void,
        ),
        ("window_alert", window_alert as *const c_void),
    ];
    let find = |_, name: &str| {
        let function = functions.iter().find(|(known, _)| *known == name);
        function.map_or(ptr::null(), |(_, address)| *address)
    };
    // SAFETY: the functions below have the arguments of their entries.
    Ok(unsafe { HostBridge::new(LIBRARY, FUNCTIONS, find) })
}

fn gtk() -> &'static Gtk {
    GTK.get().expect("GTK is open")
}

fn shared() -> Option<&'static Shared> {
    SHARED.get()?.as_ref()
}

/// Start GTK's thread, and wait until it knows if there is a display.
fn start(name: CString) -> Option<Shared> {
    let has_events = new_event().ok()?;
    let (ready, is_ready) = mpsc::channel();
    // The program's signals are for its own threads.
    let _blocked = signals::block_host_signals();
    let run = move || {
        // SAFETY: this is the only thread that uses GTK. The locale stays as it
        // is, because the whole process shares it.
        let has_display = unsafe {
            (gtk().g_set_prgname)(name.as_ptr());
            (gtk().gtk_disable_setlocale)();
            (gtk().gtk_init_check)() != 0
        };
        if ready.send(has_display).is_err() || !has_display {
            return;
        }
        let shared = SHARED.wait().as_ref().expect("there is a display");
        // SAFETY: GTK has started, on this thread.
        let clipboard = unsafe { clipboard() };
        connect(clipboard, c"changed", on_clipboard as *const c_void, 0);
        // SAFETY: as above.
        let keyboard = keyboard(unsafe { (gtk().gdk_display_get_default)() });
        if !keyboard.is_null() {
            let signal = c"notify::active-layout-index";
            connect(keyboard, signal, on_layout as *const c_void, 0);
        }
        loop {
            // Not in a `while let`, which would hold the lock during the job.
            loop {
                let Some(job) = lock(&shared.jobs).pop_front() else {
                    break;
                };
                job();
            }
            // SAFETY: the default context belongs to this thread.
            unsafe { (gtk().g_main_context_iteration)(ptr::null_mut(), 1) };
        }
    };
    thread::Builder::new()
        .name("gtk".into())
        .spawn(watched(run))
        .ok()?;
    is_ready.recv().ok()?.then(|| Shared {
        jobs: Mutex::default(),
        events: Mutex::default(),
        has_events,
        paces: Mutex::default(),
    })
}

fn later(job: impl FnOnce() + Send + 'static) {
    if let Some(shared) = shared() {
        lock(&shared.jobs).push_back(Box::new(job));
        // SAFETY: this may be called from every thread. A wakeup before the
        // iteration starts is not lost.
        unsafe { (gtk().g_main_context_wakeup)(ptr::null_mut()) };
    }
}

/// Hold GTK's thread for the end of the process, which frees what drawing uses.
/// Call it before the exit handlers run.
pub fn stop() {
    const LONGEST: Duration = Duration::from_secs(1);
    if !matches!(SHARED.get(), Some(Some(_))) {
        return;
    }
    let (send, stopped) = mpsc::channel();
    later(move || {
        let _ = send.send(());
        loop {
            thread::park();
        }
    });
    // If GTK hangs, the process ends all the same.
    let _ = stopped.recv_timeout(LONGEST);
}

/// Run a job and wait for its result.
fn now<T: Send + 'static>(job: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    shared()?;
    let (send, receive) = mpsc::channel();
    later(move || drop(send.send(job())));
    receive.recv().ok()
}

/// Something from a window. The borrow is over when GTK is called with it.
fn with<T>(id: u64, get: impl FnOnce(&mut Window) -> T) -> Option<T> {
    WINDOWS.with_borrow_mut(|windows| windows.get_mut(&id).map(get))
}

fn send(event: Event) {
    if let Some(shared) = shared() {
        let mut events = lock(&shared.events);
        // Only the last of several movements or sizes in a row counts.
        if let (MOUSE_MOVED | LEFT_DRAGGED | RIGHT_DRAGGED | OTHER_DRAGGED | RESIZED, Some(last)) =
            (event.kind, events.back_mut())
            && (last.kind, last.window, last.modifiers, last.flags)
                == (event.kind, event.window, event.modifiers, event.flags)
        {
            let (x, y) = (last.scroll_x, last.scroll_y);
            *last = event;
            // These say how far, and not where.
            if event.flags == HELD {
                (last.scroll_x, last.scroll_y) = (x + event.scroll_x, y + event.scroll_y);
            }
            return;
        }
        events.push_back(event);
        let _ = (&shared.has_events).write(&1u64.to_ne_bytes());
    }
}

fn simple(kind: u64, window: u64) -> Event {
    Event {
        kind,
        window,
        ..Event::default()
    }
}

// ---- GTK's callbacks ----

fn connect(object: Object, signal: &CStr, callback: *const c_void, id: u64) {
    // SAFETY: each callback has the signature of its signal, and gets the
    // number of a window as its data.
    unsafe {
        let data = id as *mut c_void;
        (gtk().g_signal_connect_data)(object, signal.as_ptr(), callback, data, ptr::null(), 0)
    };
}

unsafe extern "C" fn on_close(_window: Object, id: u64) -> c_int {
    send(simple(CLOSE, id));
    1 // the program decides
}

unsafe extern "C" fn on_resize(_area: Object, width: c_int, height: c_int, id: u64) {
    let wanted = with(id, |window| Some((window.wanted.take()?, window.window)));
    if let Some(Some((wanted, window))) = wanted
        && wanted.area != (width, height)
    {
        // The theme's borders took a part of it.
        let width = wanted.window.0 + wanted.area.0 - width;
        let height = wanted.window.1 + wanted.area.1 - height;
        // SAFETY: the window exists, and this is GTK's thread.
        unsafe { (gtk().gtk_window_set_default_size)(window, width, height) };
    }
    send(Event {
        width: width as u64,
        height: height as u64,
        ..simple(RESIZED, id)
    });
}

unsafe extern "C" fn on_active(window: Object, _property: Object, id: u64) {
    // SAFETY: GTK passes the window.
    let is_active = unsafe { (gtk().gtk_window_is_active)(window) } != 0;
    if !is_active {
        KEYS.with_borrow_mut(HashSet::clear);
        // Nobody tells about those that are released now.
        for keys in &KEYS_DOWN {
            keys.store(0, Ordering::Relaxed);
        }
    }
    send(simple(if is_active { ACTIVE } else { INACTIVE }, id));
}

unsafe extern "C" fn on_scale(_area: Object, _property: Object, id: u64) {
    send(simple(SCALED, id));
}

unsafe extern "C" fn on_state(window: Object, _property: Object, id: u64) {
    // SAFETY: GTK passes the window.
    let (is_full, is_maximized) = unsafe {
        let gtk = gtk();
        (
            (gtk.gtk_window_is_fullscreen)(window),
            (gtk.gtk_window_is_maximized)(window),
        )
    };
    send(Event {
        flags: (is_full != 0) as u64 | ((is_maximized != 0) as u64) << 1,
        ..simple(STATE, id)
    });
}

/// The area has a new clock, which tells when the window was drawn.
unsafe extern "C" fn on_realize(area: Object, id: u64) {
    // SAFETY: GTK passes the area.
    let clock = unsafe { (gtk().gtk_widget_get_frame_clock)(area) };
    connect(clock, c"after-paint", after_paint as *const c_void, id);
    // The desktop only takes the icon of a window that it knows.
    show_icon(id);
}

unsafe extern "C" fn after_paint(_clock: Object, id: u64) {
    with(id, |window| {
        let drawn = std::mem::take(&mut window.undrawn);
        if drawn > 0 {
            window.pace.change(|undrawn| undrawn.saturating_sub(drawn));
        }
    });
}

/// NSEventModifierFlags for GDK's.
fn modifiers(state: c_uint) -> u64 {
    let pairs = [
        (GDK_SHIFT, SHIFT),
        (GDK_LOCK, CAPS_LOCK),
        (GDK_CONTROL, CONTROL),
        (GDK_ALT, OPTION),
        (GDK_SUPER | GDK_META, COMMAND),
    ];
    let set = pairs.iter().filter(|(gdk, _)| state & gdk != 0);
    set.fold(0, |flags, (_, flag)| flags | flag)
}

/// Mouse events of the area.
unsafe extern "C" fn on_mouse(_controller: Object, event: Object, id: u64) -> c_int {
    let Some((window, area)) = with(id, |window| (window.window, window.area)) else {
        return 0;
    };
    let gtk = gtk();
    let mut new = simple(0, id);
    // SAFETY: the event is valid during the callback, and only functions for
    // its type are called with it.
    unsafe {
        let kind = (gtk.gdk_event_get_event_type)(event);
        let time = (gtk.gdk_event_get_time)(event);
        new.modifiers = modifiers((gtk.gdk_event_get_modifier_state)(event));
        with(id, |window| window.modifiers = new.modifiers);
        new.seconds = f64::from(time) / 1000.0;
        // Positions are in the surface, which has the window's shadow too. The
        // wheel has none.
        let (mut x, mut y, mut left, mut top) = (0.0, 0.0, 0.0, 0.0);
        let has_place = (gtk.gdk_event_get_position)(event, &mut x, &mut y) != 0;
        if has_place && let Some(step) = held_step(id, kind) {
            if let Some((x, y)) = step {
                held_mouse_moved(x, y, new.seconds);
                return 0;
            }
            (new.x, new.y) = with(id, |window| window.mouse).unwrap_or_default();
        } else if has_place {
            (gtk.gtk_native_get_surface_transform)(window, &mut left, &mut top);
            let (from, mut to) = ([(x - left) as f32, (y - top) as f32], [0.0; 2]);
            (gtk.gtk_widget_compute_point)(window, area, &from, &mut to);
            (new.x, new.y) = (f64::from(to[0]), f64::from(to[1]));
            with(id, |window| window.mouse = (new.x, new.y));
        } else if let Some(mouse) = with(id, |window| window.mouse) {
            (new.x, new.y) = mouse;
        }
        match kind {
            GDK_MOTION => (new.kind, new.button) = motion(id),
            GDK_BUTTON_PRESS | GDK_BUTTON_RELEASE => {
                let button = (gtk.gdk_button_event_get_button)(event);
                let is_down = kind == GDK_BUTTON_PRESS;
                new.button = mac_button(button);
                new.kind = match button {
                    1 => LEFT_DOWN,
                    3 => RIGHT_DOWN,
                    _ => OTHER_DOWN,
                } + u64::from(!is_down);
                with(id, |window| {
                    if is_down {
                        window.buttons.insert(button);
                        let (last, before, x, y, clicks) = window.last_click;
                        let is_near = (x - new.x).hypot(y - new.y) <= CLICK_DISTANCE;
                        let is_next =
                            last == button && is_near && time.wrapping_sub(before) <= CLICK_TIME;
                        let clicks = if is_next { clicks + 1 } else { 1 };
                        window.last_click = (button, time, new.x, new.y, clicks);
                    } else {
                        window.buttons.remove(&button);
                    }
                    new.clicks = window.last_click.4;
                });
                if is_down {
                    (gtk.gtk_widget_grab_focus)(area);
                }
            }
            GDK_ENTER => new.kind = MOUSE_ENTERED,
            GDK_LEAVE => new.kind = MOUSE_EXITED,
            GDK_SCROLL => {
                new.kind = SCROLL_WHEEL;
                // Up and left are positive on macOS.
                match (gtk.gdk_scroll_event_get_direction)(event) {
                    0 => new.scroll_y = 1.0,
                    1 => new.scroll_y = -1.0,
                    2 => new.scroll_x = 1.0,
                    3 => new.scroll_x = -1.0,
                    _ => {
                        (gtk.gdk_scroll_event_get_deltas)(event, &mut x, &mut y);
                        (new.scroll_x, new.scroll_y) = (-x, -y);
                        // In pixels, from a touchpad.
                        if (gtk.gdk_scroll_event_get_unit)(event) != 0 {
                            new.flags = PRECISE;
                        }
                    }
                }
            }
            _ => return 0,
        }
    }
    send(new);
    0
}

/// The kind and button of an event for a mouse that moves.
fn motion(id: u64) -> (u64, u64) {
    with(id, |window| {
        let (left, right) = (window.buttons.contains(&1), window.buttons.contains(&3));
        match window.buttons.iter().next() {
            None => (MOUSE_MOVED, 0),
            Some(_) if left => (LEFT_DRAGGED, 0),
            Some(_) if right => (RIGHT_DRAGGED, 1),
            Some(other) => (OTHER_DRAGGED, mac_button(*other)),
        }
    })
    .unwrap_or((MOUSE_MOVED, 0))
}

// ---- Holding the pointer ----

/// Whether this window holds the pointer, so that the place of an event does not count. For a
/// movement, there is how far it went.
fn held_step(id: u64, kind: c_int) -> Option<Option<(f64, f64)>> {
    HOLD.with_borrow(|hold| {
        let (window, hold) = hold.as_ref()?;
        if *window != id {
            return None;
        }
        if kind == GDK_MOTION {
            hold.step().map(Some)
        } else {
            Some(None)
        }
    })
}

/// The mouse moved, but the pointer did not.
fn held_mouse_moved(x: f64, y: f64, seconds: f64) {
    let Some(id) = HOLD.with_borrow(|hold| hold.as_ref().map(|(id, _)| *id)) else {
        return;
    };
    if (x, y) == (0.0, 0.0) {
        return;
    }
    let Some(((left, top), modifiers)) = with(id, |window| (window.mouse, window.modifiers)) else {
        return;
    };
    let (kind, button) = motion(id);
    send(Event {
        x: left,
        y: top,
        button,
        modifiers,
        scroll_x: x,
        scroll_y: y,
        flags: HELD,
        seconds,
        ..simple(kind, id)
    });
}

/// What the desktop needs to know of a window's place in it.
struct Surface {
    display: Object,
    surface: Object,
    is_wayland: bool,
    /// The place of the area in the surface.
    origin: (f64, f64),
    scale: f64,
}

/// `None` if the window is not on a screen, or on one that is neither Wayland nor X11.
fn surface_of(id: u64) -> Option<Surface> {
    let (window, area) = with(id, |window| (window.window, window.area))?;
    let gtk = gtk();
    // SAFETY: the window exists, and this is GTK's thread.
    unsafe {
        let display = (gtk.gdk_display_get_default)();
        let surface = (gtk.gtk_native_get_surface)(window);
        if surface.is_null() {
            return None;
        }
        let is_wayland = match CStr::from_ptr((gtk.g_type_name_from_instance)(display)).to_bytes() {
            b"GdkWaylandDisplay" => true,
            b"GdkX11Display" => false,
            _ => return None,
        };
        let (mut left, mut top, mut corner) = (0.0, 0.0, [0.0; 2]);
        (gtk.gtk_native_get_surface_transform)(window, &mut left, &mut top);
        (gtk.gtk_widget_compute_point)(area, window, &[0.0; 2], &mut corner);
        Some(Surface {
            display,
            surface,
            is_wayland,
            origin: (left + f64::from(corner[0]), top + f64::from(corner[1])),
            scale: f64::from((gtk.gtk_widget_get_scale_factor)(area)),
        })
    }
}

fn hold(id: u64) -> bool {
    if HOLD.with_borrow(|hold| hold.as_ref().map(|(held, _)| *held)) == Some(id) {
        return true;
    }
    // The old one ends first, because a window can only have one.
    drop(HOLD.take());
    let new = surface_of(id).and_then(|on| {
        let (x, y) = with(id, |window| window.mouse)?;
        let gtk = gtk();
        // SAFETY: this is GTK's thread, and a display that has a window has a seat.
        let device = unsafe {
            let seat = (gtk.gdk_display_get_default_seat)(on.display);
            if seat.is_null() {
                return None;
            }
            (gtk.gdk_seat_get_pointer)(seat)
        };
        if device.is_null() {
            return None;
        }
        let place = (on.origin.0 + x, on.origin.1 + y);
        let (display, surface) = (on.display, on.surface);
        let moved = held_mouse_moved;
        Hold::new(
            on.is_wayland,
            display,
            surface,
            device,
            place,
            on.scale,
            moved,
        )
    });
    let is_held = new.is_some();
    HOLD.set(new.map(|hold| (id, hold)));
    is_held
}

/// Keep the pointer where it is in a window, or let it go again with zero. Returns zero if the
/// desktop cannot.
extern "C" fn window_hold_mouse(id: u64) -> u64 {
    if id == 0 {
        later(|| drop(HOLD.take()));
        return 1;
    }
    now(move || hold(id)).unwrap_or(false).into()
}

/// Put the pointer at a place in the area of a window. Returns zero if the desktop cannot.
extern "C" fn window_put_mouse(id: u64, x: u64, y: u64) -> u64 {
    let place = (f64::from_bits(x), f64::from_bits(y));
    let is_put = now(move || {
        let on = surface_of(id)?;
        let there = (on.origin.0 + place.0, on.origin.1 + place.1);
        let is_held = HOLD.with_borrow_mut(|hold| match hold {
            Some((window, hold)) if *window == id => {
                hold.put(there);
                true
            }
            _ => false,
        });
        let is_put =
            is_held || !on.is_wayland && host_pointer::put(on.display, on.surface, there, on.scale);
        if is_put {
            with(id, |window| window.mouse = place);
        }
        Some(is_put)
    });
    is_put.flatten().unwrap_or(false).into()
}

extern "C" fn window_key_state(key: u64) -> u64 {
    let keys = KEYS_DOWN.get(key as usize / 64);
    keys.map_or(0, |keys| keys.load(Ordering::Relaxed) >> (key % 64) & 1)
}

/// The keyboard of the display, or NULL.
fn keyboard(display: Object) -> Object {
    let gtk = gtk();
    // SAFETY: the display is open, and this is GTK's thread.
    unsafe {
        let seat = (gtk.gdk_display_get_default_seat)(display);
        if seat.is_null() {
            return seat;
        }
        (gtk.gdk_seat_get_keyboard)(seat)
    }
}

/// What the keys type with the layout that is active now. Returns zero if nobody knows.
unsafe extern "C" fn window_key_table(target: *mut KeyTable) -> u64 {
    let table = now(|| {
        // SAFETY: this is GTK's thread, which has a display.
        let display = unsafe { (gtk().gdk_display_get_default)() };
        let layout = host_keyboard::active_layout(keyboard(display));
        host_keyboard::key_table(display, layout.unwrap_or(LAYOUT.get()))
    });
    let Some(table) = table.flatten().filter(|_| !target.is_null()) else {
        return 0;
    };
    // SAFETY: the bridge passes room for it.
    unsafe { target.write_unaligned(*table) };
    1
}

unsafe extern "C" fn on_layout(_device: Object, _property: Object, _data: u64) {
    send(simple(LAYOUT_CHANGED, 0));
}

/// Mac programs count the left button as 0, the right one as 1 and the middle
/// one as 2. GDK's numbers after 3 to 7 (which are for wheels) go on from 8.
fn mac_button(button: c_uint) -> u64 {
    u64::from(match button {
        1 => 0,
        3 => 1,
        2 => 2,
        8.. => button - 5,
        _ => button,
    })
}

/// Keys of the window, before a button in the header bar gets them.
unsafe extern "C" fn on_key(_controller: Object, event: Object, id: u64) -> c_int {
    let gtk = gtk();
    let mut new = simple(0, id);
    // SAFETY: the event is valid during the callback, and it is a key event
    // when functions for those are called.
    unsafe {
        let kind = (gtk.gdk_event_get_event_type)(event);
        if kind != GDK_KEY_PRESS && kind != GDK_KEY_RELEASE {
            return 0;
        }
        let is_down = kind == GDK_KEY_PRESS;
        let code = (gtk.gdk_key_event_get_keycode)(event);
        let state = (gtk.gdk_event_get_modifier_state)(event);
        new.seconds = f64::from((gtk.gdk_event_get_time)(event)) / 1000.0;
        new.key = mac_key(code);
        new.modifiers = modifiers(state);
        note_key(new.key, is_down);
        let layout = (gtk.gdk_key_event_get_layout)(event) as c_int;
        if LAYOUT.replace(layout) != layout {
            send(simple(LAYOUT_CHANGED, 0));
        }
        if let Some(flag) = modifier_key(new.key) {
            // GDK tells the state before the event.
            if flag == CAPS_LOCK {
                if !is_down {
                    return 1;
                }
                new.modifiers ^= flag;
            } else if is_down {
                new.modifiers |= flag;
            } else {
                new.modifiers &= !flag;
            }
            new.kind = FLAGS_CHANGED;
            with(id, |window| window.modifiers = new.modifiers);
            send(new);
            return 1;
        }
        new.kind = if is_down { KEY_DOWN } else { KEY_UP };
        let is_repeated = KEYS.with_borrow_mut(|keys| {
            if is_down {
                !keys.insert(code)
            } else {
                keys.remove(&code);
                false
            }
        });
        new.flags = if is_repeated { REPEATED } else { 0 };
        if let Some((character, flags)) = special_key(new.key) {
            new.modifiers |= flags;
            (new.character, new.plain_character) = (character, character);
        } else {
            let mut plain = (gtk.gdk_key_event_get_keyval)(event);
            let mut character = u64::from((gtk.gdk_keyval_to_unicode)(plain));
            let none = ptr::null_mut();
            // As if no modifier but Shift were pressed.
            (gtk.gdk_display_translate_key)(
                (gtk.gdk_display_get_default)(),
                code,
                state & GDK_SHIFT,
                layout,
                &mut plain,
                none,
                none,
                ptr::null_mut(),
            );
            new.plain_character = u64::from((gtk.gdk_keyval_to_unicode)(plain));
            if new.modifiers & CONTROL != 0 && (0x40..0x80).contains(&character) {
                character &= 0x1f;
            }
            new.character = character;
        }
    }
    send(new);
    1
}

/// The virtual key codes of macOS for Linux's (`linux/input-event-codes.h`).
/// GDK's are higher by 8, as in X11. The numbers on the right are facts that
/// SDL's `scancodes_darwin.h` documents.
#[rustfmt::skip]
const KEYS_OF_MAC: &[(u8, u8)] = &[
    (1, 53), (2, 18), (3, 19), (4, 20), (5, 21), (6, 23), (7, 22), (8, 26), (9, 28), (10, 25), (11, 29),
    (12, 27), (13, 24), (14, 51), (15, 48), (16, 12), (17, 13), (18, 14), (19, 15), (20, 17), (21, 16),
    (22, 32), (23, 34), (24, 31), (25, 35), (26, 33), (27, 30), (28, 36), (29, 59), (30, 0), (31, 1),
    (32, 2), (33, 3), (34, 5), (35, 4), (36, 38), (37, 40), (38, 37), (39, 41), (40, 39), (41, 50),
    (42, 56), (43, 42), (44, 6), (45, 7), (46, 8), (47, 9), (48, 11), (49, 45), (50, 46), (51, 43),
    (52, 47), (53, 44), (54, 60), (55, 67), (56, 58), (57, 49), (58, 57), (59, 122), (60, 120), (61, 99),
    (62, 118), (63, 96), (64, 97), (65, 98), (66, 100), (67, 101), (68, 109), (69, 71), (70, 107), (71, 89),
    (72, 91), (73, 92), (74, 78), (75, 86), (76, 87), (77, 88), (78, 69), (79, 83), (80, 84), (81, 85),
    (82, 82), (83, 65), (86, 10), (87, 103), (88, 111), (96, 76), (97, 62), (98, 75), (99, 105), (100, 61),
    (102, 115), (103, 126), (104, 116), (105, 123), (106, 124), (107, 119), (108, 125), (109, 121), (110, 114),
    (111, 117), (117, 81), (119, 113), (125, 55), (126, 54), (127, 110), (183, 105), (184, 107), (185, 113),
    (186, 106), (187, 64), (188, 79), (189, 80), (190, 90),
];
/// GDK's code for a key of macOS.
pub(crate) fn gdk_key(key: u64) -> Option<c_uint> {
    let known = KEYS_OF_MAC.iter().find(|(_, mac)| u64::from(*mac) == key);
    known.map(|(linux, _)| u32::from(*linux) + 8)
}
/// No key of macOS.
const UNKNOWN_KEY: u64 = 0xff;

fn mac_key(code: c_uint) -> u64 {
    let known = KEYS_OF_MAC
        .iter()
        .find(|(linux, _)| u32::from(*linux) + 8 == code);
    known.map_or(UNKNOWN_KEY, |(_, mac)| u64::from(*mac))
}

fn modifier_key(key: u64) -> Option<u64> {
    Some(match key {
        54 | 55 => COMMAND,
        56 | 60 => SHIFT,
        57 => CAPS_LOCK,
        58 | 61 => OPTION,
        59 | 62 => CONTROL,
        _ => return None,
    })
}

/// The character and extra flags of a key that types nothing on Linux, or
/// something else. Apple has private characters for these, NSUpArrowFunctionKey
/// and so on.
fn special_key(key: u64) -> Option<(u64, u64)> {
    let function = |number: u64| Some((0xf704 + number - 1, FUNCTION));
    match key {
        36 => Some((0x0d, 0)),
        76 => Some((0x03, NUMERIC_PAD)),
        48 => Some((0x09, 0)),
        51 => Some((0x7f, 0)),
        53 => Some((0x1b, 0)),
        126 => Some((0xf700, NUMERIC_PAD | FUNCTION)),
        125 => Some((0xf701, NUMERIC_PAD | FUNCTION)),
        123 => Some((0xf702, NUMERIC_PAD | FUNCTION)),
        124 => Some((0xf703, NUMERIC_PAD | FUNCTION)),
        122 => function(1),
        120 => function(2),
        99 => function(3),
        118 => function(4),
        96 => function(5),
        97 => function(6),
        98 => function(7),
        100 => function(8),
        101 => function(9),
        109 => function(10),
        103 => function(11),
        111 => function(12),
        105 => function(13),
        107 => function(14),
        113 => function(15),
        114 => Some((0xf727, FUNCTION)),
        117 => Some((0xf728, FUNCTION)),
        115 => Some((0xf729, FUNCTION)),
        119 => Some((0xf72b, FUNCTION)),
        116 => Some((0xf72c, FUNCTION)),
        121 => Some((0xf72d, FUNCTION)),
        _ => None,
    }
}

// ---- What the guest calls ----

unsafe extern "C" fn window_start(name: *const c_char) -> u64 {
    // SAFETY: the bridge passes a C string or NULL.
    let name = match name.is_null() {
        true => c"idunn".to_owned(),
        false => unsafe { CStr::from_ptr(name) }.to_owned(),
    };
    SHARED.get_or_init(|| start(name)).is_some().into()
}

extern "C" fn window_events() -> i64 {
    shared().map_or(-1, |shared| shared.has_events.as_raw_fd().into())
}

unsafe extern "C" fn window_next_event(event: *mut Event) -> u64 {
    let Some(shared) = shared() else { return 0 };
    let mut events = lock(&shared.events);
    let next = events.pop_front();
    if events.is_empty() {
        let _ = (&shared.has_events).read(&mut [0; 8]);
    }
    if let (Some(next), false) = (next, event.is_null()) {
        // SAFETY: the bridge passes room for an event.
        unsafe { event.write(next) };
    }
    next.is_some().into()
}

unsafe extern "C" fn window_screens(screens: *mut Screen, room: u64) -> u64 {
    let found = now(|| {
        let gtk = gtk();
        let mut found = Vec::new();
        // SAFETY: this is GTK's thread, and the list holds monitors.
        unsafe {
            let monitors = (gtk.gdk_display_get_monitors)((gtk.gdk_display_get_default)());
            for index in 0.. {
                let monitor = (gtk.g_list_model_get_item)(monitors, index);
                if monitor.is_null() {
                    break;
                }
                let mut place = Rectangle::default();
                (gtk.gdk_monitor_get_geometry)(monitor, &mut place);
                found.push(Screen {
                    x: place.x.into(),
                    y: place.y.into(),
                    width: place.width.into(),
                    height: place.height.into(),
                    scale: (gtk.gdk_monitor_get_scale_factor)(monitor).into(),
                    refresh_rate: f64::from((gtk.gdk_monitor_get_refresh_rate)(monitor)) / 1000.0,
                });
                (gtk.g_object_unref)(monitor);
            }
        }
        found
    });
    let found = found.unwrap_or_default();
    for (index, screen) in found.iter().enumerate().take(room as usize) {
        // SAFETY: the bridge passes room for this many.
        unsafe { screens.add(index).write(*screen) };
    }
    found.len() as u64
}

unsafe extern "C" fn window_create(
    id: u64,
    title: *const c_char,
    width: u64,
    height: u64,
    style: u64,
) -> u64 {
    let (Some(shared), Ok(pace)) = (shared(), Pace::new()) else {
        return 0;
    };
    let pace = Arc::new(pace);
    lock(&shared.paces).insert(id, pace.clone());
    let size = (
        width.clamp(1, 1 << 15) as c_int,
        height.clamp(1, 1 << 15) as c_int,
    );
    // SAFETY: the bridge passes a C string or NULL.
    let title = match title.is_null() {
        true => CString::default(),
        false => unsafe { CStr::from_ptr(title) }.to_owned(),
    };
    later(move || create_window(id, &title, size, style, pace));
    1
}

fn create_window(id: u64, title: &CStr, size: (c_int, c_int), style: u64, pace: Arc<Pace>) {
    let gtk = gtk();
    // SAFETY: this is GTK's thread, and the objects are of the right classes.
    // The window keeps its children.
    unsafe {
        let window = (gtk.gtk_window_new)();
        let header = (gtk.gtk_header_bar_new)();
        let icon = (gtk.gtk_image_new)();
        let overlay = (gtk.gtk_overlay_new)();
        let area = (gtk.gtk_drawing_area_new)();
        let picture = (gtk.gtk_picture_new)();
        (gtk.gtk_window_set_title)(window, title.as_ptr());
        (gtk.gtk_window_set_titlebar)(window, header);
        (gtk.gtk_image_set_pixel_size)(icon, ICON_SIZE);
        (gtk.gtk_header_bar_pack_start)(header, icon);
        (gtk.gtk_window_set_child)(window, overlay);
        (gtk.gtk_overlay_set_child)(overlay, area);
        (gtk.gtk_overlay_add_overlay)(overlay, picture);
        (gtk.gtk_picture_set_content_fit)(picture, FIT_FILL);
        (gtk.gtk_widget_set_can_target)(picture, 0);
        (gtk.gtk_widget_set_focusable)(area, 1);

        let mouse = (gtk.gtk_event_controller_legacy_new)();
        connect(mouse, c"event", on_mouse as *const c_void, id);
        (gtk.gtk_widget_add_controller)(area, mouse);
        let keys = (gtk.gtk_event_controller_legacy_new)();
        (gtk.gtk_event_controller_set_propagation_phase)(keys, PHASE_CAPTURE);
        connect(keys, c"event", on_key as *const c_void, id);
        (gtk.gtk_widget_add_controller)(window, keys);
        connect(area, c"realize", on_realize as *const c_void, id);
        connect(area, c"resize", on_resize as *const c_void, id);
        connect(area, c"notify::scale-factor", on_scale as *const c_void, id);
        connect(window, c"close-request", on_close as *const c_void, id);
        connect(window, c"notify::is-active", on_active as *const c_void, id);
        connect(
            window,
            c"notify::fullscreened",
            on_state as *const c_void,
            id,
        );
        connect(window, c"notify::maximized", on_state as *const c_void, id);

        let new = Window {
            window,
            header,
            icon,
            area,
            picture,
            style,
            wanted: None,
            undrawn: 0,
            pace,
            mouse: (0.0, 0.0),
            modifiers: 0,
            buttons: HashSet::new(),
            last_click: (0, 0, 0.0, 0.0, 0),
        };
        WINDOWS.with_borrow_mut(|windows| windows.insert(id, new));
        show_icon(id);
        set_style(id, style);
        set_size(id, size);
        (gtk.gtk_widget_grab_focus)(area);
    }
}

/// The buttons and borders that a style mask stands for.
fn set_style(id: u64, style: u64) {
    let Some((window, header)) = with(id, |window| {
        window.style = style;
        (window.window, window.header)
    }) else {
        return;
    };
    let mut buttons = Vec::new();
    for (flag, name) in [
        (MINIATURIZABLE, "minimize"),
        (RESIZABLE, "maximize"),
        (CLOSABLE, "close"),
    ] {
        if style & flag != 0 {
            buttons.push(name);
        }
    }
    let layout = CString::new(format!(":{}", buttons.join(","))).expect("no NUL");
    let gtk = gtk();
    // SAFETY: the window exists, and this is GTK's thread.
    unsafe {
        (gtk.gtk_header_bar_set_decoration_layout)(header, layout.as_ptr());
        (gtk.gtk_window_set_decorated)(window, (style & TITLED != 0).into());
        (gtk.gtk_window_set_resizable)(window, (style & RESIZABLE != 0).into());
    }
}

/// Give the area a size. GTK's default size includes the header bar.
fn set_size(id: u64, (width, height): (c_int, c_int)) {
    let Some((window, header, area, style)) = with(id, |window| {
        (window.window, window.header, window.area, window.style)
    }) else {
        return;
    };
    let gtk = gtk();
    let (mut least, mut natural) = (0, 0);
    let none = ptr::null_mut();
    // SAFETY: the window exists, and this is GTK's thread.
    unsafe {
        if style & TITLED != 0 {
            (gtk.gtk_widget_measure)(header, VERTICAL, -1, &mut least, &mut natural, none, none);
        }
        let wanted = Wanted {
            area: (width, height),
            window: (width, height + natural),
        };
        with(id, |window| window.wanted = Some(wanted));
        (gtk.gtk_window_set_default_size)(window, wanted.window.0, wanted.window.1);
        // A window with a fixed size takes that of its content.
        let request = if style & RESIZABLE == 0 {
            (width, height)
        } else {
            (-1, -1)
        };
        (gtk.gtk_widget_set_size_request)(area, request.0, request.1);
        // Nothing will tell about a size that it already has.
        let current = (
            (gtk.gtk_widget_get_width)(area),
            (gtk.gtk_widget_get_height)(area),
        );
        if current == (width, height) {
            with(id, |window| window.wanted = None);
        }
    }
}

unsafe extern "C" fn window_title(id: u64, title: *const c_char) -> u64 {
    if !title.is_null() {
        // SAFETY: the bridge passes a C string.
        let title = unsafe { CStr::from_ptr(title) }.to_owned();
        later(move || {
            if let Some(window) = with(id, |window| window.window) {
                // SAFETY: the window exists, and this is GTK's thread.
                unsafe { (gtk().gtk_window_set_title)(window, title.as_ptr()) };
            }
        });
    }
    0
}

unsafe extern "C" fn window_icon(pixels: *const c_void, side: u64, bytes: u64) -> u64 {
    const LARGEST: u64 = 512;
    if !pixels.is_null() && (!(1..=LARGEST).contains(&side) || bytes != 4 * side * side) {
        return 0;
    }
    if shared().is_none() {
        return 0;
    }
    struct Bytes(Object);
    // SAFETY: GBytes may go to another thread.
    unsafe impl Send for Bytes {}
    let bytes = (!pixels.is_null()).then(|| {
        // SAFETY: the bridge passes this many bytes, which are copied.
        Bytes(unsafe { (gtk().g_bytes_new)(pixels, bytes as usize) })
    });
    later(move || {
        let gtk = gtk();
        let old = if let Some(Bytes(bytes)) = { bytes } {
            let format = FORMAT_BGRA_PREMULTIPLIED;
            // SAFETY: the bytes are enough for the size, and the texture keeps them.
            let texture = unsafe {
                let row = 4 * side as usize;
                let side = side as c_int;
                let texture = (gtk.gdk_memory_texture_new)(side, side, format, bytes, row);
                (gtk.g_bytes_unref)(bytes);
                texture
            };
            let old = ICONS.with_borrow_mut(|icons| icons.insert(side, texture));
            old.into_iter().collect()
        } else {
            ICONS.take().into_values().collect::<Vec<_>>()
        };
        let ids = WINDOWS.with_borrow(|windows| windows.keys().copied().collect::<Vec<_>>());
        ids.into_iter().for_each(show_icon);
        for texture in old {
            // SAFETY: this is GTK's thread, and nothing here uses the texture any more.
            unsafe { (gtk.g_object_unref)(texture) };
        }
    });
    1
}

unsafe extern "C" fn window_cursor(
    id: u64,
    name: *const c_char,
    pixels: *const c_void,
    bytes: u64,
    size: u64,
    hotspot: u64,
) -> u64 {
    const LARGEST: u64 = 256;
    if name.is_null() || shared().is_none() {
        return 0;
    }
    // SAFETY: the bridge passes a C string.
    let name = unsafe { CStr::from_ptr(name) }.to_owned();
    let (width, height) = (size & 0xffff_ffff, size >> 32);
    let is_picture = !pixels.is_null()
        && (1..=LARGEST).contains(&width)
        && (1..=LARGEST).contains(&height)
        && bytes == 4 * width * height;
    // SAFETY: the bridge passes this many bytes.
    let picture = is_picture.then(|| unsafe {
        std::slice::from_raw_parts(pixels.cast::<u8>(), bytes as usize).to_vec()
    });
    later(move || {
        let Some(area) = with(id, |window| window.area) else {
            return;
        };
        let gtk = gtk();
        // SAFETY: the area exists, and this is GTK's thread. The area keeps the cursor, which
        // keeps the texture, which keeps the bytes.
        unsafe {
            let Some(picture) = picture else {
                (gtk.gtk_widget_set_cursor_from_name)(area, name.as_ptr());
                return;
            };
            let bytes = (gtk.g_bytes_new)(picture.as_ptr().cast(), picture.len());
            let (width, height) = (width as c_int, height as c_int);
            let row = 4 * width as usize;
            let format = FORMAT_BGRA_PREMULTIPLIED;
            let texture = (gtk.gdk_memory_texture_new)(width, height, format, bytes, row);
            (gtk.g_bytes_unref)(bytes);
            // It must be in the picture.
            let x = (hotspot as c_int).clamp(0, width - 1);
            let y = ((hotspot >> 32) as c_int).clamp(0, height - 1);
            let cursor = (gtk.gdk_cursor_new_from_texture)(texture, x, y, ptr::null_mut());
            (gtk.g_object_unref)(texture);
            (gtk.gtk_widget_set_cursor)(area, cursor);
            (gtk.g_object_unref)(cursor);
        }
    });
    1
}

/// Give a window the icon: the smallest in its titlebar, and all to the desktop.
fn show_icon(id: u64) {
    let Some((window, icon)) = with(id, |window| (window.window, window.icon)) else {
        return;
    };
    let textures = ICONS.with_borrow(|icons| icons.values().copied().collect::<Vec<_>>());
    let gtk = gtk();
    // SAFETY: the window exists, and this is GTK's thread. The surface keeps what it needs of
    // the list.
    unsafe {
        let smallest = textures.first().copied().unwrap_or(ptr::null_mut());
        (gtk.gtk_image_set_from_paintable)(icon, smallest);
        (gtk.gtk_widget_set_visible)(icon, (!smallest.is_null()).into());
        let surface = (gtk.gtk_native_get_surface)(window);
        if !surface.is_null() {
            let list = textures.iter().fold(ptr::null_mut(), |list, texture| {
                (gtk.g_list_append)(list, *texture)
            });
            (gtk.gdk_toplevel_set_icon_list)(surface, list);
            (gtk.g_list_free)(list);
        }
    }
}

/// `what` is one of `enum host_setting` in `Source/Frameworks/AppKit/HostWindow.h`.
extern "C" fn window_set(id: u64, what: u64, first: u64, second: u64) -> u64 {
    later(move || {
        let gtk = gtk();
        let Some((window, area)) = with(id, |window| (window.window, window.area)) else {
            return;
        };
        // SAFETY: the window exists, and this is GTK's thread.
        unsafe {
            match (what, first != 0) {
                (0, _) => {
                    let part = |value: u64| value.clamp(1, 1 << 15) as c_int;
                    set_size(id, (part(first), part(second)));
                }
                (1, true) => (gtk.gtk_window_present)(window),
                (1, false) => {
                    // It does not draw what it has got any more.
                    with(id, |window| {
                        window.undrawn = 0;
                        window.pace.change(|_| 0);
                    });
                    (gtk.gtk_widget_set_visible)(window, 0);
                }
                (2, _) => set_style(id, first),
                (3, true) => (gtk.gtk_window_fullscreen)(window),
                (3, false) => (gtk.gtk_window_unfullscreen)(window),
                (4, true) => (gtk.gtk_window_maximize)(window),
                (4, false) => (gtk.gtk_window_unmaximize)(window),
                (5, true) => (gtk.gtk_window_minimize)(window),
                (5, false) => (gtk.gtk_window_unminimize)(window),
                (6, _) => {
                    if HOLD.with_borrow(|hold| hold.as_ref().is_some_and(|(held, _)| *held == id)) {
                        drop(HOLD.take());
                    }
                    WINDOWS.with_borrow_mut(|windows| windows.remove(&id));
                    (gtk.gtk_window_destroy)(window);
                }
                (7, hides) => {
                    let name = if hides { c"none" } else { c"default" };
                    (gtk.gtk_widget_set_cursor_from_name)(area, name.as_ptr());
                }
                _ => {}
            }
        }
    });
    if let (6, Some(shared)) = (what, shared())
        && let Some(pace) = lock(&shared.paces).remove(&id)
    {
        // Nobody has to wait for it now.
        pace.change(|_| 0);
    }
    0
}

/// How many pixels a unit of the area has.
extern "C" fn window_scale(id: u64) -> u64 {
    now(move || {
        let area = with(id, |window| window.area)?;
        // SAFETY: the area exists, and this is GTK's thread.
        Some(unsafe { (gtk().gtk_widget_get_scale_factor)(area) } as u64)
    })
    .flatten()
    .unwrap_or(1)
}

/// Show rows of four bytes for each pixel: blue, green, red and alpha.
/// `size` has the width in its lower half and the height in its upper one.
unsafe extern "C" fn window_picture(
    id: u64,
    pixels: *const c_void,
    size: u64,
    row_bytes: u64,
    is_opaque: u64,
    bytes: u64,
) -> u64 {
    let (width, height) = (size & 0xffff_ffff, size >> 32);
    let limit = 0..=1 << 15;
    if pixels.is_null()
        || width == 0
        || height == 0
        || !limit.contains(&width)
        || !limit.contains(&height)
        || row_bytes < 4 * width
        || row_bytes
            .checked_mul(height)
            .is_none_or(|needed| needed > bytes)
        || shared().is_none()
    {
        return 0;
    }
    struct Bytes(Object);
    // SAFETY: GBytes may go to another thread.
    unsafe impl Send for Bytes {}
    if let Some(pace) = shared().and_then(|shared| lock(&shared.paces).get(&id).cloned()) {
        pace.change(|undrawn| undrawn + 1);
    }
    // SAFETY: the bridge passes this many bytes, which are copied.
    let bytes = Bytes(unsafe { (gtk().g_bytes_new)(pixels, bytes as usize) });
    later(move || {
        let bytes = { bytes }.0;
        let gtk = gtk();
        // SAFETY: this is GTK's thread, and the bytes are enough for the size.
        unsafe {
            let format = match is_opaque != 0 && (gtk.gtk_get_minor_version)() >= 14 {
                true => FORMAT_BGRX,
                false => FORMAT_BGRA_PREMULTIPLIED,
            };
            let (width, height) = (width as c_int, height as c_int);
            let texture =
                (gtk.gdk_memory_texture_new)(width, height, format, bytes, row_bytes as usize);
            (gtk.g_bytes_unref)(bytes);
            show(id, texture);
            if let Some((window, pace)) = with(id, |window| (window.window, window.pace.clone()))
                && pace.shares.load(Ordering::Relaxed) == SHARES_UNKNOWN
            {
                pace.shares.store(sharing_of(window), Ordering::Relaxed);
            }
        }
    });
    1
}

/// Show a texture, and let go of it.
unsafe fn show(id: u64, texture: Object) {
    // SAFETY: this is GTK's thread, and the caller has a texture.
    unsafe {
        if let Some(picture) = with(id, |window| window.picture) {
            (gtk().gtk_picture_set_paintable)(picture, texture);
            with(id, |window| window.undrawn += 1);
        }
        (gtk().g_object_unref)(texture);
    }
}

fn shared_memory() -> Option<&'static SharedMemory> {
    let open = || SharedMemory::open().ok();
    SHARED_MEMORY.get_or_init(open).as_ref()
}

/// GTK can always read shared memory with the processor, which is slow for that of a
/// graphics card. It draws with a card if it takes more than plain rows of pixels.
fn sharing_of(window: Object) -> u64 {
    let Some(memory) = shared_memory() else {
        return SHARES_NOTHING;
    };
    // SAFETY: this is GTK's thread, and the objects are of the right classes.
    unsafe {
        let formats = (memory.gdk_display_get_dmabuf_formats)((gtk().gdk_display_get_default)());
        let takes = |fourcc| (memory.gdk_dmabuf_formats_contains)(formats, fourcc, DRM_LINEAR) != 0;
        if !takes(DRM_ARGB8888) || !takes(DRM_XRGB8888) {
            return SHARES_NOTHING;
        }
        let takes_more = (0..(memory.gdk_dmabuf_formats_get_n_formats)(formats)).any(|index| {
            let (mut fourcc, mut modifier) = (0, 0);
            (memory.gdk_dmabuf_formats_get_format)(formats, index, &mut fourcc, &mut modifier);
            fourcc == DRM_ARGB8888 && modifier != DRM_LINEAR
        });
        let renderer = (memory.gtk_native_get_renderer)(window);
        if renderer.is_null() {
            return SHARES_UNKNOWN;
        }
        let name = CStr::from_ptr((gtk().g_type_name_from_instance)(renderer));
        match takes_more && name != c"GskCairoRenderer" {
            true => SHARES_ALL,
            false => SHARES_MAIN_MEMORY,
        }
    }
}

extern "C" fn window_shares(id: u64) -> u64 {
    let pace = shared().and_then(|shared| lock(&shared.paces).get(&id).cloned());
    let shares = pace.map(|pace| pace.shares.load(Ordering::Relaxed));
    shares
        .filter(|shares| *shares != SHARES_UNKNOWN)
        .unwrap_or(SHARES_NOTHING)
}

/// GTK does not need the memory any more, and neither does its work for the graphics card.
unsafe extern "C" fn on_picture_free(picture: *mut c_void) {
    // SAFETY: it is the one of `window_show`.
    drop(unsafe { Box::from_raw(picture.cast::<SharedPicture>()) });
}

unsafe extern "C" fn window_show(id: u64, texture: u64, is_opaque: u64) -> u64 {
    let pace = shared().and_then(|shared| lock(&shared.paces).get(&id).cloned());
    // SAFETY: the guest's QuartzCore passes the number of its texture.
    let (Some(pace), Some(picture)) = (pace, unsafe { SharedPicture::take(texture) }) else {
        return 0;
    };
    pace.change(|undrawn| undrawn + 1);
    later(move || {
        let Some(memory) = shared_memory() else {
            return;
        };
        let facts = picture.facts;
        let fourcc = match is_opaque != 0 {
            true => DRM_XRGB8888,
            false => facts.fourcc,
        };
        // SAFETY: this is GTK's thread, and the picture has these facts. It stays until
        // GTK calls `on_picture_free`, which it does not do after an error.
        unsafe {
            let builder = (memory.gdk_dmabuf_texture_builder_new)();
            (memory.gdk_dmabuf_texture_builder_set_display)(
                builder,
                (gtk().gdk_display_get_default)(),
            );
            (memory.gdk_dmabuf_texture_builder_set_width)(builder, facts.width);
            (memory.gdk_dmabuf_texture_builder_set_height)(builder, facts.height);
            (memory.gdk_dmabuf_texture_builder_set_fourcc)(builder, fourcc);
            (memory.gdk_dmabuf_texture_builder_set_modifier)(builder, facts.modifier);
            (memory.gdk_dmabuf_texture_builder_set_premultiplied)(builder, 1);
            (memory.gdk_dmabuf_texture_builder_set_n_planes)(builder, 1);
            (memory.gdk_dmabuf_texture_builder_set_fd)(builder, 0, facts.file);
            (memory.gdk_dmabuf_texture_builder_set_offset)(builder, 0, facts.offset);
            (memory.gdk_dmabuf_texture_builder_set_stride)(builder, 0, facts.row_bytes);
            let data = Box::into_raw(Box::new(picture));
            let mut error = ptr::null_mut();
            let texture = (memory.gdk_dmabuf_texture_builder_build)(
                builder,
                on_picture_free as *const c_void,
                data.cast(),
                &mut error,
            );
            (gtk().g_object_unref)(builder);
            if texture.is_null() {
                // The next pictures are copied again.
                (memory.g_error_free)(error);
                drop(Box::from_raw(data));
                pace.shares.store(SHARES_NOTHING, Ordering::Relaxed);
                pace.change(|undrawn| undrawn.saturating_sub(1));
            } else {
                show(id, texture);
            }
        }
    });
    1
}

extern "C" fn window_ready(id: u64) -> i64 {
    let pace = shared().and_then(|shared| lock(&shared.paces).get(&id).cloned());
    pace.map_or(-1, |pace| pace.is_ready.as_raw_fd().into())
}

extern "C" fn window_beep() -> u64 {
    // SAFETY: this is GTK's thread then.
    later(|| unsafe { (gtk().gdk_display_beep)((gtk().gdk_display_get_default)()) });
    0
}

// ---- The clipboard ----

/// How often it changed.
static CLIPBOARD_CHANGES: AtomicU64 = AtomicU64::new(0);
/// What the program asked for last.
static PASTED: Mutex<Vec<u8>> = Mutex::new(Vec::new());

extern "C" fn on_clipboard(_clipboard: Object, _data: *mut c_void) {
    CLIPBOARD_CHANGES.fetch_add(1, Ordering::Relaxed);
}

/// The clipboard of the display, on GTK's thread.
unsafe fn clipboard() -> Object {
    // SAFETY: GTK has started, so there is a display.
    unsafe { (gtk().gdk_display_get_clipboard)((gtk().gdk_display_get_default)()) }
}

unsafe extern "C" fn window_copy(text: *const c_char) -> u64 {
    if text.is_null() {
        return 0;
    }
    // SAFETY: the bridge passes a C string.
    let text = unsafe { CStr::from_ptr(text) }.to_owned();
    // It waits, so that the count that follows has this change.
    // SAFETY: this is GTK's thread then.
    now(move || unsafe { (gtk().gdk_clipboard_set_text)(clipboard(), text.as_ptr()) });
    1
}

/// Read the text of the clipboard, or copy what the last call without a target read.
unsafe extern "C" fn window_paste(target: *mut u8, room: u64) -> u64 {
    /// Another program gives it, and may never do so.
    const LONGEST: Duration = Duration::from_secs(1);
    if !target.is_null() {
        let text = lock(&PASTED);
        let size = text.len().min(room as usize);
        // SAFETY: the bridge passes `room` bytes.
        unsafe { ptr::copy_nonoverlapping(text.as_ptr(), target, size) };
        return size as u64;
    }
    if shared().is_none() {
        return 0;
    }
    let (send, receive) = mpsc::channel::<Vec<u8>>();
    later(move || {
        let data = Box::into_raw(Box::new(send)).cast();
        let callback = on_text as *const c_void;
        // SAFETY: this is GTK's thread, and the callback takes the data once.
        unsafe {
            (gtk().gdk_clipboard_read_text_async)(clipboard(), ptr::null_mut(), callback, data)
        };
    });
    let text = receive.recv_timeout(LONGEST).unwrap_or_default();
    let size = text.len() as u64;
    *lock(&PASTED) = text;
    size
}

unsafe extern "C" fn on_text(clipboard: Object, result: Object, data: *mut c_void) {
    // SAFETY: `window_paste` made the data for this one call, and GTK gives a C string that
    // is ours, or null for anything but text.
    unsafe {
        let send = Box::from_raw(data.cast::<mpsc::Sender<Vec<u8>>>());
        let text = (gtk().gdk_clipboard_read_text_finish)(clipboard, result, ptr::null_mut());
        if !text.is_null() {
            let _ = send.send(CStr::from_ptr(text).to_bytes().to_vec());
            (gtk().g_free)(text.cast());
        }
    }
}

extern "C" fn window_clipboard_count() -> u64 {
    CLIPBOARD_CHANGES.load(Ordering::Relaxed)
}

// ---- Dialogs ----

/// The number of a dialog and that of a button in it, as the data of a signal.
const BUTTON_BITS: u32 = 8;

unsafe extern "C" fn on_answer(_button: Object, data: u64) {
    let (id, button) = (data >> BUTTON_BITS, data & ((1 << BUTTON_BITS) - 1));
    let Some(window) = DIALOGS.with_borrow_mut(|dialogs| dialogs.remove(&id)) else {
        return;
    };
    // SAFETY: the dialog was still there, and this is GTK's thread.
    unsafe { (gtk().gtk_window_destroy)(window) };
    send(Event {
        button,
        ..simple(ANSWERED, id)
    });
}

/// The answer to closing a dialog is the button that was named for it.
unsafe extern "C" fn on_dismiss(dialog: Object, data: u64) -> c_int {
    // SAFETY: the same data as for a button.
    unsafe { on_answer(dialog, data) };
    1
}

/// Ask something over a window, or alone if there is none with this number. `buttons` has
/// one name in each line, and `cancel` is the button for closing the dialog.
unsafe extern "C" fn window_alert(
    id: u64,
    parent: u64,
    title: *const c_char,
    message: *const c_char,
    buttons: *const c_char,
    cancel: u64,
) -> u64 {
    // SAFETY: the bridge passes C strings, or null.
    let text = |text: *const c_char| match unsafe { text.as_ref() } {
        // SAFETY: as above.
        Some(text) => unsafe { CStr::from_ptr(text) }.to_owned(),
        None => CString::default(),
    };
    let (title, message, buttons) = (text(title), text(message), text(buttons));
    later(move || create_dialog(id, parent, [title, message], &buttons, cancel));
    1
}

fn create_dialog(id: u64, parent: u64, texts: [CString; 2], buttons: &CStr, cancel: u64) {
    const SPACE: c_int = 12;
    let gtk = gtk();
    let parent = with(parent, |window| window.window);
    // SAFETY: this is GTK's thread, and the objects are of the right classes.
    unsafe {
        let window = (gtk.gtk_window_new)();
        let content = (gtk.gtk_box_new)(VERTICAL, SPACE);
        (gtk.gtk_widget_set_margin_top)(content, SPACE);
        (gtk.gtk_widget_set_margin_bottom)(content, SPACE);
        (gtk.gtk_widget_set_margin_start)(content, SPACE);
        (gtk.gtk_widget_set_margin_end)(content, SPACE);
        (gtk.gtk_window_set_title)(window, texts[0].as_ptr());
        for text in texts.iter().filter(|text| !text.is_empty()) {
            let label = (gtk.gtk_label_new)(text.as_ptr());
            (gtk.gtk_label_set_wrap)(label, 1);
            (gtk.gtk_label_set_max_width_chars)(label, 60);
            (gtk.gtk_box_append)(content, label);
        }
        for (index, name) in (0u64..).zip(buttons.to_bytes().split(|byte| *byte == b'\n')) {
            let name = CString::new(name).expect("a part of a C string");
            let button = (gtk.gtk_button_new_with_label)(name.as_ptr());
            let data = id << BUTTON_BITS | index;
            connect(button, c"clicked", on_answer as *const c_void, data);
            (gtk.gtk_box_append)(content, button);
        }
        let data = id << BUTTON_BITS | cancel;
        connect(window, c"close-request", on_dismiss as *const c_void, data);
        (gtk.gtk_window_set_child)(window, content);
        (gtk.gtk_window_set_resizable)(window, 0);
        if let Some(parent) = parent {
            (gtk.gtk_window_set_transient_for)(window, parent);
            (gtk.gtk_window_set_modal)(window, 1);
        }
        DIALOGS.with_borrow_mut(|dialogs| dialogs.insert(id, window));
        (gtk.gtk_window_present)(window);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_have_one_code_each() {
        let linux: HashSet<u8> = KEYS_OF_MAC.iter().map(|(linux, _)| *linux).collect();
        assert_eq!(linux.len(), KEYS_OF_MAC.len());
        assert_eq!(mac_key(30 + 8), 0); // A
        assert_eq!(mac_key(103 + 8), 126); // up
        assert_eq!(mac_key(0), UNKNOWN_KEY);
    }
}
