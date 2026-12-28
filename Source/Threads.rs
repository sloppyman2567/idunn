//! Threads of the host that a fork can live with.
//!
//! Rust's standard library takes a lock of its own for a moment when a thread starts and when
//! it ends (std's `stack_overflow/thread_info.rs`). A child of `fork` has only one thread, so if
//! another one had that lock, no thread can start in the child: it waits for good. Here threads
//! say when they are in those parts, and a fork waits until none is.

use std::cell::RefCell;
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};

use crate::machine::lock;

struct Gate {
    /// How many threads are in the standard library's hands.
    passing: usize,
    /// How many forks wait. Others stay out meanwhile, or it could take forever.
    forking: usize,
}

static GATE: Mutex<Gate> = Mutex::new(Gate {
    passing: 0,
    forking: 0,
});
static CHANGED: Condvar = Condvar::new();

thread_local! {
    /// The system drops this after the standard library is done with the thread.
    static LAST: RefCell<Option<Passing>> = const { RefCell::new(None) };
}

struct Passing;

impl Passing {
    fn new() -> Self {
        wait_while(lock(&GATE), |gate| gate.forking > 0).passing += 1;
        Self
    }
}

impl Drop for Passing {
    fn drop(&mut self) {
        lock(&GATE).passing -= 1;
        CHANGED.notify_all();
    }
}

struct Ending;

impl Drop for Ending {
    fn drop(&mut self) {
        LAST.set(Some(Passing::new()));
    }
}

/// What a new thread has to run in the place of `run`. Every thread that may start or end during a
/// fork needs it.
pub fn watched<T>(run: impl FnOnce() -> T) -> impl FnOnce() -> T {
    let starting = Passing::new();
    move || {
        drop(starting);
        let _ending = Ending;
        run()
    }
}

fn wait_while(
    gate: MutexGuard<'static, Gate>,
    condition: impl Fn(&Gate) -> bool,
) -> MutexGuard<'static, Gate> {
    CHANGED
        .wait_while(gate, |gate| condition(gate))
        .unwrap_or_else(PoisonError::into_inner)
}

/// While it is there, no thread starts or ends.
pub struct Held(MutexGuard<'static, Gate>);

pub fn hold() -> Held {
    let mut gate = lock(&GATE);
    gate.forking += 1;
    Held(wait_while(gate, |gate| gate.passing > 0))
}

impl Held {
    /// In a forked child: other forks are only in the parent.
    pub fn forget_threads(&mut self) {
        self.0.forking = 1;
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        self.0.forking -= 1;
        CHANGED.notify_all();
    }
}
