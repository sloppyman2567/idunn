//! Signals: actions, masks, sending, and the frame that a handler runs on.
//!
//! The rules come from xnu `bsd/kern/kern_sig.c` and
//! `bsd/dev/arm/unix_signal.c`. A signal waits in a set until a thread that
//! does not block it returns to guest code, where [`Signals::next`] takes it.
//! Signals from other programs, the terminal and timers reach a host handler,
//! which only notes them; [`Signals::forward`] passes them on.

use std::ffi::{c_int, c_void};
use std::fs::File;
use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

use crate::frost_cpu::CpuState;
use crate::machine::{Guest, lock};

pub const SIGILL: u32 = 4;
pub const SIGTRAP: u32 = 5;
pub const SIGBUS: u32 = 10;
pub const SIGSEGV: u32 = 11;
pub const SIGPIPE: u32 = 13;
const SIGKILL: u32 = 9;
const SIGSTOP: u32 = 17;
pub const SIGCONT: u32 = 19;
pub const SIGTTIN: u32 = 21;
pub const SIGTTOU: u32 = 22;
const SIGNAL_COUNT: u32 = 32; // NSIG

/// The signals that cannot be blocked or handled.
const FIXED: u32 = bit(SIGKILL) | bit(SIGSTOP);
/// Default action: nothing. SIGURG, SIGCONT, SIGCHLD, SIGIO, SIGWINCH and
/// SIGINFO.
const IGNORED_BY_DEFAULT: u32 = bit(16) | bit(SIGCONT) | bit(20) | bit(23) | bit(28) | bit(29);
/// Default action: stop the process. SIGSTOP, SIGTSTP, SIGTTIN and SIGTTOU.
const STOPPING: u32 = bit(SIGSTOP) | bit(18) | bit(SIGTTIN) | bit(SIGTTOU);

/// The Linux number of each signal, or 0 where Linux has none. FrostJIT needs
/// the host's SIGILL, SIGTRAP, SIGFPE, SIGBUS and SIGSEGV, so those never come
/// from outside.
const LINUX_SIGNALS: [c_int; SIGNAL_COUNT as usize] = [
    0, 1, 2, 3, 4, 5, 6, 0, 8, 9, 7, 11, 31, 13, 14, 15, 23, 19, 20, 18, 17, 21, 22, 29, 24, 25,
    26, 27, 28, 0, 10, 12,
];
const NOT_FORWARDED: u32 =
    FIXED | bit(SIGILL) | bit(SIGTRAP) | bit(8) | bit(SIGBUS) | bit(SIGSEGV) | bit(12);

const SIG_DFL: u64 = 0;
const SIG_IGN: u64 = 1;
const SA_ONSTACK: u32 = 0x1;
const SA_RESTART: u32 = 0x2;
const SA_RESETHAND: u32 = 0x4;
const SA_NODEFER: u32 = 0x10;
const SA_SIGINFO: u32 = 0x40;
const SA_USERSPACE_MASK: u32 = 0x7f;
const SS_ONSTACK: u32 = 1;
const SS_DISABLE: u32 = 4;
const SMALLEST_STACK: u64 = 8 * 1024;
const SIG_BLOCK: i32 = 1;
const SIG_UNBLOCK: i32 = 2;
const SIG_SETMASK: i32 = 3;
const SI_USER: i32 = 0x10001;

// How the trampoline calls the handler, and what else sigreturn can do.
const UC_TRAD: u64 = 1;
const UC_FLAVOR: u64 = 30;
const UC_SET_ALT_STACK: u32 = 0x4000_0000;
const UC_RESET_ALT_STACK: u32 = 0x8000_0000;

// The frame: siginfo_t, ucontext_t and the registers.
const INFO_SIZE: usize = 104;
const CONTEXT_SIZE: usize = 56;
const REGISTERS_SIZE: usize = 816;
const REGISTERS_CONTENT: u64 = 808; // UC_FLAVOR_SIZE64
const FRAME_SIZE: usize = INFO_SIZE + CONTEXT_SIZE + REGISTERS_SIZE;
const RED_ZONE: u64 = 128;

const EPERM: i32 = 1;
const ESRCH: i32 = 3;
const EINTR: i32 = 4;
const ENOMEM: i32 = 12;
const EFAULT: i32 = 14;
const EINVAL: i32 = 22;
/// xnu's internal result for a call that a signal interrupted before it did
/// anything. The guest sees EINTR, or the call runs again.
pub const ERESTART: i32 = -1;

/// The host's `sigset_t`. Signal `n` is bit `n - 1` of the first word.
pub type HostSet = [u64; 16];

const fn bit(signal: u32) -> u32 {
    1 << (signal - 1)
}

#[derive(Clone, Copy, Default)]
struct Action {
    handler: u64,
    /// The guest function that calls the handler and then sigreturn.
    trampoline: u64,
    mask: u32,
    flags: u32,
}

/// A memory fault or bad instruction, which a handler gets to see.
#[derive(Clone, Copy)]
pub struct Fault {
    pub address: u64,
    pub code: i32,
    pub syndrome: u32,
}

/// What to do about a signal.
pub enum Next {
    /// Go on. If there was a handler, the CPU is at its start now.
    Continue,
    /// The signal ends the process.
    End(u32),
}

#[derive(Clone, Copy, Default)]
struct SignalStack {
    address: u64,
    size: u64,
    enabled: bool,
    in_use: bool,
}

