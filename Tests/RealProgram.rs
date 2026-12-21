use std::env;
use std::ffi::{CString, c_char, c_int};
use std::fs::{self, File};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use machcompat::macho;
use machcompat::runner::{RunMode, run_macho_with_args};

unsafe extern "C" {
    fn mkfifo(path: *const c_char, mode: u32) -> c_int;
}

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TestDir(PathBuf);

impl TestDir {
    fn new() -> Self {
        let id = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .expect("system clock is after the epoch")
            .as_nanos();
        let path = env::temp_dir().join(format!(
            "machcompat-real-program-{}-{id}-{nanos}",
            std::process::id()
        ));
        fs::create_dir_all(&path).expect("create test directory");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn tool_available(name: &str) -> bool {
    Command::new(name)
        .arg("--version")
        .output()
        .is_ok_and(|output| output.status.success())
}

struct BuiltFixture {
    executable: PathBuf,
    bytes: Vec<u8>,
}

fn build_fixture(name: &str, entry: &str, dir: &TestDir) -> BuiltFixture {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    let source = manifest.join("Fixtures").join(format!("{name}.c"));
    let object = dir.path().join(format!("{name}.o"));
    let executable = dir.path().join(name);

    let compile = Command::new("clang")
        .args([
            "--target=arm64-apple-macos11",
            "-nostdlib",
            "-ffreestanding",
            "-fno-stack-protector",
            "-O0",
            "-c",
        ])
        .arg(&source)
        .arg("-o")
        .arg(&object)
        .output()
        .expect("run clang");
    assert!(
        compile.status.success(),
        "clang failed for {name}:\n{}\n{}",
        String::from_utf8_lossy(&compile.stdout),
        String::from_utf8_lossy(&compile.stderr)
    );

    let link = Command::new("ld64.lld")
        .args([
            "-arch",
            "arm64",
            "-platform_version",
            "macos",
            "11.0",
            "11.0",
            "-e",
            entry,
        ])
        .arg("-o")
        .arg(&executable)
        .arg(&object)
        .output()
        .expect("run ld64.lld");
    assert!(
        link.status.success(),
        "ld64.lld failed for {name}:\n{}\n{}",
        String::from_utf8_lossy(&link.stdout),
        String::from_utf8_lossy(&link.stderr)
    );

    let bytes = fs::read(&executable).expect("read linked Mach-O");
    let image = macho::parse(&bytes).expect("real Mach-O should parse");
    let text = image
        .segments
        .iter()
        .find(|segment| segment.name == "__TEXT")
        .expect("linked executable has __TEXT");
    assert!(image.entry >= text.vmaddr);
    assert!(image.entry < text.vmaddr + text.vmsize);

    BuiltFixture { executable, bytes }
}

#[test]
fn runs_programs_built_with_clang_and_ld64_lld() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping real Mach-O test: clang or ld64.lld is not installed");
        return;
    }

    // (fixture name, entry symbol, guest args (without argv[0]), guest env)
    let cases: [(&str, &str, &[&str], &[&str]); 4] = [
        ("Exit42", "__start", &[], &[]),
        ("ReturnFromMain", "_main", &[], &[]),
        ("Args", "_main", &["one", "two"], &["MACHCOMPAT_TEST=works"]),
        ("Memory", "_main", &[], &[]),
    ];
    for (name, entry, args, env) in cases {
        run_fixture(name, entry, args, env);
    }
}

