// Darwin BSD syscalls on host files and the standard streams.
//
// ARM64 convention (xnu bsd/dev/arm/systemcalls.c): the number is in x16, the
// call is `svc #0x80`, arguments are in x0..x8, and the result is in x0. Each
// syscall clears the carry flag first; on error x0 holds the Darwin errno, x1
// is zero and the carry flag (bit 29 of NZCV) is set. On success x0 holds the
// result and x1 is zero.
use std::collections::{HashMap, HashSet};
use std::ffi::{OsStr, c_void};
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::mem::ManuallyDrop;
use std::os::fd::{AsRawFd, BorrowedFd, FromRawFd, RawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, FileExt, FileTypeExt, MetadataExt, OpenOptionsExt};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::frost_cpu::Cpu;
use crate::machine::{Guest, POLLERR, POLLIN, POLLOUT, PollFd, lock, poll_host};
use crate::missing::Missing;
use crate::signals::SIGPIPE;

pub use file_calls::DARWIN_PSELECT;
use file_calls::{AT_FDCWD, host_flags, is_nonblocking};
use kqueue::Queue;
use processes::DARWIN_WAIT4;
pub use sockets::SOCKET_LOCKS;
use sockets::Socket;
use system_info::guest_nofile_limit;

#[path = "ExtendedAttributes.rs"]
mod extended_attributes;
#[path = "FileCalls.rs"]
mod file_calls;
#[path = "Kqueue.rs"]
pub mod kqueue;
#[path = "Processes.rs"]
mod processes;
#[path = "Sockets.rs"]
mod sockets;
#[path = "SystemInfo.rs"]
mod system_info;
#[path = "Terminal.rs"]
mod terminal;

pub const DARWIN_READ: u64 = 3;
pub const DARWIN_WRITE: u64 = 4;
pub const DARWIN_OPEN: u64 = 5;
pub const DARWIN_CLOSE: u64 = 6;
pub const DARWIN_UNLINK: u64 = 10;
pub const DARWIN_DUP: u64 = 41;
pub const DARWIN_PIPE: u64 = 42;
pub const DARWIN_IOCTL: u64 = 54;
pub const DARWIN_MSYNC: u64 = 65;
pub const DARWIN_MUNMAP: u64 = 73;
pub const DARWIN_MPROTECT: u64 = 74;
pub const DARWIN_MADVISE: u64 = 75;
pub const DARWIN_DUP2: u64 = 90;
pub const DARWIN_GETTIMEOFDAY: u64 = 116;
pub const DARWIN_RENAME: u64 = 128;
pub const DARWIN_MKDIR: u64 = 136;
pub const DARWIN_STAT: u64 = 188;
pub const DARWIN_FSTAT: u64 = 189;
pub const DARWIN_MMAP: u64 = 197;
pub const DARWIN_LSEEK: u64 = 199;
pub const DARWIN_STAT64: u64 = 338;
pub const DARWIN_FSTAT64: u64 = 339;
pub const DARWIN_GETDIRENTRIES64: u64 = 344;
pub const DARWIN_OPENAT: u64 = 463;
pub const DARWIN_OPENAT_NOCANCEL: u64 = 464;

/// Carry flag in the architectural NZCV layout (N=31, Z=30, C=29, V=28).
pub const CARRY_FLAG: u32 = 1 << 29;

// Darwin errno values (xnu bsd/sys/errno.h).
const EPERM: i32 = 1;
const ENOENT: i32 = 2;
const ESRCH: i32 = 3;
const ENXIO: i32 = 6;
const EINTR: i32 = 4;
const EIO: i32 = 5;
const EBADF: i32 = 9;
const ENOMEM: i32 = 12;
const EACCES: i32 = 13;
const EFAULT: i32 = 14;
const ENODEV: i32 = 19;
const ENOTTY: i32 = 25;
const ENOTDIR: i32 = 20;
const EINVAL: i32 = 22;
const EMFILE: i32 = 24;
const ESPIPE: i32 = 29;
const EPIPE: i32 = 32;
const ELOOP: i32 = 62;
const ERANGE: i32 = 34;
const ENOTSUP: i32 = 45;
const ENAMETOOLONG: i32 = 63;
const EAGAIN: i32 = 35;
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
const O_NONBLOCK: u32 = 0x4;
const O_APPEND: u32 = 0x8;
const O_SYNC: u32 = 0x80;
const O_NOFOLLOW: u32 = 0x100;
const O_CREAT: u32 = 0x200;
const O_TRUNC: u32 = 0x400;
const O_EXCL: u32 = 0x800;
const O_NOCTTY: u32 = 0x2_0000;
const O_DIRECTORY: u32 = 0x10_0000;
const O_CLOEXEC: u32 = 0x100_0000;
const O_EXEC: u32 = 0x4000_0000; // O_SEARCH with O_DIRECTORY
const O_EVTONLY: u32 = 0x8000; // to watch a file; here like reading
// A folder that is open for searching is open for reading here.
const SUPPORTED_OPEN_FLAGS: u32 = O_ACCMODE | O_CLOEXEC | O_EXEC | O_EVTONLY;

// Linux open(2) flags (asm-generic/fcntl.h). Pass these with custom_flags:
// Rust's OpenOptions rejects valid pairs such as O_RDONLY|O_CREAT,
// O_RDONLY|O_TRUNC and O_APPEND|O_TRUNC.
const HOST_O_EXCL: i32 = 0o200;
const HOST_OPEN_FLAGS: [(u32, i32); 9] = [
    (O_NONBLOCK, LINUX_O_NONBLOCK),
    (O_APPEND, 0o2000),
    (O_SYNC, 0o4010000),
    (O_NOFOLLOW, 0o400000),
    (O_CREAT, 0o100),
    (O_TRUNC, 0o1000),
    (O_EXCL, HOST_O_EXCL),
    (O_NOCTTY, 0o400),
    (O_DIRECTORY, 0o200000),
];

// Darwin mmap(2) protections and flags (xnu bsd/sys/mman.h,
// osfmk/mach/vm_prot.h). Protect bits match FrostJIT's prot module.
const PROT_READ: u32 = 0x1;
const PROT_WRITE: u32 = 0x2;
const PROT_EXEC: u32 = 0x4;
const PROT_ALL: u8 = (PROT_READ | PROT_WRITE | PROT_EXEC) as u8;
const MAP_SHARED: u32 = 0x0001;
const MAP_PRIVATE: u32 = 0x0002;
const MAP_FIXED: u32 = 0x0010;
const MAP_RENAME: u32 = 0x0020;
const MAP_NORESERVE: u32 = 0x0040;
const MAP_RESERVED0080: u32 = 0x0080;
const MAP_NOEXTEND: u32 = 0x0100;
const MAP_HASSEMAPHORE: u32 = 0x0200;
const MAP_NOCACHE: u32 = 0x0400;
const MAP_JIT: u32 = 0x0800;
const MAP_ANON: u32 = 0x1000;
const MAP_RESILIENT_CODESIGN: u32 = 0x2000;
const MAP_RESILIENT_MEDIA: u32 = 0x4000;
const MAP_32BIT: u32 = 0x8000;
const MAP_TRANSLATED_ALLOW_EXECUTE: u32 = 0x2_0000;
const MAP_UNIX03: u32 = 0x4_0000;
const MAP_TPRO: u32 = 0x8_0000;
const SUPPORTED_MAP_FLAGS: u32 = MAP_SHARED
    | MAP_PRIVATE
    | MAP_FIXED
    | MAP_RENAME
    | MAP_NORESERVE
    | MAP_RESERVED0080
    | MAP_NOEXTEND
    | MAP_HASSEMAPHORE
    | MAP_NOCACHE
    | MAP_JIT
    | MAP_ANON
    | MAP_RESILIENT_CODESIGN
    | MAP_RESILIENT_MEDIA
    | MAP_32BIT
    | MAP_TRANSLATED_ALLOW_EXECUTE
    | MAP_UNIX03
    | MAP_TPRO;

// Darwin madvise(2) behavior values (xnu bsd/sys/mman.h).
const MADV_NORMAL: i32 = 0;
const MADV_RANDOM: i32 = 1;
const MADV_SEQUENTIAL: i32 = 2;
const MADV_WILLNEED: i32 = 3;
const MADV_DONTNEED: i32 = 4;
const MADV_FREE: i32 = 5;
const MADV_ZERO_WIRED_PAGES: i32 = 6;
const MADV_FREE_REUSABLE: i32 = 7;
const MADV_FREE_REUSE: i32 = 8;
const MADV_CAN_REUSE: i32 = 9;
const MADV_PAGEOUT: i32 = 10;
const MADV_ZERO: i32 = 11;

// Darwin msync(2) flags (xnu bsd/sys/mman.h).
const MS_ASYNC: i32 = 0x1;
const MS_KILLPAGES: i32 = 0x4;
const MS_DEACTIVATE: i32 = 0x8;
const MS_SYNC: i32 = 0x10;
const LINUX_MS_SYNC: i32 = 4; // asm-generic/mman-common.h

// First-fit range for guest mappings. Mapped loader segments, the
// stack and the exit trampoline are reserved in SyscallTable so the search
// skips them.
const MMAP_BASE: u64 = 0x2_0000_0000;
const MMAP_LIMIT: u64 = 0x7f_0000_0000;
// arm64 macOS user map maximum (MACH_VM_MAX_ADDRESS from
// osfmk/mach/arm/vm_param.h; vm_compute_max_offset returns it on macOS).
// vm_map_behavior_set returns KERN_NO_SPACE past this end.
const USER_MAP_MAX: u64 = 0x0000_7FFF_FE00_0000;

const PATH_MAX: usize = 1024;
// arm64 macOS user map page size: mach_loader.c calls
// vm_map_set_page_shift(map, SIXTEENK_PAGE_SHIFT) for 64-bit binaries, so the
// syscall sanitizers use the 16 KiB user map page mask.
const PAGE_SIZE: u64 = 16384;
// FrostJIT and the x86_64 host map memory in 4 KiB pages.
const HOST_PAGE_SIZE: u64 = 4096;
// Darwin stat(2) file type bits (xnu bsd/sys/_types/_s_ifmt.h).
const S_IFIFO: u16 = 0o010000;
const S_IFCHR: u16 = 0o020000;
const S_IFDIR: u16 = 0o040000;
const S_IFBLK: u16 = 0o060000;
const S_IFREG: u16 = 0o100000;
const S_IFLNK: u16 = 0o120000;
const S_IFSOCK: u16 = 0o140000;
// xnu bsd/sys/pipe.h PIPE_SIZE; pipe_stat reports MAX(PIPE_SIZE, buffer size)
// as st_blksize and sets S_IFIFO | S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP.
const PIPE_SIZE: i64 = 16384;
const PIPE_MODE: u16 = S_IFIFO | 0o660;
// xnu bsd/kern/sys_pipe.c pipesize_blocks: possible pipe buffer sizes.
const PIPE_BUFFER_SIZES: [u64; 7] = [
    512,
    1024,
    2048,
    4096,
    4096 * 2,
    PIPE_SIZE as u64,
    PIPE_SIZE as u64 * 4,
];
const LINUX_FIONREAD: u64 = 0x541b;
const LINUX_O_NONBLOCK: i32 = 0o4000;
const LINUX_O_CLOEXEC: i32 = 0o2000000;
/// A Linux pipe that is ready takes this much without waiting (PIPE_BUF).
const READY_WRITE: usize = 4096;
// xnu bsd/sys/dirent.h. A buffer of this size gives its last 4 bytes to flags.
const GETDIRENTRIES64_EXTENDED_BUFSIZE: u64 = 1024;
const GETDIRENTRIES64_EOF: u32 = 1;
const GETDIRENTRIES_MAXBUFSIZE: u64 = 128 * 1024 * 1024; // bsd/vfs/vfs_syscalls.c
const LINUX_CLOCK_MONOTONIC: i32 = 1;
// Darwin OPEN_MAX and the default maxfilesperproc (xnu bsd/sys/syslimits.h,
// bsd/kern/kern_resource.c). xnu proc_limitgetcur_nofile returns
// MIN(RLIMIT_NOFILE soft limit, maxfilesperproc).
const MAXFILESPERPROC: u64 = 10240;
const LINUX_EISDIR: i32 = 21;
// xnu read_internal and write_internal (bsd/kern/sys_generic.c) reject larger
// counts before they look up the descriptor.
const MAX_IO_COUNT: u64 = i32::MAX as u64;
// xnu open masks the create mode with ALLPERMS and clears S_ISTXT.
const CREATE_MODE_MASK: u32 = 0o6777;
const IO_CHUNK: usize = 64 * 1024;

#[derive(Clone, Copy)]
struct StatTime {
    sec: i64,
    nsec: i64,
}

/// What xnu keeps for a pipe besides the bytes, which the host pipe holds.
struct PipeState {
    // xnu starts the read end with a 512-byte buffer and grows it through
    // choose_pipespace when a write needs more room.
    buffer_size: u64,
    // Bytes already taken from the host pipe whose copy to the guest failed.
    // They stay first in line for the next read, as xnu keeps pipe data when
    // uiomove fails.
    pending: Vec<u8>,
    // xnu pipe_touch keeps per-end times: read updates the read end's atime;
    // write updates both ends' mtime and ctime.
    read_times: [StatTime; 3],
    write_times: [StatTime; 3],
}

struct PipeEnd {
    file: File,
    is_read: bool,
    // O_NONBLOCK of this end. The host pipe always has it.
    nonblocking: AtomicBool,
    // Never held while a thread waits for the pipe.
    state: Arc<Mutex<PipeState>>,
    // xnu pipe_stat derives st_ino from the endpoint's struct pipe address.
    inode: u64,
}

