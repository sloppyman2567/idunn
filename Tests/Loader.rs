#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use machcompat::loader::LoadError;
use machcompat::runner::{RunError, RunMode, RunResult, run_macho_file};
use support::{TestDir, run_tool, tool_available};

/// Compile `Fixtures/Dynamic/{name}.c` and link it with `link_args`.
fn build(name: &str, output: &Path, link_args: &[&str]) {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("Fixtures/Dynamic")
        .join(format!("{name}.c"));
    let object = output.with_extension("o");
    run_tool(
        Command::new("clang")
            .args([
                "--target=arm64-apple-macos14",
                "-nostdlib",
                "-ffreestanding",
            ])
            .args(["-fno-stack-protector", "-O1", "-c"])
            .arg(&source)
            .arg("-o")
            .arg(&object),
    );
    // Chained fixups are the linker's default from macOS 13 on.
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64"])
            .args(["-platform_version", "macos", "14.0", "14.0"])
            .args(link_args)
            .arg("-o")
            .arg(output)
            .arg(&object),
    );
}

struct App {
    dir: TestDir,
    program: PathBuf,
}

impl App {
    /// `App/Program` finds Middle and Optional through its `LC_RPATH`, and
    /// Middle finds Base next to itself.
    fn build() -> Option<Self> {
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
            &base,
            &["-dylib", "-install_name", "@loader_path/libBase.dylib"],
        );
        build(
            "Middle",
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
            &optional,
            &["-dylib", "-install_name", "@rpath/libOptional.dylib"],
        );
        build(
            "Program",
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
        Some(Self { dir, program })
    }

    fn library(&self, name: &str) -> PathBuf {
        self.dir.path().join(format!("Libraries/lib{name}.dylib"))
    }

    fn run(&self, mode: RunMode, argument: &str) -> Result<RunResult, RunError> {
        let bytes = fs::read(&self.program).expect("read program");
        let args = [b"Program".to_vec(), argument.as_bytes().to_vec()];
        run_macho_file(&self.program, &bytes, mode, &args, &[])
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
    let Some(app) = App::build() else { return };
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = app.run(mode, "x").expect("program should run");
        assert_eq!(result.exit_code, 42, "{mode:?}");
    }

    let status = Command::new(env!("CARGO_BIN_EXE_machcompat"))
        .arg(&app.program)
        .arg("x")
        .status()
        .expect("run machcompat");
    assert_eq!(status.code(), Some(42));

    fs::remove_file(app.library("Optional")).expect("remove library");
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = app.run(mode, "x").expect("program should run without it");
        assert_eq!(result.exit_code, 43, "{mode:?}");
    }
}

#[test]
fn constant_data_is_read_only_after_fixups() {
    let Some(app) = App::build() else { return };
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        assert!(
            matches!(app.run(mode, "w"), Err(RunError::MemoryFault { .. })),
            "{mode:?}"
        );
    }
}

#[test]
fn names_a_missing_library_and_symbol() {
    let Some(app) = App::build() else { return };

    // The same library without `add_three`.
    build(
        "Base",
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
