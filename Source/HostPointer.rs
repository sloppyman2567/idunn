//! Holds the pointer in place while the mouse still tells how far it moves, for games that turn
//! a camera with it. GTK 4 has nothing for this, so it goes to the desktop below GTK.
//!
//! On Wayland this is `pointer-constraints-unstable-v1` and `relative-pointer-unstable-v1`, whose
//! requests, events and signatures below are those of wayland-protocols. X11 has no such thing: the
//! pointer goes back to its place after every movement.
//!
//! Everything here belongs to GTK's thread.

use std::cell::Cell;
use std::ffi::{CStr, c_char, c_int, c_uint, c_ulong, c_void};
use std::ptr;
use std::rc::Rc;
use std::sync::OnceLock;

use crate::host_library::{BridgeError, HostLibrary};
use crate::host_window::{GTK_LIBRARY, Object, host_functions};

const WAYLAND: (&str, &CStr) = ("Wayland", c"libwayland-client.so.0");
const X11: (&str, &CStr) = ("X11", c"libX11.so.6");

// GTK can be built without one of them.
host_functions! { GdkWayland in GTK_LIBRARY:
    gdk_wayland_device_get_wl_pointer(Object) -> Object;
    gdk_wayland_display_get_wl_display(Object) -> Object;
    gdk_wayland_surface_get_wl_surface(Object) -> Object;
}
host_functions! { GdkX11 in GTK_LIBRARY:
    gdk_x11_display_get_xdisplay(Object) -> Object;
    gdk_x11_surface_get_xid(Object) -> c_ulong;
}
host_functions! { Xlib in X11:
    XFlush(Object) -> c_int;
    XQueryPointer(Object, c_ulong, *mut c_ulong, *mut c_ulong, *mut c_int, *mut c_int, *mut c_int, *mut c_int, *mut c_uint) -> c_int;
    XWarpPointer(Object, c_ulong, c_ulong, c_int, c_int, c_uint, c_uint, c_int, c_int) -> c_int;
}
host_functions! { WaylandClient in WAYLAND:
    wl_display_create_queue(Object) -> Object;
    wl_display_roundtrip_queue(Object, Object) -> c_int;
    wl_event_queue_destroy(Object);
    wl_proxy_add_listener(Object, *const *const c_void, *mut c_void) -> c_int;
    wl_proxy_create_wrapper(Object) -> Object;
    wl_proxy_destroy(Object);
    wl_proxy_marshal_array(Object, u32, *mut Argument);
    wl_proxy_marshal_array_constructor_versioned(Object, u32, *mut Argument, *const Interface, u32) -> Object;
    wl_proxy_set_queue(Object, Object);
    wl_proxy_wrapper_destroy(Object);
    // A variable, which is only used by its address.
    wl_registry_interface();
}

/// `union wl_argument`.
#[repr(C)]
#[derive(Clone, Copy)]
union Argument {
    number: u32,
    fixed: i32,
    text: *const c_char,
    object: Object,
}
const NEW: Argument = Argument {
    object: ptr::null_mut(),
};

/// `struct wl_message`.
#[repr(C)]
struct Message {
    name: *const c_char,
    signature: *const c_char,
    types: *const *const Interface,
}
/// `struct wl_interface`.
#[repr(C)]
struct Interface {
    name: *const c_char,
    version: c_int,
    method_count: c_int,
    methods: *const Message,
    event_count: c_int,
    events: *const Message,
}
// SAFETY: they never change.
unsafe impl Sync for Interface {}
struct Types([*const Interface; 6]);
// SAFETY: as above.
unsafe impl Sync for Types {}
/// No argument says what kind of object it is, which is allowed.
static ANY: Types = Types([ptr::null(); 6]);

