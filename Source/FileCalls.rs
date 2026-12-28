//! File system calls about names, attributes, locks and readiness.
//! `Syscalls.rs` has the descriptors themselves, reading, writing and memory.
//!
//! The rules come from xnu `bsd/vfs/vfs_syscalls.c`, `bsd/kern/kern_descrip.c`
//! and `bsd/kern/sys_generic.c`, and the numbers from `bsd/sys/fcntl.h`,
//! `bsd/sys/attr.h` and `bsd/sys/poll.h`.

use std::ffi::{CString, OsStr, c_char, c_int, c_uint};
use std::fs;
use std::io;
use std::mem::ManuallyDrop;
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, FileExt, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::Ordering;
use std::time::Duration;

use super::extended_attributes::{
    self, DARWIN_FGETXATTR, DARWIN_FLISTXATTR, DARWIN_FREMOVEXATTR, DARWIN_FSETXATTR,
    DARWIN_GETXATTR, DARWIN_LISTXATTR, DARWIN_REMOVEXATTR, DARWIN_SETXATTR,
};
use super::{
    EACCES, EAGAIN, EBADF, EFAULT, EINTR, EINVAL, EMFILE, ENOENT, ENOTDIR, ENOTSUP, EPERM, ESPIPE,
    GuestFd, LINUX_EISDIR, MAX_IO_COUNT, O_ACCMODE, O_APPEND, O_NONBLOCK, O_RDONLY, O_RDWR,
    O_WRONLY, PATH_MAX, SyscallTable, borrow_host_file, encode_stat, map_io_error, map_stat_error,
    pipe_available_bytes, raise_sigpipe, read, read_guest_path, sockets, stat_from_metadata, write,
};
use crate::machine::{Guest, POLLERR, POLLIN, POLLOUT, PollFd, Polled, lock};
use crate::signals::ERESTART;

pub const DARWIN_LINK: u64 = 9;
pub const DARWIN_CHDIR: u64 = 12;
pub const DARWIN_FCHDIR: u64 = 13;
pub const DARWIN_CHMOD: u64 = 15;
pub const DARWIN_CHOWN: u64 = 16;
pub const DARWIN_ACCESS: u64 = 33;
pub const DARWIN_SYMLINK: u64 = 57;
pub const DARWIN_READLINK: u64 = 58;
pub const DARWIN_UMASK: u64 = 60;
pub const DARWIN_FCNTL: u64 = 92;
pub const DARWIN_FSYNC: u64 = 95;
pub const DARWIN_READV: u64 = 120;
pub const DARWIN_FLOCK: u64 = 131;
pub const DARWIN_MKFIFO: u64 = 132;
pub const DARWIN_WRITEV: u64 = 121;
pub const DARWIN_FCHOWN: u64 = 123;
pub const DARWIN_FCHMOD: u64 = 124;
pub const DARWIN_RMDIR: u64 = 137;
pub const DARWIN_UTIMES: u64 = 138;
pub const DARWIN_FUTIMES: u64 = 139;
pub const DARWIN_PREAD: u64 = 153;
pub const DARWIN_PWRITE: u64 = 154;
pub const DARWIN_LSTAT: u64 = 190;
pub const DARWIN_TRUNCATE: u64 = 200;
pub const DARWIN_FTRUNCATE: u64 = 201;
pub const DARWIN_SETATTRLIST: u64 = 221;
pub const DARWIN_FSETATTRLIST: u64 = 229;
pub const DARWIN_POLL: u64 = 230;
pub const DARWIN_SELECT: u64 = 93;
pub const DARWIN_PSELECT: u64 = 394;
pub const DARWIN_LSTAT64: u64 = 340;
pub const DARWIN_STATFS64: u64 = 345;
pub const DARWIN_FSTATFS64: u64 = 346;
pub const DARWIN_RENAMEAT: u64 = 465;
pub const DARWIN_FACCESSAT: u64 = 466;
pub const DARWIN_FCHMODAT: u64 = 467;
pub const DARWIN_FCHOWNAT: u64 = 468;
pub const DARWIN_FSTATAT: u64 = 469;
pub const DARWIN_FSTATAT64: u64 = 470;
pub const DARWIN_LINKAT: u64 = 471;
pub const DARWIN_UNLINKAT: u64 = 472;
pub const DARWIN_READLINKAT: u64 = 473;
pub const DARWIN_SYMLINKAT: u64 = 474;
pub const DARWIN_MKDIRAT: u64 = 475;
pub const DARWIN_RENAMEATX_NP: u64 = 488;
pub const DARWIN_SETATTRLISTAT: u64 = 524;

/// Stands for the current folder, in calls that take a folder's descriptor.
pub(super) const AT_FDCWD: u64 = -2i64 as u64;
const AT_EACCESS: u32 = 0x10;
const AT_SYMLINK_NOFOLLOW: u32 = 0x20;
const AT_SYMLINK_FOLLOW: u32 = 0x40;
const AT_REMOVEDIR: u32 = 0x80;
const AT_REALDEV: u32 = 0x200;
const LINUX_AT_EACCESS: c_int = 0x200;
const LINUX_AT_SYMLINK_FOLLOW: c_int = 0x400;
// Flags of renameatx_np, and of Linux's renameat2.
const RENAME_SWAP: u32 = 0x2;
const RENAME_EXCL: u32 = 0x4;
const LINUX_RENAME_NOREPLACE: c_uint = 1;
const LINUX_RENAME_EXCHANGE: c_uint = 2;

// fcntl(2) commands.
const F_DUPFD: u32 = 0;
const F_GETFD: u32 = 1;
const F_SETFD: u32 = 2;
const F_GETFL: u32 = 3;
const F_SETFL: u32 = 4;
const F_GETLK: u32 = 7;
const F_SETLK: u32 = 8;
const F_SETLKW: u32 = 9;
const F_RDADVISE: u32 = 44;
const F_RDAHEAD: u32 = 45;
const F_NOCACHE: u32 = 48;
const F_GETPATH: u32 = 50;
const F_FULLFSYNC: u32 = 51;
const F_DUPFD_CLOEXEC: u32 = 67;
const F_BARRIERFSYNC: u32 = 85;
const FD_CLOEXEC: u64 = 1;

// Requests of ioctl (xnu bsd/sys/filio.h).
const FIOCLEX: u32 = 0x2000_6601;
const FIONCLEX: u32 = 0x2000_6602;
const FIONREAD: u32 = 0x4004_667f;
const FIONBIO: u32 = 0x8004_667e;

// flock(2).
const LOCK_NB: u32 = 4;
// Lock types have other numbers on Linux: read 0, write 1, unlock 2.
const F_RDLCK: i16 = 1;
const F_UNLCK: i16 = 2;
const F_WRLCK: i16 = 3;
const LINUX_F_UNLCK: i16 = 2;
/// How often a waiting lock tries again. The host's own waiting lock could not
/// be interrupted by the end of the process.
const LOCK_RETRY: Duration = Duration::from_millis(5);

