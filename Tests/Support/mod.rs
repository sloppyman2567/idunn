// Each test binary uses a different subset of these helpers.
#![allow(dead_code)]

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use idunn::system_libraries::{self, LIBSYSTEM};

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

/// A temporary folder that is removed with the value.
pub struct TestDir(PathBuf);

impl TestDir {
    pub fn new(name: &str) -> Self {
        let id = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .expect("system clock is after the epoch")
            .as_nanos();
        let path =
            env::temp_dir().join(format!("idunn-{name}-{}-{id}-{nanos}", std::process::id()));
        fs::create_dir_all(&path).expect("create test directory");
        Self(path)
    }

    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub fn tool_available(name: &str) -> bool {
    Command::new(name)
        .arg("--version")
        .output()
        .is_ok_and(|output| output.status.success())
}

/// Run a compiler or linker and show its output if it fails.
pub fn run_tool(command: &mut Command) {
    let output = command.output().expect("start tool");
    assert!(
        output.status.success(),
        "{command:?} failed:\n{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

pub const TEXT_VMADDR: u64 = 0x1_0000_0000;
pub const CODE_OFFSET: u64 = 0x100;
pub const TEXT_SIZE: u64 = 0x4000;

pub fn movz_x(reg: u32, imm: u16) -> u32 {
    movz_x_lsl(reg, imm, 0)
}

pub fn movz_x_lsl(reg: u32, imm: u16, shift: u32) -> u32 {
    assert!(matches!(shift, 0 | 16 | 32 | 48));
    0xD280_0000 | ((shift / 16) << 21) | ((imm as u32) << 5) | reg
}

pub fn subs_x_imm(rd: u32, rn: u32, imm: u16) -> u32 {
    assert!(imm < 4096);
    0xF100_0000 | ((imm as u32) << 10) | (rn << 5) | rd
}

/// B.NE to `offset` instructions from this one.
pub fn b_ne(offset: i32) -> u32 {
    0x5400_0001 | (((offset as u32) & 0x7_ffff) << 5)
}

pub const COND_EQ: u32 = 0;
pub const COND_CS: u32 = 2;

/// CSET Wd, cond (CSINC Wd, WZR, WZR, invert(cond)).
pub fn cset_w(rd: u32, condition: u32) -> u32 {
    assert!(rd <= 30, "register index out of range");
    assert!(condition <= 13);
    let inverted = condition ^ 1;
    0x1A80_0400 | (31 << 16) | (inverted << 12) | (31 << 5) | rd
}

/// MOV Xd, Xm (ORR Xd, XZR, Xm).
pub fn mov_x(rd: u32, rm: u32) -> u32 {
    assert!(rd <= 30 && rm <= 30, "register index out of range");
    0xAA00_03E0 | (rm << 16) | rd
}

pub fn ret() -> u32 {
    0xD65F_03C0
}

pub fn svc(imm: u16) -> u32 {
    0xD400_0001 | ((imm as u32) << 5)
}

/// LDR Xt, [Xn | SP, #offset]; `byte_offset` must be a multiple of 8.
pub fn ldr_x_uimm(rt: u32, rn: u32, byte_offset: u32) -> u32 {
    assert!(rt <= 31 && rn <= 31, "register index out of range");
    assert!(byte_offset % 8 == 0);
    let imm12 = byte_offset / 8;
    assert!(imm12 < 4096);
    0xF940_0000 | (imm12 << 10) | (rn << 5) | rt
}

/// LDRB Wt, [Xn | SP, #offset].
pub fn ldrb_w_uimm(rt: u32, rn: u32, byte_offset: u32) -> u32 {
    assert!(rt <= 31 && rn <= 31, "register index out of range");
    assert!(byte_offset < 4096);
    0x3940_0000 | (byte_offset << 10) | (rn << 5) | rt
}

pub fn minimal_macho(code: &[u32]) -> Vec<u8> {
    minimal_macho_with_stack(code, 0)
}

pub fn minimal_macho_with_stack(code: &[u32], stack_size: u64) -> Vec<u8> {
    let total = CODE_OFFSET as usize + code.len() * 4;
    assert!(total <= TEXT_SIZE as usize);

    let mut bytes = vec![0u8; total];

    write_u32(&mut bytes, 0, 0xfeed_facf);
    write_u32(&mut bytes, 4, 0x0100_000c);
    write_u32(&mut bytes, 8, 0);
    write_u32(&mut bytes, 12, 2);
    write_u32(&mut bytes, 16, 2);
    write_u32(&mut bytes, 20, 72 + 24);
    write_u32(&mut bytes, 24, 0);
    write_u32(&mut bytes, 28, 0);

    write_u32(&mut bytes, 32, 0x19);
    write_u32(&mut bytes, 36, 72);
    bytes[40..56].copy_from_slice(b"__TEXT\0\0\0\0\0\0\0\0\0\0");
    write_u64(&mut bytes, 56, TEXT_VMADDR);
    write_u64(&mut bytes, 64, TEXT_SIZE);
    write_u64(&mut bytes, 72, 0);
    write_u64(&mut bytes, 80, total as u64);
    write_u32(&mut bytes, 88, 7);
    write_u32(&mut bytes, 92, 5);
    write_u32(&mut bytes, 96, 0);
    write_u32(&mut bytes, 100, 0);

    write_u32(&mut bytes, 104, 0x8000_0028);
    write_u32(&mut bytes, 108, 24);
    write_u64(&mut bytes, 112, CODE_OFFSET);
    write_u64(&mut bytes, 120, stack_size);

    for (index, instruction) in code.iter().enumerate() {
        let offset = CODE_OFFSET as usize + index * 4;
        write_u32(&mut bytes, offset, *instruction);
    }

    bytes
}

/// A universal file with a CPU type, a subtype and a file for each part. `is_wide` is the
/// form with 64-bit offsets.
pub fn universal(parts: &[(u32, u32, &[u8])], is_wide: bool) -> Vec<u8> {
    const PAGE: usize = 0x4000;
    let mut file = vec![0xca, 0xfe, 0xba, 0xbe + u8::from(is_wide)];
    file.extend((parts.len() as u32).to_be_bytes());
    let mut offset = PAGE;
    for (cpu_type, cpu_subtype, bytes) in parts {
        file.extend(cpu_type.to_be_bytes());
        file.extend(cpu_subtype.to_be_bytes());
        for number in [offset, bytes.len()] {
            let number = (number as u64).to_be_bytes();
            file.extend(&number[if is_wide { 0 } else { 4 }..]);
        }
        file.extend(14u32.to_be_bytes());
        file.extend(&[0; 4][if is_wide { 0 } else { 4 }..]);
        offset += bytes.len().next_multiple_of(PAGE);
    }
    for (_, _, bytes) in parts {
        file.resize(file.len().next_multiple_of(PAGE), 0);
        file.extend(*bytes);
    }
    file
}

pub fn write_u32(bytes: &mut [u8], offset: usize, value: u32) {
    bytes[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
}

pub fn write_u64(bytes: &mut [u8], offset: usize, value: u64) {
    bytes[offset..offset + 8].copy_from_slice(&value.to_le_bytes());
}

/// Compile a C file and link it with our libSystem. `None` without the tools.
pub fn build_with_libsystem(dir: &TestDir, source: &Path) -> Option<PathBuf> {
    build_with(dir, source, &[LIBSYSTEM], &["-O1"], &[])
}

/// Put libraries where the linker looks for those that others lead to. The
/// result is for its `-syslibroot`.
pub fn write_root(dir: &TestDir, libraries: &[&str]) -> String {
    for name in libraries {
        let file = dir.path().join(&name[1..]);
        fs::create_dir_all(file.parent().expect("a folder")).expect("create folder");
        let bytes = system_libraries::find(name).map_or(&[][..], |(_, bytes)| bytes);
        fs::write(file, bytes).expect("write library");
    }
    dir.path().to_str().expect("path").to_string()
}

/// The same with a choice of our libraries and more options for `clang` and
/// `ld64.lld`.
pub fn build_with(
    dir: &TestDir,
    source: &Path,
    libraries: &[&str],
    compile: &[&str],
    link: &[&str],
) -> Option<PathBuf> {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipped: clang or ld64.lld is not installed");
        return None;
    }
    let mut files = Vec::new();
    for name in libraries {
        let (_, bytes) = system_libraries::find(name).expect("built with clang and lld");
        let file = dir.path().join(name.rsplit('/').next().expect("a name"));
        fs::write(&file, bytes).expect("write library");
        files.push(file);
    }
    let object = dir.path().join("Program.o");
    let program = dir.path().join("Program");
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-mcpu=generic+lse"])
            .args(["-nostdlib", "-ffreestanding", "-fno-builtin", "-c"])
            .args(compile)
            .arg(source)
            .arg("-o")
            .arg(&object),
    );
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-e", "_main"])
            .args(["-platform_version", "macos", "14.0", "14.0"])
            .args(link)
            .arg("-o")
            .arg(&program)
            .arg(&object)
            .args(&files),
    );
    Some(program)
}

/// Our libraries are for macOS, and the linker does not mix. So the program says
/// afterwards that it is for iOS, in its `LC_BUILD_VERSION`.
pub fn become_ios(program: &Path) {
    let mut bytes = fs::read(program).expect("read program");
    let word = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().expect("four bytes"));
    let mut at = 32;
    while word(at) != 0x32 {
        at += word(at + 4) as usize;
    }
    bytes[at + 8] = 2;
    fs::write(program, bytes).expect("write program");
}
