//! The CPUs of one guest process, and the pause that memory changes need.
//!
//! Every guest thread has a CPU and a host thread. FrostJIT changes mappings
//! and creates CPUs only while no CPU runs, so [`Guest::pause`] stops them all
//! first. A thread that handles a system call or waits is not running, so it
//! holds nobody up. See "Sharing memory between vCPUs" in FrostJIT's
//! `Docs/EMBEDDING.md`.

use std::ffi::{c_int, c_ulong};
use std::fs::File;
use std::io::{self, Write};
use std::ops::Deref;
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::ptr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError, RwLock, RwLockWriteGuard};
use std::time::Duration;

use crate::frost_cpu::{Cpu, ExitReason};

const INTERPRETER_BUDGET: u64 = 1_000_000;
/// How long a pause waits before it asks the running CPUs again.
const STOP_INTERVAL: Duration = Duration::from_millis(1);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RunMode {
    Jit,
    Interpreter,
}

/// A CPU that runs on another thread. Only `stop` may be called on it.
struct Running(*const Cpu);
// SAFETY: `Cpu::stop` may be called from any thread, and the entry is removed
// before the thread that owns the CPU goes on.
unsafe impl Send for Running {}

#[derive(Default)]
struct Execution {
    running: Vec<Running>,
    pausing: bool,
    ending: bool,
}

pub struct Machine {
    execution: Mutex<Execution>,
    changed: Condvar,
    /// Held shared while the host copies guest memory, so that no other
    /// thread unmaps it meanwhile, and exclusively during a pause.
    copies: RwLock<()>,
    /// Set for good when the guest creates its second thread.
    threaded: AtomicBool,
    /// Becomes readable when the process ends, for threads in `poll`.
    end_event: File,
}

/// Locks here protect plain data that is valid after every step, so a panic
/// on another thread does not make it unusable.
pub fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Machine {
    pub fn new() -> io::Result<Self> {
        // SAFETY: a new descriptor that nothing else owns.
        let fd = unsafe { eventfd(0, EFD_CLOEXEC) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self {
            execution: Mutex::default(),
            changed: Condvar::new(),
            copies: RwLock::new(()),
            threaded: AtomicBool::new(false),
            end_event: unsafe { File::from_raw_fd(fd) },
        })
    }

    /// Run guest code until something happens that the host has to handle.
    /// `None` when the process ends.
    pub fn execute(&self, cpu: &Cpu, mode: RunMode) -> Option<ExitReason> {
        loop {
            let mut execution = lock(&self.execution);
            while execution.pausing && !execution.ending {
                execution = self.wait(execution);
            }
            if execution.ending {
                return None;
            }
            execution.running.push(Running(cpu));
            drop(execution);

            let reason = match mode {
                RunMode::Jit => cpu.run(),
                RunMode::Interpreter => cpu.run_budget(INTERPRETER_BUDGET),
            };

            let mut execution = lock(&self.execution);
            execution.running.retain(|running| !ptr::eq(running.0, cpu));
            if execution.pausing || execution.ending {
                self.changed.notify_all();
            }
            drop(execution);
            if !matches!(reason, ExitReason::Stopped | ExitReason::BudgetExpired) {
                return Some(reason);
            }
        }
    }

    /// End the process: no CPU runs again, and threads in `poll` wake up.
    pub fn end(&self) {
        let mut execution = lock(&self.execution);
        execution.ending = true;
        let _ = (&self.end_event).write(&1u64.to_ne_bytes());
        self.changed.notify_all();
        self.stop_all(execution);
    }

    pub fn is_ending(&self) -> bool {
        lock(&self.execution).ending
    }

    /// Wait until a descriptor is ready for `events`. False when the process
    /// ends first.
    pub fn wait_ready(&self, fd: RawFd, events: i16) -> bool {
        let mut fds = [
            PollFd {
                fd,
                events,
                revents: 0,
            },
            PollFd {
                fd: self.end_event.as_raw_fd(),
                events: POLLIN,
                revents: 0,
            },
        ];
        loop {
            // SAFETY: the array and its length match.
            let count = unsafe { poll(fds.as_mut_ptr(), fds.len() as c_ulong, -1) };
            if fds[1].revents != 0 && count > 0 {
                return false;
            }
            // An error shows in the call that follows.
            if count >= 0 || io::Error::last_os_error().kind() != io::ErrorKind::Interrupted {
                return true;
            }
        }
    }

    fn wait<'a>(&'a self, execution: MutexGuard<'a, Execution>) -> MutexGuard<'a, Execution> {
        self.changed
            .wait(execution)
            .unwrap_or_else(PoisonError::into_inner)
    }

    /// Return when no CPU runs. FrostJIT drops a stop that comes just before
    /// `run`, so ask until it worked.
    fn stop_all(&self, mut execution: MutexGuard<'_, Execution>) {
        while !execution.running.is_empty() {
            for running in &execution.running {
                // SAFETY: the owner removes the entry under this lock before
                // it can drop the CPU.
                unsafe { (*running.0).stop() };
            }
            execution = self
                .changed
                .wait_timeout(execution, STOP_INTERVAL)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
    }
}

/// The CPU of one guest thread while the host works for it.
pub struct Guest<'a> {
    pub cpu: &'a Cpu,
    pub machine: &'a Machine,
}

