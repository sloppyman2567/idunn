// Darwin BSD syscalls on host files and the standard streams.
//
// ARM64 convention (xnu bsd/dev/arm/systemcalls.c): the number is in x16, the
// call is `svc #0x80`, arguments are in x0..x8, and the result is in x0. Each
// syscall clears the carry flag first; on error x0 holds the Darwin errno, x1
// is zero and the carry flag (bit 29 of NZCV) is set. On success x0 holds the
// result and x1 is zero.
use std::cell::Cell;
use std::collections::HashMap;
use std::ffi::OsStr;
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{self, Read, Seek, Write};
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::path::Path;
use std::rc::Rc;

use crate::frost_cpu::Cpu;

pub const DARWIN_READ: u64 = 3;
pub const DARWIN_WRITE: u64 = 4;
pub const DARWIN_OPEN: u64 = 5;
pub const DARWIN_CLOSE: u64 = 6;
pub const DARWIN_UNLINK: u64 = 10;
pub const DARWIN_DUP: u64 = 41;
pub const DARWIN_DUP2: u64 = 90;
pub const DARWIN_LSEEK: u64 = 199;

/// Carry flag in the architectural NZCV layout (N=31, Z=30, C=29, V=28).
pub const CARRY_FLAG: u32 = 1 << 29;

// Darwin errno values (xnu bsd/sys/errno.h).
const EPERM: i32 = 1;
const EIO: i32 = 5;
const EBADF: i32 = 9;
const EFAULT: i32 = 14;
const EINVAL: i32 = 22;
const EMFILE: i32 = 24;
const ESPIPE: i32 = 29;
const ENAMETOOLONG: i32 = 63;
const ENOSYS: i32 = 78;
const EOVERFLOW: i32 = 84;

// Darwin lseek(2) whence values (xnu bsd/sys/_types/_seek_set.h).
// SEEK_HOLE and SEEK_DATA have different numbers from Linux.
const L_SET: i32 = 0;
const L_INCR: i32 = 1;
const L_XTND: i32 = 2;
const SEEK_HOLE: i32 = 3;
const SEEK_DATA: i32 = 4;

// Linux lseek(2) whence values (asm-generic/unistd.h).
const LINUX_SEEK_DATA: i32 = 3;
const LINUX_SEEK_HOLE: i32 = 4;

// Darwin open(2) flags (xnu bsd/sys/fcntl.h).
const O_RDONLY: u32 = 0x0;
const O_WRONLY: u32 = 0x1;
const O_RDWR: u32 = 0x2;
const O_ACCMODE: u32 = 0x3;
const O_APPEND: u32 = 0x8;
const O_NOFOLLOW: u32 = 0x100;
const O_CREAT: u32 = 0x200;
const O_TRUNC: u32 = 0x400;
const O_EXCL: u32 = 0x800;
const O_CLOEXEC: u32 = 0x100_0000;
const SUPPORTED_OPEN_FLAGS: u32 =
    O_ACCMODE | O_APPEND | O_NOFOLLOW | O_CREAT | O_TRUNC | O_EXCL | O_CLOEXEC;

// Linux open(2) flags (asm-generic/fcntl.h). Pass these with custom_flags:
// Rust's OpenOptions rejects valid pairs such as O_RDONLY|O_CREAT,
// O_RDONLY|O_TRUNC and O_APPEND|O_TRUNC.
const HOST_O_CREAT: i32 = 0o100;
const HOST_O_EXCL: i32 = 0o200;
const HOST_O_TRUNC: i32 = 0o1000;
const HOST_O_APPEND: i32 = 0o2000;
const HOST_O_NOFOLLOW: i32 = 0o400000;

const PATH_MAX: usize = 1024;
const PAGE_SIZE: u64 = 4096;
// Darwin OPEN_MAX and the default maxfilesperproc (xnu bsd/sys/syslimits.h,
// bsd/kern/kern_resource.c). xnu proc_limitgetcur_nofile returns
// MIN(RLIMIT_NOFILE soft limit, maxfilesperproc).
const MAXFILESPERPROC: u64 = 10240;
const RLIMIT_NOFILE: i32 = 7; // Linux asm-generic/resource.h
const LINUX_EISDIR: i32 = 21;
const IO_CHUNK: usize = 64 * 1024;

