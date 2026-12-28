#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use idunn::loader::LoadError;
use idunn::macho::{self, MachOError};
use idunn::missing::Missing;
use idunn::runner::{RunError, RunMode, RunResult, run_macho_file};
use idunn::system_libraries::{self, LIBSYSTEM};
use support::{TestDir, run_tool, tool_available, universal};

/// The oldest macOS version to support. It decides the fixup format: opcodes
/// up to macOS 12, chained fixups from 13 on.
const TARGETS: [&str; 2] = ["11.0", "14.0"];

/// Compile `Fixtures/Dynamic/{name}.c` and link it with `link_args`.
fn build(name: &str, target: &str, output: &Path, link_args: &[&str]) {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("Fixtures/Dynamic")
        .join(format!("{name}.c"));
    let object = output.with_extension("o");
    run_tool(
        Command::new("clang")
            .arg(format!("--target=arm64-apple-macos{target}"))
            .args(["-nostdlib", "-ffreestanding"])
            .args(["-fno-stack-protector", "-O1", "-c"])
            .arg(&source)
            .arg("-o")
            .arg(&object),
    );
    let mut link = Command::new("ld64.lld");
    link.args(["-arch", "arm64"])
        .args(["-platform_version", "macos", target, target])
        .args(link_args)
        .arg("-o")
        .arg(output)
        .arg(&object);
    // Lazy binds refer to dyld_stub_binder in libSystem.
    if target == "11.0" {
        let library = output.with_extension("libSystem");
        let (_, file) =
            system_libraries::find(LIBSYSTEM).expect("libSystem is built with clang and lld");
        fs::write(&library, file).expect("write libSystem");
        link.arg(&library);
    }
    run_tool(&mut link);
}

struct App {
    dir: TestDir,
    program: PathBuf,
    target: &'static str,
}

impl App {
    /// `App/Program` finds Middle and Optional through its `LC_RPATH`, and
    /// Middle finds Base next to itself.
    fn build(target: &'static str) -> Option<Self> {
        if !tool_available("clang") || !tool_available("ld64.lld") {
            eprintln!("skipping loader test: clang or ld64.lld is not installed");
            return None;
        }
        let dir = TestDir::new("loader");
        let libraries = dir.path().join("Libraries");
        let program = dir.path().join("App/Program");
        for folder in [&libraries, program.parent().expect("App folder")] {
            fs::create_dir_all(folder).expect("create app folder");
        }
        let library = |name: &str| libraries.join(format!("lib{name}.dylib"));
        let text = |path: &Path| path.to_str().expect("UTF-8 path").to_string();
        let (base, middle, optional) = (library("Base"), library("Middle"), library("Optional"));

        build(
            "Base",
            target,
            &base,
            &["-dylib", "-install_name", "@loader_path/libBase.dylib"],
        );
        build(
            "Middle",
            target,
            &middle,
            &[
                "-dylib",
                "-install_name",
                "@rpath/libMiddle.dylib",
                "-reexport_library",
                &text(&base),
            ],
        );
        build(
            "Optional",
            target,
            &optional,
            &["-dylib", "-install_name", "@rpath/libOptional.dylib"],
        );
        build(
            "Program",
            target,
            &program,
            &[
                "-e",
                "_main",
                "-rpath",
                "@executable_path/Missing",
                "-rpath",
                "@executable_path/../Libraries",
                &text(&middle),
                "-weak_library",
                &text(&optional),
            ],
        );
        let bytes = fs::read(&program).expect("read program");
        let parsed = macho::parse(&bytes).expect("parse program");
        assert_eq!(parsed.chained_fixups.is_some(), target == "14.0");
        assert_eq!(parsed.opcode_fixups.is_some(), target == "11.0");
        Some(Self {
            dir,
            program,
            target,
        })
    }

    fn library(&self, name: &str) -> PathBuf {
        self.dir.path().join(format!("Libraries/lib{name}.dylib"))
    }

    fn run(&self, mode: RunMode, argument: &str) -> Result<RunResult, RunError> {
        let bytes = fs::read(&self.program).expect("read program");
        let args = [b"Program".to_vec(), argument.as_bytes().to_vec()];
        run_macho_file(&self.program, &bytes, mode, Missing::Refuse, &args, &[])
    }

    fn load_error(&self) -> LoadError {
        match self.run(RunMode::Jit, "x") {
            Err(RunError::Load(error)) => error,
            other => panic!("expected a load error, got {other:?}"),
        }
    }
}