/// What a thread has for itself.
pub struct ThreadSignals {
    port: u32,
    pending: AtomicU32,
    blocked: AtomicU32,
    /// The set of a running sigwait.
    awaited: AtomicU32,
    /// The mask from before sigsuspend, which counts again after the handler.
    suspended: Mutex<Option<u32>>,
    stack: Mutex<SignalStack>,
    /// Readable after a signal, for a thread in `poll`.
    event: File,
}

pub struct Signals {
    actions: Mutex<[Action; SIGNAL_COUNT as usize]>,
    /// Signals for the process that no thread took yet.
    pending: AtomicU32,
    threads: Mutex<Vec<Arc<ThreadSignals>>>,
    /// Set once host signals are forwarded.
    forwarding: AtomicBool,
}

/// Host signals that arrived, as Darwin bits, and where to say so.
static ARRIVED: AtomicU32 = AtomicU32::new(0);
static ARRIVED_EVENT: AtomicI32 = AtomicI32::new(-1);

static ONE: u64 = 1;

/// Runs as a host signal handler, so it may only do what is safe there.
extern "C" fn note_signal(host: c_int) {
    if let Some(signal) = LINUX_SIGNALS.iter().position(|other| *other == host) {
        ARRIVED.fetch_or(bit(signal as u32), Ordering::SeqCst);
        // SAFETY: write(2) may be called in a signal handler, and the error
        // number is put back.
        unsafe {
            let errno = *__errno_location();
            write(
                ARRIVED_EVENT.load(Ordering::SeqCst),
                (&raw const ONE).cast(),
                8,
            );
            *__errno_location() = errno;
        }
    }
}

impl ThreadSignals {
    pub fn new(port: u32, blocked: u32) -> io::Result<Self> {
        Ok(Self {
            port,
            pending: AtomicU32::new(0),
            blocked: AtomicU32::new(blocked),
            awaited: AtomicU32::new(0),
            suspended: Mutex::default(),
            stack: Mutex::default(),
            event: new_event()?,
        })
    }

    pub fn port(&self) -> u32 {
        self.port
    }

    pub fn blocked(&self) -> u32 {
        self.blocked.load(Ordering::SeqCst)
    }

    pub fn is_blocked(&self, signal: u32) -> bool {
        self.blocked() & bit(signal) != 0
    }

    pub fn event(&self) -> RawFd {
        self.event.as_raw_fd()
    }

    pub fn wake(&self) {
        let _ = (&self.event).write(&1u64.to_ne_bytes());
    }

    pub fn clear_event(&self) {
        let _ = (&self.event).read(&mut [0; 8]);
    }
}

impl Signals {
    pub fn new() -> Self {
        let mut actions = [Action::default(); SIGNAL_COUNT as usize];
        // A shell starts background programs with some signals ignored, and
        // programs keep that. Rust's runtime ignores SIGPIPE itself.
        for signal in 1..SIGNAL_COUNT {
            if is_forwarded(signal) && signal != SIGPIPE {
                let mut old = HostAction::new(SIG_DFL as usize);
                // SAFETY: only reads the host's action.
                unsafe { sigaction(LINUX_SIGNALS[signal as usize], ptr::null(), &mut old) };
                if old.handler == SIG_IGN as usize {
                    actions[signal as usize].handler = SIG_IGN;
                }
            }
        }
        Self {
            actions: Mutex::new(actions),
            pending: AtomicU32::new(0),
            threads: Mutex::default(),
            forwarding: AtomicBool::new(false),
        }
    }

