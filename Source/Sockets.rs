//! Sockets, on the sockets of the host.
//!
//! The host's socket keeps what a program sets, such as O_NONBLOCK and the limits
//! for waiting, because processes can share it. A call here never waits in the
//! host, but in [`Guest::poll`], which signals and the end of the process
//! interrupt.
//!
//! Sources: xnu `bsd/kern/uipc_syscalls.c`, `uipc_socket.c`, `uipc_usrreq.c` and
//! `sys_socket.c`, and the numbers of `bsd/sys/socket.h`, `bsd/sys/un.h`,
//! `bsd/netinet/in.h`, `bsd/netinet/tcp.h` and `bsd/netinet6/in6.h`. Linux's are
//! from its `asm-generic/socket.h`, `linux/in.h`, `linux/in6.h` and `linux/tcp.h`.

use std::collections::HashMap;
use std::ffi::{c_int, c_void};
use std::fs::File;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::fs::MetadataExt;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, RwLock, RwLockReadGuard};
use std::time::Duration;

use super::file_calls::{fd_argument, host_result, read_guest, write_guest};
use super::processes::copy_for_exec;
use super::{
    DarwinStat, EAGAIN, EBADF, EFAULT, EINTR, EINVAL, EMFILE, ENAMETOOLONG, ENOENT, EPIPE, GuestFd,
    IO_CHUNK, S_IFSOCK, StatTime, SyscallResult, SyscallTable, is_nonblocking, map_io_error,
    pipe_available_bytes, poll_now,
};
use crate::machine::{Guest, POLLIN, POLLOUT, PollFd, Polled, lock};
use crate::signals::{ERESTART, SIGPIPE};

pub const DARWIN_RECVMSG: u64 = 27;
pub const DARWIN_SENDMSG: u64 = 28;
pub const DARWIN_RECVFROM: u64 = 29;
pub const DARWIN_ACCEPT: u64 = 30;
pub const DARWIN_GETPEERNAME: u64 = 31;
pub const DARWIN_GETSOCKNAME: u64 = 32;
pub const DARWIN_SOCKET: u64 = 97;
pub const DARWIN_CONNECT: u64 = 98;
pub const DARWIN_BIND: u64 = 104;
pub const DARWIN_SETSOCKOPT: u64 = 105;
pub const DARWIN_LISTEN: u64 = 106;
pub const DARWIN_GETSOCKOPT: u64 = 118;
pub const DARWIN_SENDTO: u64 = 133;
pub const DARWIN_SHUTDOWN: u64 = 134;
pub const DARWIN_SOCKETPAIR: u64 = 135;

const EDOM: i32 = 33;
const ENOTSOCK: i32 = 38;
const EMSGSIZE: i32 = 40;
const EPROTOTYPE: i32 = 41;
const ENOPROTOOPT: i32 = 42;
const EPROTONOSUPPORT: i32 = 43;
const EAFNOSUPPORT: i32 = 47;
const ENOBUFS: i32 = 55;
const EISCONN: i32 = 56;
const ECONNREFUSED: i32 = 61;
pub(super) const EOPNOTSUPP: i32 = 102;
const LINUX_EOPNOTSUPP: i32 = 95;
const LINUX_EINPROGRESS: i32 = 115;

const AF_UNSPEC: u8 = 0;
const AF_UNIX: u8 = 1;
const AF_INET: u8 = 2;
const AF_INET6: u8 = 30;
const LINUX_AF_INET6: u16 = 10;
const SOCK_STREAM: c_int = 1;
const SOCK_DGRAM: c_int = 2;
const SOCK_RAW: c_int = 3;
const LINUX_SOCK_CLOEXEC: c_int = 0o2000000;
const LINUX_SOCK_NONBLOCK: c_int = 0o4000;
const IPPROTO_IP: u32 = 0;
const IPPROTO_TCP: u32 = 6;
const IPPROTO_UDP: u32 = 17;
const IPPROTO_IPV6: u32 = 41;

const IN_SIZE: usize = 16; // struct sockaddr_in
const IN6_SIZE: usize = 28; // struct sockaddr_in6
const UN_SIZE: usize = 106; // struct sockaddr_un
const UN_PATH: usize = 2; // where its path starts, on both systems
const LINUX_UN_PATH_MAX: usize = 108;
const SOCK_MAXADDRLEN: usize = 255;

const MSG_WAITALL: u32 = 0x40;
const MSG_PEEK: u32 = 0x2;
const MSG_CTRUNC: u32 = 0x20;
const MSG_DONTWAIT: u32 = 0x80;
const MSG_NOSIGNAL: u32 = 0x8_0000;
const LINUX_MSG_DONTWAIT: c_int = 0x40;
const LINUX_MSG_NOSIGNAL: c_int = 0x4000;
const LINUX_MSG_CMSG_CLOEXEC: c_int = 0x4000_0000;
/// The flags that mean the same: MSG_OOB, MSG_PEEK, MSG_DONTROUTE, MSG_EOR,
/// MSG_TRUNC and MSG_CTRUNC.
const SAME_FLAGS: [(u32, c_int); 6] = [
    (0x1, 0x1),
    (MSG_PEEK, 0x2),
    (0x4, 0x4),
    (0x8, 0x80),
    (0x10, 0x20),
    (MSG_CTRUNC, 0x8),
];
/// MSG_TRUNC and MSG_CTRUNC only come back. As a request, Linux's MSG_TRUNC
/// means something that macOS does not know.
const SENT_BACK_ONLY: u32 = 0x10 | MSG_CTRUNC;

const IOV_MAX: i32 = 1024;
/// The most that one call takes from the guest or gives to it at once. A
/// datagram cannot be larger.
const MOST_BYTES: u64 = 1 << 20;
const MOST_CONTROL_BYTES: u64 = 64 * 1024;

const SOL_SOCKET: u32 = 0xffff;
const SO_ERROR: u32 = 0x1007;
const SO_NOSIGPIPE: u32 = 0x1022;
const LINUX_SOL_SOCKET: c_int = 1;
const LINUX_SO_TYPE: c_int = 3;
const LINUX_SO_ERROR: c_int = 4;
const LINUX_SO_PEERCRED: c_int = 17;
const LINUX_SO_RCVTIMEO: c_int = 20;
const LINUX_SO_SNDTIMEO: c_int = 21;
const LINUX_SO_TIMESTAMP: c_int = 29;
const LINUX_SO_ACCEPTCONN: c_int = 30;
const LINUX_SO_DOMAIN: c_int = 39;
const LINUX_SIOCOUTQ: u64 = 0x5411;
const SCM_RIGHTS: u32 = 1;
const SCM_TIMESTAMP: u32 = 2;
const LINUX_SCM_RIGHTS: u32 = 1;

/// How the value of an option differs between the systems.
#[derive(Clone, Copy)]
enum Kind {
    /// It is the same.
    Same,
    /// xnu gives back the option's own number if it is on (`sogetoptlock`).
    Flag,
    /// Linux counts its own bookkeeping too, and gives back twice the value.
    Buffer,
    Time,
    /// `struct linger`, with this many units in a second.
    Linger(i32),
    Error,
    /// How many bytes wait to be read or sent.
    Waiting {
        to_send: bool,
    },
    /// The host has no such option. It is kept here for `getsockopt`, and only
    /// SO_NOSIGPIPE does something. An option that is on is this value.
    Kept(Option<i32>),
}

struct SocketOption {
    level: u32,
    name: u32,
    host_level: c_int,
    host_name: c_int,
    kind: Kind,
}

const fn option(level: u32, name: u32, host: (c_int, c_int), kind: Kind) -> SocketOption {
    SocketOption {
        level,
        name,
        host_level: host.0,
        host_name: host.1,
        kind,
    }
}
const fn kept(name: u32, on: Option<i32>) -> SocketOption {
    option(SOL_SOCKET, name, (0, 0), Kind::Kept(on))
}

