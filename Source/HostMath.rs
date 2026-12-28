//! The functions of `<math.h>` that the host computes for the guest.
//!
//! The guest's libSystem (`Source/Libraries/LibSystem/Math.c`) traps with `svc #0x4e`, a
//! function number in x16 and the bits of the arguments in x0 and x1. The bits
//! of the result come back in x0.

use std::ffi::c_int;

use Function::{One, Two, Whole};

pub const SVC_IMMEDIATE: u16 = 0x4e;

enum Function {
    One(unsafe extern "C" fn(f64) -> f64),
    Two(unsafe extern "C" fn(f64, f64) -> f64),
    Whole(unsafe extern "C" fn(c_int, f64) -> f64),
}

/// In the order of `Source/Libraries/LibSystem/Math.def`, with `lgamma` after them.
static FUNCTIONS: [(&str, Function); 35] = [
    ("acos", One(acos)),
    ("acosh", One(acosh)),
    ("asin", One(asin)),
    ("asinh", One(asinh)),
    ("atan", One(atan)),
    ("atanh", One(atanh)),
    ("cbrt", One(cbrt)),
    ("cos", One(cos)),
    ("cosh", One(cosh)),
    ("erf", One(erf)),
    ("erfc", One(erfc)),
    ("exp", One(exp)),
    ("exp2", One(exp2)),
    ("expm1", One(expm1)),
    ("j0", One(j0)),
    ("j1", One(j1)),
    ("log", One(log)),
    ("log10", One(log10)),
    ("log1p", One(log1p)),
    ("log2", One(log2)),
    ("sin", One(sin)),
    ("sinh", One(sinh)),
    ("tan", One(tan)),
    ("tanh", One(tanh)),
    ("tgamma", One(tgamma)),
    ("y0", One(y0)),
    ("y1", One(y1)),
    ("atan2", Two(atan2)),
    ("fmod", Two(fmod)),
    ("hypot", Two(hypot)),
    ("pow", Two(pow)),
    ("remainder", Two(remainder)),
    ("jn", Whole(jn)),
    ("yn", Whole(yn)),
    ("lgamma", One(lgamma)),
];

/// `None` for a function number that does not exist.
pub fn call(number: u64, first: u64, second: u64) -> Option<u64> {
    let (_, function) = FUNCTIONS.get(usize::try_from(number).ok()?)?;
    let (x, y) = (f64::from_bits(first), f64::from_bits(second));
    // SAFETY: these functions take every value and no pointers.
    let result = unsafe {
        match function {
            One(function) => function(x),
            Two(function) => function(x, y),
            Whole(function) => function(first as c_int, y),
        }
    };
    // x86 makes negative NaNs where ARM makes positive ones.
    Some(if result.is_nan() {
        f64::NAN.to_bits()
    } else {
        result.to_bits()
    })
}

unsafe extern "C" {
    fn acos(x: f64) -> f64;
    fn acosh(x: f64) -> f64;
    fn asin(x: f64) -> f64;
    fn asinh(x: f64) -> f64;
    fn atan(x: f64) -> f64;
    fn atanh(x: f64) -> f64;
    fn cbrt(x: f64) -> f64;
    fn cos(x: f64) -> f64;
    fn cosh(x: f64) -> f64;
    fn erf(x: f64) -> f64;
    fn erfc(x: f64) -> f64;
    fn exp(x: f64) -> f64;
    fn exp2(x: f64) -> f64;
    fn expm1(x: f64) -> f64;
    fn j0(x: f64) -> f64;
    fn j1(x: f64) -> f64;
    fn log(x: f64) -> f64;
    fn log10(x: f64) -> f64;
    fn log1p(x: f64) -> f64;
    fn log2(x: f64) -> f64;
    fn sin(x: f64) -> f64;
    fn sinh(x: f64) -> f64;
    fn tan(x: f64) -> f64;
    fn tanh(x: f64) -> f64;
    fn tgamma(x: f64) -> f64;
    fn y0(x: f64) -> f64;
    fn y1(x: f64) -> f64;
    fn atan2(x: f64, y: f64) -> f64;
    fn fmod(x: f64, y: f64) -> f64;
    fn hypot(x: f64, y: f64) -> f64;
    fn pow(x: f64, y: f64) -> f64;
    fn remainder(x: f64, y: f64) -> f64;
    fn jn(n: c_int, x: f64) -> f64;
    fn yn(n: c_int, x: f64) -> f64;
    fn lgamma(x: f64) -> f64;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn has_the_order_of_the_guests_list() {
        let list = include_str!("Libraries/LibSystem/Math.def");
        let guest = list.lines().filter_map(|line| {
            let (kind, name) = line.strip_suffix(')')?.split_once('(')?;
            matches!(kind, "ONE" | "TWO" | "WHOLE").then(|| (kind, name))
        });
        let host = FUNCTIONS.iter().map(|(name, function)| match function {
            One(_) => ("ONE", *name),
            Two(_) => ("TWO", *name),
            Whole(_) => ("WHOLE", *name),
        });
        assert!(guest.chain([("ONE", "lgamma")]).eq(host));
    }
}
