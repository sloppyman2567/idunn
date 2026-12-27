use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn main() {
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    build_frostjit(&manifest);
    build_libsystem(&manifest);
}

/// Build the guest's libSystem, which `Source/SystemLibraries.rs` embeds.
/// It is ARM64 Mach-O code, so it needs clang and lld whatever compiler built
/// the rest. Without them the file is empty and only programs that bring all
/// their own libraries run.
fn build_libsystem(manifest: &Path) {
    let source = manifest.join("Source").join("LibSystem");
    let out_dir = PathBuf::from(env::var_os("OUT_DIR").expect("OUT_DIR"));
    let library = out_dir.join("libSystem.B.dylib");
    println!("cargo:rerun-if-changed={}", source.display());
    println!("cargo:rerun-if-env-changed=PATH");

    let available = |tool: &str| {
        Command::new(tool)
            .arg("--version")
            .output()
            .is_ok_and(|output| output.status.success())
    };
    if !available("clang") || !available("ld64.lld") {
        println!(
            "cargo:warning=clang or ld64.lld is not installed; Mac programs that need libSystem will not start"
        );
        fs::write(&library, b"").expect("write empty libSystem");
        return;
    }

    let mut files: Vec<PathBuf> = fs::read_dir(&source)
        .expect("read Source/LibSystem")
        .map(|entry| entry.expect("read Source/LibSystem").path())
        .filter(|path| path.extension().is_some_and(|extension| extension == "c"))
        .collect();
    files.sort();
    let mut objects = Vec::new();
    for file in &files {
        let object = out_dir
            .join(file.file_name().expect("file name"))
            .with_extension("o");
        run(Command::new("clang")
            // The baseline CPU: FrostJIT does not have the newer
            // instructions clang would use for an Apple chip.
            .args([
                "--target=arm64-apple-macos14",
                "-march=armv8-a",
                "-std=c11",
                "-O2",
            ])
            // -ffreestanding also keeps memset from calling itself.
            .args(["-nostdlib", "-ffreestanding", "-fno-stack-protector"])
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
        .args(["-install_name", "/usr/lib/libSystem.B.dylib", "-o"])
        .arg(&library)
        .args(&objects));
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
        .arg("BUILD_DIR=build/machcompat")
        .status()
        .unwrap_or_else(|error| panic!("could not run make for FrostJIT: {error}"));

    if !status.success() {
        panic!("building libfrostjit.a failed: {status}");
    }

    let library_dir = submodule.join("build").join("machcompat");
    println!("cargo:rustc-link-search=native={}", library_dir.display());
    println!("cargo:rustc-link-lib=static=frostjit");
    println!("cargo:rustc-link-lib=dylib=stdc++");
    println!("cargo:rustc-link-lib=dylib=pthread");
    println!("cargo:rustc-link-lib=dylib=dl");
    println!("cargo:rustc-link-lib=dylib=m");
}
