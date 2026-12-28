//! Drawing for the guest's CoreGraphics (`Source/Frameworks/CoreGraphics/Canvas.m`), with the
//! host's Cairo and Pango, which GTK needs too.
//!
//! A canvas is a picture with premultiplied BGRA pixels, as windows take them. The guest knows it
//! by a number, and nothing it passes can reach the memory of another one. Cairo ignores calls for
//! a canvas that had an error, so results are only checked where something is created.

use std::collections::HashMap;
use std::ffi::{CStr, c_char, c_double, c_int, c_uchar, c_uint, c_void};
use std::ptr;
use std::sync::{Mutex, OnceLock};

use crate::host_bridge::HostBridge;
use crate::host_library::{BridgeError, HostLibrary};
use crate::host_zlib::inflate_raw;
use crate::machine::lock;

pub const SVC_IMMEDIATE: u16 = 0x59;
const LIBRARY: &str = "Pango";
/// It leads to Cairo, Pango and GObject.
const LIBRARY_FILE: &CStr = c"libpangocairo-1.0.so.0";
const FUNCTIONS: &str = include_str!("Frameworks/CoreGraphics/Bridge.def");

type Object = *mut c_void;
type ReadFunction = unsafe extern "C" fn(*mut c_void, *mut c_uchar, c_uint) -> c_int;

macro_rules! functions {
    ($($name:ident($($argument:ty),*) $(-> $result:ty)?;)*) => {
        struct Cairo {
            $($name: unsafe extern "C" fn($($argument),*) $(-> $result)?,)*
        }

        impl Cairo {
            fn open() -> Result<Self, BridgeError> {
                let library = HostLibrary::open(LIBRARY, LIBRARY_FILE)?;
                Ok(Self {
                    $($name: {
                        let function = stringify!($name);
                        let address = library.find(function);
                        if address.is_null() {
                            return Err(BridgeError::FunctionMissing { library: LIBRARY, function });
                        }
                        // SAFETY: this is its declaration in cairo.h, pango or gobject.
                        unsafe {
                            std::mem::transmute::<
                                *mut c_void,
                                unsafe extern "C" fn($($argument),*) $(-> $result)?,
                            >(address)
                        }
                    },)*
                })
            }
        }
    };
}

functions! {
    cairo_arc(Object, c_double, c_double, c_double, c_double, c_double);
    cairo_clip(Object);
    cairo_close_path(Object);
    cairo_create(Object) -> Object;
    cairo_destroy(Object);
    cairo_fill(Object);
    cairo_get_matrix(Object, *mut [f64; 6]);
    cairo_get_source(Object) -> Object;
    cairo_image_surface_create(c_int, c_int, c_int) -> Object;
    cairo_image_surface_create_from_png_stream(ReadFunction, *mut c_void) -> Object;
    cairo_image_surface_get_data(Object) -> *mut c_uchar;
    cairo_image_surface_get_height(Object) -> c_int;
    cairo_image_surface_get_stride(Object) -> c_int;
    cairo_image_surface_get_width(Object) -> c_int;
    cairo_move_to(Object, c_double, c_double);
    cairo_new_path(Object);
    cairo_new_sub_path(Object);
    cairo_paint(Object);
    cairo_paint_with_alpha(Object, c_double);
    cairo_pattern_set_extend(Object, c_int);
    cairo_pop_group_to_source(Object);
    cairo_push_group(Object);
    cairo_rectangle(Object, c_double, c_double, c_double, c_double);
    cairo_restore(Object);
    cairo_save(Object);
    cairo_scale(Object, c_double, c_double);
    cairo_set_line_width(Object, c_double);
    cairo_set_operator(Object, c_int);
    cairo_set_source_rgba(Object, c_double, c_double, c_double, c_double);
    cairo_set_source_surface(Object, Object, c_double, c_double);
    cairo_stroke(Object);
    cairo_surface_destroy(Object);
    cairo_surface_flush(Object);
    cairo_surface_mark_dirty(Object);
    cairo_surface_status(Object) -> c_int;
    cairo_transform(Object, *const [f64; 6]);
    cairo_translate(Object, c_double, c_double);
    g_object_unref(Object);
    pango_cairo_create_layout(Object) -> Object;
    pango_cairo_show_layout(Object, Object);
    pango_font_description_free(Object);
    pango_font_description_new() -> Object;
    pango_font_description_set_absolute_size(Object, c_double);
    pango_font_description_set_family_static(Object, *const c_char);
    pango_font_description_set_weight(Object, c_int);
    pango_layout_get_size(Object, *mut c_int, *mut c_int);
    pango_layout_set_font_description(Object, Object);
    pango_layout_set_text(Object, *const c_char, c_int);
}