// Linux fcntl(2) commands and flags.
const LINUX_F_GETFL: c_int = 3;
const LINUX_F_SETFL: c_int = 4;
const LINUX_F_GETLK: c_int = 5;
const LINUX_F_SETLK: c_int = 6;
const LINUX_O_APPEND: c_int = 0o2000;
const LINUX_O_NONBLOCK: c_int = 0o4000;

// Attributes that setattrlist can change here, in the order of the buffer.
const ATTR_BIT_MAP_COUNT: u16 = 5;
const ATTR_CMN_MODTIME: u32 = 0x400;
const ATTR_CMN_ACCTIME: u32 = 0x1000;
const FSOPT_NOFOLLOW: u64 = 1;

// The poll events that both systems have. Darwin's POLLWRNORM is POLLOUT, and
// POLLWRBAND has another number on Linux.
const POLLPRI: i16 = 0x2;
const POLLHUP: i16 = 0x10;
const POLL_SAME: i16 = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x40 | 0x80;
const POLLWRBAND: i16 = 0x100;
const LINUX_POLLWRBAND: i16 = 0x200;
const POLLNVAL: i16 = 0x20;
const OPEN_MAX: u64 = 10240;
const IOV_MAX: u64 = 1024;

const LINUX_AT_FDCWD: c_int = -100;
const LINUX_AT_SYMLINK_NOFOLLOW: c_int = 0x100;
const LINUX_UTIME_OMIT: i64 = (1 << 30) - 2;
const LINUX_UTIME_NOW: i64 = (1 << 30) - 1;

/// Linux `struct timespec`.
#[repr(C)]
#[derive(Clone, Copy)]
struct Timespec {
    seconds: i64,
    nanoseconds: i64,
}

const OMIT: Timespec = Timespec {
    seconds: 0,
    nanoseconds: LINUX_UTIME_OMIT,
};
const NOW: Timespec = Timespec {
    seconds: 0,
    nanoseconds: LINUX_UTIME_NOW,
};

/// Linux `struct flock` for 64-bit programs.
#[repr(C)]
struct HostLock {
    kind: i16,
    whence: i16,
    start: i64,
    length: i64,
    process: i32,
}

/// A file named by its path or by a descriptor.
enum Target {
    Path { path: CString, follow: bool },
    Descriptor(RawFd),
}

impl SyscallTable {
    /// The calls that may wait. They use the table only for a moment. `None`
    /// for other numbers.
    pub(super) fn waiting_file_call(
        table: &Mutex<Self>,
        cpu: &Guest,
        number: u64,
    ) -> Option<Result<u64, i32>> {
        Some(match number {
            DARWIN_POLL => poll(table, cpu),
            DARWIN_SELECT => select(table, cpu, timeval(cpu, cpu.x(4))),
            DARWIN_PSELECT => pselect(table, cpu),
            DARWIN_READV | DARWIN_WRITEV => vector_call(table, cpu, number == DARWIN_READV),
            DARWIN_FCNTL if cpu.x(1) as u32 == F_SETLKW => wait_for_lock(table, cpu, Self::fcntl),
            DARWIN_FLOCK if cpu.x(1) as u32 & LOCK_NB == 0 => {
                wait_for_lock(table, cpu, |table, cpu| table.flock(cpu))
            }
            _ => return None,
        })
    }

    /// Take, change or give back a lock on a whole file, without waiting. The
    /// operations have the same numbers on both systems.
    fn flock(&self, cpu: &Guest) -> Result<u64, i32> {
        let guest = self.fds.get(&fd_argument(cpu)).ok_or(EBADF)?;
        if !guest.is_file() {
            return Err(ENOTSUP);
        }
        let operation = cpu.x(1) as u32 | LOCK_NB;
        // SAFETY: the call takes no pointers.
        host_result(unsafe { host_flock(guest.host_file().as_raw_fd(), operation as c_int) })
    }

    /// A path that starts in the folder of a descriptor, unless it is absolute.
    /// Linux leads from `/proc/self/fd` to the open folder itself, also if it has
    /// another name by now.
    pub(super) fn path_at(&self, cpu: &Guest, folder: u64, address: u64) -> Result<PathBuf, i32> {
        let path = guest_path(cpu, address)?;
        if folder as u32 == AT_FDCWD as u32 || path.is_absolute() {
            return Ok(path);
        }
        let guest = self.fds.get(&u64::from(folder as u32)).ok_or(EBADF)?;
        let file = guest.host_file();
        if !file.metadata().map_err(map_io_error)?.is_dir() {
            return Err(ENOTDIR);
        }
        Ok(Path::new(&format!("/proc/self/fd/{}", file.as_raw_fd())).join(path))
    }

