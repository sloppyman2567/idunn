use std::fmt;
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::sync::Mutex;

use crate::frost_cpu::{Cpu, ExitReason, prot};
use crate::host_library::BridgeError;
use crate::loader::{self, Image, LoadError};
use crate::machine::Machine;
pub use crate::machine::RunMode;
use crate::missing::Missing;
use crate::process::Process;
use crate::syscalls::{MappingKind, SyscallTable};

// arm64 macOS uses 16 KiB user map pages (SIXTEENK_PAGE_SHIFT).
const PAGE_SIZE: u64 = 16384;
const DEFAULT_STACK_SIZE: u64 = 1024 * 1024;
// FrostJIT reserves at least 512 GiB of guest address space. Keep the stack
// below that limit.
const STACK_TOP: u64 = 0x70_0000_0000;
// LC_MAIN enters `main`, and dyld calls `exit` with its return value. The
// runner sets the link register to this page so a returning `main` exits too.
const EXIT_TRAMPOLINE: u64 = 0x7f_0000_0000;
const EXIT_TRAMPOLINE_CODE: [u32; 2] = [
    0xd280_0030, // movz x16, #1 (DARWIN_EXIT)
    0xd400_1001, // svc #0x80
];
// Programs with start functions begin here instead of at `main`. The code
// calls every address in the table after it, up to a zero, with main's four
// arguments, and then jumps to `main`. After the zero follow the addresses of
// `main` and of the code it returns to.
const START_CODE: [u32; 16] = [
    0xaa00_03f3, // mov x19, x0
    0xaa01_03f4, // mov x20, x1
    0xaa02_03f5, // mov x21, x2
    0xaa03_03f6, // mov x22, x3
    0x1000_0197, // adr x23, table
    0xf840_86e8, // next: ldr x8, [x23], #8
    0xaa13_03e0, // mov x0, x19
    0xaa14_03e1, // mov x1, x20
    0xaa15_03e2, // mov x2, x21
    0xaa16_03e3, // mov x3, x22
    0xb400_0068, // cbz x8, main
    0xd63f_0100, // blr x8
    0x17ff_fff9, // b next
    0xf940_02e8, // main: ldr x8, [x23]
    0xf940_06fe, // ldr x30, [x23, #8]
    0xd61f_0100, // br x8
];

// FrostJIT reserves up to 64 TiB of host virtual address space for each CPU
// (frost::Memory::WINDOW_SIZE_MAX). A 47-bit x86_64 user space cannot hold
// several of those windows, so parallel calls wait for the running guest
// instead of failing to create a CPU.
static RUN_LOCK: Mutex<()> = Mutex::new(());

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RunResult {
    /// What a shell shows: 128 and the signal's number after a signal.
    pub exit_code: i32,
    /// The Darwin signal that ended the program.
    pub signal: Option<u32>,
}

impl RunResult {
    pub fn exited(exit_code: i32) -> Self {
        Self {
            exit_code,
            signal: None,
        }
    }

    pub fn ended_by(signal: u32) -> Self {
        Self {
            exit_code: 128 + signal as i32,
            signal: Some(signal),
        }
    }
}

#[derive(Debug)]
pub enum RunError {
    Load(LoadError),
    CpuUnavailable,
    Host(io::Error),
    MapFailed {
        name: String,
        address: u64,
        size: u64,
    },
    WriteFailed {
        name: String,
        address: u64,
        size: u64,
    },
    ProtectFailed {
        name: String,
        address: u64,
        size: u64,
    },
    StackMapFailed {
        address: u64,
        size: u64,
    },
    TrampolineMapFailed {
        address: u64,
    },
    StartupWriteFailed {
        address: u64,
        size: u64,
    },
    AddressOverflow {
        context: &'static str,
    },
    StartupTooLarge {
        needed: u64,
        stack_size: u64,
    },
    NulInStartupString {
        kind: &'static str,
    },
    UnsupportedEvent {
        reason: ExitReason,
        pc: u64,
    },
    UnsupportedTrap {
        immediate: u16,
        pc: u64,
    },
    UnsupportedSyscall {
        number: u64,
        pc: u64,
    },
    MemoryFault {
        address: u64,
        pc: u64,
    },
    IllegalInstruction {
        pc: u64,
    },
    MissingSymbol {
        symbol: String,
        expected_in: String,
    },
    Bridge(BridgeError),
}

