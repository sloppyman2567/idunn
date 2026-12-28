use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::SystemTime;

fn main() {
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    // Before FrostJIT, which names the C++ library that both need.
    build_bragi(&manifest);
    build_frostjit(&manifest);
    build_guest_libraries(&manifest);
}

/// Build the guest's system libraries, which `Source/SystemLibraries.rs`
/// embeds. They are ARM64 Mach-O code, so they need clang and lld whatever
/// compiler built the rest. Without them the files are empty and only programs
/// that bring all their own libraries run.
fn build_guest_libraries(manifest: &Path) {
    let tools = available("clang") && available("ld64.lld");
    if !tools {
        println!(
            "cargo:warning=clang or ld64.lld is not installed; Mac programs that need libSystem will not start"
        );
    }
    println!("cargo:rerun-if-env-changed=PATH");

    let cxx = manifest.join("External/libcxx/src").is_dir()
        && manifest.join("External/libcxxabi/src").is_dir()
        && manifest.join("External/llvm-libc/shared").is_dir();
    if !cxx {
        println!(
            "cargo:warning=programs that use C++ will not run: External/libcxx is empty; run `git submodule update --init`"
        );
    }
    for path in CXX_INPUTS.iter().chain(&SQLITE_INPUTS) {
        println!("cargo:rerun-if-changed={path}");
    }

    for library in &GUEST_LIBRARIES {
        let file = guest_library(library.name);
        if let Sources::Folder(folder) = library.sources {
            let source = manifest.join("Source").join(folder);
            println!("cargo:rerun-if-changed={}", source.display());
        }
        let has_sources = cxx || !matches!(library.sources, Sources::Cxx(..));
        if tools && has_sources {
            build_guest_library(manifest, library, &file);
        } else {
            fs::write(file, b"").expect("write empty library");
        }
    }
}

fn available(tool: &str) -> bool {
    Command::new(tool)
        .arg("--version")
        .output()
        .is_ok_and(|output| output.status.success())
}

struct GuestLibrary {
    /// What `Source/SystemLibraries.rs` and `uses` call it.
    name: &'static str,
    install_name: &'static str,
    sources: Sources,
    options: &'static [&'static str],
    /// The libraries it uses, which come before it.
    uses: &'static [&'static str],
    /// Libraries whose symbols programs also find in this one.
    reexports: &'static [&'static str],
}

enum Sources {
    /// The library only re-exports.
    None,
    /// The C and Objective-C files of a folder in `Source`.
    Folder(&'static str),
    /// SQLite's one large file in `External`.
    Sqlite,
    /// The C++ files of folders in `External`, except for some.
    Cxx(&'static [&'static str], &'static [&'static str]),
}