    /// Keep all threads away from what they share, for a fork.
    pub fn hold(&self) -> SignalsHeld<'_> {
        SignalsHeld {
            signals: self,
            _actions: lock(&self.actions),
            threads: lock(&self.threads),
        }
    }

    pub fn has_threads(&self) -> bool {
        !lock(&self.threads).is_empty()
    }

    /// The signals that a new program starts with the default action of. It
    /// keeps ignoring what this one ignores.
    pub fn defaults_for_exec(&self) -> u32 {
        (1..SIGNAL_COUNT)
            .filter(|signal| self.action(*signal).handler != SIG_IGN)
            .fold(0, |set, signal| set | bit(signal))
    }

    /// Hold back the signals that this process was started with blocked, now
    /// that the host does not do it any more.
    pub fn take_over_mask(&self, blocked: u32) {
        for signal in (1..SIGNAL_COUNT).filter(|signal| blocked & bit(*signal) != 0) {
            self.update_host(signal);
        }
        set_host_mask(&host_set(0));
    }

    pub fn add_thread(&self, thread: &Arc<ThreadSignals>) {
        lock(&self.threads).push(Arc::clone(thread));
    }

    pub fn remove_thread(&self, thread: &Arc<ThreadSignals>) {
        lock(&self.threads).retain(|other| !Arc::ptr_eq(other, thread));
    }

    /// True if the thread has a signal to act on.
    pub fn is_waiting_for(&self, thread: &ThreadSignals) -> bool {
        self.pending(thread) & (!thread.blocked() | thread.awaited.load(Ordering::SeqCst)) != 0
    }

    fn pending(&self, thread: &ThreadSignals) -> u32 {
        self.pending.load(Ordering::SeqCst) | thread.pending.load(Ordering::SeqCst)
    }

    /// The signals that the thread can act on when it returns to guest code.
    fn ready(&self, thread: &ThreadSignals) -> u32 {
        self.pending(thread) & !thread.blocked()
    }

    pub fn is_forwarding(&self) -> bool {
        self.forwarding.load(Ordering::Relaxed)
    }

    fn action(&self, signal: u32) -> Action {
        lock(&self.actions)[signal as usize]
    }

    fn is_ignored(&self, signal: u32) -> bool {
        match self.action(signal).handler {
            SIG_IGN => true,
            SIG_DFL => IGNORED_BY_DEFAULT & bit(signal) != 0,
            _ => false,
        }
    }

    /// True if a signal from the host does not act by itself, because the guest
    /// handles it or a thread blocks it.
    pub fn is_held(&self, signal: u32) -> bool {
        self.host_handler(signal) == Some(note_signal as *const () as usize)
    }

    /// Send a signal to one thread.
    fn send_to(&self, guest: &Guest, thread: &Arc<ThreadSignals>, signal: u32) {
        if self.is_ignored(signal) {
            return;
        }
        thread.pending.fetch_or(bit(signal), Ordering::SeqCst);
        if !Arc::ptr_eq(thread, &guest.thread) {
            guest.machine.interrupt(thread);
        }
    }

    /// Send a signal to the calling thread.
    pub fn raise(&self, guest: &Guest, signal: u32) {
        self.send_to(guest, &guest.thread, signal);
    }

    /// Send a signal to the process: to a thread that waits for it or does not
    /// block it, or else it stays until one does not. Returns that thread.
    fn send(&self, signal: u32) -> Option<Arc<ThreadSignals>> {
        if self.is_ignored(signal) {
            return None;
        }
        self.pending.fetch_or(bit(signal), Ordering::SeqCst);
        self.thread_for(signal)
    }

    /// A thread that waits for the signal, or else one that does not block it.
    fn thread_for(&self, signal: u32) -> Option<Arc<ThreadSignals>> {
        let threads = lock(&self.threads);
        let waits =
            |thread: &&Arc<ThreadSignals>| thread.awaited.load(Ordering::SeqCst) & bit(signal) != 0;
        let takes = |thread: &&Arc<ThreadSignals>| thread.blocked() & bit(signal) == 0;
        let thread = threads.iter().find(waits);
        thread.or_else(|| threads.iter().find(takes)).cloned()
    }

    /// Take a pending signal out of the sets, the lowest number first.
    fn take(&self, thread: &ThreadSignals, wanted: u32) -> Option<u32> {
        for set in [&thread.pending, &self.pending] {
            loop {
                let ready = set.load(Ordering::SeqCst) & wanted;
                if ready == 0 {
                    break;
                }
                let first = ready & ready.wrapping_neg();
                // Another thread may have taken it.
                if set.fetch_and(!first, Ordering::SeqCst) & first != 0 {
                    return Some(first.trailing_zeros() + 1);
                }
            }
        }
        None
    }

    /// Act on the next signal of the calling thread, before it goes back to
    /// guest code.
    pub fn next(&self, guest: &Guest) -> Next {
        while let Some(signal) = self.take(&guest.thread, !guest.thread.blocked()) {
            let action = self.action(signal);
            match action.handler {
                SIG_IGN => {}
                SIG_DFL if IGNORED_BY_DEFAULT & bit(signal) != 0 => {}
                // SAFETY: stops this process until SIGCONT.
                SIG_DFL if STOPPING & bit(signal) != 0 => unsafe {
                    kill(getpid(), LINUX_SIGNALS[SIGSTOP as usize]);
                },
                SIG_DFL => return Next::End(signal),
                _ => return self.enter_handler(guest, signal, action, None),
            }
        }
        // sigsuspend ends without a handler only when the process does.
        if let Some(mask) = lock(&guest.thread.suspended).take() {
            guest.thread.blocked.store(mask, Ordering::SeqCst);
        }
        Next::Continue
    }

    /// Let the guest handle its own fault. `None` if it cannot: the signal has
    /// no handler or is blocked.
    pub fn handle_fault(&self, guest: &Guest, signal: u32, fault: Fault) -> Option<Next> {
        let action = self.action(signal);
        if matches!(action.handler, SIG_DFL | SIG_IGN) || guest.thread.blocked() & bit(signal) != 0
        {
            return None;
        }
        Some(self.enter_handler(guest, signal, action, Some(fault)))
    }

    /// True if an interrupted call runs again after the handler. When another
    /// thread took the signal, it does too.
    pub fn restarts(&self, thread: &ThreadSignals) -> bool {
        let ready = self.ready(thread);
        ready == 0 || self.action(ready.trailing_zeros() + 1).flags & SA_RESTART != 0
    }

    /// xnu `sendsig`: save the registers on the stack and go to the
    /// trampoline.
    fn enter_handler(
        &self,
        guest: &Guest,
        signal: u32,
        action: Action,
        fault: Option<Fault>,
    ) -> Next {
        let thread = &guest.thread;
        let mut state = guest.cpu.state();
        let mut stack = lock(&thread.stack);
        let was_on_stack = stack.in_use;
        let (top, stack_size) = if stack.enabled && !stack.in_use && action.flags & SA_ONSTACK != 0
        {
            stack.in_use = true;
            (stack.address.wrapping_add(stack.size), stack.size)
        } else {
            (state.sp, 0)
        };
        drop(stack);
        let sp = top.wrapping_sub(FRAME_SIZE as u64 + RED_ZONE) & !15;
        let info_at = sp;
        let context_at = info_at.wrapping_add(INFO_SIZE as u64);
        let registers_at = context_at.wrapping_add(CONTEXT_SIZE as u64);

        // sigsuspend's own mask ends with the handler.
        let blocked = thread.blocked();
        let mask_after = lock(&thread.suspended).take().unwrap_or(blocked);

        let mut frame = Vec::with_capacity(FRAME_SIZE);
        let code = fault.map_or(SI_USER, |fault| fault.code);
        for value in [signal as i32, 0, code, 0, 0, 0] {
            frame.extend(value.to_le_bytes());
        }
        let address = fault.map_or(state.pc, |fault| fault.address);
        frame.extend(address.to_le_bytes());
        frame.resize(INFO_SIZE, 0);

        let on_stack = u32::from(was_on_stack);
        frame.extend(on_stack.to_le_bytes());
        frame.extend(mask_after.to_le_bytes());
        for value in [sp, stack_size, u64::from(on_stack), 0] {
            frame.extend(value.to_le_bytes());
        }
        frame.extend(REGISTERS_CONTENT.to_le_bytes());
        frame.extend(registers_at.to_le_bytes());

        frame.extend(fault.map_or(0, |fault| fault.address).to_le_bytes());
        frame.extend(fault.map_or(0, |fault| fault.syndrome).to_le_bytes());
        frame.extend(0u32.to_le_bytes());
        encode_registers(&state, &mut frame);
        frame.resize(FRAME_SIZE, 0);
        if !guest.write(sp, &frame) {
            // xnu: a stack that cannot take the frame means SIGILL, whatever
            // its action is.
            return Next::End(SIGILL);
        }

        let mut now_blocked = blocked | action.mask;
        if action.flags & SA_NODEFER == 0 {
            now_blocked |= bit(signal);
        }
        thread.blocked.store(now_blocked & !FIXED, Ordering::SeqCst);
        if action.flags & SA_RESETHAND != 0 && signal != SIGILL && signal != SIGTRAP {
            lock(&self.actions)[signal as usize] = Action::default();
            self.update_host(signal);
        }

        let style = match action.flags & SA_SIGINFO {
            0 => UC_TRAD,
            _ => UC_FLAVOR,
        };
        let token = context_at ^ token_key(thread);
        let arguments = [
            action.handler,
            style,
            signal.into(),
            info_at,
            context_at,
            token,
        ];
        state.x[..arguments.len()].copy_from_slice(&arguments);
        state.sp = sp;
        state.pc = action.trampoline;
        state.nzcv = 0;
        guest.cpu.set_state(&state);
        Next::Continue
    }

    /// `sigreturn(context, style, token)`. The registers come from the frame,
    /// so success returns nothing.
    pub fn sigreturn(&self, guest: &Guest) -> Result<(), i32> {
        let thread = &guest.thread;
        let (address, style) = (guest.x(0), guest.x(1) as u32);
        if style == UC_SET_ALT_STACK || style == UC_RESET_ALT_STACK {
            lock(&thread.stack).in_use = style == UC_SET_ALT_STACK;
            guest.cpu.set_x(0, 0);
            return Ok(());
        }
        if guest.x(2) != address ^ token_key(thread) {
            return Err(EINVAL);
        }
        let mut context = [0u8; CONTEXT_SIZE];
        let mut registers = [0u8; REGISTERS_SIZE];
        if !guest.read(address, &mut context) || !guest.read(word(&context, 48), &mut registers) {
            return Err(EFAULT);
        }
        lock(&thread.stack).in_use = context[0] & 1 != 0;
        let blocked = u32::from_le_bytes(context[4..8].try_into().expect("4 bytes"));
        thread.blocked.store(blocked & !FIXED, Ordering::SeqCst);
        let mut state = guest.cpu.state();
        decode_registers(&registers, &mut state);
        guest.cpu.set_state(&state);
        Ok(())
    }

    /// `sigaction(signal, new, old)`. The new action has a trampoline, the old
    /// one does not.
    pub fn sigaction(&self, guest: &Guest) -> Result<u64, i32> {
        let signal = guest.x(0) as u32;
        if signal == 0 || signal >= SIGNAL_COUNT {
            return Err(EINVAL);
        }
        let (new, old) = (guest.x(1), guest.x(2));
        let before = self.action(signal);
        if old != 0 {
            let mut bytes = before.handler.to_le_bytes().to_vec();
            bytes.extend(before.mask.to_le_bytes());
            bytes.extend(before.flags.to_le_bytes());
            write_out(guest, old, &bytes)?;
        }
        if new == 0 {
            return Ok(0);
        }
        let mut bytes = [0u8; 24];
        if !guest.read(new, &mut bytes) {
            return Err(EFAULT);
        }
        let action = Action {
            handler: word(&bytes, 0),
            trampoline: word(&bytes, 8),
            mask: u32::from_le_bytes(bytes[16..20].try_into().expect("4 bytes")) & !FIXED,
            flags: u32::from_le_bytes(bytes[20..].try_into().expect("4 bytes")) & SA_USERSPACE_MASK,
        };
        if FIXED & bit(signal) != 0 {
            return if action.handler == SIG_DFL {
                Ok(0)
            } else {
                Err(EINVAL)
            };
        }
        lock(&self.actions)[signal as usize] = action;
        if self.is_ignored(signal) {
            // An ignored signal is forgotten, also where it is blocked.
            self.pending.fetch_and(!bit(signal), Ordering::SeqCst);
            for thread in lock(&self.threads).iter() {
                thread.pending.fetch_and(!bit(signal), Ordering::SeqCst);
            }
        }
        self.update_host(signal);
        Ok(0)
    }

    /// `sigprocmask` and `__pthread_sigmask`, which are the same here:
    /// (how, set, old).
    pub fn change_mask(&self, guest: &Guest) -> Result<u64, i32> {
        let thread = &guest.thread;
        let before = thread.blocked();
        let (new, old) = (guest.x(1), guest.x(2));
        if new != 0 {
            let set = read_set(guest, new)?;
            let blocked = match guest.x(0) as i32 {
                SIG_BLOCK => before | set,
                SIG_UNBLOCK => before & !set,
                SIG_SETMASK => set,
                _ => return Err(EINVAL),
            };
            self.set_blocked(guest, blocked);
        }
        if old != 0 {
            write_out(guest, old, &before.to_le_bytes())?;
        }
        Ok(0)
    }

    /// `__disable_threadsignal`: libSystem calls it before a thread ends. After
    /// that another thread may think that this one is gone.
    pub fn disable(&self, guest: &Guest) -> Result<u64, i32> {
        self.block_more(guest, !0);
        Ok(0)
    }

    fn set_blocked(&self, guest: &Guest, blocked: u32) {
        let added = self.block_more(guest, blocked & !FIXED);
        // The host's default action would not wait for the mask.
        for signal in (1..SIGNAL_COUNT).filter(|signal| added & bit(*signal) != 0) {
            self.update_host(signal);
        }
    }

    /// Set the mask and return what it blocks now that it did not before.
    fn block_more(&self, guest: &Guest, blocked: u32) -> u32 {
        let added = blocked & !guest.thread.blocked.swap(blocked, Ordering::SeqCst);
        // `send` may have chosen this thread, so another one has to look.
        let left = self.pending.load(Ordering::SeqCst) & added;
        for signal in (1..=SIGNAL_COUNT).filter(|signal| left & bit(*signal) != 0) {
            if let Some(other) = self.thread_for(signal) {
                guest.machine.interrupt(&other);
            }
        }
        added
    }

    pub fn sigpending(&self, guest: &Guest) -> Result<u64, i32> {
        let pending = self.pending(&guest.thread);
        write_out(guest, guest.x(0), &pending.to_le_bytes())
    }

    /// `sigsuspend(mask)`: wait for a signal with another mask. The old one
    /// counts again when the handler returns.
    pub fn sigsuspend(&self, guest: &Guest) -> Result<u64, i32> {
        self.wait_with_mask(guest, guest.x(0) as u32);
        guest.wait_for_signal();
        Err(EINTR)
    }

    /// Use another mask while a call waits. If a signal ends the wait, the old
    /// mask counts again after the handler. Otherwise the call has to end it
    /// with [`Self::end_wait_with_mask`].
    pub fn wait_with_mask(&self, guest: &Guest, mask: u32) {
        *lock(&guest.thread.suspended) = Some(guest.thread.blocked());
        self.set_blocked(guest, mask);
    }

    pub fn end_wait_with_mask(&self, guest: &Guest) {
        let old = lock(&guest.thread.suspended).take();
        if let Some(mask) = old {
            self.set_blocked(guest, mask);
        }
    }

    /// `__sigwait(set, signal)`: take a signal without its handler.
    pub fn sigwait(&self, guest: &Guest) -> Result<u64, i32> {
        let thread = &guest.thread;
        let set = read_set(guest, guest.x(0))? & !FIXED;
        if set == 0 {
            return Err(EINVAL);
        }
        thread.awaited.store(set, Ordering::SeqCst);
        // The host has to keep these away from their default action.
        for signal in (1..SIGNAL_COUNT).filter(|signal| set & bit(*signal) != 0) {
            self.update_host(signal);
        }
        let taken = loop {
            if let Some(signal) = self.take(thread, set) {
                break Some(signal);
            }
            guest.wait_for_signal();
            // A handler has to run first, or the process ends. One look at the
            // sets decides, because a signal of `set` can come at any time.
            let others = self.ready(thread) & !set;
            if others != 0 || guest.machine.is_ending() {
                break None;
            }
        };
        thread.awaited.store(0, Ordering::SeqCst);
        let signal = taken.ok_or(EINTR)?;
        write_out(guest, guest.x(1), &signal.to_le_bytes())
    }

    /// `sigaltstack(new, old)`. The struct is {address, size, flags}.
    pub fn sigaltstack(&self, guest: &Guest) -> Result<u64, i32> {
        let (new, old) = (guest.x(0), guest.x(1));
        let mut stack = lock(&guest.thread.stack);
        if old != 0 {
            let flags = match (stack.enabled, stack.in_use) {
                (false, _) => SS_DISABLE,
                (true, false) => 0,
                (true, true) => SS_ONSTACK,
            };
            let mut bytes = stack.address.to_le_bytes().to_vec();
            bytes.extend(stack.size.to_le_bytes());
            bytes.extend(u64::from(flags).to_le_bytes());
            write_out(guest, old, &bytes)?;
        }
        if new == 0 {
            return Ok(0);
        }
        let mut bytes = [0u8; 24];
        if !guest.read(new, &mut bytes) {
            return Err(EFAULT);
        }
        let flags = word(&bytes, 16) as u32;
        if flags & !SS_DISABLE != 0 {
            return Err(EINVAL);
        }
        if flags == SS_DISABLE {
            if stack.in_use {
                return Err(EINVAL);
            }
            stack.enabled = false;
            return Ok(0);
        }
        if stack.in_use {
            return Err(EPERM);
        }
        let size = word(&bytes, 8);
        if size < SMALLEST_STACK {
            return Err(ENOMEM);
        }
        *stack = SignalStack {
            address: word(&bytes, 0),
            size,
            enabled: true,
            in_use: false,
        };
        Ok(0)
    }

    /// `kill(process, signal, posix)`.
    pub fn kill(&self, guest: &Guest) -> Result<u64, i32> {
        let (process, signal) = (guest.x(0) as i32, guest.x(1) as u32);
        if signal >= SIGNAL_COUNT {
            return Err(EINVAL);
        }
        // SAFETY: getpid cannot fail.
        if process != unsafe { getpid() } {
            let host = LINUX_SIGNALS[signal as usize];
            if signal != 0 && host == 0 {
                return Err(EINVAL);
            }
            // SAFETY: kill takes numbers.
            return match unsafe { kill(process, host) } {
                0 => Ok(0),
                _ => Err(io::Error::last_os_error().raw_os_error().unwrap_or(EPERM)),
            };
        }
        if signal == 0 {
            return Ok(0);
        }
        if FIXED & bit(signal) != 0 || guest.thread.blocked() & bit(signal) == 0 {
            // The caller sees it before kill returns.
            self.raise(guest, signal);
        } else if let Some(thread) = self.send(signal) {
            guest.machine.interrupt(&thread);
        }
        Ok(0)
    }

    /// `__pthread_kill(port, signal)`.
    pub fn pthread_kill(&self, guest: &Guest) -> Result<u64, i32> {
        let (port, signal) = (guest.x(0) as u32, guest.x(1) as u32);
        if signal >= SIGNAL_COUNT {
            return Err(EINVAL);
        }
        let thread = lock(&self.threads)
            .iter()
            .find(|thread| thread.port == port)
            .cloned()
            .ok_or(ESRCH)?;
        if signal != 0 {
            self.send_to(guest, &thread, signal);
        }
        Ok(0)
    }

    /// Let the host do for a signal what the guest wants: nothing, its default
    /// action, or tell us.
    fn update_host(&self, signal: u32) {
        if !is_forwarded(signal) {
            return;
        }
        let Some(handler) = self.host_handler(signal) else {
            return;
        };
        HOST_CHANGED.fetch_or(bit(signal), Ordering::SeqCst);
        // SAFETY: `note_signal` may run at any time.
        unsafe {
            sigaction(
                LINUX_SIGNALS[signal as usize],
                &HostAction::new(handler),
                ptr::null_mut(),
            )
        };
    }

    /// The host's action for a signal. `None` leaves it as it is.
    fn host_handler(&self, signal: u32) -> Option<usize> {
        let blocked = lock(&self.threads).iter().any(|thread| {
            (thread.blocked() | thread.awaited.load(Ordering::SeqCst)) & bit(signal) != 0
        });
        Some(match self.action(signal).handler {
            // Our own writes get EPIPE, and `write` sends the signal itself.
            SIG_DFL if signal == SIGPIPE => SIG_IGN as usize,
            SIG_IGN => SIG_IGN as usize,
            SIG_DFL if !blocked => SIG_DFL as usize,
            _ if ARRIVED_EVENT.load(Ordering::SeqCst) < 0 => return None,
            _ => note_signal as *const () as usize,
        })
    }

    /// Prepare for host signals. Returns the event that they set, once.
    pub fn start_forwarding(&self) -> Option<File> {
        if self.forwarding.swap(true, Ordering::SeqCst) {
            return None;
        }
        let event = new_event().ok()?;
        ARRIVED.store(0, Ordering::SeqCst);
        ARRIVED_EVENT.store(event.as_raw_fd(), Ordering::SeqCst);
        Some(event)
    }

    /// Pass on the host signals that arrived. `interrupt` wakes a thread.
    pub fn forward(&self, event: &File, interrupt: impl Fn(&Arc<ThreadSignals>)) {
        let _ = (&*event).read(&mut [0; 8]);
        let arrived = ARRIVED.swap(0, Ordering::SeqCst);
        for signal in (1..SIGNAL_COUNT).filter(|signal| arrived & bit(*signal) != 0) {
            if let Some(thread) = self.send(signal) {
                interrupt(&thread);
            }
        }
    }

    /// Give the host its default actions back when the process ends.
    pub fn stop_forwarding() {
        let changed = HOST_CHANGED.swap(0, Ordering::SeqCst);
        for signal in (1..SIGNAL_COUNT).filter(|signal| changed & bit(*signal) != 0) {
            let handler = match signal {
                SIGPIPE => SIG_IGN as usize,
                _ => SIG_DFL as usize,
            };
            let host = LINUX_SIGNALS[signal as usize];
            // SAFETY: sets a default action.
            unsafe { sigaction(host, &HostAction::new(handler), ptr::null_mut()) };
        }
        ARRIVED_EVENT.store(-1, Ordering::SeqCst);
    }
}