const fn message(name: &'static CStr, signature: &'static CStr) -> Message {
    Message {
        name: name.as_ptr(),
        signature: signature.as_ptr(),
        types: ANY.0.as_ptr(),
    }
}
macro_rules! interface {
    ($id:ident, $name:expr, [$($methods:expr),*], [$($events:expr),*]) => {
        static $id: Interface = {
            const METHODS: &[Message] = &[$($methods),*];
            const EVENTS: &[Message] = &[$($events),*];
            Interface {
                name: $name.as_ptr(),
                version: 1,
                method_count: METHODS.len() as c_int,
                methods: METHODS.as_ptr(),
                event_count: EVENTS.len() as c_int,
                events: EVENTS.as_ptr(),
            }
        };
    };
}
interface!(
    CONSTRAINTS,
    c"zwp_pointer_constraints_v1",
    [
        message(c"destroy", c""),
        message(c"lock_pointer", c"noo?ou"),
        message(c"confine_pointer", c"noo?ou")
    ],
    []
);
interface!(
    LOCKED_POINTER,
    c"zwp_locked_pointer_v1",
    [
        message(c"destroy", c""),
        message(c"set_cursor_position_hint", c"ff"),
        message(c"set_region", c"?o")
    ],
    [message(c"locked", c""), message(c"unlocked", c"")]
);
interface!(
    RELATIVE_POINTERS,
    c"zwp_relative_pointer_manager_v1",
    [
        message(c"destroy", c""),
        message(c"get_relative_pointer", c"no")
    ],
    []
);
interface!(
    RELATIVE_POINTER,
    c"zwp_relative_pointer_v1",
    [message(c"destroy", c"")],
    [message(c"relative_motion", c"uuffff")]
);

// The numbers of requests are their places in the interfaces.
const DISPLAY_GET_REGISTRY: u32 = 1;
const REGISTRY_BIND: u32 = 0;
const DESTROY: u32 = 0;
const LOCK_POINTER: u32 = 1;
const SET_CURSOR_POSITION_HINT: u32 = 1;
const GET_RELATIVE_POINTER: u32 = 1;
const PERSISTENT: u32 = 2;

fn optional<T>(
    cell: &'static OnceLock<Option<T>>,
    open: fn() -> Result<T, BridgeError>,
) -> Option<&'static T> {
    cell.get_or_init(|| open().ok()).as_ref()
}
fn gdk_wayland() -> Option<&'static GdkWayland> {
    static FUNCTIONS: OnceLock<Option<GdkWayland>> = OnceLock::new();
    optional(&FUNCTIONS, GdkWayland::open)
}
fn wayland() -> Option<&'static WaylandClient> {
    static FUNCTIONS: OnceLock<Option<WaylandClient>> = OnceLock::new();
    optional(&FUNCTIONS, WaylandClient::open)
}
fn gdk_x11() -> Option<&'static GdkX11> {
    static FUNCTIONS: OnceLock<Option<GdkX11>> = OnceLock::new();
    optional(&FUNCTIONS, GdkX11::open)
}
fn xlib() -> Option<&'static Xlib> {
    static FUNCTIONS: OnceLock<Option<Xlib>> = OnceLock::new();
    optional(&FUNCTIONS, Xlib::open)
}

/// Told how far the mouse moved, right and down, and when, in seconds.
pub type Moved = fn(f64, f64, f64);

/// The pointer stays where it is until this is dropped.
pub enum Hold {
    Wayland(WaylandHold),
    X11(X11Hold),
}

impl Hold {
    /// `display`, `surface` and `device` are GDK's, and `place` is in the surface. `None` if the
    /// desktop cannot do it.
    pub fn new(
        is_wayland: bool,
        display: Object,
        surface: Object,
        device: Object,
        place: (f64, f64),
        scale: f64,
        moved: Moved,
    ) -> Option<Self> {
        if is_wayland {
            WaylandHold::new(display, surface, device, moved).map(Self::Wayland)
        } else {
            X11Hold::new(display, surface, place, scale).map(Self::X11)
        }
    }

