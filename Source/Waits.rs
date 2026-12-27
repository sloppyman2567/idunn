//! Threads that wait for each other: xnu's `ulock_wait` and `ulock_wake`
//! (bsd/kern/sys_ulock.c), which the guest's locks are built on, and sleeping.

use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use crate::machine::{Guest, lock};

// Operations and flags (xnu bsd/sys/ulock.h).
const UL_COMPARE_AND_WAIT: u32 = 1;
const UL_UNFAIR_LOCK: u32 = 2;
const UL_COMPARE_AND_WAIT_SHARED: u32 = 3;
const UL_COMPARE_AND_WAIT64: u32 = 5;
const UL_COMPARE_AND_WAIT64_SHARED: u32 = 6;
const UL_OPCODE_MASK: u32 = 0xff;
const ULF_WAKE_ALL: u32 = 0x100;
const ULF_WAKE_ALLOW_NON_OWNER: u32 = 0x400;
const ULF_WAIT_WORKQ_DATA_CONTENTION: u32 = 0x1_0000;
const ULF_WAIT_CANCEL_POINT: u32 = 0x2_0000;
const ULF_WAIT_ADAPTIVE_SPIN: u32 = 0x4_0000;
const ULF_NO_ERRNO: u32 = 0x100_0000;
const WAIT_FLAGS: u32 =
    ULF_NO_ERRNO | ULF_WAIT_WORKQ_DATA_CONTENTION | ULF_WAIT_CANCEL_POINT | ULF_WAIT_ADAPTIVE_SPIN;
const WAKE_FLAGS: u32 = ULF_NO_ERRNO | ULF_WAKE_ALL | ULF_WAKE_ALLOW_NON_OWNER;

const ENOENT: i32 = 2;
const EINTR: i32 = 4;
const EFAULT: i32 = 14;
const EINVAL: i32 = 22;
const ETIMEDOUT: i32 = 60;

#[derive(Default)]
struct Waiter {
    wake: Condvar,
}

#[derive(Default)]
struct Queues {
    /// The threads that wait at an address, the oldest first.
    waiting: HashMap<u64, VecDeque<Arc<Waiter>>>,
    ending: bool,
}

#[derive(Default)]
pub struct Waits {
    queues: Mutex<Queues>,
    /// For threads in `sleep`.
    sleepers: Condvar,
}

impl Waits {
    /// `ulock_wait` and `ulock_wait2`: sleep if the value at `address` is
    /// still `expected`. Returns how many threads wait there after this one.
    pub fn wait(
        &self,
        guest: &Guest,
        operation: u32,
        address: u64,
        expected: u64,
        timeout: Option<Duration>,
    ) -> Result<u64, i32> {
        let result = self.wait_at(guest, operation, address, expected, timeout);
        without_errno(operation, result)
    }

    fn wait_at(
        &self,
        guest: &Guest,
        operation: u32,
        address: u64,
        expected: u64,
        timeout: Option<Duration>,
    ) -> Result<u64, i32> {
        let size = value_size(operation, WAIT_FLAGS)?;
        if address == 0 || address % size as u64 != 0 {
            return Err(EINVAL);
        }
        // Compare under the lock that `wake` takes, so that a wake after the
        // value changed cannot get lost.
        let mut queues = lock(&self.queues);
        let mut value = [0; 8];
        if !guest.read(address, &mut value[..size]) {
            return Err(EFAULT);
        }
        // xnu compares a 32-bit value with all 64 bits of the argument.
        if u64::from_le_bytes(value) != expected {
            return Ok(queues.count(address));
        }

        let waiter = Arc::new(Waiter::default());
        let queue = queues.waiting.entry(address).or_default();
        queue.push_back(Arc::clone(&waiter));
        let deadline = timeout.and_then(|timeout| Instant::now().checked_add(timeout));
        loop {
            if queues.ending {
                return Err(EINTR);
            }
            if guest.has_signal() {
                if let Some(position) = queues.position(address, &waiter) {
                    queues.remove(address, position);
                }
                return Err(EINTR);
            }
            // `wake` takes a thread off the queue.
            let Some(position) = queues.position(address, &waiter) else {
                return Ok(queues.count(address));
            };
            queues = match deadline {
                None => waiter
                    .wake
                    .wait(queues)
                    .unwrap_or_else(PoisonError::into_inner),
                Some(deadline) => {
                    let rest = deadline.saturating_duration_since(Instant::now());
                    if rest.is_zero() {
                        queues.remove(address, position);
                        return Err(ETIMEDOUT);
                    }
                    waiter
                        .wake
                        .wait_timeout(queues, rest)
                        .unwrap_or_else(PoisonError::into_inner)
                        .0
                }
            };
        }
    }