const GUEST_LIBRARIES: [GuestLibrary; 30] = [
    GuestLibrary {
        name: "LibSystem",
        install_name: "/usr/lib/libSystem.B.dylib",
        sources: Sources::Folder("Libraries/LibSystem"),
        options: &[],
        uses: &[],
        reexports: &[],
    },
    GuestLibrary {
        name: "LibObjc",
        install_name: "/usr/lib/libobjc.A.dylib",
        sources: Sources::Folder("Libraries/LibObjc"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    // LLVM's C++ library. As on macOS, `new` and `delete` are in the lower half.
    GuestLibrary {
        name: "LibCxxAbi",
        install_name: "/usr/lib/libc++abi.dylib",
        sources: Sources::Cxx(
            &["libcxxabi/src"],
            // For programs without exceptions, and for systems whose C library
            // has no destructors for thread-local variables.
            &["cxa_noexception.cpp", "cxa_thread_atexit.cpp"],
        ),
        options: &[
            "-std=c++23",
            "-D_LIBCXXABI_BUILDING_LIBRARY",
            "-D_LIBCPP_ENABLE_CXX17_REMOVED_UNEXPECTED_FUNCTIONS",
        ],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "LibCxx",
        install_name: "/usr/lib/libc++.1.dylib",
        sources: Sources::Cxx(
            &["libcxx/src", "libcxx/src/filesystem", "libcxx/src/ryu"],
            // In the lower half, and in our libSystem.
            &["new.cpp", "int128_builtins.cpp"],
        ),
        options: &["-std=c++26", "-DLIBCXX_BUILDING_LIBCXXABI"],
        uses: &["LibSystem"],
        reexports: &["LibCxxAbi"],
    },
    // Programs expect some classes of Foundation in CoreFoundation. All of
    // them are there, and Foundation leads to it.
    GuestLibrary {
        name: "CoreFoundation",
        install_name: "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
        sources: Sources::Folder("Frameworks/Foundation"),
        // Methods leave many arguments of Apple's interface unused.
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Foundation",
        install_name: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
        sources: Sources::None,
        options: &[],
        uses: &[],
        reexports: &["CoreFoundation", "LibObjc"],
    },
    // On macOS the classes for web requests are here, and programs that Xcode
    // built look for them here.
    GuestLibrary {
        name: "CFNetwork",
        install_name: "/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork",
        sources: Sources::None,
        options: &[],
        uses: &[],
        reexports: &["CoreFoundation"],
    },
    GuestLibrary {
        name: "Security",
        install_name: "/System/Library/Frameworks/Security.framework/Versions/A/Security",
        sources: Sources::Folder("Frameworks/Security"),
        options: &["-fobjc-arc"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Network",
        install_name: "/System/Library/Frameworks/Network.framework/Versions/A/Network",
        sources: Sources::Folder("Frameworks/Network"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "AppTrackingTransparency",
        install_name: "/System/Library/Frameworks/AppTrackingTransparency.framework/Versions/A/AppTrackingTransparency",
        sources: Sources::Folder("Frameworks/AppTrackingTransparency"),
        options: &["-fobjc-arc"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "AuthenticationServices",
        install_name: "/System/Library/Frameworks/AuthenticationServices.framework/Versions/A/AuthenticationServices",
        sources: Sources::Folder("Frameworks/AuthenticationServices"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Metal",
        install_name: "/System/Library/Frameworks/Metal.framework/Versions/A/Metal",
        sources: Sources::Folder("Frameworks/Bragi"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "CoreGraphics",
        install_name: "/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics",
        sources: Sources::Folder("Frameworks/CoreGraphics"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "QuartzCore",
        install_name: "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore",
        sources: Sources::Folder("Frameworks/QuartzCore"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &[
            "LibSystem",
            "LibObjc",
            "CoreFoundation",
            "CoreGraphics",
            "Metal",
        ],
        reexports: &[],
    },
    GuestLibrary {
        name: "AppKit",
        install_name: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
        sources: Sources::Folder("Frameworks/AppKit"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &[
            "LibSystem",
            "LibObjc",
            "CoreFoundation",
            "CoreGraphics",
            "QuartzCore",
        ],
        reexports: &[],
    },
    GuestLibrary {
        name: "WebKit",
        install_name: "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit",
        sources: Sources::Folder("Frameworks/WebKit"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &[
            "LibSystem",
            "LibObjc",
            "CoreFoundation",
            "CoreGraphics",
            "QuartzCore",
            "AppKit",
        ],
        reexports: &[],
    },
    GuestLibrary {
        name: "CoreServices",
        install_name: "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
        sources: Sources::Folder("Frameworks/CoreServices"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Carbon",
        install_name: "/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
        sources: Sources::Folder("Frameworks/Carbon"),
        options: &["-fobjc-arc", "-Wno-four-char-constants"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation", "CoreGraphics"],
        reexports: &[],
    },
    GuestLibrary {
        name: "UIKit",
        install_name: "/System/Library/Frameworks/UIKit.framework/UIKit",
        sources: Sources::Folder("Frameworks/UIKit"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &[
            "LibSystem",
            "LibObjc",
            "CoreFoundation",
            "CoreGraphics",
            "QuartzCore",
        ],
        reexports: &[],
    },
    GuestLibrary {
        name: "AudioToolbox",
        install_name: "/System/Library/Frameworks/AudioToolbox.framework/Versions/A/AudioToolbox",
        sources: Sources::Folder("Frameworks/AudioToolbox"),
        options: &[
            "-fobjc-arc",
            "-Wno-unused-parameter",
            "-Wno-four-char-constants",
        ],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "AVFAudio",
        install_name: "/System/Library/Frameworks/AVFAudio.framework/Versions/A/AVFAudio",
        sources: Sources::Folder("Frameworks/AVFAudio"),
        options: &[
            "-fobjc-arc",
            "-Wno-unused-parameter",
            "-Wno-four-char-constants",
        ],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "AVFoundation",
        install_name: "/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation",
        sources: Sources::None,
        options: &[],
        uses: &["LibSystem"],
        reexports: &["AVFAudio"],
    },
    GuestLibrary {
        name: "Cocoa",
        install_name: "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
        sources: Sources::None,
        options: &[],
        uses: &[],
        // Instead of Foundation the two that it leads to: the linker does not
        // find a re-export behind another one.
        reexports: &["AppKit", "CoreFoundation", "LibObjc"],
    },
    GuestLibrary {
        name: "Zlib",
        install_name: "/usr/lib/libz.1.dylib",
        sources: Sources::Folder("Libraries/Zlib"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Iconv",
        install_name: "/usr/lib/libiconv.2.dylib",
        sources: Sources::Folder("Libraries/Iconv"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Sqlite",
        install_name: "/usr/lib/libsqlite3.dylib",
        sources: Sources::Sqlite,
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Curses",
        install_name: "/usr/lib/libncurses.5.4.dylib",
        sources: Sources::Folder("Libraries/Curses"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Edit",
        install_name: "/usr/lib/libedit.3.dylib",
        sources: Sources::Folder("Libraries/Edit"),
        options: &[],
        uses: &["LibSystem", "Curses"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Sdl2",
        install_name: "libSDL2-2.0.0.dylib",
        sources: Sources::Folder("Libraries/Sdl2"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Sdl2Mixer",
        install_name: "libSDL2_mixer-2.0.0.dylib",
        sources: Sources::Folder("Libraries/Sdl2Mixer"),
        options: &[],
        uses: &["LibSystem", "Sdl2"],
        reexports: &[],
    },
];

fn guest_library(name: &str) -> PathBuf {
    let out_dir = PathBuf::from(env::var_os("OUT_DIR").expect("OUT_DIR"));
    out_dir.join(name).with_extension("dylib")
}

fn build_guest_library(manifest: &Path, library: &GuestLibrary, file: &Path) {
    let objects_dir = file.with_extension("objects");
    let objects = match library.sources {
        Sources::Folder(folder) => {
            let files = files_in(&manifest.join("Source").join(folder), &["c", "m"]);
            compile(&files, &objects_dir, None, |command| {
                command.args(C_OPTIONS).args(library.options);
            })
        }
        Sources::Sqlite => {
            let files = [manifest.join("External/sqlite/sqlite3.c")];
            let changed = SQLITE_INPUTS
                .iter()
                .map(|path| last_change(&manifest.join(path)));
            compile(&files, &objects_dir, changed.max(), |command| {
                sqlite_options(command, manifest);
            })
        }
        Sources::Cxx(folders, except) => {
            let mut files = Vec::new();
            for folder in folders {
                files.extend(files_in(&manifest.join("External").join(folder), &["cpp"]));
            }
            files.retain(|file| !except.iter().any(|name| file.ends_with(name)));
            let changed = CXX_INPUTS
                .iter()
                .map(|path| last_change(&manifest.join(path)));
            compile(&files, &objects_dir, changed.max(), |command| {
                cxx_options(command, manifest);
                command.args(library.options);
            })
        }
        Sources::None => Vec::new(),
    };
    let mut link = Command::new("ld64.lld");
    link.args([
        "-arch",
        "arm64",
        "-platform_version",
        "macos",
        "11.0",
        "14.0",
    ])
    .args(["-dylib", "-fixup_chains"])
    .args(["-install_name", library.install_name, "-o"])
    .arg(file)
    .args(&objects)
    .args(library.uses.iter().map(|name| guest_library(name)));
    // Programs can replace functions such as malloc for all libraries, also for the calls that
    // libSystem makes itself, because it is many libraries on macOS.
    if library.install_name == "/usr/lib/libSystem.B.dylib" {
        link.arg("-interposable");
    }
    for name in library.reexports {
        link.arg("-reexport_library").arg(guest_library(name));
    }
    run(&mut link);
}

const C_OPTIONS: [&str; 8] = [
    "-std=c11",
    // -ffreestanding also keeps memset from calling itself.
    "-ffreestanding",
    // Exceptions go through callbacks, such as qsort's.
    "-funwind-tables",
    "-fobjc-exceptions",
    "-Wno-unused-command-line-argument",
    "-fvisibility=hidden",
    "-Wall",
    "-Wextra",
];

const SQLITE_INPUTS: [&str; 3] = [
    "External/sqlite",
    "Source/Libraries/Sqlite",
    "Source/Libraries/LibCxx/Include",
];

/// Its settings are in `Config.h`. It uses the headers that the C++ library has for the
/// C library of macOS, and a few more. Nothing comes from the host's own folders.
fn sqlite_options(command: &mut Command, manifest: &Path) {
    command
        .args(["-ffreestanding", "-funwind-tables", "-w"])
        .args(["-fvisibility=hidden", "-nostdlibinc", "-include"])
        .arg(manifest.join("Source/Libraries/Sqlite/Config.h"));
    for path in [
        "Source/Libraries/Sqlite/Include",
        "Source/Libraries/LibCxx/Include",
    ] {
        command.arg("-idirafter").arg(manifest.join(path));
    }
}

/// What the C++ library is made from.
const CXX_INPUTS: [&str; 7] = [
    "External/libcxx/include",
    "External/libcxx/src",
    "External/libcxxabi/include",
    "External/libcxxabi/src",
    "External/llvm-libc/shared",
    "External/llvm-libc/src/__support",
    "Source/Libraries/LibCxx",
];

/// `Source/Libraries/LibCxx` has what CMake would write and the headers of the C library.
/// Nothing comes from the host's own folders.
fn cxx_options(command: &mut Command, manifest: &Path) {
    command
        .args(["-funwind-tables", "-w"])
        .args(["-fvisibility=hidden", "-fvisibility-inlines-hidden"])
        .args(["-nostdinc++", "-nostdlibinc", "-D_LIBCPP_BUILDING_LIBRARY"]);
    for path in [
        "Source/Libraries/LibCxx/Config",
        "External/libcxx/include",
        "External/libcxxabi/include",
        "External/libcxx/src",
        "External/libcxx/src/include",
        "External/llvm-libc",
    ] {
        command.arg("-I").arg(manifest.join(path));
    }
    // After clang's own headers, which lead to these.
    command
        .arg("-idirafter")
        .arg(manifest.join("Source/Libraries/LibCxx/Include"));
}

fn files_in(folder: &Path, extensions: &[&str]) -> Vec<PathBuf> {
    let mut files: Vec<PathBuf> = fs::read_dir(folder)
        .expect("read the library's folder")
        .map(|entry| entry.expect("read the library's folder").path())
        .filter(|path| {
            path.extension()
                .is_some_and(|found| extensions.iter().any(|extension| found == *extension))
        })
        .collect();
    files.sort();
    files
}

/// When a file, or anything in a folder, was last changed.
fn last_change(path: &Path) -> SystemTime {
    let own = fs::metadata(path).and_then(|data| data.modified());
    let own = own.unwrap_or(SystemTime::now());
    let Ok(folder) = fs::read_dir(path) else {
        return own;
    };
    folder
        .map(|entry| last_change(&entry.expect("read an input folder").path()))
        .fold(own, SystemTime::max)
}

/// Compile files, several at a time. With `changed`, the time of the last change
/// to any input, objects that are newer stay.
fn compile(
    files: &[PathBuf],
    objects_dir: &Path,
    changed: Option<SystemTime>,
    options: impl Fn(&mut Command) + Sync,
) -> Vec<PathBuf> {
    fs::create_dir_all(objects_dir).expect("create the folder for objects");
    let object_for = |file: &PathBuf| {
        objects_dir
            .join(file.file_name().expect("file name"))
            .with_extension("o")
    };
    let is_current = |object: &Path| {
        let made = fs::metadata(object).and_then(|data| data.modified());
        changed.is_some_and(|changed| made.is_ok_and(|made| made > changed))
    };
    let next = AtomicUsize::new(0);
    let work = || {
        while let Some(file) = files.get(next.fetch_add(1, Ordering::Relaxed)) {
            let object = object_for(file);
            if is_current(&object) {
                continue;
            }
            let mut command = Command::new("clang");
            // The baseline CPU with atomic instructions: FrostJIT does not
            // have all the newer ones of an Apple chip. With -march clang
            // would still use some of those.
            command
                .args(["--target=arm64-apple-macos14", "-mcpu=generic+lse", "-O2"])
                .args(["-nostdlib", "-fno-stack-protector", "-c"]);
            options(&mut command);
            run(command.arg(file).arg("-o").arg(&object));
        }
    };
    let jobs = env::var("NUM_JOBS").ok().and_then(|jobs| jobs.parse().ok());
    std::thread::scope(|scope| {
        for _ in 0..jobs.unwrap_or(1) {
            scope.spawn(work);
        }
    });
    files.iter().map(object_for).collect()
}

fn run(command: &mut Command) {
    let status = command
        .status()
        .unwrap_or_else(|error| panic!("could not run {command:?}: {error}"));
    if !status.success() {
        panic!("{command:?} failed: {status}");
    }
}

/// Build the host's half of Metal with Indium. It needs CMake, LLVM and the
/// Vulkan headers. Without them everything else still works.
fn build_bragi(manifest: &Path) {
    println!("cargo:rustc-check-cfg=cfg(idunn_metal)");
    let indium = manifest.join("External").join("indium");
    let source = manifest.join("Source/Frameworks/Bragi/Host");
    for path in [
        "CMakeLists.txt",
        "cmake",
        "src",
        "include",
        "private-include",
    ] {
        println!("cargo:rerun-if-changed=External/indium/{path}");
    }
    for name in ["VULKAN_SDK", "LLVM_DIR", "CMAKE_PREFIX_PATH"] {
        println!("cargo:rerun-if-env-changed={name}");
    }
    let warn = |reason: &str| {
        println!("cargo:warning=programs that use Metal will not run: {reason} (see README.md)");
    };
    if !indium.join("CMakeLists.txt").is_file() {
        return warn("External/indium is empty; run `git submodule update --init`");
    }
    if !available("cmake") {
        return warn("cmake is not installed");
    }

    let folder = guest_library("Bragi").with_extension("host");
    // It remembers where it found things, which may be somewhere else by now.
    let _ = fs::remove_file(folder.join("CMakeCache.txt"));
    let configured = Command::new("cmake")
        .arg("-S")
        .arg(&source)
        .arg("-B")
        .arg(&folder)
        .arg("-DCMAKE_BUILD_TYPE=Release")
        .arg(format!("-DINDIUM={}", indium.display()))
        .output()
        .expect("run cmake");
    if !configured.status.success() {
        let errors = String::from_utf8_lossy(&configured.stderr);
        // Such as "Could NOT find Vulkan (missing: Vulkan_INCLUDE_DIR)".
        let reason = errors
            .lines()
            .map(str::trim)
            .find(|line| line.starts_with("Could") || line.starts_with("No working"));
        return warn(reason.unwrap_or("cmake could not prepare Indium"));
    }
    let jobs = env::var("NUM_JOBS").unwrap_or_else(|_| "1".to_string());
    run(Command::new("cmake").arg("--build").arg(&folder).args([
        "--target",
        "bragi",
        "--parallel",
        &jobs,
    ]));
    println!("cargo:rustc-cfg=idunn_metal");
    println!("cargo:rustc-link-search=native={}", folder.display());
    println!("cargo:rustc-link-lib=static=bragi");
}

fn build_frostjit(manifest: &Path) {
    let submodule = manifest.join("External").join("frostjit");
    let makefile = submodule.join("Makefile");

    println!("cargo:rerun-if-changed=Tools/Build.rs");
    println!("cargo:rerun-if-changed=External/frostjit/Makefile");
    println!("cargo:rerun-if-changed=External/frostjit/frostjit.mk");
    // Cargo scans directories recursively, so a submodule update reruns make.
    println!("cargo:rerun-if-changed=External/frostjit/Source");
    println!("cargo:rerun-if-changed=External/frostjit/Include");

    if !makefile.is_file() {
        panic!(
            "missing FrostJIT submodule at {}; run `git submodule update --init --recursive`",
            submodule.display()
        );
    }

    let jobs = env::var("NUM_JOBS").unwrap_or_else(|_| "1".to_string());
    // FrostJIT's Makefile sets CXXFLAGS with `?=`, including its own -I flags,
    // so an exported CXXFLAGS (common in distro package builds and CI) breaks
    // the build. Its debug profile adds sanitizers that would not link here.
    let status = Command::new("make")
        .env_remove("CXXFLAGS")
        .arg("-C")
        .arg(&submodule)
        .arg("-j")
        .arg(&jobs)
        .arg("frostlib")
        .arg("BUILD_PROFILE=release")
        .arg("BUILD_DIR=build/idunn")
        .status()
        .unwrap_or_else(|error| panic!("could not run make for FrostJIT: {error}"));

    if !status.success() {
        panic!("building libfrostjit.a failed: {status}");
    }

    let library_dir = submodule.join("build").join("idunn");
    println!("cargo:rustc-link-search=native={}", library_dir.display());
    println!("cargo:rustc-link-lib=static=frostjit");
    println!("cargo:rustc-link-lib=dylib=stdc++");
    println!("cargo:rustc-link-lib=dylib=pthread");
    println!("cargo:rustc-link-lib=dylib=dl");
    println!("cargo:rustc-link-lib=dylib=m");
}