// cairo.h
const FORMAT_ARGB32: c_int = 0;
const STATUS_READ_ERROR: c_int = 10;
const OPERATOR_CLEAR: c_int = 0;
const OPERATOR_SOURCE: c_int = 1;
const OPERATOR_OVER: c_int = 2;
const EXTEND_PAD: c_int = 3;
/// Pango counts in parts of a point.
const PANGO_SCALE: f64 = 1024.0;
/// The desktop's own font for text without serifs.
const FONT: &CStr = c"Sans";

const PNG_SIGNATURE: &[u8] = b"\x89PNG\r\n\x1a\n";
const LARGEST_SIDE: u64 = 1 << 14;
const MOST_PIXELS: u64 = 1 << 26;

// `enum canvas_state` in Canvas.h.
const SAVE: u64 = 0;
const RESTORE: u64 = 1;
const BEGIN_GROUP: u64 = 2;
const CLEAR: u64 = 3;

#[derive(Clone, Copy, PartialEq)]
enum Level {
    Saved,
    Group,
}

struct Canvas {
    surface: Object,
    context: Object,
    /// What `save` and `begin group` opened. Cairo gives up a canvas that closes too much.
    levels: Vec<Level>,
}

// SAFETY: every use holds the lock of `CANVASES`.
unsafe impl Send for Canvas {}

impl Canvas {
    /// Takes over the surface. `None` if creating it failed.
    fn new(surface: Object) -> Option<Self> {
        // SAFETY: Cairo returns a surface in any case, perhaps with an error.
        unsafe {
            if (cairo().cairo_surface_status)(surface) != 0 {
                (cairo().cairo_surface_destroy)(surface);
                return None;
            }
            Some(Self {
                surface,
                context: (cairo().cairo_create)(surface),
                levels: Vec::new(),
            })
        }
    }

    fn size(&self) -> (c_int, c_int) {
        // SAFETY: the surface is a picture in memory.
        unsafe {
            (
                (cairo().cairo_image_surface_get_width)(self.surface),
                (cairo().cairo_image_surface_get_height)(self.surface),
            )
        }
    }

    /// Whether y goes up here, as in views that are not flipped.
    fn goes_up(&self) -> bool {
        let mut matrix = [0.0; 6];
        // SAFETY: a matrix is six doubles.
        unsafe { (cairo().cairo_get_matrix)(self.context, &mut matrix) };
        matrix[3] < 0.0
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        // SAFETY: nobody else has them.
        unsafe {
            (cairo().cairo_destroy)(self.context);
            (cairo().cairo_surface_destroy)(self.surface);
        }
    }
}

#[derive(Default)]
struct Canvases {
    all: HashMap<u64, Canvas>,
    last: u64,
}

static CAIRO: OnceLock<Cairo> = OnceLock::new();
static CANVASES: OnceLock<Mutex<Canvases>> = OnceLock::new();

