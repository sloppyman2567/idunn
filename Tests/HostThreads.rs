//! The only test in its program, because the test harness starts threads too.

use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use idunn::threads::{hold, watched};

unsafe extern "C" {
    fn fork() -> i32;
    fn waitpid(process: i32, status: *mut i32, options: i32) -> i32;
    fn kill(process: i32, signal: i32) -> i32;
    fn _exit(status: i32) -> !;
}
const WNOHANG: i32 = 1;
const SIGKILL: i32 = 9;

/// Whether a thread can start in a forked child.
fn child_starts_a_thread() -> bool {
    let mut held = hold();
    // SAFETY: the child only starts a thread, and ends without cleaning up.
    let child = unsafe { fork() };
    if child == 0 {
        held.forget_threads();
        drop(held);
        let answer = thread::spawn(|| 5).join();
        unsafe { _exit(answer.unwrap_or(1)) };
    }
    drop(held);
    assert!(child > 0, "fork");
    let start = Instant::now();
    let mut status = 0;
    // SAFETY: the child is ours.
    while unsafe { waitpid(child, &mut status, WNOHANG) } == 0 {
        if start.elapsed() > Duration::from_secs(5) {
            unsafe {
                kill(child, SIGKILL);
                waitpid(child, &mut status, 0);
            }
            return false;
        }
        thread::sleep(Duration::from_micros(200));
    }
    status == 5 << 8
}

#[test]
fn a_forked_child_can_start_threads() {
    let is_over = AtomicBool::new(false);
    thread::scope(|scope| {
        for _ in 0..32 {
            scope.spawn(watched(|| {
                while !is_over.load(Ordering::Relaxed) {
                    let _ = thread::spawn(watched(|| ())).join();
                }
            }));
        }
        let failed = (0..2000).find(|_| !child_starts_a_thread());
        is_over.store(true, Ordering::Relaxed);
        assert_eq!(failed, None, "the child of this fork hangs");
    });
}