fn run_fixture(name: &str, entry: &str, args: &[&str], env: &[&str]) {
    let dir = TestDir::new();
    let built = build_fixture(name, entry, &dir);

    let guest_args: Vec<Vec<u8>> = std::iter::once(b"prog".to_vec())
        .chain(args.iter().map(|arg| arg.as_bytes().to_vec()))
        .collect();
    let guest_env: Vec<Vec<u8>> = env.iter().map(|entry| entry.as_bytes().to_vec()).collect();

    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho_with_args(&built.bytes, mode, &guest_args, &guest_env)
            .unwrap_or_else(|error| panic!("{name} failed with {mode:?}: {error}"));
        assert_eq!(result.exit_code, 42, "{name} with {mode:?}");
    }

    // The command line passes its arguments and environment to the guest.
    if !args.is_empty() {
        let mut command = Command::new(env!("CARGO_BIN_EXE_machcompat"));
        command.arg(&built.executable).args(args).env_clear();
        for entry in env {
            let (key, value) = entry.split_once('=').expect("env entry has =");
            command.env(key, value);
        }
        let output = command.output().expect("run machcompat");
        assert_eq!(
            output.status.code(),
            Some(42),
            "{name} through the command:\n{}\n{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    }
}

fn prepare_guest_paths(
    output_path: &Path,
    missing_path: &Path,
    guest_dir: &Path,
    link_path: &Path,
    loop_a: &Path,
    loop_b: &Path,
) {
    let _ = fs::remove_file(output_path);
    let _ = fs::remove_file(missing_path);
    let _ = fs::remove_file(link_path);
    let _ = fs::remove_file(loop_a);
    let _ = fs::remove_file(loop_b);
    let _ = fs::remove_dir(guest_dir);
    fs::create_dir(guest_dir).expect("create guest directory");
    symlink(output_path, link_path).expect("create guest symlink");
    symlink(loop_b, loop_a).expect("create guest symlink loop a");
    symlink(loop_a, loop_b).expect("create guest symlink loop b");
}

#[test]
fn runs_file_syscalls_built_with_clang_and_ld64_lld() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping real Mach-O test: clang or ld64.lld is not installed");
        return;
    }

    let dir = TestDir::new();
    let built = build_fixture("Syscalls", "_main", &dir);
    let output_path = dir.path().join("guest-output.txt");
    let missing_path = dir.path().join("guest-missing.txt");
    let guest_dir = dir.path().join("guest-dir");
    let link_path = dir.path().join("guest-link");
    let loop_a = dir.path().join("guest-loop-a");
    let loop_b = dir.path().join("guest-loop-b");
    let fifo_path = dir.path().join("guest-fifo");
    let fifo_name = CString::new(fifo_path.as_os_str().as_bytes()).expect("FIFO path has no NUL");
    assert_eq!(unsafe { mkfifo(fifo_name.as_ptr(), 0o600) }, 0, "mkfifo");
    let guest_args: Vec<Vec<u8>> = vec![
        b"prog".to_vec(),
        output_path.as_os_str().as_bytes().to_vec(),
        missing_path.as_os_str().as_bytes().to_vec(),
        guest_dir.as_os_str().as_bytes().to_vec(),
        link_path.as_os_str().as_bytes().to_vec(),
        loop_a.as_os_str().as_bytes().to_vec(),
        fifo_path.as_os_str().as_bytes().to_vec(),
    ];

    for mode in [RunMode::Jit, RunMode::Interpreter] {
        prepare_guest_paths(
            &output_path,
            &missing_path,
            &guest_dir,
            &link_path,
            &loop_a,
            &loop_b,
        );
        let result = run_macho_with_args(&built.bytes, mode, &guest_args, &[])
            .unwrap_or_else(|error| panic!("Syscalls failed with {mode:?}: {error}"));
        assert_eq!(result.exit_code, 42, "Syscalls with {mode:?}");
        // The last checks truncate the file, write "two", unlink argv[2] and
        // confirm that unlink(argv[3]) leaves the directory in place.
        assert_eq!(fs::read(&output_path).expect("guest output file"), b"two");
        assert!(!missing_path.exists(), "guest must unlink argv[2]");
        assert!(
            guest_dir.is_dir(),
            "guest must not unlink directory argv[3]"
        );
    }

    // The same program through the command line.
    prepare_guest_paths(
        &output_path,
        &missing_path,
        &guest_dir,
        &link_path,
        &loop_a,
        &loop_b,
    );
    let output = Command::new(env!("CARGO_BIN_EXE_machcompat"))
        .arg(&built.executable)
        .arg(&output_path)
        .arg(&missing_path)
        .arg(&guest_dir)
        .arg(&link_path)
        .arg(&loop_a)
        .arg(&fifo_path)
        .env_clear()
        .output()
        .expect("run machcompat");
    assert_eq!(
        output.status.code(),
        Some(42),
        "Syscalls through the command:\n{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(fs::read(&output_path).expect("guest output file"), b"two");
    assert!(!missing_path.exists(), "guest must unlink argv[2]");
    assert!(
        guest_dir.is_dir(),
        "guest must not unlink directory argv[3]"
    );
}

