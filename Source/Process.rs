//! A running guest process: its threads, and what they ask the host for.
//!
//! Each guest thread runs on a host thread of its own. The guest's libSystem
//! starts and ends them with `bsdthread_create` and `bsdthread_terminate`, as
//! macOS's does, and builds its locks on `ulock_wait` and `ulock_wake`.

use std::collections::HashSet;
use std::ffi::c_int;
use std::fs::File;
use std::io;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread::{self, Scope};
use std::time::Duration;

use crate::frost_cpu::{Cpu, ExitReason};
use crate::host_bridge::HostBridge;
use crate::host_certificates::{self, HostCertificates};
use crate::host_drawing;
use crate::host_library::BridgeError;
use crate::host_math;
use crate::host_metal;
use crate::host_names::{self, HostNames};
use crate::host_regex::{self, HostRegex};
use crate::host_sdl;
use crate::host_transfers::{self, HostTransfers};
use crate::host_window;
use crate::host_zlib::{self, HostZlib};
use crate::late_libraries::{self, Libraries};
use crate::machine::{Guest, Machine, RunMode, lock};
use crate::missing::{Missing, MissingSymbol};
use crate::ports::{self, Ports};
use crate::runner::{RunError, RunResult};
use crate::signals::{
    self, ERESTART, Fault, SIGBUS, SIGILL, SIGSEGV, SIGTRAP, Signals, ThreadSignals,
};
use crate::syscalls::{self, DARWIN_PSELECT, SyscallResult, SyscallTable, kqueue};
use crate::threads::watched;

const DARWIN_SVC_IMMEDIATE: u16 = 0x80;
// SVC advances the PC, so the trapping instruction is one word back.
const SVC_SIZE: u64 = 4;

// xnu bsd/kern/syscalls.master.
const DARWIN_EXIT: u64 = 1;
const DARWIN_FORK: u64 = 2;
const DARWIN_VFORK: u64 = 66;
const DARWIN_KILL: u64 = 37;
const DARWIN_SIGACTION: u64 = 46;
const DARWIN_SIGPROCMASK: u64 = 48;
const DARWIN_SIGPENDING: u64 = 52;
const DARWIN_SIGALTSTACK: u64 = 53;
const DARWIN_SETITIMER: u64 = 83;
const DARWIN_GETITIMER: u64 = 86;
const DARWIN_SIGSUSPEND: u64 = 111;
const DARWIN_SIGRETURN: u64 = 184;
const DARWIN_PTHREAD_KILL: u64 = 328;
const DARWIN_PTHREAD_SIGMASK: u64 = 329;
const DARWIN_SIGWAIT: u64 = 330;
const DARWIN_DISABLE_THREADSIGNAL: u64 = 331;
const DARWIN_SEMWAIT_SIGNAL: u64 = 334;
const DARWIN_BSDTHREAD_CREATE: u64 = 360;
const DARWIN_BSDTHREAD_TERMINATE: u64 = 361;
const DARWIN_BSDTHREAD_REGISTER: u64 = 366;
const DARWIN_THREAD_SELFID: u64 = 372;
const DARWIN_ULOCK_WAIT: u64 = 515;
const DARWIN_ULOCK_WAKE: u64 = 516;
const DARWIN_ULOCK_WAIT2: u64 = 544;
// A negative number is a Mach trap (osfmk/kern/syscall_sw.c).
const MACH_THREAD_SELF: u64 = -27i64 as u64;
const MACH_SWTCH_PRI: u64 = -59i64 as u64;
// Processor calls, chosen by x3 (osfmk/arm64/machine_routines.c).
const PLATFORM_SYSCALL: u64 = 0x8000_0000;
const PLATFORM_SET_CTHREAD: u32 = 2;
const PLATFORM_GET_CTHREAD: u32 = 3;

// libpthread kern/kern_support.c.
const PTHREAD_START_CUSTOM: u32 = 0x0100_0000;
const PTHREAD_START_SUSPENDED: u32 = 0x2000_0000;
/// Mach thread port names end in 3, and the program's own is the second one, as on macOS.
const FIRST_THREAD_PORT: u32 = 0x103;
const FIRST_THREAD_ID: u64 = 0x1000;

