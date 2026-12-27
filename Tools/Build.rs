use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn main() {
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    build_frostjit(&manifest);
    build_guest_libraries(&manifest);
}

/// Build the guest's system libraries, which `Source/SystemLibraries.rs`
/// embeds. They are ARM64 Mach-O code, so they need clang and lld whatever
/// compiler built the rest. Without them the files are empty and only programs
/// that bring all their own libraries run.
fn build_guest_libraries(manifest: &Path) {
    let available = |tool: &str| {
        Command::new(tool)
            .arg("--version")
            .output()
            .is_ok_and(|output| output.status.success())
    };
    let tools = available("clang") && available("ld64.lld");
    if !tools {
        println!(
            "cargo:warning=clang or ld64.lld is not installed; Mac programs that need libSystem will not start"
        );
    }
    println!("cargo:rerun-if-env-changed=PATH");

    // The folder in Source, the install name, and the libraries it uses,
    // which come before it.
    let libraries: [(&str, &str, &[&str]); 4] = [
        ("LibSystem", "/usr/lib/libSystem.B.dylib", &[]),
        ("LibObjc", "/usr/lib/libobjc.A.dylib", &["LibSystem"]),
        ("Sdl2", "libSDL2-2.0.0.dylib", &["LibSystem"]),
        (
            "Sdl2Mixer",
            "libSDL2_mixer-2.0.0.dylib",
            &["LibSystem", "Sdl2"],
        ),
    ];
    for (folder, install_name, uses) in libraries {
        let source = manifest.join("Source").join(folder);
        println!("cargo:rerun-if-changed={}", source.display());
        if tools {
            build_guest_library(&source, install_name, uses);
        } else {
            fs::write(guest_library(folder), b"").expect("write empty library");
        }
    }
}

fn guest_library(folder: &str) -> PathBuf {
    let out_dir = PathBuf::from(env::var_os("OUT_DIR").expect("OUT_DIR"));
    out_dir.join(folder).with_extension("dylib")
}

fn build_guest_library(source: &Path, install_name: &str, uses: &[&str]) {
    let library = guest_library(
        source
            .file_name()
            .and_then(|name| name.to_str())
            .expect("name"),
    );
    let objects_dir = library.with_extension("objects");
    fs::create_dir_all(&objects_dir).expect("create the folder for objects");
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
            .arg(file)
            .arg("-o")
            .arg(&object));
        objects.push(object);
    }
    run(Command::new("ld64.lld")
        .args([
            "-arch",
            "arm64",
            "-platform_version",
            "macos",
            "11.0",
            "14.0",
        ])
        .args(["-dylib", "-fixup_chains"])
        .args(["-install_name", install_name, "-o"])
        .arg(&library)
        .args(&objects)
        .args(uses.iter().map(|folder| guest_library(folder))));
}

fn run(command: &mut Command) {
    let status = command
        .status()
        .unwrap_or_else(|error| panic!("could not run {command:?}: {error}"));
    if !status.success() {
        panic!("{command:?} failed: {status}");
    }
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