struct OpenFile {
    file: File,
    // Darwin fileglob offset (`fg_offset`), shared by dup and dup2.
    offset: Cell<i64>,
}

enum GuestFd {
    Stdin,
    Stdout,
    Stderr,
    File(Rc<OpenFile>),
}

impl GuestFd {
    /// Copy the descriptor. xnu `finishdup` calls `fg_ref` and shares the same
    /// fileglob, so the old and new descriptors share one open file
    /// description and offset. `Rc::clone` does the same here.
    fn duplicate(&self) -> Self {
        match self {
            Self::Stdin => Self::Stdin,
            Self::Stdout => Self::Stdout,
            Self::Stderr => Self::Stderr,
            Self::File(open) => Self::File(Rc::clone(open)),
        }
    }
}

pub struct SyscallTable {
    fds: HashMap<u64, GuestFd>,
    // Cached proc_limitgetcur_nofile value. The guest has no setrlimit call
    // yet, so its soft limit is the host soft RLIMIT_NOFILE it inherited.
    nofile_limit: u64,
}

impl SyscallTable {
    pub fn new() -> Self {
        let mut fds = HashMap::new();
        fds.insert(0, GuestFd::Stdin);
        fds.insert(1, GuestFd::Stdout);
        fds.insert(2, GuestFd::Stderr);
        Self {
            fds,
            nofile_limit: guest_nofile_limit(),
        }
    }

    /// True for the syscall numbers `handle` accepts.
    pub fn is_supported(number: u64) -> bool {
        matches!(
            number,
            DARWIN_READ
                | DARWIN_WRITE
                | DARWIN_OPEN
                | DARWIN_CLOSE
                | DARWIN_UNLINK
                | DARWIN_DUP
                | DARWIN_DUP2
                | DARWIN_LSEEK
        )
    }

    /// Run a supported syscall. `Ok` is the value for x0; `Err` is the Darwin
    /// errno for x0.
    pub fn handle(&mut self, cpu: &Cpu, number: u64) -> Result<u64, i32> {
        match number {
            DARWIN_READ => self.read(cpu),
            DARWIN_WRITE => self.write(cpu),
            DARWIN_OPEN => self.open(cpu),
            DARWIN_CLOSE => self.close(cpu),
            DARWIN_UNLINK => self.unlink(cpu),
            DARWIN_DUP => self.dup(cpu),
            DARWIN_DUP2 => self.dup2(cpu),
            DARWIN_LSEEK => self.lseek(cpu),
            _ => Err(ENOSYS),
        }
    }

    fn read(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let address = cpu.x(1);
        let count = cpu.x(2);
        let guest = self.fds.get_mut(&fd).ok_or(EBADF)?;

        match guest {
            GuestFd::Stdin => {
                if count == 0 {
                    return Ok(0);
                }
                let want = count.min(IO_CHUNK as u64) as usize;
                let mut buf = vec![0u8; want];
                let n = io::stdin().lock().read(&mut buf).map_err(map_io_error)?;
                if n > 0 && !cpu.write(address, &buf[..n]) {
                    return Err(EFAULT);
                }
                Ok(n as u64)
            }
            GuestFd::File(open) => {
                if count == 0 {
                    return Ok(0);
                }
                let mut file = &open.file;
                let mut total: u64 = 0;
                let mut buf = vec![0u8; count.min(IO_CHUNK as u64) as usize];
                while total < count {
                    let want = (count - total).min(IO_CHUNK as u64) as usize;
                    let n = match file.read(&mut buf[..want]) {
                        Ok(0) => break,
                        Ok(n) => n,
                        Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                        Err(error) => {
                            if total > 0 {
                                break;
                            }
                            return Err(map_io_error(error));
                        }
                    };
                    update_open_offset(open, n);
                    let at = address.checked_add(total).ok_or(EFAULT)?;
                    if !cpu.write(at, &buf[..n]) {
                        if total > 0 {
                            break;
                        }
                        return Err(EFAULT);
                    }
                    total += n as u64;
                }
                Ok(total)
            }
            GuestFd::Stdout | GuestFd::Stderr => Err(EBADF),
        }
    }

