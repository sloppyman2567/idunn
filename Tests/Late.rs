#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, run_tool, write_root};

/// Where an app has its parts, below its folder.
struct Shape {
    info: &'static str,
    program: &'static str,
    resources: &'static str,
    frameworks: &'static str,
    /// Where a framework has its library and its Info.plist.
    library: &'static str,
    library_info: &'static str,
}

const IOS: Shape = Shape {
    info: "",
    program: "",
    resources: "",
    frameworks: "Frameworks",
    library: "",
    library_info: "",
};
const MACOS: Shape = Shape {
    info: "Contents",
    program: "Contents/MacOS",
    resources: "Contents/Resources",
    frameworks: "Contents/Frameworks",
    library: "Versions/A",
    library_info: "Versions/A/Resources",
};

fn write(folder: &Path, name: &str, text: &str) {
    let file = folder.join(name);
    fs::create_dir_all(file.parent().expect("a folder")).expect("create folder");
    fs::write(file, text).expect("write file");
}

fn property_list(entries: &str) -> String {
    format!("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict>{entries}</dict></plist>")
}

fn info(name: &str, identifier: &str) -> String {
    property_list(&format!(
        "<key>CFBundleExecutable</key><string>{name}</string>\
         <key>CFBundleIdentifier</key><string>org.example.{identifier}</string>\
         <key>Number</key><integer>3</integer>"
    ))
}

/// Build a library from `Fixtures/Late.m`. `needs` are other libraries.
fn build_library(
    dir: &TestDir,
    part: &str,
    target: &str,
    name: &str,
    file: &Path,
    needs: &[&Path],
) {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Late.m");
    let object = dir.path().join(format!("{part}.o"));
    run_tool(
        Command::new("clang")
            .arg(format!("--target=arm64-apple-macos{target}"))
            .args([
                "-mcpu=generic+lse",
                "-nostdlib",
                "-ffreestanding",
                "-fno-builtin",
            ])
            .args(["-fobjc-arc", "-fobjc-exceptions", "-O1", "-c"])
            .arg(format!("-D{part}"))
            .arg(&source)
            .arg("-o")
            .arg(&object),
    );
    fs::create_dir_all(file.parent().expect("a folder")).expect("create folder");
    let system = [FOUNDATION, LIBSYSTEM];
    let system = system.map(|name| dir.path().join(name.rsplit('/').next().expect("a name")));
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-dylib", "-undefined", "dynamic_lookup"])
            .args(["-platform_version", "macos", target, target])
            .arg("-syslibroot")
            .arg(dir.path())
            .args(["-install_name", name, "-o"])
            .arg(file)
            .arg(&object)
            .args(needs)
            .args(system),
    );
}

fn build_app(dir: &TestDir, shape: &Shape, target: &str) -> Option<PathBuf> {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Late.m");
    let app = dir.path().join("Example.app");
    let frameworks = app.join(shape.frameworks);
    let link = [
        "-syslibroot",
        &write_root(dir, &[CORE_FOUNDATION, LIBOBJC]),
        "-rpath",
        "@executable_path/Frameworks",
        "-rpath",
        "@executable_path/../Frameworks",
    ];
    let libraries = [FOUNDATION, LIBSYSTEM];
    let options = ["-fobjc-arc", "-fobjc-exceptions", "-O2"];
    let built = build_with(dir, &source, &libraries, &options, &link)?;
    let program = app.join(shape.program).join("Program");
    fs::create_dir_all(program.parent().expect("a folder")).expect("create folder");
    fs::rename(built, &program).expect("move program");

    let deep = frameworks.join("libDeep.dylib");
    build_library(dir, "DEEP", target, "@rpath/libDeep.dylib", &deep, &[]);
    let late = frameworks.join("Late.framework");
    let library = late.join(shape.library).join("Late");
    build_library(dir, "LATE", target, "@rpath/Late", &library, &[&deep]);
    write(
        &late.join(shape.library_info),
        "Info.plist",
        &info("Late", "late"),
    );
    if !shape.library.is_empty() {
        std::os::unix::fs::symlink("A", late.join("Versions/Current")).expect("link");
    }
    // Linked against a library with the same name as Late that had it all.
    let complete = dir.path().join("Complete.dylib");
    build_library(dir, "DEEP", target, "@rpath/Late", &complete, &[]);
    let broken = frameworks.join("Broken.framework");
    let library = broken.join("Broken");
    build_library(
        dir,
        "BROKEN",
        target,
        "@rpath/Broken",
        &library,
        &[&complete],
    );
    write(&broken, "Info.plist", &info("Broken", "broken"));

    write(&app.join(shape.info), "Info.plist", &info("Program", "app"));
    let resources = app.join(shape.resources);
    write(&resources, "Text.txt", "hello");
    write(&resources, "Folder/Inner.txt", "inner");
    write(&resources, "de.lproj/Own.txt", "own");
    write(&resources, "en.lproj/Own.txt", "own");
    let strings = property_list("<key>yes</key><string>ja</string>");
    write(&resources, "de.lproj/Localizable.strings", &strings);
    Some(program)
}

fn run(shape: &Shape, target: &str) {
    let dir = TestDir::new("late");
    let Some(program) = build_app(&dir, shape, target) else {
        return;
    };
    let app = dir.path().join("Example.app");
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(app.canonicalize().expect("find app"))
        .env_remove("LC_ALL")
        .env_remove("LC_MESSAGES")
        .env("LANG", "de_AT.UTF-8")
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{target}: {text}");
}

#[test]
fn an_ios_app_loads_a_framework() {
    run(&IOS, "14.0");
}

/// With the older format of fixups.
#[test]
fn a_macos_app_loads_a_framework() {
    run(&MACOS, "11.0");
}