    /// The calls whose paths start in the folder of a descriptor, except `openat`.
    fn call_at(&self, cpu: &Guest, number: u64) -> Result<u64, i32> {
        // Each call takes only some flags. The others that xnu knows would limit
        // where a path may lead, which is not checked here.
        let flags = |register: u32, allowed: u32| match cpu.x(register) as u32 {
            flags if flags & !allowed == 0 => Ok(flags),
            _ => Err(EINVAL),
        };
        let first = || self.path_at(cpu, cpu.x(0), cpu.x(1));
        let second = || self.path_at(cpu, cpu.x(2), cpu.x(3));
        match number {
            DARWIN_RENAMEAT => done(fs::rename(first()?, second()?)),
            DARWIN_RENAMEATX_NP => {
                let host = match flags(4, RENAME_SWAP | RENAME_EXCL)? {
                    0 => 0,
                    RENAME_SWAP => LINUX_RENAME_EXCHANGE,
                    RENAME_EXCL => LINUX_RENAME_NOREPLACE,
                    _ => return Err(EINVAL),
                };
                let (from, to) = (c_string(first()?)?, c_string(second()?)?);
                let (from, to) = (from.as_ptr(), to.as_ptr());
                // SAFETY: both paths are C strings.
                host_result(unsafe { renameat2(LINUX_AT_FDCWD, from, LINUX_AT_FDCWD, to, host) })
            }
            DARWIN_FACCESSAT => {
                let flags = flags(3, AT_EACCESS | AT_SYMLINK_NOFOLLOW)?;
                let host = host_flag(flags, AT_EACCESS, LINUX_AT_EACCESS)
                    | host_flag(flags, AT_SYMLINK_NOFOLLOW, LINUX_AT_SYMLINK_NOFOLLOW);
                let path = c_string(first()?)?;
                let mode = cpu.x(2) as c_int & 7;
                // SAFETY: `path` is a C string.
                host_result(unsafe { faccessat(LINUX_AT_FDCWD, path.as_ptr(), mode, host) })
            }
            DARWIN_FCHMODAT => {
                let flags = flags(3, AT_SYMLINK_NOFOLLOW)?;
                let host = host_flag(flags, AT_SYMLINK_NOFOLLOW, LINUX_AT_SYMLINK_NOFOLLOW);
                let path = c_string(first()?)?;
                let mode = cpu.x(2) as u32 & 0o7777;
                // SAFETY: `path` is a C string.
                host_result(unsafe { fchmodat(LINUX_AT_FDCWD, path.as_ptr(), mode, host) })
            }
            DARWIN_FCHOWNAT => {
                let (user, group) = (owner(cpu.x(2)), owner(cpu.x(3)));
                done(match flags(4, AT_SYMLINK_NOFOLLOW)? {
                    0 => std::os::unix::fs::chown(first()?, user, group),
                    _ => std::os::unix::fs::lchown(first()?, user, group),
                })
            }
            DARWIN_FSTATAT | DARWIN_FSTATAT64 => {
                let flags = flags(3, AT_SYMLINK_NOFOLLOW | AT_REALDEV)?;
                let follow = flags & AT_SYMLINK_NOFOLLOW == 0;
                status(cpu, &first()?, cpu.x(2), follow, number == DARWIN_FSTATAT64)
            }
            DARWIN_LINKAT => {
                let flags = flags(4, AT_SYMLINK_FOLLOW)?;
                let host = host_flag(flags, AT_SYMLINK_FOLLOW, LINUX_AT_SYMLINK_FOLLOW);
                let (from, to) = (c_string(first()?)?, c_string(second()?)?);
                let (from, to) = (from.as_ptr(), to.as_ptr());
                // SAFETY: both paths are C strings.
                host_result(unsafe { linkat(LINUX_AT_FDCWD, from, LINUX_AT_FDCWD, to, host) })
            }
            DARWIN_UNLINKAT => match flags(2, AT_REMOVEDIR)? {
                0 => unlink(&first()?),
                _ => done(fs::remove_dir(first()?)),
            },
            DARWIN_READLINKAT => read_link(cpu, &first()?, cpu.x(2), cpu.x(3) as usize),
            DARWIN_SYMLINKAT => {
                let target = guest_path(cpu, cpu.x(0))?;
                let link = self.path_at(cpu, cpu.x(1), cpu.x(2))?;
                done(std::os::unix::fs::symlink(target, link))
            }
            DARWIN_MKDIRAT => done(
                fs::DirBuilder::new()
                    .mode(cpu.x(2) as u32 & 0o777)
                    .create(first()?),
            ),
            _ => {
                let path = c_string(first()?)?;
                let follow = cpu.x(5) & FSOPT_NOFOLLOW == 0;
                set_times(&Target::Path { path, follow }, read_attributes(cpu, 2)?)
            }
        }
    }

    pub(super) fn file_call(&mut self, cpu: &Guest, number: u64) -> Option<Result<u64, i32>> {
        Some(match number {
            DARWIN_LINK => two_paths(cpu, fs::hard_link),
            DARWIN_SYMLINK => two_paths(cpu, std::os::unix::fs::symlink),
            DARWIN_CHDIR => one_path(cpu, std::env::set_current_dir),
            DARWIN_RMDIR => one_path(cpu, fs::remove_dir),
            DARWIN_CHMOD => one_path(cpu, |path| {
                fs::set_permissions(path, fs::Permissions::from_mode(cpu.x(1) as u32 & 0o7777))
            }),
            DARWIN_CHOWN => one_path(cpu, |path| {
                std::os::unix::fs::chown(path, owner(cpu.x(1)), owner(cpu.x(2)))
            }),
            DARWIN_TRUNCATE => truncate(cpu),
            DARWIN_MKFIFO => c_path(cpu, cpu.x(0)).and_then(|path| {
                // SAFETY: `path` is a C string. The host applies its umask.
                host_result(unsafe { mkfifo(path.as_ptr(), cpu.x(1) as u32 & 0o7777) })
            }),
            DARWIN_ACCESS => access(cpu),
            DARWIN_READLINK => guest_path(cpu, cpu.x(0))
                .and_then(|path| read_link(cpu, &path, cpu.x(1), cpu.x(2) as u32 as usize)),
            // SAFETY: umask cannot fail.
            DARWIN_UMASK => Ok(unsafe { umask(cpu.x(0) as u32 & 0o777) }.into()),
            DARWIN_LSTAT | DARWIN_LSTAT64 => guest_path(cpu, cpu.x(0))
                .and_then(|path| status(cpu, &path, cpu.x(1), false, number == DARWIN_LSTAT64)),
            DARWIN_STATFS64 => guest_path(cpu, cpu.x(0)).and_then(|path| statfs(cpu, &path)),
            DARWIN_UTIMES => target_path(cpu, cpu.x(0), true)
                .and_then(|target| set_times(&target, read_timevals(cpu, cpu.x(1))?)),
            DARWIN_SETATTRLIST => target_path(cpu, cpu.x(0), cpu.x(4) & FSOPT_NOFOLLOW == 0)
                .and_then(|target| set_times(&target, read_attributes(cpu, 1)?)),
            DARWIN_GETXATTR | DARWIN_SETXATTR | DARWIN_REMOVEXATTR | DARWIN_LISTXATTR => {
                c_path(cpu, cpu.x(0)).and_then(|path| {
                    let file = extended_attributes::File::Path(path);
                    extended_attributes::call(cpu, number, &file)
                })
            }

            DARWIN_FSTATFS64 | DARWIN_FCHDIR | DARWIN_FSYNC | DARWIN_FCHOWN | DARWIN_FCHMOD
            | DARWIN_FUTIMES | DARWIN_FTRUNCATE | DARWIN_FSETATTRLIST | DARWIN_PREAD
            | DARWIN_PWRITE | DARWIN_FGETXATTR | DARWIN_FSETXATTR | DARWIN_FREMOVEXATTR
            | DARWIN_FLISTXATTR => self.descriptor_call(cpu, number),
            DARWIN_FCNTL => self.fcntl(cpu),
            DARWIN_FLOCK => self.flock(cpu),
            DARWIN_RENAMEAT..=DARWIN_MKDIRAT | DARWIN_RENAMEATX_NP | DARWIN_SETATTRLISTAT => {
                self.call_at(cpu, number)
            }
            _ => return None,
        })
    }