pub fn open() -> Result<HostBridge, BridgeError> {
    if CAIRO.get().is_none() {
        let _ = CAIRO.set(Cairo::open()?);
    }
    let functions: [(&str, *const c_void); 13] = [
        ("drawing_new", drawing_new as *const c_void),
        ("drawing_decode", drawing_decode as *const c_void),
        ("drawing_free", drawing_free as *const c_void),
        ("drawing_state", drawing_state as *const c_void),
        ("drawing_end_group", drawing_end_group as *const c_void),
        ("drawing_transform", drawing_transform as *const c_void),
        ("drawing_clip", drawing_clip as *const c_void),
        ("drawing_fill", drawing_fill as *const c_void),
        ("drawing_image", drawing_image as *const c_void),
        ("drawing_text", drawing_text as *const c_void),
        ("drawing_text_size", drawing_text_size as *const c_void),
        ("drawing_read", drawing_read as *const c_void),
        ("drawing_write", drawing_write as *const c_void),
    ];
    let find = |_, name: &str| {
        let function = functions.iter().find(|(known, _)| *known == name);
        function.map_or(ptr::null(), |(_, address)| *address)
    };
    // SAFETY: the functions below have the arguments of their entries.
    Ok(unsafe { HostBridge::new(LIBRARY, FUNCTIONS, find) })
}

fn cairo() -> &'static Cairo {
    CAIRO.get().expect("Cairo is open")
}

fn canvases() -> &'static Mutex<Canvases> {
    CANVASES.get_or_init(Mutex::default)
}

fn add(canvas: Option<Canvas>) -> u64 {
    let Some(canvas) = canvas else {
        return 0;
    };
    let mut canvases = lock(canvases());
    canvases.last += 1;
    let number = canvases.last;
    canvases.all.insert(number, canvas);
    number
}

fn with(number: u64, draw: impl FnOnce(&mut Canvas)) -> u64 {
    let mut canvases = lock(canvases());
    let canvas = canvases.all.get_mut(&number);
    canvas.map(draw).is_some().into()
}

/// The numbers that a pointer of the guest leads to, if all of them are finite.
///
/// # Safety
///
/// The bridge passes N doubles, or null.
unsafe fn numbers<const N: usize>(values: *const [f64; N]) -> Option<[f64; N]> {
    // SAFETY: as above.
    let values = unsafe { values.as_ref() }?;
    values
        .iter()
        .all(|value| value.is_finite())
        .then_some(*values)
}

fn is_size(width: u64, height: u64) -> bool {
    let side = 1..=LARGEST_SIDE;
    side.contains(&width) && side.contains(&height) && width * height <= MOST_PIXELS
}

extern "C" fn drawing_new(width: u64, height: u64) -> u64 {
    if !is_size(width, height) {
        return 0;
    }
    let (width, height) = (width as c_int, height as c_int);
    // SAFETY: the size is small enough.
    let surface = unsafe { (cairo().cairo_image_surface_create)(FORMAT_ARGB32, width, height) };
    add(Canvas::new(surface))
}

unsafe extern "C" fn read_png(rest: *mut c_void, target: *mut c_uchar, length: c_uint) -> c_int {
    // SAFETY: `drawing_decode` passes its slice, and Cairo room for the bytes.
    unsafe {
        let rest = &mut *rest.cast::<&[u8]>();
        let Some((bytes, after)) = rest.split_at_checked(length as usize) else {
            return STATUS_READ_ERROR;
        };
        ptr::copy_nonoverlapping(bytes.as_ptr(), target, bytes.len());
        *rest = after;
    }
    0
}

/// The kind and the content of each chunk of a PNG file.
fn png_chunks(bytes: &[u8]) -> impl Iterator<Item = (&[u8], &[u8])> {
    let mut rest = bytes.get(8..).unwrap_or_default();
    std::iter::from_fn(move || {
        let (length, after) = rest.split_first_chunk::<4>()?;
        let (kind, after) = after.split_at_checked(4)?;
        let (content, after) = after.split_at_checked(u32::from_be_bytes(*length) as usize)?;
        rest = after.get(4..)?; // the checksum
        Some((kind, content))
    })
}

