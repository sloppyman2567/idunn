use std::fmt;
use std::sync::Mutex;

use crate::frost_cpu::{Cpu, ExitReason, prot};
use crate::macho::{self, MachOError};
use crate::syscalls::{self, MappingKind, SyscallTable};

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
const INTERPRETER_BUDGET: u64 = 1_000_000;
const DARWIN_EXIT: u64 = 1;
const DARWIN_SVC_IMMEDIATE: u16 = 0x80;
// SVC advances the PC, so the trapping instruction is one word back.
const SVC_SIZE: u64 = 4;

// FrostJIT reserves up to 64 TiB of host virtual address space for each CPU
// (frost::Memory::WINDOW_SIZE_MAX). A 47-bit x86_64 user space cannot hold
// several of those windows, so parallel calls wait for the running guest
// instead of failing to create a CPU.
static RUN_LOCK: Mutex<()> = Mutex::new(());

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RunMode {
    Jit,
    Interpreter,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RunResult {
    pub exit_code: i32,
}

#[derive(Debug)]
pub enum RunError {
    MachO(MachOError),
    CpuUnavailable,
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
}

impl fmt::Display for RunError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::MachO(error) => error.fmt(f),
            Self::CpuUnavailable => write!(f, "could not create an ARM64 CPU"),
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
                write!(f, "could not map the exit trampoline at 0x{address:x}")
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
        }
    }
}

impl std::error::Error for RunError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::MachO(error) => Some(error),
            _ => None,
        }
    }
}