impl PipeEnd {
    /// The bytes that a read can still get. Another process can write or read
    /// them too, so only the host knows.
    fn buffered(&self, state: &PipeState) -> u64 {
        pipe_available_bytes(self.file.as_raw_fd()) as u64 + state.pending.len() as u64
    }

    /// False on the write end once no process has the read end open.
    fn has_reader(&self) -> bool {
        !has_error(self.file.as_raw_fd())
    }
}

static NEXT_PIPE_INODE: AtomicU64 = AtomicU64::new(1);

struct OpenFile {
    file: File,
    // Darwin fileglob offset (`fg_offset`), shared by dup and dup2. Like
    // xnu's vn_offset_lock, it is held while the file moves.
    offset: Mutex<i64>,
    // A regular file fills the whole read count unless it ends. FIFOs and
    // devices return the bytes that are ready.
    regular: bool,
    // FREAD and FWRITE from the open flags.
    readable: bool,
    writable: bool,
}

impl OpenFile {
    fn new(mut file: File, regular: bool, readable: bool, writable: bool) -> Self {
        let offset = file.stream_position().unwrap_or(0) as i64;
        Self {
            file,
            offset: Mutex::new(offset),
            regular,
            readable,
            writable,
        }
    }

    /// Open a path with `options` from [`open_options`] for the same flags.
    fn open(options: &OpenOptions, path: &Path, flags: u32) -> Result<Self, i32> {
        let file = options.open(path).map_err(map_io_error)?;
        let regular = file.metadata().map_err(map_io_error)?.is_file();
        let access = flags & O_ACCMODE;
        Ok(Self::new(
            file,
            regular,
            access != O_WRONLY,
            access != O_RDONLY,
        ))
    }
}

enum GuestFd {
    Stdin,
    Stdout,
    Stderr,
    File(Arc<OpenFile>),
    Pipe(Arc<PipeEnd>),
    Socket(Arc<Socket>),
    Queue(Arc<Queue>),
}

impl GuestFd {
    /// Copy the descriptor. xnu `finishdup` calls `fg_ref` and shares the same
    /// fileglob, so the old and new descriptors share one open file
    /// description and offset. `Arc::clone` does the same here.
    fn duplicate(&self) -> Self {
        match self {
            Self::Stdin => Self::Stdin,
            Self::Stdout => Self::Stdout,
            Self::Stderr => Self::Stderr,
            Self::File(open) => Self::File(Arc::clone(open)),
            Self::Pipe(end) => Self::Pipe(Arc::clone(end)),
            Self::Socket(socket) => Self::Socket(Arc::clone(socket)),
            Self::Queue(queue) => Self::Queue(Arc::clone(queue)),
        }
    }

    /// For a descriptor that another process opened.
    fn from_host(file: File) -> Self {
        let file = match Socket::new(file) {
            Ok(socket) => return Self::Socket(Arc::new(socket)),
            Err(file) => file,
        };
        let regular = file.metadata().is_ok_and(|metadata| metadata.is_file());
        let access = host_flags(file.as_raw_fd()) & O_ACCMODE as i32;
        let (readable, writable) = (access != O_WRONLY as i32, access != O_RDONLY as i32);
        Self::File(Arc::new(OpenFile::new(file, regular, readable, writable)))
    }

    /// Pipes, sockets and queues are no files (DTYPE_VNODE in xnu).
    fn is_file(&self) -> bool {
        !matches!(self, Self::Pipe(_) | Self::Socket(_) | Self::Queue(_))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SyscallResult {
    pub x0: u64,
    pub x1: u64,
}

impl SyscallResult {
    pub fn one(x0: u64) -> Self {
        Self { x0, x1: 0 }
    }
}

/// What backs a guest mapping.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MappingKind {
    Anonymous,
    /// Anonymous memory made with MAP_JIT (`used_for_jit`).
    Jit,
    /// A copy-on-write file mapping, including Mach-O segments.
    PrivateFile,
    SharedFile,
}

/// One guest mapping, like the parts of a xnu `vm_map_entry` used here.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct GuestMapping {
    start: u64,
    end: u64,
    prot: u8,
    // `mprotect` cannot add a protection that is not in `max_prot`.
    max_prot: u8,
    kind: MappingKind,
    // Whole pages after the end of a mapped file. macOS raises SIGBUS there,
    // so the CPU pages stay inaccessible whatever `prot` says.
    past_end: bool,
}

/// Address and size of an `mmap` call after xnu `mmap_sanitize`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct MmapPlan {
    // Page-aligned address: the target for MAP_FIXED, otherwise a hint.
    address: u64,
    size: u64,
    // Offset of the requested file position in its page.
    page_offset: u64,
}

/// A regular file that `mmap` may map.
struct MmapFile {
    host_fd: i32,
    // Page-aligned file position of the first mapped page.
    start: u64,
    length: u64,
    shared: bool,
    max_prot: u8,
}

pub struct SyscallTable {
    fds: HashMap<u64, GuestFd>,
    // Descriptors with FD_CLOEXEC.
    close_on_exec: HashSet<u64>,
    // Processes that the guest started and did not wait for yet.
    children: Vec<processes::Child>,
    // Children from before this program was started in the same process.
    has_older_children: bool,
    /// Programs that the guest starts get the same option.
    pub missing: Missing,
    /// Guest executable basename for kinfo_proc, at most MAXCOMLEN bytes.
    pub(crate) command: [u8; 16],
    // Cached proc_limitgetcur_nofile value. It starts as the host soft
    // RLIMIT_NOFILE, and setrlimit changes it.
    nofile_limit: u64,
    // Guest mappings, sorted and without overlaps. Neighbours with the same
    // protections are merged.
    mappings: Vec<GuestMapping>,
    // Lowest address a mapping can use (xnu `vm_map_min`).
    map_min: u64,
}

impl SyscallTable {
    pub fn new() -> Self {
        let mut fds = HashMap::new();
        fds.insert(0, GuestFd::Stdin);
        fds.insert(1, GuestFd::Stdout);
        fds.insert(2, GuestFd::Stderr);
        Self {
            fds,
            close_on_exec: HashSet::new(),
            children: Vec::new(),
            has_older_children: processes::has_children(),
            missing: Missing::Refuse,
            command: [0; 16],
            nofile_limit: guest_nofile_limit(),
            mappings: Vec::new(),
            map_min: 0,
        }
    }

    /// Record an already mapped guest range so `mmap` does not allocate over
    /// it. The runner calls this for Mach-O segments, the stack and the exit
    /// trampoline.
    pub fn reserve_mapping(
        &mut self,
        start: u64,
        end: u64,
        prot: u8,
        max_prot: u8,
        kind: MappingKind,
    ) {
        self.add_mapping(GuestMapping {
            start,
            end,
            prot,
            max_prot,
            kind,
            past_end: false,
        });
    }

    /// Put addresses below `min` off limits. xnu does this for `__PAGEZERO`
    /// (vm_map_raise_min_offset) instead of creating a mapping there.
    pub fn raise_map_min(&mut self, min: u64) {
        self.map_min = self.map_min.max(min);
    }

    /// Run a system call, or return `None` for a number that is not supported.
    /// On success x0 and x1 are the two ARM64
    /// syscall return registers (xnu arm64 arm_prepare_u64_syscall_return:
    /// for an `int` return x0 = uu_rval[0] and x1 = uu_rval[1]; all calls
    /// except pipe leave x1 zero). `Err` is the Darwin errno for x0; the
    /// runner sets x1 to zero and the carry flag.
    pub fn handle(
        table: &Mutex<Self>,
        cpu: &Guest,
        number: u64,
    ) -> Option<Result<SyscallResult, i32>> {
        let result = match number {
            DARWIN_READ | DARWIN_WRITE => {
                Some(Self::read_or_write(table, cpu, number == DARWIN_READ))
            }
            DARWIN_WAIT4 => Some(Self::wait4(table, cpu)),
            DARWIN_IOCTL => Some(Self::ioctl(table, cpu)),
            _ => Self::waiting_file_call(table, cpu, number)
                .or_else(|| Self::waiting_socket_call(table, cpu, number)),
        };
        match result {
            Some(result) => Some(result.map(SyscallResult::one)),
            None => lock(table).handle_locked(cpu, number),
        }
    }

    fn read_or_write(table: &Mutex<Self>, cpu: &Guest, reading: bool) -> Result<u64, i32> {
        let count = cpu.x(2);
        if count > MAX_IO_COUNT {
            return Err(EINVAL);
        }
        let file = lock(table).descriptor(u64::from(cpu.x(0) as u32))?;
        if reading {
            read(cpu, &file, cpu.x(1), count)
        } else {
            write(cpu, &file, cpu.x(1), count)
        }
    }

    fn handle_locked(&mut self, cpu: &Guest, number: u64) -> Option<Result<SyscallResult, i32>> {
        let result = match number {
            DARWIN_OPEN => self.open(cpu, AT_FDCWD, 0),
            DARWIN_OPENAT | DARWIN_OPENAT_NOCANCEL => self.open(cpu, cpu.x(0), 1),
            DARWIN_CLOSE => self.close(cpu),
            DARWIN_UNLINK => self.unlink(cpu),
            DARWIN_DUP => self.dup(cpu),
            DARWIN_PIPE => return Some(self.pipe()),
            _ if let Some(result) = self.socket_call(cpu, number) => return Some(result),
            DARWIN_MSYNC => self.msync(cpu),
            DARWIN_MUNMAP => self.munmap(cpu),
            DARWIN_MPROTECT => self.mprotect(cpu),
            DARWIN_MADVISE => self.madvise(cpu),
            DARWIN_DUP2 => self.dup2(cpu),
            DARWIN_GETTIMEOFDAY => self.gettimeofday(cpu),
            DARWIN_RENAME => self.rename(cpu),
            DARWIN_MKDIR => self.mkdir(cpu),
            DARWIN_STAT => self.stat(cpu, false),
            DARWIN_FSTAT => self.fstat(cpu, false),
            DARWIN_MMAP => self.mmap(cpu),
            DARWIN_LSEEK => self.lseek(cpu),
            DARWIN_STAT64 => self.stat(cpu, true),
            DARWIN_FSTAT64 => self.fstat(cpu, true),
            DARWIN_GETDIRENTRIES64 => self.getdirentries64(cpu),
            _ => match self.file_call(cpu, number) {
                Some(result) => result,
                None => {
                    (self.system_call(cpu, number)).or_else(|| self.process_call(cpu, number))?
                }
            },
        };
        Some(result.map(SyscallResult::one))
    }

    /// A descriptor for a call that may wait. It is used without the lock on
    /// the table, so that other threads can go on.
    fn descriptor(&self, fd: u64) -> Result<GuestFd, i32> {
        self.fds.get(&fd).map(GuestFd::duplicate).ok_or(EBADF)
    }

    /// The path, the flags and the mode are in the registers from `first` on.
    fn open(&mut self, cpu: &Guest, folder: u64, first: u32) -> Result<u64, i32> {
        let flags = cpu.x(first + 1) as u32;
        let mode = cpu.x(first + 2) as u32;

        let options = open_options(flags, mode)?;
        // xnu open1 checks the access mode, then takes a descriptor, and only
        // then reads the path. A full table must not create or truncate a
        // file.
        let fd = self.alloc_fd().ok_or(EMFILE)?;
        let path = self.path_at(cpu, folder, cpu.x(first))?;
        let file = OpenFile::open(&options, &path, flags)?;
        if flags & O_CLOEXEC != 0 {
            self.close_on_exec.insert(fd);
        }
        self.fds.insert(fd, GuestFd::File(Arc::new(file)));
        Ok(fd)
    }

    fn close(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        self.close_on_exec.remove(&fd);
        self.end_events(fd);
        match self.fds.remove(&fd) {
            Some(_) => Ok(0),
            None => Err(EBADF),
        }
    }

    fn unlink(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let path = read_guest_path(cpu, cpu.x(0))?;
        file_calls::unlink(Path::new(OsStr::from_bytes(&path)))
    }

    fn ioctl(table: &Mutex<Self>, cpu: &Guest) -> Result<u64, i32> {
        let result = lock(table).file_ioctl(cpu);
        result.unwrap_or_else(|| terminal::terminal_call(table, cpu))
    }

    fn rename(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let from = read_guest_path(cpu, cpu.x(0))?;
        let to = read_guest_path(cpu, cpu.x(1))?;
        fs::rename(OsStr::from_bytes(&from), OsStr::from_bytes(&to)).map_err(map_io_error)?;
        Ok(0)
    }

    fn mkdir(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let path = read_guest_path(cpu, cpu.x(0))?;
        // xnu mkdir keeps the ACCESSPERMS bits. The host applies its umask.
        fs::DirBuilder::new()
            .mode(cpu.x(1) as u32 & 0o777)
            .create(OsStr::from_bytes(&path))
            .map_err(map_io_error)?;
        Ok(0)
    }