    /// Calls whose first argument is a descriptor of a file or directory.
    fn descriptor_call(&self, cpu: &Guest, number: u64) -> Result<u64, i32> {
        let guest = self.fds.get(&fd_argument(cpu)).ok_or(EBADF)?;
        let file = guest.host_file();
        let fd = file.as_raw_fd();
        // xnu looks for a vnode here.
        if !guest.is_file() {
            return Err(match number {
                DARWIN_PREAD | DARWIN_PWRITE => ESPIPE,
                DARWIN_FSTATFS64 => EINVAL,
                _ => ENOTSUP,
            });
        }
        match number {
            DARWIN_FSTATFS64 => statfs(cpu, Path::new(&format!("/proc/self/fd/{fd}"))),
            // SAFETY: the call takes no pointers.
            DARWIN_FCHDIR => host_result(unsafe { fchdir(fd) }),
            DARWIN_FSYNC => done(file.sync_all()),
            DARWIN_FCHOWN => done(std::os::unix::fs::fchown(
                &*file,
                owner(cpu.x(1)),
                owner(cpu.x(2)),
            )),
            DARWIN_FCHMOD => {
                done(file.set_permissions(fs::Permissions::from_mode(cpu.x(1) as u32 & 0o7777)))
            }
            DARWIN_FTRUNCATE => {
                let length = u64::try_from(cpu.x(1) as i64).map_err(|_| EINVAL)?;
                done(file.set_len(length))
            }
            DARWIN_FUTIMES => set_times(&Target::Descriptor(fd), read_timevals(cpu, cpu.x(1))?),
            DARWIN_FSETATTRLIST => set_times(&Target::Descriptor(fd), read_attributes(cpu, 1)?),
            DARWIN_FGETXATTR | DARWIN_FSETXATTR | DARWIN_FREMOVEXATTR | DARWIN_FLISTXATTR => {
                // The number before each is the call for a path.
                let file = extended_attributes::File::Descriptor(fd);
                extended_attributes::call(cpu, number - 1, &file)
            }
            _ => self.positioned_io(cpu, guest, number == DARWIN_PREAD),
        }
    }

    /// `pread` and `pwrite`, which leave the file offset alone.
    fn positioned_io(&self, cpu: &Guest, guest: &GuestFd, reading: bool) -> Result<u64, i32> {
        let (address, count) = (cpu.x(1), cpu.x(2));
        if count > MAX_IO_COUNT {
            return Err(EINVAL);
        }
        let allowed = match guest {
            GuestFd::File(open) if reading => open.readable,
            GuestFd::File(open) => open.writable,
            GuestFd::Stdin => reading,
            _ => !reading,
        };
        if !allowed {
            return Err(EBADF);
        }
        let start = u64::try_from(cpu.x(3) as i64).map_err(|_| EINVAL)?;
        let file = guest.host_file();
        let mut buffer = vec![0; count.min(super::IO_CHUNK as u64) as usize];
        let mut total = 0;
        while total < count {
            let size = (count - total).min(buffer.len() as u64) as usize;
            let at = address.checked_add(total).ok_or(EFAULT)?;
            let position = start.checked_add(total).ok_or(EINVAL)?;
            let moved = if reading {
                file.read_at(&mut buffer[..size], position)
            } else if cpu.read(at, &mut buffer[..size]) {
                file.write_at(&buffer[..size], position)
            } else {
                return Err(EFAULT);
            };
            let moved = match moved {
                Ok(moved) => moved,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) if total > 0 => break,
                Err(error) => return Err(map_io_error(error)),
            };
            if reading && !cpu.write(at, &buffer[..moved]) {
                return Err(EFAULT);
            }
            total += moved as u64;
            if moved < size {
                break;
            }
        }
        Ok(total)
    }

    /// The requests of ioctl that every kind of descriptor knows. Three of them
    /// do the same as `fcntl`.
    pub(super) fn file_ioctl(&mut self, cpu: &Guest) -> Option<Result<u64, i32>> {
        let fd = fd_argument(cpu);
        let request = cpu.x(1) as u32;
        if !matches!(request, FIOCLEX | FIONCLEX | FIONREAD | FIONBIO) {
            return None;
        }
        let Some(guest) = self.fds.get(&fd) else {
            return Some(Err(EBADF));
        };
        Some(match request {
            FIOCLEX => {
                self.close_on_exec.insert(fd);
                Ok(0)
            }
            FIONCLEX => {
                self.close_on_exec.remove(&fd);
                Ok(0)
            }
            FIONREAD => {
                let count = match guest {
                    GuestFd::Pipe(end) => end.buffered(&lock(&end.state)) as i64,
                    _ => pipe_available_bytes(guest.host_file().as_raw_fd()),
                };
                write_guest(cpu, cpu.x(2), &(count as i32).to_le_bytes())
            }
            _ => {
                let mut on = [0u8; 4];
                read_guest(cpu, cpu.x(2), &mut on).and_then(|()| {
                    let flags = status_flags(guest)? & !O_NONBLOCK;
                    let nonblocking = if on == [0; 4] { 0 } else { O_NONBLOCK };
                    set_status_flags(guest, flags | nonblocking)
                })
            }
        })
    }

    fn fcntl(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let fd = fd_argument(cpu);
        let (command, argument) = (cpu.x(1) as u32, cpu.x(2));
        let guest = self.fds.get(&fd).ok_or(EBADF)?;
        let file = guest.host_file();
        match command {
            F_DUPFD | F_DUPFD_CLOEXEC => {
                let lowest = u64::from(argument as u32);
                if argument as i32 <= -1 || lowest >= self.nofile_limit {
                    return Err(EINVAL);
                }
                let copy = guest.duplicate();
                let new = (lowest..self.nofile_limit)
                    .find(|fd| !self.fds.contains_key(fd))
                    .ok_or(EMFILE)?;
                self.fds.insert(new, copy);
                if command == F_DUPFD_CLOEXEC {
                    self.close_on_exec.insert(new);
                }
                Ok(new)
            }
            // Only an exec looks at the flag.
            F_GETFD => Ok(self.close_on_exec.contains(&fd).into()),
            F_SETFD => {
                if argument & FD_CLOEXEC != 0 {
                    self.close_on_exec.insert(fd);
                } else {
                    self.close_on_exec.remove(&fd);
                }
                Ok(0)
            }
            F_GETFL => Ok(status_flags(guest)?.into()),
            F_SETFL => set_status_flags(guest, argument as u32),
            F_GETLK | F_SETLK | F_SETLKW => match guest {
                guest if !guest.is_file() => Err(EBADF),
                _ => record_lock(cpu, guest, command, argument),
            },
            F_GETPATH => {
                let path = fs::read_link(format!("/proc/self/fd/{}", file.as_raw_fd()))
                    .map_err(map_io_error)?;
                let mut path = path.into_os_string().into_encoded_bytes();
                if !guest.is_file() || !path.starts_with(b"/") {
                    return Err(EBADF);
                }
                path.push(0);
                // The caller's buffer has room for MAXPATHLEN bytes.
                if path.len() > PATH_MAX {
                    return Err(super::ENAMETOOLONG);
                }
                write_guest(cpu, argument, &path)
            }
            F_FULLFSYNC | F_BARRIERFSYNC => done(file.sync_all()),
            // Advice about caching.
            F_RDADVISE | F_RDAHEAD | F_NOCACHE => Ok(0),
            _ => Err(EINVAL),
        }
    }
}

