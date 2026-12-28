//! `kqueue` and `kevent` on the host's epoll, with xnu's results (bsd/kern/kern_event.c).
//!
//! Each event that a program watches is an entry of its own in epoll: a copy of the program's
//! descriptor, or a timer, an event or a process of the host. So reading and writing on the same descriptor
//! do not get into each other's way, and the queue itself can be polled and be in another queue.
//! What epoll reports is looked at again before the program hears of it.

use std::collections::{HashMap, HashSet};
use std::ffi::{c_int, c_long};
use std::fs::File;
use std::io::{self, Read, Seek, Write};
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use super::file_calls::{fd_argument, read_guest, timespec, write_guest};
use super::processes::{LOOK_AGAIN, exit_status};
use super::{
    DarwinStat, EBADF, EINTR, EINVAL, EMFILE, ENOENT, ENOTSUP, ERANGE, ESRCH, GuestFd, StatTime,
    SyscallTable, map_io_error, pipe_available_bytes,
};
use crate::machine::{Guest, POLLERR, POLLIN, POLLOUT, PollFd, Polled, lock, poll_host};
use crate::ports::Ports;
use crate::signals::new_event;

const DARWIN_KQUEUE: u64 = 362;
const DARWIN_KEVENT: u64 = 363;
const DARWIN_KEVENT64: u64 = 369;

// sys/event.h
const EVFILT_READ: i16 = -1;
const EVFILT_WRITE: i16 = -2;
const EVFILT_PROC: i16 = -5;
const EVFILT_TIMER: i16 = -7;
const EVFILT_MACHPORT: i16 = -8;
const EVFILT_USER: i16 = -10;
const EV_ADD: u16 = 0x1;
const EV_DELETE: u16 = 0x2;
const EV_ENABLE: u16 = 0x4;
const EV_DISABLE: u16 = 0x8;
const EV_ONESHOT: u16 = 0x10;
const EV_CLEAR: u16 = 0x20;
const EV_RECEIPT: u16 = 0x40;
const EV_DISPATCH: u16 = 0x80;
const EV_UDATA_SPECIFIC: u16 = 0x100;
const EV_VANISHED: u16 = 0x200;
const EV_SYSFLAGS: u16 = 0xf000;
const EV_ERROR: u16 = 0x4000;
const EV_EOF: u16 = 0x8000;
const NOTE_TRIGGER: u32 = 0x0100_0000;
const NOTE_FFAND: u32 = 0x4000_0000;
const NOTE_FFOR: u32 = 0x8000_0000;
const NOTE_FFCOPY: u32 = 0xc000_0000;
const NOTE_FFCTRLMASK: u32 = 0xc000_0000;
const NOTE_FFLAGSMASK: u32 = 0x00ff_ffff;
const NOTE_EXIT: u32 = 0x8000_0000;
const NOTE_EXITSTATUS: u32 = 0x0400_0000;
const NOTE_SECONDS: u32 = 0x1;
const NOTE_USECONDS: u32 = 0x2;
const NOTE_NSECONDS: u32 = 0x4;
const NOTE_ABSOLUTE: u32 = 0x8;
const NOTE_MACHTIME: u32 = 0x100;
const KEVENT_FLAG_IMMEDIATE: u32 = 0x1;
const KEVENT_FLAG_ERROR_EVENTS: u32 = 0x2;
const MACH_RCV_MSG: u32 = 0x2;

const EPOLLET: u32 = 1 << 31;
const EPOLL_CTL_ADD: c_int = 1;
const EPOLL_CTL_DEL: c_int = 2;
const CLOEXEC: c_int = 0o2000000;
const NONBLOCK: c_int = 0o4000;
const CLOCK_REALTIME: c_int = 0;
const CLOCK_MONOTONIC: c_int = 1;
const TFD_TIMER_ABSTIME: c_int = 1;
const LINUX_PIDFD_OPEN: c_long = 434;
const POLLHUP: i16 = 0x10;
const POLLRDHUP: i16 = 0x2000;
const LINUX_F_GETPIPE_SZ: c_int = 1032;
const LINUX_TIOCOUTQ: u64 = 0x5411;
const SOL_SOCKET: c_int = 1;
const SO_SNDBUF: c_int = 7;
const SO_ACCEPTCONN: c_int = 30;

