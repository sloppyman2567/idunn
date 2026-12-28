//! The CPUs of one guest process, and the pause that memory changes need.
//!
//! Every guest thread has a CPU and a host thread. FrostJIT changes mappings
//! and creates CPUs only while no CPU runs, so [`Guest::pause`] stops them all
//! first. A thread that handles a system call or waits is not running, so it
//! holds nobody up. See "Sharing memory between vCPUs" in FrostJIT's
//! `Docs/EMBEDDING.md`.

use std::collections::HashMap;
use std::ffi::{c_int, c_ulong, c_void};
use std::fs::File;
use std::io::{self, Write};
use std::ops::Deref;
use std::os::fd::{AsRawFd, RawFd};
use std::ptr::{self, NonNull};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError, RwLock};
use std::sync::{RwLockReadGuard, RwLockWriteGuard};
use std::time::{Duration, Instant};

use crate::frost_cpu::{Cpu, CpuState, ExitReason};
use crate::signals::{ERESTART, Signals, ThreadSignals, new_event, renew_event};
use crate::threads;
use crate::waits::Waits;

const INTERPRETER_BUDGET: u64 = 1_000_000;
/// How long a pause waits before it asks the running CPUs again.
const STOP_INTERVAL: Duration = Duration::from_millis(1);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RunMode {
    Jit,
    Interpreter,
}

/// A CPU that runs on another thread. Only `stop` may be called on it.
struct Running {
    cpu: *const Cpu,
    thread: Arc<ThreadSignals>,
}
// SAFETY: `Cpu::stop` may be called from any thread, and the entry is removed
// before the thread that owns the CPU goes on.
unsafe impl Send for Running {}

/// What other threads may see and do of one. A thread in a host call has already
/// left the CPU, so it keeps the registers of that moment here: a collector can then
/// inspect it even when the call blocks. The counts only change under the lock of
/// `Execution`.
struct ThreadState {
    registers: Mutex<CpuState>,
    suspensions: AtomicU32,
    readers: AtomicU32,
}

impl ThreadState {
    /// True if the thread may not run now.
    fn is_held(&self) -> bool {
        self.suspensions.load(Ordering::Relaxed) != 0 || self.readers.load(Ordering::Relaxed) != 0
    }
}

#[derive(Default)]
struct Execution {
    /// By their Mach ports.
    threads: HashMap<u32, Arc<ThreadState>>,
    running: Vec<Running>,
    pausing: bool,
    ending: bool,
    /// How many threads wait in `interrupt`.
    interrupting: usize,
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
    pub signals: Signals,
    pub waits: Waits,
}

