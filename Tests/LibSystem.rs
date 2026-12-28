#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};

use idunn::host_zlib::HostZlib;
use idunn::runner::{RunMode, run_macho_with_args};
use idunn::system_libraries::{self, LIBEDIT, LIBNCURSES, LIBSYSTEM, LIBZ};
use support::{TestDir, run_tool, tool_available};

/// Compile a C file and link it with our libSystem.
fn build(source: &Path, program: &Path) {
    let library = program.with_extension("dylib");
    let (_, file) =
        system_libraries::find(LIBSYSTEM).expect("libSystem is built with clang and lld");
    fs::write(&library, file).expect("write libSystem");
    let object = program.with_extension("o");
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-mcpu=generic", "-O1"])
            .args(["-nostdlib", "-fno-builtin", "-c"])
            .arg(source)
            .arg("-o")
            .arg(&object),
    );
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-e", "_main"])
            .args(["-platform_version", "macos", "14.0", "14.0", "-o"])
            .arg(program)
            .args([&object, &library]),
    );
}

fn tools_available() -> bool {
    let available = tool_available("clang") && tool_available("ld64.lld");
    if !available {
        eprintln!("skipping libSystem test: clang or ld64.lld is not installed");
    }
    available
}

#[test]
fn runs_a_c_program() {
    if !tools_available() {
        return;
    }
    let dir = TestDir::new("libsystem");
    let program = dir.path().join("Program");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/LibSystem.c");
    build(&source, &program);

    let run = |arguments: &[&str]| -> Output {
        let mut child = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .arg(dir.path().join("file.txt"))
            .args(arguments)
            .env_clear()
            .env("IDUNN_TEST", "works")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("run idunn");
        let mut input = child.stdin.take().expect("stdin is a pipe");
        input.write_all(b"typed\n").expect("write input");
        drop(input);
        child.wait_with_output().expect("wait for idunn")
    };
    // Once by returning from main and once by calling exit.
    for arguments in [&[][..], &["exit"]] {
        // What the program leaves behind.
        let _ = fs::remove_dir_all(dir.path().join("file.txt.second"));
        let output = run(arguments);
        assert_eq!(output.status.code(), Some(42), "{arguments:?}");
        assert_eq!(
            String::from_utf8_lossy(&output.stdout),
            "input: typed\nadded at exit\nlast at exit"
        );
        assert_eq!(String::from_utf8_lossy(&output.stderr), "error 7\n");
    }
}

#[test]
fn runs_in_the_interpreter() {
    if !tools_available() {
        return;
    }
    let dir = TestDir::new("libsystem-interpreter");
    let source = dir.path().join("Small.c");
    fs::write(
        &source,
        "int snprintf(char *, unsigned long, const char *, ...);\n\
         void *malloc(unsigned long);\n\
         int main(void) {\n\
             char *text = malloc(100);\n\
             return snprintf(text, 100, \"%.17g %s\", 0.1, \"text\") + text[2] - '1';\n\
         }\n",
    )
    .expect("write source");
    let program = dir.path().join("Small");
    build(&source, &program);
    let bytes = fs::read(&program).expect("read program");
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho_with_args(&bytes, mode, &[], &[]).expect("program should run");
        // "0.10000000000000001 text"
        assert_eq!(result.exit_code, 24, "{mode:?}");
    }
}

/// What real programs needed, such as `jq`, `lua`, `tree` and `sqlite3`.
#[test]
fn has_dates_math_users_and_files() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Library.c");
    let dir = TestDir::new("library");
    let Some(program) = support::build_with_libsystem(&dir, &source) else {
        return;
    };
    let folder = dir.path().join("Folder");
    fs::create_dir(&folder).expect("create folder");
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(folder.canonicalize().expect("find folder"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    assert_eq!(output.status.code(), Some(42), "{text}");
}

#[test]
fn hashes_and_encrypts() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Crypto.c");
    let dir = TestDir::new("crypto");
    let Some(program) = support::build_with_libsystem(&dir, &source) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    assert_eq!(output.status.code(), Some(42), "{text}");
}

