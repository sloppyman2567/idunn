#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::os::unix::process::ExitStatusExt;
use std::path::Path;
use std::process::{Command, Stdio};

use idunn::runner::{RunMode, run_macho_with_args};
use support::{TestDir, build_with_libsystem};

#[test]
fn runs_programs_that_handle_signals() {
    let dir = TestDir::new("signals");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Signals.c");
    let Some(program) = build_with_libsystem(&dir, &source) else {
        return;
    };
    let status = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .status()
        .expect("run idunn");
    assert_eq!(status.code(), Some(42));

    let bytes = fs::read(&program).expect("read program");
    let args = [b"Program".to_vec()];
    let result = run_macho_with_args(&bytes, RunMode::Interpreter, &args, &[]);
    assert_eq!(result.expect("program should run").exit_code, 42);

    // Signals that end the program also end Idunn, as a shell expects. Linux
    // numbers: SIGTERM, SIGALRM, SIGABRT and SIGPIPE.
    let endings = [("term", 15), ("alarm", 14), ("abort", 6), ("pipe", 13)];
    for (ending, signal) in endings {
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .arg(ending)
            .output()
            .expect("run idunn");
        assert_eq!(output.status.signal(), Some(signal), "{ending}");
        assert_eq!(output.stdout == b"handled\n", ending == "abort");
    }

    // The program handles the first Ctrl-C and ends with the second.
    let mut child = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg("wait")
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    let mut output = BufReader::new(child.stdout.take().expect("output"));
    let mut line = String::new();
    for expected in ["ready\n", "handled\n", "again\n"] {
        line.clear();
        output.read_line(&mut line).expect("read output");
        assert_eq!(line, expected);
        if expected != "handled\n" {
            interrupt(child.id());
        }
    }
    line.clear();
    output.read_to_string(&mut line).expect("read output");
    assert_eq!(line, "");
    assert_eq!(child.wait().expect("wait for idunn").signal(), Some(2));
}

fn interrupt(process: u32) {
    let status = Command::new("kill")
        .args(["-INT", &process.to_string()])
        .status();
    assert!(status.expect("run kill").success());
}

#[test]
fn runs_a_program_with_file_and_system_calls() {
    let dir = TestDir::new("files");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Files.c");
    let Some(program) = build_with_libsystem(&dir, &source) else {
        return;
    };
    let folder = dir.path().join("empty");
    fs::create_dir(&folder).expect("create folder");
    let status = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .current_dir(&folder)
        .status()
        .expect("run idunn");
    assert_eq!(status.code(), Some(42));
}