/// Xcode writes PNG files for iOS in a way of its own, which starts with a chunk CgBI: the data has no
/// header of zlib, and the pixels are premultiplied, with blue first
/// (iphonedevwiki.net, "CgBI file format"). These are the pixels that Cairo has.
fn read_apple_png(bytes: &[u8]) -> Option<Canvas> {
    let (_, header) = png_chunks(bytes).find(|(kind, _)| *kind == b"IHDR")?;
    let (width, rest) = header.split_first_chunk::<4>()?;
    let (height, rest) = rest.split_first_chunk::<4>()?;
    let [width, height] = [width, height].map(|side| u32::from_be_bytes(*side));
    // Eight bits for each of four colors, and not interlaced.
    if rest != [8, 6, 0, 0, 0] || !is_size(width.into(), height.into()) {
        return None;
    }
    let data: Vec<u8> = png_chunks(bytes)
        .filter(|(kind, _)| *kind == b"IDAT")
        .flat_map(|(_, content)| content)
        .copied()
        .collect();
    let row = 4 * width as usize;
    let mut rows = inflate_raw(&data, (row + 1) * height as usize)?;
    undo_filters(&mut rows, row)?;
    // SAFETY: the size is small enough.
    let surface = unsafe {
        (cairo().cairo_image_surface_create)(FORMAT_ARGB32, width as c_int, height as c_int)
    };
    let canvas = Canvas::new(surface)?;
    // SAFETY: the surface has these rows, and nothing was drawn yet.
    unsafe {
        let pixels = (cairo().cairo_image_surface_get_data)(surface);
        let stride = (cairo().cairo_image_surface_get_stride)(surface) as usize;
        for (y, line) in rows.chunks_exact(row + 1).enumerate() {
            ptr::copy_nonoverlapping(line[1..].as_ptr(), pixels.add(y * stride), row);
        }
        (cairo().cairo_surface_mark_dirty)(surface);
    }
    Some(canvas)
}

/// Each row starts with the number of its filter ("Filtering" in the PNG specification).
fn undo_filters(rows: &mut [u8], row: usize) -> Option<()> {
    const PIXEL: usize = 4;
    let mut above = vec![0; row];
    for line in rows.chunks_exact_mut(row + 1) {
        let (filter, line) = line.split_first_mut()?;
        for x in 0..row {
            let left = if x < PIXEL { 0 } else { line[x - PIXEL] };
            let corner = if x < PIXEL { 0 } else { above[x - PIXEL] };
            let up: u8 = above[x];
            let guess = match filter {
                0 => 0,
                1 => left,
                2 => up,
                3 => ((u16::from(left) + u16::from(up)) / 2) as u8,
                4 => {
                    let [a, b, c] = [left, up, corner].map(i16::from);
                    let [to_a, to_b, to_c] = [a, b, c].map(|value| (a + b - c - value).abs());
                    if to_a <= to_b && to_a <= to_c {
                        left
                    } else if to_b <= to_c {
                        up
                    } else {
                        corner
                    }
                }
                _ => return None,
            };
            line[x] = line[x].wrapping_add(guess);
        }
        above.copy_from_slice(line);
    }
    Some(())
}

/// The size in the first chunk of a PNG file, which is always IHDR.
fn png_size(bytes: &[u8]) -> Option<(u64, u64)> {
    if !bytes.starts_with(PNG_SIGNATURE) || bytes.get(12..16)? != b"IHDR" {
        return None;
    }
    let number = |at: usize| {
        let bytes = bytes.get(at..at + 4)?.try_into().ok()?;
        Some(u64::from(u32::from_be_bytes(bytes)))
    };
    Some((number(16)?, number(20)?))
}

unsafe extern "C" fn drawing_decode(bytes: *const u8, length: u64, size: *mut [f64; 2]) -> u64 {
    if bytes.is_null() || size.is_null() {
        return 0;
    }
    // SAFETY: the bridge passes this many bytes.
    let mut bytes = unsafe { std::slice::from_raw_parts(bytes, length as usize) };
    let canvas = if bytes.starts_with(PNG_SIGNATURE) && bytes.get(12..16) == Some(b"CgBI") {
        read_apple_png(bytes)
    } else if png_size(bytes).is_some_and(|(width, height)| is_size(width, height)) {
        let rest = ptr::from_mut(&mut bytes).cast();
        // SAFETY: `read_png` gets the slice, only during the call.
        Canvas::new(unsafe { (cairo().cairo_image_surface_create_from_png_stream)(read_png, rest) })
    } else {
        None
    };
    let Some(canvas) = canvas else {
        return 0;
    };
    let (width, height) = canvas.size();
    // SAFETY: the bridge passes room for two doubles.
    unsafe { *size = [width.into(), height.into()] };
    add(Some(canvas))
}

