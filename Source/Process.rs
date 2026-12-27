//! A running guest process: its threads, and what they ask the host for.
//!
//! Each guest thread runs on a host thread of its own. The guest's libSystem
//! starts and ends them with `bsdthread_create` and `bsdthread_terminate`, as
//! macOS's does, and builds its locks on `ulock_wait` and `ulock_wake`.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::thread::{self, Scope};
use std::time::Duration;

use crate::frost_cpu::{Cpu, ExitReason};
use crate::host_sdl::{self, HostSdl};
use crate::loader::Program;
use crate::machine::{Guest, Machine, RunMode, lock};
use crate::runner::{RunError, RunResult};
use crate::syscalls::{self, SyscallResult, SyscallTable};
use crate::waits::Waits;

const DARWIN_SVC_IMMEDIATE: u16 = 0x80;
// SVC advances the PC, so the trapping instruction is one word back.
const SVC_SIZE: u64 = 4;

// xnu bsd/kern/syscalls.master.
const DARWIN_EXIT: u64 = 1;
const DARWIN_SEMWAIT_SIGNAL: u64 = 334;
const DARWIN_BSDTHREAD_CREATE: u64 = 360;
const DARWIN_BSDTHREAD_TERMINATE: u64 = 361;
const DARWIN_BSDTHREAD_REGISTER: u64 = 366;
const DARWIN_THREAD_SELFID: u64 = 372;
const DARWIN_ULOCK_WAIT: u64 = 515;
const DARWIN_ULOCK_WAKE: u64 = 516;
const DARWIN_ULOCK_WAIT2: u64 = 544;
// A negative number is a Mach trap (osfmk/kern/syscall_sw.c).
const MACH_SWTCH_PRI: u64 = -59i64 as u64;
// Processor calls, chosen by x3 (osfmk/arm64/machine_routines.c).
const PLATFORM_SYSCALL: u64 = 0x8000_0000;
const PLATFORM_SET_CTHREAD: u32 = 2;
const PLATFORM_GET_CTHREAD: u32 = 3;

// libpthread kern/kern_support.c.
const PTHREAD_START_CUSTOM: u32 = 0x0100_0000;
const PTHREAD_START_SUSPENDED: u32 = 0x2000_0000;
/// Mach port names end in 3. Programs only compare them.
const FIRST_THREAD_PORT: u64 = 0x103;
const FIRST_THREAD_ID: u64 = 0x1000;

const ENOMEM: i32 = 12;
const EINVAL: i32 = 22;
const ENOTSUP: i32 = 45;
const ETIMEDOUT: i32 = 60;

pub struct Process<'a> {
    program: &'a Program<'a>,
    mode: RunMode,
    machine: Machine,
    syscalls: Mutex<SyscallTable>,
    waits: Waits,
    sdl: OnceLock<HostSdl>,
    /// Where new threads begin, from `bsdthread_register`. Zero before it.
    thread_start: AtomicU64,
    /// How many threads the program has created.
    created: AtomicU64,
    /// How the process ended. The first thread that ends it decides.
    outcome: OnceLock<Result<RunResult, RunError>>,
}

/// What a thread does after a call.
enum Next {
    Continue,
    EndThread,
    EndProcess(Result<RunResult, RunError>),
}

impl<'a> Process<'a> {
    pub fn new(
        program: &'a Program<'a>,
        mode: RunMode,
        machine: Machine,
        syscalls: SyscallTable,
    ) -> Self {
        Self {
            program,
            mode,
            machine,
            syscalls: Mutex::new(syscalls),
            waits: Waits::default(),
            sdl: OnceLock::new(),
            thread_start: AtomicU64::new(0),
            created: AtomicU64::new(0),
            outcome: OnceLock::new(),
        }
    }

    /// Run the main thread on this host thread until the process ends.
    pub fn run(self, main: Cpu) -> Result<RunResult, RunError> {
        thread::scope(|scope| self.run_thread(scope, main, 0));
        // As on macOS, a process whose threads have all ended exits with 0.
        self.outcome
            .into_inner()
            .unwrap_or(Ok(RunResult { exit_code: 0 }))
    }