    /// xnu getdirentries64 (bsd/vfs/vfs_syscalls.c). Records are a struct
    /// dirent cut off after the name's NUL, in steps of 8 bytes.
    fn getdirentries64(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let (buffer, size, position) = (cpu.x(1), cpu.x(2), cpu.x(3));
        let open = match self.fds.get(&fd).ok_or(EBADF)? {
            GuestFd::File(open) if open.readable => open,
            GuestFd::File(_) => return Err(EBADF),
            _ => return Err(EINVAL),
        };
        if !open.file.metadata().map_err(map_io_error)?.is_dir() {
            return Err(EINVAL);
        }
        let extended = size >= GETDIRENTRIES64_EXTENDED_BUFSIZE;
        let room = (size - if extended { 4 } else { 0 }).min(GETDIRENTRIES_MAXBUFSIZE);

        // A Darwin record is at most 8 bytes longer than the Linux one, which
        // has at least 24, so three quarters of the room always fit.
        let mut host = vec![0u8; (room / 4 * 3).min(1024 * 1024) as usize];
        let host_fd = open.file.as_raw_fd();
        let mut offset = lock(&open.offset);
        if unsafe { host_lseek(host_fd, *offset, L_SET) } < 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }
        let count = unsafe { getdents64(host_fd, host.as_mut_ptr().cast(), host.len()) };
        if count < 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }

        let mut records = Vec::with_capacity(room as usize);
        let mut rest = &host[..count as usize];
        // struct linux_dirent64: d_ino, d_off, d_reclen, d_type, d_name.
        while rest.len() >= 19 {
            let length = usize::from(u16::from_le_bytes([rest[16], rest[17]]));
            let (record, next) = rest.split_at(length.min(rest.len()));
            rest = next;
            let name = record[19..].split(|byte| *byte == 0).next();
            let name = name.expect("split returns one part");
            let darwin_length = (21 + name.len() + 1).next_multiple_of(8);
            let start = records.len();
            records.extend_from_slice(&record[..16]); // d_ino, d_seekoff
            records.extend_from_slice(&(darwin_length as u16).to_le_bytes());
            records.extend_from_slice(&(name.len() as u16).to_le_bytes());
            records.push(record[18]); // the DT_ values are the same
            records.extend_from_slice(name);
            records.resize(start + darwin_length, 0);
        }
        if !records.is_empty() && !cpu.write(buffer, &records) {
            return Err(EFAULT);
        }
        let start = *offset;
        *offset = unsafe { host_lseek(host_fd, 0, L_INCR) }.max(0);
        if !cpu.write(position, &start.to_le_bytes()) {
            return Err(EFAULT);
        }
        let flags = if records.is_empty() {
            GETDIRENTRIES64_EOF
        } else {
            0
        };
        if extended && !cpu.write(buffer + room, &flags.to_le_bytes()) {
            return Err(EFAULT);
        }
        Ok(records.len() as u64)
    }

    fn dup(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let old = u64::from(cpu.x(0) as u32);
        let source = self.fds.get(&old).ok_or(EBADF)?;
        // Allocate the guest slot first, as xnu fdalloc does.
        let new = self.alloc_fd().ok_or(EMFILE)?;
        let copy = source.duplicate();
        self.fds.insert(new, copy);
        Ok(new)
    }

    fn dup2(&mut self, cpu: &Guest) -> Result<u64, i32> {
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
        self.end_events(new);
        // Replacing a descriptor closes the old target, as xnu dup2 does
        // through `fp_close_and_unlock`.
        self.fds.insert(new, copy);
        Ok(new)
    }

    fn lseek(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let offset = cpu.x(1) as i64;
        let whence = cpu.x(2) as i32;
        match self.fds.get(&fd).ok_or(EBADF)? {
            GuestFd::Stdin => lseek_borrow_host_file(0, offset, whence),
            GuestFd::Stdout => lseek_borrow_host_file(1, offset, whence),
            GuestFd::Stderr => lseek_borrow_host_file(2, offset, whence),
            GuestFd::Pipe(_) | GuestFd::Socket(_) | GuestFd::Queue(_) => Err(ESPIPE),
            GuestFd::File(open) => {
                let host_fd = open.file.as_raw_fd();
                let metadata = open.file.metadata().map_err(map_io_error)?;
                let file = SeekFile::from_metadata(host_fd, &metadata);
                let mut current = lock(&open.offset);
                match plan_lseek(file, offset, whence, *current)? {
                    SeekStep::Move(next) => {
                        // xnu sets fg_offset and does not call VNOP_SEEK. Keep
                        // the host descriptor position in sync for host I/O.
                        let positioned = unsafe { host_lseek(host_fd, next, L_SET) };
                        if positioned < 0 && !file.is_char {
                            return Err(map_io_error(io::Error::last_os_error()));
                        }
                        *current = next;
                        Ok(next as u64)
                    }
                    SeekStep::Host => {
                        let host_whence = host_whence(whence);
                        let result = unsafe { host_lseek(host_fd, offset, host_whence) };
                        if result < 0 {
                            return Err(map_io_error(io::Error::last_os_error()));
                        }
                        *current = result;
                        Ok(result as u64)
                    }
                }
            }
        }
    }

    /// Darwin `mmap` (197). The checks and flag combinations follow xnu
    /// `mmap` (bsd/kern/kern_mman.c) for a current SDK. The code-signing
    /// entitlement check for MAP_JIT is skipped because Idunn has no code
    /// signing.
    fn mmap(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let length = cpu.x(1);
        let prot = effective_prot(cpu.x(2) as u32);
        let raw_flags = cpu.x(3) as u32;
        let fd = cpu.x(4) as i32;
        let offset = cpu.x(5);

        let plan = plan_mmap(cpu.x(0), length, offset, raw_flags)?;
        let flags = validate_mmap_flags(raw_flags, prot)?;
        let file = if flags & MAP_ANON != 0 {
            // For MAP_ANON, xnu takes the flags of a VM allocation from here (mach/vm_statistics.h).
            // The tag only tells tools what memory is for, and nothing here takes back
            // purgeable memory. What asks for a size or place of pages fails.
            const VM_FLAGS_ALIAS_MASK: i32 = 0xff00_0000_u32 as i32;
            const VM_FLAGS_PURGABLE: i32 = 0x2;
            if fd != -1 && fd & !(VM_FLAGS_ALIAS_MASK | VM_FLAGS_PURGABLE) != 0 {
                return Err(EINVAL);
            }
            None
        } else {
            Some(self.mmap_file(fd, prot, flags, offset - plan.page_offset)?)
        };
        if length == 0 {
            // xnu returns success without setting the return value; the
            // syscall layer starts uu_rval[0] at zero.
            return Ok(0);
        }

        let size = plan.size;
        let target = if flags & MAP_FIXED != 0 {
            // vm_map_locate_space_fixed returns KERN_INVALID_ADDRESS here.
            if plan.address < self.map_min {
                return Err(ENOMEM);
            }
            plan.address
        } else {
            self.find_mmap_address(size, plan.address).ok_or(ENOMEM)?
        };

        let paused = cpu.pause();
        if flags & MAP_FIXED != 0 {
            // MAP_FIXED replaces any existing mapping in the range. Other
            // threads stay stopped until the new one is there.
            if !paused.unmap(target, size) {
                return Err(ENOMEM);
            }
            self.remove_mapping(target, target + size);
        }
        let Some(file) = file else {
            if !paused.map(target, size, prot) {
                return Err(ENOMEM);
            }
            let kind = if flags & MAP_JIT != 0 {
                MappingKind::Jit
            } else {
                MappingKind::Anonymous
            };
            self.reserve_mapping(target, target + size, prot, PROT_ALL, kind);
            return Ok(target);
        };

        let backed = match map_file_pages(&paused, target, size, prot, &file) {
            Ok(backed) => backed,
            Err(errno) => {
                paused.unmap(target, size);
                return Err(errno);
            }
        };
        drop(paused);
        let mapping = GuestMapping {
            start: target,
            end: target + backed,
            prot,
            max_prot: file.max_prot,
            kind: if file.shared {
                MappingKind::SharedFile
            } else {
                MappingKind::PrivateFile
            },
            past_end: false,
        };
        self.add_mapping(mapping);
        self.add_mapping(GuestMapping {
            start: target + backed,
            end: target + size,
            past_end: true,
            ..mapping
        });
        Ok(target + plan.page_offset)
    }

    /// Check the descriptor of a file `mmap` in xnu order: lookup, file type,
    /// then the access mode against the protection. `max_prot` always has
    /// EXEC and so READ; a shared mapping gets WRITE only from a writable
    /// descriptor.
    fn mmap_file(&self, fd: i32, prot: u8, flags: u32, start: u64) -> Result<MmapFile, i32> {
        let guest = self.fds.get(&u64::from(fd as u32)).ok_or(EBADF)?;
        let (host_fd, readable, writable) = match guest {
            GuestFd::Stdin => (0, true, false),
            GuestFd::Stdout => (1, false, true),
            GuestFd::Stderr => (2, false, true),
            GuestFd::File(open) => (open.file.as_raw_fd(), open.readable, open.writable),
            GuestFd::Pipe(_) | GuestFd::Socket(_) | GuestFd::Queue(_) => return Err(EINVAL),
        };
        let metadata = borrow_host_file(host_fd).metadata().map_err(map_io_error)?;
        if metadata.file_type().is_char_device() {
            return Err(ENODEV);
        }
        if !metadata.is_file() {
            return Err(EINVAL);
        }
        // xnu allows PROT_NONE here, but the host cannot map a file that is
        // not open for reading.
        if !readable {
            return Err(EACCES);
        }
        let shared = flags & MAP_SHARED != 0;
        let mut max_prot = PROT_ALL;
        if shared && !writable {
            if u32::from(prot) & PROT_WRITE != 0 {
                return Err(EACCES);
            }
            max_prot &= !(PROT_WRITE as u8);
        }
        if flags & MAP_RESILIENT_CODESIGN != 0 {
            max_prot &= prot;
        }
        Ok(MmapFile {
            host_fd,
            start,
            length: metadata.len(),
            shared,
            max_prot,
        })
    }

    /// Darwin `msync` (65). Shared file pages are host shared mappings, so
    /// only a synchronous call has work to do. As in xnu `vm_map_msync`, a
    /// hole fails with ENOMEM after the mapped parts are written.
    fn msync(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let address = cpu.x(0);
        let length = cpu.x(1);
        let flags = cpu.x(2) as i32;
        if address & (PAGE_SIZE - 1) != 0 || length == 0 {
            return Err(EINVAL);
        }
        let end = align_end(address, length)?;
        if flags & (MS_SYNC | MS_ASYNC) == MS_SYNC | MS_ASYNC {
            return Err(EINVAL);
        }
        if flags & (MS_ASYNC | MS_KILLPAGES | MS_DEACTIVATE) == 0 {
            for mapping in self.mappings_in(address, end) {
                if mapping.kind != MappingKind::SharedFile || mapping.past_end {
                    continue;
                }
                let size = (mapping.end - mapping.start) as usize;
                // An inaccessible range has no host pointer. Its pages are
                // still in the host page cache.
                // It stays mapped, because `munmap` needs the table too.
                let Some(pointer) = cpu.cpu.host_read_ptr(mapping.start, size) else {
                    continue;
                };
                if unsafe { host_msync(pointer.as_ptr(), size, LINUX_MS_SYNC) } != 0 {
                    return Err(EIO);
                }
            }
        }
        if !self.range_is_mapped(address, end) {
            return Err(ENOMEM);
        }
        Ok(0)
    }

    /// Darwin `munmap` (73): the start must be page aligned and the length
    /// must not be zero; the end is rounded up to a page (xnu
    /// munmap_sanitize, bsd/kern/kern_mman.c).
    fn munmap(&mut self, cpu: &Guest) -> Result<u64, i32> {
        self.unmap(cpu, cpu.x(0), cpu.x(1))
    }

    /// New memory for something that the host gives the program.
    pub fn allocate(&mut self, cpu: &Guest, length: u64) -> Option<u64> {
        let size = align_end(0, length).ok()?;
        let address = self.find_mmap_address(size, 0)?;
        let prot = (PROT_READ | PROT_WRITE) as u8;
        if !cpu.pause().map(address, size, prot) {
            return None;
        }
        self.reserve_mapping(
            address,
            address + size,
            prot,
            PROT_ALL,
            MappingKind::Anonymous,
        );
        Some(address)
    }

    pub fn is_mapped(&self, address: u64) -> bool {
        self.overlaps_mapping(address, address.saturating_add(1))
    }

    pub fn unmap(&mut self, cpu: &Guest, address: u64, length: u64) -> Result<u64, i32> {
        if address & (PAGE_SIZE - 1) != 0 || length == 0 {
            return Err(EINVAL);
        }
        let end = align_end(address, length)?;
        let size = end - address;
        if !cpu.pause().unmap(address, size) {
            return Err(EINVAL);
        }
        self.remove_mapping(address, end);
        Ok(0)
    }

    /// Darwin `mprotect` (74): the start must be page aligned, the length is
    /// rounded up, a range with an unmapped page fails with ENOMEM, and a
    /// protection above the mapping's maximum fails with EACCES (xnu
    /// mprotect, bsd/kern/kern_mman.c). WRITE and EXEC imply READ.
    fn mprotect(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let address = cpu.x(0);
        let length = cpu.x(1);
        let prot = effective_prot(cpu.x(2) as u32);
        if address & (PAGE_SIZE - 1) != 0 {
            return Err(EINVAL);
        }
        if length == 0 {
            return Ok(0);
        }
        let end = align_end(address, length)?;
        self.check_protect(address, end, prot)?;
        let cpu = cpu.pause();
        for mapping in self.mappings_in(address, end) {
            let size = mapping.end - mapping.start;
            if !mapping.past_end && !cpu.protect(mapping.start, size, prot) {
                return Err(ENOMEM);
            }
            self.add_mapping(GuestMapping { prot, ..mapping });
        }
        Ok(0)
    }

    /// First pass of xnu `vm_map_protect` (osfmk/vm/vm_map.c): walk the range
    /// in address order and stop at the first hole or protection failure.
    fn check_protect(&self, start: u64, end: u64, prot: u8) -> Result<(), i32> {
        let mut covered = start;
        for mapping in self.mappings_in(start, end) {
            if mapping.start != covered {
                return Err(ENOMEM);
            }
            if prot & !mapping.max_prot != 0 {
                return Err(EACCES);
            }
            covered = mapping.end;
        }
        if covered < end {
            return Err(ENOMEM);
        }
        Ok(())
    }

    /// Darwin `madvise` (75). MADV_ZERO clears the range. Other advice is
    /// accepted for known behaviors but the pages are not discarded yet.
    /// Unknown behaviors fail with EINVAL; MADV_PAGEOUT returns ENOTSUP on
    /// release kernels.
    fn madvise(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let behavior = cpu.x(2) as i32;
        let (start, size) = plan_madvise(cpu.x(0), cpu.x(1), behavior)?;
        // mach_vm_behavior_set returns success for an empty range before it
        // looks at the map (VM_SANITIZE_FLAGS_SIZE_ZERO_SUCCEEDS).
        if size == 0 {
            return Ok(0);
        }
        let end = start + size;
        self.check_madvise(start, end, behavior)?;
        if behavior == MADV_ZERO {
            self.zero_range(&cpu.pause(), start, end)?;
        }
        Ok(0)
    }

    /// Check a non-empty range as xnu `vm_map_behavior_set` does. A range
    /// outside the map limits returns `KERN_NO_SPACE` (`ENOMEM`), and the
    /// behavior helpers return `KERN_INVALID_ADDRESS` (`EINVAL`) for a hole.
    fn check_madvise(&self, start: u64, end: u64, behavior: i32) -> Result<(), i32> {
        if start < self.map_min || end > USER_MAP_MAX {
            return Err(ENOMEM);
        }
        if !self.range_is_mapped(start, end) {
            return Err(EINVAL);
        }
        if behavior == MADV_ZERO_WIRED_PAGES
            && self.mappings_in(start, end).iter().any(|mapping| {
                mapping.kind == MappingKind::Jit || u32::from(mapping.prot) & PROT_WRITE == 0
            })
        {
            return Err(EPERM);
        }
        Ok(())
    }

    /// xnu `vm_map_zero` (osfmk/vm/vm_map.c): clear each mapping in address
    /// order and stop at the first one that is not writable, is executable or
    /// is not plain anonymous memory. Mapping the pages again gives
    /// zero-filled pages without touching the whole range.
    fn zero_range(&self, cpu: &Cpu, start: u64, end: u64) -> Result<(), i32> {
        for mapping in self.mappings_in(start, end) {
            let prot = u32::from(mapping.prot);
            if prot & PROT_WRITE == 0 || prot & PROT_EXEC != 0 {
                return Err(EPERM);
            }
            match mapping.kind {
                MappingKind::Anonymous => {}
                // vm_object_zero_preflight: KERN_NO_ACCESS for copy-on-write
                // memory and KERN_PROTECTION_FAILURE for a file's own pages.
                MappingKind::PrivateFile => return Err(ENOTSUP),
                MappingKind::Jit | MappingKind::SharedFile => return Err(EPERM),
            }
            let size = mapping.end - mapping.start;
            if !cpu.unmap(mapping.start, size) || !cpu.map(mapping.start, size, mapping.prot) {
                return Err(EINVAL);
            }
        }
        Ok(())
    }

    /// Darwin `pipe` (42) has no user arguments. xnu `pipe` stores the read
    /// end in retval[0], the write end in retval[1], and the ARM64 return path
    /// writes those to x0 and x1 (bsd/kern/sys_pipe.c,
    /// bsd/dev/arm/systemcalls.c). If the second falloc fails, xnu frees the
    /// first descriptor; if fewer than two guest slots are free we return
    /// EMFILE as fdalloc does.
    fn pipe(&mut self) -> Result<SyscallResult, i32> {
        let (read_fd, write_fd) = self.alloc_two_fds().ok_or(EMFILE)?;
        let mut host = [0i32; 2];
        // The guest waits in `poll`, so that the end of the process wakes it.
        if unsafe { host_pipe(host.as_mut_ptr(), LINUX_O_NONBLOCK | LINUX_O_CLOEXEC) } != 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }
        let read_file = unsafe { File::from_raw_fd(host[0]) };
        let write_file = unsafe { File::from_raw_fd(host[1]) };
        let now = now_timespec();
        let state = Arc::new(Mutex::new(PipeState {
            buffer_size: PIPE_BUFFER_SIZES[0],
            pending: Vec::new(),
            read_times: [now; 3],
            write_times: [now; 3],
        }));
        self.fds.insert(
            read_fd,
            GuestFd::Pipe(Arc::new(PipeEnd {
                file: read_file,
                is_read: true,
                nonblocking: AtomicBool::new(false),
                state: Arc::clone(&state),
                inode: next_pipe_inode(),
            })),
        );
        self.fds.insert(
            write_fd,
            GuestFd::Pipe(Arc::new(PipeEnd {
                file: write_file,
                is_read: false,
                nonblocking: AtomicBool::new(false),
                state,
                inode: next_pipe_inode(),
            })),
        );
        Ok(SyscallResult {
            x0: read_fd,
            x1: write_fd,
        })
    }

    fn alloc_two_fds(&self) -> Option<(u64, u64)> {
        let mut first = None;
        for fd in 0..self.nofile_limit {
            if !self.fds.contains_key(&fd) {
                match first {
                    None => first = Some(fd),
                    Some(first_fd) => return Some((first_fd, fd)),
                }
            }
        }
        None
    }

    /// xnu stat (188) and stat64 (338): resolve the path (following symlinks
    /// because fstatat_internal gets flag 0), build the stat fields, then
    /// copyout the user struct. Lookup errors win over a bad output pointer,
    /// as in xnu `fstatat_internal` (bsd/vfs/vfs_syscalls.c).
    /// xnu gettimeofday (bsd/kern/kern_time.c): x0 gets a timeval with 64-bit
    /// seconds and 32-bit microseconds, x1 a timezone, which is all zeros by
    /// default, and x2 the mach_absolute_time of the same moment. Each may be
    /// NULL.
    fn gettimeofday(&self, cpu: &Guest) -> Result<u64, i32> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default();
        let mut time = ByteWriter::new(16);
        time.u64(now.as_secs());
        time.u32(now.subsec_micros());
        time.zeros(4);
        // FrostJIT's cntvct_el0 is the host's CLOCK_MONOTONIC in nanoseconds.
        let mut monotonic = [0i64; 2];
        if unsafe { clock_gettime(LINUX_CLOCK_MONOTONIC, monotonic.as_mut_ptr()) } != 0 {
            return Err(EINVAL);
        }
        let ticks = monotonic[0] as u64 * 1_000_000_000 + monotonic[1] as u64;
        for (register, value) in [
            (0, time.bytes.as_slice()),
            (1, &[0; 8]),
            (2, &ticks.to_le_bytes()),
        ] {
            let address = cpu.x(register);
            if address != 0 && !cpu.write(address, value) {
                return Err(EFAULT);
            }
        }
        Ok(0)
    }

    fn stat(&self, cpu: &Guest, isstat64: bool) -> Result<u64, i32> {
        let path = read_guest_path(cpu, cpu.x(0))?;
        let metadata = fs::metadata(Path::new(OsStr::from_bytes(&path))).map_err(map_stat_error)?;
        let stat = stat_from_metadata(&metadata)?;
        // xnu fstatat_internal sets source.sb.st_nlink = 1 only after
        // munge_user64_stat64/stat copies nlink into the destination, so the
        // struct written to the guest keeps the nlink from vn_stat.
        let bytes = encode_stat(&stat, isstat64);
        if !cpu.write(cpu.x(1), &bytes) {
            return Err(EFAULT);
        }
        Ok(0)
    }

    /// xnu fstat (189) and fstat64 (339): fp_lookup (EBADF) first, then the
    /// file stat, then copyout. Pipes use pipe_stat (bsd/kern/sys_pipe.c);
    /// files and standard streams use vn_stat fields.
    fn fstat(&self, cpu: &Guest, isstat64: bool) -> Result<u64, i32> {
        let fd = u64::from(cpu.x(0) as u32);
        let ub = cpu.x(1);
        let guest = self.fds.get(&fd).ok_or(EBADF)?;
        let stat = match guest {
            GuestFd::Stdin => stdio_stat(0)?,
            GuestFd::Stdout => stdio_stat(1)?,
            GuestFd::Stderr => stdio_stat(2)?,
            GuestFd::File(open) => {
                let metadata = open.file.metadata().map_err(map_io_error)?;
                stat_from_metadata(&metadata)?
            }
            GuestFd::Pipe(end) => pipe_stat(end),
            GuestFd::Socket(socket) => socket.stat()?,
            GuestFd::Queue(queue) => queue.stat(),
        };
        let bytes = encode_stat(&stat, isstat64);
        if !cpu.write(ub, &bytes) {
            return Err(EFAULT);
        }
        Ok(0)
    }

    /// Give the guest a number for a descriptor of the host, to wait for it and
    /// to read it. Programs that the guest starts do not get it.
    pub fn share(&mut self, host: RawFd) -> Option<u64> {
        let fd = self.alloc_fd()?;
        // SAFETY: the caller's descriptor is open during the call.
        let copy = unsafe { BorrowedFd::borrow_raw(host) }.try_clone_to_owned();
        let file = OpenFile::new(copy.ok()?.into(), false, true, false);
        self.fds.insert(fd, GuestFd::File(Arc::new(file)));
        self.close_on_exec.insert(fd);
        Some(fd)
    }

    fn alloc_fd(&self) -> Option<u64> {
        (0..self.nofile_limit).find(|fd| !self.fds.contains_key(fd))
    }

    /// Add a mapping and replace whatever was in its range.
    fn add_mapping(&mut self, mapping: GuestMapping) {
        if mapping.start >= mapping.end {
            return;
        }
        self.remove_mapping(mapping.start, mapping.end);
        let index = self
            .mappings
            .partition_point(|old| old.start < mapping.start);
        self.mappings.insert(index, mapping);
        self.mappings.dedup_by(|next, previous| {
            let same = previous.end == next.start
                && previous.prot == next.prot
                && previous.max_prot == next.max_prot
                && previous.kind == next.kind
                && previous.past_end == next.past_end;
            if same {
                previous.end = next.end;
            }
            same
        });
    }

    fn remove_mapping(&mut self, start: u64, end: u64) {
        if start >= end {
            return;
        }
        let mut remain = Vec::with_capacity(self.mappings.len() + 1);
        for old in self.mappings.drain(..) {
            if old.end <= start || old.start >= end {
                remain.push(old);
                continue;
            }
            if old.start < start {
                remain.push(GuestMapping { end: start, ..old });
            }
            if old.end > end {
                remain.push(GuestMapping { start: end, ..old });
            }
        }
        self.mappings = remain;
    }

    /// The parts of the mappings that are inside `start..end`, in address
    /// order.
    fn mappings_in(&self, start: u64, end: u64) -> Vec<GuestMapping> {
        self.mappings
            .iter()
            .filter(|mapping| mapping.start < end && start < mapping.end)
            .map(|mapping| GuestMapping {
                start: mapping.start.max(start),
                end: mapping.end.min(end),
                ..*mapping
            })
            .collect()
    }

    fn overlaps_mapping(&self, start: u64, end: u64) -> bool {
        self.mappings
            .iter()
            .any(|mapping| mapping.start < end && start < mapping.end)
    }

    fn range_is_mapped(&self, start: u64, end: u64) -> bool {
        let mut covered = start;
        for mapping in &self.mappings {
            if covered >= end || mapping.start > covered {
                break;
            }
            covered = covered.max(mapping.end);
        }
        covered >= end
    }

    /// Pick an address for `mmap`. A non-zero hint is used when
    /// it is free; otherwise the first free gap from MMAP_BASE wins.
    fn find_mmap_address(&self, size: u64, hint: u64) -> Option<u64> {
        if hint != 0 {
            if let Some(end) = hint.checked_add(size) {
                if hint >= PAGE_SIZE.max(self.map_min)
                    && end <= MMAP_LIMIT
                    && !self.overlaps_mapping(hint, end)
                {
                    return Some(hint);
                }
            }
        }
        let mut candidate = MMAP_BASE;
        for mapping in &self.mappings {
            if mapping.end <= candidate {
                continue;
            }
            let candidate_end = candidate.checked_add(size)?;
            if mapping.start >= candidate_end {
                break;
            }
            candidate = mapping.end;
            if candidate >= MMAP_LIMIT {
                return None;
            }
        }
        let end = candidate.checked_add(size)?;
        if candidate >= MMAP_BASE && end <= MMAP_LIMIT && !self.overlaps_mapping(candidate, end) {
            Some(candidate)
        } else {
            None
        }
    }
}