/// `struct epoll_event` of x86-64.
#[repr(C, packed)]
#[derive(Clone, Copy, Default)]
struct HostEvent {
    events: u32,
    data: u64,
}

unsafe extern "C" {
    fn epoll_create1(flags: c_int) -> c_int;
    fn epoll_ctl(epoll: c_int, operation: c_int, fd: c_int, event: *mut HostEvent) -> c_int;
    fn epoll_wait(epoll: c_int, events: *mut HostEvent, count: c_int, timeout: c_int) -> c_int;
    fn timerfd_create(clock: c_int, flags: c_int) -> c_int;
    fn timerfd_settime(fd: c_int, flags: c_int, new: *const [i64; 4], old: *mut [i64; 4]) -> c_int;
    fn syscall(number: c_long, ...) -> c_long;
    fn fcntl(fd: c_int, command: c_int, ...) -> c_int;
    fn ioctl(fd: c_int, request: u64, ...) -> c_int;
    fn getsockopt(
        fd: c_int,
        level: c_int,
        name: c_int,
        value: *mut std::ffi::c_void,
        length: *mut u32,
    ) -> c_int;
}

/// Take a descriptor that the host just made.
fn new_file(fd: c_int) -> Result<File, i32> {
    match fd {
        -1 => Err(map_io_error(io::Error::last_os_error())),
        // SAFETY: the descriptor is new, and nothing else has it.
        fd => Ok(unsafe { File::from_raw_fd(fd) }),
    }
}

/// `struct kevent`, or `struct kevent64_s` with two more numbers.
#[derive(Clone, Copy)]
struct Event {
    id: u64,
    filter: i16,
    flags: u16,
    fflags: u32,
    data: i64,
    udata: u64,
    more: [u64; 2],
}

impl Event {
    fn read(bytes: &[u8]) -> Self {
        let word = |at: usize| match bytes.get(at..at + 8) {
            Some(bytes) => u64::from_le_bytes(bytes.try_into().expect("8 bytes")),
            None => 0,
        };
        let kinds = word(8);
        Self {
            id: word(0),
            filter: kinds as i16,
            flags: (kinds >> 16) as u16 & !EV_SYSFLAGS,
            fflags: (kinds >> 32) as u32,
            data: word(16) as i64,
            udata: word(24),
            more: [word(32), word(40)],
        }
    }

    fn write(&self, size: usize) -> Vec<u8> {
        let kinds = u64::from(self.filter as u16)
            | u64::from(self.flags) << 16
            | u64::from(self.fflags) << 32;
        let words = [
            self.id,
            kinds,
            self.data as u64,
            self.udata,
            self.more[0],
            self.more[1],
        ];
        let bytes = words.iter().flat_map(|word| word.to_le_bytes());
        bytes.take(size).collect()
    }

    /// What tells one watched event from another.
    fn key(&self) -> Key {
        let udata = (self.flags & EV_UDATA_SPECIFIC != 0).then_some(self.udata);
        (self.id, self.filter, udata)
    }
}

type Key = (u64, i16, Option<u64>);

enum Source {
    Descriptor(GuestFd),
    /// A regular file, which epoll does not take.
    Regular(GuestFd),
    User {
        is_triggered: bool,
    },
    Timer,
    Process,
    Port {
        members: Vec<(u32, Arc<File>)>,
        changed: Arc<File>,
    },
}

struct Watched {
    event: Event,
    source: Source,
    /// Its entry in epoll.
    file: File,
    serial: u64,
    is_disabled: bool,
}