    fn run_thread<'scope>(&'scope self, scope: &'scope Scope<'scope, '_>, cpu: Cpu, index: u64) {
        let guest = Guest {
            cpu: &cpu,
            machine: &self.machine,
        };
        while let Some(reason) = self.machine.execute(&cpu, self.mode) {
            let next = match reason {
                ExitReason::SupervisorCall => self.supervisor_call(scope, &guest, index),
                _ => Next::EndProcess(Err(self.stopped(&cpu, reason))),
            };
            match next {
                Next::Continue => {}
                Next::EndThread => return,
                Next::EndProcess(outcome) => {
                    // A second thread that ends the process comes too late.
                    let _ = self.outcome.set(outcome);
                    self.machine.end();
                    self.waits.end();
                    return;
                }
            }
        }
    }

    /// The error for something the program cannot go on after.
    fn stopped(&self, cpu: &Cpu, reason: ExitReason) -> RunError {
        let pc = cpu.pc();
        match reason {
            ExitReason::MemoryFault => {
                let address = cpu.fault_address();
                match self.program.missing_at(address) {
                    Some(missing) => RunError::MissingSymbol {
                        symbol: missing.symbol.clone(),
                        expected_in: missing.expected_in.clone(),
                    },
                    None => RunError::MemoryFault { address, pc },
                }
            }
            ExitReason::IllegalInstruction => RunError::IllegalInstruction { pc },
            reason => RunError::UnsupportedEvent { reason, pc },
        }
    }

    fn supervisor_call<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        guest: &Guest,
        index: u64,
    ) -> Next {
        let cpu = guest.cpu;
        let immediate = cpu.trap_immediate();
        if immediate == host_sdl::SVC_IMMEDIATE {
            return match self.call_sdl(guest) {
                Ok(()) => Next::Continue,
                Err(error) => Next::EndProcess(Err(error)),
            };
        }
        let pc = cpu.pc().wrapping_sub(SVC_SIZE);
        if immediate != DARWIN_SVC_IMMEDIATE {
            return Next::EndProcess(Err(RunError::UnsupportedTrap { immediate, pc }));
        }

        let number = cpu.x(16);
        // The kernel clears the carry flag before dispatch and keeps N, Z and
        // V. On error x0 is the errno, x1 is zero and the carry flag is set
        // (xnu bsd/dev/arm/systemcalls.c).
        let nzcv = cpu.nzcv() & !syscalls::CARRY_FLAG;
        let result = match number {
            DARWIN_EXIT => {
                return Next::EndProcess(Ok(RunResult {
                    exit_code: cpu.x(0) as i32,
                }));
            }
            DARWIN_BSDTHREAD_TERMINATE => {
                self.end_thread(guest);
                return Next::EndThread;
            }
            MACH_SWTCH_PRI => {
                thread::yield_now();
                cpu.set_x(0, 0);
                return Next::Continue;
            }
            PLATFORM_SYSCALL => match cpu.x(3) as u32 {
                PLATFORM_SET_CTHREAD => {
                    let mut state = cpu.state();
                    state.tpidrro_el0 = cpu.x(0);
                    cpu.set_state(&state);
                    return Next::Continue;
                }
                PLATFORM_GET_CTHREAD => {
                    cpu.set_x(0, cpu.state().tpidrro_el0);
                    return Next::Continue;
                }
                _ => return Next::EndProcess(Err(RunError::UnsupportedSyscall { number, pc })),
            },
            _ => self.thread_call(scope, guest, number, index),
        };
        let result = match result {
            Some(result) => result.map(SyscallResult::one),
            None if SyscallTable::is_supported(number) => {
                SyscallTable::handle(&self.syscalls, guest, number)
            }
            None => return Next::EndProcess(Err(RunError::UnsupportedSyscall { number, pc })),
        };
        match result {
            // xnu arm64 arm_prepare_u64_syscall_return puts uu_rval[0] in x0
            // and uu_rval[1] in x1 for int returns (pipe returns both fds this
            // way).
            Ok(value) => {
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
        Next::Continue
    }

    /// The system calls about threads. `None` for other numbers.
    fn thread_call<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        guest: &Guest,
        number: u64,
        index: u64,
    ) -> Option<Result<u64, i32>> {
        let operation = guest.x(0) as u32;
        let (address, value, timeout) = (guest.x(1), guest.x(2), guest.x(3));
        Some(match number {
            DARWIN_BSDTHREAD_REGISTER => {
                // The kernel also takes a thread's size and offsets in it,
                // which our libSystem does not need.
                let start = guest.x(0);
                let first = self.thread_start.compare_exchange(
                    0,
                    start,
                    Ordering::Relaxed,
                    Ordering::Relaxed,
                );
                first.map(|_| 0).map_err(|_| EINVAL)
            }
            DARWIN_BSDTHREAD_CREATE => self.create_thread(scope, guest),
            DARWIN_THREAD_SELFID => Ok(FIRST_THREAD_ID + index),
            // Without a semaphore this is how `nanosleep` sleeps.
            DARWIN_SEMWAIT_SIGNAL => self.sleep(guest),
            DARWIN_ULOCK_WAIT => {
                // Microseconds in 32 bits. Zero waits without an end.
                let timeout = Some(timeout as u32)
                    .filter(|timeout| *timeout != 0)
                    .map(|timeout| Duration::from_micros(timeout.into()));
                self.waits.wait(guest, operation, address, value, timeout)
            }
            DARWIN_ULOCK_WAIT2 => {
                let timeout = Some(timeout)
                    .filter(|timeout| *timeout != 0)
                    .map(Duration::from_nanos);
                self.waits.wait(guest, operation, address, value, timeout)
            }
            DARWIN_ULOCK_WAKE => self.waits.wake(operation, address),
            _ => return None,
        })
    }

    /// `bsdthread_create(func, arg, stack, pthread, flags)`. The new thread
    /// begins at the registered start function with these registers (libpthread
    /// kern/kern_support.c).
    fn create_thread<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        guest: &Guest,
    ) -> Result<u64, i32> {
        let start = self.thread_start.load(Ordering::Relaxed);
        let (function, argument) = (guest.x(0), guest.x(1));
        let (stack, pthread, flags) = (guest.x(2), guest.x(3), guest.x(4) as u32);
        if start == 0 || flags & PTHREAD_START_CUSTOM == 0 {
            return Err(EINVAL);
        }
        if flags & PTHREAD_START_SUSPENDED != 0 {
            return Err(ENOTSUP);
        }
        let cpu = guest.create_sibling().ok_or(ENOMEM)?;
        let index = self.created.fetch_add(1, Ordering::Relaxed) + 1;
        let port = FIRST_THREAD_PORT + index * 0x100;
        let registers = [pthread, port, function, argument, stack, flags.into()];
        for (register, value) in registers.into_iter().enumerate() {
            cpu.set_x(register as u32, value);
        }
        cpu.set_sp(stack);
        cpu.set_pc(start);
        thread::Builder::new()
            .name(format!("guest {index}"))
            .spawn_scoped(scope, move || self.run_thread(scope, cpu, index))
            .map_err(|_| ENOMEM)?;
        Ok(pthread)
    }

    /// `bsdthread_terminate(stack, size, port, semaphore)`. The guest cannot
    /// free the stack it runs on, so the host does it. Our libSystem does not
    /// use the semaphore.
    fn end_thread(&self, guest: &Guest) {
        let (stack, size) = (guest.x(0), guest.x(1));
        if stack != 0 && size != 0 {
            let _ = lock(&self.syscalls).unmap(guest, stack, size);
        }
    }

    /// `__semwait_signal(semaphore, mutex, has_timeout, relative, seconds,
    /// nanoseconds)`.
    fn sleep(&self, guest: &Guest) -> Result<u64, i32> {
        let [semaphore, mutex, has_timeout, relative] = [0, 1, 2, 3].map(|x| guest.x(x) as u32);
        if semaphore != 0 || mutex != 0 || has_timeout == 0 || relative == 0 {
            return Err(ENOTSUP);
        }
        let seconds = u64::try_from(guest.x(4) as i64).map_err(|_| EINVAL)?;
        let nanoseconds = u32::try_from(guest.x(5) as i32)
            .ok()
            .filter(|nanoseconds| *nanoseconds < 1_000_000_000)
            .ok_or(EINVAL)?;
        self.waits.sleep(Duration::new(seconds, nanoseconds));
        Err(ETIMEDOUT)
    }

    fn call_sdl(&self, guest: &Guest) -> Result<(), RunError> {
        let sdl = match self.sdl.get() {
            Some(sdl) => sdl,
            None => {
                let sdl = HostSdl::open().map_err(RunError::Bridge)?;
                self.sdl.get_or_init(|| sdl)
            }
        };
        let (x0, x1) = sdl.call(guest, guest.x(16)).map_err(RunError::Bridge)?;
        guest.cpu.set_x(0, x0);
        guest.cpu.set_x(1, x1);
        Ok(())
    }
}