impl fmt::Display for RunError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Load(error) => error.fmt(f),
            Self::CpuUnavailable => write!(f, "could not create an ARM64 CPU"),
            Self::Host(error) => write!(f, "could not start the program: {error}"),
            Self::MapFailed {
                name,
                address,
                size,
            } => {
                write!(
                    f,
                    "could not map segment {name} at 0x{address:x} ({size} bytes)"
                )
            }
            Self::WriteFailed {
                name,
                address,
                size,
            } => {
                write!(
                    f,
                    "could not write segment {name} at 0x{address:x} ({size} bytes)"
                )
            }
            Self::ProtectFailed {
                name,
                address,
                size,
            } => {
                write!(
                    f,
                    "could not protect segment {name} at 0x{address:x} ({size} bytes)"
                )
            }
            Self::StackMapFailed { address, size } => {
                write!(f, "could not map stack at 0x{address:x} ({size} bytes)")
            }
            Self::TrampolineMapFailed { address } => {
                write!(f, "could not map the start code at 0x{address:x}")
            }
            Self::StartupWriteFailed { address, size } => {
                write!(
                    f,
                    "could not write the startup block at 0x{address:x} ({size} bytes)"
                )
            }
            Self::AddressOverflow { context } => write!(f, "{context} address overflows 64 bits"),
            Self::StartupTooLarge { needed, stack_size } => {
                write!(
                    f,
                    "startup arguments and environment need {needed} bytes, but the stack is {stack_size} bytes"
                )
            }
            Self::NulInStartupString { kind } => {
                write!(f, "startup {kind} entry contains a NUL byte")
            }
            Self::UnsupportedEvent { reason, pc } => {
                write!(f, "unexpected CPU event {reason:?} at pc 0x{pc:x}")
            }
            Self::UnsupportedTrap { immediate, pc } => {
                write!(f, "unsupported trap #0x{immediate:x} at pc 0x{pc:x}")
            }
            Self::UnsupportedSyscall { number, pc } => {
                write!(f, "unsupported Darwin syscall {number} at pc 0x{pc:x}")
            }
            Self::MemoryFault { address, pc } => {
                write!(f, "memory fault at 0x{address:x} (pc 0x{pc:x})")
            }
            Self::IllegalInstruction { pc } => write!(f, "illegal instruction at pc 0x{pc:x}"),
            Self::MissingSymbol {
                symbol,
                expected_in,
            } => write!(
                f,
                "the program used {symbol}, which is missing from {expected_in}"
            ),
            Self::Bridge(error) => error.fmt(f),
        }
    }
}

impl std::error::Error for RunError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Load(error) => Some(error),
            Self::Bridge(error) => Some(error),
            _ => None,
        }
    }
}

/// Run a Mach-O program with the Darwin `LC_MAIN` startup: no arguments and
/// an empty environment.
pub fn run_macho(bytes: &[u8], mode: RunMode) -> Result<RunResult, RunError> {
    run_macho_with_args(bytes, mode, &[], &[])
}

/// Run a Mach-O program that was read from a file. Its libraries are found
/// relative to `path`, and `missing` says what to do without them. See
/// [`run_macho_with_args`] for the rest.
pub fn run_macho_file(
    path: &Path,
    bytes: &[u8],
    mode: RunMode,
    missing: Missing,
    args: &[Vec<u8>],
    env: &[Vec<u8>],
) -> Result<RunResult, RunError> {
    run(Some(path), bytes, mode, missing, args, env)
}

/// Run a Mach-O program with the Darwin `LC_MAIN` startup.
///
/// `args` are the guest `argv` entries (usually the program path first) and
/// `env` are the guest `envp` entries in `KEY=VALUE` form. Both must not
/// contain NUL bytes. Like dyld, the entry point receives `argc` in x0,
/// `argv` in x1, `envp` in x2, and the `apple` vector in x3, and a return
/// from the entry point exits with its return value. Only one guest runs at
/// a time in a process; a parallel call waits for the running guest.
pub fn run_macho_with_args(
    bytes: &[u8],
    mode: RunMode,
    args: &[Vec<u8>],
    env: &[Vec<u8>],
) -> Result<RunResult, RunError> {
    run(None, bytes, mode, Missing::Refuse, args, env)
}

