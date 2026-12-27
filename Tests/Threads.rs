#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use idunn::runner::{RunError, RunMode, run_macho_with_args};
use idunn::system_libraries::{self, LIBSYSTEM};
use support::{TestDir, run_tool, tool_available};

/// Compile a C file and link it with our libSystem. `None` without the tools.
fn build(dir: &TestDir, source: &Path) -> Option<PathBuf> {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping thread test: clang or ld64.lld is not installed");
        return None;
    }
    let (_, file) =
        system_libraries::find(LIBSYSTEM).expect("libSystem is built with clang and lld");
    let library = dir.path().join("libSystem.dylib");
    fs::write(&library, file).expect("write libSystem");
    let object = dir.path().join("Program.o");
    let program = dir.path().join("Program");
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-mcpu=generic+lse", "-O1"])
            .args(["-nostdlib", "-ffreestanding", "-fno-builtin", "-c"])
            .arg(source)
            .arg("-o")
            .arg(&object),
    );
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-e", "_main"])
            .args(["-platform_version", "macos", "14.0", "14.0", "-o"])
            .arg(&program)
            .args([&object, &library]),
    );
    Some(program)
}

#[test]
fn runs_a_threaded_program() {
    let dir = TestDir::new("threads");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Threads.c");
    let Some(program) = build(&dir, &source) else {
        return;
    };
    // The process ends when `main` returns, with its last thread, and when
    // another thread calls exit. Threads that wait or run do not hold it up.
    for (ending, status) in [("", 42), ("last", 0), ("thread", 43), ("wait", 42)] {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        command.arg(&program).stdout(Stdio::piped());
        if !ending.is_empty() {
            command.arg(ending);
        }
        // An open pipe, so that a thread can wait for input.
        let mut child = command.stdin(Stdio::piped()).spawn().expect("run idunn");
        let input = child.stdin.take();
        let output = child.wait_with_output().expect("wait for idunn");
        drop(input);
        assert_eq!(output.status.code(), Some(status), "{ending:?}");
        let text = String::from_utf8_lossy(&output.stdout);
        let whole = text
            .lines()
            .filter(|line| *line == "line whole of a thread");
        assert_eq!(whole.count(), 200, "{ending:?}");
        assert_eq!(text.contains("last thread\n"), ending == "last");
    }

    let bytes = fs::read(&program).expect("read program");
    let args = [b"Program".to_vec()];
    let result = run_macho_with_args(&bytes, RunMode::Interpreter, &args, &[]);
    assert_eq!(result.expect("program should run").exit_code, 42);
}

#[test]
fn a_fault_in_a_thread_ends_the_process() {
    let dir = TestDir::new("thread-fault");
    let source = dir.path().join("Fault.c");
    fs::write(
        &source,
        "int pthread_create(void **, void *, void *(*)(void *), void *);\n\
         int pthread_join(void *, void **);\n\
         static void *fault(void *address) { return (void *)*(volatile long *)address; }\n\
         int main(void) {\n\
             void *thread;\n\
             pthread_create(&thread, 0, fault, (void *)0x1230);\n\
             return pthread_join(thread, 0);\n\
         }\n",
    )
    .expect("write source");
    let Some(program) = build(&dir, &source) else {
        return;
    };
    let bytes = fs::read(&program).expect("read program");
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho_with_args(&bytes, mode, &[], &[]);
        assert!(
            matches!(
                result,
                Err(RunError::MemoryFault {
                    address: 0x1230,
                    ..
                })
            ),
            "{mode:?}: {result:?}"
        );
    }
}
