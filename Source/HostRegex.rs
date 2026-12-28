//! NSRegularExpression uses ICU's UTF-16 API. The guest holds a number for
//! each compiled pattern. Each search gets its own matcher and text. Unicode's
//! normal forms of strings come from ICU too.
use std::cell::Cell;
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
/// Asked before each place where a match may start. Zero ends the search.
type MayStart = unsafe extern "C" fn(*const c_void, i64) -> i8;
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
    ask_before_start: unsafe extern "C" fn(Regex, Option<MayStart>, *const c_void, Status),
    find: unsafe extern "C" fn(Regex, Status) -> i8,
    start: unsafe extern "C" fn(Regex, i32, Status) -> i32,
    end: unsafe extern "C" fn(Regex, i32, Status) -> i32,
    hit_end: unsafe extern "C" fn(Regex, Status) -> i8,
    require_end: unsafe extern "C" fn(Regex, Status) -> i8,
    group_named: unsafe extern "C" fn(Regex, *const u16, i32, Status) -> i32,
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
            ask_before_start: function!("uregex_setFindProgressCallback"),
            find: function!("uregex_findNext"),
            start: function!("uregex_start"),
            end: function!("uregex_end"),
            hit_end: function!("uregex_hitEnd"),
            require_end: function!("uregex_requireEnd"),
            group_named: function!("uregex_groupNumberFromName"),
            normalizers: [
                function!("unorm2_getNFDInstance"),
                function!("unorm2_getNFCInstance"),
                function!("unorm2_getNFKDInstance"),
                function!("unorm2_getNFKCInstance"),
            ],
            normalize: function!("unorm2_normalize"),
        })
    }

    // x0 is the handle, x1 and x2 the UTF-16 text and its length. `Regex.m` has the
    // numbers of the operations.
    pub fn call(&self, guest: &Guest, op: u64) -> Result<(u64, u64), BridgeError> {
        match op {
            0 => self.compile(guest),
            1 => {
                lock(&self.patterns).remove(&guest.x(0));
                Ok((0, 0))
            }
            2 => self.matches(guest),
            3 => self.group(guest),
            4 => self.normal_form(guest),
            _ => Err(BridgeError::UnknownFunction {
                library: "ICU",
                number: op,
            }),
        }
    }

    // The text of a call, or nothing if it is too long for ICU's lengths.
    fn text(guest: &Guest) -> Result<Option<Vec<u16>>, BridgeError> {
        let (address, length) = (guest.x(1), guest.x(2));
        if length > 32 * 1024 * 1024 {
            return Ok(None);
        }
        let mut bytes = vec![0; length as usize * 2];
        if length != 0 && !guest.read(address, &mut bytes) {
            return Err(BridgeError::BadPointer {
                function: "NSRegularExpression",
                address,
            });
        }
        let pairs = bytes.chunks_exact(2);
        Ok(Some(
            pairs
                .map(|unit| u16::from_le_bytes([unit[0], unit[1]]))
                .collect(),
        ))
    }

    // The pattern of x0 for this call alone.
    fn matcher(&self, guest: &Guest) -> Option<Pattern> {
        let table = lock(&self.patterns);
        let mut status = 0;
        // SAFETY: the table keeps the pattern open meanwhile.
        let raw = unsafe { (self.clone_pattern)(table.get(&guest.x(0))?.0, &mut status) };
        (!raw.is_null()).then(|| Pattern(raw, self.close))
    }

    // x3 has the options. Return a handle, or 0, and the number of groups.
    fn compile(&self, guest: &Guest) -> Result<(u64, u64), BridgeError> {
        let Some(text) = Self::text(guest)? else {
            return Ok((0, 0));
        };
        // Foundation's option bits in order, mapped to URegexpFlag.
        let flags = [2, 4, 16, 32, 8, 1, 256].into_iter().enumerate();
        let flags = flags
            .filter(|(bit, _)| guest.x(3) & (1 << bit) != 0)
            .fold(0, |all, (_, flag)| all | flag);
        let (mut status, none) = (0, std::ptr::null_mut());
        // SAFETY: ICU copies the pattern, which has the length that it gets.
        let raw =
            unsafe { (self.compile)(text.as_ptr(), text.len() as i32, flags, none, &mut status) };
        if raw.is_null() {
            return Ok((0, 0));
        }
        let pattern = Pattern(raw, self.close);
        // SAFETY: the pattern is open.
        let groups = unsafe { (self.groups)(raw, &mut status) };
        if status > 0 {
            return Ok((0, 0));
        }
        let id = self.next.fetch_add(1, Ordering::Relaxed);
        lock(&self.patterns).insert(id, pattern);
        Ok((id, groups as u64))
    }

    // x3 has the options, x4 and x5 the range, and x8 the greatest number of matches, or 0.
    // For each match, write the location and length of every group and then the flags to x6,
    // if all of them fit into its x7 words. Return the number of matches and the flags.
    fn matches(&self, guest: &Guest) -> Result<(u64, u64), BridgeError> {
        const ANCHORED: u64 = 4;
        const TRANSPARENT: u64 = 8;
        const NO_ANCHORING: u64 = 16;
        const HIT_END: u64 = 4;
        const REQUIRED_END: u64 = 8;
        const INTERNAL_ERROR: u64 = 16;
        const STOPPED_BY_CALLER: i32 = 66323; // U_REGEX_STOPPED_BY_CALLER in utypes.h
        unsafe extern "C" fn is_at_anchor(anchor: *const c_void, index: i64) -> i8 {
            // SAFETY: this is the cell below, which lives as long as the matcher.
            (index <= unsafe { &*anchor.cast::<Cell<i64>>() }.get()) as i8
        }

        let (options, from, size) = (guest.x(3), guest.x(4), guest.x(5));
        let (text, matcher) = (Self::text(guest)?, self.matcher(guest));
        let (Some(text), Some(matcher)) = (text, matcher) else {
            return Ok((0, INTERNAL_ERROR));
        };
        let length = text.len() as u64;
        if from > length || size > length - from {
            return Ok((0, INTERNAL_ERROR));
        }
        // An anchored match starts at the start of the range, and the next one at its end.
        let anchor = Cell::new(from as i64);
        let (re, mut status) = (matcher.0, 0);
        let (mut found, mut count) = (Vec::new(), 0);
        // SAFETY: the text and the anchor live longer than the last use of the matcher, and
        // the range is inside the text.
        unsafe {
            let groups = (self.groups)(re, &mut status);
            (self.limit)(re, 100_000, &mut status);
            (self.set_text)(re, text.as_ptr(), length as i32, &mut status);
            (self.region)(re, from as i32, (from + size) as i32, &mut status);
            (self.transparent)(re, (options & TRANSPARENT != 0) as i8, &mut status);
            (self.anchoring)(re, (options & NO_ANCHORING == 0) as i8, &mut status);
            if options & ANCHORED != 0 {
                let context = (&raw const anchor).cast();
                (self.ask_before_start)(re, Some(is_at_anchor), context, &mut status);
            }
            let flags = || {
                let mut status = 0;
                let hit_end = (self.hit_end)(re, &mut status) != 0;
                let required_end = (self.require_end)(re, &mut status) != 0;
                hit_end as u64 * HIT_END | required_end as u64 * REQUIRED_END
            };
            while status <= 0 && (self.find)(re, &mut status) != 0 && status <= 0 {
                if options & ANCHORED != 0 {
                    if (self.start)(re, 0, &mut status) as i64 > anchor.get() {
                        break;
                    }
                    anchor.set((self.end)(re, 0, &mut status) as i64);
                }
                for group in 0..=groups {
                    let start = (self.start)(re, group, &mut status);
                    let end = (self.end)(re, group, &mut status);
                    let is_found = start >= 0 && end >= start;
                    found.push(if is_found {
                        start as u64
                    } else {
                        i64::MAX as u64
                    });
                    found.push(if is_found { (end - start) as u64 } else { 0 });
                }
                found.push(flags());
                count += 1;
                if count == guest.x(8) {
                    break;
                }
            }
            if found.len() as u64 <= guest.x(7) {
                let bytes: Vec<u8> = found.iter().flat_map(|word| word.to_le_bytes()).collect();
                if !bytes.is_empty() && !guest.write(guest.x(6), &bytes) {
                    return Err(BridgeError::BadPointer {
                        function: "NSRegularExpression",
                        address: guest.x(6),
                    });
                }
            }
            let is_done = status <= 0 || status == STOPPED_BY_CALLER;
            Ok((count, if is_done { flags() } else { INTERNAL_ERROR }))
        }
    }

    // The text is the name of a group. Return its number, or -1.
    fn group(&self, guest: &Guest) -> Result<(u64, u64), BridgeError> {
        let (Some(name), Some(matcher)) = (Self::text(guest)?, self.matcher(guest)) else {
            return Ok((u64::MAX, 0));
        };
        let mut status = 0;
        // SAFETY: the name has the length that ICU gets.
        let group =
            unsafe { (self.group_named)(matcher.0, name.as_ptr(), name.len() as i32, &mut status) };
        let is_found = status <= 0 && group >= 0;
        Ok((if is_found { group as u64 } else { u64::MAX }, 0))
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