unsafe extern "C" {
    #[link_name = "lseek"]
    fn host_lseek(fd: i32, offset: i64, whence: i32) -> i64;
    #[link_name = "msync"]
    fn host_msync(address: *mut c_void, length: usize, flags: i32) -> i32;
    #[link_name = "pipe2"]
    fn host_pipe(fds: *mut i32, flags: i32) -> i32;
    fn isatty(fd: i32) -> i32;
    fn clock_gettime(clock: i32, time: *mut i64) -> i32;
    fn getdents64(fd: i32, buffer: *mut c_void, size: usize) -> isize;
    fn getuid() -> u32;
    fn getgid() -> u32;
    fn ioctl(fd: i32, request: u64, ...) -> i32;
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

fn lseek_borrow_host_file(fd: i32, offset: i64, whence: i32) -> Result<u64, i32> {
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

fn round_up_page(value: u64) -> Option<u64> {
    if value == 0 {
        return Some(0);
    }
    value
        .checked_add(PAGE_SIZE - 1)
        .map(|value| value & !(PAGE_SIZE - 1))
}

/// Align `address + length` up to a page. Overflow and wrap past the start
/// page fail with EINVAL, as vm_sanitize_addr_size does (xnu
/// osfmk/vm/vm_sanitize.c).
fn align_end(address: u64, length: u64) -> Result<u64, i32> {
    let unaligned = address.checked_add(length).ok_or(EINVAL)?;
    let end = unaligned
        .checked_add(PAGE_SIZE - 1)
        .map(|value| value & !(PAGE_SIZE - 1))
        .ok_or(EINVAL)?;
    if end <= address {
        return Err(EINVAL);
    }
    Ok(end)
}

/// xnu `mmap_sanitize` (bsd/kern/kern_mman.c). The file position may be
/// unaligned without MAP_UNIX03: the mapping starts at its page and the
/// result points at the position. A MAP_FIXED address must have the same
/// offset in its page.
fn plan_mmap(address: u64, length: u64, offset: u64, flags: u32) -> Result<MmapPlan, i32> {
    let page_offset = offset & (PAGE_SIZE - 1);
    if flags & MAP_UNIX03 != 0 && (length == 0 || page_offset != 0) {
        return Err(EINVAL);
    }
    if length != 0 {
        align_end(offset, length)?;
    }
    if flags & MAP_FIXED != 0 {
        let start = address & !(PAGE_SIZE - 1);
        if address - start != page_offset {
            return Err(EINVAL);
        }
        let size = if length == 0 {
            0
        } else {
            align_end(address, length)? - start
        };
        return Ok(MmapPlan {
            address: start,
            size,
            page_offset,
        });
    }
    Ok(MmapPlan {
        address: round_up_page(address).unwrap_or(0),
        size: if length == 0 {
            0
        } else {
            align_end(page_offset, length)?
        },
        page_offset,
    })
}

/// Map `size` bytes of a file at `target`. Returns the size of the part that
/// has file pages; the rest is past the end of the file and inaccessible.
/// The tail of the last file page is zero-filled.
fn map_file_pages(
    cpu: &Cpu,
    target: u64,
    size: u64,
    prot: u8,
    file: &MmapFile,
) -> Result<u64, i32> {
    let available = file.length.saturating_sub(file.start).min(size);
    let backed = round_up_page(available).ok_or(EINVAL)?;
    if file.shared {
        // The CPU maps the file in host pages, so a guest page can end with
        // host pages that are past the end of the file.
        let shared = available.next_multiple_of(HOST_PAGE_SIZE);
        if shared > 0 && !cpu.map_shared(target, shared, file.host_fd, file.start, prot) {
            return Err(ENOMEM);
        }
        if shared < backed && !cpu.map(target + shared, backed - shared, prot) {
            return Err(ENOMEM);
        }
    } else if backed > 0 {
        // Copy the pages now: the CPU has no private file mapping.
        if !cpu.map(target, backed, (PROT_READ | PROT_WRITE) as u8) {
            return Err(ENOMEM);
        }
        let host = borrow_host_file(file.host_fd);
        let mut buf = vec![0u8; available.min(IO_CHUNK as u64) as usize];
        let mut done = 0;
        while done < available {
            let want = (available - done).min(IO_CHUNK as u64) as usize;
            let n = match host.read_at(&mut buf[..want], file.start + done) {
                Ok(0) => break,
                Ok(n) => n,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(map_io_error(error)),
            };
            if !cpu.write(target + done, &buf[..n]) {
                return Err(ENOMEM);
            }
            done += n as u64;
        }
        if !cpu.protect(target, backed, prot) {
            return Err(ENOMEM);
        }
    }
    if backed < size && !cpu.map(target + backed, size - backed, 0) {
        return Err(ENOMEM);
    }
    Ok(backed)
}

/// Keep the low three protection bits and add READ when WRITE or EXEC is
/// requested, as xnu mmap/mprotect do (radar 3936456 in kern_mman.c).
fn effective_prot(prot: u32) -> u8 {
    let mut prot = (prot & 7) as u8;
    if prot & (PROT_WRITE | PROT_EXEC) as u8 != 0 {
        prot |= PROT_READ as u8;
    }
    prot
}

/// Validate the mmap flags from xnu mmap (bsd/kern/kern_mman.c) and return
/// the flags after the MAP_SHARED/MAP_RESILIENT_MEDIA compatibility fixup.
fn validate_mmap_flags(mut flags: u32, prot: u8) -> Result<u32, i32> {
    if flags & !SUPPORTED_MAP_FLAGS != 0 {
        return Err(EINVAL);
    }
    if flags & MAP_UNIX03 != 0 && flags & (MAP_PRIVATE | MAP_SHARED) == 0 {
        return Err(EINVAL);
    }
    if flags & MAP_JIT != 0
        && (flags & MAP_FIXED != 0
            || flags & MAP_SHARED != 0
            || flags & MAP_ANON == 0
            || flags & MAP_RESILIENT_CODESIGN != 0
            || flags & MAP_RESILIENT_MEDIA != 0
            || flags & MAP_TPRO != 0)
    {
        return Err(EINVAL);
    }
    if flags & MAP_RESILIENT_CODESIGN != 0 {
        if flags & (MAP_ANON | MAP_JIT | MAP_TPRO) != 0 {
            return Err(EINVAL);
        }
        let reject = if flags & MAP_PRIVATE != 0 {
            PROT_EXEC
        } else {
            PROT_WRITE | PROT_EXEC
        };
        if u32::from(prot) & reject != 0 {
            return Err(EPERM);
        }
    }
    if flags & MAP_SHARED != 0 {
        flags &= !MAP_RESILIENT_MEDIA;
    }
    if flags & MAP_RESILIENT_MEDIA != 0
        && (flags & MAP_ANON != 0
            || flags & MAP_SHARED != 0
            || flags & MAP_JIT != 0
            || flags & MAP_TPRO != 0)
    {
        return Err(EINVAL);
    }
    if flags & MAP_TPRO != 0
        && (u32::from(prot) & PROT_EXEC != 0 || u32::from(prot) & PROT_WRITE == 0)
    {
        return Err(EPERM);
    }
    Ok(flags)
}

/// Sanitize `madvise(addr, len, behavior)` like xnu madvise_sanitize and the
/// switch in madvise (bsd/kern/kern_mman.c). The start is truncated and the
/// end rounded up to the 16 KiB user map page; zero length stays zero.
fn plan_madvise(address: u64, length: u64, behavior: i32) -> Result<(u64, u64), i32> {
    let start = address & !(PAGE_SIZE - 1);
    let end = if length == 0 {
        start
    } else {
        align_end(address, length)?
    };
    let size = end - start;
    match behavior {
        MADV_NORMAL
        | MADV_RANDOM
        | MADV_SEQUENTIAL
        | MADV_WILLNEED
        | MADV_DONTNEED
        | MADV_FREE
        | MADV_ZERO_WIRED_PAGES
        | MADV_FREE_REUSABLE
        | MADV_FREE_REUSE
        | MADV_CAN_REUSE
        | MADV_ZERO => {}
        MADV_PAGEOUT => return Err(ENOTSUP),
        _ => return Err(EINVAL),
    }
    // xnu rejects address 0 for MADV_FREE and MADV_FREE_REUSABLE on arm64.
    if start == 0 && size != 0 && (behavior == MADV_FREE || behavior == MADV_FREE_REUSABLE) {
        return Err(EINVAL);
    }
    Ok((start, size))
}

struct DarwinStat {
    dev: i32,
    ino: u64,
    mode: u16,
    nlink: u16,
    uid: u32,
    gid: u32,
    rdev: i32,
    atime: StatTime,
    mtime: StatTime,
    ctime: StatTime,
    birthtime: StatTime,
    size: i64,
    blocks: i64,
    blksize: i32,
    flags: u32,
    generation: u32,
}

fn now_timespec() -> StatTime {
    let elapsed = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    StatTime {
        sec: elapsed.as_secs() as i64,
        nsec: i64::from(elapsed.subsec_nanos()),
    }
}

fn poll_now(fd: i32, events: i16) -> i16 {
    let mut fds = [PollFd::new(fd, events)];
    poll_host(&mut fds, 0);
    fds[0].revents
}

/// True if a read does not wait: there is input, or never will be.
fn is_readable(fd: i32) -> bool {
    poll_now(fd, POLLIN) != 0
}

/// True on the write end of a pipe that nobody reads.
fn has_error(fd: i32) -> bool {
    poll_now(fd, POLLOUT) & POLLERR != 0
}

fn next_pipe_inode() -> u64 {
    NEXT_PIPE_INODE.fetch_add(1, Ordering::Relaxed)
}

fn update_pipe_read_time(state: &mut PipeState) {
    state.read_times[0] = now_timespec();
}

fn update_pipe_write_times(state: &mut PipeState) {
    let now = now_timespec();
    state.read_times[1] = now;
    state.read_times[2] = now;
    state.write_times[1] = now;
    state.write_times[2] = now;
}

fn host_dev_to_darwin(dev: u64) -> i32 {
    let major = ((dev >> 8) & 0xfff) | ((dev >> 32) & 0xffff_f000);
    let minor = (dev & 0xff) | ((dev >> 12) & 0xffff_ff00);
    (((major & 0xff) << 24) | (minor & 0xff_ffff)) as i32
}

/// Build the vn_stat fields from host metadata in Darwin stat units. Host
/// inode, mode, size and block fields are copied into the Darwin fields;
/// type bits come from xnu bsd/sys/_types/_s_ifmt.h, nlink is capped like
/// xnu vn_stat_noauth, and birth time is 0,0 because host metadata does not
/// expose a creation time here.
fn stat_from_metadata(metadata: &Metadata) -> Result<DarwinStat, i32> {
    let kind = metadata.file_type();
    let file_type = if kind.is_file() {
        S_IFREG
    } else if kind.is_dir() {
        S_IFDIR
    } else if kind.is_symlink() {
        S_IFLNK
    } else if kind.is_char_device() {
        S_IFCHR
    } else if kind.is_block_device() {
        S_IFBLK
    } else if kind.is_fifo() {
        S_IFIFO
    } else if kind.is_socket() {
        S_IFSOCK
    } else {
        // xnu vnode type switch defaults to EBADF.
        return Err(EBADF);
    };
    let mode = file_type | (metadata.mode() as u16 & 0o7777);
    let nlink = metadata.nlink().min(u16::MAX as u64) as u16;
    let blksize = metadata.blksize().min(i32::MAX as u64) as i32;
    Ok(DarwinStat {
        dev: host_dev_to_darwin(metadata.dev()),
        ino: metadata.ino(),
        mode,
        nlink,
        uid: metadata.uid(),
        gid: metadata.gid(),
        rdev: host_dev_to_darwin(metadata.rdev()),
        atime: StatTime {
            sec: metadata.atime(),
            nsec: metadata.atime_nsec(),
        },
        mtime: StatTime {
            sec: metadata.mtime(),
            nsec: metadata.mtime_nsec(),
        },
        ctime: StatTime {
            sec: metadata.ctime(),
            nsec: metadata.ctime_nsec(),
        },
        birthtime: StatTime { sec: 0, nsec: 0 },
        size: metadata.len() as i64,
        blocks: metadata.blocks() as i64,
        blksize,
        flags: 0,
        generation: 0,
    })
}

/// xnu choose_pipespace (bsd/kern/sys_pipe.c): pick a buffer size from
/// pipesize_blocks for max(current, expected). The source compares with `>`,
/// so a target that equals a table entry picks the next larger size.
fn choose_pipespace(current: u64, expected: u64) -> u64 {
    let target = expected.max(current);
    let mut i = PIPE_BUFFER_SIZES.len() - 1;
    while i > 0 && PIPE_BUFFER_SIZES[i - 1] > target {
        i -= 1;
    }
    PIPE_BUFFER_SIZES[i]
}

/// xnu MAX_PIPESIZE(pipe) = MAX(PIPE_SIZE, pipe->pipe_buffer.size).
fn pipe_blksize(buffer_size: u64) -> i64 {
    PIPE_SIZE.max(buffer_size as i64)
}

/// xnu pipe_stat (bsd/kern/sys_pipe.c): zeroed struct with S_IFIFO | 0660,
/// st_dev/st_nlink/st_rdev/st_flags/st_gen zero, st_blksize = MAX_PIPESIZE,
/// st_size = buffered bytes, st_blocks = ceil(st_size / st_blksize), uid/gid
/// from kauth_getuid/getgid, and st_ino from the endpoint address. The write
/// end uses the peer read buffer; after the read end closes, it sees no peer
/// and reports size 0 with st_blksize PIPE_SIZE.
fn pipe_stat(end: &PipeEnd) -> DarwinStat {
    let state = lock(&end.state);
    let times = if end.is_read {
        state.read_times
    } else {
        state.write_times
    };
    let (size, blksize) = if !end.is_read && !end.has_reader() {
        (0, PIPE_SIZE)
    } else {
        (end.buffered(&state) as i64, pipe_blksize(state.buffer_size))
    };
    let blocks = (size + blksize - 1) / blksize;
    DarwinStat {
        dev: 0,
        ino: end.inode,
        mode: PIPE_MODE,
        nlink: 0,
        uid: unsafe { getuid() },
        gid: unsafe { getgid() },
        rdev: 0,
        atime: times[0],
        mtime: times[1],
        ctime: times[2],
        birthtime: StatTime { sec: 0, nsec: 0 },
        size,
        blocks,
        blksize: blksize as i32,
        flags: 0,
        generation: 0,
    }
}

fn stdio_metadata(fd: i32) -> Result<Metadata, i32> {
    fs::metadata(format!("/proc/self/fd/{fd}")).map_err(map_io_error)
}

/// Linux puts an anonymous pipe target in /proc/self/fd as "pipe:[inode]".
/// A named FIFO link shows its path instead.
fn is_anonymous_pipe(fd: i32) -> bool {
    fs::read_link(format!("/proc/self/fd/{fd}"))
        .ok()
        .is_some_and(|target| target.as_os_str().as_bytes().starts_with(b"pipe:["))
}

/// Bytes currently queued in a Linux pipe. Both ends of an anonymous pipe
/// report the peer's queued bytes with FIONREAD.
fn pipe_available_bytes(fd: i32) -> i64 {
    let mut available: i32 = 0;
    if unsafe { ioctl(fd, LINUX_FIONREAD, &mut available as *mut i32) } == 0 && available > 0 {
        i64::from(available)
    } else {
        0
    }
}

/// xnu fstat on a standard stream that is a pipe dispatches DTYPE_PIPE to
/// pipe_stat. Keep that case when the host standard descriptor is an
/// anonymous pipe; other standard streams still use host metadata.
fn stdio_stat(fd: i32) -> Result<DarwinStat, i32> {
    let metadata = stdio_metadata(fd)?;
    if !is_anonymous_pipe(fd) {
        return stat_from_metadata(&metadata);
    }
    let size = pipe_available_bytes(fd);
    let blksize = PIPE_SIZE;
    let blocks = (size + blksize - 1) / blksize;
    Ok(DarwinStat {
        dev: 0,
        ino: metadata.ino(),
        mode: PIPE_MODE,
        nlink: 0,
        uid: unsafe { getuid() },
        gid: unsafe { getgid() },
        rdev: 0,
        atime: StatTime {
            sec: metadata.atime(),
            nsec: metadata.atime_nsec(),
        },
        mtime: StatTime {
            sec: metadata.mtime(),
            nsec: metadata.mtime_nsec(),
        },
        ctime: StatTime {
            sec: metadata.ctime(),
            nsec: metadata.ctime_nsec(),
        },
        birthtime: StatTime { sec: 0, nsec: 0 },
        size,
        blocks,
        blksize: blksize as i32,
        flags: 0,
        generation: 0,
    })
}

struct ByteWriter {
    bytes: Vec<u8>,
}

impl ByteWriter {
    fn new(capacity: usize) -> Self {
        Self {
            bytes: Vec::with_capacity(capacity),
        }
    }

    fn u16(&mut self, value: u16) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn u32(&mut self, value: u32) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn i32(&mut self, value: i32) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn u64(&mut self, value: u64) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn i64(&mut self, value: i64) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn time(&mut self, time: StatTime) {
        self.i64(time.sec);
        self.i64(time.nsec);
    }

    fn zeros(&mut self, count: usize) {
        self.bytes.resize(self.bytes.len() + count, 0);
    }
}

/// Encode xnu `user64_stat` (stat/fstat, 120 bytes) or `user64_stat64`
/// (stat64/fstat64, 144 bytes) from bsd/sys/stat.h. Both zero the spare
/// fields as xnu fstat/fstatat_internal do.
fn encode_stat(stat: &DarwinStat, isstat64: bool) -> Vec<u8> {
    if isstat64 {
        let mut out = ByteWriter::new(144);
        out.i32(stat.dev);
        out.u16(stat.mode);
        out.u16(stat.nlink);
        out.u64(stat.ino);
        out.u32(stat.uid);
        out.u32(stat.gid);
        out.i32(stat.rdev);
        out.zeros(4); // padding before the 64-bit timespec fields
        out.time(stat.atime);
        out.time(stat.mtime);
        out.time(stat.ctime);
        out.time(stat.birthtime);
        out.i64(stat.size);
        out.i64(stat.blocks);
        out.i32(stat.blksize);
        out.u32(stat.flags);
        out.u32(stat.generation);
        out.u32(0); // st_lspare
        out.i64(0); // st_qspare[0]
        out.i64(0); // st_qspare[1]
        debug_assert_eq!(out.bytes.len(), 144);
        out.bytes
    } else {
        let mut out = ByteWriter::new(120);
        out.i32(stat.dev);
        out.u32(stat.ino as u32); // kernel ino_t is 32-bit in user64_stat
        out.u16(stat.mode);
        out.u16(stat.nlink);
        out.u32(stat.uid);
        out.u32(stat.gid);
        out.i32(stat.rdev);
        out.time(stat.atime);
        out.time(stat.mtime);
        out.time(stat.ctime);
        out.i64(stat.size);
        out.i64(stat.blocks);
        out.i32(stat.blksize);
        out.u32(stat.flags);
        out.u32(stat.generation);
        out.i32(0); // st_lspare
        out.i64(0); // st_qspare[0]
        out.i64(0); // st_qspare[1]
        debug_assert_eq!(out.bytes.len(), 120);
        out.bytes
    }
}

fn update_offset(mut file: &File, offset: &mut i64, moved: u64) {
    *offset = match file.stream_position() {
        Ok(position) => position as i64,
        Err(_) => offset.wrapping_add(moved as i64),
    };
}

/// Use an open host descriptor as a file without closing it on drop. Standard
/// streams go through this too: `io::stdin` reads ahead, which would move the
/// host offset past the bytes the guest asked for.
fn borrow_host_file(fd: i32) -> ManuallyDrop<File> {
    ManuallyDrop::new(unsafe { File::from_raw_fd(fd) })
}

/// Held while a thread takes standard input, but not while it waits for it.
pub static STDIN_READING: Mutex<()> = Mutex::new(());

/// Darwin `read` (3).
fn read(cpu: &Guest, file: &GuestFd, address: u64, count: u64) -> Result<u64, i32> {
    match file {
        GuestFd::Stdin => {
            let file = borrow_host_file(0);
            let regular = file.metadata().is_ok_and(|metadata| metadata.is_file());
            let waits = !regular && cpu.is_interruptible() && !is_nonblocking(&file);
            loop {
                if waits {
                    cpu.wait_ready(0, POLLIN)?;
                }
                // One thread at a time, because a second one could wait for
                // input that the first one took, and hold up the end of the
                // process.
                let _reading = lock(&STDIN_READING);
                if !waits || is_readable(0) {
                    return read_file(cpu, &file, regular, address, count);
                }
            }
        }
        GuestFd::File(open) if open.regular => {
            let mut offset = lock(&open.offset);
            let result = read_file(cpu, &open.file, true, address, count);
            update_offset(&open.file, &mut offset, result.unwrap_or(0));
            result
        }
        GuestFd::File(open) => {
            let result = read_file(cpu, &open.file, false, address, count);
            update_offset(&open.file, &mut lock(&open.offset), result.unwrap_or(0));
            result
        }
        GuestFd::Pipe(end) => read_pipe(cpu, end, address, count),
        GuestFd::Socket(socket) => sockets::read(cpu, socket, vec![(address, count)]),
        GuestFd::Stdout | GuestFd::Stderr => Err(EBADF),
        GuestFd::Queue(_) => Err(ENXIO),
    }
}

fn read_pipe(cpu: &Guest, end: &PipeEnd, address: u64, count: u64) -> Result<u64, i32> {
    // xnu read checks FREAD (bsd/kern/sys_generic.c); the pipe read end is
    // read-only and the write end rejects reads.
    if !end.is_read {
        return Err(EBADF);
    }
    if count == 0 {
        return Ok(0);
    }
    let mut buf = vec![0u8; count.min(IO_CHUNK as u64) as usize];
    loop {
        // The pipe does not block, so the lock is only held for a moment.
        let mut state = lock(&end.state);
        // Bytes from an earlier failed copy are still the oldest bytes in the
        // xnu pipe buffer, so return them first.
        let (n, from_pending) = if state.pending.is_empty() {
            match (&end.file).read(&mut buf) {
                Ok(n) => (n, false),
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    drop(state);
                    if end.nonblocking.load(Ordering::Relaxed) {
                        return Err(EAGAIN);
                    }
                    cpu.wait_ready(end.file.as_raw_fd(), POLLIN)?;
                    continue;
                }
                Err(error) => {
                    update_pipe_read_time(&mut state);
                    return Err(map_io_error(error));
                }
            }
        } else {
            let n = buf.len().min(state.pending.len());
            buf[..n].copy_from_slice(&state.pending[..n]);
            (n, true)
        };
        update_pipe_read_time(&mut state);
        // xnu pipe_read only changes out/cnt after uiomove succeeds. If the
        // guest copy fails, keep these bytes for the next read.
        if !cpu.write(address, &buf[..n]) {
            if !from_pending {
                state.pending.extend_from_slice(&buf[..n]);
            }
            return Err(EFAULT);
        }
        if from_pending {
            state.pending.drain(..n);
        }
        return Ok(n as u64);
    }
}

/// Darwin `write` (4).
fn write(cpu: &Guest, file: &GuestFd, address: u64, count: u64) -> Result<u64, i32> {
    let result = write_descriptor(cpu, file, address, count);
    raise_sigpipe(cpu, file, result);
    result
}

/// xnu fp_writev sends the signal and returns the error too.
fn raise_sigpipe(cpu: &Guest, file: &GuestFd, result: Result<u64, i32>) {
    if result == Err(EPIPE) && sockets::wants_sigpipe(file) {
        cpu.machine.signals.raise(cpu, SIGPIPE);
    }
}

fn write_descriptor(cpu: &Guest, file: &GuestFd, address: u64, count: u64) -> Result<u64, i32> {
    match file {
        GuestFd::Stdin => Err(EBADF),
        GuestFd::Stdout => write_file(cpu, &borrow_host_file(1), false, address, count),
        GuestFd::Stderr => write_file(cpu, &borrow_host_file(2), false, address, count),
        GuestFd::File(open) if open.regular => {
            let mut offset = lock(&open.offset);
            let result = write_file(cpu, &open.file, true, address, count);
            update_offset(&open.file, &mut offset, result.unwrap_or(0));
            result
        }
        GuestFd::File(open) => {
            let result = write_file(cpu, &open.file, false, address, count);
            update_offset(&open.file, &mut lock(&open.offset), result.unwrap_or(0));
            result
        }
        GuestFd::Pipe(end) => write_pipe(cpu, end, address, count),
        GuestFd::Socket(socket) => sockets::write(cpu, socket, vec![(address, count)]),
        GuestFd::Queue(_) => Err(ENXIO),
    }
}

fn write_file(
    cpu: &Guest,
    mut file: &File,
    regular: bool,
    address: u64,
    count: u64,
) -> Result<u64, i32> {
    // While other threads run, wait in a way that the end of the process can
    // interrupt, and then write no more than fits.
    let wait = !regular && cpu.is_interruptible() && !is_nonblocking(file);
    let chunk = if wait { READY_WRITE } else { IO_CHUNK };
    let mut buf = vec![0u8; count.min(chunk as u64) as usize];
    let mut total: u64 = 0;
    while total < count {
        let want = (count - total).min(chunk as u64) as usize;
        let at = address.checked_add(total).ok_or(EFAULT)?;
        // xnu fp_writev returns EFAULT even after a partial copy.
        if !cpu.read(at, &mut buf[..want]) {
            return Err(EFAULT);
        }
        if wait {
            match cpu.wait_ready(file.as_raw_fd(), POLLOUT) {
                Err(_) if total > 0 => break,
                result => result?,
            }
        }
        match file.write(&buf[..want]) {
            Ok(n) => {
                total += n as u64;
                if n < want {
                    break;
                }
            }
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) if total > 0 => break,
            Err(error) => return Err(map_io_error(error)),
        }
    }
    Ok(total)
}