fn run(
    path: Option<&Path>,
    bytes: &[u8],
    mode: RunMode,
    missing: Missing,
    args: &[Vec<u8>],
    env: &[Vec<u8>],
) -> Result<RunResult, RunError> {
    let mut syscalls = SyscallTable::new();
    // Before anything else opens a file. A host program that runs a guest from
    // memory keeps its own files.
    if path.is_some() {
        syscalls.inherit_files();
    }
    syscalls.missing = missing;
    let program = loader::load(bytes, path, missing).map_err(RunError::Load)?;
    let main = &program.images[0].macho;
    let entry = main.entry.expect("the parser requires an entry point");
    let _run = RUN_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let cpu = Cpu::new().ok_or(RunError::CpuUnavailable)?;
    let machine = Machine::new().map_err(RunError::Host)?;

    for image in &program.images {
        map_image(&cpu, &mut syscalls, image)?;
    }

    let requested_stack = if main.stack_size == 0 {
        DEFAULT_STACK_SIZE
    } else {
        main.stack_size
    };
    let stack_size = align_up(requested_stack, PAGE_SIZE)
        .ok_or(RunError::AddressOverflow { context: "stack" })?;
    let stack_top = STACK_TOP & !0xf;
    let stack_base = stack_top
        .checked_sub(stack_size)
        .ok_or(RunError::AddressOverflow { context: "stack" })?;
    // The images are mapped first and the stack must not cover them.
    if program.end > stack_base || !cpu.map(stack_base, stack_size, prot::READ_WRITE) {
        return Err(RunError::StackMapFailed {
            address: stack_base,
            size: stack_size,
        });
    }
    syscalls.reserve_mapping(
        stack_base,
        stack_base + stack_size,
        prot::READ_WRITE,
        prot::READ_WRITE_EXEC,
        MappingKind::Anonymous,
    );

    let mut trampoline: Vec<u8> = EXIT_TRAMPOLINE_CODE
        .iter()
        .chain(&START_CODE)
        .flat_map(|word| word.to_le_bytes())
        .collect();
    // Like dyld, end through libSystem's exit if the program has one.
    let return_address = program.exit.unwrap_or(EXIT_TRAMPOLINE);
    let table = program
        .initializers
        .iter()
        .chain([&0, &entry, &return_address]);
    trampoline.extend(table.flat_map(|address| address.to_le_bytes()));
    // Then what every thread's variables start with.
    let locals = &program.thread_locals;
    let templates = EXIT_TRAMPOLINE + trampoline.len() as u64;
    for template in &locals.templates {
        for value in [template.address, template.size, template.offset] {
            trampoline.extend(value.to_le_bytes());
        }
    }
    // The list of images, for libSystem's Images.c. Then the order in which
    // they start, and their names.
    let images = EXIT_TRAMPOLINE + trampoline.len() as u64;
    let start_order = images + 16 * program.images.len() as u64;
    let mut name = start_order + 8 * program.start_order.len() as u64;
    let mut names = Vec::new();
    for image in &program.images {
        trampoline.extend(image.header_address().to_le_bytes());
        trampoline.extend(name.to_le_bytes());
        let start = names.len();
        // The program is named as it was started.
        match (&image.path, args.first()) {
            (Some(path), _) => names.extend(path.as_os_str().as_bytes()),
            (None, Some(argument)) => names.extend(argument),
            (None, None) => {}
        }
        names.push(0);
        name += (names.len() - start) as u64;
    }
    for index in &program.start_order {
        trampoline.extend((*index as u64).to_le_bytes());
    }
    trampoline.extend(names);
    let trampoline_size =
        align_up(trampoline.len() as u64, PAGE_SIZE).ok_or(RunError::AddressOverflow {
            context: "trampoline",
        })?;
    if !cpu.map(EXIT_TRAMPOLINE, trampoline_size, prot::READ_WRITE)
        || !cpu.write(EXIT_TRAMPOLINE, &trampoline)
        || !cpu.protect(EXIT_TRAMPOLINE, trampoline_size, prot::READ_EXEC)
    {
        return Err(RunError::TrampolineMapFailed {
            address: EXIT_TRAMPOLINE,
        });
    }
    syscalls.reserve_mapping(
        EXIT_TRAMPOLINE,
        EXIT_TRAMPOLINE + trampoline_size,
        prot::READ_EXEC,
        prot::READ_EXEC,
        MappingKind::Anonymous,
    );

    if !program.missing.is_empty() {
        let (start, end) = program.missing.range();
        let end = align_up(end, PAGE_SIZE).ok_or(RunError::AddressOverflow {
            context: "missing symbols",
        })?;
        // Without stand-ins nothing is mapped, but mmap must not use it either.
        let memory = &program.missing.memory;
        let protection = match memory.is_empty() {
            true => prot::NONE,
            false => prot::READ_WRITE,
        };
        if !memory.is_empty() {
            let (name, address, size) = ("missing symbols".to_string(), start, end - start);
            if !cpu.map(start, size, protection) || !cpu.write(start, memory) {
                return Err(RunError::MapFailed {
                    name,
                    address,
                    size,
                });
            }
            let count = program.missing.len();
            eprintln!("idunn: {count} names are missing and have stand-ins");
        }
        syscalls.reserve_mapping(start, end, protection, protection, MappingKind::Anonymous);
    }

    // libSystem's `struct startup` (Source/LibSystem/Thread.c).
    if let Some(address) = program.startup {
        let fields = [
            stack_top,
            stack_size,
            locals.size,
            locals.alignment,
            templates,
            locals.templates.len() as u64,
            images,
            program.images.len() as u64,
            start_order,
        ];
        let bytes: Vec<u8> = fields
            .iter()
            .flat_map(|field| field.to_le_bytes())
            .collect();
        if !cpu.write(address, &bytes) {
            return Err(RunError::StartupWriteFailed {
                address,
                size: bytes.len() as u64,
            });
        }
    }

    let startup = build_startup(args, env, stack_top, stack_base, stack_size)?;
    if !cpu.write(startup.block_address, &startup.block) {
        return Err(RunError::StartupWriteFailed {
            address: startup.block_address,
            size: startup.block.len() as u64,
        });
    }

    cpu.set_pc(if program.initializers.is_empty() {
        entry
    } else {
        EXIT_TRAMPOLINE + 4 * EXIT_TRAMPOLINE_CODE.len() as u64
    });
    cpu.set_sp(startup.block_address);
    cpu.set_x(0, startup.argc);
    cpu.set_x(1, startup.argv);
    cpu.set_x(2, startup.envp);
    cpu.set_x(3, startup.apple);
    cpu.set_x(30, return_address);

    Process::new(&program, mode, machine, syscalls).run(cpu)
}