pub struct SignalsHeld<'a> {
    signals: &'a Signals,
    _actions: MutexGuard<'a, [Action; SIGNAL_COUNT as usize]>,
    threads: MutexGuard<'a, Vec<Arc<ThreadSignals>>>,
}

impl SignalsHeld<'_> {
    /// In a forked child: only this thread is left, and no signal waits yet.
    pub fn forget_threads(&mut self, thread: &Arc<ThreadSignals>) {
        self.threads.retain(|other| Arc::ptr_eq(other, thread));
        self.signals.pending.store(0, Ordering::SeqCst);
        thread.pending.store(0, Ordering::SeqCst);
        // Without a new event the thread would share its parent's.
        let _ = renew_event(&thread.event);
    }
}

/// In a forked child: an event for host signals of its own. Returns it if
/// signals are forwarded, for a new thread that does this.
pub fn renew_forwarding() -> Option<File> {
    let fd = ARRIVED_EVENT.load(Ordering::SeqCst);
    if fd < 0 {
        return None;
    }
    ARRIVED.store(0, Ordering::SeqCst);
    // SAFETY: the thread that owned the file is not here.
    let event = unsafe { File::from_raw_fd(fd) };
    renew_event(&event).ok()?;
    Some(event)
}

/// Block every host signal until the result is dropped.
pub fn block_host_signals() -> HostSignalsBlocked {
    HostSignalsBlocked(set_host_mask(&[!0; 16]))
}