fn write_pipe(cpu: &Guest, end: &PipeEnd, address: u64, count: u64) -> Result<u64, i32> {
    // xnu write checks FWRITE (bsd/kern/sys_generic.c); the pipe write end
    // rejects reads and the read end rejects writes.
    if end.is_read {
        return Err(EBADF);
    }
    {
        // xnu pipe_write expands the read-end buffer with choose_pipespace
        // when the write count is larger than the free pipe space.
        let mut state = lock(&end.state);
        if state.buffer_size < PIPE_BUFFER_SIZES[PIPE_BUFFER_SIZES.len() - 1] {
            let expected = end.buffered(&state).saturating_add(count);
            if expected > state.buffer_size {
                state.buffer_size = choose_pipespace(state.buffer_size, expected);
            }
        }
    }
    // pipe_write checks that the read peer still exists before it copies user
    // data, so a closed pipe returns EPIPE first.
    let closed_first = |errno| if end.has_reader() { errno } else { EPIPE };
    if count == 0 {
        return if end.has_reader() { Ok(0) } else { Err(EPIPE) };
    }

    let mut buf = vec![0u8; count.min(IO_CHUNK as u64) as usize];
    let mut total: u64 = 0;
    while total < count {
        let want = (count - total).min(IO_CHUNK as u64) as usize;
        let at = address.checked_add(total).ok_or(EFAULT)?;
        if !cpu.read(at, &mut buf[..want]) {
            return Err(closed_first(EFAULT));
        }
        match (&end.file).write(&buf[..want]) {
            Ok(n) => {
                update_pipe_write_times(&mut lock(&end.state));
                total += n as u64;
            }
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                if end.nonblocking.load(Ordering::Relaxed) {
                    return if total > 0 { Ok(total) } else { Err(EAGAIN) };
                }
                match cpu.wait_ready(end.file.as_raw_fd(), POLLOUT) {
                    Err(_) if total > 0 => break,
                    result => result?,
                }
            }
            Err(_) if total > 0 => break,
            Err(error) => return Err(map_io_error(error)),
        }
    }
    Ok(total)
}

