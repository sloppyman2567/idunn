//! Mach ports, with xnu's results (osfmk/ipc: mach_port.c, ipc_right.c, ipc_object.c, ipc_kmsg.c).
//!
//! The host's kernel does the hard part. A port is a pair of connected sockets: what is sent to
//! the one waits in a queue until it is read from the other, by this program or another one
//! that got the socket in a message. Whoever has the receive right has both, and a right to send is a
//! copy of the first. So a send right notices by itself that nobody can receive any more. For the
//! opposite, each send right also has the writing end of a pipe of the port, and the reading end
//! hangs up with the last of them.
//!
//! A program calls rights by names, which are its own. A port has one name for its receive right
//! and all send rights together. Each send-once right has a name of its own.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::ffi::{c_int, c_void};
use std::fs::File;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::linux::net::SocketAddrExt;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::net::{SocketAddr, UnixListener, UnixStream};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::Duration;

use crate::machine::{Guest, POLLIN, POLLOUT, PollFd, Polled, lock, poll_host};
use crate::port_messages::{HEADER_SIZE, MOST_FILES, Message, Sender};
use crate::signals::{block_host_signals, new_event, renew_event};
use crate::syscalls::SyscallTable;
use crate::threads::watched;

/// For what has no Mach trap. The numbers are in Source/Libraries/LibSystem/Port.c.
pub const SVC_IMMEDIATE: u16 = 0x5a;

// mach/kern_return.h
const KERN_SUCCESS: u32 = 0;
const KERN_INVALID_ADDRESS: u32 = 1;
const KERN_INVALID_ARGUMENT: u32 = 4;
const KERN_FAILURE: u32 = 5;
const KERN_RESOURCE_SHORTAGE: u32 = 6;
const KERN_ALREADY_IN_SET: u32 = 11;
const KERN_NOT_IN_SET: u32 = 12;
const KERN_NAME_EXISTS: u32 = 13;
const KERN_INVALID_NAME: u32 = 15;
const KERN_INVALID_RIGHT: u32 = 17;
const KERN_INVALID_VALUE: u32 = 18;
const KERN_INVALID_CAPABILITY: u32 = 20;
const KERN_RIGHT_EXISTS: u32 = 21;
const KERN_NOT_SUPPORTED: u32 = 46;
// bootstrap.h of launchd
const BOOTSTRAP_NOT_PRIVILEGED: u32 = 1100;
const BOOTSTRAP_UNKNOWN_SERVICE: u32 = 1102;
const BOOTSTRAP_SERVICE_ACTIVE: u32 = 1103;

// mach/message.h
const MACH_SEND_MSG: u32 = 0x1;
const MACH_RCV_MSG: u32 = 0x2;
const MACH_RCV_LARGE: u32 = 0x4;
const MACH_RCV_LARGE_IDENTITY: u32 = 0x8;
const MACH_SEND_TIMEOUT: u32 = 0x10;
const MACH_RCV_TIMEOUT: u32 = 0x100;
const MACH_MSGH_BITS_COMPLEX: u32 = 0x8000_0000;
const MACH_MSGH_BITS_USER: u32 = 0x801f_1f1f;
const MACH_SEND_INVALID_DATA: u32 = 0x1000_0002;
const MACH_SEND_INVALID_DEST: u32 = 0x1000_0003;
const MACH_SEND_TIMED_OUT: u32 = 0x1000_0004;
const MACH_SEND_INTERRUPTED: u32 = 0x1000_0007;
const MACH_SEND_MSG_TOO_SMALL: u32 = 0x1000_0008;
const MACH_SEND_INVALID_REPLY: u32 = 0x1000_0009;
const MACH_SEND_INVALID_RIGHT: u32 = 0x1000_000a;
const MACH_SEND_INVALID_MEMORY: u32 = 0x1000_000c;
const MACH_SEND_NO_BUFFER: u32 = 0x1000_000d;
const MACH_SEND_TOO_LARGE: u32 = 0x1000_000e;
const MACH_SEND_INVALID_TYPE: u32 = 0x1000_000f;
const MACH_SEND_INVALID_HEADER: u32 = 0x1000_0010;
const MACH_RCV_INVALID_NAME: u32 = 0x1000_4002;
const MACH_RCV_TIMED_OUT: u32 = 0x1000_4003;
const MACH_RCV_TOO_LARGE: u32 = 0x1000_4004;
const MACH_RCV_INTERRUPTED: u32 = 0x1000_4005;
const MACH_RCV_INVALID_DATA: u32 = 0x1000_4008;
const MACH_RCV_PORT_DIED: u32 = 0x1000_4009;
const MACH_RCV_BODY_ERROR: u32 = 0x1000_400c;

const MOVE_RECEIVE: u32 = 16;
const MOVE_SEND: u32 = 17;
const MOVE_SEND_ONCE: u32 = 18;
const COPY_SEND: u32 = 19;
const MAKE_SEND: u32 = 20;
const MAKE_SEND_ONCE: u32 = 21;

const PORT_DESCRIPTOR: u8 = 0;
const MEMORY_DESCRIPTOR: u8 = 1;
const PORTS_DESCRIPTOR: u8 = 2;
const VOLATILE_MEMORY_DESCRIPTOR: u8 = 3;
const ALLOCATED: u8 = 2; // MACH_MSG_ALLOCATE
/// More than programs send. A size from the program must not use up the host's memory.
const LARGEST_MESSAGE: u64 = 1 << 28;

// mach/port.h
const RIGHT_SEND: u32 = 0;
const RIGHT_RECEIVE: u32 = 1;
const RIGHT_SEND_ONCE: u32 = 2;
const RIGHT_PORT_SET: u32 = 3;
const RIGHT_DEAD_NAME: u32 = 4;
const RIGHT_COUNT: u32 = 6;
const MOST_REFERENCES: i32 = 0xffff;
const DEAD: u32 = u32::MAX;

// mach/notify.h
const NOTIFY_SEND_POSSIBLE: u32 = 0o102;
const NOTIFY_PORT_DESTROYED: u32 = 0o105;
const NOTIFY_NO_SENDERS: u32 = 0o106;
const NOTIFY_SEND_ONCE: u32 = 0o107;
const NOTIFY_DEAD_NAME: u32 = 0o110;
/// `NDR_record` for little-endian numbers (mach/ndr.h).
const NDR_RECORD: [u8; 8] = [0, 0, 0, 0, 1, 0, 0, 0];

/// Names that are given out here have a bit that no thread, no semaphore and none of Port.c has.
const NAME: u32 = 0x2000_0000;
const NAME_STEP: u32 = 0x100;
const SEMAPHORES: u32 = 0x4000_0000;

type Id = [u8; 16];

const fn type_bit(right: u32) -> u32 {
    0x1_0000 << right
}

/// The names of this program, its threads, semaphores and the like. They are send rights that nobody
/// counts, and that cannot go to another program.
fn is_other(name: u32) -> bool {
    const ENDINGS: [u32; 2] = [3, 7];
    name != DEAD
        && (name & SEMAPHORES != 0
            || (name & NAME == 0 && name >= NAME_STEP && ENDINGS.contains(&(name % NAME_STEP))))
}

fn is_valid(name: u32) -> bool {
    name != 0 && name != DEAD
}

/// A number that no other port has, also not one of another program.
pub fn new_id() -> Id {
    let mut id = [0; 16];
    // SAFETY: the length matches. For so few bytes the call always succeeds.
    unsafe { getrandom(id.as_mut_ptr().cast(), id.len(), 0) };
    id
}

/// Whether the other end is closed everywhere.
fn has_hung_up(file: &File) -> bool {
    let mut fds = [PollFd::new(file.as_raw_fd(), 0)];
    poll_host(&mut fds, 0);
    fds[0].revents != 0
}

// ---- Rights ----

pub struct Receive {
    pub id: Id,
    /// Where messages come out, and where they go in.
    pub end: Arc<File>,
    pub socket: Arc<File>,
    /// Hangs up without send rights.
    pub senders: Arc<File>,
    /// They close with this right, which brings it back to who asked for that.
    pub watchers: Vec<Arc<File>>,
    made: u32,
    sequence: u32,
    no_senders: Option<Once>,
}