const OPTIONS: &[SocketOption] = &[
    option(SOL_SOCKET, 0x0002, (1, LINUX_SO_ACCEPTCONN), Kind::Flag),
    option(SOL_SOCKET, 0x0004, (1, 2), Kind::Flag), // SO_REUSEADDR
    option(SOL_SOCKET, 0x0008, (1, 9), Kind::Flag), // SO_KEEPALIVE
    option(SOL_SOCKET, 0x0010, (1, 5), Kind::Flag), // SO_DONTROUTE
    option(SOL_SOCKET, 0x0020, (1, 6), Kind::Flag), // SO_BROADCAST
    option(SOL_SOCKET, 0x0100, (1, 10), Kind::Flag), // SO_OOBINLINE
    option(SOL_SOCKET, 0x0200, (1, 15), Kind::Flag), // SO_REUSEPORT
    option(SOL_SOCKET, 0x0400, (1, LINUX_SO_TIMESTAMP), Kind::Flag),
    option(SOL_SOCKET, 0x0080, (1, 13), Kind::Linger(100)), // SO_LINGER, in ticks
    option(SOL_SOCKET, 0x1080, (1, 13), Kind::Linger(1)),   // SO_LINGER_SEC
    option(SOL_SOCKET, 0x1001, (1, 7), Kind::Buffer),       // SO_SNDBUF
    option(SOL_SOCKET, 0x1002, (1, 8), Kind::Buffer),       // SO_RCVBUF
    option(SOL_SOCKET, 0x1004, (1, 18), Kind::Same),        // SO_RCVLOWAT
    option(SOL_SOCKET, 0x1005, (1, LINUX_SO_SNDTIMEO), Kind::Time),
    option(SOL_SOCKET, 0x1006, (1, LINUX_SO_RCVTIMEO), Kind::Time),
    option(SOL_SOCKET, SO_ERROR, (1, LINUX_SO_ERROR), Kind::Error),
    option(SOL_SOCKET, 0x1008, (1, LINUX_SO_TYPE), Kind::Same),
    option(SOL_SOCKET, 0x1020, (0, 0), Kind::Waiting { to_send: false }), // SO_NREAD
    option(SOL_SOCKET, 0x1024, (0, 0), Kind::Waiting { to_send: true }),  // SO_NWRITE
    kept(0x0001, Some(0x0001)),                                           // SO_DEBUG
    kept(0x0040, Some(0x0040)),                                           // SO_USELOOPBACK
    kept(0x1003, None),                                                   // SO_SNDLOWAT
    kept(SO_NOSIGPIPE, Some(1)),                                          // SOF_NOSIGPIPE
    kept(0x1023, Some(2)),                      // SO_NOADDRERR, SOF_NOADDRAVAIL
    kept(0x1116, None),                         // SO_NET_SERVICE_TYPE
    option(IPPROTO_IP, 2, (0, 3), Kind::Same),  // IP_HDRINCL
    option(IPPROTO_IP, 3, (0, 1), Kind::Same),  // IP_TOS
    option(IPPROTO_IP, 4, (0, 2), Kind::Same),  // IP_TTL
    option(IPPROTO_IP, 9, (0, 32), Kind::Same), // IP_MULTICAST_IF
    option(IPPROTO_IP, 10, (0, 33), Kind::Same), // IP_MULTICAST_TTL
    option(IPPROTO_IP, 11, (0, 34), Kind::Same), // IP_MULTICAST_LOOP
    option(IPPROTO_IP, 12, (0, 35), Kind::Same), // IP_ADD_MEMBERSHIP
    option(IPPROTO_IP, 13, (0, 36), Kind::Same), // IP_DROP_MEMBERSHIP
    option(IPPROTO_IP, 25, (1, 62), Kind::Same), // IP_BOUND_IF, SO_BINDTOIFINDEX
    option(IPPROTO_IP, 26, (0, 8), Kind::Same), // IP_PKTINFO
    option(IPPROTO_IPV6, 4, (41, 16), Kind::Same), // IPV6_UNICAST_HOPS
    option(IPPROTO_IPV6, 9, (41, 17), Kind::Same), // IPV6_MULTICAST_IF
    option(IPPROTO_IPV6, 10, (41, 18), Kind::Same), // IPV6_MULTICAST_HOPS
    option(IPPROTO_IPV6, 11, (41, 19), Kind::Same), // IPV6_MULTICAST_LOOP
    option(IPPROTO_IPV6, 12, (41, 20), Kind::Same), // IPV6_JOIN_GROUP
    option(IPPROTO_IPV6, 13, (41, 21), Kind::Same), // IPV6_LEAVE_GROUP
    option(IPPROTO_IPV6, 27, (41, 26), Kind::Same), // IPV6_V6ONLY
    option(IPPROTO_IPV6, 35, (41, 66), Kind::Same), // IPV6_RECVTCLASS
    option(IPPROTO_IPV6, 36, (41, 67), Kind::Same), // IPV6_TCLASS
    option(IPPROTO_IPV6, 37, (41, 51), Kind::Same), // IPV6_RECVHOPLIMIT
    option(IPPROTO_IPV6, 61, (41, 49), Kind::Same), // IPV6_RECVPKTINFO
    option(IPPROTO_IPV6, 125, (1, 62), Kind::Same), // IPV6_BOUND_IF
    option(IPPROTO_TCP, 0x01, (6, 1), Kind::Same), // TCP_NODELAY
    option(IPPROTO_TCP, 0x02, (6, 2), Kind::Same), // TCP_MAXSEG
    option(IPPROTO_TCP, 0x04, (6, 3), Kind::Same), // TCP_NOPUSH, TCP_CORK
    option(IPPROTO_TCP, 0x10, (6, 4), Kind::Same), // TCP_KEEPALIVE, TCP_KEEPIDLE
    option(IPPROTO_TCP, 0x101, (6, 5), Kind::Same), // TCP_KEEPINTVL
    option(IPPROTO_TCP, 0x102, (6, 6), Kind::Same), // TCP_KEEPCNT
    option(IPPROTO_TCP, 0x201, (6, 25), Kind::Same), // TCP_NOTSENT_LOWAT
];

/// Control messages with the same contents: IP_PKTINFO, IPV6_TCLASS,
/// IPV6_PKTINFO and IPV6_HOPLIMIT. Level and type, here and on Linux.
const SAME_CONTROL: [((u32, u32), (u32, u32)); 4] = [
    ((0, 26), (0, 8)),
    ((41, 36), (41, 67)),
    ((41, 46), (41, 50)),
    ((41, 47), (41, 52)),
];

/// Held by every thread that has a lock of a socket. A fork takes it alone, so that
/// no such lock stays closed in the child.
pub static SOCKET_LOCKS: RwLock<()> = RwLock::new(());

/// A lock of a socket.
struct Locked<'a, T> {
    value: MutexGuard<'a, T>,
    _all: RwLockReadGuard<'static, ()>,
}

fn lock_socket<T>(mutex: &Mutex<T>) -> Locked<'_, T> {
    let all = SOCKET_LOCKS.read().unwrap_or_else(PoisonError::into_inner);
    Locked {
        value: lock(mutex),
        _all: all,
    }
}

pub(super) struct Socket {
    pub(super) file: File,
    domain: u8,
    kind: c_int,
    /// The options that the host does not have, by their names.
    options: Mutex<HashMap<u32, i32>>,
    /// Held while the host's limits for waiting are short.
    limits: Mutex<()>,
}

/// Linux `struct msghdr`.
#[repr(C)]
struct HostMessage {
    name: *mut c_void,
    name_length: u32,
    buffers: *mut HostBuffer,
    buffer_count: usize,
    control: *mut c_void,
    control_length: usize,
    flags: c_int,
}

#[repr(C)]
struct HostBuffer {
    base: *mut c_void,
    length: usize,
}