fn port(index: u64) -> u32 {
    let place = if index == 0 { 0 } else { index as u32 + 1 };
    FIRST_THREAD_PORT + place * 0x100
}

/// `svc` of Source/Frameworks/Foundation/Object.m.
const MISSING_MESSAGE_IMMEDIATE: u16 = 0x52;
/// `svc` of the thread calls in Source/Libraries/LibSystem/Syscalls.c.
const MACH_THREAD_IMMEDIATE: u16 = 0x55;
const MAX_NAME_SIZE: usize = 4096;

const EINTR: i32 = 4;
const ENOMEM: i32 = 12;
const EAGAIN: i32 = 35;
const EINVAL: i32 = 22;
const ENOTSUP: i32 = 45;
const ETIMEDOUT: i32 = 60;

pub struct Process<'a> {
    libraries: Mutex<Libraries<'a>>,
    /// What to do about symbols that no library has.
    missing_policy: Missing,
    mode: RunMode,
    machine: Machine,
    syscalls: Mutex<SyscallTable>,
    sdl: OnceLock<HostBridge>,
    metal: OnceLock<HostBridge>,
    window: OnceLock<HostBridge>,
    drawing: OnceLock<HostBridge>,
    zlib: OnceLock<HostZlib>,
    certificates: OnceLock<HostCertificates>,
    names: HostNames,
    ports: Ports,
    transfers: OnceLock<HostTransfers>,
    regex: OnceLock<HostRegex>,
    /// Where new threads begin, from `bsdthread_register`. Zero before it.
    thread_start: AtomicU64,
    /// How many threads the program has created.
    created: AtomicU64,
    /// Set in a child of `fork`, which has only one of the host's threads.
    forked: AtomicBool,
    /// What `report_missing` named already.
    reported: Mutex<HashSet<String>>,
    /// How the process ended. The first thread that ends it decides.
    outcome: OnceLock<Result<RunResult, RunError>>,
}

/// The new x0 and x1, or `None` if the guest has to make the call again.
type HostResult = Result<Option<(u64, u64)>, BridgeError>;

/// What a thread does after a call.
enum Next {
    Continue,
    EndThread,
    EndProcess(Result<RunResult, RunError>),
}

impl<'a> Process<'a> {
    pub fn new(
        libraries: Libraries<'a>,
        mode: RunMode,
        machine: Machine,
        syscalls: SyscallTable,
    ) -> io::Result<Self> {
        Ok(Self {
            missing_policy: libraries.loader.missing_policy,
            libraries: Mutex::new(libraries),
            mode,
            machine,
            syscalls: Mutex::new(syscalls),
            sdl: OnceLock::new(),
            metal: OnceLock::new(),
            window: OnceLock::new(),
            drawing: OnceLock::new(),
            zlib: OnceLock::new(),
            certificates: OnceLock::new(),
            names: HostNames::default(),
            ports: Ports::new()?,
            transfers: OnceLock::new(),
            regex: OnceLock::new(),
            thread_start: AtomicU64::new(0),
            created: AtomicU64::new(0),
            forked: AtomicBool::new(false),
            reported: Mutex::default(),
            outcome: OnceLock::new(),
        })
    }

    /// Run the main thread on this host thread until the process ends.
    pub fn run(self, main: Cpu) -> Result<RunResult, RunError> {
        thread::scope(
            |scope| match ThreadSignals::new(port(0), signals::inherited_mask()) {
                Ok(signals) => self.run_thread(scope, main, signals, 0),
                Err(error) => self.end(Err(RunError::Host(error))),
            },
        );
        Signals::stop_forwarding();
        // As on macOS, a process whose threads have all ended exits with 0.
        self.outcome
            .into_inner()
            .unwrap_or(Ok(RunResult::exited(0)))
    }