    /// GDK says that the pointer moved. How far the mouse did, or `None` if the event is an
    /// ordinary one, because the pointer is not held yet.
    pub fn step(&self) -> Option<(f64, f64)> {
        match self {
            // While it is held, there are no such events.
            Self::Wayland(_) => None,
            Self::X11(hold) => Some(hold.step()),
        }
    }

    /// Hold it at another place. On Wayland it only shows there afterwards.
    pub fn put(&mut self, place: (f64, f64)) {
        match self {
            Self::Wayland(hold) => hold.hint(place),
            Self::X11(hold) => {
                hold.home = hold.window.pixel(place);
                hold.window.put(hold.x11, hold.home);
            }
        }
    }
}

/// Put the pointer somewhere without holding it, which only X11 allows.
pub fn put(display: Object, surface: Object, place: (f64, f64), scale: f64) -> bool {
    let Some((x11, window)) = X11Window::new(display, surface, scale) else {
        return false;
    };
    window.put(x11, window.pixel(place));
    true
}

// ---- Wayland ----

struct WaylandState {
    is_locked: Cell<bool>,
    moved: Moved,
}

pub struct WaylandHold {
    locked: Object,
    relative: Object,
    /// The listeners have its address.
    _state: Rc<WaylandState>,
}

#[derive(Default)]
struct Globals {
    constraints: Option<u32>,
    relative_pointers: Option<u32>,
}

unsafe extern "C" fn global(
    data: *mut Globals,
    _registry: Object,
    name: u32,
    interface: *const c_char,
    _version: u32,
) {
    // SAFETY: `find_globals` passes its variable, and Wayland a C string.
    let (globals, interface) = unsafe { (&mut *data, CStr::from_ptr(interface)) };
    // SAFETY: the names are C strings.
    let is = |known: &Interface| interface == unsafe { CStr::from_ptr(known.name) };
    if is(&CONSTRAINTS) {
        globals.constraints = Some(name);
    } else if is(&RELATIVE_POINTERS) {
        globals.relative_pointers = Some(name);
    }
}
unsafe extern "C" fn global_remove(_data: *mut Globals, _registry: Object, _name: u32) {}

unsafe extern "C" fn on_locked(state: *const WaylandState, _locked: Object) {
    // SAFETY: the state lives as long as the object.
    unsafe { &*state }.is_locked.set(true);
}
unsafe extern "C" fn on_unlocked(state: *const WaylandState, _locked: Object) {
    // SAFETY: as above.
    unsafe { &*state }.is_locked.set(false);
}
unsafe extern "C" fn on_relative_motion(
    state: *const WaylandState,
    _relative: Object,
    high: u32,
    low: u32,
    x: i32,
    y: i32,
    _raw_x: i32,
    _raw_y: i32,
) {
    // SAFETY: as above.
    let state = unsafe { &*state };
    if state.is_locked.get() {
        let microseconds = u64::from(high) << 32 | u64::from(low);
        let number = |fixed: i32| f64::from(fixed) / 256.0;
        (state.moved)(number(x), number(y), microseconds as f64 / 1e6);
    }
}

struct Listener<const COUNT: usize>([*const c_void; COUNT]);
// SAFETY: they are functions.
unsafe impl<const COUNT: usize> Sync for Listener<COUNT> {}
static REGISTRY_LISTENER: Listener<2> =
    Listener([global as *const c_void, global_remove as *const c_void]);
static LOCKED_LISTENER: Listener<2> =
    Listener([on_locked as *const c_void, on_unlocked as *const c_void]);
static RELATIVE_LISTENER: Listener<1> = Listener([on_relative_motion as *const c_void]);

/// The two objects that make the others. The desktop has them until the program ends.
fn managers(client: &WaylandClient, display: Object) -> Option<(Object, Object)> {
    thread_local! {
        static MANAGERS: Cell<Option<Option<(usize, usize)>>> = const { Cell::new(None) };
    }
    let found = MANAGERS.get().unwrap_or_else(|| {
        // SAFETY: the display is open, and this is GTK's thread.
        let found = unsafe { find_managers(client, display) };
        let found = found.map(|(one, other)| (one as usize, other as usize));
        MANAGERS.set(Some(found));
        found
    });
    found.map(|(one, other)| (one as Object, other as Object))
}

