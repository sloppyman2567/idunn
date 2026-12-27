#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::{Command, Stdio};

use idunn::runner::{RunError, RunMode, run_macho_with_args};
use support::{TestDir, build_with_libsystem};

#[test]
fn runs_a_threaded_program() {
    let dir = TestDir::new("threads");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Threads.c");
    let Some(program) = build_with_libsystem(&dir, &source) else {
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
    let Some(program) = build_with_libsystem(&dir, &source) else {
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
