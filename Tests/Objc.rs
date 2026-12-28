#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use idunn::runner::{RunMode, run_macho_with_args};
use idunn::system_libraries::{LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, run_tool};

fn build(dir: &TestDir, source: &str, optimization: &str, link: &[&str]) -> Option<PathBuf> {
    // This one handles classes as plain structures.
    let counting = match source {
        "SwiftClasses.m" => "-fno-objc-arc",
        _ => "-fobjc-arc",
    };
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("Fixtures")
        .join(source);
    let compile = [counting, "-fobjc-exceptions", optimization];
    build_with(dir, &source, &[LIBOBJC, LIBSYSTEM], &compile, link)
}

/// Run a fixture that returns 42, and once more with an argument, which makes
/// it end with `message` and SIGABRT.
fn check(source: &str, message: &str) {
    // The two kinds of method lists, and code with and without optimization.
    let variants = [
        ("-O2", "-objc_relative_method_lists"),
        ("-O0", "-no_objc_relative_method_lists"),
    ];
    for (optimization, lists) in variants {
        let dir = TestDir::new("objc");
        let Some(program) = build(&dir, source, optimization, &[lists]) else {
            return;
        };
        let status = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .status()
            .expect("run idunn");
        assert_eq!(status.code(), Some(42), "{optimization} {lists}");

        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .args([program.as_os_str(), "end".as_ref()])
            .output()
            .expect("run idunn");
        let text = String::from_utf8_lossy(&output.stderr);
        assert!(text.contains(message), "{text}");
        assert_eq!(output.status.signal(), Some(6));
    }
}

#[test]
fn runs_objective_c_programs() {
    check(
        "Objc.m",
        "-[Dog neverAdded]: unrecognized selector sent to 0x",
    );
}

#[test]
fn runs_programs_that_throw() {
    check(
        "ObjcExceptions.m",
        "nobody catches an exception of class Special",
    );
}

#[test]
fn makes_classes_as_swift_does() {
    check(
        "SwiftClasses.m",
        "-[Game.Player neverAdded]: unrecognized selector sent to 0x",
    );
}

#[test]
fn tells_of_an_exception_of_another_language() {
    let dir = TestDir::new("objc-foreign");
    let Some(program) = build(&dir, "ObjcExceptions.m", "-O2", &[]) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .args(["two", "words"])
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stderr);
    let message = "nobody catches an exception of another language";
    assert!(text.contains(message), "{text}");
}

#[test]
fn throws_in_the_interpreter() {
    let dir = TestDir::new("objc-interpreter");
    let Some(program) = build(&dir, "ObjcExceptions.m", "-O2", &[]) else {
        return;
    };
    let bytes = fs::read(&program).expect("read program");
    let args = [b"Program".to_vec()];
    let result = run_macho_with_args(&bytes, RunMode::Interpreter, &args, &[]);
    assert_eq!(result.expect("program should run").exit_code, 42);
}

/// A library's class has grown since the program was compiled, so the program's
/// variables have to move.
#[test]
fn moves_variables_of_subclasses() {
    let dir = TestDir::new("objc-grown");
    let interface = "__attribute__((objc_root_class)) @interface NSObject { Class isa; }
        + (id)new; @end
        @interface Base : NSObject { long a; VARIABLES } - (void)fill; @end\n";
    let library = "@implementation Base - (void)fill {
        __builtin_memset((__bridge void *)self + 8, 0xff, SIZE); } @end\n";
    let main = "@interface Child : Base { char x; double y; } @property(strong) id kept; @end
        @implementation Child
        - (int)check { x = 1; y = 2; self.kept = [NSObject new]; [self fill];
            return x == 1 && y == 2 && self.kept ? 42 : 1; } @end
        int main(void) { return [[Child new] check]; }\n";
    let main_source = dir.path().join("Main.m");
    fs::write(&main_source, interface.replace("VARIABLES", "") + main).expect("write source");
    let old = dir.path().join("Old.m");
    let old_source = interface.replace("VARIABLES", "") + &library.replace("SIZE", "8");
    fs::write(&old, old_source).expect("write source");
    let new = dir.path().join("New.m");
    let new_source =
        interface.replace("VARIABLES", "char more[37];") + &library.replace("SIZE", "45");
    fs::write(&new, new_source).expect("write source");

    let base = dir.path().join("libBase.dylib");
    let link_base = |source: &Path| {
        let object = source.with_extension("o");
        run_tool(
            Command::new("clang")
                .args(["--target=arm64-apple-macos14", "-fobjc-arc", "-O2", "-c"])
                .args(["-ffreestanding", "-Wno-objc-root-class"])
                .arg(source)
                .arg("-o")
                .arg(&object),
        );
        run_tool(
            Command::new("ld64.lld")
                .args(["-arch", "arm64", "-dylib"])
                .args(["-platform_version", "macos", "14.0", "14.0"])
                .args(["-install_name", "@executable_path/libBase.dylib", "-o"])
                .args([&base, &object])
                .args(["libobjc.A.dylib", "libSystem.B.dylib"].map(|name| dir.path().join(name))),
        );
    };
    // This also writes our libraries into the folder.
    if build(&dir, "ObjcExceptions.m", "-O2", &[]).is_none() {
        return;
    }
    link_base(&old);
    let base_name = base.to_str().expect("path");
    let compile = ["-fobjc-arc", "-O2"];
    let libraries = [LIBOBJC, LIBSYSTEM];
    let program = build_with(&dir, &main_source, &libraries, &compile, &[base_name]);
    let program = program.expect("the tools are there");
    let run = || {
        let status = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .status()
            .expect("run idunn");
        status.code()
    };
    assert_eq!(run(), Some(42));
    link_base(&new);
    assert_eq!(run(), Some(42));
}
