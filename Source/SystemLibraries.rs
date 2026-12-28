//! The libraries that Idunn brings itself.
//!
//! macOS keeps its libraries in one large cache, not as files, so programs
//! only name them. SDL2 is not part of macOS, but a program's own copy draws
//! through Cocoa and Metal, while ours uses the host's SDL2. `Tools/Build.rs`
//! compiles them from the folders in `Source/`, and SQLite and the C++ library from
//! `External/`.

pub const LIBSYSTEM: &str = "/usr/lib/libSystem.B.dylib";
pub const LIBOBJC: &str = "/usr/lib/libobjc.A.dylib";
pub const LIBCXX: &str = "/usr/lib/libc++.1.dylib";
pub const LIBCXXABI: &str = "/usr/lib/libc++abi.dylib";
pub const LIBZ: &str = "/usr/lib/libz.1.dylib";
pub const LIBICONV: &str = "/usr/lib/libiconv.2.dylib";
pub const LIBSQLITE: &str = "/usr/lib/libsqlite3.dylib";
pub const LIBNCURSES: &str = "/usr/lib/libncurses.5.4.dylib";
pub const LIBEDIT: &str = "/usr/lib/libedit.3.dylib";
pub const METAL: &str = "/System/Library/Frameworks/Metal.framework/Versions/A/Metal";
pub const CORE_FOUNDATION: &str =
    "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation";
pub const SECURITY: &str = "/System/Library/Frameworks/Security.framework/Versions/A/Security";
pub const NETWORK: &str = "/System/Library/Frameworks/Network.framework/Versions/A/Network";
pub const APP_TRACKING_TRANSPARENCY: &str = "/System/Library/Frameworks/AppTrackingTransparency.framework/Versions/A/AppTrackingTransparency";
pub const AUTHENTICATION_SERVICES: &str =
    "/System/Library/Frameworks/AuthenticationServices.framework/Versions/A/AuthenticationServices";
pub const FOUNDATION: &str =
    "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation";
/// Only leads to CoreFoundation, which has its classes here.
pub const CF_NETWORK: &str = "/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork";
pub const QUARTZ_CORE: &str =
    "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore";
pub const APPKIT: &str = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit";
pub const WEBKIT: &str = "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit";
pub const CARBON: &str = "/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon";
pub const CORE_SERVICES: &str =
    "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices";
/// Only iOS has it, so there is no `Versions` in the name.
pub const UIKIT: &str = "/System/Library/Frameworks/UIKit.framework/UIKit";
pub const CORE_GRAPHICS: &str =
    "/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics";
pub const AUDIO_TOOLBOX: &str =
    "/System/Library/Frameworks/AudioToolbox.framework/Versions/A/AudioToolbox";
pub const AVF_AUDIO: &str = "/System/Library/Frameworks/AVFAudio.framework/Versions/A/AVFAudio";
/// Only leads to AVFAudio.
pub const AV_FOUNDATION: &str =
    "/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation";
pub const COCOA: &str = "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa";

macro_rules! guest_library {
    ($name:literal) => {
        include_bytes!(concat!(env!("OUT_DIR"), "/", $name, ".dylib"))
    };
}
/// Used only under their full names.
static AT_PATH: [(&str, &[u8]); 28] = [
    (LIBSYSTEM, guest_library!("LibSystem")),
    (LIBOBJC, guest_library!("LibObjc")),
    (LIBCXX, guest_library!("LibCxx")),
    (LIBCXXABI, guest_library!("LibCxxAbi")),
    (LIBZ, guest_library!("Zlib")),
    (LIBICONV, guest_library!("Iconv")),
    (LIBSQLITE, guest_library!("Sqlite")),
    (LIBNCURSES, guest_library!("Curses")),
    (LIBEDIT, guest_library!("Edit")),
    (CORE_FOUNDATION, guest_library!("CoreFoundation")),
    (SECURITY, guest_library!("Security")),
    (NETWORK, guest_library!("Network")),
    (
        APP_TRACKING_TRANSPARENCY,
        guest_library!("AppTrackingTransparency"),
    ),
    (
        AUTHENTICATION_SERVICES,
        guest_library!("AuthenticationServices"),
    ),
    (FOUNDATION, guest_library!("Foundation")),
    (CF_NETWORK, guest_library!("CFNetwork")),
    (METAL, guest_library!("Metal")),
    (QUARTZ_CORE, guest_library!("QuartzCore")),
    (APPKIT, guest_library!("AppKit")),
    (WEBKIT, guest_library!("WebKit")),
    (CARBON, guest_library!("Carbon")),
    (CORE_SERVICES, guest_library!("CoreServices")),
    (UIKIT, guest_library!("UIKit")),
    (CORE_GRAPHICS, guest_library!("CoreGraphics")),
    (AUDIO_TOOLBOX, guest_library!("AudioToolbox")),
    (AVF_AUDIO, guest_library!("AVFAudio")),
    (AV_FOUNDATION, guest_library!("AVFoundation")),
    (COCOA, guest_library!("Cocoa")),
];
/// Used whatever folder the program expects them in.
static ANYWHERE: [(&str, &[u8]); 2] = [
    ("libSDL2-2.0.0.dylib", guest_library!("Sdl2")),
    ("libSDL2_mixer-2.0.0.dylib", guest_library!("Sdl2Mixer")),
];

/// The full name for a short one such as `/usr/lib/libz.dylib`, which is a link
/// on macOS. Programs use those for `dlopen`.
pub fn versioned_name(name: &str) -> Option<&'static str> {
    let stem = name.strip_suffix("dylib")?;
    let mut names = AT_PATH.iter().map(|(known, _)| *known);
    names.find(|known| known.starts_with(stem) && known.ends_with(".dylib"))
}

/// iOS has no `Versions` folder in its frameworks.
fn ios_name(name: &str) -> Option<String> {
    let (framework, rest) = name.split_once("/Versions/")?;
    let (_, file) = rest.split_once('/')?;
    Some(format!("{framework}/{file}"))
}

/// Our library for a library name, with the name it is loaded under. `None`
/// if it is not one of ours, or if it could not be built because a compiler
/// was missing.
pub fn find(name: &str) -> Option<(&'static str, &'static [u8])> {
    let file_name = name.rsplit('/').next().unwrap_or(name);
    let at_path = AT_PATH
        .iter()
        .find(|(known, _)| *known == name || ios_name(known).as_deref() == Some(name));
    let anywhere = || ANYWHERE.iter().find(|(known, _)| *known == file_name);
    let (name, file) = *at_path.or_else(anywhere)?;
    (!file.is_empty()).then_some((name, file))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frameworks_have_two_names() {
        let ios = "/System/Library/Frameworks/Foundation.framework/Foundation";
        assert_eq!(ios_name(FOUNDATION).as_deref(), Some(ios));
        assert_eq!(ios_name(LIBSYSTEM), None);
    }

    #[test]
    fn libraries_have_short_names() {
        assert_eq!(versioned_name("/usr/lib/libz.dylib"), Some(LIBZ));
        assert_eq!(versioned_name("/usr/lib/libSystem.dylib"), Some(LIBSYSTEM));
        assert_eq!(versioned_name("/usr/lib/lib.dylib"), None);
    }
}