#[derive(Default)]
struct Entries {
    watched: HashMap<Key, Watched>,
    keys: HashMap<u64, Key>,
    last: u64,
    /// Regular files at their end. The host does not tell when they grow.
    at_end: Vec<Key>,
}

pub struct Queue {
    epoll: File,
    entries: Mutex<Entries>,
}

impl Queue {
    fn new() -> Result<Self, i32> {
        // SAFETY: the call takes a number.
        let epoll = new_file(unsafe { epoll_create1(CLOEXEC) })?;
        Ok(Self {
            epoll,
            entries: Mutex::default(),
        })
    }

    pub fn file(&self) -> &File {
        &self.epoll
    }

    /// `kqueue_stat`. The size is 1 if something is there.
    pub(super) fn stat(&self) -> DarwinStat {
        const S_IFIFO: u16 = 0o010000;
        let mut fds = [PollFd::new(self.epoll.as_raw_fd(), POLLIN)];
        poll_host(&mut fds, 0);
        let none = StatTime { sec: 0, nsec: 0 };
        DarwinStat {
            dev: 0,
            ino: 0,
            mode: S_IFIFO,
            nlink: 0,
            uid: 0,
            gid: 0,
            rdev: 0,
            atime: none,
            mtime: none,
            ctime: none,
            birthtime: none,
            size: (fds[0].revents != 0).into(),
            blocks: 0,
            blksize: 32,
            flags: 0,
            generation: 0,
        }
    }

    fn control(&self, operation: c_int, watched: &Watched) -> Result<(), i32> {
        let events = match watched.source {
            Source::Descriptor(_) if watched.event.filter == EVFILT_WRITE => POLLOUT,
            Source::Descriptor(_) => POLLIN | POLLRDHUP,
            _ => POLLIN,
        };
        let is_edge = watched.event.flags & EV_CLEAR != 0
            && matches!(watched.source, Source::Descriptor(_) | Source::Port { .. });
        control(
            &self.epoll,
            operation,
            &watched.file,
            events as u16 as u32 | if is_edge { EPOLLET } else { 0 },
            watched.serial,
        )
    }

    fn remove(&self, entries: &mut Entries, key: &Key) {
        if let Some(watched) = entries.watched.remove(key) {
            entries.keys.remove(&watched.serial);
            // It is not there if it was disabled.
            let _ = self.control(EPOLL_CTL_DEL, &watched);
        }
    }

    /// The program closed a descriptor, which ends the events of its number.
    pub fn forget(&self, fd: u64) {
        let mut entries = lock(&self.entries);
        let is_there =
            |(id, filter, _): &&Key| *id == fd && matches!(*filter, EVFILT_READ | EVFILT_WRITE);
        let keys: Vec<Key> = entries.watched.keys().filter(is_there).copied().collect();
        keys.iter().for_each(|key| self.remove(&mut entries, key));
    }

    /// `kevent_register`.
    fn change(
        &self,
        table: &Mutex<SyscallTable>,
        ports: &Ports,
        mut event: Event,
    ) -> Result<(), i32> {
        if event.flags & EV_VANISHED != 0
            && event.flags & (EV_ADD | EV_DISPATCH | EV_UDATA_SPECIFIC)
                != EV_ADD | EV_DISPATCH | EV_UDATA_SPECIFIC
        {
            return Err(EINVAL);
        }
        if event.flags & EV_DELETE != 0 {
            event.flags &= !EV_ADD;
        }
        if event.flags & EV_DISABLE != 0 {
            event.flags &= !EV_ENABLE;
        }
        // Before the lock on the entries, which a closing descriptor takes second.
        let file = match event.filter {
            EVFILT_READ | EVFILT_WRITE => u32::try_from(event.id)
                .map_err(|_| EBADF)
                .and_then(|fd| lock(table).descriptor(fd.into())),
            EVFILT_PROC | EVFILT_TIMER | EVFILT_MACHPORT | EVFILT_USER => Err(EBADF),
            _ => return Err(EINVAL),
        };
        let mut entries = lock(&self.entries);
        let key = event.key();
        let Some(watched) = entries.watched.get_mut(&key) else {
            if event.flags & EV_ADD == 0 {
                return Err(ENOENT);
            }
            let watched = attach(event, file, ports, entries.last + 1)?;
            entries.last += 1;
            if !watched.is_disabled {
                self.control(EPOLL_CTL_ADD, &watched)?;
            }
            entries.keys.insert(watched.serial, key);
            entries.watched.insert(key, watched);
            return Ok(());
        };
        if event.flags & EV_DELETE != 0 {
            self.remove(&mut entries, &key);
            return Ok(());
        }
        watched.touch(&event)?;
        watched.event.udata = event.udata;
        if event.flags & (EV_DISABLE | EV_ENABLE) != 0 {
            watched.is_disabled = event.flags & EV_DISABLE != 0;
        }
        // It may not be there. What is ready counts as new again.
        let _ = self.control(EPOLL_CTL_DEL, watched);
        if !watched.is_disabled {
            self.control(EPOLL_CTL_ADD, watched)?;
        }
        Ok(())
    }