    fn run_thread<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        cpu: Cpu,
        signals: ThreadSignals,
        index: u64,
    ) {
        let guest = Guest::new(&cpu, &self.machine, Arc::new(signals));
        if index == 0 && guest.thread.blocked() != 0 {
            self.forward_signals(scope);
            (self.machine.signals).take_over_mask(guest.thread.blocked());
        }
        loop {
            if let signals::Next::End(signal) = self.machine.signals.next(&guest) {
                return self.end(Ok(RunResult::ended_by(signal)));
            }
            let Some(reason) = self.machine.execute(&guest, self.mode) else {
                return;
            };
            let next = match reason {
                // A signal: the next round handles it.
                ExitReason::Stopped => Next::Continue,
                ExitReason::SupervisorCall => self.supervisor_call(scope, &guest, index),
                _ => self.fault(&guest, reason),
            };
            match next {
                Next::Continue => {}
                Next::EndThread => {
                    drop(guest);
                    if self.forked.load(Ordering::Relaxed) && !self.machine.signals.has_threads() {
                        self.leave_child(Ok(RunResult::exited(0)));
                    }
                    return;
                }
                Next::EndProcess(outcome) => return self.end(outcome),
            }
        }
    }

    /// End the process. A second thread that does so comes too late.
    fn end(&self, outcome: Result<RunResult, RunError>) {
        if self.forked.load(Ordering::Relaxed) {
            self.leave_child(outcome);
        }
        let _ = self.outcome.set(outcome);
        self.machine.end();
        self.machine.waits.end();
    }

    /// End a child of `fork`. The host's threads that the caller would wait for
    /// are only in the parent, so nothing here returns.
    fn leave_child(&self, outcome: Result<RunResult, RunError>) -> ! {
        let code = match outcome {
            Ok(result) => {
                if let Some(signal) = result.signal {
                    signals::end_process_with(signal);
                }
                result.exit_code & 0xff
            }
            Err(error) => {
                eprintln!("idunn: forked process: {error}");
                1
            }
        };
        // SAFETY: ends the process without running exit handlers.
        unsafe { _exit(code) }
    }

    /// `fork`. As in xnu, x1 tells the child from the parent.
    fn fork<'scope>(&'scope self, scope: &'scope Scope<'scope, '_>, guest: &Guest) -> Next {
        let parent = std::process::id();
        let blocked = signals::block_host_signals();
        let result = {
            // The child has only this thread, so no other one may hold a lock.
            let _libraries = lock(&self.libraries);
            let mut syscalls = lock(&self.syscalls);
            let _reading = lock(&syscalls::STDIN_READING);
            let _sockets = syscalls::SOCKET_LOCKS.write();
            let queues = syscalls.queues();
            let mut queues = kqueue::hold(&queues);
            let mut ports = self.ports.hold();
            let result = guest.fork();
            match result {
                Ok(0) => {
                    queues.forget();
                    syscalls.forget_children();
                    ports.forget();
                }
                Ok(child) => syscalls.add_child(child),
                Err(_) => {}
            }
            result
        };
        let (x0, x1, carry) = match result {
            Ok(0) => {
                self.forked.store(true, Ordering::Relaxed);
                if let Some(event) = signals::renew_forwarding() {
                    self.start_forwarder(scope, event);
                }
                (u64::from(parent), 1, 0)
            }
            Ok(child) => (child as u64, 0, 0),
            Err(_) => (EAGAIN as u64, 0, syscalls::CARRY_FLAG),
        };
        drop(blocked);
        guest.cpu.set_x(0, x0);
        guest.cpu.set_x(1, x1);
        (guest.cpu).set_nzcv(guest.cpu.nzcv() & !syscalls::CARRY_FLAG | carry);
        Next::Continue
    }

    /// Begin to pass host signals on, if that did not happen yet.
    fn forward_signals<'scope>(&'scope self, scope: &'scope Scope<'scope, '_>) {
        if let Some(event) = self.machine.signals.start_forwarding() {
            self.start_forwarder(scope, event);
        }
    }

    fn start_forwarder<'scope>(&'scope self, scope: &'scope Scope<'scope, '_>, event: File) {
        // Without this thread, only signals from outside get lost.
        let _ = thread::Builder::new()
            .name("signals".to_owned())
            .spawn_scoped(scope, watched(move || self.machine.forward_signals(&event)));
    }

    /// Let the program handle a fault, or stop with an error that explains it.
    fn fault(&self, guest: &Guest, reason: ExitReason) -> Next {
        // ESR_EL1 classes: a data or instruction abort from user code, with
        // the kind of fault, a breakpoint, and an unknown instruction.
        const DATA_ABORT: u32 = 0x24 << 26 | 1 << 25;
        const INSTRUCTION_ABORT: u32 = 0x20 << 26 | 1 << 25;
        const TRANSLATION_FAULT: u32 = 0x07;
        const PERMISSION_FAULT: u32 = 0x0f;
        const BREAKPOINT: u32 = 0x3c << 26 | 1 << 25;
        let pc = guest.cpu.pc();
        let fault = match reason {
            ExitReason::MemoryFault => {
                let address = guest.cpu.fault_address();
                let missing = lock(&self.libraries).loader.missing().at(address).cloned();
                if let Some(missing) = &missing
                    && self.missing_policy == Missing::Stub
                    && address == pc
                    && missing.returns()
                {
                    self.return_zero(guest.cpu, missing);
                    return Next::Continue;
                }
                if missing.is_some() {
                    None
                } else {
                    // xnu ux_exception: SIGSEGV where nothing is mapped, else
                    // SIGBUS. Both codes come from sendsig.
                    let mapped = lock(&self.syscalls).is_mapped(address);
                    let abort = if address == pc {
                        INSTRUCTION_ABORT
                    } else {
                        DATA_ABORT
                    };
                    Some(if mapped {
                        (SIGBUS, address, 1, abort | PERMISSION_FAULT)
                    } else {
                        (SIGSEGV, address, 2, abort | TRANSLATION_FAULT)
                    })
                }
            }
            ExitReason::IllegalInstruction => Some((SIGILL, pc, 2, 1 << 25)),
            ExitReason::Breakpoint => Some((SIGTRAP, pc, 0, BREAKPOINT)),
            _ => None,
        };
        let handled = fault.and_then(|(signal, address, code, syndrome)| {
            let fault = Fault {
                address,
                code,
                syndrome,
            };
            self.machine.signals.handle_fault(guest, signal, fault)
        });
        match handled {
            Some(signals::Next::Continue) => Next::Continue,
            Some(signals::Next::End(signal)) => Next::EndProcess(Ok(RunResult::ended_by(signal))),
            None => Next::EndProcess(Err(self.stopped(guest.cpu, reason))),
        }
    }

    /// End a call of a missing function with zero in every register that can
    /// hold a result, as a message to nil does.
    fn return_zero(&self, cpu: &Cpu, missing: &MissingSymbol) {
        let library = missing.expected_in.rsplit('/').next();
        let library = library.unwrap_or(&missing.expected_in);
        self.report_missing(format!("{} ({library})", missing.symbol));
        let mut state = cpu.state();
        (state.x[0], state.x[1]) = (0, 0);
        state.v[..4].fill([0; 2]);
        state.pc = state.x[30];
        cpu.set_state(&state);
    }

    /// `idunn_report_message(class, selector, class name, is_class)`: Foundation
    /// asks about a message that an object does not understand. Returns 1 if the
    /// program goes on without the method.
    fn missing_message(&self, guest: &Guest) -> u64 {
        if self.missing_policy != Missing::Stub {
            return 0;
        }
        let text = |address| {
            let text = syscalls::read_text(guest, address, MAX_NAME_SIZE, EINVAL);
            String::from_utf8_lossy(&text.unwrap_or_default()).into_owned()
        };
        // A method that a program's class would inherit from a missing one.
        let libraries = lock(&self.libraries);
        let missing_symbols = libraries.loader.missing();
        let mut class = guest.x(0);
        let mut missing = None;
        while class != 0 && missing.is_none() {
            missing = missing_symbols.class_at(class);
            let mut above = [0; 8];
            if !guest.read(class.wrapping_add(8), &mut above) {
                break;
            }
            class = u64::from_le_bytes(above);
        }
        let name = missing.map_or_else(|| text(guest.x(2)), str::to_string);
        let kind = if guest.x(3) != 0 { '+' } else { '-' };
        self.report_missing(format!("{kind}[{name} {}]", text(guest.x(1))));
        1
    }

    /// Name something missing when the program uses it for the first time.
    fn report_missing(&self, what: String) {
        let mut reported = lock(&self.reported);
        if !reported.contains(&what) {
            eprintln!("idunn: missing: {what}");
            reported.insert(what);
        }
    }

    /// The error for something the program cannot go on after.
    fn stopped(&self, cpu: &Cpu, reason: ExitReason) -> RunError {
        let pc = cpu.pc();
        match reason {
            ExitReason::MemoryFault => {
                let address = cpu.fault_address();
                let missing = lock(&self.libraries).loader.missing().at(address).cloned();
                match missing {
                    Some(missing) => RunError::MissingSymbol {
                        symbol: missing.symbol,
                        expected_in: missing.expected_in,
                    },
                    None => RunError::MemoryFault { address, pc },
                }
            }
            ExitReason::IllegalInstruction => RunError::IllegalInstruction { pc },
            reason => RunError::UnsupportedEvent { reason, pc },
        }
    }

    /// libSystem's Mach thread calls. Return a kern_return_t directly.
    fn mach_thread_call(&self, guest: &Guest) -> u64 {
        const INVALID_ADDRESS: u64 = 1;
        const INVALID_ARGUMENT: u64 = 4;
        const FAILURE: u64 = 5;
        let port = guest.x(0) as u32;
        match guest.x(16) {
            1 => {
                return if self.machine.inspect_thread(port, true).is_some() {
                    0
                } else {
                    INVALID_ARGUMENT
                };
            }
            2 => {
                return match self.machine.resume_thread(port) {
                    Some(true) => 0,
                    Some(false) => FAILURE,
                    None => INVALID_ARGUMENT,
                };
            }
            3 => {}
            // SAFETY: takes nothing. It only fails on kernels without the call.
            4 => return unsafe { sched_getcpu() }.max(0) as u64,
            // This thread ends.
            5 => {
                self.machine.retire_thread(guest);
                return 0;
            }
            _ => return INVALID_ARGUMENT,
        }
        // ARM_THREAD_STATE64 and ARM_NEON_STATE64, counted in 32-bit words.
        let range = match guest.x(1) as u32 {
            6 => 0..272,
            17 => 272..800,
            _ => return INVALID_ARGUMENT,
        };
        let mut count = [0; 4];
        if !guest.read(guest.x(3), &mut count) {
            return INVALID_ADDRESS;
        }
        let words = (range.len() / 4) as u32;
        if u32::from_le_bytes(count) < words {
            return INVALID_ARGUMENT;
        }
        let state = if port == guest.thread.port() {
            guest.cpu.state()
        } else if let Some(state) = self.machine.inspect_thread(port, false) {
            state
        } else {
            return INVALID_ARGUMENT;
        };
        let mut bytes = Vec::with_capacity(800);
        signals::encode_registers(&state, &mut bytes);
        if !guest.write(guest.x(2), &bytes[range]) || !guest.write(guest.x(3), &words.to_le_bytes())
        {
            return INVALID_ADDRESS;
        }
        0
    }

    fn supervisor_call<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        guest: &Guest,
        index: u64,
    ) -> Next {
        let cpu = guest.cpu;
        let immediate = cpu.trap_immediate();
        if immediate == MACH_THREAD_IMMEDIATE {
            cpu.set_x(0, self.mach_thread_call(guest));
            return Next::Continue;
        }
        // Mach traps and calls return a kern_return_t in x0, and leave the carry flag alone.
        let number = cpu.x(16) as i64;
        let is_ports = match immediate {
            ports::SVC_IMMEDIATE => number > 0,
            DARWIN_SVC_IMMEDIATE => number < 0,
            _ => false,
        };
        if is_ports && let Some(result) = self.ports.trap(guest, &self.syscalls, number) {
            cpu.set_x(0, result.into());
            return Next::Continue;
        }
        if let Some(result) = self.call_host(guest, immediate) {
            match result {
                Ok(Some((x0, x1))) => {
                    cpu.set_x(0, x0);
                    cpu.set_x(1, x1);
                }
                // A signal came first. The registers still hold the call.
                Ok(None) => cpu.set_pc(cpu.pc().wrapping_sub(SVC_SIZE)),
                Err(error) => return Next::EndProcess(Err(RunError::Bridge(error))),
            }
            return Next::Continue;
        }
        if immediate == late_libraries::SVC_IMMEDIATE {
            let reply = {
                let mut libraries = lock(&self.libraries);
                let mut syscalls = lock(&self.syscalls);
                libraries.call(guest, &mut syscalls, cpu.x(16))
            };
            let Some(reply) = reply else {
                let pc = cpu.pc().wrapping_sub(SVC_SIZE);
                return Next::EndProcess(Err(RunError::UnsupportedTrap { immediate, pc }));
            };
            cpu.set_x(0, reply.x0);
            cpu.set_x(1, reply.x1);
            if let (Some(what), Missing::Stub) = (reply.missing, self.missing_policy) {
                self.report_missing(what);
            }
            return Next::Continue;
        }
        if immediate == MISSING_MESSAGE_IMMEDIATE {
            cpu.set_x(0, self.missing_message(guest));
            return Next::Continue;
        }
        if immediate == host_math::SVC_IMMEDIATE
            && let Some(result) = host_math::call(cpu.x(16), cpu.x(0), cpu.x(1))
        {
            cpu.set_x(0, result);
            return Next::Continue;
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
                return Next::EndProcess(Ok(RunResult::exited(cpu.x(0) as i32)));
            }
            DARWIN_FORK | DARWIN_VFORK => return self.fork(scope, guest),
            DARWIN_BSDTHREAD_TERMINATE => {
                self.end_thread(guest);
                return Next::EndThread;
            }
            MACH_THREAD_SELF => {
                cpu.set_x(0, guest.thread.port().into());
                return Next::Continue;
            }
            DARWIN_SIGRETURN => match self.machine.signals.sigreturn(guest) {
                Ok(()) => return Next::Continue,
                Err(errno) => Some(Err(errno)),
            },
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
            _ => self
                .thread_call(scope, guest, number, index)
                .or_else(|| self.signal_call(scope, guest, number))
                .or_else(|| kqueue::call(&self.syscalls, &self.ports, guest, number)),
        };
        let result = result
            .map(|result| result.map(SyscallResult::one))
            .or_else(|| SyscallTable::handle(&self.syscalls, guest, number));
        let Some(result) = result else {
            return Next::EndProcess(Err(RunError::UnsupportedSyscall { number, pc }));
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
            // The registers still hold the call, so go back to its SVC.
            Err(ERESTART) if self.machine.signals.restarts(&guest.thread) => cpu.set_pc(pc),
            Err(errno) => {
                let errno = if errno == ERESTART { EINTR } else { errno };
                cpu.set_x(0, u64::from(errno as u32));
                cpu.set_x(1, 0);
                cpu.set_nzcv(nzcv | syscalls::CARRY_FLAG);
            }
        }
        Next::Continue
    }

    /// The system calls about signals. `None` for other numbers.
    fn signal_call<'scope>(
        &'scope self,
        scope: &'scope Scope<'scope, '_>,
        guest: &Guest,
        number: u64,
    ) -> Option<Result<u64, i32>> {
        let signals = &self.machine.signals;
        if matches!(
            number,
            DARWIN_SIGACTION
                | DARWIN_SIGPROCMASK
                | DARWIN_PTHREAD_SIGMASK
                | DARWIN_SIGSUSPEND
                | DARWIN_SIGWAIT
                | DARWIN_PSELECT
        ) {
            self.forward_signals(scope);
        }
        Some(match number {
            DARWIN_SIGACTION => signals.sigaction(guest),
            DARWIN_SIGPROCMASK | DARWIN_PTHREAD_SIGMASK => signals.change_mask(guest),
            DARWIN_SIGPENDING => signals.sigpending(guest),
            DARWIN_SIGSUSPEND => signals.sigsuspend(guest),
            DARWIN_SIGWAIT => signals.sigwait(guest),
            DARWIN_SIGALTSTACK => signals.sigaltstack(guest),
            DARWIN_KILL => signals.kill(guest),
            DARWIN_PTHREAD_KILL => signals.pthread_kill(guest),
            DARWIN_DISABLE_THREADSIGNAL => signals.disable(guest),
            DARWIN_SETITIMER => signals::interval_timer(guest, true),
            DARWIN_GETITIMER => signals::interval_timer(guest, false),
            _ => return None,
        })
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
                self.machine
                    .waits
                    .wait(guest, operation, address, value, timeout)
            }
            DARWIN_ULOCK_WAIT2 => {
                let timeout = Some(timeout)
                    .filter(|timeout| *timeout != 0)
                    .map(Duration::from_nanos);
                self.machine
                    .waits
                    .wait(guest, operation, address, value, timeout)
            }
            DARWIN_ULOCK_WAKE => self.machine.waits.wake(operation, address),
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
        let port = port(index);
        let blocked = guest.thread.blocked();
        let signals = ThreadSignals::new(port, blocked).map_err(|_| ENOMEM)?;
        let registers = [
            pthread,
            port.into(),
            function,
            argument,
            stack,
            flags.into(),
        ];
        for (register, value) in registers.into_iter().enumerate() {
            cpu.set_x(register as u32, value);
        }
        cpu.set_sp(stack);
        cpu.set_pc(start);
        thread::Builder::new()
            .name(format!("guest {index}"))
            .spawn_scoped(
                scope,
                watched(move || self.run_thread(scope, cpu, signals, index)),
            )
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
        let time = Duration::new(seconds, nanoseconds);
        let slept = self.machine.waits.sleep(guest, time);
        Err(if slept { ETIMEDOUT } else { EINTR })
    }

    /// A call from one of our libraries to the host's. `None` if the trap is
    /// something else.
    fn call_host(&self, guest: &Guest, immediate: u16) -> Option<HostResult> {
        let number = guest.x(16);
        let share = |fd| lock(&self.syscalls).share(fd);
        let call = |bridge: &HostBridge| bridge.call(guest, number, share);
        Some(match immediate {
            host_sdl::SVC_IMMEDIATE => opened(&self.sdl, host_sdl::open).and_then(call),
            host_metal::SVC_IMMEDIATE => opened(&self.metal, host_metal::open).and_then(call),
            host_window::SVC_IMMEDIATE => opened(&self.window, host_window::open).and_then(call),
            host_drawing::SVC_IMMEDIATE => opened(&self.drawing, host_drawing::open).and_then(call),
            host_regex::SVC_IMMEDIATE => opened(&self.regex, HostRegex::open)
                .and_then(|regex| regex.call(guest, number))
                .map(Some),
            host_zlib::SVC_IMMEDIATE => opened(&self.zlib, HostZlib::open)
                .and_then(|zlib| zlib.call(guest, number))
                .map(Some),
            host_certificates::SVC_IMMEDIATE => opened(&self.certificates, HostCertificates::open)
                .and_then(|certificates| certificates.call(guest, number))
                .map(Some),
            host_names::SVC_IMMEDIATE => self.names.call(guest, number),
            host_transfers::SVC_IMMEDIATE => opened(&self.transfers, HostTransfers::open)
                .and_then(|transfers| transfers.call(guest, number)),
            _ => return None,
        })
    }
}

/// A bridge, which is opened at its first use.
fn opened<T>(
    bridge: &OnceLock<T>,
    open: fn() -> Result<T, BridgeError>,
) -> Result<&T, BridgeError> {
    if let Some(bridge) = bridge.get() {
        return Ok(bridge);
    }
    let new = open()?;
    Ok(bridge.get_or_init(|| new))
}

unsafe extern "C" {
    fn sched_getcpu() -> i32;
    fn _exit(code: c_int) -> !;
}