/// Run a Mach-O program with the Darwin `LC_MAIN` startup: no arguments and
/// an empty environment.
pub fn run_macho(bytes: &[u8], mode: RunMode) -> Result<RunResult, RunError> {
    run_macho_with_args(bytes, mode, &[], &[])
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
    let image = macho::parse(bytes).map_err(RunError::MachO)?;
    let _run = RUN_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let cpu = Cpu::new().ok_or(RunError::CpuUnavailable)?;
    let mut syscalls = SyscallTable::new();

    for segment in &image.segments {
        if segment.vmsize == 0 {
            continue;
        }
        let base = segment.vmaddr & !(PAGE_SIZE - 1);
        let end = align_up(
            segment
                .vmaddr
                .checked_add(segment.vmsize)
                .ok_or(RunError::AddressOverflow { context: "segment" })?,
            PAGE_SIZE,
        )
        .ok_or(RunError::AddressOverflow { context: "segment" })?;
        // xnu load_segment turns this shape (__PAGEZERO) into the lowest
        // address of the map instead of a mapping.
        if segment.vmaddr == 0
            && segment.filesize == 0
            && segment.initprot == 0
            && segment.maxprot == 0
        {
            syscalls.raise_map_min(end);
            continue;
        }
        let size = end - base;
        // xnu maps the file pages copy-on-write and the rest as zero-filled
        // anonymous memory.
        let file_end = if segment.filesize == 0 {
            base
        } else {
            align_up(segment.vmaddr + segment.filesize, PAGE_SIZE)
                .ok_or(RunError::AddressOverflow { context: "segment" })?
        };
        for (start, end, kind) in [
            (base, file_end, MappingKind::PrivateFile),
            (file_end, end, MappingKind::Anonymous),
        ] {
            syscalls.reserve_mapping(start, end, segment.initprot, segment.maxprot, kind);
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
            if !cpu.write(segment.vmaddr, &bytes[start..end]) {
                return Err(RunError::WriteFailed {
                    name: segment.name.clone(),
                    address: segment.vmaddr,
                    size: segment.filesize,
                });
            }
        }
        if !cpu.protect(base, size, segment.initprot) {
            return Err(RunError::ProtectFailed {
                name: segment.name.clone(),
                address: base,
                size,
            });
        }
    }

    let requested_stack = if image.stack_size == 0 {
        DEFAULT_STACK_SIZE
    } else {
        image.stack_size
    };
    let stack_size = align_up(requested_stack, PAGE_SIZE)
        .ok_or(RunError::AddressOverflow { context: "stack" })?;
    let stack_top = STACK_TOP & !0xf;
    let stack_base = stack_top
        .checked_sub(stack_size)
        .ok_or(RunError::AddressOverflow { context: "stack" })?;
    if !cpu.map(stack_base, stack_size, prot::READ_WRITE) {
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

    let trampoline: Vec<u8> = EXIT_TRAMPOLINE_CODE
        .iter()
        .flat_map(|word| word.to_le_bytes())
        .collect();
    if !cpu.map(EXIT_TRAMPOLINE, PAGE_SIZE, prot::READ_WRITE)
        || !cpu.write(EXIT_TRAMPOLINE, &trampoline)
        || !cpu.protect(EXIT_TRAMPOLINE, PAGE_SIZE, prot::READ_EXEC)
    {
        return Err(RunError::TrampolineMapFailed {
            address: EXIT_TRAMPOLINE,
        });
    }
    syscalls.reserve_mapping(
        EXIT_TRAMPOLINE,
        EXIT_TRAMPOLINE + PAGE_SIZE,
        prot::READ_EXEC,
        prot::READ_EXEC,
        MappingKind::Anonymous,
    );

    let startup = build_startup(args, env, stack_top, stack_base, stack_size)?;
    if !cpu.write(startup.block_address, &startup.block) {
        return Err(RunError::StartupWriteFailed {
            address: startup.block_address,
            size: startup.block.len() as u64,
        });
    }

    cpu.set_pc(image.entry);
    cpu.set_sp(startup.block_address);
    cpu.set_x(0, startup.argc);
    cpu.set_x(1, startup.argv);
    cpu.set_x(2, startup.envp);
    cpu.set_x(3, startup.apple);
    cpu.set_x(30, EXIT_TRAMPOLINE);

    loop {
        let reason = match mode {
            RunMode::Jit => cpu.run(),
            RunMode::Interpreter => cpu.run_budget(INTERPRETER_BUDGET),
        };
        match reason {
            ExitReason::BudgetExpired if mode == RunMode::Interpreter => continue,
            ExitReason::SupervisorCall => {
                let immediate = cpu.trap_immediate();
                let svc_pc = cpu.pc().wrapping_sub(SVC_SIZE);
                if immediate != DARWIN_SVC_IMMEDIATE {
                    return Err(RunError::UnsupportedTrap {
                        immediate,
                        pc: svc_pc,
                    });
                }
                let number = cpu.x(16);
                if number == DARWIN_EXIT {
                    return Ok(RunResult {
                        exit_code: cpu.x(0) as i32,
                    });
                }
                if SyscallTable::is_supported(number) {
                    // The kernel clears the carry flag before dispatch and
                    // keeps N, Z and V. On error x0 is the errno, x1 is zero
                    // and the carry flag is set (xnu bsd/dev/arm/systemcalls.c).
                    let nzcv = cpu.nzcv() & !syscalls::CARRY_FLAG;
                    match syscalls.handle(&cpu, number) {
                        Ok(value) => {
                            // xnu arm64 arm_prepare_u64_syscall_return puts
                            // uu_rval[0] in x0 and uu_rval[1] in x1 for int
                            // returns (pipe returns both fds this way).
                            cpu.set_x(0, value.x0);
                            cpu.set_x(1, value.x1);
                            cpu.set_nzcv(nzcv);
                        }
                        Err(errno) => {
                            cpu.set_x(0, u64::from(errno as u32));
                            cpu.set_x(1, 0);
                            cpu.set_nzcv(nzcv | syscalls::CARRY_FLAG);
                        }
                    }
                    continue;
                }
                return Err(RunError::UnsupportedSyscall { number, pc: svc_pc });
            }
            ExitReason::MemoryFault => {
                return Err(RunError::MemoryFault {
                    address: cpu.fault_address(),
                    pc: cpu.pc(),
                });
            }
            ExitReason::IllegalInstruction => {
                return Err(RunError::IllegalInstruction { pc: cpu.pc() });
            }
            other => {
                return Err(RunError::UnsupportedEvent {
                    reason: other,
                    pc: cpu.pc(),
                });
            }
        }
    }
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