    /// Up to `most` events that are there now.
    fn collect(&self, ports: &Ports, most: usize) -> Vec<Event> {
        const AT_ONCE: usize = 64;
        let mut entries = lock(&self.entries);
        let entries = &mut *entries;
        for key in std::mem::take(&mut entries.at_end) {
            if let Some(watched) = entries
                .watched
                .get(&key)
                .filter(|watched| !watched.is_disabled)
            {
                let _ = self.control(EPOLL_CTL_ADD, watched);
            }
        }
        let mut host = [HostEvent::default(); AT_ONCE];
        let count = most.min(AT_ONCE) as c_int;
        // SAFETY: the array has room for `count` events.
        let count = unsafe { epoll_wait(self.epoll.as_raw_fd(), host.as_mut_ptr(), count, 0) };
        let mut found = Vec::new();
        for host in &host[..count.max(0) as usize] {
            let serial = host.data;
            let Some(key) = entries.keys.get(&serial).copied() else {
                continue;
            };
            let Some(watched) = entries.watched.get_mut(&key) else {
                continue;
            };
            let Some(event) = watched.look(ports) else {
                if let Source::Regular(_) = watched.source {
                    let _ = self.control(EPOLL_CTL_DEL, watched);
                    entries.at_end.push(key);
                }
                continue;
            };
            if event.flags & EV_ONESHOT != 0 {
                self.remove(entries, &key);
            } else if event.flags & EV_DISPATCH != 0 {
                watched.is_disabled = true;
                let _ = self.control(EPOLL_CTL_DEL, watched);
            }
            found.push(event);
        }
        found
    }
}

fn control(epoll: &File, operation: c_int, file: &File, events: u32, data: u64) -> Result<(), i32> {
    let mut event = HostEvent { events, data };
    // SAFETY: the event lives until the call ends.
    match unsafe { epoll_ctl(epoll.as_raw_fd(), operation, file.as_raw_fd(), &mut event) } {
        -1 => Err(map_io_error(io::Error::last_os_error())),
        _ => Ok(()),
    }
}