/// Locks here protect plain data that is valid after every step, so a panic
/// on another thread does not make it unusable.
pub fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Machine {
    pub fn new() -> io::Result<Self> {
        Ok(Self {
            execution: Mutex::default(),
            changed: Condvar::new(),
            copies: RwLock::new(()),
            threaded: AtomicBool::new(false),
            end_event: new_event()?,
            signals: Signals::new(),
            waits: Waits::default(),
        })
    }

    /// Run guest code until something happens that the host has to handle, or
    /// return `Stopped` for a signal. `None` when the process ends.
    pub fn execute(&self, guest: &Guest, mode: RunMode) -> Option<ExitReason> {
        let cpu = guest.cpu;
        loop {
            let mut execution = lock(&self.execution);
            while !execution.ending && (execution.pausing || guest.state.is_held()) {
                execution = self.wait(execution);
            }
            if execution.ending {
                return None;
            }
            // Under the lock, so that `interrupt` finds the CPU running or this
            // sees the signal.
            if guest.has_signal() {
                return Some(ExitReason::Stopped);
            }
            execution.running.push(Running {
                cpu,
                thread: Arc::clone(&guest.thread),
            });
            drop(execution);

            let reason = match mode {
                RunMode::Jit => cpu.run(),
                RunMode::Interpreter => cpu.run_budget(INTERPRETER_BUDGET),
            };

            cpu.copy_state(&mut lock(&guest.state.registers));
            let mut execution = lock(&self.execution);
            execution
                .running
                .retain(|running| !ptr::eq(running.cpu, cpu));
            if guest.state.is_held()
                || execution.pausing
                || execution.ending
                || execution.interrupting > 0
            {
                self.changed.notify_all();
            }
            drop(execution);
            if !matches!(reason, ExitReason::Stopped | ExitReason::BudgetExpired) {
                return Some(reason);
            }
        }
    }

    /// The registers of another thread, which stays suspended if `suspend` is set.
    /// Its CPU is never read directly: it gets a stop until its owner has put the
    /// registers into its state, as for a pause. A reader has a count of its own, so
    /// that it does not use up a `resume_thread` of the guest.
    pub fn inspect_thread(&self, port: u32, suspend: bool) -> Option<CpuState> {
        let mut execution = lock(&self.execution);
        let thread = Arc::clone(execution.threads.get(&port)?);
        let count = if suspend {
            &thread.suspensions
        } else {
            &thread.readers
        };
        let more = count.load(Ordering::Relaxed).checked_add(1)?;
        count.store(more, Ordering::Relaxed);
        while let Some(running) = execution.running.iter().find(|r| r.thread.port() == port) {
            // SAFETY: running entries are removed under this same lock.
            unsafe { (*running.cpu).stop() };
            execution = self
                .changed
                .wait_timeout(execution, STOP_INTERVAL)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        if !suspend {
            thread.readers.fetch_sub(1, Ordering::Relaxed);
            self.changed.notify_all();
        }
        // It may have ended meanwhile.
        execution.threads.get(&port)?;
        Some(*lock(&thread.registers))
    }

    /// Whether the thread was suspended, or `None` if there is no such thread.
    pub fn resume_thread(&self, port: u32) -> Option<bool> {
        let execution = lock(&self.execution);
        let suspensions = &execution.threads.get(&port)?.suspensions;
        let count = suspensions.load(Ordering::Relaxed);
        if count == 0 {
            return Some(false);
        }
        suspensions.store(count - 1, Ordering::Relaxed);
        if count == 1 {
            self.changed.notify_all();
        }
        Some(true)
    }

    /// From now on no other thread finds this one, which is about to end. One that suspended it
    /// has to resume it first, because it could not do so later.
    pub fn retire_thread(&self, guest: &Guest) {
        let mut execution = lock(&self.execution);
        while !execution.ending && guest.state.is_held() {
            execution = self.wait(execution);
        }
        execution.threads.remove(&guest.thread.port());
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

    /// Make a thread notice its signal, whether it runs or waits.
    pub fn interrupt(&self, thread: &Arc<ThreadSignals>) {
        thread.wake();
        self.waits.interrupt();
        let mut execution = lock(&self.execution);
        execution.interrupting += 1;
        while let Some(running) = (execution.running.iter())
            .find(|running| Arc::ptr_eq(&running.thread, thread))
            .filter(|_| self.signals.is_waiting_for(thread))
        {
            // SAFETY: as in `stop_all`.
            unsafe { (*running.cpu).stop() };
            execution = self
                .changed
                .wait_timeout(execution, STOP_INTERVAL)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        execution.interrupting -= 1;
    }

    /// Pass host signals on until the process ends.
    pub fn forward_signals(&self, event: &File) {
        let mut fds = [event, &self.end_event].map(|file| PollFd::new(file.as_raw_fd(), POLLIN));
        loop {
            // SAFETY: the array and its length match.
            unsafe { poll(fds.as_mut_ptr(), fds.len() as c_ulong, -1) };
            if fds[1].revents != 0 {
                return;
            }
            self.signals.forward(event, |thread| self.interrupt(thread));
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
                unsafe { (*running.cpu).stop() };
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
    pub thread: Arc<ThreadSignals>,
    state: Arc<ThreadState>,
}

impl Drop for Guest<'_> {
    fn drop(&mut self) {
        lock(&self.machine.execution)
            .threads
            .remove(&self.thread.port());
        self.machine.changed.notify_all();
        self.machine.signals.remove_thread(&self.thread);
    }
}

impl<'a> Guest<'a> {
    pub fn new(cpu: &'a Cpu, machine: &'a Machine, thread: Arc<ThreadSignals>) -> Self {
        machine.signals.add_thread(&thread);
        let state = Arc::new(ThreadState {
            registers: Mutex::new(cpu.state()),
            suspensions: AtomicU32::new(0),
            readers: AtomicU32::new(0),
        });
        lock(&machine.execution)
            .threads
            .insert(thread.port(), Arc::clone(&state));
        Self {
            cpu,
            machine,
            thread,
            state,
        }
    }

    pub fn has_signal(&self) -> bool {
        self.machine.signals.is_waiting_for(&self.thread)
    }

    /// Wait until a descriptor is ready for `events`. An error of the
    /// descriptor shows in the call that follows.
    pub fn wait_ready(&self, fd: RawFd, events: i16) -> Result<(), i32> {
        match self.poll(&mut [PollFd::new(fd, events)], None) {
            Ok(Polled::Ended) => Err(EINTR),
            Ok(Polled::Interrupted) => Err(ERESTART),
            Ok(Polled::Done) | Err(_) => Ok(()),
        }
    }

    /// Return when the thread has a signal or the process ends.
    pub fn wait_for_signal(&self) {
        while matches!(self.poll(&mut [], None), Ok(Polled::Done)) {}
    }

    /// Wait like poll(2) and set `revents`. Without a timeout it waits for
    /// good.
    pub fn poll(&self, fds: &mut [PollFd], timeout: Option<Duration>) -> io::Result<Polled> {
        let deadline = timeout.and_then(|timeout| Instant::now().checked_add(timeout));
        let own = [self.machine.end_event.as_raw_fd(), self.thread.event()];
        let mut all = fds.to_vec();
        all.extend(own.map(|fd| PollFd::new(fd, POLLIN)));
        loop {
            // Before the wait, and after an old event woke it.
            if self.has_signal() {
                return Ok(Polled::Interrupted);
            }
            let rest = match deadline {
                None => -1,
                // Round up, so that the time is over afterwards.
                Some(deadline) => deadline
                    .saturating_duration_since(Instant::now())
                    .as_nanos()
                    .div_ceil(1_000_000)
                    .min(i32::MAX as u128) as c_int,
            };
            // SAFETY: the array and its length match.
            if unsafe { poll(all.as_mut_ptr(), all.len() as c_ulong, rest) } < 0 {
                let error = io::Error::last_os_error();
                if error.kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                return Err(error);
            }
            let (ready, own) = all.split_at(fds.len());
            if own[0].revents != 0 {
                return Ok(Polled::Ended);
            }
            if own[1].revents != 0 {
                self.thread.clear_event();
                if ready.iter().all(|fd| fd.revents == 0) {
                    continue;
                }
            }
            fds.copy_from_slice(ready);
            return Ok(Polled::Done);
        }
    }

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

    /// While the result is there, no thread unmaps or protects memory. This
    /// thread must not copy guest memory in that time.
    pub fn hold_memory(&self) -> RwLockReadGuard<'a, ()> {
        let copies = self.machine.copies.read();
        copies.unwrap_or_else(PoisonError::into_inner)
    }

    /// Where the host has guest memory, if all of it is there. See
    /// `hold_memory`.
    pub fn host_address(
        &self,
        address: u64,
        len: usize,
        writable: bool,
    ) -> Option<NonNull<c_void>> {
        if writable {
            self.cpu.host_write_ptr(address, len)
        } else {
            self.cpu.host_read_ptr(address, len)
        }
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

    /// Copy this process. Returns the child's number, or 0 in the child, which
    /// has only the calling thread.
    ///
    /// Every lock that another thread could hold is taken first, and no CPU
    /// runs, so the child finds everything in order. The caller holds the locks
    /// that are not the machine's.
    pub fn fork(&self) -> io::Result<i32> {
        let machine = self.machine;
        let mut waits = machine.waits.hold();
        let mut signals = machine.signals.hold();
        let paused = self.pause();
        let mut execution = lock(&machine.execution);
        // The last one: threads that start or end need none of the others.
        let mut threads = threads::hold();
        let id = self.cpu.fork()?;
        if id == 0 {
            threads.forget_threads();
            waits.forget_threads();
            signals.forget_threads(&self.thread);
            execution
                .threads
                .retain(|&port, _| port == self.thread.port());
            // The threads that held this one are not in the child.
            self.state.suspensions.store(0, Ordering::Relaxed);
            self.state.readers.store(0, Ordering::Relaxed);
            execution.interrupting = 0;
            // The old event is the parent's too. If there is no new one, the end
            // of the one process also wakes threads of the other.
            let _ = renew_event(&machine.end_event);
        }
        drop((threads, execution, paused, signals, waits));
        Ok(id)
    }

    /// True if something may interrupt a wait: another thread or a signal.
    pub fn is_interruptible(&self) -> bool {
        self.machine.threaded.load(Ordering::Relaxed) || self.machine.signals.is_forwarding()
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
pub const POLLERR: i16 = 8;
const EINTR: i32 = 4;

/// How a wait for descriptors came to its end.
pub enum Polled {
    /// Something is ready, or the time is over.
    Done,
    /// The process ends.
    Ended,
    /// The thread has a signal.
    Interrupted,
}

/// `struct pollfd`, which is the same on both systems.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct PollFd {
    pub fd: c_int,
    pub events: i16,
    pub revents: i16,
}

impl PollFd {
    pub fn new(fd: RawFd, events: i16) -> Self {
        Self {
            fd,
            events,
            revents: 0,
        }
    }
}

/// poll(2) without anything that ends it early. Returns at once for a timeout
/// of zero.
pub fn poll_host(fds: &mut [PollFd], timeout: c_int) {
    // SAFETY: the array and its length match.
    unsafe { poll(fds.as_mut_ptr(), fds.len() as c_ulong, timeout) };
}

unsafe extern "C" {
    fn poll(fds: *mut PollFd, count: c_ulong, timeout: c_int) -> c_int;
}