pub struct Send {
    pub id: Id,
    pub socket: Arc<File>,
    pub alive: Arc<File>,
}

/// A right to one message. If it goes away unused, the receiver gets a notification instead.
pub struct Once {
    pub socket: Arc<File>,
    pub is_used: bool,
}

pub enum Right {
    Null,
    Dead,
    Receive(Box<Receive>),
    Send(Send),
    Once(Once),
}

impl Receive {
    fn new() -> io::Result<Self> {
        let mut pair = [0; 2];
        // SAFETY: the call fills in two descriptors, which are new.
        let [end, socket] = match unsafe { socketpair(AF_UNIX, SEQPACKET, 0, pair.as_mut_ptr()) } {
            -1 => return Err(io::Error::last_os_error()),
            _ => pair.map(|fd| Arc::new(unsafe { File::from_raw_fd(fd) })),
        };
        let on: c_int = 1;
        let size = size_of_val(&on) as u32;
        // SAFETY: the value has this size.
        unsafe {
            setsockopt(
                end.as_raw_fd(),
                SOL_SOCKET,
                SO_PASSCRED,
                (&raw const on).cast(),
                size,
            )
        };
        let (senders, _) = io::pipe()?;
        let senders = Arc::new(File::from(OwnedFd::from(senders)));
        Ok(Self::from_files(new_id(), end, socket, senders))
    }

    pub fn from_files(id: Id, end: Arc<File>, socket: Arc<File>, senders: Arc<File>) -> Self {
        Self {
            id,
            end,
            socket,
            senders,
            watchers: Vec::new(),
            made: 0,
            sequence: 0,
            no_senders: None,
        }
    }

    /// The same right without what its owner asked for.
    fn copy(&self) -> Self {
        let [end, socket, senders] = [&self.end, &self.socket, &self.senders].map(Arc::clone);
        Self::from_files(self.id, end, socket, senders)
    }

    fn make_send(&mut self) -> io::Result<Send> {
        self.made = self.made.wrapping_add(1);
        new_send(self.id, &self.socket, &self.senders)
    }
}

/// A send right with a writing end of the pipe that it opens itself.
fn new_send(id: Id, socket: &Arc<File>, senders: &File) -> io::Result<Send> {
    let path = format!("/proc/self/fd/{}", senders.as_raw_fd());
    let mut options = File::options();
    let alive = options.write(true).custom_flags(O_NONBLOCK).open(path)?;
    Ok(Send {
        id,
        socket: Arc::clone(socket),
        alive: Arc::new(alive),
    })
}

impl Send {
    fn copy(&self) -> Self {
        Self {
            id: self.id,
            socket: Arc::clone(&self.socket),
            alive: Arc::clone(&self.alive),
        }
    }
}

impl Once {
    pub fn new(socket: Arc<File>) -> Self {
        Self {
            socket,
            is_used: false,
        }
    }

    /// Use it for a message of the kernel. If nobody receives any more, there is nobody to tell.
    fn notify(mut self, id: u32, body: Vec<u8>, right: Option<Right>) {
        self.is_used = true;
        let mut message = Message {
            size: (HEADER_SIZE + body.len()) as u32,
            id,
            is_complex: right.is_some(),
            to_once: true,
            rights: [Right::Null].into_iter().chain(right).collect(),
            body,
        };
        let _ = message.send(self.socket.as_raw_fd());
    }

    fn notify_number(self, id: u32, number: u32) {
        self.notify(id, [&NDR_RECORD[..], &number.to_le_bytes()].concat(), None);
    }
}

impl Drop for Once {
    fn drop(&mut self) {
        if !self.is_used {
            Self::new(Arc::clone(&self.socket)).notify(NOTIFY_SEND_ONCE, Vec::new(), None);
        }
    }
}

// ---- Names ----

/// What a name stands for.
enum Entry {
    /// At least one of the two.
    Port {
        receive: Option<Box<Receive>>,
        send: Option<Send>,
        references: i32,
        /// Told when nobody receives any more.
        when_dead: Option<Once>,
    },
    Once(Once),
    Set {
        members: BTreeSet<u32>,
        /// The member that the last message came from. The next ones come first now.
        last: u32,
    },
    Dead(i32),
}

impl Entry {
    fn rights(&self) -> u32 {
        match self {
            Self::Port { receive, send, .. } => {
                let kinds = [
                    (receive.is_some(), RIGHT_RECEIVE),
                    (send.is_some(), RIGHT_SEND),
                ];
                (kinds.iter().filter(|(has, _)| *has))
                    .fold(0, |all, (_, kind)| all | type_bit(*kind))
            }
            Self::Once(_) => type_bit(RIGHT_SEND_ONCE),
            Self::Set { .. } => type_bit(RIGHT_PORT_SET),
            Self::Dead(_) => type_bit(RIGHT_DEAD_NAME),
        }
    }
}

/// A receive right that may be anywhere, and comes back when it is destroyed.
struct Keeper {
    receive: Receive,
    /// Hangs up when the right is gone.
    lifeline: File,
    notify: Once,
}

/// A name that other programs can look up.
struct Service {
    listener: UnixListener,
    id: Id,
    socket: Arc<File>,
    senders: Arc<File>,
}

#[derive(Default)]
struct Table {
    entries: HashMap<u32, Entry>,
    /// The names of ports by what is the same in all programs.
    names: HashMap<Id, u32>,
    last_name: u32,
    keepers: Vec<Keeper>,
    services: Vec<Service>,
    has_watcher: bool,
}

impl Table {
    fn add(&mut self, entry: Entry) -> u32 {
        loop {
            self.last_name = (self.last_name + NAME_STEP) % NAME;
            let name = NAME | self.last_name | 3;
            if !self.entries.contains_key(&name) {
                self.entries.insert(name, entry);
                return name;
            }
        }
    }

    /// The entry of a name, after a look whether its port is still there.
    fn find(&mut self, name: u32) -> Option<&mut Entry> {
        let is_dead = match self.entries.get(&name)? {
            Entry::Port {
                receive: None,
                send: Some(send),
                ..
            } => has_hung_up(&send.socket),
            Entry::Once(once) => has_hung_up(&once.socket),
            _ => false,
        };
        if is_dead {
            self.bury(name);
        }
        self.entries.get_mut(&name)
    }

    /// Rights to send to a port without a receiver become a dead name.
    fn bury(&mut self, name: u32) {
        let dead = match self.entries.remove(&name) {
            Some(Entry::Port {
                send: Some(send),
                mut references,
                when_dead,
                ..
            }) => {
                self.names.remove(&send.id);
                if let Some(once) = when_dead {
                    // The notification has a reference of its own.
                    references = (references + 1).min(MOST_REFERENCES);
                    once.notify_number(NOTIFY_DEAD_NAME, name);
                }
                references
            }
            _ => 1,
        };
        self.entries.insert(name, Entry::Dead(dead));
    }

    fn leave_sets(&mut self, name: u32) {
        for entry in self.entries.values_mut() {
            if let Entry::Set { members, .. } = entry {
                members.remove(&name);
            }
        }
    }

    /// Take the receive right out of an entry.
    fn take_receive(&mut self, name: u32) -> Option<Box<Receive>> {
        self.leave_sets(name);
        let Some(Entry::Port { receive, send, .. }) = self.entries.get_mut(&name) else {
            return None;
        };
        let taken = receive.take();
        if send.is_none() {
            self.entries.remove(&name);
            self.names.remove(&taken.as_ref()?.id);
        }
        taken
    }

    fn change_references(&mut self, name: u32, delta: i32) -> u32 {
        let Some(entry) = self.entries.get_mut(&name) else {
            return KERN_INVALID_NAME;
        };
        let references = match entry {
            Entry::Port { references, .. } | Entry::Dead(references) => references,
            _ => return KERN_INVALID_RIGHT,
        };
        if delta
            .checked_abs()
            .is_none_or(|delta| delta > MOST_REFERENCES)
        {
            return KERN_INVALID_VALUE;
        }
        // A count at its limit stays there.
        if *references == MOST_REFERENCES && delta != -MOST_REFERENCES {
            return KERN_SUCCESS;
        }
        if *references + delta < 0 {
            return KERN_INVALID_VALUE;
        }
        *references = (*references + delta).min(MOST_REFERENCES);
        if *references > 0 {
            return KERN_SUCCESS;
        }
        if let Entry::Port {
            receive: Some(_),
            send,
            when_dead,
            ..
        } = entry
        {
            (*send, *when_dead) = (None, None);
        } else if let Some(Entry::Port {
            send: Some(send), ..
        }) = self.entries.remove(&name)
        {
            self.names.remove(&send.id);
        }
        KERN_SUCCESS
    }