extern "C" fn drawing_free(number: u64) -> u64 {
    let canvas = lock(canvases()).all.remove(&number);
    canvas.is_some().into()
}

extern "C" fn drawing_state(number: u64, state: u64) -> u64 {
    with(number, |canvas| {
        let cairo = cairo();
        // SAFETY: the context is valid, and closes only what it has opened.
        unsafe {
            match state {
                SAVE => {
                    (cairo.cairo_save)(canvas.context);
                    canvas.levels.push(Level::Saved);
                }
                RESTORE if canvas.levels.last() == Some(&Level::Saved) => {
                    (cairo.cairo_restore)(canvas.context);
                    canvas.levels.pop();
                }
                BEGIN_GROUP => {
                    (cairo.cairo_push_group)(canvas.context);
                    canvas.levels.push(Level::Group);
                }
                CLEAR => {
                    (cairo.cairo_set_operator)(canvas.context, OPERATOR_CLEAR);
                    (cairo.cairo_paint)(canvas.context);
                    (cairo.cairo_set_operator)(canvas.context, OPERATOR_OVER);
                }
                _ => {}
            }
        }
    })
}

/// Draw what came since `BEGIN_GROUP` as one picture.
unsafe extern "C" fn drawing_end_group(number: u64, opacity: *const [f64; 1]) -> u64 {
    // SAFETY: the bridge passes a double.
    let opacity = unsafe { numbers(opacity) }.map_or(1.0, |[opacity]| opacity);
    with(number, |canvas| {
        if canvas.levels.last() != Some(&Level::Group) {
            return;
        }
        canvas.levels.pop();
        // SAFETY: there is a group.
        unsafe {
            (cairo().cairo_pop_group_to_source)(canvas.context);
            (cairo().cairo_paint_with_alpha)(canvas.context, opacity.clamp(0.0, 1.0));
        }
    })
}

unsafe extern "C" fn drawing_transform(number: u64, matrix: *const [f64; 6]) -> u64 {
    // SAFETY: the bridge passes six doubles.
    let Some(matrix) = (unsafe { numbers(matrix) }) else {
        return 0;
    };
    // One that cannot be inverted would end all drawing on this canvas.
    if matrix[0] * matrix[3] - matrix[1] * matrix[2] == 0.0 {
        return 0;
    }
    // SAFETY: the context is valid.
    with(number, |canvas| unsafe {
        (cairo().cairo_transform)(canvas.context, &matrix)
    })
}

/// A new path around a rectangle, perhaps with round corners.
unsafe fn outline(context: Object, [x, y, width, height]: [f64; 4], radius: f64) {
    use std::f64::consts::{FRAC_PI_2, PI};
    let cairo = cairo();
    let radius = radius.min(width / 2.0).min(height / 2.0);
    // SAFETY: the caller has a context.
    unsafe {
        (cairo.cairo_new_path)(context);
        if radius <= 0.0 {
            return (cairo.cairo_rectangle)(context, x, y, width, height);
        }
        let (left, right) = (x + radius, x + width - radius);
        let (first, last) = (y + radius, y + height - radius);
        (cairo.cairo_new_sub_path)(context);
        (cairo.cairo_arc)(context, right, first, radius, -FRAC_PI_2, 0.0);
        (cairo.cairo_arc)(context, right, last, radius, 0.0, FRAC_PI_2);
        (cairo.cairo_arc)(context, left, last, radius, FRAC_PI_2, PI);
        (cairo.cairo_arc)(context, left, first, radius, PI, PI + FRAC_PI_2);
        (cairo.cairo_close_path)(context);
    }
}

unsafe extern "C" fn drawing_clip(number: u64, shape: *const [f64; 5]) -> u64 {
    // SAFETY: the bridge passes five doubles.
    let Some([x, y, width, height, radius]) = (unsafe { numbers(shape) }) else {
        return 0;
    };
    // SAFETY: the context is valid.
    with(number, |canvas| unsafe {
        outline(canvas.context, [x, y, width, height], radius);
        (cairo().cairo_clip)(canvas.context);
    })
}