/// `struct sockaddr_storage` of the host, which is aligned like this.
#[repr(C, align(8))]
struct HostAddress([u8; 128]);

unsafe extern "C" {
    fn socket(domain: c_int, kind: c_int, protocol: c_int) -> c_int;
    fn socketpair(domain: c_int, kind: c_int, protocol: c_int, pair: *mut c_int) -> c_int;
    fn bind(fd: c_int, address: *const c_void, length: u32) -> c_int;
    fn connect(fd: c_int, address: *const c_void, length: u32) -> c_int;
    fn listen(fd: c_int, backlog: c_int) -> c_int;
    fn accept4(fd: c_int, address: *mut c_void, length: *mut u32, flags: c_int) -> c_int;
    fn getsockname(fd: c_int, address: *mut c_void, length: *mut u32) -> c_int;
    fn getpeername(fd: c_int, address: *mut c_void, length: *mut u32) -> c_int;
    fn shutdown(fd: c_int, how: c_int) -> c_int;
    fn sendmsg(fd: c_int, message: *const HostMessage, flags: c_int) -> isize;
    fn recvmsg(fd: c_int, message: *mut HostMessage, flags: c_int) -> isize;
    fn getsockopt(
        fd: c_int,
        level: c_int,
        name: c_int,
        value: *mut c_void,
        length: *mut u32,
    ) -> c_int;
    fn setsockopt(fd: c_int, level: c_int, name: c_int, value: *const c_void, length: u32)
    -> c_int;
    fn ioctl(fd: c_int, request: u64, ...) -> c_int;
    fn getuid() -> u32;
    fn getgid() -> u32;
}

/// The error of the host's last call. Sockets have a number of their own for
/// EOPNOTSUPP on macOS, which is ENOTSUP elsewhere.
fn last_error() -> i32 {
    socket_error(io::Error::last_os_error())
}
fn socket_error(error: io::Error) -> i32 {
    match error.raw_os_error() {
        Some(LINUX_EOPNOTSUPP) => EOPNOTSUPP,
        _ => map_io_error(error),
    }
}
fn result(value: c_int) -> Result<u64, i32> {
    if value < 0 {
        Err(last_error())
    } else {
        Ok(value as u64)
    }
}

impl Socket {
    /// `None` if the file is not a socket of a kind that macOS has.
    pub(super) fn new(file: File) -> Result<Self, File> {
        let number = |name| host_option(file.as_raw_fd(), LINUX_SOL_SOCKET, name);
        match (number(LINUX_SO_DOMAIN), number(LINUX_SO_TYPE)) {
            (Ok(domain), Ok(kind)) => match darwin_family(domain as u16) {
                AF_UNSPEC => Err(file),
                domain => Ok(Self {
                    file,
                    domain,
                    kind,
                    options: Mutex::default(),
                    limits: Mutex::default(),
                }),
            },
            _ => Err(file),
        }
    }

    /// Take a descriptor that the host just made.
    fn from_host(fd: c_int, domain: u8, kind: c_int) -> Result<Self, i32> {
        if fd < 0 {
            return Err(last_error());
        }
        Ok(Self {
            // SAFETY: the descriptor is new, and nothing else has it.
            file: unsafe { File::from_raw_fd(fd) },
            domain,
            kind,
            options: Mutex::default(),
            limits: Mutex::default(),
        })
    }

    fn fd(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    fn raises_sigpipe(&self) -> bool {
        self.kept_option(SO_NOSIGPIPE) == 0
    }

    /// An option that only macOS has.
    fn kept_option(&self, name: u32) -> i32 {
        let options = lock_socket(&self.options);
        options.value.get(&name).copied().unwrap_or(0)
    }

    /// Wait until the socket is ready, or for the time that the program set with
    /// SO_RCVTIMEO or SO_SNDTIMEO.
    fn wait(&self, cpu: &Guest, events: i16) -> Result<(), i32> {
        let name = if events == POLLIN {
            LINUX_SO_RCVTIMEO
        } else {
            LINUX_SO_SNDTIMEO
        };
        let limit = match host_time(self.fd(), name) {
            [0, 0] => None,
            [seconds, micros] => Some(Duration::new(seconds as u64, micros as u32 * 1000)),
        };
        if self.wait_for(cpu, events, limit)? {
            Ok(())
        } else {
            Err(EAGAIN)
        }
    }

    /// False if the time was over first.
    fn wait_for(&self, cpu: &Guest, events: i16, limit: Option<Duration>) -> Result<bool, i32> {
        let mut fds = [PollFd::new(self.fd(), events)];
        match cpu.poll(&mut fds, limit).map_err(map_io_error)? {
            Polled::Ended => Err(EINTR),
            Polled::Interrupted => Err(ERESTART),
            Polled::Done => Ok(fds[0].revents != 0),
        }
    }

    /// Make one call that waits no longer than a tick of the host's clock. Some
    /// have no flag for that, and O_NONBLOCK would show in other processes.
    fn with_short_limit<T>(&self, name: c_int, call: impl FnOnce() -> T) -> T {
        let _limits = lock_socket(&self.limits);
        let limit = host_time(self.fd(), name);
        set_host_time(self.fd(), name, [0, 1]);
        let result = call();
        set_host_time(self.fd(), name, limit);
        result
    }

    /// `soo_stat`. The sizes of a message queue are not known here.
    pub(super) fn stat(&self) -> Result<DarwinStat, i32> {
        const POLLHUP: i16 = 0x10;
        const LINUX_POLLRDHUP: i16 = 0x2000;
        let none = StatTime { sec: 0, nsec: 0 };
        let size = pipe_available_bytes(self.fd());
        let is_connected = self.name(getpeername).is_ok();
        let events = poll_now(self.fd(), LINUX_POLLRDHUP);
        let mut mode = S_IFSOCK;
        if size > 0 || events & LINUX_POLLRDHUP == 0 || !is_connected {
            mode |= 0o444;
        }
        if events & POLLHUP == 0 || !is_connected {
            mode |= 0o222;
        }
        Ok(DarwinStat {
            dev: 0,
            ino: self.file.metadata().map_err(map_io_error)?.ino(),
            mode,
            nlink: 0,
            // SAFETY: the calls take nothing and cannot fail.
            uid: unsafe { getuid() },
            gid: unsafe { getgid() },
            rdev: 0,
            atime: none,
            mtime: none,
            ctime: none,
            birthtime: none,
            size,
            blocks: 0,
            blksize: 0,
            flags: 0,
            generation: 0,
        })
    }

    /// The address that `getsockname` or `getpeername` gives.
    fn name(
        &self,
        call: unsafe extern "C" fn(c_int, *mut c_void, *mut u32) -> c_int,
    ) -> Result<Vec<u8>, i32> {
        let mut address = HostAddress([0; 128]);
        let mut length = address.0.len() as u32;
        // SAFETY: the buffer has the length that the call gets.
        result(unsafe { call(self.fd(), address.0.as_mut_ptr().cast(), &mut length) })?;
        Ok(self.from_host_address(&address, length))
    }

    /// An address for the guest. Unix sockets without a name have an empty one
    /// (`sun_noname`).
    fn from_host_address(&self, address: &HostAddress, length: u32) -> Vec<u8> {
        let length = (length as usize).min(address.0.len());
        let mut bytes = match self.domain {
            AF_INET if length >= IN_SIZE => address.0[..IN_SIZE].to_vec(),
            AF_INET6 if length >= IN6_SIZE => address.0[..IN6_SIZE].to_vec(),
            // A name that starts with NUL is in no folder, and only Linux has it.
            AF_UNIX if length <= UN_PATH || address.0[UN_PATH] == 0 => vec![0; 16],
            AF_UNIX => {
                let path = address.0[UN_PATH..length].split(|byte| *byte == 0).next();
                let mut bytes = vec![0; UN_PATH];
                bytes.extend_from_slice(path.unwrap_or_default());
                bytes.resize(bytes.len().max(UN_SIZE), 0);
                bytes
            }
            _ => return Vec::new(),
        };
        bytes[0] = bytes.len() as u8;
        bytes[1] = self.domain;
        bytes
    }

    /// The address at a guest pointer, in the host's form (`getsockaddr`). An IPv4
    /// address may come without its family.
    fn to_host_address(
        &self,
        cpu: &Guest,
        pointer: u64,
        length: u32,
        may_disconnect: bool,
    ) -> Result<Vec<u8>, i32> {
        let length = length as usize;
        if length > SOCK_MAXADDRLEN {
            return Err(ENAMETOOLONG);
        }
        if length < UN_PATH {
            return Err(EINVAL);
        }
        let mut bytes = vec![0; length];
        read_guest(cpu, pointer, &mut bytes)?;
        let mut family = bytes[1];
        if family == AF_UNSPEC && self.domain == AF_INET && length == IN_SIZE && !may_disconnect {
            family = AF_INET;
        }
        if family == AF_UNSPEC && may_disconnect {
            return Ok(vec![0; IN_SIZE]);
        }
        if family != self.domain {
            return Err(EAFNOSUPPORT);
        }
        match family {
            AF_INET if length != IN_SIZE => return Err(EINVAL),
            AF_INET6 if length != IN6_SIZE => return Err(EINVAL),
            AF_UNIX => {
                let path = bytes[UN_PATH..].split(|byte| *byte == 0).next();
                let path_length = path.map_or(0, <[u8]>::len);
                if length == UN_PATH {
                    return Err(EINVAL);
                }
                // Linux would take this for a name outside of the folders.
                if path_length == 0 {
                    return Err(ENOENT);
                }
                if path_length > LINUX_UN_PATH_MAX {
                    return Err(ENAMETOOLONG);
                }
                bytes.truncate(UN_PATH + path_length);
                if path_length < LINUX_UN_PATH_MAX {
                    bytes.push(0);
                }
            }
            _ => {}
        }
        bytes[..2].copy_from_slice(&host_family(family).to_ne_bytes());
        Ok(bytes)
    }
}

fn host_family(family: u8) -> u16 {
    match family {
        AF_INET6 => LINUX_AF_INET6,
        family => family.into(),
    }
}

/// AF_UNSPEC for the kinds that macOS does not have.
fn darwin_family(family: u16) -> u8 {
    match family {
        1 => AF_UNIX,
        2 => AF_INET,
        LINUX_AF_INET6 => AF_INET6,
        _ => AF_UNSPEC,
    }
}

fn host_option(fd: RawFd, level: c_int, name: c_int) -> Result<i32, i32> {
    let (mut value, mut length) = (0i32, 4u32);
    // SAFETY: the value has the length that the call gets.
    result(unsafe { getsockopt(fd, level, name, (&raw mut value).cast(), &mut length) })?;
    Ok(value)
}

/// Seconds and microseconds. Zeros mean no limit, also if the call fails.
fn host_time(fd: RawFd, name: c_int) -> [i64; 2] {
    let (mut time, mut length) = ([0i64; 2], 16u32);
    // SAFETY: `struct timeval` is two words, as the length says.
    unsafe {
        getsockopt(
            fd,
            LINUX_SOL_SOCKET,
            name,
            time.as_mut_ptr().cast(),
            &mut length,
        )
    };
    time
}

fn set_host_time(fd: RawFd, name: c_int, time: [i64; 2]) {
    // SAFETY: as above. It cannot fail for a socket and a valid time.
    unsafe { setsockopt(fd, LINUX_SOL_SOCKET, name, time.as_ptr().cast(), 16) };
}

impl SyscallTable {
    /// The socket calls that may wait. They use the table only for a moment.
    /// `None` for other numbers.
    pub(super) fn waiting_socket_call(
        table: &Mutex<Self>,
        cpu: &Guest,
        number: u64,
    ) -> Option<Result<u64, i32>> {
        Some(match number {
            DARWIN_CONNECT => socket_argument(table, cpu).and_then(|s| connect_call(cpu, &s)),
            DARWIN_ACCEPT => accept_call(table, cpu),
            DARWIN_SENDTO => send_to(table, cpu),
            DARWIN_SENDMSG => send_message(table, cpu),
            DARWIN_RECVFROM => receive_from(table, cpu),
            DARWIN_RECVMSG => receive_message(table, cpu),
            _ => return None,
        })
    }