    /// `ipc_right_delta`.
    fn change_rights(&mut self, name: u32, right: u32, delta: i32) -> u32 {
        let Some(entry) = self.find(name) else {
            return KERN_INVALID_NAME;
        };
        if right > RIGHT_DEAD_NAME || entry.rights() & type_bit(right) == 0 {
            return KERN_INVALID_RIGHT;
        }
        match (right, delta) {
            (RIGHT_SEND | RIGHT_DEAD_NAME, _) => return self.change_references(name, delta),
            (_, 0) => return KERN_SUCCESS,
            (_, -1) => {}
            _ => return KERN_INVALID_VALUE,
        }
        if right == RIGHT_RECEIVE {
            let receive = self.take_receive(name);
            // A port that goes back to somebody lives on.
            if receive.is_some_and(|receive| receive.watchers.is_empty())
                && self.entries.contains_key(&name)
            {
                self.bury(name);
            }
        } else {
            self.entries.remove(&name);
        }
        KERN_SUCCESS
    }

    /// `ipc_right_copyin`: take, copy or make a right.
    fn take(&mut self, name: u32, kind: u32) -> Result<Right, u32> {
        let Some(entry) = self.find(name) else {
            let is_right = is_other(name) && matches!(kind, MOVE_SEND | COPY_SEND);
            return Err(match is_right {
                true => KERN_NOT_SUPPORTED,
                false if is_other(name) => KERN_INVALID_RIGHT,
                false => KERN_INVALID_NAME,
            });
        };
        let failed = |_| KERN_RESOURCE_SHORTAGE;
        match (kind, entry) {
            (
                MOVE_RECEIVE,
                Entry::Port {
                    receive: Some(_), ..
                },
            ) => {
                let receive = self.take_receive(name).expect("it is there");
                Ok(Right::Receive(receive))
            }
            (
                MOVE_SEND | COPY_SEND,
                Entry::Port {
                    send: Some(send), ..
                },
            ) => {
                let copy = send.copy();
                if kind == MOVE_SEND {
                    self.change_references(name, -1);
                }
                Ok(Right::Send(copy))
            }
            (
                MAKE_SEND,
                Entry::Port {
                    receive: Some(receive),
                    send,
                    ..
                },
            ) => match send {
                Some(send) => {
                    receive.made = receive.made.wrapping_add(1);
                    Ok(Right::Send(send.copy()))
                }
                None => receive.make_send().map(Right::Send).map_err(failed),
            },
            (
                MAKE_SEND_ONCE,
                Entry::Port {
                    receive: Some(receive),
                    ..
                },
            ) => Ok(Right::Once(Once::new(Arc::clone(&receive.socket)))),
            (MOVE_SEND_ONCE, Entry::Once(_)) => match self.entries.remove(&name) {
                Some(Entry::Once(once)) => Ok(Right::Once(once)),
                _ => Err(KERN_INVALID_RIGHT),
            },
            _ => Err(KERN_INVALID_RIGHT),
        }
    }

    /// `ipc_object_copyout`: give the program a right. Returns its name and its kind.
    fn give(&mut self, right: Right) -> (u32, u32) {
        match right {
            Right::Null => (0, 0),
            Right::Dead => (DEAD, MOVE_SEND),
            Right::Receive(new) => {
                let id = new.id;
                let known = self.names.get(&id).copied();
                if let Some(name) = known
                    && let Some(Entry::Port { receive, .. }) = self.entries.get_mut(&name)
                {
                    *receive = Some(new);
                    return (name, MOVE_RECEIVE);
                }
                let name = self.add(Entry::Port {
                    receive: Some(new),
                    send: None,
                    references: 0,
                    when_dead: None,
                });
                self.names.insert(id, name);
                (name, MOVE_RECEIVE)
            }
            Right::Send(new) => {
                let id = new.id;
                let known = self.names.get(&id).copied();
                if let Some(name) = known
                    && let Some(Entry::Port {
                        send, references, ..
                    }) = self.entries.get_mut(&name)
                {
                    *references = match send {
                        Some(_) => (*references + 1).min(MOST_REFERENCES),
                        None => 1,
                    };
                    send.get_or_insert(new);
                    return (name, MOVE_SEND);
                }
                if has_hung_up(&new.socket) {
                    return (DEAD, MOVE_SEND);
                }
                let name = self.add(Entry::Port {
                    receive: None,
                    send: Some(new),
                    references: 1,
                    when_dead: None,
                });
                self.names.insert(id, name);
                (name, MOVE_SEND)
            }
            Right::Once(mut once) => {
                if has_hung_up(&once.socket) {
                    once.is_used = true;
                    return (DEAD, MOVE_SEND_ONCE);
                }
                (self.add(Entry::Once(once)), MOVE_SEND_ONCE)
            }
        }
    }

    // ---- The calls about names ----

    fn allocate(&mut self, right: u32) -> Result<u32, u32> {
        match right {
            RIGHT_RECEIVE => {
                let receive = Receive::new().map_err(|_| KERN_RESOURCE_SHORTAGE)?;
                Ok(self.give(Right::Receive(Box::new(receive))).0)
            }
            RIGHT_PORT_SET => Ok(self.add(Entry::Set {
                members: BTreeSet::new(),
                last: 0,
            })),
            RIGHT_DEAD_NAME => Ok(self.add(Entry::Dead(1))),
            _ => Err(KERN_INVALID_VALUE),
        }
    }

    fn modify(&mut self, name: u32, right: u32, delta: i32) -> u32 {
        if right >= RIGHT_COUNT {
            return KERN_INVALID_VALUE;
        }
        if !is_valid(name) {
            return match right {
                RIGHT_SEND | RIGHT_SEND_ONCE => KERN_SUCCESS,
                _ => KERN_INVALID_NAME,
            };
        }
        if is_other(name) {
            return match right {
                RIGHT_SEND => KERN_SUCCESS,
                _ => KERN_INVALID_RIGHT,
            };
        }
        self.change_rights(name, right, delta)
    }

    fn deallocate(&mut self, name: u32) -> u32 {
        if !is_valid(name) || is_other(name) {
            return KERN_SUCCESS;
        }
        let Some(entry) = self.find(name) else {
            return KERN_INVALID_NAME;
        };
        let rights = entry.rights();
        let kinds = [RIGHT_SEND, RIGHT_SEND_ONCE, RIGHT_PORT_SET, RIGHT_DEAD_NAME];
        let right = kinds.into_iter().find(|kind| rights & type_bit(*kind) != 0);
        right.map_or(KERN_INVALID_RIGHT, |right| {
            self.change_rights(name, right, -1)
        })
    }

    fn destroy(&mut self, name: u32) -> u32 {
        if !is_valid(name) || is_other(name) {
            return KERN_SUCCESS;
        }
        if self.find(name).is_none() {
            return KERN_INVALID_NAME;
        }
        let id = match &self.entries[&name] {
            Entry::Port {
                receive: Some(receive),
                ..
            } => Some(receive.id),
            Entry::Port {
                send: Some(send), ..
            } => Some(send.id),
            _ => None,
        };
        if let Some(id) = id {
            self.names.remove(&id);
        }
        self.leave_sets(name);
        self.entries.remove(&name);
        KERN_SUCCESS
    }

    fn rights_of(&mut self, name: u32) -> Result<u32, u32> {
        match self.find(name) {
            Some(entry) => Ok(entry.rights()),
            None if name == DEAD => Ok(type_bit(RIGHT_DEAD_NAME)),
            None if is_other(name) => Ok(type_bit(RIGHT_SEND)),
            None => Err(KERN_INVALID_NAME),
        }
    }