fn map_image(cpu: &Cpu, syscalls: &mut SyscallTable, image: &Image) -> Result<(), RunError> {
    for segment in &image.macho.segments {
        if segment.vmsize == 0 {
            continue;
        }
        // The loader checked that the moved image fits.
        let address = segment.vmaddr.wrapping_add(image.slide);
        let base = address & !(PAGE_SIZE - 1);
        let end = align_up(
            address
                .checked_add(segment.vmsize)
                .ok_or(RunError::AddressOverflow { context: "segment" })?,
            PAGE_SIZE,
        )
        .ok_or(RunError::AddressOverflow { context: "segment" })?;
        // xnu load_segment turns this shape (__PAGEZERO) into the lowest
        // address of the map instead of a mapping.
        if address == 0 && segment.filesize == 0 && segment.initprot == 0 && segment.maxprot == 0 {
            syscalls.raise_map_min(end);
            continue;
        }
        let size = end - base;
        let protection = if segment.read_only_after_fixups() {
            segment.initprot & !prot::WRITE
        } else {
            segment.initprot
        };
        // xnu maps the file pages copy-on-write and the rest as zero-filled
        // anonymous memory.
        let file_end = if segment.filesize == 0 {
            base
        } else {
            align_up(address + segment.filesize, PAGE_SIZE)
                .ok_or(RunError::AddressOverflow { context: "segment" })?
        };
        for (start, end, kind) in [
            (base, file_end, MappingKind::PrivateFile),
            (file_end, end, MappingKind::Anonymous),
        ] {
            syscalls.reserve_mapping(start, end, protection, segment.maxprot, kind);
        }

        if !cpu.map(base, size, prot::READ_WRITE) {
            return Err(RunError::MapFailed {
                name: segment.name.clone(),
                address: base,
                size,
            });
        }
        if segment.filesize > 0 {
            let start = segment.fileoff as usize;
            let end = start + segment.filesize as usize;
            if !cpu.write(address, &image.bytes[start..end]) {
                return Err(RunError::WriteFailed {
                    name: segment.name.clone(),
                    address,
                    size: segment.filesize,
                });
            }
        }
        if !cpu.protect(base, size, protection) {
            return Err(RunError::ProtectFailed {
                name: segment.name.clone(),
                address: base,
                size,
            });
        }
    }
    Ok(())
}