/// Fill a shape, or draw its border if there is a line width. `copies` replaces what is there
/// instead of drawing over it.
unsafe extern "C" fn drawing_fill(number: u64, shape: *const [f64; 10], copies: u64) -> u64 {
    // SAFETY: the bridge passes ten doubles.
    let Some([x, y, width, height, radius, line, red, green, blue, alpha]) =
        (unsafe { numbers(shape) })
    else {
        return 0;
    };
    with(number, |canvas| {
        let (cairo, context) = (cairo(), canvas.context);
        // SAFETY: the context is valid.
        unsafe {
            outline(context, [x, y, width, height], radius);
            (cairo.cairo_set_source_rgba)(context, red, green, blue, alpha);
            let operator = match copies != 0 {
                true => OPERATOR_SOURCE,
                false => OPERATOR_OVER,
            };
            (cairo.cairo_set_operator)(context, operator);
            if line > 0.0 {
                (cairo.cairo_set_line_width)(context, line);
                (cairo.cairo_stroke)(context);
            } else {
                (cairo.cairo_fill)(context);
            }
            (cairo.cairo_set_operator)(context, OPERATOR_OVER);
        }
    })
}

/// The top of the picture is up on the screen, whichever way y goes.
unsafe extern "C" fn drawing_image(number: u64, source: u64, place: *const [f64; 5]) -> u64 {
    // SAFETY: the bridge passes five doubles.
    let Some([x, y, width, height, opacity]) = (unsafe { numbers(place) }) else {
        return 0;
    };
    let mut canvases = lock(canvases());
    // Two different ones, or none.
    let [Some(canvas), Some(source)] = (match number != source {
        true => canvases.all.get_disjoint_mut([&number, &source]),
        false => [None, None],
    }) else {
        return 0;
    };
    let (pixels_wide, pixels_high) = source.size();
    let (across, down) = (
        width / f64::from(pixels_wide),
        height / f64::from(pixels_high),
    );
    if across <= 0.0 || down <= 0.0 {
        return 0;
    }
    let (cairo, context) = (cairo(), canvas.context);
    // SAFETY: both canvases are valid, and the scale is not zero.
    unsafe {
        (cairo.cairo_surface_flush)(source.surface);
        (cairo.cairo_save)(context);
        outline(context, [x, y, width, height], 0.0);
        (cairo.cairo_clip)(context);
        if canvas.goes_up() {
            (cairo.cairo_translate)(context, x, y + height);
            (cairo.cairo_scale)(context, across, -down);
        } else {
            (cairo.cairo_translate)(context, x, y);
            (cairo.cairo_scale)(context, across, down);
        }
        (cairo.cairo_set_source_surface)(context, source.surface, 0.0, 0.0);
        // Without this a larger picture gets a blurred edge.
        (cairo.cairo_pattern_set_extend)((cairo.cairo_get_source)(context), EXTEND_PAD);
        (cairo.cairo_paint_with_alpha)(context, opacity.clamp(0.0, 1.0));
        (cairo.cairo_restore)(context);
    }
    1
}

/// One line or more of text in the desktop's font, ready to be drawn.
unsafe fn layout(context: Object, text: &str, size: f64, weight: f64) -> Object {
    let cairo = cairo();
    // SAFETY: the caller has a context. The layout copies the text and the font.
    unsafe {
        let layout = (cairo.pango_cairo_create_layout)(context);
        let font = (cairo.pango_font_description_new)();
        (cairo.pango_font_description_set_family_static)(font, FONT.as_ptr());
        (cairo.pango_font_description_set_weight)(font, weight.clamp(100.0, 1000.0) as c_int);
        let size = size.clamp(1.0, 4096.0) * PANGO_SCALE;
        (cairo.pango_font_description_set_absolute_size)(font, size);
        (cairo.pango_layout_set_font_description)(layout, font);
        (cairo.pango_font_description_free)(font);
        (cairo.pango_layout_set_text)(layout, text.as_ptr().cast(), text.len() as c_int);
        layout
    }
}