impl GuestFd {
    /// The host file of a descriptor, which this must not close.
    pub(super) fn host_file(&self) -> ManuallyDrop<fs::File> {
        borrow_host_file(match self {
            Self::Stdin => 0,
            Self::Stdout => 1,
            Self::Stderr => 2,
            Self::File(open) => open.file.as_raw_fd(),
            Self::Pipe(end) => end.file.as_raw_fd(),
            Self::Socket(socket) => socket.file.as_raw_fd(),
            Self::Queue(queue) => queue.file().as_raw_fd(),
        })
    }

    /// True if a call must fail with EAGAIN instead of waiting.
    fn is_nonblocking(&self) -> bool {
        match self {
            Self::Pipe(end) => end.nonblocking.load(Ordering::Relaxed),
            _ => is_nonblocking(&self.host_file()),
        }
    }
}

pub(super) fn is_nonblocking(file: &fs::File) -> bool {
    host_flags(file.as_raw_fd()) & LINUX_O_NONBLOCK != 0
}

pub(super) fn host_flags(fd: RawFd) -> c_int {
    // SAFETY: F_GETFL takes no argument. The result of a bad descriptor is
    // -1, which the call that follows reports.
    match unsafe { fcntl(fd, LINUX_F_GETFL) } {
        -1 => 0,
        flags => flags,
    }
}

fn status_flags(guest: &GuestFd) -> Result<u32, i32> {
    let access = match guest {
        GuestFd::Stdin => O_RDONLY,
        GuestFd::Stdout | GuestFd::Stderr => O_WRONLY,
        GuestFd::Pipe(end) if end.is_read => O_RDONLY,
        GuestFd::Pipe(_) => O_WRONLY,
        GuestFd::Socket(_) | GuestFd::Queue(_) => O_RDWR,
        GuestFd::File(open) => match (open.readable, open.writable) {
            (true, true) => O_RDWR,
            (false, true) => O_WRONLY,
            _ => O_RDONLY,
        },
    };
    let mut flags = access & O_ACCMODE;
    if guest.is_nonblocking() {
        flags |= O_NONBLOCK;
    }
    if host_flags(guest.host_file().as_raw_fd()) & LINUX_O_APPEND != 0 {
        flags |= O_APPEND;
    }
    Ok(flags)
}

/// O_NONBLOCK and O_APPEND can change. As on macOS, that also counts for other
/// programs that share the open file, such as the shell with its terminal.
fn set_status_flags(guest: &GuestFd, flags: u32) -> Result<u64, i32> {
    let nonblocking = flags & O_NONBLOCK != 0;
    if let GuestFd::Pipe(end) = guest {
        // The host pipe never blocks. Our own code waits for it.
        end.nonblocking.store(nonblocking, Ordering::Relaxed);
        return Ok(0);
    }
    let fd = guest.host_file().as_raw_fd();
    let mut host = host_flags(fd) & !(LINUX_O_NONBLOCK | LINUX_O_APPEND);
    if nonblocking {
        host |= LINUX_O_NONBLOCK;
    }
    if flags & O_APPEND != 0 {
        host |= LINUX_O_APPEND;
    }
    // SAFETY: F_SETFL takes a number.
    host_result(unsafe { fcntl(fd, LINUX_F_SETFL, host) })
}

/// Record locks. `struct flock` is {start, length, pid, type, whence} on
/// macOS.
fn record_lock(cpu: &Guest, guest: &GuestFd, command: u32, address: u64) -> Result<u64, i32> {
    let mut bytes = [0u8; 24];
    read_guest(cpu, address, &mut bytes)?;
    let word = |at: usize| i64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"));
    let half = |at: usize| i16::from_le_bytes([bytes[at], bytes[at + 1]]);
    let mut request = HostLock {
        kind: match half(20) {
            F_RDLCK => 0,
            F_WRLCK => 1,
            F_UNLCK => LINUX_F_UNLCK,
            _ => return Err(EINVAL),
        },
        whence: match half(22) {
            whence @ 0..=2 => whence,
            _ => return Err(EINVAL),
        },
        start: word(0),
        length: word(8),
        process: 0,
    };
    let host_command = if command == F_GETLK {
        LINUX_F_GETLK
    } else {
        LINUX_F_SETLK
    };
    // SAFETY: `request` has the layout of the host's struct.
    let result = unsafe { fcntl(guest.host_file().as_raw_fd(), host_command, &mut request) };
    match host_result(result) {
        // Linux may also say EACCES for a range that another process locked.
        Err(EACCES) => return Err(EAGAIN),
        Err(errno) => return Err(errno),
        Ok(_) if command != F_GETLK => return Ok(0),
        Ok(_) => {}
    }
    let kind = match request.kind {
        0 => F_RDLCK,
        1 => F_WRLCK,
        // Nobody holds it: only the type changes.
        _ => return write_guest(cpu, address + 20, &F_UNLCK.to_le_bytes()),
    };
    bytes[..8].copy_from_slice(&request.start.to_le_bytes());
    bytes[8..16].copy_from_slice(&request.length.to_le_bytes());
    bytes[16..20].copy_from_slice(&request.process.to_le_bytes());
    bytes[20..22].copy_from_slice(&kind.to_le_bytes());
    bytes[22..24].copy_from_slice(&request.whence.to_le_bytes());
    write_guest(cpu, address, &bytes)
}

fn poll(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let (address, count, timeout) = (cpu.x(0), u64::from(cpu.x(1) as u32), cpu.x(2) as i32);
    if count > OPEN_MAX {
        return Err(EINVAL);
    }
    let mut bytes = vec![0u8; count as usize * 8];
    read_guest(cpu, address, &mut bytes)?;

    // Copies of the descriptors keep the files open while we wait.
    let mut files = Vec::new();
    let mut fds = Vec::new();
    let mut result = 0;
    for entry in bytes.chunks_exact_mut(8) {
        let fd = i32::from_le_bytes(entry[..4].try_into().expect("4 bytes"));
        let events = i16::from_le_bytes([entry[4], entry[5]]);
        entry[6..8].fill(0);
        let mut host = PollFd {
            fd: -1,
            events: events & POLL_SAME,
            revents: 0,
        };
        if events & POLLWRBAND != 0 {
            host.events |= LINUX_POLLWRBAND;
        }
        if let Ok(fd) = u64::try_from(fd) {
            match lock(table).descriptor(fd) {
                Ok(file) => {
                    host.fd = file.host_file().as_raw_fd();
                    files.push(file);
                }
                Err(_) => {
                    entry[6..8].copy_from_slice(&POLLNVAL.to_le_bytes());
                    result += 1;
                }
            }
        }
        fds.push(host);
    }

    // A bad descriptor is news already, so do not wait for the others.
    let timeout = match timeout {
        _ if result > 0 => Some(Duration::ZERO),
        -1 => None,
        ..-1 => return Err(EINVAL),
        milliseconds => Some(Duration::from_millis(milliseconds as u64)),
    };
    match cpu.poll(&mut fds, timeout).map_err(map_io_error)? {
        // xnu does not run poll again after a handler.
        Polled::Ended | Polled::Interrupted => return Err(EINTR),
        Polled::Done => {}
    }
    for (entry, host) in bytes.chunks_exact_mut(8).zip(&fds) {
        let mut events = host.revents & POLL_SAME;
        if host.revents & LINUX_POLLWRBAND != 0 {
            events |= POLLWRBAND;
        }
        if events != 0 {
            entry[6..8].copy_from_slice(&events.to_le_bytes());
            result += 1;
        }
    }
    write_guest(cpu, address, &bytes)?;
    Ok(result)
}