    fn write(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let address = cpu.x(1);
        let count = cpu.x(2);
        let guest = self.fds.get_mut(&fd).ok_or(EBADF)?;
        if matches!(guest, GuestFd::Stdin) {
            return Err(EBADF);
        }
        if count == 0 {
            return Ok(0);
        }

        let mut total: u64 = 0;
        let mut buf = vec![0u8; count.min(IO_CHUNK as u64) as usize];
        while total < count {
            let want = (count - total).min(IO_CHUNK as u64) as usize;
            let at = address.checked_add(total).ok_or(EFAULT)?;
            if !cpu.read(at, &mut buf[..want]) {
                if total > 0 {
                    break;
                }
                return Err(EFAULT);
            }
            match write_host(guest, &buf[..want]) {
                Ok(0) => break,
                Ok(n) => {
                    if let GuestFd::File(open) = &*guest {
                        update_open_offset(open, n);
                    }
                    total += n as u64;
                    if n < want {
                        break;
                    }
                }
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) => {
                    if total > 0 {
                        break;
                    }
                    return Err(map_io_error(error));
                }
            }
        }
        Ok(total)
    }

    fn open(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let path_address = cpu.x(0);
        let flags = cpu.x(1) as u32;
        let mode = cpu.x(2) as u32;

        let path = read_guest_path(cpu, path_address)?;
        if flags & !SUPPORTED_OPEN_FLAGS != 0 {
            return Err(EINVAL);
        }
        let access = flags & O_ACCMODE;
        let mut options = OpenOptions::new();
        match access {
            O_RDONLY => {
                options.read(true);
            }
            O_WRONLY => {
                options.write(true);
            }
            O_RDWR => {
                options.read(true).write(true);
            }
            _ => return Err(EINVAL),
        }
        // Pass the host flags directly so every Darwin flag combination
        // reaches open(2). The host ignores O_EXCL without O_CREAT, like xnu,
        // but only add it with O_CREAT to be explicit.
        let mut host_flags = 0;
        if flags & O_APPEND != 0 {
            host_flags |= HOST_O_APPEND;
        }
        if flags & O_CREAT != 0 {
            host_flags |= HOST_O_CREAT;
            options.mode(mode & 0o7777);
            if flags & O_EXCL != 0 {
                host_flags |= HOST_O_EXCL;
            }
        }
        if flags & O_TRUNC != 0 {
            host_flags |= HOST_O_TRUNC;
        }
        if flags & O_NOFOLLOW != 0 {
            host_flags |= HOST_O_NOFOLLOW;
        }
        options.custom_flags(host_flags);

        let file = options
            .open(Path::new(OsStr::from_bytes(&path)))
            .map_err(map_io_error)?;
        let fd = self.alloc_fd().ok_or(EMFILE)?;
        self.fds.insert(
            fd,
            GuestFd::File(Rc::new(OpenFile {
                file,
                offset: Cell::new(0),
            })),
        );
        Ok(fd)
    }

    fn close(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        match self.fds.remove(&fd) {
            Some(_) => Ok(0),
            None => Err(EBADF),
        }
    }

    fn unlink(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let path = read_guest_path(cpu, cpu.x(0))?;
        // xnu unlink returns EPERM for a directory (xnu bsd/man/man2/unlink.2);
        // Linux remove_file returns EISDIR instead.
        match fs::remove_file(Path::new(OsStr::from_bytes(&path))) {
            Ok(()) => Ok(0),
            Err(error) if error.raw_os_error() == Some(LINUX_EISDIR) => Err(EPERM),
            Err(error) => Err(map_io_error(error)),
        }
    }

    fn dup(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let old = u64::from(cpu.x(0) as u32);
        let source = self.fds.get(&old).ok_or(EBADF)?;
        // Allocate the guest slot first, as xnu fdalloc does.
        let new = self.alloc_fd().ok_or(EMFILE)?;
        let copy = source.duplicate();
        self.fds.insert(new, copy);
        Ok(new)
    }

    fn dup2(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let old = u64::from(cpu.x(0) as u32);
        let new = u64::from(cpu.x(1) as u32);
        if !self.fds.contains_key(&old) {
            return Err(EBADF);
        }
        if new >= self.nofile_limit {
            return Err(EBADF);
        }
        if old == new {
            return Ok(new);
        }
        let copy = self.fds[&old].duplicate();
        // Replacing a descriptor closes the old target, as xnu dup2 does
        // through `fp_close_and_unlock`.
        self.fds.insert(new, copy);
        Ok(new)
    }

    fn lseek(&mut self, cpu: &Cpu) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let offset = cpu.x(1) as i64;
        let whence = cpu.x(2) as i32;
        match self.fds.get(&fd).ok_or(EBADF)? {
            GuestFd::Stdin => lseek_host_stream(0, offset, whence),
            GuestFd::Stdout => lseek_host_stream(1, offset, whence),
            GuestFd::Stderr => lseek_host_stream(2, offset, whence),
            GuestFd::File(open) => {
                let host_fd = open.file.as_raw_fd();
                let metadata = open.file.metadata().map_err(map_io_error)?;
                let file = SeekFile::from_metadata(host_fd, &metadata);
                match plan_lseek(file, offset, whence, open.offset.get())? {
                    SeekStep::Move(next) => {
                        // xnu sets fg_offset and does not call VNOP_SEEK. Keep
                        // the host descriptor position in sync for host I/O.
                        let positioned = unsafe { host_lseek(host_fd, next, L_SET) };
                        if positioned < 0 && !file.is_char {
                            return Err(map_io_error(io::Error::last_os_error()));
                        }
                        open.offset.set(next);
                        Ok(next as u64)
                    }
                    SeekStep::Host => {
                        let host_whence = host_whence(whence);
                        let result = unsafe { host_lseek(host_fd, offset, host_whence) };
                        if result < 0 {
                            return Err(map_io_error(io::Error::last_os_error()));
                        }
                        open.offset.set(result);
                        Ok(result as u64)
                    }
                }
            }
        }
    }

    fn alloc_fd(&self) -> Option<u64> {
        (0..self.nofile_limit).find(|fd| !self.fds.contains_key(fd))
    }
}