/// # Safety
///
/// The bridge passes a C string, or null.
unsafe fn text_of(text: *const c_char) -> Option<String> {
    // SAFETY: as above.
    let text = (!text.is_null()).then(|| unsafe { CStr::from_ptr(text) })?;
    Some(text.to_string_lossy().into_owned())
}

/// `style` has the top left corner, the font's size and weight, and the color. The text is upright
/// on the screen, whichever way y goes.
unsafe extern "C" fn drawing_text(number: u64, text: *const c_char, style: *const [f64; 8]) -> u64 {
    // SAFETY: the bridge passes a C string and eight doubles.
    let (Some(text), Some([x, y, size, weight, red, green, blue, alpha])) =
        (unsafe { (text_of(text), numbers(style)) })
    else {
        return 0;
    };
    with(number, |canvas| {
        let (cairo, context) = (cairo(), canvas.context);
        // SAFETY: the context is valid.
        unsafe {
            (cairo.cairo_save)(context);
            (cairo.cairo_translate)(context, x, y);
            if canvas.goes_up() {
                (cairo.cairo_scale)(context, 1.0, -1.0);
            }
            (cairo.cairo_new_path)(context);
            (cairo.cairo_move_to)(context, 0.0, 0.0);
            (cairo.cairo_set_source_rgba)(context, red, green, blue, alpha);
            let layout = layout(context, &text, size, weight);
            (cairo.pango_cairo_show_layout)(context, layout);
            (cairo.g_object_unref)(layout);
            (cairo.cairo_restore)(context);
        }
    })
}

unsafe extern "C" fn drawing_text_size(
    text: *const c_char,
    font: *const [f64; 2],
    size: *mut [f64; 2],
) -> u64 {
    // SAFETY: the bridge passes a C string and two doubles.
    let (Some(text), Some([points, weight])) = (unsafe { (text_of(text), numbers(font)) }) else {
        return 0;
    };
    let (mut width, mut height) = (0, 0);
    // SAFETY: a canvas of one pixel is enough for measuring.
    unsafe {
        let surface = (cairo().cairo_image_surface_create)(FORMAT_ARGB32, 1, 1);
        let Some(canvas) = Canvas::new(surface) else {
            return 0;
        };
        let layout = layout(canvas.context, &text, points, weight);
        (cairo().pango_layout_get_size)(layout, &mut width, &mut height);
        (cairo().g_object_unref)(layout);
        if let Some(size) = size.as_mut() {
            *size = [width, height].map(|side| f64::from(side) / PANGO_SCALE);
        }
    }
    1
}

unsafe extern "C" fn drawing_read(number: u64, target: *mut u8, length: u64) -> u64 {
    // SAFETY: the bridge passes `length` bytes.
    unsafe { copy_rows(number, target, length, false) }
}

unsafe extern "C" fn drawing_write(number: u64, source: *mut u8, length: u64) -> u64 {
    // SAFETY: the bridge passes `length` bytes, which are only read.
    unsafe { copy_rows(number, source, length, true) }
}

unsafe fn copy_rows(number: u64, rows: *mut u8, length: u64, writes: bool) -> u64 {
    if rows.is_null() {
        return 0;
    }
    let mut has_room = false;
    with(number, |canvas| {
        let (width, height) = canvas.size();
        let row = 4 * width as usize;
        has_room = (row * height as usize) as u64 <= length;
        if !has_room {
            return;
        }
        // SAFETY: the surface has these rows, and the caller has `length` bytes.
        unsafe {
            (cairo().cairo_surface_flush)(canvas.surface);
            let pixels = (cairo().cairo_image_surface_get_data)(canvas.surface);
            let stride = (cairo().cairo_image_surface_get_stride)(canvas.surface) as usize;
            for y in 0..height as usize {
                let (own, other) = (pixels.add(y * stride), rows.add(y * row));
                if writes {
                    ptr::copy_nonoverlapping(other, own, row);
                } else {
                    ptr::copy_nonoverlapping(own, other, row);
                }
            }
            if writes {
                (cairo().cairo_surface_mark_dirty)(canvas.surface);
            }
        }
    });
    has_room.into()
}