/// `pselect(count, reading, writing, exceptions, time, mask)`.
fn pselect(table: &Mutex<SyscallTable>, cpu: &Guest) -> Result<u64, i32> {
    let timeout = timespec(cpu, cpu.x(4))?;
    let mask = match cpu.x(5) {
        0 => None,
        address => {
            let mut mask = [0u8; 4];
            read_guest(cpu, address, &mut mask)?;
            Some(u32::from_le_bytes(mask))
        }
    };
    let signals = &cpu.machine.signals;
    if let Some(mask) = mask {
        signals.wait_with_mask(cpu, mask);
    }
    let result = select(table, cpu, Ok(timeout));
    if mask.is_some() && result != Err(EINTR) {
        signals.end_wait_with_mask(cpu);
    }
    result
}

/// `select(count, reading, writing, exceptions, time)` with sets of one bit for
/// each descriptor. xnu's `select_internal`, on the host's `poll`.
fn select(
    table: &Mutex<SyscallTable>,
    cpu: &Guest,
    timeout: Result<Option<Duration>, i32>,
) -> Result<u64, i32> {
    // What makes a descriptor ready for each set. A closed pipe is, because the
    // call that follows does not wait.
    const READY: [(i16, i16); 3] = [
        (POLLIN, POLLIN | POLLHUP | POLLERR),
        (POLLOUT, POLLOUT | POLLERR),
        (POLLPRI, POLLPRI),
    ];
    let timeout = timeout?;
    let count = u64::try_from(cpu.x(0) as i32).map_err(|_| EINVAL)?;
    let count = count.min(lock(table).nofile_limit) as usize;
    let mut sets = [const { Vec::new() }; 3];
    for (index, set) in sets.iter_mut().enumerate() {
        *set = vec![0u8; count.div_ceil(32) * 4];
        let address = cpu.x(index as u32 + 1);
        if address != 0 {
            read_guest(cpu, address, set)?;
        }
    }

    // Copies of the descriptors keep the files open while we wait.
    let mut files = Vec::new();
    let mut fds = Vec::new();
    for fd in 0..count {
        let (byte, bit) = (fd / 8, 1 << (fd % 8));
        let mut events = 0;
        for (set, (event, _)) in sets.iter().zip(READY) {
            if set[byte] & bit != 0 {
                events |= event;
            }
        }
        if events != 0 {
            let file = lock(table).descriptor(fd as u64)?;
            fds.push(PollFd::new(file.host_file().as_raw_fd(), events));
            files.push((fd, file));
        }
    }
    match cpu.poll(&mut fds, timeout).map_err(map_io_error)? {
        // Like poll, select does not run again after a handler.
        Polled::Ended | Polled::Interrupted => return Err(EINTR),
        Polled::Done => {}
    }

    let mut result = 0;
    for ((fd, _), host) in files.iter().zip(&fds) {
        let (byte, bit) = (fd / 8, 1 << (fd % 8));
        for (set, (_, ready)) in sets.iter_mut().zip(READY) {
            if set[byte] & bit != 0 {
                if host.revents & ready != 0 {
                    result += 1;
                } else {
                    set[byte] &= !bit;
                }
            }
        }
    }
    for (index, set) in sets.iter().enumerate() {
        let address = cpu.x(index as u32 + 1);
        if address != 0 {
            write_guest(cpu, address, set)?;
        }
    }
    Ok(result)
}

/// Two numbers at `address`: whole seconds, and the rest of one. NULL waits
/// without an end.
pub(super) fn timespec(cpu: &Guest, address: u64) -> Result<Option<Duration>, i32> {
    if address == 0 {
        return Ok(None);
    }
    let mut bytes = [0u8; 16];
    read_guest(cpu, address, &mut bytes)?;
    let word = |at: usize| i64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"));
    let seconds = u64::try_from(word(0)).map_err(|_| EINVAL)?;
    match u32::try_from(word(8)) {
        Ok(nanoseconds @ 0..1_000_000_000) => Ok(Some(Duration::new(seconds, nanoseconds))),
        _ => Err(EINVAL),
    }
}

/// The same with microseconds, which have 32 bits.
fn timeval(cpu: &Guest, address: u64) -> Result<Option<Duration>, i32> {
    if address == 0 {
        return Ok(None);
    }
    let mut bytes = [0u8; 12];
    read_guest(cpu, address, &mut bytes)?;
    let seconds = i64::from_le_bytes(bytes[..8].try_into().expect("8 bytes"));
    let microseconds = i32::from_le_bytes(bytes[8..].try_into().expect("4 bytes"));
    let seconds = u64::try_from(seconds).map_err(|_| EINVAL)?;
    match microseconds {
        0..1_000_000 => Ok(Some(Duration::new(seconds, microseconds as u32 * 1000))),
        _ => Err(EINVAL),
    }
}

/// `readv` and `writev`, one buffer after the other.
fn vector_call(table: &Mutex<SyscallTable>, cpu: &Guest, reading: bool) -> Result<u64, i32> {
    let count = u64::from(cpu.x(2) as u32);
    if count == 0 || count > IOV_MAX {
        return Err(EINVAL);
    }
    let mut bytes = vec![0u8; count as usize * 16];
    let file = lock(table).descriptor(fd_argument(cpu))?;
    read_guest(cpu, cpu.x(1), &mut bytes)?;
    let word = |at: usize| u64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"));
    let parts: Vec<(u64, u64)> = (0..bytes.len())
        .step_by(16)
        .map(|at| (word(at), word(at + 8)))
        .collect();
    let all = parts
        .iter()
        .try_fold(0u64, |all, (_, size)| all.checked_add(*size));
    if all.is_none_or(|all| all > MAX_IO_COUNT) {
        return Err(EINVAL);
    }
    // The parts of a datagram belong together.
    if let GuestFd::Socket(socket) = &file {
        if reading {
            return sockets::read(cpu, socket, parts);
        }
        let result = sockets::write(cpu, socket, parts);
        raise_sigpipe(cpu, &file, result);
        return result;
    }
    let mut total = 0;
    for (address, size) in parts {
        if size == 0 {
            continue;
        }
        let moved = if reading {
            read(cpu, &file, address, size)
        } else {
            write(cpu, &file, address, size)
        };
        match moved {
            Ok(moved) => {
                total += moved;
                if moved < size {
                    break;
                }
            }
            Err(_) if total > 0 => break,
            Err(errno) => return Err(errno),
        }
        // The next buffer must not wait for more after some bytes came.
        if reading && !file.is_regular() {
            break;
        }
    }
    Ok(total)
}