#[test]
fn fstat_on_standard_stream_pipes_uses_pipe_stat() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping real Mach-O test: clang or ld64.lld is not installed");
        return;
    }

    let dir = TestDir::new();
    let built = build_fixture("StdioPipes", "_main", &dir);
    let mut child = Command::new(env!("CARGO_BIN_EXE_machcompat"))
        .arg(&built.executable)
        .env_clear()
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn machcompat");
    drop(child.stdin.take());
    let output = child.wait_with_output().expect("wait for machcompat");
    assert_eq!(
        output.status.code(),
        Some(42),
        "StdioPipes through the command:\n{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn reads_and_seeks_a_redirected_standard_input() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping real Mach-O test: clang or ld64.lld is not installed");
        return;
    }

    let dir = TestDir::new();
    let built = build_fixture("StdinFile", "_main", &dir);
    let input_path = dir.path().join("guest-input.bin");
    let input: Vec<u8> = (0..200_000u32).map(|i| (i % 251) as u8).collect();
    fs::write(&input_path, input).expect("write guest input");
    let output = Command::new(env!("CARGO_BIN_EXE_machcompat"))
        .arg(&built.executable)
        .env_clear()
        .stdin(File::open(&input_path).expect("open guest input"))
        .output()
        .expect("run machcompat");
    assert_eq!(
        output.status.code(),
        Some(42),
        "StdinFile through the command:\n{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn maps_files_built_with_clang_and_ld64_lld() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping real Mach-O test: clang or ld64.lld is not installed");
        return;
    }

    let dir = TestDir::new();
    let built = build_fixture("FileMap", "_main", &dir);
    let input_path = dir.path().join("guest-map.bin");
    let shrink_path = dir.path().join("guest-shrink.bin");
    let guest_args: Vec<Vec<u8>> = vec![
        b"prog".to_vec(),
        input_path.as_os_str().as_bytes().to_vec(),
        dir.path().as_os_str().as_bytes().to_vec(),
        shrink_path.as_os_str().as_bytes().to_vec(),
    ];
    let input: Vec<u8> = (0..20_000u32).map(|i| (i % 251) as u8).collect();
    let mut expected = input.clone();
    expected[5] = 0xAA;
    expected[6] = 0xCC;
    expected[19_999] = 0xBB;

    for mode in [RunMode::Jit, RunMode::Interpreter] {
        fs::write(&input_path, &input).expect("write mapped file");
        fs::write(&shrink_path, &input).expect("write file to shrink");
        let result = run_macho_with_args(&built.bytes, mode, &guest_args, &[])
            .unwrap_or_else(|error| panic!("FileMap failed with {mode:?}: {error}"));
        assert_eq!(result.exit_code, 42, "FileMap with {mode:?}");
        let contents = fs::read(&input_path).expect("read mapped file");
        assert!(contents == expected, "mapped file contents with {mode:?}");
        let shrunk = fs::read(&shrink_path).expect("read shrunk file");
        assert!(shrunk.is_empty(), "shrunk file with {mode:?}");
    }
}