    fn count(&mut self, name: u32, right: u32) -> Result<u32, u32> {
        if right >= RIGHT_COUNT {
            return Err(KERN_INVALID_VALUE);
        }
        if !is_valid(name) {
            return match right {
                RIGHT_SEND | RIGHT_SEND_ONCE => Ok(1),
                _ => Err(KERN_INVALID_NAME),
            };
        }
        if self.rights_of(name)? & type_bit(right) == 0 {
            return Ok(0);
        }
        Ok(match (right, self.entries.get(&name)) {
            (RIGHT_SEND, Some(Entry::Port { references, .. })) => *references as u32,
            (RIGHT_DEAD_NAME, Some(Entry::Dead(references))) => *references as u32,
            _ => 1,
        })
    }

    fn insert_right(&mut self, name: u32, source: u32, kind: u32) -> u32 {
        if !is_valid(name) || !(MOVE_RECEIVE..=MAKE_SEND_ONCE).contains(&kind) {
            return KERN_INVALID_VALUE;
        }
        if !is_valid(source) {
            return KERN_INVALID_CAPABILITY;
        }
        if is_other(source) {
            return match kind == COPY_SEND && name == source {
                true => KERN_SUCCESS,
                false => KERN_INVALID_RIGHT,
            };
        }
        let right = match self.take(source, kind) {
            Ok(right) => right,
            Err(error) => return error,
        };
        if matches!(right, Right::Once(_)) {
            // The program cannot choose names here.
            let is_used = self.entries.contains_key(&name) || is_other(name);
            return if is_used {
                KERN_NAME_EXISTS
            } else {
                KERN_RESOURCE_SHORTAGE
            };
        }
        if name != source {
            return KERN_RIGHT_EXISTS;
        }
        // It may have been the last right that the name stood for.
        let (new, _) = self.give(right);
        if new != name
            && let Some(entry) = self.entries.remove(&new)
        {
            self.names
                .values_mut()
                .filter(|known| **known == new)
                .for_each(|known| *known = name);
            self.entries.insert(name, entry);
        }
        KERN_SUCCESS
    }

    fn extract_right(&mut self, name: u32, kind: u32) -> Result<(u32, u32), u32> {
        if !(MOVE_RECEIVE..=MAKE_SEND_ONCE).contains(&kind) {
            return Err(KERN_INVALID_VALUE);
        }
        if !is_valid(name) {
            return Err(KERN_INVALID_RIGHT);
        }
        if is_other(name) {
            return match kind {
                MOVE_SEND | COPY_SEND => Ok((name, MOVE_SEND)),
                _ => Err(KERN_INVALID_RIGHT),
            };
        }
        let right = self.take(name, kind)?;
        Ok(self.give(right))
    }

    fn change_member(&mut self, name: u32, set: u32, is_new: bool) -> u32 {
        if !is_valid(name) || !is_valid(set) {
            return KERN_INVALID_RIGHT;
        }
        let rights = match (self.rights_of(name), self.rights_of(set)) {
            (Ok(port), Ok(set)) => (port, set),
            _ => return KERN_INVALID_NAME,
        };
        let Some(Entry::Set { members, .. }) = self.entries.get_mut(&set) else {
            return KERN_INVALID_RIGHT;
        };
        if rights.0 & type_bit(RIGHT_RECEIVE) == 0 {
            return KERN_INVALID_RIGHT;
        }
        match (is_new, members.contains(&name)) {
            (true, true) => KERN_ALREADY_IN_SET,
            (false, false) => KERN_NOT_IN_SET,
            (true, false) => {
                members.insert(name);
                KERN_SUCCESS
            }
            (false, true) => {
                members.remove(&name);
                KERN_SUCCESS
            }
        }
    }

    /// `mach_port_request_notification`. Returns the name of the right that was there before.
    fn request(&mut self, name: u32, id: u32, sync: u32, notify: Option<Once>) -> Result<u32, u32> {
        if !is_valid(name) {
            return Err(KERN_INVALID_ARGUMENT);
        }
        if self.find(name).is_none() {
            return Err(if is_other(name) {
                KERN_INVALID_RIGHT
            } else {
                KERN_INVALID_NAME
            });
        }
        let entry = self.entries.get_mut(&name).expect("it was found");
        let old = match (id, entry) {
            (
                NOTIFY_PORT_DESTROYED,
                Entry::Port {
                    receive: Some(receive),
                    ..
                },
            ) => {
                if sync != 0 {
                    return Err(KERN_INVALID_VALUE);
                }
                if !receive.watchers.is_empty() {
                    return Err(KERN_FAILURE);
                }
                if let Some(notify) = notify {
                    let (lifeline, watcher) = io::pipe().map_err(|_| KERN_RESOURCE_SHORTAGE)?;
                    receive
                        .watchers
                        .push(Arc::new(File::from(OwnedFd::from(watcher))));
                    let receive = receive.copy();
                    self.keepers.push(Keeper {
                        receive,
                        lifeline: File::from(OwnedFd::from(lifeline)),
                        notify,
                    });
                }
                None
            }
            (
                NOTIFY_NO_SENDERS,
                Entry::Port {
                    receive: Some(receive),
                    ..
                },
            ) => {
                let old = receive.no_senders.take();
                match notify {
                    Some(once) if sync <= receive.made && has_hung_up(&receive.senders) => {
                        once.notify_number(NOTIFY_NO_SENDERS, receive.made);
                    }
                    notify => receive.no_senders = notify,
                }
                old
            }
            (NOTIFY_PORT_DESTROYED | NOTIFY_NO_SENDERS, _) => return Err(KERN_INVALID_RIGHT),
            (
                NOTIFY_DEAD_NAME,
                Entry::Port {
                    send: Some(_),
                    when_dead,
                    ..
                },
            ) => std::mem::replace(when_dead, notify),
            (NOTIFY_DEAD_NAME, _) => return Err(KERN_INVALID_ARGUMENT),
            (NOTIFY_SEND_POSSIBLE, _) => return Err(KERN_NOT_SUPPORTED),
            _ => return Err(KERN_INVALID_VALUE),
        };
        Ok(old.map_or(0, |once| self.give(Right::Once(once)).0))
    }

    // ---- What happens by itself ----

    /// What to look at for it.
    fn watched_files(&self) -> Vec<(RawFd, i16)> {
        let entries = self.entries.values().filter_map(|entry| match entry {
            Entry::Port {
                receive: Some(receive),
                ..
            } => (receive.no_senders.as_ref()).map(|_| (receive.senders.as_raw_fd(), 0)),
            Entry::Port {
                send: Some(send),
                when_dead: Some(_),
                ..
            } => Some((send.socket.as_raw_fd(), 0)),
            _ => None,
        });
        let keepers = (self.keepers.iter()).map(|keeper| (keeper.lifeline.as_raw_fd(), 0));
        let services = self.services.iter().flat_map(|service| {
            [
                (service.listener.as_raw_fd(), POLLIN),
                (service.socket.as_raw_fd(), 0),
            ]
        });
        entries.chain(keepers).chain(services).collect()
    }

    /// Do what is due.
    fn look(&mut self) {
        let mut dead = Vec::new();
        for (name, entry) in &mut self.entries {
            match entry {
                Entry::Port {
                    receive: Some(receive),
                    ..
                } => {
                    if receive.no_senders.is_some()
                        && has_hung_up(&receive.senders)
                        && let Some(once) = receive.no_senders.take()
                    {
                        once.notify_number(NOTIFY_NO_SENDERS, receive.made);
                    }
                }
                Entry::Port {
                    send: Some(send),
                    when_dead: Some(_),
                    ..
                } if has_hung_up(&send.socket) => dead.push(*name),
                _ => {}
            }
        }
        dead.into_iter().for_each(|name| self.bury(name));
        let is_gone = |keeper: &mut Keeper| has_hung_up(&keeper.lifeline);
        for keeper in self.keepers.extract_if(.., is_gone) {
            // A body with one descriptor, and the name in it comes with the right.
            let mut body = vec![1, 0, 0, 0];
            body.extend([0; 10]);
            body.extend([MOVE_RECEIVE as u8, PORT_DESCRIPTOR]);
            let right = Right::Receive(Box::new(keeper.receive));
            keeper
                .notify
                .notify(NOTIFY_PORT_DESTROYED, body, Some(right));
        }
        self.services
            .retain(|service| !has_hung_up(&service.socket));
        for service in &self.services {
            while let Ok((stream, _)) = service.listener.accept() {
                if peer_user(&stream) == Some(own_user())
                    && let Ok(send) = new_send(service.id, &service.socket, &service.senders)
                {
                    let mut message = Message {
                        size: HEADER_SIZE as u32,
                        rights: vec![Right::Send(send)],
                        ..Message::default()
                    };
                    let _ = message.send(stream.as_raw_fd());
                    if let Some(name) = self.names.get(&service.id)
                        && let Some(Entry::Port {
                            receive: Some(receive),
                            ..
                        }) = self.entries.get_mut(name)
                    {
                        receive.made = receive.made.wrapping_add(1);
                    }
                }
            }
        }
    }