/// Read from a host file into guest memory. A regular file is read until the
/// count is full or the file ends. Other files get one host read, because a
/// second one could block after the ready bytes are taken.
fn read_file(
    cpu: &Guest,
    mut file: &File,
    regular: bool,
    address: u64,
    count: u64,
) -> Result<u64, i32> {
    let chunk = if regular {
        count.min(IO_CHUNK as u64)
    } else {
        count
    };
    let mut buf = vec![0u8; chunk as usize];
    let mut total: u64 = 0;
    while total < count {
        let want = (count - total).min(chunk) as usize;
        let at = address.checked_add(total).ok_or(EFAULT)?;
        let wait = !regular && cpu.is_interruptible() && !is_nonblocking(file);
        if wait && !terminal::wait_for_input(cpu, file.as_raw_fd())? {
            break;
        }
        let n = match file.read(&mut buf[..want]) {
            Ok(0) => break,
            Ok(n) => n,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) if total > 0 => break,
            Err(error) => return Err(map_io_error(error)),
        };
        if !cpu.write(at, &buf[..n]) {
            // xnu fp_readv returns EFAULT even after a partial copy, and the
            // offset only moves past bytes that reached the guest.
            if regular {
                let _ = file.seek(SeekFrom::Current(-(n as i64)));
            }
            return Err(EFAULT);
        }
        total += n as u64;
        if !regular {
            break;
        }
    }
    Ok(total)
}