unsafe extern "C" {
    #[link_name = "lseek"]
    fn host_lseek(fd: i32, offset: i64, whence: i32) -> i64;
    fn isatty(fd: i32) -> i32;
    fn getrlimit(resource: i32, rlim: *mut HostRlimit) -> i32;
}

#[repr(C)]
struct HostRlimit {
    rlim_cur: u64,
    _rlim_max: u64,
}

/// xnu proc_limitgetcur_nofile: MIN(RLIMIT_NOFILE soft limit, maxfilesperproc).
fn guest_nofile_limit() -> u64 {
    let mut limit = HostRlimit {
        rlim_cur: u64::MAX,
        _rlim_max: u64::MAX,
    };
    let soft = if unsafe { getrlimit(RLIMIT_NOFILE, &mut limit) } == 0 {
        limit.rlim_cur
    } else {
        u64::MAX
    };
    soft.min(MAXFILESPERPROC)
}

#[derive(Clone, Copy)]
struct SeekFile {
    is_fifo: bool,
    is_tty: bool,
    is_char: bool,
    size: i64,
}

impl SeekFile {
    fn from_metadata(host_fd: i32, metadata: &Metadata) -> Self {
        let kind = metadata.file_type();
        let is_char = kind.is_char_device();
        Self {
            is_fifo: kind.is_fifo(),
            is_tty: is_char && unsafe { isatty(host_fd) } != 0,
            is_char,
            size: metadata.len().min(i64::MAX as u64) as i64,
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
enum SeekStep {
    Move(i64),
    Host,
}

/// Apply the checks from xnu `lseek` (bsd/vfs/vfs_syscalls.c) in source order.
fn plan_lseek(file: SeekFile, offset: i64, whence: i32, current: i64) -> Result<SeekStep, i32> {
    // FIFO and TTY checks come before the whence switch.
    if file.is_fifo || file.is_tty {
        return Err(ESPIPE);
    }
    let next = match whence {
        L_SET => offset,
        L_INCR => offset.wrapping_add(current),
        L_XTND => offset.wrapping_add(file.size),
        SEEK_HOLE | SEEK_DATA => return Ok(SeekStep::Host),
        _ => return Err(EINVAL),
    };
    if offset > 0 && next < 0 {
        return Err(EOVERFLOW);
    }
    if next < 0 && !file.is_char {
        return Err(EINVAL);
    }
    Ok(SeekStep::Move(next))
}

/// Darwin and Linux give SEEK_HOLE and SEEK_DATA different numbers. Values 0
/// to 2 (SET, CUR, END) are the same.
fn host_whence(whence: i32) -> i32 {
    match whence {
        SEEK_HOLE => LINUX_SEEK_HOLE,
        SEEK_DATA => LINUX_SEEK_DATA,
        other => other,
    }
}

fn lseek_host_stream(fd: i32, offset: i64, whence: i32) -> Result<u64, i32> {
    // Linux /proc/self/fd gives the type and size of a standard stream.
    let metadata = fs::metadata(format!("/proc/self/fd/{fd}")).ok();
    let mut file = match &metadata {
        Some(metadata) => SeekFile::from_metadata(fd, metadata),
        None => SeekFile {
            is_fifo: false,
            is_tty: unsafe { isatty(fd) } != 0,
            is_char: false,
            size: 0,
        },
    };
    if whence == L_XTND && metadata.is_none() {
        let size = unsafe { host_lseek(fd, 0, L_XTND) };
        if size < 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }
        file.size = size;
    }
    let current = if whence == L_INCR {
        let position = unsafe { host_lseek(fd, 0, L_INCR) };
        if position < 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }
        position
    } else {
        0
    };
    match plan_lseek(file, offset, whence, current)? {
        SeekStep::Move(next) => {
            let positioned = unsafe { host_lseek(fd, next, L_SET) };
            if positioned < 0 && !file.is_char {
                return Err(map_io_error(io::Error::last_os_error()));
            }
            Ok(next as u64)
        }
        SeekStep::Host => {
            let host_whence = host_whence(whence);
            let result = unsafe { host_lseek(fd, offset, host_whence) };
            if result < 0 {
                return Err(map_io_error(io::Error::last_os_error()));
            }
            Ok(result as u64)
        }
    }
}

fn update_open_offset(open: &OpenFile, moved: usize) {
    let mut file = &open.file;
    match file.stream_position() {
        Ok(position) => open.offset.set(position as i64),
        Err(_) => open
            .offset
            .set(open.offset.get().wrapping_add(moved as i64)),
    }
}

fn write_host(guest: &mut GuestFd, data: &[u8]) -> io::Result<usize> {
    match guest {
        GuestFd::Stdout => {
            let mut out = io::stdout().lock();
            let written = out.write(data)?;
            out.flush()?;
            Ok(written)
        }
        GuestFd::Stderr => {
            let mut out = io::stderr().lock();
            let written = out.write(data)?;
            out.flush()?;
            Ok(written)
        }
        GuestFd::File(open) => {
            let mut file = &open.file;
            file.write(data)
        }
        GuestFd::Stdin => unreachable!("stdin is rejected before the write loop"),
    }
}

fn read_guest_path(cpu: &Cpu, address: u64) -> Result<Vec<u8>, i32> {
    let mut path = Vec::new();
    let mut offset: u64 = 0;
    let mut chunk = [0u8; 128];
    while path.len() < PATH_MAX {
        let at = address.checked_add(offset).ok_or(EFAULT)?;
        // Do not read past the end of the page that holds the current byte:
        // a path near the top of the stack ends before an unmapped page.
        let to_page_end = PAGE_SIZE - (at & (PAGE_SIZE - 1));
        let want = (PATH_MAX - path.len())
            .min(chunk.len())
            .min(to_page_end as usize);
        if !cpu.read(at, &mut chunk[..want]) {
            return Err(EFAULT);
        }
        if let Some(nul) = chunk[..want].iter().position(|&byte| byte == 0) {
            path.extend_from_slice(&chunk[..nul]);
            return Ok(path);
        }
        path.extend_from_slice(&chunk[..want]);
        offset += want as u64;
    }
    Err(ENAMETOOLONG)
}

fn map_io_error(error: io::Error) -> i32 {
    match error.raw_os_error() {
        Some(errno) => map_linux_errno(errno),
        None if error.kind() == io::ErrorKind::InvalidInput => EINVAL,
        None => EIO,
    }
}

/// Translate a Linux errno (from the host) to the Darwin value the guest
/// expects (xnu bsd/sys/errno.h). Unknown values become EIO.
fn map_linux_errno(errno: i32) -> i32 {
    match errno {
        // Linux and Darwin use the same numbers for these.
        1..=10 | 12..=34 => errno,
        11 => 35,   // EAGAIN (Linux 11, Darwin 35)
        35 => 11,   // EDEADLK (Linux 35, Darwin 11)
        36 => 63,   // ENAMETOOLONG
        37 => 77,   // ENOLCK (Linux 37, Darwin 77)
        38 => 78,   // ENOSYS (Linux 38, Darwin 78)
        39 => 66,   // ENOTEMPTY (Linux 39, Darwin 66)
        40 => 62,   // ELOOP (Linux 40, Darwin 62)
        42 => 91,   // ENOMSG (Linux 42, Darwin 91)
        43 => 90,   // EIDRM (Linux 43, Darwin 90)
        61 => 96,   // ENODATA (Linux 61, Darwin 96)
        71 => 100,  // EPROTO (Linux 71, Darwin 100)
        74 => 94,   // EBADMSG (Linux 74, Darwin 94)
        75 => 84,   // EOVERFLOW (Linux 75, Darwin 84)
        84 => 92,   // EILSEQ (Linux 84, Darwin 92)
        95 => 45,   // EOPNOTSUPP (Linux 95, Darwin ENOTSUP 45)
        110 => 60,  // ETIMEDOUT (Linux 110, Darwin 60)
        111 => 61,  // ECONNREFUSED (Linux 111, Darwin 61)
        116 => 70,  // ESTALE (Linux 116, Darwin 70)
        122 => 69,  // EDQUOT (Linux 122, Darwin 69)
        125 => 89,  // ECANCELED (Linux 125, Darwin 89)
        130 => 105, // EOWNERDEAD (Linux 130, Darwin 105)
        131 => 104, // ENOTRECOVERABLE (Linux 131, Darwin 104)
        _ => EIO,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REGULAR: SeekFile = SeekFile {
        is_fifo: false,
        is_tty: false,
        is_char: false,
        size: 10,
    };
    const CHAR: SeekFile = SeekFile {
        is_fifo: false,
        is_tty: false,
        is_char: true,
        size: 0,
    };

    #[test]
    fn lseek_rejects_pipes_and_ttys_with_espipe_before_whence() {
        let fifo = SeekFile {
            is_fifo: true,
            ..REGULAR
        };
        let tty = SeekFile {
            is_tty: true,
            is_char: true,
            ..REGULAR
        };
        for file in [fifo, tty] {
            assert_eq!(plan_lseek(file, 0, 99, 0), Err(ESPIPE));
            assert_eq!(plan_lseek(file, 0, L_SET, 0), Err(ESPIPE));
        }
    }

    #[test]
    fn lseek_offsets_and_errors_match_xnu() {
        assert_eq!(plan_lseek(REGULAR, 2, L_INCR, 3), Ok(SeekStep::Move(5)));
        assert_eq!(plan_lseek(REGULAR, -1, L_XTND, 0), Ok(SeekStep::Move(9)));
        assert_eq!(plan_lseek(REGULAR, 0, 99, 0), Err(EINVAL));
        assert_eq!(plan_lseek(REGULAR, -1, L_SET, 0), Err(EINVAL));
        assert_eq!(plan_lseek(REGULAR, i64::MAX, L_INCR, 2), Err(EOVERFLOW));
        assert_eq!(plan_lseek(CHAR, -5, L_SET, 0), Ok(SeekStep::Move(-5)));
        assert_eq!(plan_lseek(REGULAR, 0, SEEK_HOLE, 0), Ok(SeekStep::Host));
        assert_eq!(plan_lseek(REGULAR, 0, SEEK_DATA, 0), Ok(SeekStep::Host));
    }

    #[test]
    fn lseek_translates_darwin_hole_and_data_for_linux() {
        assert_eq!(host_whence(SEEK_HOLE), LINUX_SEEK_HOLE);
        assert_eq!(host_whence(SEEK_DATA), LINUX_SEEK_DATA);
        assert_eq!(LINUX_SEEK_HOLE, 4);
        assert_eq!(LINUX_SEEK_DATA, 3);
    }

    #[test]
    fn descriptor_limit_is_capped_by_maxfilesperproc() {
        let limit = guest_nofile_limit();
        assert!(limit >= 3);
        assert!(limit <= MAXFILESPERPROC);
    }
}