unsafe fn find_managers(client: &WaylandClient, display: Object) -> Option<(Object, Object)> {
    let registry_interface = client.wl_registry_interface as *const Interface;
    // SAFETY: a queue of our own, so that GDK's events wait for GDK. The registry is gone before
    // `globals` is.
    unsafe {
        let queue = (client.wl_display_create_queue)(display);
        let wrapper = (client.wl_proxy_create_wrapper)(display);
        if queue.is_null() || wrapper.is_null() {
            return None;
        }
        (client.wl_proxy_set_queue)(wrapper, queue);
        let make = client.wl_proxy_marshal_array_constructor_versioned;
        let mut arguments = [NEW];
        let list = arguments.as_mut_ptr();
        let registry = make(wrapper, DISPLAY_GET_REGISTRY, list, registry_interface, 1);
        (client.wl_proxy_wrapper_destroy)(wrapper);
        if registry.is_null() {
            return None;
        }
        let mut globals = Globals::default();
        let listener = REGISTRY_LISTENER.0.as_ptr();
        (client.wl_proxy_add_listener)(registry, listener, (&raw mut globals).cast());
        (client.wl_display_roundtrip_queue)(display, queue);
        let bind = |name: Option<u32>, interface: &'static Interface| {
            let mut arguments = [
                Argument { number: name? },
                Argument {
                    text: interface.name,
                },
                Argument { number: 1 },
                NEW,
            ];
            let object = make(
                registry,
                REGISTRY_BIND,
                arguments.as_mut_ptr(),
                interface,
                1,
            );
            // What it makes is for GDK's loop.
            (client.wl_proxy_set_queue)(object, ptr::null_mut());
            Some(object)
        };
        let found = globals.constraints.zip(globals.relative_pointers);
        let found = found.and_then(|(constraints, relative)| {
            let constraints = bind(Some(constraints), &CONSTRAINTS)?;
            Some((constraints, bind(Some(relative), &RELATIVE_POINTERS)?))
        });
        (client.wl_proxy_destroy)(registry);
        (client.wl_event_queue_destroy)(queue);
        found
    }
}

impl WaylandHold {
    fn new(display: Object, surface: Object, device: Object, moved: Moved) -> Option<Self> {
        let (gdk, client) = (gdk_wayland()?, wayland()?);
        // SAFETY: they are GDK's objects for Wayland, and this is its thread.
        unsafe {
            let display = (gdk.gdk_wayland_display_get_wl_display)(display);
            let surface = (gdk.gdk_wayland_surface_get_wl_surface)(surface);
            let pointer = (gdk.gdk_wayland_device_get_wl_pointer)(device);
            if display.is_null() || surface.is_null() || pointer.is_null() {
                return None;
            }
            let (constraints, relative_pointers) = managers(client, display)?;
            let make = client.wl_proxy_marshal_array_constructor_versioned;
            let mut arguments = [
                NEW,
                Argument { object: surface },
                Argument { object: pointer },
                Argument {
                    object: ptr::null_mut(),
                },
                Argument { number: PERSISTENT },
            ];
            let list = arguments.as_mut_ptr();
            let locked = make(constraints, LOCK_POINTER, list, &LOCKED_POINTER, 1);
            let mut arguments = [NEW, Argument { object: pointer }];
            let list = arguments.as_mut_ptr();
            let kind = &RELATIVE_POINTER;
            let relative = make(relative_pointers, GET_RELATIVE_POINTER, list, kind, 1);
            let state = Rc::new(WaylandState {
                is_locked: Cell::new(false),
                moved,
            });
            let data = Rc::as_ptr(&state).cast_mut().cast::<c_void>();
            (client.wl_proxy_add_listener)(locked, LOCKED_LISTENER.0.as_ptr(), data);
            (client.wl_proxy_add_listener)(relative, RELATIVE_LISTENER.0.as_ptr(), data);
            Some(Self {
                locked,
                relative,
                _state: state,
            })
        }
    }