/// The host's way to open a file with Darwin's flags. The mode counts for a new
/// file.
fn open_options(flags: u32, mode: u32) -> Result<OpenOptions, i32> {
    let mut host_flags = 0;
    let mut supported = SUPPORTED_OPEN_FLAGS;
    for (flag, host) in HOST_OPEN_FLAGS {
        supported |= flag;
        if flags & flag != 0 {
            host_flags |= host;
        }
    }
    // Linux leaves O_EXCL without O_CREAT undefined. xnu ignores it.
    if flags & O_CREAT == 0 {
        host_flags &= !HOST_O_EXCL;
    }
    if flags & !supported != 0 {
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
    if flags & O_CREAT != 0 {
        options.mode(mode & CREATE_MODE_MASK);
    }
    options.custom_flags(host_flags);
    Ok(options)
}

fn read_guest_path(cpu: &Guest, address: u64) -> Result<Vec<u8>, i32> {
    let path = read_text(cpu, address, PATH_MAX, ENAMETOOLONG)?;
    Ok(host_terminal_path(&path).unwrap_or(path))
}

/// Descriptions of terminals are in folders that have the first letter as their
/// name. macOS writes it as a number, `78` for `x`.
fn host_terminal_path(path: &[u8]) -> Option<Vec<u8>> {
    let mut parts = path.rsplitn(3, |byte| *byte == b'/');
    let (name, folder, parent) = (parts.next()?, parts.next()?, parts.next()?);
    let digits = str::from_utf8(folder).ok().filter(|text| text.len() == 2)?;
    let letter = u8::from_str_radix(digits, 16).ok()?;
    let is_there = || Path::new(OsStr::from_bytes(path)).exists();
    // ncurses may write `terminfo/./78`.
    let parent_name = parent.strip_suffix(b"/.").unwrap_or(parent);
    (name.first() == Some(&letter) && parent_name.ends_with(b"/terminfo") && !is_there())
        .then(|| [parent, b"/", &[letter], b"/", name].concat())
}

/// A C string without its NUL. If there is none in the first `limit` bytes,
/// `too_long` is the error.
pub fn read_text(cpu: &Guest, address: u64, limit: usize, too_long: i32) -> Result<Vec<u8>, i32> {
    let mut text = Vec::new();
    let mut offset: u64 = 0;
    let mut chunk = [0u8; 128];
    while text.len() < limit {
        let at = address.checked_add(offset).ok_or(EFAULT)?;
        // Do not read past the end of the page that holds the current byte:
        // a text near the top of the stack ends before an unmapped page.
        let to_page_end = PAGE_SIZE - (at & (PAGE_SIZE - 1));
        let want = (limit - text.len())
            .min(chunk.len())
            .min(to_page_end as usize);
        if !cpu.read(at, &mut chunk[..want]) {
            return Err(EFAULT);
        }
        if let Some(nul) = chunk[..want].iter().position(|&byte| byte == 0) {
            text.extend_from_slice(&chunk[..nul]);
            return Ok(text);
        }
        text.extend_from_slice(&chunk[..want]);
        offset += want as u64;
    }
    Err(too_long)
}

/// Map metadata errors for stat(2)/fstat(2) to the Darwin errors listed in
/// xnu bsd/man/man2/stat.2. Path length and EFAULT are checked locally and
/// lookup happens before copyout, as in xnu fstatat_internal.
fn map_stat_error(error: io::Error) -> i32 {
    match error.kind() {
        io::ErrorKind::NotFound => ENOENT,
        io::ErrorKind::PermissionDenied => EACCES,
        _ => match error.raw_os_error() {
            Some(20) => ENOTDIR, // Linux ENOTDIR
            Some(40) => ELOOP,   // Linux ELOOP 40 -> Darwin ELOOP 62
            _ => map_io_error(error),
        },
    }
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
        1..=10 | 12..=31 | 33..=34 => errno,
        32 => EPIPE,
        11 => 35, // EAGAIN (Linux 11, Darwin 35)
        35 => 11, // EDEADLK (Linux 35, Darwin 11)
        36 => ENAMETOOLONG,
        37 => 77,                // ENOLCK (Linux 37, Darwin 77)
        38 => 78,                // ENOSYS (Linux 38, Darwin 78)
        39 => 66,                // ENOTEMPTY (Linux 39, Darwin 66)
        40 => ELOOP,             // ELOOP (Linux 40, Darwin 62)
        42 => 91,                // ENOMSG (Linux 42, Darwin 91)
        43 => 90,                // EIDRM (Linux 43, Darwin 90)
        61 => 96,                // ENODATA (Linux 61, Darwin 96)
        71 => 100,               // EPROTO (Linux 71, Darwin 100)
        74 => 94,                // EBADMSG (Linux 74, Darwin 94)
        75 => 84,                // EOVERFLOW (Linux 75, Darwin 84)
        84 => 92,                // EILSEQ (Linux 84, Darwin 92)
        88..=94 => errno - 50,   // ENOTSOCK to ESOCKTNOSUPPORT (Darwin 38 to 44)
        95 => 45,                // EOPNOTSUPP (Linux 95, Darwin ENOTSUP 45)
        96..=109 => errno - 50,  // EPFNOSUPPORT to ETOOMANYREFS (Darwin 46 to 59)
        110 => 60,               // ETIMEDOUT (Linux 110, Darwin 60)
        111 => 61,               // ECONNREFUSED (Linux 111, Darwin 61)
        112..=113 => errno - 48, // EHOSTDOWN and EHOSTUNREACH (Darwin 64 and 65)
        114 => 37,               // EALREADY (Linux 114, Darwin 37)
        115 => 36,               // EINPROGRESS (Linux 115, Darwin 36)
        116 => 70,               // ESTALE (Linux 116, Darwin 70)
        122 => 69,               // EDQUOT (Linux 122, Darwin 69)
        125 => 89,               // ECANCELED (Linux 125, Darwin 89)
        130 => 105,              // EOWNERDEAD (Linux 130, Darwin 105)
        131 => 104,              // ENOTRECOVERABLE (Linux 131, Darwin 104)
        _ => EIO,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::signals::ThreadSignals;

    #[test]
    fn finds_terminals_in_folders_with_numbers() {
        let host = |path: &str| host_terminal_path(path.as_bytes());
        let expected = Some(b"/none/terminfo/x/xterm".to_vec());
        assert_eq!(host("/none/terminfo/78/xterm"), expected);
        assert_eq!(
            host("/none/terminfo/./78/xterm"),
            Some(b"/none/terminfo/./x/xterm".to_vec())
        );
        for other in [
            "/none/terminfo/79/xterm",
            "/none/files/78/xterm",
            "78/xterm",
        ] {
            assert_eq!(host(other), None);
        }
    }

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

    #[test]
    fn stat_buffers_match_xnu_layouts() {
        let stat = DarwinStat {
            dev: 0x0102_0304,
            ino: 0x1122_3344_5566_7788,
            mode: S_IFREG | 0o644,
            nlink: 2,
            uid: 501,
            gid: 20,
            rdev: 0x0300_0002,
            atime: StatTime { sec: 1, nsec: 2 },
            mtime: StatTime { sec: 3, nsec: 4 },
            ctime: StatTime { sec: 5, nsec: 6 },
            birthtime: StatTime { sec: 7, nsec: 8 },
            size: 3,
            blocks: 8,
            blksize: 4096,
            flags: 0x10,
            generation: 7,
        };
        let old = encode_stat(&stat, false);
        assert_eq!(old.len(), 120);
        assert_eq!(
            i32::from_le_bytes(old[0..4].try_into().unwrap()),
            0x0102_0304
        );
        assert_eq!(
            u32::from_le_bytes(old[4..8].try_into().unwrap()),
            0x5566_7788
        );
        assert_eq!(
            u16::from_le_bytes(old[8..10].try_into().unwrap()),
            S_IFREG | 0o644
        );
        assert_eq!(u16::from_le_bytes(old[10..12].try_into().unwrap()), 2);
        assert_eq!(i64::from_le_bytes(old[72..80].try_into().unwrap()), 3);
        assert_eq!(old[100..104], [0, 0, 0, 0]);
        assert_eq!(old[104..120], [0u8; 16]);

        let new = encode_stat(&stat, true);
        assert_eq!(new.len(), 144);
        assert_eq!(
            u16::from_le_bytes(new[4..6].try_into().unwrap()),
            S_IFREG | 0o644
        );
        assert_eq!(u16::from_le_bytes(new[6..8].try_into().unwrap()), 2);
        assert_eq!(
            u64::from_le_bytes(new[8..16].try_into().unwrap()),
            0x1122_3344_5566_7788
        );
        assert_eq!(new[28..32], [0, 0, 0, 0]);
        assert_eq!(i64::from_le_bytes(new[32..40].try_into().unwrap()), 1);
        assert_eq!(i64::from_le_bytes(new[80..88].try_into().unwrap()), 7);
        assert_eq!(i64::from_le_bytes(new[88..96].try_into().unwrap()), 8);
        assert_eq!(i64::from_le_bytes(new[96..104].try_into().unwrap()), 3);
        assert_eq!(new[124..128], [0, 0, 0, 0]);
        assert_eq!(new[128..144], [0u8; 16]);
    }

    #[test]
    fn pipe_stat_and_descriptor_limit_match_xnu() {
        let mut table = SyscallTable::new();
        table.nofile_limit = 4;
        assert_eq!(table.pipe(), Err(EMFILE));
        assert!(!table.fds.contains_key(&3));

        table.nofile_limit = 5;
        let result = table.pipe().expect("pipe with two free descriptors");
        assert_eq!(result, SyscallResult { x0: 3, x1: 4 });
        match table.fds.get(&3) {
            Some(GuestFd::Pipe(end)) => {
                let stat = pipe_stat(end);
                assert_eq!(stat.mode, PIPE_MODE);
                assert_eq!(stat.mode, 0o010660);
                assert_eq!(stat.dev, 0);
                assert_eq!(stat.nlink, 0);
                assert_eq!(stat.rdev, 0);
                assert_eq!(stat.blksize, 16384);
                assert_eq!(stat.size, 0);
                assert_eq!(stat.blocks, 0);
                assert_ne!(stat.ino, 0);
                assert_eq!(stat.birthtime.sec, 0);
                assert_eq!(stat.birthtime.nsec, 0);
            }
            _ => panic!("pipe read end is fd 3"),
        }
        let write_stat = match table.fds.get(&4) {
            Some(GuestFd::Pipe(end)) => {
                (&end.file).write_all(b"bytes").expect("write");
                pipe_stat(end)
            }
            _ => panic!("pipe write end is fd 4"),
        };
        assert_eq!(write_stat.size, 5);
        assert_eq!(write_stat.blocks, 1);
        assert_eq!(write_stat.mode, PIPE_MODE);
        assert_eq!(table.pipe(), Err(EMFILE));
    }

    #[test]
    fn pipe_stat_tracks_buffer_growth_and_read_end_close() {
        let mut table = SyscallTable::new();
        let result = table.pipe().expect("pipe with two free descriptors");
        let read_fd = result.x0;
        let write_fd = result.x1;
        match table.fds.get(&read_fd) {
            Some(GuestFd::Pipe(end)) => {
                let mut state = lock(&end.state);
                assert_eq!(state.buffer_size, 512);
                state.buffer_size = 65536;
            }
            _ => panic!("pipe read end"),
        }
        match table.fds.get(&write_fd) {
            Some(GuestFd::Pipe(end)) => (&end.file).write_all(&[0; 20000]).expect("write"),
            _ => panic!("pipe write end"),
        }
        let read_stat = match table.fds.get(&read_fd) {
            Some(GuestFd::Pipe(end)) => pipe_stat(end),
            _ => panic!("pipe read end"),
        };
        assert_eq!(read_stat.size, 20000);
        assert_eq!(read_stat.blocks, 1);
        assert_eq!(read_stat.blksize, 65536);
        let write_stat = match table.fds.get(&write_fd) {
            Some(GuestFd::Pipe(end)) => pipe_stat(end),
            _ => panic!("pipe write end"),
        };
        assert_eq!(write_stat.size, 20000);
        assert_eq!(write_stat.blocks, 1);
        assert_eq!(write_stat.blksize, 65536);

        let read_end = table.fds.remove(&read_fd).expect("read end");
        drop(read_end);
        let write_stat = match table.fds.get(&write_fd) {
            Some(GuestFd::Pipe(end)) => pipe_stat(end),
            _ => panic!("pipe write end"),
        };
        assert_eq!(write_stat.size, 0);
        assert_eq!(write_stat.blocks, 0);
        assert_eq!(write_stat.blksize, 16384);
    }

    #[test]
    fn choose_pipespace_matches_xnu_table() {
        assert_eq!(choose_pipespace(0, 0), 512);
        assert_eq!(choose_pipespace(512, 513), 1024);
        assert_eq!(choose_pipespace(512, 1024), 2048);
        assert_eq!(choose_pipespace(512, 16384), 65536);
        assert_eq!(choose_pipespace(512, 20000), 65536);
        assert_eq!(choose_pipespace(65536, 70000), 65536);
    }

    #[test]
    fn stat_errors_use_darwin_errno() {
        assert_eq!(
            map_stat_error(io::Error::new(io::ErrorKind::NotFound, "missing")),
            ENOENT
        );
        assert_eq!(
            map_stat_error(io::Error::new(io::ErrorKind::PermissionDenied, "denied")),
            EACCES
        );
        assert_eq!(map_stat_error(io::Error::from_raw_os_error(20)), ENOTDIR);
        assert_eq!(map_stat_error(io::Error::from_raw_os_error(40)), ELOOP);
    }

    #[test]
    fn mmap_protections_and_flag_rules_match_xnu() {
        assert_eq!(effective_prot(PROT_WRITE), (PROT_READ | PROT_WRITE) as u8);
        assert_eq!(effective_prot(PROT_EXEC), (PROT_READ | PROT_EXEC) as u8);
        assert_eq!(effective_prot(0x18), 0);
        assert_eq!(
            validate_mmap_flags(MAP_PRIVATE | MAP_ANON, effective_prot(PROT_READ)),
            Ok(MAP_PRIVATE | MAP_ANON)
        );
        assert_eq!(
            validate_mmap_flags(
                MAP_PRIVATE | MAP_ANON | 0x4000_0000,
                effective_prot(PROT_READ)
            ),
            Err(EINVAL)
        );
        assert_eq!(
            validate_mmap_flags(
                MAP_PRIVATE | MAP_ANON | MAP_FIXED | MAP_JIT,
                effective_prot(PROT_READ)
            ),
            Err(EINVAL)
        );
        assert_eq!(
            validate_mmap_flags(MAP_UNIX03, effective_prot(PROT_READ)),
            Err(EINVAL)
        );
        assert_eq!(
            validate_mmap_flags(
                MAP_PRIVATE | MAP_ANON | MAP_UNIX03,
                effective_prot(PROT_READ)
            ),
            Ok(MAP_PRIVATE | MAP_ANON | MAP_UNIX03)
        );
        assert_eq!(
            validate_mmap_flags(
                MAP_PRIVATE | MAP_RESILIENT_CODESIGN,
                effective_prot(PROT_EXEC)
            ),
            Err(EPERM)
        );
    }

    #[test]
    fn mmap_rounding_matches_vm_sanitize() {
        assert_eq!(round_up_page(0), Some(0));
        assert_eq!(round_up_page(1), Some(PAGE_SIZE));
        assert_eq!(round_up_page(PAGE_SIZE + 1), Some(2 * PAGE_SIZE));
        assert_eq!(round_up_page(u64::MAX), None);
        assert_eq!(align_end(PAGE_SIZE, 1), Ok(2 * PAGE_SIZE));
        assert_eq!(align_end(PAGE_SIZE, PAGE_SIZE), Ok(2 * PAGE_SIZE));
        assert_eq!(align_end(u64::MAX, 1), Err(EINVAL));
        assert_eq!(
            align_end(u64::MAX - PAGE_SIZE + 1, 2 * PAGE_SIZE),
            Err(EINVAL)
        );
    }

    const RW: u8 = (PROT_READ | PROT_WRITE) as u8;
    const RX: u8 = (PROT_READ | PROT_EXEC) as u8;
    const RWX: u8 = RW | RX;

    #[test]
    fn mmap_plan_matches_mmap_sanitize() {
        let plan = |address, size, page_offset| {
            Ok(MmapPlan {
                address,
                size,
                page_offset,
            })
        };
        // The offset in the page adds to the size and to the result address.
        assert_eq!(
            plan_mmap(1, PAGE_SIZE, 3 * PAGE_SIZE + 100, MAP_PRIVATE),
            plan(PAGE_SIZE, 2 * PAGE_SIZE, 100)
        );
        assert_eq!(plan_mmap(0, 1, 100, MAP_PRIVATE | MAP_UNIX03), Err(EINVAL));
        assert_eq!(
            plan_mmap(PAGE_SIZE + 100, 1, 100, MAP_PRIVATE | MAP_FIXED),
            plan(PAGE_SIZE, PAGE_SIZE, 100)
        );
        assert_eq!(
            plan_mmap(PAGE_SIZE, 1, 100, MAP_PRIVATE | MAP_FIXED),
            Err(EINVAL)
        );
        assert_eq!(plan_mmap(0, 2, u64::MAX, MAP_PRIVATE), Err(EINVAL));
        assert_eq!(plan_mmap(0, u64::MAX, 0, MAP_PRIVATE), Err(EINVAL));
        assert_eq!(plan_mmap(0, 0, 0, MAP_PRIVATE), plan(0, 0, 0));
    }

    #[test]
    fn mmap_allocator_skips_reserved_ranges() {
        let hint = 0x3_0000_0000;
        let mut table = SyscallTable::new();
        assert_eq!(table.find_mmap_address(PAGE_SIZE, 0), Some(MMAP_BASE));
        table.reserve_mapping(
            MMAP_BASE,
            MMAP_BASE + PAGE_SIZE,
            RW,
            RWX,
            MappingKind::Anonymous,
        );
        assert_eq!(
            table.find_mmap_address(PAGE_SIZE, 0),
            Some(MMAP_BASE + PAGE_SIZE)
        );
        assert_eq!(table.find_mmap_address(PAGE_SIZE, hint), Some(hint));
        table.reserve_mapping(hint, hint + PAGE_SIZE, RW, RWX, MappingKind::Anonymous);
        assert_eq!(
            table.find_mmap_address(PAGE_SIZE, hint),
            Some(MMAP_BASE + PAGE_SIZE)
        );
        assert_eq!(
            table.find_mmap_address(PAGE_SIZE, hint + PAGE_SIZE),
            Some(hint + PAGE_SIZE)
        );
        // A hint below the map minimum is not used.
        table.raise_map_min(0x1_0000_0000);
        assert_eq!(
            table.find_mmap_address(PAGE_SIZE, PAGE_SIZE),
            Some(MMAP_BASE + PAGE_SIZE)
        );
    }

    #[test]
    fn mapping_table_splits_and_merges_by_protection() {
        let page = |index: u64| MMAP_BASE + index * PAGE_SIZE;
        let mapping = |start: u64, end: u64, prot: u8| GuestMapping {
            start: page(start),
            end: page(end),
            prot,
            max_prot: RWX,
            kind: MappingKind::Anonymous,
            past_end: false,
        };
        let mut table = SyscallTable::new();
        table.add_mapping(mapping(0, 2, RW));
        table.add_mapping(mapping(2, 4, RW));
        assert_eq!(table.mappings, vec![mapping(0, 4, RW)]);

        table.add_mapping(mapping(1, 2, RX));
        assert_eq!(
            table.mappings,
            vec![mapping(0, 1, RW), mapping(1, 2, RX), mapping(2, 4, RW)]
        );
        assert_eq!(
            table.mappings_in(page(1), page(3)),
            vec![mapping(1, 2, RX), mapping(2, 3, RW)]
        );
        table.add_mapping(mapping(1, 2, RW));
        assert_eq!(table.mappings, vec![mapping(0, 4, RW)]);

        table.remove_mapping(page(1), page(2));
        assert_eq!(table.mappings, vec![mapping(0, 1, RW), mapping(2, 4, RW)]);
        assert!(table.range_is_mapped(page(2), page(4)));
        assert!(!table.range_is_mapped(page(0), page(3)));
        assert!(!table.range_is_mapped(page(3), page(5)));
    }

    #[test]
    fn mprotect_reports_the_first_hole_or_protection_failure() {
        let mut table = SyscallTable::new();
        table.reserve_mapping(PAGE_SIZE, 2 * PAGE_SIZE, RX, RX, MappingKind::Anonymous);
        table.reserve_mapping(3 * PAGE_SIZE, 4 * PAGE_SIZE, 0, RW, MappingKind::Anonymous);
        let check = |start: u64, end: u64, prot| {
            table.check_protect(start * PAGE_SIZE, end * PAGE_SIZE, prot)
        };
        assert_eq!(check(1, 2, PROT_READ as u8), Ok(()));
        assert_eq!(check(1, 2, RW), Err(EACCES));
        assert_eq!(check(1, 4, RW), Err(EACCES));
        assert_eq!(check(1, 4, PROT_READ as u8), Err(ENOMEM));
        assert_eq!(check(2, 4, RW), Err(ENOMEM));
        assert_eq!(check(3, 4, RW), Ok(()));
        assert_eq!(check(3, 5, RW), Err(ENOMEM));
    }

    #[test]
    fn open_with_a_full_descriptor_table_keeps_the_file() {
        let path = std::env::temp_dir().join(format!("idunn-emfile-{}", std::process::id()));
        fs::write(&path, b"keep").expect("write test file");
        let mut guest_path = path.as_os_str().as_bytes().to_vec();
        guest_path.push(0);

        let cpu = Cpu::new().expect("create CPU");

        let machine = crate::machine::Machine::new().expect("machine");
        assert!(cpu.map(MMAP_BASE, PAGE_SIZE, RW));
        assert!(cpu.write(MMAP_BASE, &guest_path));
        cpu.set_x(0, MMAP_BASE);
        cpu.set_x(1, u64::from(O_WRONLY | O_TRUNC));
        let mut table = SyscallTable::new();
        table.nofile_limit = 3;
        let thread = ThreadSignals::new(1, 0).expect("thread");
        let result = table.open(&Guest::new(&cpu, &machine, Arc::new(thread)), AT_FDCWD, 0);
        let contents = fs::read(&path).expect("read test file");
        fs::remove_file(&path).expect("remove test file");
        assert_eq!(result, Err(EMFILE));
        assert_eq!(contents, b"keep");
    }

    #[test]
    fn madvise_rules_match_xnu() {
        assert_eq!(
            plan_madvise(PAGE_SIZE, 1, MADV_NORMAL),
            Ok((PAGE_SIZE, PAGE_SIZE))
        );
        assert_eq!(plan_madvise(0x1234, 0, MADV_DONTNEED), Ok((0, 0)));
        assert_eq!(
            plan_madvise(PAGE_SIZE + 0x1234, 0, MADV_DONTNEED),
            Ok((PAGE_SIZE, 0))
        );
        assert_eq!(plan_madvise(PAGE_SIZE, PAGE_SIZE, 99), Err(EINVAL));
        assert_eq!(
            plan_madvise(PAGE_SIZE, PAGE_SIZE, MADV_PAGEOUT),
            Err(ENOTSUP)
        );
        assert_eq!(plan_madvise(0, PAGE_SIZE, MADV_FREE), Err(EINVAL));
        assert_eq!(
            plan_madvise(0, PAGE_SIZE, MADV_DONTNEED),
            Ok((0, PAGE_SIZE))
        );
        assert_eq!(plan_madvise(u64::MAX, 1, MADV_NORMAL), Err(EINVAL));
    }

    #[test]
    fn madvise_bounds_and_protections_match_xnu() {
        let mut table = SyscallTable::new();
        table.raise_map_min(4 * PAGE_SIZE);
        table.reserve_mapping(
            4 * PAGE_SIZE,
            5 * PAGE_SIZE,
            RW,
            RWX,
            MappingKind::Anonymous,
        );
        table.reserve_mapping(
            5 * PAGE_SIZE,
            6 * PAGE_SIZE,
            PROT_READ as u8,
            RWX,
            MappingKind::Anonymous,
        );
        let check = |start: u64, end: u64, behavior| table.check_madvise(start, end, behavior);
        assert_eq!(
            check(3 * PAGE_SIZE, 5 * PAGE_SIZE, MADV_NORMAL),
            Err(ENOMEM)
        );
        assert_eq!(check(4 * PAGE_SIZE, 6 * PAGE_SIZE, MADV_NORMAL), Ok(()));
        assert_eq!(
            check(4 * PAGE_SIZE, 7 * PAGE_SIZE, MADV_NORMAL),
            Err(EINVAL)
        );
        assert_eq!(
            check(4 * PAGE_SIZE, 5 * PAGE_SIZE, MADV_ZERO_WIRED_PAGES),
            Ok(())
        );
        assert_eq!(
            check(4 * PAGE_SIZE, 6 * PAGE_SIZE, MADV_ZERO_WIRED_PAGES),
            Err(EPERM)
        );
        assert_eq!(
            check(USER_MAP_MAX - PAGE_SIZE, USER_MAP_MAX, MADV_NORMAL),
            Err(EINVAL)
        );
        assert_eq!(
            check(USER_MAP_MAX, USER_MAP_MAX + PAGE_SIZE, MADV_DONTNEED),
            Err(ENOMEM)
        );
    }
}