/// Start to watch something new.
fn attach(
    mut event: Event,
    descriptor: Result<GuestFd, i32>,
    ports: &Ports,
    serial: u64,
) -> Result<Watched, i32> {
    let failed = |error: io::Error| map_io_error(error);
    let (source, file) = match event.filter {
        EVFILT_READ | EVFILT_WRITE => {
            // Neither NOTE_LOWAT nor NOTE_OOB.
            if event.fflags != 0 {
                return Err(ENOTSUP);
            }
            let descriptor = descriptor?;
            let file = descriptor.host_file().try_clone().map_err(failed)?;
            if file.metadata().is_ok_and(|metadata| metadata.is_file()) {
                let mut always = new_event().map_err(failed)?;
                always.write_all(&1u64.to_ne_bytes()).map_err(failed)?;
                (Source::Regular(descriptor), always)
            } else {
                (Source::Descriptor(descriptor), file)
            }
        }
        EVFILT_USER => {
            let mut file = new_event().map_err(failed)?;
            let is_triggered = event.fflags & NOTE_TRIGGER != 0;
            if is_triggered {
                file.write_all(&1u64.to_ne_bytes()).map_err(failed)?;
            }
            (Source::User { is_triggered }, file)
        }
        EVFILT_TIMER => {
            event.flags |= EV_CLEAR;
            if event.fflags & NOTE_ABSOLUTE != 0 {
                event.flags |= EV_ONESHOT;
            }
            let is_calendar = event.fflags & (NOTE_ABSOLUTE | NOTE_MACHTIME) == NOTE_ABSOLUTE;
            let clock = if is_calendar {
                CLOCK_REALTIME
            } else {
                CLOCK_MONOTONIC
            };
            // SAFETY: the call takes numbers.
            let file = new_file(unsafe { timerfd_create(clock, CLOEXEC | NONBLOCK) })?;
            set_timer(&file, &event)?;
            (Source::Timer, file)
        }
        EVFILT_PROC => {
            // Linux does not tell of a fork, an exec or a signal of another process.
            if event.fflags & !NOTE_EXITSTATUS != NOTE_EXIT {
                return Err(ENOTSUP);
            }
            event.flags |= EV_CLEAR;
            let process = c_int::try_from(event.id).map_err(|_| ESRCH)?;
            // SAFETY: the call takes numbers.
            let fd = unsafe { syscall(LINUX_PIDFD_OPEN, process, 0) } as RawFd;
            (Source::Process, new_file(fd)?)
        }
        _ => {
            // Messages are not received by the way.
            if event.fflags & MACH_RCV_MSG != 0 {
                return Err(ENOTSUP);
            }
            let name = event.id as u32;
            let source = port_source(ports, name)?
                .ok_or_else(|| if ports.is_name(name) { ENOTSUP } else { ENOENT })?;
            // SAFETY: the call takes a number.
            let file = new_file(unsafe { epoll_create1(CLOEXEC) })?;
            watch_members(&file, &source)?;
            (source, file)
        }
    };
    Ok(Watched {
        event,
        source,
        file,
        serial,
        is_disabled: event.flags & EV_DISABLE != 0,
    })
}

fn port_source(ports: &Ports, name: u32) -> Result<Option<Source>, i32> {
    // First, so that no change after the look at the names is missed.
    let changed = ports.changed().map_err(map_io_error)?;
    Ok(ports
        .ends(name)
        .map(|members| Source::Port { members, changed }))
}

fn watch_members(epoll: &File, source: &Source) -> Result<(), i32> {
    let Source::Port { members, changed } = source else {
        return Ok(());
    };
    let ends = members.iter().map(|(_, end)| end);
    ends.chain([changed])
        .try_for_each(|file| control(epoll, EPOLL_CTL_ADD, file, POLLIN as u32, 0))
}

/// `filt_timervalidate`. A program's Mach time is the host's monotonic clock in nanoseconds.
fn set_timer(file: &File, event: &Event) -> Result<(), i32> {
    const SECOND: u64 = 1_000_000_000;
    let unit = match event.fflags & (NOTE_SECONDS | NOTE_USECONDS | NOTE_NSECONDS | NOTE_MACHTIME) {
        0 => 1_000_000,
        NOTE_SECONDS => SECOND,
        NOTE_USECONDS => 1000,
        NOTE_NSECONDS | NOTE_MACHTIME => 1,
        _ => return Err(EINVAL),
    };
    let is_absolute = event.fflags & NOTE_ABSOLUTE != 0;
    let time = if event.data < 0 && !is_absolute {
        0
    } else {
        (event.data as u64).checked_mul(unit).ok_or(ERANGE)?
    };
    let repeats = !is_absolute && event.flags & EV_ONESHOT == 0;
    let split = |time: u64| [(time / SECOND) as i64, (time % SECOND) as i64];
    // Zero would stop it.
    let ([seconds, rest], [again, again_rest]) =
        (split(time.max(1)), split(if repeats { time } else { 0 }));
    let new = [again, again_rest, seconds, rest];
    let flags = if is_absolute { TFD_TIMER_ABSTIME } else { 0 };
    // SAFETY: struct itimerspec is four 64-bit numbers.
    match unsafe { timerfd_settime(file.as_raw_fd(), flags, &new, std::ptr::null_mut()) } {
        -1 => Err(map_io_error(io::Error::last_os_error())),
        _ => Ok(()),
    }
}