    /// In a forked child: close what is the parent's. Other threads there may use the files, so
    /// they have other owners, but none that is in the child.
    fn abandon(&mut self) {
        let mut fds = HashSet::new();
        let table = std::mem::take(self);
        let mut end = |once: Option<Once>| {
            if let Some(mut once) = once {
                once.is_used = true;
                fds.insert(once.socket.as_raw_fd());
                std::mem::forget(once);
            }
        };
        let mut receives = Vec::new();
        let mut others = Vec::new();
        for entry in table.entries.into_values() {
            match entry {
                Entry::Port {
                    receive,
                    send,
                    when_dead,
                    ..
                } => {
                    end(when_dead);
                    receives.extend(receive.map(|receive| *receive));
                    others.extend(send.into_iter().flat_map(|send| [send.socket, send.alive]));
                }
                Entry::Once(once) => end(Some(once)),
                _ => {}
            }
        }
        for keeper in table.keepers {
            end(Some(keeper.notify));
            receives.push(keeper.receive);
        }
        for mut receive in receives {
            end(receive.no_senders.take());
            others.extend([receive.end, receive.socket, receive.senders]);
            others.extend(receive.watchers);
        }
        for service in table.services {
            others.extend([service.socket, service.senders]);
        }
        for file in others {
            fds.insert(file.as_raw_fd());
            std::mem::forget(file);
        }
        for fd in fds {
            // SAFETY: nobody in the child has the file any more.
            unsafe { close(fd) };
        }
    }
}

// ---- The calls ----

struct Shared {
    table: Mutex<Table>,
    /// Held to look at a message and take it, so that no other thread takes it in between.
    receiving: Mutex<()>,
    /// Becomes readable when a thread that waits for messages has to look at the names again. Who waits
    /// makes one, and a change takes it away.
    changed: Mutex<Option<Arc<File>>>,
    /// Wakes the watcher.
    wake: File,
}

pub struct Ports {
    shared: Arc<Shared>,
}

/// All locks of the ports, for a fork.
pub struct PortsHeld<'a> {
    ports: &'a Ports,
    _receiving: MutexGuard<'a, ()>,
    table: MutexGuard<'a, Table>,
    changed: MutexGuard<'a, Option<Arc<File>>>,
}

impl PortsHeld<'_> {
    /// In a forked child, which starts without ports (xnu's ipc_task_init).
    pub fn forget(&mut self) {
        self.table.abandon();
        let _ = renew_event(&self.ports.shared.wake);
        *self.changed = None;
    }
}

/// What a descriptor of a message has in it. The kind is always at the same place.
struct Descriptor {
    at: usize,
    kind: u8,
}

/// The descriptors at the start of a body, or `None` if they do not fit in it.
fn descriptors(body: &[u8]) -> Option<Vec<Descriptor>> {
    let count = number_at(body, 0)?;
    let mut at = 4;
    let mut all = Vec::new();
    for _ in 0..count {
        let kind = *body.get(at + 11)?;
        let size = if kind == PORT_DESCRIPTOR { 12 } else { 16 };
        body.get(at..at + size)?;
        all.push(Descriptor { at, kind });
        at += size;
    }
    Some(all)
}

fn number_at(bytes: &[u8], at: usize) -> Option<u32> {
    let bytes = bytes.get(at..at + 4)?.try_into().ok()?;
    Some(u32::from_le_bytes(bytes))
}
fn address_at(bytes: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(bytes[at..at + 8].try_into().expect("eight bytes"))
}
fn put(bytes: &mut [u8], at: usize, value: u32) {
    bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
}

/// The size of the trailer that a program asks for (REQUESTED_TRAILER_SIZE).
fn trailer_size(option: u32) -> usize {
    match option >> 24 & 0xf {
        0 => 8,
        1 => 12,
        2 => 20,
        3 => 52,
        4 => 60,
        _ => 68,
    }
}

fn trailer(option: u32, sequence: u32, sender: Sender) -> Vec<u8> {
    let Sender {
        process,
        user,
        group,
    } = sender;
    // The kind and the size, the number in the queue, a security token, and an audit token:
    // the audit user, the effective and real ones, the process, its session and its version.
    let numbers = [0, trailer_size(option) as u32, sequence, user, group];
    let audit = [user, user, group, user, group, process, 0, 0];
    let mut bytes: Vec<u8> = (numbers.iter().chain(&audit))
        .flat_map(|n| n.to_le_bytes())
        .collect();
    bytes.resize(trailer_size(option), 0);
    bytes
}

/// How a wait ended early.
enum Early {
    TimedOut,
    Interrupted,
}

/// Wait for one of the files. `limit` is what is left.
fn wait(guest: &Guest, fds: &mut [PollFd], limit: Option<Duration>) -> Result<(), Early> {
    match guest.poll(fds, limit) {
        Ok(Polled::Done) if fds.iter().all(|fd| fd.revents == 0) => Err(Early::TimedOut),
        Ok(Polled::Done) | Err(_) => Ok(()),
        Ok(Polled::Ended | Polled::Interrupted) => Err(Early::Interrupted),
    }
}

impl Ports {
    pub fn new() -> io::Result<Self> {
        Ok(Self {
            shared: Arc::new(Shared {
                table: Mutex::default(),
                receiving: Mutex::default(),
                changed: Mutex::default(),
                wake: new_event()?,
            }),
        })
    }