    /// The desktop takes it with the next picture of the window.
    fn hint(&self, place: (f64, f64)) {
        let fixed = |number: f64| Argument {
            fixed: (number * 256.0) as i32,
        };
        let mut arguments = [fixed(place.0), fixed(place.1)];
        let client = wayland().expect("it made this");
        // SAFETY: the object exists.
        unsafe {
            let list = arguments.as_mut_ptr();
            (client.wl_proxy_marshal_array)(self.locked, SET_CURSOR_POSITION_HINT, list);
        }
    }
}

impl Drop for WaylandHold {
    fn drop(&mut self) {
        let client = wayland().expect("it made this");
        for object in [self.locked, self.relative] {
            // SAFETY: the object exists, and nothing uses it any more.
            unsafe {
                (client.wl_proxy_marshal_array)(object, DESTROY, [NEW].as_mut_ptr());
                (client.wl_proxy_destroy)(object);
            }
        }
    }
}

// ---- X11 ----

struct X11Window {
    display: Object,
    window: c_ulong,
    /// X11 counts pixels.
    scale: f64,
}

impl X11Window {
    fn new(display: Object, surface: Object, scale: f64) -> Option<(&'static Xlib, Self)> {
        let gdk = gdk_x11()?;
        // SAFETY: they are GDK's objects for X11, and this is its thread.
        let window = unsafe {
            Self {
                display: (gdk.gdk_x11_display_get_xdisplay)(display),
                window: (gdk.gdk_x11_surface_get_xid)(surface),
                scale,
            }
        };
        Some((xlib()?, window))
    }

    fn pixel(&self, place: (f64, f64)) -> (c_int, c_int) {
        let pixel = |number: f64| (number * self.scale).round() as c_int;
        (pixel(place.0), pixel(place.1))
    }

    fn put(&self, x11: &Xlib, (x, y): (c_int, c_int)) {
        // SAFETY: the display and the window exist.
        unsafe {
            (x11.XWarpPointer)(self.display, 0, self.window, 0, 0, 0, 0, x, y);
            (x11.XFlush)(self.display);
        }
    }
}

pub struct X11Hold {
    x11: &'static Xlib,
    window: X11Window,
    home: (c_int, c_int),
}

impl X11Hold {
    fn new(display: Object, surface: Object, home: (f64, f64), scale: f64) -> Option<Self> {
        let (x11, window) = X11Window::new(display, surface, scale)?;
        let home = window.pixel(home);
        Some(Self { x11, window, home })
    }

    /// Where the pointer is now counts, and not where an event says it was, because GDK joins
    /// several of them. It goes back by as much as it is away, so that a movement in the meantime
    /// counts the next time.
    fn step(&self) -> (f64, f64) {
        let (mut root, mut child, mut mask) = (0, 0, 0);
        let (mut root_x, mut root_y, mut x, mut y) = (0, 0, 0, 0);
        let on = &self.window;
        // SAFETY: the display and the window exist.
        unsafe {
            let is_here = (self.x11.XQueryPointer)(
                on.display,
                on.window,
                &mut root,
                &mut child,
                &mut root_x,
                &mut root_y,
                &mut x,
                &mut y,
                &mut mask,
            );
            let (x, y) = (x - self.home.0, y - self.home.1);
            if is_here == 0 || (x, y) == (0, 0) {
                return (0.0, 0.0);
            }
            // Without a window, this is a distance.
            (self.x11.XWarpPointer)(on.display, 0, 0, 0, 0, 0, 0, -x, -y);
            (self.x11.XFlush)(on.display);
            (f64::from(x) / on.scale, f64::from(y) / on.scale)
        }
    }
}

impl Drop for X11Hold {
    fn drop(&mut self) {
        self.window.put(self.x11, self.home);
    }
}