/// The same for one signal.
pub fn block_host_signal(signal: u32) -> HostSignalsBlocked {
    let old = set_host_mask(&[!0; 16]);
    let mut new = old;
    new[0] |= host_bit(signal);
    set_host_mask(&new);
    HostSignalsBlocked(old)
}

/// Send a signal to all programs of our group, and so to ourselves.
pub fn send_to_group(signal: u32) {
    // SAFETY: only sends a signal.
    unsafe { kill(0, LINUX_SIGNALS[signal as usize]) };
}

pub struct HostSignalsBlocked(HostSet);

impl Drop for HostSignalsBlocked {
    fn drop(&mut self) {
        set_host_mask(&self.0);
    }
}

/// The signals that this process was started with blocked.
pub fn inherited_mask() -> u32 {
    let mut old = [0; 16];
    // SAFETY: only reads the mask.
    unsafe { pthread_sigmask(LINUX_SIG_SETMASK, ptr::null(), &mut old) };
    (1..SIGNAL_COUNT)
        .filter(|signal| host_bit(*signal) & old[0] != 0)
        .fold(0, |set, signal| set | bit(signal))
}

fn set_host_mask(new: &HostSet) -> HostSet {
    let mut old = [0; 16];
    // SAFETY: both sets are as large as the host's.
    unsafe { pthread_sigmask(LINUX_SIG_SETMASK, new, &mut old) };
    old
}