/// The other end of the guest's zlib is the host's.
#[test]
fn compresses_with_zlib() {
    if let Err(error) = HostZlib::open() {
        eprintln!("skipped: {error}");
        return;
    }
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Zlib.c");
    let dir = TestDir::new("zlib");
    let libraries = [LIBZ, LIBSYSTEM];
    let Some(program) = support::build_with(&dir, &source, &libraries, &["-O1"], &[]) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path().join("File.gz"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    assert_eq!(output.status.code(), Some(42), "{text}");
}

/// Children are Mac programs, which get an Idunn of their own, and the
/// computer's shell.
#[test]
fn starts_other_programs() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Processes.c");
    let dir = TestDir::new("processes");
    let Some(program) = support::build_with_libsystem(&dir, &source) else {
        return;
    };
    // It starts itself too, once as a plain file and once as a universal one.
    for name in ["Plain", "Universal"] {
        let folder = dir.path().join(name);
        fs::create_dir(&folder).expect("create folder");
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .arg(folder.canonicalize().expect("find folder"))
            .output()
            .expect("run idunn");
        let text = String::from_utf8_lossy(&output.stdout);
        let errors = String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{name}: {text}{errors}");

        let own = fs::read(&program).expect("read program");
        let parts = [(0x0100_0007, 3, &[0xcc; 100][..]), (0x0100_000c, 0, &own)];
        fs::write(&program, support::universal(&parts, false)).expect("write program");
    }
}

/// The program in `Fixtures/Terminal.c` opens its own terminals and asks the
/// computer's `stty` about them.
#[test]
fn sets_up_terminals() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Terminal.c");
    let dir = TestDir::new("terminal");
    let Some(program) = support::build_with_libsystem(&dir, &source) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
}

/// The terminal is a description that the program writes itself, so the output
/// is known.
#[test]
fn draws_with_curses() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Curses.c");
    let dir = TestDir::new("curses");
    let libraries = [LIBNCURSES, LIBSYSTEM];
    let Some(program) = support::build_with(&dir, &source, &libraries, &["-O1"], &[]) else {
        return;
    };
    let folder = dir.path().join("Terminals");
    fs::create_dir(&folder).expect("create folder");
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(folder.canonicalize().expect("find folder"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
}

/// The program opens a terminal and types into it.
#[test]
fn edits_lines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Edit.c");
    let dir = TestDir::new("edit");
    let libraries = [LIBEDIT, LIBSYSTEM];
    let Some(program) = support::build_with(&dir, &source, &libraries, &["-O1"], &[]) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path().join("History"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
}

/// Two libraries replace functions of libSystem, and the program registers a heap of its own.
#[test]
fn replaces_functions_and_heaps() {
    if !tools_available() {
        return;
    }
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Interpose.c");
    let dir = TestDir::new("interpose");
    let root = PathBuf::from(support::write_root(&dir, &[LIBSYSTEM]));
    let libsystem = root.join(&LIBSYSTEM[1..]);
    let program = dir.path().join("Program");
    let mut before: Vec<PathBuf> = vec![libsystem];
    for part in ["FIRST", "SECOND", "PROGRAM"] {
        let object = dir.path().join(format!("{part}.o"));
        run_tool(
            Command::new("clang")
                .args([
                    "--target=arm64-apple-macos14",
                    "-nostdlib",
                    "-ffreestanding",
                ])
                .args(["-fno-builtin", "-w", "-O1", "-c", &format!("-D{part}")])
                .arg(&source)
                .arg("-o")
                .arg(&object),
        );
        let mut link = Command::new("ld64.lld");
        link.args(["-arch", "arm64", "-platform_version", "macos", "14", "14"]);
        let file = if part == "PROGRAM" {
            link.args(["-e", "_main"]);
            program.clone()
        } else {
            let file = dir.path().join(format!("{part}.dylib"));
            link.arg("-dylib").arg("-install_name").arg(&file);
            file
        };
        link.arg("-o").arg(&file).arg(&object).args(&before);
        run_tool(&mut link);
        // The order of loading, which decides who replaces whom.
        before.insert(before.len() - 1, file);
    }
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .output()
        .expect("run idunn");
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{errors}");
}