impl GuestFd {
    fn is_regular(&self) -> bool {
        match self {
            Self::File(open) => open.regular,
            Self::Pipe(_) => false,
            _ => (self.host_file().metadata()).is_ok_and(|metadata| metadata.is_file()),
        }
    }
}

fn truncate(cpu: &Guest) -> Result<u64, i32> {
    let length = u64::try_from(cpu.x(1) as i64).map_err(|_| EINVAL)?;
    one_path(cpu, |path| {
        fs::OpenOptions::new()
            .write(true)
            .open(path)
            .and_then(|file| file.set_len(length))
    })
}

fn access(cpu: &Guest) -> Result<u64, i32> {
    let path = c_path(cpu, cpu.x(0))?;
    // R_OK, W_OK and X_OK are the same on both systems.
    // SAFETY: `path` is a C string.
    host_result(unsafe { host_access(path.as_ptr(), cpu.x(1) as c_int & 7) })
}

/// The target without a NUL, cut off if the buffer is too small.
fn read_link(cpu: &Guest, path: &Path, buffer: u64, size: usize) -> Result<u64, i32> {
    let target = fs::read_link(path).map_err(map_io_error)?;
    let target = target.as_os_str().as_bytes();
    let size = target.len().min(size);
    write_guest(cpu, buffer, &target[..size])?;
    Ok(size as u64)
}

fn status(
    cpu: &Guest,
    path: &Path,
    buffer: u64,
    follow: bool,
    is_stat64: bool,
) -> Result<u64, i32> {
    let metadata = if follow {
        fs::metadata(path)
    } else {
        fs::symlink_metadata(path)
    };
    let stat = stat_from_metadata(&metadata.map_err(map_stat_error)?)?;
    write_guest(cpu, buffer, &encode_stat(&stat, is_stat64))
}

/// xnu returns EPERM for a folder (`bsd/man/man2/unlink.2`) where Linux has
/// EISDIR.
pub(super) fn unlink(path: &Path) -> Result<u64, i32> {
    match fs::remove_file(path) {
        Err(error) if error.raw_os_error() == Some(LINUX_EISDIR) => Err(EPERM),
        result => done(result),
    }
}

/// Fill xnu's `struct statfs64` (`bsd/sys/mount.h`). Programs look at the name
/// of the file system to choose how to lock files, so every one is APFS here.
fn statfs(cpu: &Guest, path: &Path) -> Result<u64, i32> {
    const SIZE: usize = 2168;
    const MNT_RDONLY: u32 = 0x1;
    const MNT_LOCAL: u32 = 0x1000;
    let device = fs::metadata(path).map_err(map_io_error)?.dev();
    // An open file may have no name any more. Linux then gives the old one.
    let real = fs::canonicalize(path).or_else(|_| fs::read_link(path));
    let real = real.map_err(map_io_error)?;
    // Pipes and sockets are on none. The error is from xnu kern_descrip.c, file_vnode.
    if !real.is_absolute() {
        return Err(EINVAL);
    }
    // The last folder upwards that is on the same device.
    let mount = real
        .ancestors()
        .skip_while(|folder| !folder.exists())
        .take_while(|folder| fs::metadata(folder).is_ok_and(|found| found.dev() == device))
        .last()
        .unwrap_or(&real);
    let c_path = CString::new(path.as_os_str().as_bytes()).map_err(|_| EINVAL)?;
    let mut host = HostStatvfs::default();
    // SAFETY: the path ends with a zero, and the structure has its host size.
    host_result(unsafe { statvfs(c_path.as_ptr(), &mut host) })?;

    let read_only = if host.flag & 1 != 0 { MNT_RDONLY } else { 0 };
    let mut bytes = Vec::with_capacity(SIZE);
    bytes.extend((host.fragment_size as u32).to_le_bytes());
    bytes.extend((host.block_size as u32).to_le_bytes());
    for count in [
        host.blocks,
        host.free,
        host.available,
        host.files,
        host.free_files,
        device,
    ] {
        bytes.extend(count.to_le_bytes());
    }
    // The owner, the type, the flags and the subtype.
    for value in [0, 0, MNT_LOCAL | read_only, 0] {
        bytes.extend(u32::to_le_bytes(value));
    }
    let mut text = |text: &[u8], size: usize| {
        bytes.extend(&text[..text.len().min(size - 1)]);
        bytes.resize(bytes.len() + size - text.len().min(size - 1), 0);
    };
    text(b"apfs", 16);
    text(mount.as_os_str().as_bytes(), PATH_MAX);
    text(b"/dev/disk1", PATH_MAX);
    bytes.resize(SIZE, 0);
    write_guest(cpu, cpu.x(1), &bytes)
}

/// The host's `struct statvfs` on 64-bit Linux.
#[repr(C)]
#[derive(Default)]
struct HostStatvfs {
    block_size: u64,
    fragment_size: u64,
    blocks: u64,
    free: u64,
    available: u64,
    files: u64,
    free_files: u64,
    available_files: u64,
    id: u64,
    flag: u64,
    longest_name: u64,
    spare: [i32; 6],
}

/// Access and modification time from two `struct timeval`, or now for NULL.
fn read_timevals(cpu: &Guest, address: u64) -> Result<[Timespec; 2], i32> {
    if address == 0 {
        return Ok([NOW, NOW]);
    }
    let mut bytes = [0u8; 32];
    read_guest(cpu, address, &mut bytes)?;
    let time = |at: usize| {
        let seconds = i64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"));
        let microseconds = i32::from_le_bytes(bytes[at + 8..at + 12].try_into().expect("4 bytes"));
        (0..1_000_000)
            .contains(&microseconds)
            .then_some(Timespec {
                seconds,
                nanoseconds: i64::from(microseconds) * 1000,
            })
            .ok_or(EINVAL)
    };
    Ok([time(0)?, time(16)?])
}