    pub fn hold(&self) -> PortsHeld<'_> {
        PortsHeld {
            ports: self,
            _receiving: lock(&self.shared.receiving),
            table: lock(&self.shared.table),
            changed: lock(&self.shared.changed),
        }
    }

    fn table(&self) -> MutexGuard<'_, Table> {
        lock(&self.shared.table)
    }

    /// Threads that wait for messages must look at the names again.
    fn note_change(&self) {
        if let Some(event) = lock(&self.shared.changed).take() {
            let _ = io::Write::write(&mut &*event, &1u64.to_ne_bytes());
        }
    }

    /// Something in the table needs the watcher, a thread that looks at files.
    fn watch(&self, table: &mut Table) {
        let _ = io::Write::write(&mut &self.shared.wake, &1u64.to_ne_bytes());
        if table.has_watcher {
            return;
        }
        let shared = Arc::clone(&self.shared);
        // The program's signals are for its own threads.
        let _blocked = block_host_signals();
        let thread = thread::Builder::new().name("ports".into());
        table.has_watcher = thread.spawn(watched(move || shared.keep_looking())).is_ok();
    }

    /// The files of a port or a set, from which messages come, with the names of the ports.
    pub fn ends(&self, name: u32) -> Option<Vec<(u32, Arc<File>)>> {
        let mut table = self.table();
        let names = match table.find(name)? {
            Entry::Port {
                receive: Some(_), ..
            } => vec![name],
            Entry::Set { members, last } => {
                let (before, after) = members
                    .iter()
                    .partition::<Vec<u32>, _>(|name| *name <= last);
                [after, before].concat()
            }
            _ => return None,
        };
        let end = |name: u32| match table.entries.get(&name) {
            Some(Entry::Port {
                receive: Some(receive),
                ..
            }) => Some((name, Arc::clone(&receive.end))),
            _ => None,
        };
        Some(names.into_iter().filter_map(end).collect())
    }

    pub fn is_name(&self, name: u32) -> bool {
        self.table().rights_of(name).is_ok()
    }

    /// An event for a change of what `ends` gives.
    pub fn changed(&self) -> io::Result<Arc<File>> {
        let mut changed = lock(&self.shared.changed);
        if let Some(event) = &*changed {
            return Ok(Arc::clone(event));
        }
        let event = Arc::new(new_event()?);
        Ok(Arc::clone(changed.insert(event)))
    }

    /// The traps and calls that are about ports. `None` for other numbers.
    pub fn trap(&self, guest: &Guest, syscalls: &Mutex<SyscallTable>, number: i64) -> Option<u32> {
        const TASK_SELF: u32 = 0x203; // mach_task_self_ in Port.c
        let x = |register| guest.x(register) as u32;
        let store = |address: u32, result: Result<u32, u32>| match result {
            Ok(value) if guest.write(guest.x(address), &value.to_le_bytes()) => KERN_SUCCESS,
            Ok(_) => KERN_INVALID_ADDRESS,
            Err(error) => error,
        };
        match number {
            -28 => return Some(TASK_SELF),
            // mach_reply_port, which gives no error.
            -26 => return Some(self.table().allocate(RIGHT_RECEIVE).unwrap_or(0)),
            -31 => return Some(self.message(guest, syscalls)),
            _ => {}
        }
        let is_known =
            matches!(number, -25..=-16 | -77 | -76 | 1..=5) && !matches!(number, -17 | -25 | -24);
        if !is_known {
            return None;
        }
        // Only this program's own ports can be reached.
        if x(0) != TASK_SELF {
            return Some(MACH_SEND_INVALID_DEST);
        }
        let result = match number {
            -16 => store(2, self.table().allocate(x(1))),
            -18 => self.table().deallocate(x(1)),
            -19 => self.table().modify(x(1), x(2), x(3) as i32),
            -20 => {
                // To another set, or out of all.
                let mut table = self.table();
                match (table.rights_of(x(1)), x(2)) {
                    (Err(error), _) => error,
                    (Ok(_), 0) => {
                        table.leave_sets(x(1));
                        KERN_SUCCESS
                    }
                    (Ok(_), set) if table.rights_of(set) != Ok(type_bit(RIGHT_PORT_SET)) => {
                        KERN_INVALID_RIGHT
                    }
                    (Ok(_), set) => {
                        table.leave_sets(x(1));
                        table.change_member(x(1), set, true)
                    }
                }
            }
            -21 => self.table().insert_right(x(1), x(2), x(3)),
            -22 | -23 => self.table().change_member(x(1), x(2), number == -22),
            -76 => store(2, self.table().rights_of(x(1))),
            -77 => store(6, self.request(x(1), x(2), x(3), x(4), x(5))),
            1 => self.table().destroy(x(1)),
            2 => store(3, self.table().count(x(1), x(2))),
            3 => {
                let result = self.table().extract_right(x(1), x(2));
                let kind = store(4, result.map(|(_, kind)| kind));
                if kind == KERN_SUCCESS {
                    store(3, result.map(|(name, _)| name))
                } else {
                    kind
                }
            }
            4 | 5 => {
                let mut name = vec![0; (x(2) as usize).min(BOOTSTRAP_MAX_NAME_LEN)];
                if !guest.read(guest.x(1), &mut name) {
                    return Some(KERN_INVALID_ADDRESS);
                }
                store(
                    3,
                    if number == 4 {
                        self.check_in(&name)
                    } else {
                        self.look_up(&name)
                    },
                )
            }
            _ => return None,
        };
        if result == KERN_SUCCESS && matches!(number, -23..=-18 | 1 | 3) {
            self.note_change();
        }
        Some(result)
    }

    fn request(&self, name: u32, id: u32, sync: u32, notify: u32, kind: u32) -> Result<u32, u32> {
        let mut table = self.table();
        let once = match notify {
            0 => None,
            DEAD => return Err(KERN_INVALID_CAPABILITY),
            _ => match table.take(notify, kind)? {
                Right::Once(once) => Some(once),
                _ => return Err(KERN_INVALID_CAPABILITY),
            },
        };
        let result = table.request(name, id, sync, once);
        if result.is_ok() {
            self.watch(&mut table);
        }
        result
    }

    // ---- Names for other programs ----

    /// `bootstrap_check_in`: a new port that others find by a name. launchd does this on macOS. Here
    /// the name is the address of a socket, which ends with the port.
    fn check_in(&self, name: &[u8]) -> Result<u32, u32> {
        let address = service_address(name).ok_or(BOOTSTRAP_NOT_PRIVILEGED)?;
        let listener = UnixListener::bind_addr(&address).map_err(|error| match error.kind() {
            io::ErrorKind::AddrInUse => BOOTSTRAP_SERVICE_ACTIVE,
            _ => BOOTSTRAP_NOT_PRIVILEGED,
        })?;
        listener
            .set_nonblocking(true)
            .map_err(|_| KERN_RESOURCE_SHORTAGE)?;
        let receive = Receive::new().map_err(|_| KERN_RESOURCE_SHORTAGE)?;
        let mut table = self.table();
        table.services.push(Service {
            listener,
            id: receive.id,
            socket: Arc::clone(&receive.socket),
            senders: Arc::clone(&receive.senders),
        });
        let (name, _) = table.give(Right::Receive(Box::new(receive)));
        self.watch(&mut table);
        Ok(name)
    }

    /// `bootstrap_look_up`: a send right for the port with this name.
    fn look_up(&self, name: &[u8]) -> Result<u32, u32> {
        const LONGEST: c_int = 5000; // milliseconds, for a program that is busy
        let address = service_address(name).ok_or(BOOTSTRAP_UNKNOWN_SERVICE)?;
        let stream = UnixStream::connect_addr(&address).map_err(|_| BOOTSTRAP_UNKNOWN_SERVICE)?;
        if peer_user(&stream) != Some(own_user()) {
            return Err(BOOTSTRAP_NOT_PRIVILEGED);
        }
        poll_host(&mut [PollFd::new(stream.as_raw_fd(), POLLIN)], LONGEST);
        match Message::receive(stream.as_raw_fd()) {
            Ok(Some((mut message, _))) => match message.rights.pop() {
                Some(right @ Right::Send(_)) => Ok(self.table().give(right).0),
                _ => Err(BOOTSTRAP_UNKNOWN_SERVICE),
            },
            _ => Err(BOOTSTRAP_UNKNOWN_SERVICE),
        }
    }

    // ---- Messages ----

    /// `mach_msg_trap(message, option, send size, receive size, receive name, timeout, ...)`.
    fn message(&self, guest: &Guest, syscalls: &Mutex<SyscallTable>) -> u32 {
        let option = guest.x(1) as u32;
        let time = Duration::from_millis(guest.x(5) as u32 as u64);
        if option & MACH_SEND_MSG != 0 {
            let limit = (option & MACH_SEND_TIMEOUT != 0).then_some(time);
            if let Err(error) = self.send(guest, syscalls, limit) {
                return error;
            }
        }
        if option & MACH_RCV_MSG != 0 {
            let limit = (option & MACH_RCV_TIMEOUT != 0).then_some(time);
            if let Err(error) = self.receive(guest, syscalls, limit) {
                return error;
            }
        }
        KERN_SUCCESS
    }

    fn send(
        &self,
        guest: &Guest,
        syscalls: &Mutex<SyscallTable>,
        limit: Option<Duration>,
    ) -> Result<(), u32> {
        let (address, size) = (guest.x(0), guest.x(2) as u32);
        if (size as usize) < HEADER_SIZE || size % 4 != 0 {
            return Err(MACH_SEND_MSG_TOO_SMALL);
        }
        if u64::from(size) > LARGEST_MESSAGE {
            return Err(MACH_SEND_TOO_LARGE);
        }
        let mut bytes = vec![0; size as usize];
        if !guest.read(address, &mut bytes) {
            return Err(MACH_SEND_INVALID_DATA);
        }
        let number = |at| number_at(&bytes, at).expect("a header");
        let (bits, remote, local, id) = (number(0), number(8), number(12), number(20));
        let (remote_kind, mut local_kind) = (bits & 0x1f, bits >> 8 & 0x1f);
        let is_send = |kind| (MOVE_SEND..=MAKE_SEND_ONCE).contains(&kind);
        if bits & !MACH_MSGH_BITS_USER != 0
            || !is_send(remote_kind)
            || (local_kind == 0 && local != 0)
            || (local_kind != 0 && !is_send(local_kind))
        {
            return Err(MACH_SEND_INVALID_HEADER);
        }
        let mut body = bytes.split_off(HEADER_SIZE);
        let found = match bits & MACH_MSGH_BITS_COMPLEX {
            0 => Vec::new(),
            _ => descriptors(&body).ok_or(MACH_SEND_MSG_TOO_SMALL)?,
        };

        let mut table = self.table();
        let dest = (table.take(remote, remote_kind)).map_err(|_| MACH_SEND_INVALID_DEST)?;
        let reply = if is_valid(local) {
            match table.take(local, local_kind) {
                Ok(right) => right,
                Err(_) => {
                    table.give(dest);
                    return Err(MACH_SEND_INVALID_REPLY);
                }
            }
        } else {
            local_kind = 0;
            if local == DEAD {
                Right::Dead
            } else {
                Right::Null
            }
        };
        let _ = local_kind;
        // From here on the rights belong to the message. As in xnu, they are lost with a bad one.
        let mut message = Message {
            size,
            id,
            is_complex: bits & MACH_MSGH_BITS_COMPLEX != 0,
            to_once: matches!(dest, Right::Once(_)),
            rights: vec![reply],
            body: Vec::new(),
        };
        let mut memory = Vec::new();
        let mut frees = Vec::new();
        for Descriptor { at, kind } in &found {
            let at = *at;
            match *kind {
                PORT_DESCRIPTOR => {
                    let (name, how) = (number_at(&body, at).unwrap_or(0), body[at + 10].into());
                    message
                        .rights
                        .push(take_for_message(&mut table, name, how)?);
                    body[at..at + 10].fill(0);
                    body[at + 10] = moved(how) as u8;
                }
                MEMORY_DESCRIPTOR | VOLATILE_MEMORY_DESCRIPTOR | PORTS_DESCRIPTOR => {
                    let start = address_at(&body, at);
                    let is_ports = *kind == PORTS_DESCRIPTOR;
                    let count = u64::from(number_at(&body, at + 12).unwrap_or(0));
                    let length = count * if is_ports { 4 } else { 1 };
                    if memory.len() as u64 + length > LARGEST_MESSAGE {
                        return Err(MACH_SEND_NO_BUFFER);
                    }
                    let mut content = vec![0; length as usize];
                    if !guest.read(start, &mut content) {
                        return Err(MACH_SEND_INVALID_MEMORY);
                    }
                    if body[at + 8] != 0 && length > 0 {
                        frees.push((start, length));
                    }
                    if is_ports {
                        let how = body[at + 10].into();
                        for name in content.chunks_exact(4) {
                            let name = number_at(name, 0).unwrap_or(0);
                            message
                                .rights
                                .push(take_for_message(&mut table, name, how)?);
                        }
                        body[at + 10] = moved(how) as u8;
                    } else {
                        memory.extend(content);
                    }
                    body[at..at + 8].fill(0);
                }
                _ => return Err(MACH_SEND_INVALID_TYPE),
            }
        }
        drop(table);
        if message
            .rights
            .iter()
            .any(|right| matches!(right, Right::Receive(_)))
        {
            self.note_change();
        }
        if message.rights.iter().map(Right::file_count).sum::<usize>() >= MOST_FILES {
            return Err(MACH_SEND_NO_BUFFER);
        }
        body.extend(memory);
        message.body = body;

        let socket = match &dest {
            Right::Send(send) => Arc::clone(&send.socket),
            Right::Once(once) => Arc::clone(&once.socket),
            _ => return Err(MACH_SEND_INVALID_DEST),
        };
        let result = loop {
            match message.send(socket.as_raw_fd()) {
                Ok(()) => break Ok(()),
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {}
                // Nobody receives any more. Then xnu loses the message without an error too.
                Err(error) if matches!(error.raw_os_error(), Some(EPIPE | ECONNRESET)) => {
                    break Ok(());
                }
                // Too many files are on their way, or there is no memory.
                Err(_) => break Err(MACH_SEND_NO_BUFFER),
            }
            let mut fds = [PollFd::new(socket.as_raw_fd(), POLLOUT)];
            match wait(guest, &mut fds, limit) {
                Ok(()) => {}
                Err(Early::TimedOut) => break Err(MACH_SEND_TIMED_OUT),
                Err(Early::Interrupted) => break Err(MACH_SEND_INTERRUPTED),
            }
        };
        if let Err(error) = result {
            self.put_back(guest, address, bits, dest, message, &found);
            return Err(error);
        }
        if let Right::Once(mut once) = dest {
            once.is_used = true;
        }
        for (start, length) in frees {
            let first = start & !(PAGE_SIZE - 1);
            let _ = lock(syscalls).unmap(guest, first, start + length - first);
        }
        Ok(())
    }

    /// A message that was not sent goes back to the program, with the names that its rights have now
    /// (xnu's ipc_kmsg_copyout_pseudo). Memory stayed where it was.
    fn put_back(
        &self,
        guest: &Guest,
        address: u64,
        bits: u32,
        dest: Right,
        message: Message,
        found: &[Descriptor],
    ) {
        let mut table = self.table();
        let (remote, remote_kind) = table.give(dest);
        let mut rights = message.rights.into_iter();
        let (local, local_kind) = table.give(rights.next().unwrap_or(Right::Null));
        let bits = bits & !0x1f1f | remote_kind | local_kind << 8;
        let names = found
            .iter()
            .filter(|descriptor| descriptor.kind == PORT_DESCRIPTOR)
            .filter_map(|descriptor| Some((descriptor.at, table.give(rights.next()?))))
            .collect::<Vec<_>>();
        drop(table);
        guest.write(address, &bits.to_le_bytes());
        guest.write(
            address + 8,
            &[remote.to_le_bytes(), local.to_le_bytes()].concat(),
        );
        for (at, (name, kind)) in names {
            let at = address + (HEADER_SIZE + at) as u64;
            guest.write(at, &name.to_le_bytes());
            guest.write(at + 10, &[kind as u8]);
        }
    }

    fn receive(
        &self,
        guest: &Guest,
        syscalls: &Mutex<SyscallTable>,
        limit: Option<Duration>,
    ) -> Result<(), u32> {
        let (address, option) = (guest.x(0), guest.x(1) as u32);
        let (room, name) = (guest.x(3) as u32 as usize, guest.x(4) as u32);
        let deadline = limit.map(|limit| std::time::Instant::now() + limit);
        let mut was_there = false;
        loop {
            // Before the look at the names, so that no change after it is missed.
            let changed = self.changed().map_err(|_| MACH_RCV_INVALID_DATA)?;
            let Some(ends) = self.ends(name) else {
                return Err(match was_there {
                    true => MACH_RCV_PORT_DIED,
                    false => MACH_RCV_INVALID_NAME,
                });
            };
            was_there = true;
            for (port, end) in &ends {
                let receiving = lock(&self.shared.receiving);
                let Ok(size) = Message::next_size(end.as_raw_fd()) else {
                    continue;
                };
                if size as usize + trailer_size(option) > room {
                    if option & MACH_RCV_LARGE == 0 {
                        let _ = Message::receive(end.as_raw_fd());
                        return Err(MACH_RCV_TOO_LARGE);
                    }
                    guest.write(address + 4, &size.to_le_bytes());
                    if option & MACH_RCV_LARGE_IDENTITY != 0 {
                        guest.write(address + 12, &port.to_le_bytes());
                    }
                    return Err(MACH_RCV_TOO_LARGE);
                }
                let Ok(Some((message, sender))) = Message::receive(end.as_raw_fd()) else {
                    continue;
                };
                drop(receiving);
                return self.deliver(guest, syscalls, name, *port, message, sender);
            }
            let rest = deadline.map(|end| end.saturating_duration_since(std::time::Instant::now()));
            let mut fds: Vec<_> = (ends.iter().map(|(_, end)| end.as_raw_fd()))
                .chain([changed.as_raw_fd()])
                .map(|fd| PollFd::new(fd, POLLIN))
                .collect();
            match wait(guest, &mut fds, rest) {
                Ok(()) => {}
                Err(Early::TimedOut) => return Err(MACH_RCV_TIMED_OUT),
                Err(Early::Interrupted) => return Err(MACH_RCV_INTERRUPTED),
            }
        }
    }

    /// Put a message into the program's buffer, which is large enough.
    fn deliver(
        &self,
        guest: &Guest,
        syscalls: &Mutex<SyscallTable>,
        source: u32,
        port: u32,
        message: Message,
        sender: Sender,
    ) -> Result<(), u32> {
        let (address, option) = (guest.x(0), guest.x(1) as u32);
        let length = message.size as usize - HEADER_SIZE;
        let mut body = message.body;
        let memory = body.split_off(length);
        let found = match message.is_complex {
            true => descriptors(&body).ok_or(MACH_RCV_BODY_ERROR)?,
            false => Vec::new(),
        };
        let mut table = self.table();
        if let Some(Entry::Set { last, .. }) = table.entries.get_mut(&source) {
            *last = port;
        }
        let mut sequence = 0;
        if let Some(Entry::Port {
            receive: Some(receive),
            ..
        }) = table.entries.get_mut(&port)
        {
            sequence = receive.sequence;
            receive.sequence = sequence.wrapping_add(1);
        }
        let names: Vec<_> = (message.rights.into_iter())
            .map(|right| table.give(right))
            .collect();
        drop(table);
        let mut names = names.into_iter();
        let (reply, reply_kind) = names.next().unwrap_or_default();

        let mut memory = &memory[..];
        let mut is_whole = true;
        for Descriptor { at, kind } in found {
            if kind == PORT_DESCRIPTOR {
                let (name, how) = names.next().unwrap_or_default();
                put(&mut body, at, name);
                if name != 0 {
                    body[at + 10] = how as u8;
                }
                continue;
            }
            let count = number_at(&body, at + 12).unwrap_or(0) as usize;
            let content = if kind == PORTS_DESCRIPTOR {
                let names = names.by_ref().take(count);
                names.flat_map(|(name, _)| name.to_le_bytes()).collect()
            } else {
                let (content, rest) = memory.split_at(count.min(memory.len()));
                memory = rest;
                content.to_vec()
            };
            let place = match content.is_empty() {
                true => Some(0),
                false => lock(syscalls).allocate(guest, content.len() as u64),
            };
            let place = place.filter(|place| guest.write(*place, &content));
            is_whole &= place.is_some();
            body[at..at + 8].copy_from_slice(&place.unwrap_or(0).to_le_bytes());
            body[at + 8] = 1; // the program frees it
            body[at + 9] = ALLOCATED;
        }

        let local_kind = if message.to_once {
            MOVE_SEND_ONCE
        } else {
            MOVE_SEND
        };
        let complex = if message.is_complex {
            MACH_MSGH_BITS_COMPLEX
        } else {
            0
        };
        let header = [
            reply_kind | local_kind << 8 | complex,
            message.size,
            reply,
            port,
            0,
            message.id,
        ];
        let mut bytes: Vec<u8> = header
            .iter()
            .flat_map(|number| number.to_le_bytes())
            .collect();
        bytes.extend(body);
        bytes.resize(bytes.len().next_multiple_of(4), 0);
        bytes.extend(trailer(option, sequence, sender));
        if !guest.write(address, &bytes) {
            return Err(MACH_RCV_INVALID_DATA);
        }
        if is_whole {
            Ok(())
        } else {
            Err(MACH_RCV_BODY_ERROR)
        }
    }
}

