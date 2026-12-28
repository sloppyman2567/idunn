//! NSRegularExpression uses ICU's UTF-16 API. The guest holds a number for
//! each compiled pattern. Each search gets its own matcher and text. Unicode's
//! normal forms of strings come from ICU too.
use std::collections::HashMap;
use std::ffi::{CString, c_void};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use crate::host_library::{BridgeError, HostLibrary};
use crate::machine::{Guest, lock};

pub const SVC_IMMEDIATE: u16 = 0x54;
type Regex = *mut c_void;
type Status = *mut i32;
type Close = unsafe extern "C" fn(Regex);
type Normalizer = unsafe extern "C" fn(Status) -> *const c_void;

struct Pattern(Regex, Close);
// SAFETY: shared patterns are only cloned under the table lock. A matcher
// belongs to a single call.
unsafe impl Send for Pattern {}
impl Drop for Pattern {
    fn drop(&mut self) {
        // SAFETY: this owns the result of uregex_open or uregex_clone.
        unsafe { (self.1)(self.0) }
    }
}

pub struct HostRegex {
    patterns: Mutex<HashMap<u64, Pattern>>,
    next: AtomicU64,
    compile: unsafe extern "C" fn(*const u16, i32, u32, *mut c_void, Status) -> Regex,
    close: Close,
    clone_pattern: unsafe extern "C" fn(Regex, Status) -> Regex,
    groups: unsafe extern "C" fn(Regex, Status) -> i32,
    set_text: unsafe extern "C" fn(Regex, *const u16, i32, Status),
    region: unsafe extern "C" fn(Regex, i32, i32, Status),
    transparent: unsafe extern "C" fn(Regex, i8, Status),
    anchoring: unsafe extern "C" fn(Regex, i8, Status),
    limit: unsafe extern "C" fn(Regex, i32, Status),
    looking_at: unsafe extern "C" fn(Regex, i32, Status) -> i8,
    find: unsafe extern "C" fn(Regex, Status) -> i8,
    start: unsafe extern "C" fn(Regex, i32, Status) -> i32,
    end: unsafe extern "C" fn(Regex, i32, Status) -> i32,
    /// For the forms D, C, KD and KC.
    normalizers: [Normalizer; 4],
    normalize: unsafe extern "C" fn(*const c_void, *const u16, i32, *mut u16, i32, Status) -> i32,
}

// Distributions usually ship only the versioned soname without development
// headers. ICU also versions its symbols unless built with renaming disabled.
fn library() -> Result<HostLibrary, BridgeError> {
    HostLibrary::open("ICU", c"libicui18n.so").or_else(|error| {
        for major in (50..=99).rev() {
            let file = CString::new(format!("libicui18n.so.{major}")).unwrap();
            if let Ok(lib) = HostLibrary::open("ICU", &file) {
                return Ok(lib);
            }
        }
        Err(error)
    })
}

impl HostRegex {
    pub fn open() -> Result<Self, BridgeError> {
        let lib = library()?;
        let suffix = (50..=99)
            .rev()
            .map(|v| format!("_{v}"))
            .find(|s| !lib.find(&format!("uregex_open{s}")).is_null())
            .unwrap_or_default();
        macro_rules! function {
            ($name:literal) => {{
                let address = lib.find(&format!("{}{}", $name, suffix));
                if address.is_null() {
                    return Err(BridgeError::FunctionMissing {
                        library: "ICU",
                        function: $name,
                    });
                }
                // SAFETY: types above follow unicode/uregex.h and unicode/unorm2.h.
                // HostLibrary stays open.
                unsafe { std::mem::transmute::<*mut c_void, _>(address) }
            }};
        }
        Ok(Self {
            patterns: Mutex::new(HashMap::new()),
            next: AtomicU64::new(1),
            compile: function!("uregex_open"),
            close: function!("uregex_close"),
            clone_pattern: function!("uregex_clone"),
            groups: function!("uregex_groupCount"),
            set_text: function!("uregex_setText"),
            region: function!("uregex_setRegion"),
            transparent: function!("uregex_useTransparentBounds"),
            anchoring: function!("uregex_useAnchoringBounds"),
            limit: function!("uregex_setTimeLimit"),
            looking_at: function!("uregex_lookingAt"),
            find: function!("uregex_findNext"),
            start: function!("uregex_start"),
            end: function!("uregex_end"),
            normalizers: [
                function!("unorm2_getNFDInstance"),
                function!("unorm2_getNFCInstance"),
                function!("unorm2_getNFKDInstance"),
                function!("unorm2_getNFKCInstance"),
            ],
            normalize: function!("unorm2_normalize"),
        })
    }