impl<'a> Guest<'a> {
    pub fn x(&self, register: u32) -> u64 {
        self.cpu.x(register)
    }

    /// Copy guest memory out. False if part of it is not readable.
    pub fn read(&self, address: u64, out: &mut [u8]) -> bool {
        let _copying = self
            .machine
            .copies
            .read()
            .unwrap_or_else(PoisonError::into_inner);
        self.cpu.read(address, out)
    }

    /// Copy into guest memory. False if part of it is not writable. As on
    /// macOS, a program that puts code there has to flush the instruction
    /// cache itself.
    pub fn write(&self, address: u64, data: &[u8]) -> bool {
        if !self.machine.threaded.load(Ordering::Relaxed) {
            return self.cpu.write(address, data);
        }
        if data.is_empty() {
            return true;
        }
        let _copying = self
            .machine
            .copies
            .read()
            .unwrap_or_else(PoisonError::into_inner);
        let Some(target) = self.cpu.host_write_ptr(address, data.len()) else {
            return false;
        };
        // SAFETY: the range is writable, and it stays mapped while `copies`
        // is held. Other guest threads can use it at the same time, as they
        // can on macOS.
        unsafe { ptr::copy(data.as_ptr(), target.as_ptr().cast(), data.len()) };
        true
    }

    /// Stop all threads until the result is dropped.
    pub fn pause(&self) -> Paused<'a> {
        let mut execution = lock(&self.machine.execution);
        while execution.pausing {
            execution = self.machine.wait(execution);
        }
        execution.pausing = true;
        self.machine.stop_all(execution);
        Paused {
            cpu: self.cpu,
            machine: self.machine,
            copies: Some(
                self.machine
                    .copies
                    .write()
                    .unwrap_or_else(PoisonError::into_inner),
            ),
        }
    }

    /// A CPU for a new thread, with the same memory.
    pub fn create_sibling(&self) -> Option<Cpu> {
        let paused = self.pause();
        let sibling = paused.create_vcpu()?;
        self.machine.threaded.store(true, Ordering::Relaxed);
        Some(sibling)
    }

    pub fn is_threaded(&self) -> bool {
        self.machine.threaded.load(Ordering::Relaxed)
    }
}

/// All CPUs are stopped, so mappings can change.
pub struct Paused<'a> {
    cpu: &'a Cpu,
    machine: &'a Machine,
    copies: Option<RwLockWriteGuard<'a, ()>>,
}

impl Deref for Paused<'_> {
    type Target = Cpu;

    fn deref(&self) -> &Cpu {
        self.cpu
    }
}

impl Drop for Paused<'_> {
    fn drop(&mut self) {
        self.copies = None;
        lock(&self.machine.execution).pausing = false;
        self.machine.changed.notify_all();
    }
}

pub const POLLIN: i16 = 1;
pub const POLLOUT: i16 = 4;
const EFD_CLOEXEC: c_int = 0o2000000;

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: i16,
    revents: i16,
}

unsafe extern "C" {
    fn poll(fds: *mut PollFd, count: c_ulong, timeout: c_int) -> c_int;
    fn eventfd(initial: u32, flags: c_int) -> c_int;
}