/// The kind that a right has after it was taken.
fn moved(kind: u32) -> u32 {
    match kind {
        MOVE_RECEIVE => MOVE_RECEIVE,
        MOVE_SEND_ONCE | MAKE_SEND_ONCE => MOVE_SEND_ONCE,
        _ => MOVE_SEND,
    }
}

fn take_for_message(table: &mut Table, name: u32, kind: u32) -> Result<Right, u32> {
    if !(MOVE_RECEIVE..=MAKE_SEND_ONCE).contains(&kind) {
        return Err(MACH_SEND_INVALID_TYPE);
    }
    match name {
        0 => return Ok(Right::Null),
        DEAD => return Ok(Right::Dead),
        _ => {}
    }
    // As in xnu, rights whose port is gone may go along.
    if let (Some(Entry::Dead(_)), MOVE_SEND | MOVE_SEND_ONCE | COPY_SEND) = (table.find(name), kind)
    {
        if kind != COPY_SEND {
            table.change_references(name, -1);
        }
        return Ok(Right::Dead);
    }
    table.take(name, kind).map_err(|_| MACH_SEND_INVALID_RIGHT)
}

impl Shared {
    /// The watcher's work, until the process ends.
    fn keep_looking(&self) {
        loop {
            let mut fds: Vec<_> = (lock(&self.table).watched_files().into_iter())
                .chain([(self.wake.as_raw_fd(), POLLIN)])
                .map(|(fd, events)| PollFd::new(fd, events))
                .collect();
            // A file that closes meanwhile only makes this look too often.
            poll_host(&mut fds, -1);
            let _ = io::Read::read(&mut &self.wake, &mut [0; 8]);
            lock(&self.table).look();
        }
    }
}