fn host_bit(signal: u32) -> u64 {
    match LINUX_SIGNALS[signal as usize] {
        0 => 0,
        host => 1 << (host - 1),
    }
}

pub fn host_set(signals: u32) -> HostSet {
    let mut set = [0; 16];
    set[0] = (1..SIGNAL_COUNT)
        .filter(|signal| signals & bit(*signal) != 0)
        .fold(0, |set, signal| set | host_bit(signal));
    set
}

/// Darwin's number for a host signal. Those that only Linux has become SIGKILL.
pub fn from_host(host: c_int) -> u32 {
    LINUX_SIGNALS
        .iter()
        .position(|other| *other == host && host != 0)
        .map_or(SIGKILL, |signal| signal as u32)
}

/// What [`prepare_exec`] changed.
pub struct BeforeExec {
    actions: Vec<(c_int, HostAction)>,
    mask: HostSet,
}

/// Give this process the signal actions and the mask that a new program starts
/// with. Handlers end with the exec, so only ignored signals count.
pub fn prepare_exec(defaults: &HostSet, blocked: &HostSet) -> BeforeExec {
    let mut actions = Vec::new();
    for host in (1..32).filter(|host| defaults[0] >> (host - 1) & 1 != 0) {
        let mut old = HostAction::new(SIG_DFL as usize);
        // SAFETY: reads an action, and sets a default one.
        unsafe {
            sigaction(host, ptr::null(), &mut old);
            if old.handler == SIG_IGN as usize {
                sigaction(host, &HostAction::new(SIG_DFL as usize), ptr::null_mut());
                actions.push((host, old));
            }
        }
    }
    BeforeExec {
        actions,
        mask: set_host_mask(blocked),
    }
}