impl Watched {
    /// A change to what is there already: the filter's `f_touch`.
    fn touch(&mut self, new: &Event) -> Result<(), i32> {
        let event = &mut self.event;
        match &mut self.source {
            Source::User { is_triggered } => {
                let bits = new.fflags & NOTE_FFLAGSMASK;
                match new.fflags & NOTE_FFCTRLMASK {
                    NOTE_FFAND => event.fflags &= bits,
                    NOTE_FFOR => event.fflags |= bits,
                    NOTE_FFCOPY => event.fflags = bits,
                    _ => {}
                }
                event.data = new.data;
                if new.fflags & NOTE_TRIGGER != 0 && !*is_triggered {
                    *is_triggered = true;
                    self.file
                        .write_all(&1u64.to_ne_bytes())
                        .map_err(map_io_error)?;
                }
            }
            // Only a new time starts it again. Without EV_ADD the event is just switched on or off.
            Source::Timer if new.flags & EV_ADD != 0 => {
                if (event.fflags ^ new.fflags) & NOTE_ABSOLUTE != 0 {
                    return Err(EINVAL);
                }
                let changed = Event {
                    fflags: new.fflags,
                    data: new.data,
                    ..*event
                };
                set_timer(&self.file, &changed)?;
                *event = changed;
            }
            Source::Process if new.flags & EV_ADD != 0 => event.fflags = new.fflags,
            _ => {}
        }
        Ok(())
    }

    /// The event if it is there: the filter's `f_process`.
    fn look(&mut self, ports: &Ports) -> Option<Event> {
        let mut event = self.event;
        match &mut self.source {
            Source::Descriptor(descriptor) => {
                let is_read = event.filter == EVFILT_READ;
                let wanted = if is_read { POLLIN | POLLRDHUP } else { POLLOUT };
                let mut fds = [PollFd::new(self.file.as_raw_fd(), wanted)];
                poll_host(&mut fds, 0);
                let seen = fds[0].revents;
                if seen == 0 {
                    return None;
                }
                let ends = if is_read {
                    POLLHUP | POLLRDHUP | POLLERR
                } else {
                    POLLHUP | POLLERR
                };
                if seen & ends != 0 {
                    event.flags |= EV_EOF;
                }
                event.data = if is_read {
                    readable(descriptor, &self.file)
                } else {
                    writable(descriptor, &self.file)
                };
            }
            Source::Regular(descriptor) => {
                event.data = 0;
                if event.filter == EVFILT_READ {
                    let mut file = &*descriptor.host_file();
                    let size = file.metadata().map_or(0, |metadata| metadata.len());
                    let at = file.stream_position().unwrap_or(0);
                    event.data = size as i64 - at as i64;
                    if event.data == 0 {
                        return None;
                    }
                }
            }
            Source::User { is_triggered } => {
                if !*is_triggered {
                    return None;
                }
                if event.flags & EV_CLEAR != 0 {
                    *is_triggered = false;
                    let _ = self.file.read(&mut [0; 8]);
                }
            }
            Source::Timer => {
                let mut count = [0; 8];
                self.file.read_exact(&mut count).ok()?;
                event.data = i64::from_ne_bytes(count);
            }
            Source::Process => {
                event.flags |= EV_EOF | EV_ONESHOT;
                event.data = match event.fflags & NOTE_EXITSTATUS {
                    0 => 0,
                    _ => exit_status(self.file.as_raw_fd()).into(),
                };
            }
            Source::Port { .. } => return self.look_at_port(ports),
        }
        Some(event)
    }