    pub(super) fn socket_call(
        &mut self,
        cpu: &Guest,
        number: u64,
    ) -> Option<Result<SyscallResult, i32>> {
        let result = match number {
            DARWIN_SOCKET => self.new_socket(cpu),
            DARWIN_SOCKETPAIR => self.new_socket_pair(cpu),
            DARWIN_BIND | DARWIN_LISTEN | DARWIN_SHUTDOWN | DARWIN_GETSOCKNAME
            | DARWIN_GETPEERNAME | DARWIN_SETSOCKOPT | DARWIN_GETSOCKOPT => {
                self.socket(fd_argument(cpu))
                    .and_then(|socket| match number {
                        DARWIN_BIND => bind_call(cpu, &socket),
                        // SAFETY: the calls take numbers.
                        DARWIN_LISTEN => result(unsafe { listen(socket.fd(), cpu.x(1) as c_int) }),
                        DARWIN_SHUTDOWN => {
                            result(unsafe { shutdown(socket.fd(), cpu.x(1) as c_int) })
                        }
                        DARWIN_GETSOCKNAME => give_name(cpu, || socket.name(getsockname)),
                        DARWIN_GETPEERNAME => give_name(cpu, || socket.name(getpeername)),
                        DARWIN_SETSOCKOPT => set_option(cpu, &socket),
                        _ => get_option(cpu, &socket),
                    })
            }
            _ => return None,
        };
        Some(result.map(SyscallResult::one))
    }

    fn socket(&self, fd: u64) -> Result<Arc<Socket>, i32> {
        match self.fds.get(&fd).ok_or(EBADF)? {
            GuestFd::Socket(socket) => Ok(Arc::clone(socket)),
            _ => Err(ENOTSOCK),
        }
    }

    fn new_socket(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let (domain, kind, protocol) = socket_kind(cpu)?;
        let fd = self.alloc_fd().ok_or(EMFILE)?;
        let flags = kind | LINUX_SOCK_CLOEXEC;
        // SAFETY: the call takes numbers.
        let host = unsafe { socket(host_family(domain).into(), flags, protocol) };
        let socket = Socket::from_host(host, domain, kind)?;
        self.fds.insert(fd, GuestFd::Socket(Arc::new(socket)));
        Ok(fd)
    }