    /// `ulock_wake`: wake the thread that waits longest, or all of them. Only
    /// the address counts, so it may be unmapped already.
    pub fn wake(&self, operation: u32, address: u64) -> Result<u64, i32> {
        without_errno(operation, self.wake_at(operation, address))
    }

    fn wake_at(&self, operation: u32, address: u64) -> Result<u64, i32> {
        value_size(operation, WAKE_FLAGS)?;
        if address == 0 {
            return Err(EINVAL);
        }
        let mut queues = lock(&self.queues);
        let count = match queues.count(address) {
            0 => return Err(ENOENT),
            count if operation & ULF_WAKE_ALL != 0 => count,
            _ => 1,
        };
        for _ in 0..count {
            queues.remove(address, 0).wake.notify_one();
        }
        Ok(0)
    }

    /// Sleep for a time. False if a signal or the end of the process came
    /// first.
    pub fn sleep(&self, guest: &Guest, time: Duration) -> bool {
        let queues = lock(&self.queues);
        let (_queues, waited) = self
            .sleepers
            .wait_timeout_while(queues, time, |queues| !queues.ending && !guest.has_signal())
            .unwrap_or_else(PoisonError::into_inner);
        waited.timed_out()
    }

    /// Keep all threads from waiting or waking, for a fork.
    pub fn hold(&self) -> WaitsHeld<'_> {
        WaitsHeld(lock(&self.queues))
    }

    /// Let every waiting thread look for a signal.
    pub fn interrupt(&self) {
        self.wake_everyone(&lock(&self.queues));
    }

    /// Wake everyone, because the process ends.
    pub fn end(&self) {
        let mut queues = lock(&self.queues);
        queues.ending = true;
        self.wake_everyone(&queues);
    }

    fn wake_everyone(&self, queues: &Queues) {
        for waiter in queues.waiting.values().flatten() {
            waiter.wake.notify_one();
        }
        self.sleepers.notify_all();
    }
}

pub struct WaitsHeld<'a>(MutexGuard<'a, Queues>);

impl WaitsHeld<'_> {
    /// In a forked child: the threads that waited are not here.
    pub fn forget_threads(&mut self) {
        self.0.waiting.clear();
    }
}

impl Queues {
    fn count(&self, address: u64) -> u64 {
        self.waiting
            .get(&address)
            .map_or(0, |queue| queue.len() as u64)
    }

    fn position(&self, address: u64, waiter: &Arc<Waiter>) -> Option<usize> {
        let queue = self.waiting.get(&address)?;
        queue.iter().position(|other| Arc::ptr_eq(other, waiter))
    }

    fn remove(&mut self, address: u64, position: usize) -> Arc<Waiter> {
        let queue = self.waiting.get_mut(&address).expect("a thread waits here");
        let waiter = queue.remove(position).expect("the position is in range");
        if queue.is_empty() {
            self.waiting.remove(&address);
        }
        waiter
    }
}

/// The size of the value an operation compares. The unfair lock is like
/// compare and wait here: xnu also lends the owner its priority.
fn value_size(operation: u32, flags: u32) -> Result<usize, i32> {
    if operation & !UL_OPCODE_MASK & !flags != 0 {
        return Err(EINVAL);
    }
    match operation & UL_OPCODE_MASK {
        UL_COMPARE_AND_WAIT | UL_UNFAIR_LOCK | UL_COMPARE_AND_WAIT_SHARED => Ok(4),
        UL_COMPARE_AND_WAIT64 | UL_COMPARE_AND_WAIT64_SHARED => Ok(8),
        _ => Err(EINVAL),
    }
}

/// With ULF_NO_ERRNO an error is a negative result.
fn without_errno(operation: u32, result: Result<u64, i32>) -> Result<u64, i32> {
    match result {
        Err(errno) if operation & ULF_NO_ERRNO != 0 => Ok(i64::from(-errno) as u64),
        result => result,
    }
}