const BOOTSTRAP_MAX_NAME_LEN: usize = 128; // servers/bootstrap.h

/// A socket's address in the kernel's own list of names, not in a folder. Only programs
/// in the same network namespace see it, and only the same user is answered.
fn service_address(name: &[u8]) -> Option<SocketAddr> {
    const LONGEST: usize = 107;
    let name = name
        .split(|byte| *byte == 0)
        .next()
        .filter(|name| !name.is_empty())?;
    let mut full = format!("idunn/{}/", own_user()).into_bytes();
    full.extend(name);
    if full.len() > LONGEST {
        // FNV-1a of all of it, so that long names with the same start differ.
        let hash = full.iter().fold(0xcbf2_9ce4_8422_2325u64, |hash, byte| {
            (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3)
        });
        full.truncate(LONGEST - 17);
        full.extend(format!("/{hash:016x}").into_bytes());
    }
    SocketAddr::from_abstract_name(full).ok()
}

fn own_user() -> u32 {
    // SAFETY: the call takes nothing.
    unsafe { getuid() }
}

fn peer_user(stream: &UnixStream) -> Option<u32> {
    let mut sender = Sender::default();
    let mut size = size_of::<Sender>() as u32;
    let value = (&raw mut sender).cast();
    // SAFETY: the value has this size, which is that of `struct ucred`.
    let result = unsafe {
        getsockopt(
            stream.as_raw_fd(),
            SOL_SOCKET,
            SO_PEERCRED,
            value,
            &mut size,
        )
    };
    (result == 0).then_some(sender.user)
}

const PAGE_SIZE: u64 = 0x4000;
const AF_UNIX: c_int = 1;
/// SOCK_SEQPACKET with SOCK_CLOEXEC.
const SEQPACKET: c_int = 5 | 0o2000000;
const SOL_SOCKET: c_int = 1;
const SO_PASSCRED: c_int = 16;
const SO_PEERCRED: c_int = 17;
const O_NONBLOCK: c_int = 0o4000;
const EPIPE: c_int = 32;
const ECONNRESET: c_int = 104;

unsafe extern "C" {
    fn socketpair(domain: c_int, kind: c_int, protocol: c_int, pair: *mut c_int) -> c_int;
    fn setsockopt(fd: c_int, level: c_int, name: c_int, value: *const c_void, size: u32) -> c_int;
    fn getsockopt(
        fd: c_int,
        level: c_int,
        name: c_int,
        value: *mut c_void,
        size: *mut u32,
    ) -> c_int;
    fn getrandom(target: *mut c_void, size: usize, flags: u32) -> isize;
    fn getuid() -> u32;
    fn close(fd: c_int) -> c_int;
}