    fn new_socket_pair(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let (domain, kind, protocol) = socket_kind(cpu)?;
        let (first, second) = self.alloc_two_fds().ok_or(EMFILE)?;
        let (mut pair, flags) = ([-1; 2], kind | LINUX_SOCK_CLOEXEC);
        // SAFETY: the array has room for two descriptors.
        result(unsafe {
            socketpair(
                host_family(domain).into(),
                flags,
                protocol,
                pair.as_mut_ptr(),
            )
        })?;
        let sockets = pair.map(|host| Socket::from_host(host, domain, kind));
        let numbers = [first as i32, second as i32].map(i32::to_le_bytes).concat();
        write_guest(cpu, cpu.x(3), &numbers)?;
        for (fd, socket) in [first, second].into_iter().zip(sockets) {
            self.fds.insert(fd, GuestFd::Socket(Arc::new(socket?)));
        }
        Ok(0)
    }
}

/// The arguments of `socket`, checked like `socreate_internal`.
fn socket_kind(cpu: &Guest) -> Result<(u8, c_int, c_int), i32> {
    let (kind, protocol) = (cpu.x(1) as c_int, cpu.x(2) as c_int);
    let domain = match cpu.x(0) as u32 {
        domain @ (1 | 2 | 30) => domain as u8,
        _ => return Err(EAFNOSUPPORT),
    };
    match (domain, kind, protocol as u32) {
        (_, SOCK_STREAM | SOCK_DGRAM, 0) => {}
        (AF_UNIX, ..) => return Err(EPROTONOSUPPORT),
        (_, SOCK_DGRAM, IPPROTO_TCP) | (_, SOCK_STREAM, IPPROTO_UDP) => return Err(EPROTOTYPE),
        (_, SOCK_STREAM | SOCK_DGRAM | SOCK_RAW, _) => {}
        _ => return Err(EPROTONOSUPPORT),
    }
    Ok((domain, kind, protocol))
}

fn socket_argument(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<Arc<Socket>, i32> {
    lock(table).socket(fd_argument(cpu))
}

fn bind_call(cpu: &Guest, socket: &Socket) -> Result<u64, i32> {
    let address = socket.to_host_address(cpu, cpu.x(1), cpu.x(2) as u32, false)?;
    // SAFETY: the address has the length that the call gets.
    result(unsafe { bind(socket.fd(), address.as_ptr().cast(), address.len() as u32) })
}

/// `connectit`. It does not go on after a signal, but the connection does.
fn connect_call(cpu: &Guest, socket: &Socket) -> Result<u64, i32> {
    let may_disconnect = socket.kind == SOCK_DGRAM;
    let address = socket.to_host_address(cpu, cpu.x(1), cpu.x(2) as u32, may_disconnect)?;
    let start = || {
        // SAFETY: the address has the length that the call gets.
        match unsafe { connect(socket.fd(), address.as_ptr().cast(), address.len() as u32) } {
            0 => Ok(0),
            _ => Err(io::Error::last_os_error()),
        }
    };
    let waits = !is_nonblocking(&socket.file);
    let started = if waits {
        socket.with_short_limit(LINUX_SO_SNDTIMEO, start)
    } else {
        start()
    };
    match started {
        Err(error) if waits && error.raw_os_error() == Some(LINUX_EINPROGRESS) => {
            match socket.wait_for(cpu, POLLOUT, None) {
                Err(ERESTART) => return Err(EINTR),
                other => other?,
            };
            match host_option(socket.fd(), LINUX_SOL_SOCKET, LINUX_SO_ERROR)? {
                0 => Ok(0),
                error => Err(socket_error(io::Error::from_raw_os_error(error))),
            }
        }
        // The queue of a listening Unix socket is full (`unp_connect`).
        Err(error) if socket.domain == AF_UNIX && error.kind() == io::ErrorKind::WouldBlock => {
            Err(ECONNREFUSED)
        }
        other => other.map_err(socket_error),
    }
}

fn accept_call(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let listening = socket_argument(table, cpu)?;
    if host_option(listening.fd(), LINUX_SOL_SOCKET, LINUX_SO_ACCEPTCONN)? == 0 {
        return Err(match listening.kind {
            SOCK_STREAM => EINVAL,
            _ => EOPNOTSUPP,
        });
    }
    let mut address = HostAddress([0; 128]);
    let mut length = address.0.len() as u32;
    let waits = !is_nonblocking(&listening.file);
    // The new socket is like the listening one, which Linux does not do for this
    // flag.
    let flags = if waits { 0 } else { LINUX_SOCK_NONBLOCK };
    let mut take = || {
        length = address.0.len() as u32;
        // SAFETY: the buffer has the length that the call gets.
        let host = unsafe {
            accept4(
                listening.fd(),
                address.0.as_mut_ptr().cast(),
                &mut length,
                flags | LINUX_SOCK_CLOEXEC,
            )
        };
        Socket::from_host(host, listening.domain, listening.kind)
    };
    let accepted = loop {
        if !waits {
            break take()?;
        }
        listening.wait_for(cpu, POLLIN, None)?;
        match listening.with_short_limit(LINUX_SO_RCVTIMEO, &mut take) {
            // Someone else was faster.
            Err(EAGAIN) => continue,
            result => {
                let accepted = result?;
                // It may have started with the short limit.
                let limit = host_time(listening.fd(), LINUX_SO_RCVTIMEO);
                set_host_time(accepted.fd(), LINUX_SO_RCVTIMEO, limit);
                break accepted;
            }
        }
    };
    let options = lock_socket(&listening.options).value.clone();
    *lock_socket(&accepted.options).value = options;
    if cpu.x(1) != 0 {
        give_name(cpu, || Ok(accepted.from_host_address(&address, length)))?;
    }
    let mut table = lock(table);
    let fd = table.alloc_fd().ok_or(EMFILE)?;
    table.fds.insert(fd, GuestFd::Socket(Arc::new(accepted)));
    Ok(fd)
}

/// Write an address to x1. x2 leads to the room for it, and gets its real length.
fn give_name(cpu: &Guest, name: impl FnOnce() -> Result<Vec<u8>, i32>) -> Result<u64, i32> {
    let mut room = [0; 4];
    read_guest(cpu, cpu.x(2), &mut room)?;
    let name = name()?;
    let count = name.len().min(u32::from_le_bytes(room) as usize);
    write_guest(cpu, cpu.x(1), &name[..count])?;
    write_guest(cpu, cpu.x(2), &(name.len() as u32).to_le_bytes())
}

// ---- Data ----

/// The guest's buffers of one call, one after the other.
struct Buffers {
    list: Vec<(u64, u64)>,
    size: u64,
}

impl Buffers {
    fn new(list: Vec<(u64, u64)>) -> Result<Self, i32> {
        let size = list.iter().try_fold(0u64, |sum, (_, size)| {
            sum.checked_add(*size)
                .filter(|sum| *sum <= i32::MAX as u64)
                .ok_or(EINVAL)
        });
        Ok(Self { size: size?, list })
    }

    /// Each part of `count` bytes from `skip` on: its address and place.
    fn parts(
        &self,
        skip: u64,
        count: usize,
    ) -> impl Iterator<Item = (u64, std::ops::Range<usize>)> {
        let mut start = 0;
        self.list.iter().filter_map(move |(address, size)| {
            let (from, to) = (start, start + size);
            start = to;
            let (from, to) = (from.max(skip), to.min(skip + count as u64));
            (from < to).then(|| {
                let place = (from - skip) as usize..(to - skip) as usize;
                (address.wrapping_add(from + size - start), place)
            })
        })
    }

    fn read(&self, cpu: &Guest, skip: u64, bytes: &mut [u8]) -> Result<(), i32> {
        self.parts(skip, bytes.len())
            .try_for_each(|(address, place)| read_guest(cpu, address, &mut bytes[place]))
    }

    fn write(&self, cpu: &Guest, skip: u64, bytes: &[u8]) -> Result<(), i32> {
        self.parts(skip, bytes.len())
            .try_for_each(|(address, place)| write_guest(cpu, address, &bytes[place]).map(|_| ()))
    }
}

fn word(bytes: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"))
}
fn half(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(bytes[at..at + 4].try_into().expect("4 bytes"))
}

/// Darwin `struct msghdr`.
struct Message {
    name: u64,
    name_length: u32,
    buffers: Buffers,
    control: u64,
    control_length: u32,
}

impl Message {
    const SIZE: usize = 48;
    const NAME_LENGTH: u64 = 8;
    const CONTROL_LENGTH: u64 = 40;
    const FLAGS: u64 = 44;

    fn read(cpu: &Guest, address: u64) -> Result<Self, i32> {
        let mut bytes = [0; Self::SIZE];
        read_guest(cpu, address, &mut bytes)?;
        let count = half(&bytes, 24) as i32;
        if !(1..=IOV_MAX).contains(&count) {
            return Err(EMSGSIZE);
        }
        let mut list = vec![0; count as usize * 16];
        read_guest(cpu, word(&bytes, 16), &mut list)?;
        let list = list.chunks_exact(16);
        Ok(Self {
            name: word(&bytes, 0),
            name_length: half(&bytes, 8),
            buffers: Buffers::new(list.map(|b| (word(b, 0), word(b, 8))).collect())?,
            control: word(&bytes, 32),
            control_length: half(&bytes, 40),
        })
    }
}

/// `write` and `writev` on a socket, with the address and size of each buffer.
/// The caller raises SIGPIPE.
pub(super) fn write(cpu: &Guest, socket: &Socket, list: Vec<(u64, u64)>) -> Result<u64, i32> {
    let buffers = Buffers::new(list)?;
    send(cpu, socket, &buffers, 0, None, &[])
}

/// `sendto(socket, bytes, count, flags, address, address length)`.
fn send_to(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let socket = socket_argument(table, cpu)?;
    let buffers = Buffers::new(vec![(cpu.x(1), cpu.x(2))])?;
    let address =
        (cpu.x(4) != 0).then(|| socket.to_host_address(cpu, cpu.x(4), cpu.x(5) as u32, false));
    let flags = cpu.x(3) as u32;
    with_sigpipe(cpu, &socket, flags, || {
        send(
            cpu,
            &socket,
            &buffers,
            flags,
            address.transpose()?.as_deref(),
            &[],
        )
    })
}

/// `sendmsg(socket, message, flags)`.
fn send_message(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let message = Message::read(cpu, cpu.x(1))?;
    let socket = socket_argument(table, cpu)?;
    let address = (message.name != 0)
        .then(|| socket.to_host_address(cpu, message.name, message.name_length, false));
    let address = address.transpose()?;
    // The files stay open until they are sent.
    let mut files = Vec::new();
    let control = if message.control != 0 {
        host_control(table, cpu, &message, &mut files)?
    } else {
        Vec::new()
    };
    let flags = cpu.x(2) as u32;
    with_sigpipe(cpu, &socket, flags, || {
        send(
            cpu,
            &socket,
            &message.buffers,
            flags,
            address.as_deref(),
            &control,
        )
    })
}

/// Raise SIGPIPE if the call gives EPIPE, unless the program does not want it
/// (`sendit`).
fn with_sigpipe(
    cpu: &Guest,
    socket: &Socket,
    flags: u32,
    call: impl FnOnce() -> Result<u64, i32>,
) -> Result<u64, i32> {
    let result = call();
    if result == Err(EPIPE) && flags & MSG_NOSIGNAL == 0 && socket.raises_sigpipe() {
        cpu.machine.signals.raise(cpu, SIGPIPE);
    }
    result
}

/// Whether EPIPE of a `write` comes with the signal, which `soo_write` decides alike.
pub(super) fn wants_sigpipe(file: &GuestFd) -> bool {
    match file {
        GuestFd::Socket(socket) => socket.raises_sigpipe(),
        _ => true,
    }
}

fn host_flags(flags: u32) -> c_int {
    SAME_FLAGS
        .iter()
        .filter(|(darwin, _)| flags & darwin & !SENT_BACK_ONLY != 0)
        .fold(0, |all, (_, host)| all | host)
}

fn send(
    cpu: &Guest,
    socket: &Socket,
    buffers: &Buffers,
    flags: u32,
    address: Option<&[u8]>,
    control: &[u64],
) -> Result<u64, i32> {
    let is_stream = socket.kind == SOCK_STREAM;
    if !is_stream && buffers.size > MOST_BYTES {
        return Err(EMSGSIZE);
    }
    // Linux would send it to the other address (`udp_output`, `uipc_send`).
    if !is_stream && address.is_some() && socket.name(getpeername).is_ok() {
        return Err(EISCONN);
    }
    let waits = flags & MSG_DONTWAIT == 0 && !is_nonblocking(&socket.file);
    let host_flags = host_flags(flags) | LINUX_MSG_DONTWAIT | LINUX_MSG_NOSIGNAL;
    let chunk = if is_stream {
        IO_CHUNK as u64
    } else {
        MOST_BYTES
    };
    let mut bytes = vec![0; buffers.size.min(chunk) as usize];
    let mut total = 0;
    loop {
        let count = (buffers.size - total).min(chunk) as usize;
        buffers.read(cpu, total, &mut bytes[..count])?;
        let mut buffer = HostBuffer {
            base: bytes.as_mut_ptr().cast(),
            length: count,
        };
        // What goes along with the bytes goes with the first ones.
        let control = if total == 0 { control } else { &[] };
        let address = address.unwrap_or_default();
        let message = HostMessage {
            name: address.as_ptr().cast_mut().cast(),
            name_length: address.len() as u32,
            buffers: &mut buffer,
            buffer_count: 1,
            control: control.as_ptr().cast_mut().cast(),
            control_length: size_of_val(control),
            flags: 0,
        };
        // SAFETY: the lengths match, and the call changes nothing.
        let sent = unsafe { sendmsg(socket.fd(), &message, host_flags) };
        if sent >= 0 {
            total += sent as u64;
            if !is_stream || total >= buffers.size {
                return Ok(total);
            }
            continue;
        }
        let error = match last_error() {
            EINTR => continue,
            EAGAIN if waits => match socket.wait(cpu, POLLOUT) {
                Ok(()) => continue,
                Err(error) => error,
            },
            error => error,
        };
        // `sendit` forgets these if something was sent.
        return match error {
            EAGAIN | EINTR | ERESTART if total > 0 => Ok(total),
            error => Err(error),
        };
    }
}

/// What a call received, in the guest's form.
struct Received {
    count: u64,
    address: Vec<u8>,
    control: Vec<u64>,
    flags: u32,
}

/// `read` and `readv` on a socket.
pub(super) fn read(cpu: &Guest, socket: &Socket, list: Vec<(u64, u64)>) -> Result<u64, i32> {
    let buffers = Buffers::new(list)?;
    receive(cpu, socket, &buffers, 0, 0).map(|received| received.count)
}

/// `recvfrom(socket, bytes, count, flags, address, address length)`.
fn receive_from(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let mut room = [0; 4];
    if cpu.x(5) != 0 {
        read_guest(cpu, cpu.x(5), &mut room)?;
    }
    let socket = socket_argument(table, cpu)?;
    let buffers = Buffers::new(vec![(cpu.x(1), cpu.x(2))])?;
    let received = receive(cpu, &socket, &buffers, cpu.x(3) as u32, 0)?;
    if cpu.x(4) != 0 {
        let length = give_sender(cpu, &received, cpu.x(4), u32::from_le_bytes(room));
        if cpu.x(5) != 0 {
            write_guest(cpu, cpu.x(5), &length)?;
        }
    }
    Ok(received.count)
}

/// Write the sender's address, and return its real length. As in xnu's
/// `copyout_sa`, a bad pointer is no error.
fn give_sender(cpu: &Guest, received: &Received, pointer: u64, room: u32) -> [u8; 4] {
    let address = &received.address;
    let _ = write_guest(cpu, pointer, &address[..address.len().min(room as usize)]);
    (address.len() as u32).to_le_bytes()
}

/// `recvmsg(socket, message, flags)`.
fn receive_message(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let pointer = cpu.x(1);
    let message = Message::read(cpu, pointer)?;
    let socket = socket_argument(table, cpu)?;
    let room = if message.control == 0 {
        0
    } else {
        message.control_length
    };
    let received = receive(cpu, &socket, &message.buffers, cpu.x(2) as u32, room)?;
    let mut flags = received.flags;
    if message.name != 0 {
        let length = give_sender(cpu, &received, message.name, message.name_length);
        write_guest(cpu, pointer + Message::NAME_LENGTH, &length)?;
    }
    if message.control != 0 {
        let control = guest_control(table, &received.control, room as usize, &mut flags);
        write_guest(cpu, message.control, &control)?;
        let length = (control.len() as u32).to_le_bytes();
        write_guest(cpu, pointer + Message::CONTROL_LENGTH, &length)?;
    }
    write_guest(cpu, pointer + Message::FLAGS, &flags.to_le_bytes())?;
    Ok(received.count)
}

fn receive(
    cpu: &Guest,
    socket: &Socket,
    buffers: &Buffers,
    flags: u32,
    control_room: u32,
) -> Result<Received, i32> {
    let is_stream = socket.kind == SOCK_STREAM;
    let waits = flags & MSG_DONTWAIT == 0 && !is_nonblocking(&socket.file);
    let wants_all = is_stream && flags & MSG_WAITALL != 0 && flags & MSG_PEEK == 0;
    let host_flags = host_flags(flags) | LINUX_MSG_DONTWAIT | LINUX_MSG_CMSG_CLOEXEC;
    let mut bytes = vec![0; buffers.size.min(MOST_BYTES) as usize];
    // The host's headers are larger, and its files are only ours to close if we
    // see all of them.
    let control_room = match control_room {
        0 => 0,
        room => (u64::from(room) * 2 + 64).min(MOST_CONTROL_BYTES),
    };
    let mut control = vec![0u64; (control_room as usize).div_ceil(8)];
    let mut received = Received {
        count: 0,
        address: Vec::new(),
        control: Vec::new(),
        flags: 0,
    };
    loop {
        let count = (buffers.size - received.count).min(bytes.len() as u64) as usize;
        let mut buffer = HostBuffer {
            base: bytes.as_mut_ptr().cast(),
            length: count,
        };
        let mut address = HostAddress([0; 128]);
        let mut message = HostMessage {
            name: address.0.as_mut_ptr().cast(),
            name_length: address.0.len() as u32,
            buffers: &mut buffer,
            buffer_count: 1,
            control: control.as_mut_ptr().cast(),
            control_length: size_of_val(&control[..]),
            flags: 0,
        };
        // SAFETY: the lengths match, and the buffers live until the call ends.
        let taken = unsafe { recvmsg(socket.fd(), &mut message, host_flags) };
        if taken >= 0 {
            let taken = taken as usize;
            if received.count == 0 {
                if !is_stream {
                    received.address = socket.from_host_address(&address, message.name_length);
                }
                received.control = control[..message.control_length.div_ceil(8)].to_vec();
            }
            for (darwin, host) in SAME_FLAGS {
                if message.flags & host != 0 {
                    received.flags |= darwin;
                }
            }
            buffers.write(cpu, received.count, &bytes[..taken])?;
            received.count += taken as u64;
            let is_done = taken == 0 || received.count >= buffers.size;
            // Files in the next part would be lost.
            if is_done || !wants_all || !received.control.is_empty() {
                return Ok(received);
            }
            continue;
        }
        let error = match last_error() {
            EINTR => continue,
            // Nothing is asked for, so nothing has to come first.
            EAGAIN if is_stream && buffers.size == 0 => return Ok(received),
            EAGAIN if waits => match socket.wait(cpu, POLLIN) {
                Ok(()) => continue,
                Err(error) => error,
            },
            error => error,
        };
        return match error {
            EAGAIN | EINTR | ERESTART if received.count > 0 => Ok(received),
            error => Err(error),
        };
    }
}

// ---- Control messages ----

// `struct cmsghdr` is a length, a level and a type. The length has 32 bits here
// and 64 on Linux, and the messages lie on multiples of 4 and 8 bytes.
const CONTROL_HEADER: usize = 12;
const LINUX_CONTROL_HEADER: usize = 16;

fn host_control(
    table: &Mutex<SyscallTable>,
    cpu: &Guest,
    message: &Message,
    files: &mut Vec<File>,
) -> Result<Vec<u64>, i32> {
    let length = message.control_length as usize;
    if length < CONTROL_HEADER {
        return Err(EINVAL);
    }
    if length as u64 > MOST_CONTROL_BYTES {
        return Err(ENOBUFS);
    }
    let mut bytes = vec![0; length];
    read_guest(cpu, message.control, &mut bytes)?;
    let mut host = Vec::new();
    let mut rest = &bytes[..];
    while rest.len() >= CONTROL_HEADER {
        let length = half(rest, 0) as usize;
        if length < CONTROL_HEADER || length > rest.len() {
            return Err(EINVAL);
        }
        let data = &rest[CONTROL_HEADER..length];
        match (half(rest, 4), half(rest, 8)) {
            (SOL_SOCKET, SCM_RIGHTS) => {
                let table = lock(table);
                let mut numbers = Vec::new();
                for number in data.chunks_exact(4) {
                    let guest = table.descriptor(half(number, 0).into())?;
                    let file = copy_for_exec(&guest, 3)?;
                    numbers.extend_from_slice(&file.as_raw_fd().to_ne_bytes());
                    files.push(file);
                }
                add_host_control(
                    &mut host,
                    (LINUX_SOL_SOCKET as u32, LINUX_SCM_RIGHTS),
                    &numbers,
                );
            }
            kind => {
                let same = SAME_CONTROL.iter().find(|(darwin, _)| *darwin == kind);
                add_host_control(&mut host, same.ok_or(EINVAL)?.1, data);
            }
        }
        rest = rest.get(length.next_multiple_of(4)..).unwrap_or_default();
    }
    Ok(host)
}

fn add_host_control(control: &mut Vec<u64>, (level, kind): (u32, u32), data: &[u8]) {
    control.push((LINUX_CONTROL_HEADER + data.len()) as u64);
    control.push(u64::from(kind) << 32 | u64::from(level));
    control.extend(data.chunks(8).map(|part| {
        let mut word = [0; 8];
        word[..part.len()].copy_from_slice(part);
        u64::from_ne_bytes(word)
    }));
}

/// The host's messages for the guest, as many as fit. The files in them get
/// numbers, and the ones without room are closed.
fn guest_control(
    table: &Mutex<SyscallTable>,
    control: &[u64],
    room: usize,
    flags: &mut u32,
) -> Vec<u8> {
    let bytes: Vec<u8> = control.iter().flat_map(|word| word.to_ne_bytes()).collect();
    let mut guest = Vec::new();
    let mut rest = &bytes[..];
    while rest.len() >= LINUX_CONTROL_HEADER {
        let length = word(rest, 0) as usize;
        if length < LINUX_CONTROL_HEADER || length > rest.len() {
            break;
        }
        let data = &rest[LINUX_CONTROL_HEADER..length];
        let kind = (half(rest, 8), half(rest, 12));
        let left = room.saturating_sub(guest.len() + CONTROL_HEADER);
        let message = if kind == (LINUX_SOL_SOCKET as u32, LINUX_SCM_RIGHTS) {
            // SAFETY: the message gives us these descriptors.
            let files = data
                .chunks_exact(4)
                .map(|fd| unsafe { OwnedFd::from_raw_fd(half(fd, 0) as RawFd) });
            let mut table = lock(table);
            let mut numbers = Vec::new();
            for file in files.collect::<Vec<_>>() {
                match table.alloc_fd() {
                    Some(fd) if numbers.len() + 4 <= left => {
                        table.fds.insert(fd, GuestFd::from_host(file.into()));
                        numbers.extend_from_slice(&(fd as u32).to_le_bytes());
                    }
                    _ => *flags |= MSG_CTRUNC,
                }
            }
            Some(((SOL_SOCKET, SCM_RIGHTS), numbers))
        } else if kind == (LINUX_SOL_SOCKET as u32, LINUX_SO_TIMESTAMP as u32) {
            // Microseconds have 32 bits on macOS, and zeros follow them.
            Some(((SOL_SOCKET, SCM_TIMESTAMP), data.to_vec()))
        } else {
            let same = SAME_CONTROL.iter().find(|(_, host)| *host == kind);
            same.map(|(darwin, _)| (*darwin, data.to_vec()))
        };
        match message {
            Some((_, data)) if data.is_empty() || data.len() > left => *flags |= MSG_CTRUNC,
            Some(((level, kind), data)) => {
                let length = (CONTROL_HEADER + data.len()) as u32;
                for number in [length, level, kind] {
                    guest.extend_from_slice(&number.to_le_bytes());
                }
                guest.extend_from_slice(&data);
                guest.resize(guest.len().next_multiple_of(4).min(room), 0);
            }
            None => {}
        }
        rest = rest.get(length.next_multiple_of(8)..).unwrap_or_default();
    }
    guest
}

// ---- Options ----

fn find_option(socket: &Socket, level: u32, name: u32) -> Result<&'static SocketOption, i32> {
    // A Unix socket has options of its own at level 0, SOL_LOCAL.
    OPTIONS
        .iter()
        .find(|option| option.level == level && option.name == name)
        .filter(|_| level == SOL_SOCKET || socket.domain != AF_UNIX)
        .ok_or(ENOPROTOOPT)
}

/// `setsockopt(socket, level, name, value, length)`.
fn set_option(cpu: &Guest, socket: &Socket) -> Result<u64, i32> {
    let (level, name) = (cpu.x(1) as u32, cpu.x(2) as u32);
    let (pointer, length) = (cpu.x(3), cpu.x(4) as u32 as usize);
    if pointer == 0 && length != 0 {
        return Err(EFAULT);
    }
    let option = find_option(socket, level, name)?;
    // More than wanted is ignored, and less is an error (`sooptcopyin`).
    let value = |size: usize| {
        let mut bytes = vec![0; size];
        if length < size {
            return Err(EINVAL);
        }
        read_guest(cpu, pointer, &mut bytes).map(|()| bytes)
    };
    let number = || value(4).map(|bytes| half(&bytes, 0) as i32);
    let set = |bytes: &[u8]| {
        // SAFETY: the value has the length that the call gets.
        result(unsafe {
            setsockopt(
                socket.fd(),
                option.host_level,
                option.host_name,
                bytes.as_ptr().cast(),
                bytes.len() as u32,
            )
        })
    };
    match option.kind {
        // The largest value is `struct ip_mreqn` or `struct ipv6_mreq`.
        Kind::Same => set(&value(length.min(64))?),
        Kind::Flag if option.host_name == LINUX_SO_ACCEPTCONN => Err(ENOPROTOOPT),
        Kind::Flag => set(&i32::from(number()? != 0).to_ne_bytes()),
        Kind::Buffer => match number()? {
            ..1 => Err(EINVAL),
            size => set(&size.to_ne_bytes()),
        },
        Kind::Time => {
            let bytes = value(16)?;
            let (seconds, micros) = (word(&bytes, 0) as i64, half(&bytes, 8) as i32);
            if seconds < 0 || !(0..1_000_000).contains(&micros) {
                return Err(EDOM);
            }
            let time = [seconds, micros.into()];
            // Not between a short limit and the old one.
            let _limits = lock_socket(&socket.limits);
            set(&time.map(i64::to_ne_bytes).concat())
        }
        Kind::Linger(units) => {
            let bytes = value(8)?;
            // xnu keeps the time as a short.
            let time = i32::from(half(&bytes, 4) as i16).max(0);
            let seconds = (time + units - 1) / units;
            set(&[half(&bytes, 0) as i32, seconds]
                .map(i32::to_ne_bytes)
                .concat())
        }
        Kind::Error | Kind::Waiting { .. } => Err(ENOPROTOOPT),
        Kind::Kept(on) => {
            let number = number()?;
            let kept = on.map_or(number, |on| if number == 0 { 0 } else { on });
            lock_socket(&socket.options).value.insert(name, kept);
            Ok(0)
        }
    }
}

/// `getsockopt(socket, level, name, value, length)`.
fn get_option(cpu: &Guest, socket: &Socket) -> Result<u64, i32> {
    let (level, name) = (cpu.x(1) as u32, cpu.x(2) as u32);
    let (pointer, length_pointer) = (cpu.x(3), cpu.x(4));
    let mut length = [0; 4];
    if pointer != 0 {
        read_guest(cpu, length_pointer, &mut length)?;
    }
    let room = u32::from_le_bytes(length) as usize;
    let value = if socket.domain == AF_UNIX && level == IPPROTO_IP {
        peer_option(socket, name)?
    } else {
        option_value(socket, find_option(socket, level, name)?, room)?
    };
    let count = value.len().min(room);
    if pointer != 0 {
        write_guest(cpu, pointer, &value[..count])?;
    }
    write_guest(cpu, length_pointer, &(count as u32).to_le_bytes())
}

fn option_value(socket: &Socket, option: &SocketOption, room: usize) -> Result<Vec<u8>, i32> {
    let number = || host_option(socket.fd(), option.host_level, option.host_name);
    let numbers = |numbers: &[i32]| numbers.iter().flat_map(|n| n.to_le_bytes()).collect();
    Ok(match option.kind {
        Kind::Same => {
            let mut value = vec![0; room.min(64)];
            let mut length = value.len() as u32;
            // SAFETY: the value has the length that the call gets.
            result(unsafe {
                getsockopt(
                    socket.fd(),
                    option.host_level,
                    option.host_name,
                    value.as_mut_ptr().cast(),
                    &mut length,
                )
            })?;
            value.truncate(length as usize);
            value
        }
        Kind::Flag => numbers(&[if number()? == 0 {
            0
        } else {
            option.name as i32
        }]),
        Kind::Buffer => numbers(&[number()? / 2]),
        Kind::Time => {
            let _limits = lock_socket(&socket.limits);
            let [seconds, micros] = host_time(socket.fd(), option.host_name);
            [seconds, micros].map(i64::to_le_bytes).concat()
        }
        Kind::Linger(units) => {
            let (mut value, mut length) = ([0i32; 2], 8u32);
            // SAFETY: as above.
            result(unsafe {
                getsockopt(
                    socket.fd(),
                    option.host_level,
                    option.host_name,
                    value.as_mut_ptr().cast(),
                    &mut length,
                )
            })?;
            numbers(&[value[0], value[1].saturating_mul(units)])
        }
        Kind::Error => numbers(&[match number()? {
            0 => 0,
            error => socket_error(io::Error::from_raw_os_error(error)),
        }]),
        Kind::Waiting { to_send: false } => numbers(&[pipe_available_bytes(socket.fd()) as i32]),
        Kind::Waiting { to_send: true } => {
            let mut count = 0i32;
            // SAFETY: the request writes one number.
            host_result(unsafe { ioctl(socket.fd(), LINUX_SIOCOUTQ, &mut count) })?;
            numbers(&[count])
        }
        Kind::Kept(_) => numbers(&[socket.kept_option(option.name)]),
    })
}

/// Who is on the other side of a Unix socket: LOCAL_PEERCRED, LOCAL_PEERPID and
/// LOCAL_PEEREPID.
fn peer_option(socket: &Socket, name: u32) -> Result<Vec<u8>, i32> {
    const NOT_CONNECTED: i32 = 57; // ENOTCONN
    const XUCRED_SIZE: usize = 76;
    if !(1..=3).contains(&name) {
        return Err(ENOPROTOOPT);
    }
    // struct ucred: a process, a user and a group.
    let (mut peer, mut length) = ([0u32; 3], 12u32);
    // SAFETY: the value has the length that the call gets.
    result(unsafe {
        getsockopt(
            socket.fd(),
            LINUX_SOL_SOCKET,
            LINUX_SO_PEERCRED,
            peer.as_mut_ptr().cast(),
            &mut length,
        )
    })?;
    if peer[0] == 0 {
        return Err(NOT_CONNECTED);
    }
    if name != 1 {
        return Ok(peer[0].to_le_bytes().to_vec());
    }
    // struct xucred: version 0, the user, how many groups, and room for 16.
    let mut credentials = [0, peer[1], 1, peer[2]].map(u32::to_le_bytes).concat();
    credentials.resize(XUCRED_SIZE, 0);
    Ok(credentials)
}