/// The arguments of `setattrlist`, which macOS's `futimens` uses for times
/// with nanoseconds. Other attributes are not supported.
fn read_attributes(cpu: &Guest, first: u32) -> Result<[Timespec; 2], i32> {
    let mut list = [0u8; 24];
    read_guest(cpu, cpu.x(first), &mut list)?;
    let word = |at: usize| u32::from_le_bytes(list[at..at + 4].try_into().expect("4 bytes"));
    if u16::from_le_bytes([list[0], list[1]]) != ATTR_BIT_MAP_COUNT {
        return Err(EINVAL);
    }
    let wanted = word(4);
    if wanted & !(ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME) != 0 || list[8..] != [0; 16] {
        return Err(ENOTSUP);
    }
    let mut buffer = [0u8; 32];
    let size = wanted.count_ones() as usize * 16;
    if cpu.x(first + 2) < size as u64 {
        return Err(EINVAL);
    }
    read_guest(cpu, cpu.x(first + 1), &mut buffer[..size])?;
    let mut times = buffer.chunks_exact(16).map(|time| Timespec {
        seconds: i64::from_le_bytes(time[..8].try_into().expect("8 bytes")),
        nanoseconds: i64::from_le_bytes(time[8..].try_into().expect("8 bytes")),
    });
    let mut next = |bit: u32| match wanted & bit {
        0 => Ok(OMIT),
        _ => times
            .next()
            .filter(|time| (0..1_000_000_000).contains(&time.nanoseconds))
            .ok_or(EINVAL),
    };
    let modified = next(ATTR_CMN_MODTIME)?;
    let accessed = next(ATTR_CMN_ACCTIME)?;
    Ok([accessed, modified])
}

fn set_times(target: &Target, times: [Timespec; 2]) -> Result<u64, i32> {
    // SAFETY: the path is a C string and `times` has two entries.
    host_result(unsafe {
        match target {
            Target::Descriptor(fd) => futimens(*fd, times.as_ptr()),
            Target::Path { path, follow } => {
                let flags = if *follow {
                    0
                } else {
                    LINUX_AT_SYMLINK_NOFOLLOW
                };
                utimensat(LINUX_AT_FDCWD, path.as_ptr(), times.as_ptr(), flags)
            }
        }
    })
}

fn target_path(cpu: &Guest, address: u64, follow: bool) -> Result<Target, i32> {
    let path = c_path(cpu, address)?;
    Ok(Target::Path { path, follow })
}

pub(super) fn fd_argument(cpu: &Guest) -> u64 {
    u64::from(cpu.x(0) as u32)
}

/// -1 leaves an owner as it is.
fn owner(id: u64) -> Option<u32> {
    Some(id as u32).filter(|id| *id != u32::MAX)
}

pub(super) fn guest_path(cpu: &Guest, address: u64) -> Result<PathBuf, i32> {
    let path = read_guest_path(cpu, address)?;
    if path.is_empty() {
        return Err(ENOENT);
    }
    Ok(OsStr::from_bytes(&path).into())
}

fn c_path(cpu: &Guest, address: u64) -> Result<CString, i32> {
    CString::new(read_guest_path(cpu, address)?).map_err(|_| EINVAL)
}

pub(super) fn c_string(path: PathBuf) -> Result<CString, i32> {
    CString::new(path.into_os_string().into_encoded_bytes()).map_err(|_| EINVAL)
}

/// The host's flag if the guest set its own.
fn host_flag(flags: u32, guest: u32, host: c_int) -> c_int {
    if flags & guest != 0 { host } else { 0 }
}

/// Try again and again to take a lock. Other threads can use the table meanwhile.
fn wait_for_lock(
    table: &Mutex<SyscallTable>,
    cpu: &Guest,
    take: impl Fn(&mut SyscallTable, &Guest) -> Result<u64, i32>,
) -> Result<u64, i32> {
    loop {
        // In a statement of its own, so that the table is not locked meanwhile.
        let result = take(&mut lock(table), cpu);
        match result {
            Err(EAGAIN) => match cpu.poll(&mut [], Some(LOCK_RETRY)) {
                Ok(Polled::Ended) => return Err(EINTR),
                Ok(Polled::Interrupted) => return Err(ERESTART),
                _ => continue,
            },
            result => return result,
        }
    }
}

fn one_path(cpu: &Guest, call: impl FnOnce(PathBuf) -> io::Result<()>) -> Result<u64, i32> {
    done(call(guest_path(cpu, cpu.x(0))?))
}

fn two_paths(
    cpu: &Guest,
    call: impl FnOnce(PathBuf, PathBuf) -> io::Result<()>,
) -> Result<u64, i32> {
    let first = guest_path(cpu, cpu.x(0))?;
    done(call(first, guest_path(cpu, cpu.x(1))?))
}

fn done(result: io::Result<()>) -> Result<u64, i32> {
    result.map(|()| 0).map_err(map_io_error)
}

pub(super) fn host_result(result: c_int) -> Result<u64, i32> {
    if result < 0 {
        return Err(map_io_error(io::Error::last_os_error()));
    }
    Ok(result as u64)
}

pub(super) fn read_guest(cpu: &Guest, address: u64, out: &mut [u8]) -> Result<(), i32> {
    if out.is_empty() || cpu.read(address, out) {
        Ok(())
    } else {
        Err(EFAULT)
    }
}

pub(super) fn write_guest(cpu: &Guest, address: u64, data: &[u8]) -> Result<u64, i32> {
    if data.is_empty() || cpu.write(address, data) {
        Ok(0)
    } else {
        Err(EFAULT)
    }
}

unsafe extern "C" {
    fn fcntl(fd: c_int, command: c_int, ...) -> c_int;
    fn fchdir(fd: c_int) -> c_int;
    fn statvfs(path: *const c_char, result: *mut HostStatvfs) -> c_int;
    fn umask(mask: u32) -> u32;
    fn mkfifo(path: *const c_char, mode: u32) -> c_int;
    #[link_name = "flock"]
    fn host_flock(fd: c_int, operation: c_int) -> c_int;
    fn faccessat(fd: c_int, path: *const c_char, mode: c_int, flags: c_int) -> c_int;
    fn fchmodat(fd: c_int, path: *const c_char, mode: u32, flags: c_int) -> c_int;
    fn linkat(
        from_fd: c_int,
        from: *const c_char,
        to_fd: c_int,
        to: *const c_char,
        flags: c_int,
    ) -> c_int;
    fn renameat2(
        from_fd: c_int,
        from: *const c_char,
        to_fd: c_int,
        to: *const c_char,
        flags: c_uint,
    ) -> c_int;
    #[link_name = "access"]
    fn host_access(path: *const c_char, mode: c_int) -> c_int;
    fn futimens(fd: c_int, times: *const Timespec) -> c_int;
    fn utimensat(fd: c_int, path: *const c_char, times: *const Timespec, flags: c_int) -> c_int;
}