    // x0 is the handle, x1 and x2 the UTF-16 buffer and length, x3 the
    // options, x4 and x5 the range. Return a handle and group count, a
    // match count, or the first range.
    pub fn call(&self, guest: &Guest, op: u64) -> Result<(u64, u64), BridgeError> {
        let handle = guest.x(0);
        if op == 1 {
            lock(&self.patterns).remove(&handle);
            return Ok((0, 0));
        }
        if op == 4 {
            return self.normal_form(guest);
        }
        if op > 4 {
            return Err(BridgeError::UnknownFunction {
                library: "ICU",
                number: op,
            });
        }
        let fail = if op == 3 {
            (i64::MAX as u64, 0)
        } else {
            (0, 0)
        };
        let len = guest.x(2);
        let options = guest.x(3);
        let (from, size) = (guest.x(4), guest.x(5));
        if len > 32 * 1024 * 1024 || from > len || size > len - from {
            return Ok(fail);
        }
        let mut text = vec![0u16; len as usize + 1];
        // SAFETY: the slice covers only the initialized UTF-16 storage.
        let bytes =
            unsafe { std::slice::from_raw_parts_mut(text.as_mut_ptr().cast(), len as usize * 2) };
        if len != 0 && !guest.read(guest.x(1), bytes) {
            return Err(BridgeError::BadPointer {
                function: "NSRegularExpression",
                address: guest.x(1),
            });
        }
        let mut status = 0;
        // SAFETY: ICU copies the pattern. Matchers are dropped before text,
        // and no guest pointers or unvalidated indices are passed to ICU.
        unsafe {
            if op == 0 {
                // Foundation's option bits in order, mapped to URegexpFlag.
                let mut flags = 0;
                for (bit, flag) in [2, 4, 16, 32, 8, 1, 256].into_iter().enumerate() {
                    if options & (1 << bit) != 0 {
                        flags |= flag;
                    }
                }
                let raw = (self.compile)(
                    text.as_ptr(),
                    len as i32,
                    flags,
                    std::ptr::null_mut(),
                    &mut status,
                );
                if raw.is_null() {
                    return Ok(fail);
                }
                let pattern = Pattern(raw, self.close);
                let groups = (self.groups)(raw, &mut status);
                if status > 0 {
                    return Ok(fail);
                }
                let id = self.next.fetch_add(1, Ordering::Relaxed);
                lock(&self.patterns).insert(id, pattern);
                return Ok((id, groups as u64));
            }
            let matcher = {
                let table = lock(&self.patterns);
                let Some(pattern) = table.get(&handle) else {
                    return Ok(fail);
                };
                let raw = (self.clone_pattern)(pattern.0, &mut status);
                if raw.is_null() {
                    return Ok(fail);
                }
                Pattern(raw, self.close)
            };
            let re = matcher.0;
            (self.limit)(re, 100_000, &mut status);
            (self.set_text)(re, text.as_ptr(), len as i32, &mut status);
            (self.region)(re, from as i32, (from + size) as i32, &mut status);
            (self.transparent)(re, (options & 8 != 0) as i8, &mut status);
            (self.anchoring)(re, (options & 16 == 0) as i8, &mut status);
            let anchored = options & 4 != 0;
            let mut count = 0;
            while status <= 0 {
                let found = if anchored {
                    (self.looking_at)(re, -1, &mut status)
                } else {
                    (self.find)(re, &mut status)
                };
                if found == 0 || status > 0 {
                    break;
                }
                if op == 3 {
                    let start = (self.start)(re, 0, &mut status);
                    let end = (self.end)(re, 0, &mut status);
                    if status > 0 || start < 0 || end < start {
                        return Ok(fail);
                    }
                    return Ok((start as u64, (end - start) as u64));
                }
                count += 1;
                if anchored {
                    break;
                }
            }
            if op == 3 || status > 0 {
                return Ok(fail);
            }
            Ok((count, 0))
        }
    }

    // x0 is the form, x1 and x2 the UTF-16 text and its length, x3 and x4 the
    // buffer for the result and its length. Return the length of the result,
    // which is only written if it fits, or a negative number.
    fn normal_form(&self, guest: &Guest) -> Result<(u64, u64), BridgeError> {
        const FAILED: (u64, u64) = (u64::MAX, 0);
        let (length, room) = (guest.x(2), guest.x(4));
        let Some(normalizer) = self.normalizers.get(guest.x(0) as usize) else {
            return Ok(FAILED);
        };
        if length > 32 * 1024 * 1024 || room > 256 * 1024 * 1024 {
            return Ok(FAILED);
        }
        let bad_pointer = |address| BridgeError::BadPointer {
            function: "Unicode normalization",
            address,
        };
        let mut bytes = vec![0; length as usize * 2];
        if length != 0 && !guest.read(guest.x(1), &mut bytes) {
            return Err(bad_pointer(guest.x(1)));
        }
        let pairs = bytes.chunks_exact(2);
        let text: Vec<u16> = pairs
            .map(|unit| u16::from_le_bytes([unit[0], unit[1]]))
            .collect();
        let mut result = vec![0u16; room as usize];
        let mut status = 0;
        // SAFETY: both buffers have the lengths that ICU gets, and it owns the normalizer.
        let count = unsafe {
            let form = normalizer(&mut status);
            let (from, to) = (text.as_ptr(), result.as_mut_ptr());
            (self.normalize)(form, from, length as i32, to, room as i32, &mut status)
        };
        const TOO_SMALL: i32 = 15; // U_BUFFER_OVERFLOW_ERROR
        if count < 0 || (status > 0 && status != TOO_SMALL) {
            return Ok(FAILED);
        }
        if count as u64 <= room {
            let units = &result[..count as usize];
            let bytes: Vec<u8> = units.iter().flat_map(|unit| unit.to_le_bytes()).collect();
            if !bytes.is_empty() && !guest.write(guest.x(3), &bytes) {
                return Err(bad_pointer(guest.x(3)));
            }
        }
        Ok((count as u64, 0))
    }
}
