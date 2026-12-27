use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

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

    for library in &GUEST_LIBRARIES {
        let file = guest_library(library.name);
        if let Some(folder) = library.folder {
            let source = manifest.join("Source").join(folder);
            println!("cargo:rerun-if-changed={}", source.display());
        }
        if tools {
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
    /// The folder in `Source`. Without one, the library only re-exports.
    folder: Option<&'static str>,
    options: &'static [&'static str],
    /// The libraries it uses, which come before it.
    uses: &'static [&'static str],
    /// Libraries whose symbols programs also find in this one.
    reexports: &'static [&'static str],
}

const GUEST_LIBRARIES: [GuestLibrary; 14] = [
    GuestLibrary {
        name: "LibSystem",
        install_name: "/usr/lib/libSystem.B.dylib",
        folder: Some("LibSystem"),
        options: &[],
        uses: &[],
        reexports: &[],
    },
    GuestLibrary {
        name: "LibObjc",
        install_name: "/usr/lib/libobjc.A.dylib",
        folder: Some("LibObjc"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    // Programs expect some classes of Foundation in CoreFoundation. All of
    // them are there, and Foundation leads to it.
    GuestLibrary {
        name: "CoreFoundation",
        install_name: "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
        folder: Some("Foundation"),
        // Methods leave many arguments of Apple's interface unused.
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Foundation",
        install_name: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
        folder: None,
        options: &[],
        uses: &[],
        reexports: &["CoreFoundation", "LibObjc"],
    },
    GuestLibrary {
        name: "Metal",
        install_name: "/System/Library/Frameworks/Metal.framework/Versions/A/Metal",
        folder: Some("Bragi"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation"],
        reexports: &[],
    },
    GuestLibrary {
        name: "QuartzCore",
        install_name: "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore",
        folder: Some("QuartzCore"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation", "Metal"],
        reexports: &[],
    },
    GuestLibrary {
        name: "AppKit",
        install_name: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
        folder: Some("AppKit"),
        options: &["-fobjc-arc", "-Wno-unused-parameter"],
        uses: &["LibSystem", "LibObjc", "CoreFoundation", "QuartzCore"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Cocoa",
        install_name: "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
        folder: None,
        options: &[],
        uses: &[],
        // Instead of Foundation the two that it leads to: the linker does not
        // find a re-export behind another one.
        reexports: &["AppKit", "CoreFoundation", "LibObjc"],
    },
    GuestLibrary {
        name: "Zlib",
        install_name: "/usr/lib/libz.1.dylib",
        folder: Some("Zlib"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Iconv",
        install_name: "/usr/lib/libiconv.2.dylib",
        folder: Some("Iconv"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Curses",
        install_name: "/usr/lib/libncurses.5.4.dylib",
        folder: Some("Curses"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Edit",
        install_name: "/usr/lib/libedit.3.dylib",
        folder: Some("Edit"),
        options: &[],
        uses: &["LibSystem", "Curses"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Sdl2",
        install_name: "libSDL2-2.0.0.dylib",
        folder: Some("Sdl2"),
        options: &[],
        uses: &["LibSystem"],
        reexports: &[],
    },
    GuestLibrary {
        name: "Sdl2Mixer",
        install_name: "libSDL2_mixer-2.0.0.dylib",
        folder: Some("Sdl2Mixer"),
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
    let objects = match library.folder {
        Some(folder) => compile(
            &manifest.join("Source").join(folder),
            library.options,
            &file.with_extension("objects"),
        ),
        None => Vec::new(),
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
    for name in library.reexports {
        link.arg("-reexport_library").arg(guest_library(name));
    }
    run(&mut link);
}

/// Compile every C and Objective-C file of a folder.
fn compile(source: &Path, options: &[&str], objects_dir: &Path) -> Vec<PathBuf> {
    fs::create_dir_all(objects_dir).expect("create the folder for objects");
    let mut files: Vec<PathBuf> = fs::read_dir(source)
        .expect("read the library's folder")
        .map(|entry| entry.expect("read the library's folder").path())
        .filter(|path| {
            path.extension()
                .is_some_and(|extension| extension == "c" || extension == "m")
        })
        .collect();
    files.sort();
    let mut objects = Vec::new();
    for file in &files {
        let object = objects_dir
            .join(file.file_name().expect("file name"))
            .with_extension("o");
        run(Command::new("clang")
            // The baseline CPU with atomic instructions: FrostJIT does not
            // have all the newer ones of an Apple chip. With -march clang
            // would still use some of those.
            .args([
                "--target=arm64-apple-macos14",
                "-mcpu=generic+lse",
                "-std=c11",
                "-O2",
            ])
            // -ffreestanding also keeps memset from calling itself.
            .args(["-nostdlib", "-ffreestanding", "-fno-stack-protector"])
            // Exceptions go through callbacks, such as qsort's.
            .args(["-funwind-tables", "-fobjc-exceptions"])
            .arg("-Wno-unused-command-line-argument")
            .args(["-fvisibility=hidden", "-Wall", "-Wextra", "-c"])
            .args(options)
            .arg(file)
            .arg("-o")
            .arg(&object));
        objects.push(object);
    }
    objects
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
    let source = manifest.join("Source/Bragi/Host");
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