    fn look_at_port(&mut self, ports: &Ports) -> Option<Event> {
        let mut event = self.event;
        let Source::Port { members, changed } = &self.source else {
            return None;
        };
        let is_ready = |file: &File| {
            let mut fds = [PollFd::new(file.as_raw_fd(), POLLIN)];
            poll_host(&mut fds, 0);
            fds[0].revents & POLLIN != 0
        };
        if is_ready(changed) {
            let ends = members.iter().map(|(_, end)| end);
            for file in ends.chain([changed]) {
                let _ = control(&self.file, EPOLL_CTL_DEL, file, 0, 0);
            }
            let Some(source) = port_source(ports, event.id as u32).ok().flatten() else {
                // knote_vanish
                event.data = 0;
                event.flags |= EV_ONESHOT;
                event.flags |= match event.flags & EV_VANISHED {
                    0 => EV_EOF,
                    _ => EV_VANISHED,
                };
                return Some(event);
            };
            let _ = watch_members(&self.file, &source);
            self.source = source;
        }
        let Source::Port { members, .. } = &self.source else {
            return None;
        };
        let (name, _) = members.iter().find(|(_, end)| is_ready(end))?;
        event.data = (*name).into();
        Some(event)
    }
}

/// How much can be read, or how many connections wait at least.
fn readable(descriptor: &GuestFd, file: &File) -> i64 {
    match descriptor {
        GuestFd::Pipe(end) => end.buffered(&lock(&end.state)) as i64,
        GuestFd::Socket(_) if socket_option(file, SO_ACCEPTCONN) != 0 => 1,
        _ => pipe_available_bytes(file.as_raw_fd()),
    }
}

/// How much fits.
fn writable(descriptor: &GuestFd, file: &File) -> i64 {
    let fd = file.as_raw_fd();
    let (room, used) = match descriptor {
        // SAFETY: the calls take numbers.
        GuestFd::Pipe(_) => (
            unsafe { fcntl(fd, LINUX_F_GETPIPE_SZ) },
            pipe_available_bytes(fd),
        ),
        GuestFd::Socket(_) => {
            let mut used: c_int = 0;
            // SAFETY: the call writes one number.
            unsafe { ioctl(fd, LINUX_TIOCOUTQ, &mut used) };
            (socket_option(file, SO_SNDBUF), used.into())
        }
        _ => (0, 0),
    };
    (i64::from(room) - used).max(0)
}

fn socket_option(file: &File, name: c_int) -> c_int {
    let (mut value, mut size) = (0 as c_int, 4u32);
    let target = (&raw mut value).cast();
    // SAFETY: the value has this size.
    match unsafe { getsockopt(file.as_raw_fd(), SOL_SOCKET, name, target, &mut size) } {
        0 => value,
        _ => 0,
    }
}

/// The queues of a program with their locks, for a fork.
pub struct QueuesHeld<'a>(Vec<MutexGuard<'a, Entries>>);

impl QueuesHeld<'_> {
    /// In a forked child, which gets no queues. Threads that are only in the parent may have had them.
    pub fn forget(&mut self) {
        for entries in &mut self.0 {
            entries.watched.clear();
        }
    }
}

pub fn hold(queues: &[Arc<Queue>]) -> QueuesHeld<'_> {
    QueuesHeld(queues.iter().map(|queue| lock(&queue.entries)).collect())
}

impl SyscallTable {
    /// The queues of the program, each one once.
    pub fn queues(&self) -> Vec<Arc<Queue>> {
        let mut seen = HashSet::new();
        let queues = self.fds.values().filter_map(|guest| match guest {
            GuestFd::Queue(queue) => Some(Arc::clone(queue)),
            _ => None,
        });
        queues
            .filter(|queue| seen.insert(Arc::as_ptr(queue)))
            .collect()
    }