struct Startup {
    block_address: u64,
    block: Vec<u8>,
    argc: u64,
    argv: u64,
    envp: u64,
    apple: u64,
}

/// Lay out the Darwin startup block near the top of the stack: the string
/// area at the highest addresses, then the pointer vectors below it, with
/// `sp` at the `argc` word. The kernel layout also has a word for the main
/// Mach-O header below `argc`; dyld drops that before calling `main`.
fn build_startup(
    args: &[Vec<u8>],
    env: &[Vec<u8>],
    stack_top: u64,
    stack_base: u64,
    stack_size: u64,
) -> Result<Startup, RunError> {
    // xnu's exec_save_path stores apple[0] as "executable_path=" followed by
    // the exec path (EXECUTABLE_KEY in kern_exec.c). The kernel adds more
    // platform entries after it that only libc and dyld read. This layer has
    // no separate exec path, so argv[0] is used.
    let mut apple_entry = b"executable_path=".to_vec();
    if let Some(arg) = args.first() {
        apple_entry.extend_from_slice(arg);
    }

    let mut strings_len: u64 = 0;
    for (kind, entries) in [("argument", args), ("environment", env)] {
        for entry in entries {
            if entry.contains(&0) {
                return Err(RunError::NulInStartupString { kind });
            }
            strings_len = strings_len
                .checked_add(entry.len() as u64 + 1)
                .ok_or(RunError::AddressOverflow { context: "startup" })?;
        }
    }
    strings_len = strings_len
        .checked_add(apple_entry.len() as u64 + 1)
        .ok_or(RunError::AddressOverflow { context: "startup" })?;

    let words = args
        .len()
        .checked_add(env.len())
        .and_then(|count| count.checked_add(5))
        .ok_or(RunError::AddressOverflow { context: "startup" })?;
    let block_size = (words as u64)
        .checked_mul(8)
        .ok_or(RunError::AddressOverflow { context: "startup" })?;

    // Start the 16-byte-aligned pointer block below the string area, then
    // place the strings right above the block so one CPU write covers both.
    let block_address = stack_top
        .checked_sub(strings_len)
        .and_then(|address| address.checked_sub(block_size))
        .map(|address| address & !0xf)
        .ok_or(RunError::AddressOverflow { context: "startup" })?;
    if block_address < stack_base {
        return Err(RunError::StartupTooLarge {
            needed: stack_top - block_address,
            stack_size,
        });
    }
    let strings_at = block_address + block_size;

    let mut string_data = Vec::with_capacity(strings_len as usize);
    let push_string = |entry: &[u8], string_data: &mut Vec<u8>| -> u64 {
        let address = strings_at + string_data.len() as u64;
        string_data.extend_from_slice(entry);
        string_data.push(0);
        address
    };
    let arg_addresses: Vec<u64> = args
        .iter()
        .map(|arg| push_string(arg, &mut string_data))
        .collect();
    let env_addresses: Vec<u64> = env
        .iter()
        .map(|entry| push_string(entry, &mut string_data))
        .collect();
    let apple_address = push_string(&apple_entry, &mut string_data);

    let mut block = Vec::with_capacity(block_size as usize + string_data.len());
    block.extend_from_slice(&(args.len() as u64).to_le_bytes());
    for address in arg_addresses {
        block.extend_from_slice(&address.to_le_bytes());
    }
    block.extend_from_slice(&0u64.to_le_bytes());
    for address in env_addresses {
        block.extend_from_slice(&address.to_le_bytes());
    }
    block.extend_from_slice(&0u64.to_le_bytes());
    block.extend_from_slice(&apple_address.to_le_bytes());
    block.extend_from_slice(&0u64.to_le_bytes());
    block.extend_from_slice(&string_data);

    let argv = block_address + 8;
    let envp = argv + 8 * (args.len() as u64 + 1);
    let apple = envp + 8 * (env.len() as u64 + 1);

    Ok(Startup {
        block_address,
        block,
        argc: args.len() as u64,
        argv,
        envp,
        apple,
    })
}

fn align_up(value: u64, alignment: u64) -> Option<u64> {
    let mask = alignment - 1;
    value.checked_add(mask).map(|value| value & !mask)
}