impl BeforeExec {
    /// The exec failed.
    pub fn restore(self) {
        for (host, action) in &self.actions {
            // SAFETY: the action was there before.
            unsafe { sigaction(*host, action, ptr::null_mut()) };
        }
        set_host_mask(&self.mask);
    }
}

/// The signals whose host action we changed.
static HOST_CHANGED: AtomicU32 = AtomicU32::new(0);

fn is_forwarded(signal: u32) -> bool {
    LINUX_SIGNALS[signal as usize] != 0 && NOT_FORWARDED & bit(signal) == 0
}

/// End this host process as a signal ends the guest, so that a shell sees the
/// same. No core file: it would hold FrostJIT, not the program.
pub fn end_process_with(signal: u32) {
    let host = LINUX_SIGNALS.get(signal as usize).copied().unwrap_or(0);
    if host != 0 {
        // SAFETY: the process ends here.
        unsafe {
            prctl(PR_SET_DUMPABLE, 0);
            sigaction(host, &HostAction::new(SIG_DFL as usize), ptr::null_mut());
            kill(getpid(), host);
        }
    }
}

/// `getitimer(which, value)` and `setitimer(which, new, old)`. The host runs
/// the timer. Darwin's microseconds have 32 bits.
pub fn interval_timer(guest: &Guest, setting: bool) -> Result<u64, i32> {
    let which = guest.x(0) as c_int;
    let mut before = [0i64; 4];
    let old = if setting { guest.x(2) } else { guest.x(1) };
    let result = if setting && guest.x(1) != 0 {
        let mut bytes = [0u8; 32];
        if !guest.read(guest.x(1), &mut bytes) {
            return Err(EFAULT);
        }
        let mut new = [0i64; 4];
        for (index, value) in new.iter_mut().enumerate() {
            let value64 = word(&bytes, index * 8) as i64;
            *value = if index % 2 == 0 {
                value64
            } else {
                i64::from(value64 as i32)
            };
        }
        // SAFETY: the host's struct itimerval is four 64-bit numbers.
        unsafe { setitimer(which, new.as_ptr(), before.as_mut_ptr()) }
    } else {
        // SAFETY: as above.
        unsafe { getitimer(which, before.as_mut_ptr()) }
    };
    if result != 0 {
        return Err(EINVAL);
    }
    if old != 0 {
        let bytes: Vec<u8> = before
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect();
        write_out(guest, old, &bytes)?;
    }
    Ok(0)
}