    /// For a descriptor that closes.
    pub(super) fn end_events(&self, fd: u64) {
        for guest in self.fds.values() {
            if let GuestFd::Queue(queue) = guest {
                queue.forget(fd);
            }
        }
    }
}

/// The calls about queues. `None` for other numbers.
pub fn call(
    table: &Mutex<SyscallTable>,
    ports: &Ports,
    guest: &Guest,
    number: u64,
) -> Option<Result<u64, i32>> {
    Some(match number {
        DARWIN_KQUEUE => {
            let mut table = lock(table);
            table.alloc_fd().ok_or(EMFILE).and_then(|fd| {
                table
                    .fds
                    .insert(fd, GuestFd::Queue(Arc::new(Queue::new()?)));
                Ok(fd)
            })
        }
        DARWIN_KEVENT => kevent(table, ports, guest, 32, 0, 5),
        DARWIN_KEVENT64 => kevent(table, ports, guest, 48, guest.x(5) as u32, 6),
        _ => return None,
    })
}

/// `kevent(queue, changes, count, events, room, time)`. `size` is that of an event.
fn kevent(
    table: &Mutex<SyscallTable>,
    ports: &Ports,
    guest: &Guest,
    size: usize,
    flags: u32,
    time: u32,
) -> Result<u64, i32> {
    if flags & !(KEVENT_FLAG_IMMEDIATE | KEVENT_FLAG_ERROR_EVENTS) != 0 {
        return Err(EINVAL);
    }
    let time = match flags & KEVENT_FLAG_IMMEDIATE {
        0 => timespec(guest, guest.x(time))?,
        _ => Some(Duration::ZERO),
    };
    let GuestFd::Queue(queue) = lock(table).descriptor(fd_argument(guest))? else {
        return Err(EBADF);
    };
    let (changes, count) = (guest.x(1), guest.x(2) as i32);
    let (events, room) = (guest.x(3), guest.x(4) as i32);
    let mut outputs = 0;
    let give = |outputs: &mut i32, event: &Event| {
        let address = events.wrapping_add(*outputs as u64 * size as u64);
        *outputs += 1;
        write_guest(guest, address, &event.write(size))
    };
    for index in 0..count.max(0) as u64 {
        let mut bytes = vec![0; size];
        read_guest(guest, changes.wrapping_add(index * size as u64), &mut bytes)?;
        let mut event = Event::read(&bytes);
        let result = queue.change(table, ports, event);
        if outputs < room && (result.is_err() || event.flags & EV_RECEIPT != 0) {
            event.flags |= EV_ERROR;
            event.data = result.err().unwrap_or(0).into();
            give(&mut outputs, &event)?;
        } else {
            result?;
        }
    }
    if outputs > 0 || room <= 0 || flags & KEVENT_FLAG_ERROR_EVENTS != 0 {
        return Ok(outputs as u64);
    }

    let deadline = time.and_then(|time| std::time::Instant::now().checked_add(time));
    loop {
        for event in queue.collect(ports, room as usize) {
            give(&mut outputs, &event)?;
        }
        if outputs > 0 {
            return Ok(outputs as u64);
        }
        let rest = match time {
            None => None,
            Some(_) => {
                let rest =
                    deadline.map(|end| end.saturating_duration_since(std::time::Instant::now()));
                if rest == Some(Duration::ZERO) {
                    return Ok(0);
                }
                rest
            }
        };
        let rest = if lock(&queue.entries).at_end.is_empty() {
            rest
        } else {
            Some(rest.unwrap_or(LOOK_AGAIN).min(LOOK_AGAIN))
        };
        let mut fds = [PollFd::new(queue.epoll.as_raw_fd(), POLLIN)];
        match guest.poll(&mut fds, rest).map_err(map_io_error)? {
            // xnu does not wait again after a handler.
            Polled::Ended | Polled::Interrupted => return Err(EINTR),
            Polled::Done => {}
        }
    }
}