#[test]
fn runs_a_program_with_libraries() {
    for target in TARGETS {
        let Some(app) = App::build(target) else {
            return;
        };
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            let result = app.run(mode, "x").expect("program should run");
            assert_eq!(result.exit_code, 42, "{mode:?}");
        }

        let status = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&app.program)
            .arg("x")
            .status()
            .expect("run idunn");
        assert_eq!(status.code(), Some(42));

        fs::remove_file(app.library("Optional")).expect("remove library");
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            let result = app.run(mode, "x").expect("program should run without it");
            assert_eq!(result.exit_code, 43, "{mode:?}");
        }
    }
}

/// The program and its libraries, each after a part for another processor.
#[test]
fn runs_universal_files() {
    for target in TARGETS {
        let Some(app) = App::build(target) else {
            return;
        };
        let files = ["Base", "Middle", "Optional"].map(|name| app.library(name));
        for (index, file) in files.iter().chain([&app.program]).enumerate() {
            let own = fs::read(file).expect("read file");
            let parts = [(0x0100_0007, 3, &[0xcc; 5000][..]), (0x0100_000c, 0, &own)];
            fs::write(file, universal(&parts, index % 2 == 1)).expect("write file");
        }
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            let result = app.run(mode, "x").expect("program should run");
            assert_eq!(result.exit_code, 42, "{mode:?}");
        }

        fs::write(
            app.library("Middle"),
            universal(&[(0x0100_0007, 3, &[])], false),
        )
        .expect("write file");
        let error = app.load_error();
        assert!(
            matches!(
                &error,
                LoadError::Library {
                    error: MachOError::NoArm64Part { .. },
                    ..
                }
            ),
            "{error}"
        );
    }
}

#[test]
fn constant_data_is_read_only_after_fixups() {
    for target in TARGETS {
        let Some(app) = App::build(target) else {
            return;
        };
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            assert!(
                matches!(app.run(mode, "w"), Err(RunError::MemoryFault { .. })),
                "{mode:?}"
            );
        }
    }
}

#[test]
fn names_a_missing_library_and_symbol() {
    for target in TARGETS {
        let Some(app) = App::build(target) else {
            return;
        };

        // The same library without `add_three`.
        build(
            "Base",
            app.target,
            &app.library("Middle"),
            &["-dylib", "-install_name", "@rpath/libMiddle.dylib"],
        );
        let error = app.load_error();
        assert!(
            matches!(&error, LoadError::SymbolNotFound { symbol, .. }
            if symbol == "_add_three" || symbol == "_middle_shared_inline"),
            "{error}"
        );

        fs::remove_file(app.library("Middle")).expect("remove library");
        let error = app.load_error();
        let LoadError::LibraryNotFound { name, tried, .. } = &error else {
            panic!("unexpected error: {error}");
        };
        assert_eq!(name, "@rpath/libMiddle.dylib");
        assert_eq!(tried.len(), 2, "{error}");
    }
}

#[test]
fn can_stop_when_something_missing_is_used() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        return;
    }
    let dir = TestDir::new("missing");
    let source = dir.path().join("Missing.c");
    let object = dir.path().join("Missing.o");
    let program = dir.path().join("Missing");
    let text = "extern int gone(void), values[4];
        int main(int argc, char **argv) {
            if (argc == 2) return gone();
            if (argc == 3) return values[3];
            return 42;
        }";
    fs::write(&source, text).expect("write source");
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-O1", "-nostdlib", "-c"])
            .arg(&source)
            .arg("-o")
            .arg(&object),
    );
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-e", "_main"])
            .args(["-undefined", "dynamic_lookup"])
            .args(["-platform_version", "macos", "14.0", "14.0", "-o"])
            .args([&program, &object]),
    );
    let bytes = fs::read(&program).expect("read program");
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let run = |missing, count| {
            let args = vec![b"x".to_vec(); count];
            run_macho_file(&program, &bytes, mode, missing, &args, &[])
        };
        assert!(matches!(
            run(Missing::Refuse, 1),
            Err(RunError::Load(LoadError::SymbolNotFound { .. }))
        ));
        let result = run(Missing::StopWhenUsed, 1).expect("uses nothing that is missing");
        assert_eq!(result.exit_code, 42);
        for (count, name) in [(2, "_gone"), (3, "_values")] {
            let result = run(Missing::StopWhenUsed, count);
            assert!(
                matches!(&result, Err(RunError::MissingSymbol { symbol, .. }) if symbol == name),
                "{mode:?}: {result:?}"
            );
        }
    }
}