/// The key of sigreturn's token. It only has to differ between threads, so
/// that a wrong frame shows.
fn token_key(thread: &ThreadSignals) -> u64 {
    static KEY: AtomicUsize = AtomicUsize::new(0);
    // The address of a static differs from run to run.
    (&raw const KEY as u64).rotate_left(20) ^ u64::from(thread.port).wrapping_mul(0x9e37_79b9)
}

/// `arm_thread_state64_t` and `arm_neon_state64_t`.
pub(crate) fn encode_registers(state: &CpuState, out: &mut Vec<u8>) {
    for value in state.x.iter().chain([&state.sp, &state.pc]) {
        out.extend(value.to_le_bytes());
    }
    out.extend(state.nzcv.to_le_bytes());
    out.extend(0u32.to_le_bytes());
    for value in state.v.iter().flatten() {
        out.extend(value.to_le_bytes());
    }
    out.extend(state.fpsr.to_le_bytes());
    out.extend(state.fpcr.to_le_bytes());
    out.extend([0; 8]); // arm_neon_state64_t has 16-byte alignment.
}

fn decode_registers(registers: &[u8; REGISTERS_SIZE], state: &mut CpuState) {
    let half = |at: usize| u32::from_le_bytes(registers[at..at + 4].try_into().expect("4 bytes"));
    // The exception state comes first.
    const THREAD: usize = 16;
    const FLAGS: usize = THREAD + 33 * 8;
    const VECTORS: usize = FLAGS + 8;
    for (index, value) in state.x.iter_mut().enumerate() {
        *value = word(registers, THREAD + index * 8);
    }
    state.sp = word(registers, THREAD + 31 * 8);
    state.pc = word(registers, THREAD + 32 * 8);
    state.nzcv = half(FLAGS) & 0xf000_0000;
    for (index, value) in state.v.iter_mut().flatten().enumerate() {
        *value = word(registers, VECTORS + index * 8);
    }
    state.fpsr = half(VECTORS + 512);
    state.fpcr = half(VECTORS + 516);
}

fn word(bytes: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"))
}

fn read_set(guest: &Guest, address: u64) -> Result<u32, i32> {
    let mut bytes = [0u8; 4];
    guest
        .read(address, &mut bytes)
        .then(|| u32::from_le_bytes(bytes))
        .ok_or(EFAULT)
}

fn write_out(guest: &Guest, address: u64, bytes: &[u8]) -> Result<u64, i32> {
    guest.write(address, bytes).then_some(0).ok_or(EFAULT)
}

pub fn new_event() -> io::Result<File> {
    // SAFETY: a new descriptor that nothing else owns.
    match unsafe { eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK) } {
        -1 => Err(io::Error::last_os_error()),
        fd => Ok(unsafe { File::from_raw_fd(fd) }),
    }
}

/// Put a new event in the place of one that a forked child shares with its
/// parent.
pub fn renew_event(event: &File) -> io::Result<()> {
    let new = new_event()?;
    // SAFETY: the call takes numbers.
    match unsafe { dup3(new.as_raw_fd(), event.as_raw_fd(), LINUX_O_CLOEXEC) } {
        -1 => Err(io::Error::last_os_error()),
        _ => Ok(()),
    }
}

const LINUX_O_CLOEXEC: c_int = 0o2000000;
const LINUX_SIG_SETMASK: c_int = 2;
const EFD_CLOEXEC: c_int = 0o2000000;
const EFD_NONBLOCK: c_int = 0o4000;
const PR_SET_DUMPABLE: c_int = 4;
const LINUX_SA_RESTART: c_int = 0x1000_0000;

/// glibc's and musl's `struct sigaction` on x86-64.
#[repr(C)]
struct HostAction {
    handler: usize,
    mask: [u64; 16],
    flags: c_int,
    restorer: usize,
}

impl HostAction {
    fn new(handler: usize) -> Self {
        Self {
            handler,
            mask: [0; 16],
            flags: LINUX_SA_RESTART,
            restorer: 0,
        }
    }
}

unsafe extern "C" {
    fn sigaction(signal: c_int, new: *const HostAction, old: *mut HostAction) -> c_int;
    fn kill(process: c_int, signal: c_int) -> c_int;
    fn pthread_sigmask(how: c_int, new: *const HostSet, old: *mut HostSet) -> c_int;
    fn dup3(from: c_int, to: c_int, flags: c_int) -> c_int;
    fn getpid() -> c_int;
    fn prctl(option: c_int, ...) -> c_int;
    fn eventfd(initial: u32, flags: c_int) -> c_int;
    fn write(fd: c_int, data: *const c_void, size: usize) -> isize;
    fn setitimer(which: c_int, new: *const i64, old: *mut i64) -> c_int;
    fn getitimer(which: c_int, value: *mut i64) -> c_int;
    fn __errno_location() -> *mut c_int;
}
