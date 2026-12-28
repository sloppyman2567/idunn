//! Other processes: starting programs, waiting for them, groups and sessions.
//! `fork` is in `Process.rs`, because it copies the whole guest.
//!
//! A Mac program is started in an Idunn of its own. Everything else, such as
//! `/bin/sh`, is a program of this computer and runs without Idunn.
//!
//! The rules come from xnu `bsd/kern/kern_exec.c`, `kern_exit.c` and
//! `kern_prot.c`, and the structures from `bsd/sys/spawn_internal.h`.

use std::collections::BTreeMap;
use std::ffi::{CString, OsStr, c_char, c_int, c_long, c_short, c_void};
use std::fs::{self, File};
use std::io::{self, Read};
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use super::file_calls::{c_string, guest_path, host_result, read_guest, write_guest};
use super::sockets::Socket;
use super::system_info::encode_usage;
use super::{
    EACCES, EBADF, EINTR, EINVAL, EMFILE, ENOTSUP, GuestFd, OpenFile, SyscallTable,
    borrow_host_file, map_io_error, map_linux_errno, open_options, read_text,
};
use crate::machine::{Guest, POLLIN, PollFd, Polled, lock};
use crate::macho::is_mac_file;
use crate::signals::{self, ERESTART, HostSet};

pub const DARWIN_WAIT4: u64 = 7;
pub const DARWIN_SETUID: u64 = 23;
pub const DARWIN_EXECVE: u64 = 59;
pub const DARWIN_CHROOT: u64 = 61;
pub const DARWIN_GETGROUPS: u64 = 79;
pub const DARWIN_SETGROUPS: u64 = 80;
pub const DARWIN_GETPGRP: u64 = 81;
pub const DARWIN_SETPGID: u64 = 82;
pub const DARWIN_SETREUID: u64 = 126;
pub const DARWIN_SETREGID: u64 = 127;
pub const DARWIN_SETSID: u64 = 147;
pub const DARWIN_GETPGID: u64 = 151;
pub const DARWIN_SETGID: u64 = 181;
pub const DARWIN_SETEGID: u64 = 182;
pub const DARWIN_SETEUID: u64 = 183;
pub const DARWIN_POSIX_SPAWN: u64 = 244;
pub const DARWIN_GETSID: u64 = 310;

const E2BIG: i32 = 7;

/// The most bytes of arguments and environment (ARG_MAX), and what each
/// pointer to one counts.
const LARGEST_ARGUMENTS: usize = 1024 * 1024;
const POINTER_SIZE: usize = 8;

// Options of wait4 (xnu bsd/sys/wait.h). The first two are Linux's too.
const WNOHANG: u32 = 1;
const WUNTRACED: u32 = 2;
const WCONTINUED: u32 = 0x10;
const LINUX_WCONTINUED: c_int = 8;
const LINUX_WEXITED: c_int = 4;
const LINUX_WNOWAIT: c_int = 0x100_0000;
const LINUX_P_ALL: c_int = 0;
const LINUX_P_PIDFD: c_int = 3;
const LINUX_CLD_EXITED: c_int = 1;
const LINUX_CLD_DUMPED: c_int = 3;
/// How long to wait before looking again for what no descriptor tells, such as a
/// child that stopped.
pub(super) const LOOK_AGAIN: Duration = Duration::from_millis(20);

// Flags of posix_spawn's attributes (xnu bsd/sys/spawn.h).
const SPAWN_RESETIDS: u16 = 0x1;
const SPAWN_SETPGROUP: u16 = 0x2;
const SPAWN_SETSIGDEF: u16 = 0x4;
const SPAWN_SETSIGMASK: u16 = 0x8;
const SPAWN_SETEXEC: u16 = 0x40;
const SPAWN_START_SUSPENDED: u16 = 0x80;
const SPAWN_SETSID: u16 = 0x400;
const SPAWN_CLOEXEC_DEFAULT: u16 = 0x4000;
const LINUX_SPAWN_SETSID: c_short = 0x80;

// Kinds of file actions.
const ACTION_OPEN: u32 = 0;
const ACTION_CLOSE: u32 = 1;
const ACTION_DUP2: u32 = 2;
const ACTION_INHERIT: u32 = 3;
const ACTION_CHDIR: u32 = 5;
const ACTION_FCHDIR: u32 = 6;
const ACTION_SIZE: usize = 1040;
const MOST_ACTIONS: u32 = 10240;

const LINUX_F_GETFD: c_int = 1;
const LINUX_F_SETFD: c_int = 2;
const LINUX_F_DUPFD_CLOEXEC: c_int = 1030;
const LINUX_FD_CLOEXEC: c_int = 1;
const LINUX_O_NONBLOCK: c_int = 0o4000;
const LINUX_X_OK: c_int = 1;
const LINUX_PIDFD_OPEN: c_long = 434;
/// What decides how to run a file. The list in a universal file is not longer.
const START_SIZE: u64 = 1024;

pub(super) struct Child {
    id: i32,
    /// Readable when the process has ended. `None` before Linux 5.3.
    ended: Option<Arc<File>>,
}

impl Child {
    fn new(id: i32) -> Self {
        // SAFETY: the call takes numbers and returns a new descriptor.
        let fd = unsafe { syscall(LINUX_PIDFD_OPEN, id, 0) } as RawFd;
        let ended = (fd >= 0).then(|| Arc::new(unsafe { File::from_raw_fd(fd) }));
        Self { id, ended }
    }
}

/// True if this process has children now. An exec keeps them.
pub(super) fn has_children() -> bool {
    let mut info = [0u64; 16];
    // SAFETY: siginfo_t has 128 bytes. The call leaves the children as they are.
    unsafe {
        waitid(
            LINUX_P_ALL,
            0,
            info.as_mut_ptr(),
            LINUX_WEXITED | LINUX_WNOWAIT | WNOHANG as c_int,
        ) == 0
    }
}

/// How a child ended, which can still be waited for, or 0 for other processes.
pub(super) fn exit_status(process: RawFd) -> c_int {
    let mut info = [0u64; 16];
    let options = LINUX_WEXITED | LINUX_WNOWAIT | WNOHANG as c_int;
    // SAFETY: siginfo_t has 128 bytes. The call leaves the child as it is.
    if unsafe { waitid(LINUX_P_PIDFD, process as u32, info.as_mut_ptr(), options) } != 0 {
        return 0;
    }
    // si_code and si_status
    let (code, status) = (info[1] as c_int, info[3] as c_int);
    match code {
        LINUX_CLD_EXITED => (status & 0xff) << 8,
        LINUX_CLD_DUMPED => guest_status(status | 0x80),
        _ => guest_status(status),
    }
}

/// What the host runs for a guest's program.
struct Command {
    file: CString,
    arguments: Vec<CString>,
    environment: Vec<CString>,
}

/// What posix_spawn wants to be different in the new process.
#[derive(Default)]
struct Attributes {
    flags: u16,
    default_signals: u32,
    blocked_signals: u32,
    group: c_int,
}

/// The descriptors and the folder that a new program starts with.
#[derive(Default)]
struct Surroundings {
    /// The files by descriptor, and whether each closes at the start.
    files: BTreeMap<u64, (GuestFd, bool)>,
    folder: Option<PathBuf>,
    /// Keeps the descriptor in `folder` open.
    open_folder: Option<GuestFd>,
}

/// Host copies of the files, each with the descriptor it will get. The copies
/// are above all of those, so that none is overwritten before its turn.
struct Placed {
    copies: Vec<(File, c_int)>,
    /// Standard streams that the program does not have.
    closed: Vec<c_int>,
}

impl SyscallTable {
    pub(super) fn process_call(&mut self, cpu: &Guest, number: u64) -> Option<Result<u64, i32>> {
        let (first, second) = (cpu.x(0) as c_int, cpu.x(1) as c_int);
        // SAFETY: these calls take numbers.
        Some(match number {
            DARWIN_POSIX_SPAWN => self.spawn(cpu),
            DARWIN_EXECVE => self.exec(cpu),
            DARWIN_GETPGRP => host_result(unsafe { getpgid(0) }),
            DARWIN_GETPGID => host_result(unsafe { getpgid(first) }),
            DARWIN_SETPGID => host_result(unsafe { setpgid(first, second) }),
            DARWIN_GETSID => host_result(unsafe { getsid(first) }),
            DARWIN_SETSID => host_result(unsafe { setsid() }),
            DARWIN_SETUID => host_result(unsafe { setuid(first as u32) }),
            DARWIN_SETEUID => host_result(unsafe { seteuid(first as u32) }),
            DARWIN_SETREUID => host_result(unsafe { setreuid(first as u32, second as u32) }),
            DARWIN_SETGID => host_result(unsafe { setgid(first as u32) }),
            DARWIN_SETEGID => host_result(unsafe { setegid(first as u32) }),
            DARWIN_SETREGID => host_result(unsafe { setregid(first as u32, second as u32) }),
            DARWIN_GETGROUPS => get_groups(cpu),
            DARWIN_SETGROUPS => set_groups(cpu),
            DARWIN_CHROOT => guest_path(cpu, cpu.x(0)).and_then(|path| {
                std::os::unix::fs::chroot(path)
                    .map(|()| 0)
                    .map_err(map_io_error)
            }),
            _ => return None,
        })
    }

    /// A forked child has the descriptors, but not the children.
    /// In a forked child, which has no children and no queues.
    pub fn forget_children(&mut self) {
        self.fds
            .retain(|_, guest| !matches!(guest, GuestFd::Queue(_)));
        self.children.clear();
        self.has_older_children = false;
    }

    pub fn add_child(&mut self, id: i32) {
        self.children.push(Child::new(id));
    }

    /// Take over the descriptors that this process was started with.
    pub fn inherit_files(&mut self) {
        let Ok(folder) = fs::read_dir("/proc/self/fd") else {
            return;
        };
        for entry in folder.flatten() {
            let name = entry.file_name();
            let Some(fd) = name.to_str().and_then(|name| name.parse::<RawFd>().ok()) else {
                continue;
            };
            // Our own files close at an exec, so the others were there before.
            // SAFETY: the calls take numbers.
            if fd <= 2 || unsafe { fcntl(fd, LINUX_F_GETFD) } != 0 {
                continue;
            }
            // SAFETY: nothing else in this process uses the descriptor.
            let file = unsafe {
                fcntl(fd, LINUX_F_SETFD, LINUX_FD_CLOEXEC);
                File::from_raw_fd(fd)
            };
            self.fds.insert(fd as u64, GuestFd::from_host(file));
        }
        // A server can start a program with a connection as its standard streams.
        for fd in 0..3 {
            let copy = borrow_host_file(fd).try_clone();
            if let Some(Ok(socket)) = copy.ok().map(Socket::new) {
                self.fds
                    .insert(fd as u64, GuestFd::Socket(Arc::new(socket)));
            }
        }
    }

    fn surroundings(&self) -> Surroundings {
        // Queues do not go to other programs.
        let files = self
            .fds
            .iter()
            .filter(|(_, guest)| !matches!(guest, GuestFd::Queue(_)));
        let files = files.map(|(fd, guest)| {
            let closes = self.close_on_exec.contains(fd);
            (*fd, (guest.duplicate(), closes))
        });
        Surroundings {
            files: files.collect(),
            ..Surroundings::default()
        }
    }

    /// `posix_spawn(process, path, description, arguments, environment)`.
    fn spawn(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let mut surroundings = self.surroundings();
        // struct _posix_spawn_args_desc: sizes and pointers in turn.
        let mut description = [0u8; 32];
        if cpu.x(2) != 0 {
            read_guest(cpu, cpu.x(2), &mut description)?;
        }
        let [attributes_size, attributes, actions_size, actions] =
            [0, 8, 16, 24].map(|at| word(&description, at));
        let attributes = Attributes::read(cpu, attributes, attributes_size)?;
        if attributes.flags & SPAWN_START_SUSPENDED != 0 {
            return Err(ENOTSUP);
        }
        if attributes.flags & SPAWN_CLOEXEC_DEFAULT != 0 {
            surroundings
                .files
                .values_mut()
                .for_each(|(_, closes)| *closes = true);
        }
        surroundings.apply(cpu, actions, actions_size)?;
        let path = guest_path(cpu, cpu.x(1))?;
        let command = self.command(cpu, &path, surroundings.folder.as_deref(), 3)?;
        if attributes.flags & SPAWN_SETEXEC != 0 {
            return Err(replace_program(cpu, &command, &surroundings, &attributes));
        }
        let id = start_program(cpu, &command, &surroundings, &attributes)?;
        self.add_child(id);
        if cpu.x(0) != 0 {
            write_guest(cpu, cpu.x(0), &id.to_le_bytes())?;
        }
        Ok(0)
    }

    /// `execve(path, arguments, environment)`. It only returns after an error.
    fn exec(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let path = guest_path(cpu, cpu.x(0))?;
        let command = self.command(cpu, &path, None, 1)?;
        Err(replace_program(
            cpu,
            &command,
            &self.surroundings(),
            &Attributes::default(),
        ))
    }

    /// Find out how to run a program. The arguments and the environment are in
    /// the registers from `first` on, and `folder` is where the path starts.
    fn command(
        &self,
        cpu: &Guest,
        path: &Path,
        folder: Option<&Path>,
        first: u32,
    ) -> Result<Command, i32> {
        let mut room = LARGEST_ARGUMENTS;
        let mut arguments = read_texts(cpu, cpu.x(first), &mut room)?;
        let environment = read_texts(cpu, cpu.x(first + 1), &mut room)?;
        let in_folder = |path: &Path| folder.map_or(path.to_owned(), |folder| folder.join(path));

        let mut program = path.to_owned();
        let mut start = read_start(&in_folder(path))?;
        // The kernel runs scripts itself, but not with a Mac interpreter.
        if let Some((interpreter, argument)) = interpreter(&start) {
            match read_start(&in_folder(&interpreter)) {
                Ok(interpreter_start) if is_mac_file(&interpreter_start) => {
                    let mut all = vec![c_string(interpreter.clone())?];
                    all.extend(argument);
                    all.push(c_string(program)?);
                    all.extend(arguments.into_iter().skip(1));
                    (program, start, arguments) = (interpreter, interpreter_start, all);
                }
                _ => {}
            }
        }
        let file = c_string(program)?;
        if !is_mac_file(&start) {
            return Ok(Command {
                file,
                arguments,
                environment,
            });
        }

        let idunn = std::env::current_exe().map_err(map_io_error)?;
        let mut all = vec![c"idunn".to_owned()];
        if let Some(option) = self.missing.option() {
            all.push(c_string(option.into())?);
        }
        let mut arguments = arguments.into_iter();
        if let Some(name) = arguments.next() {
            all.extend([c"--argv0".to_owned(), name]);
        }
        all.push(file);
        all.extend(arguments);
        Ok(Command {
            file: c_string(idunn)?,
            arguments: all,
            environment,
        })
    }

    /// `wait4(process, status, options, usage)`.
    pub(super) fn wait4(table: &Mutex<Self>, cpu: &Guest) -> Result<u64, i32> {
        let (wanted, options) = (cpu.x(0) as c_int, cpu.x(2) as u32);
        if options & !(WNOHANG | WUNTRACED | WCONTINUED) != 0 {
            return Err(EINVAL);
        }
        let mut host_options = (options & WUNTRACED | WNOHANG) as c_int;
        if options & WCONTINUED != 0 {
            host_options |= LINUX_WCONTINUED;
        }
        let mut interrupted = None;
        loop {
            let (mut status, mut usage) = (0, [0u64; 18]);
            // SAFETY: the host's struct rusage is 18 64-bit numbers.
            let id = unsafe { wait4(wanted, &mut status, host_options, usage.as_mut_ptr()) };
            if id < 0 {
                return Err(map_io_error(io::Error::last_os_error()));
            }
            if id > 0 {
                if status & 0x7f != 0x7f && status != 0xffff {
                    lock(table).children.retain(|child| child.id != id);
                }
                if cpu.x(1) != 0 {
                    write_guest(cpu, cpu.x(1), &guest_status(status).to_le_bytes())?;
                }
                if cpu.x(3) != 0 {
                    write_guest(cpu, cpu.x(3), &encode_usage(usage))?;
                }
                return Ok(id as u64);
            }
            if options & WNOHANG != 0 {
                return Ok(0);
            }
            if let Some(errno) = interrupted {
                return Err(errno);
            }

            // For a group, a child outside of it must not end the wait.
            let is_group = wanted == 0 || wanted < -1;
            let (ended, all_known) = {
                let table = lock(table);
                let matching = || {
                    let children = table.children.iter();
                    children.filter(|child| !is_group && (wanted == -1 || child.id == wanted))
                };
                let ended: Vec<Arc<File>> =
                    matching().filter_map(|child| child.ended.clone()).collect();
                let all_known = !is_group
                    && !table.has_older_children
                    && matching().all(|child| child.ended.is_some());
                (ended, all_known)
            };
            let sleeps = all_known && options & (WUNTRACED | WCONTINUED) == 0;
            let timeout = if sleeps { None } else { Some(LOOK_AGAIN) };
            let mut fds: Vec<PollFd> = ended
                .iter()
                .map(|file| PollFd::new(file.as_raw_fd(), POLLIN))
                .collect();
            // SIGCHLD comes with the end of a child, so look once more.
            interrupted = match cpu.poll(&mut fds, timeout) {
                Ok(Polled::Ended) => Some(EINTR),
                Ok(Polled::Interrupted) => Some(ERESTART),
                _ => None,
            };
        }
    }
}

impl Attributes {
    /// The start of struct _posix_spawnattr: flags, two signal sets and the
    /// group.
    fn read(cpu: &Guest, address: u64, size: u64) -> Result<Self, i32> {
        if address == 0 || size == 0 {
            return Ok(Self::default());
        }
        let mut bytes = [0u8; 16];
        if size < bytes.len() as u64 {
            return Err(EINVAL);
        }
        read_guest(cpu, address, &mut bytes)?;
        Ok(Self {
            flags: int(&bytes, 0) as u16,
            default_signals: int(&bytes, 4),
            blocked_signals: int(&bytes, 8),
            group: int(&bytes, 12) as c_int,
        })
    }

    /// The signals that get their default action, and the blocked ones.
    fn signal_sets(&self, cpu: &Guest) -> (HostSet, HostSet) {
        let has = |flag| self.flags & flag != 0;
        let reset = if has(SPAWN_SETSIGDEF) {
            self.default_signals
        } else {
            0
        };
        let blocked = if has(SPAWN_SETSIGMASK) {
            self.blocked_signals
        } else {
            cpu.thread.blocked()
        };
        let defaults = cpu.machine.signals.defaults_for_exec() | reset;
        (signals::host_set(defaults), signals::host_set(blocked))
    }
}

impl Surroundings {
    fn at(&self, path: &Path) -> PathBuf {
        self.folder
            .as_ref()
            .map_or(path.to_owned(), |folder| folder.join(path))
    }

    /// Do the file actions of posix_spawn. An error stops them, as in xnu.
    fn apply(&mut self, cpu: &Guest, address: u64, size: u64) -> Result<(), i32> {
        if address == 0 || size == 0 {
            return Ok(());
        }
        // struct _posix_spawn_file_actions: the room, the count, and then
        // struct _psfa_action: kind, descriptor and what belongs to the kind.
        let mut header = [0u8; 8];
        read_guest(cpu, address, &mut header)?;
        let count = int(&header, 4);
        if count > MOST_ACTIONS || size < 8 + u64::from(count) * ACTION_SIZE as u64 {
            return Err(EINVAL);
        }
        let mut action = [0u8; ACTION_SIZE];
        for index in 0..u64::from(count) {
            read_guest(cpu, address + 8 + index * ACTION_SIZE as u64, &mut action)?;
            let fd = u64::from(int(&action, 4));
            let text = |from: usize| {
                let bytes = action[from..].split(|byte| *byte == 0).next();
                PathBuf::from(OsStr::from_bytes(bytes.unwrap_or_default()))
            };
            match int(&action, 0) {
                ACTION_OPEN => {
                    let flags = int(&action, 8);
                    let mode = int(&action, 12) & 0xffff;
                    let options = open_options(flags, mode)?;
                    let file = OpenFile::open(&options, &self.at(&text(14)), flags)?;
                    let guest = GuestFd::File(Arc::new(file));
                    self.files.insert(fd, (guest, false));
                }
                ACTION_CLOSE => {
                    self.files.remove(&fd).ok_or(EBADF)?;
                }
                ACTION_DUP2 => {
                    let new = u64::from(int(&action, 8));
                    let (guest, closes) = self.files.get(&fd).ok_or(EBADF)?;
                    let entry = (guest.duplicate(), *closes && new == fd);
                    self.files.insert(new, entry);
                }
                ACTION_INHERIT => self.files.get_mut(&fd).ok_or(EBADF)?.1 = false,
                ACTION_CHDIR => self.folder = Some(self.at(&text(8))),
                ACTION_FCHDIR => {
                    let folder = self.files.get(&fd).ok_or(EBADF)?.0.duplicate();
                    let host = folder.host_file().as_raw_fd();
                    self.folder = Some(format!("/proc/self/fd/{host}").into());
                    self.open_folder = Some(folder);
                }
                _ => return Err(ENOTSUP),
            }
        }
        Ok(())
    }

    fn place(&self) -> Result<Placed, i32> {
        let kept = || {
            let files = self.files.iter().filter(|(_, (_, closes))| !closes);
            files.map(|(fd, (guest, _))| (*fd as c_int, guest))
        };
        let above = kept().map(|(fd, _)| fd).max().unwrap_or(0).max(2) + 1;
        let copies = kept().map(|(fd, guest)| Ok((copy_for_exec(guest, above)?, fd)));
        Ok(Placed {
            copies: copies.collect::<Result<_, i32>>()?,
            closed: (0..3)
                .filter(|fd| kept().all(|(other, _)| other != *fd))
                .collect(),
        })
    }
}

/// A host descriptor for another program, `lowest` or above.
pub(super) fn copy_for_exec(guest: &GuestFd, lowest: c_int) -> Result<File, i32> {
    let copy = |fd: RawFd| {
        // SAFETY: a new descriptor that nothing else owns.
        match unsafe { fcntl(fd, LINUX_F_DUPFD_CLOEXEC, lowest) } {
            -1 => Err(match io::Error::last_os_error() {
                error if error.kind() == io::ErrorKind::InvalidInput => EMFILE,
                error => map_io_error(error),
            }),
            fd => Ok(unsafe { File::from_raw_fd(fd) }),
        }
    };
    let GuestFd::Pipe(end) = guest else {
        return copy(guest.host_file().as_raw_fd());
    };
    // Our pipes never block on the host, which others would not expect. Opened
    // again, a pipe has flags of its own.
    let mut options = fs::OpenOptions::new();
    options.read(end.is_read).write(!end.is_read);
    if end.nonblocking.load(Ordering::Relaxed) {
        options.custom_flags(LINUX_O_NONBLOCK);
    }
    let path = format!("/proc/self/fd/{}", end.file.as_raw_fd());
    copy(options.open(path).map_err(map_io_error)?.as_raw_fd())
}

/// Start a program in a new process. The host's posix_spawn does not copy this
/// process, so it is fast and does not mind other threads.
fn start_program(
    cpu: &Guest,
    command: &Command,
    surroundings: &Surroundings,
    attributes: &Attributes,
) -> Result<c_int, i32> {
    let placed = surroundings.place()?;
    let folder = surroundings.folder.clone().map(c_string).transpose()?;
    let (defaults, blocked) = attributes.signal_sets(cpu);
    let mut flags = SPAWN_SETSIGDEF | SPAWN_SETSIGMASK;
    flags |= attributes.flags & (SPAWN_RESETIDS | SPAWN_SETPGROUP);
    let mut flags = flags as c_short;
    if attributes.flags & SPAWN_SETSID != 0 {
        flags |= LINUX_SPAWN_SETSID;
    }
    let (arguments, environment) = (pointers(&command.arguments), pointers(&command.environment));
    // Larger than the structures of glibc and musl.
    let (mut actions, mut host_attributes) = ([0u64; 64], [0u64; 128]);
    let actions = actions.as_mut_ptr().cast::<c_void>();
    let host_attributes = host_attributes.as_mut_ptr().cast::<c_void>();
    let mut id = 0;
    // SAFETY: the structures are initialized first and destroyed at the end,
    // and all pointers lead to data that lives until then.
    let error = unsafe {
        posix_spawn_file_actions_init(actions);
        posix_spawnattr_init(host_attributes);
        let mut errors = vec![
            posix_spawnattr_setflags(host_attributes, flags),
            posix_spawnattr_setpgroup(host_attributes, attributes.group),
            posix_spawnattr_setsigdefault(host_attributes, &defaults),
            posix_spawnattr_setsigmask(host_attributes, &blocked),
        ];
        if let Some(folder) = &folder {
            errors.push(posix_spawn_file_actions_addchdir_np(
                actions,
                folder.as_ptr(),
            ));
        }
        for (file, fd) in &placed.copies {
            errors.push(posix_spawn_file_actions_adddup2(
                actions,
                file.as_raw_fd(),
                *fd,
            ));
        }
        for fd in &placed.closed {
            errors.push(posix_spawn_file_actions_addclose(actions, *fd));
        }
        let error = match errors.into_iter().find(|error| *error != 0) {
            Some(error) => error,
            None => posix_spawn(
                &mut id,
                command.file.as_ptr(),
                actions,
                host_attributes,
                arguments.as_ptr(),
                environment.as_ptr(),
            ),
        };
        posix_spawn_file_actions_destroy(actions);
        posix_spawnattr_destroy(host_attributes);
        error
    };
    match error {
        0 => Ok(id),
        error => Err(map_linux_errno(error)),
    }
}

/// Run a program in this process instead of the guest. Returns the error if
/// that fails, and then everything is as before.
fn replace_program(
    cpu: &Guest,
    command: &Command,
    surroundings: &Surroundings,
    attributes: &Attributes,
) -> i32 {
    let placed = match surroundings.place() {
        Ok(placed) => placed,
        Err(errno) => return errno,
    };
    let (arguments, environment) = (pointers(&command.arguments), pointers(&command.environment));
    let (defaults, blocked) = attributes.signal_sets(cpu);
    let _paused = cpu.pause();
    // The new program's descriptors can have the numbers of our own files.
    let targets = placed.copies.iter().map(|(_, fd)| *fd);
    let above = targets.clone().max().unwrap_or(0).max(2) + 1;
    let saved: Vec<(c_int, c_int, c_int)> = targets
        .chain(placed.closed.iter().copied())
        // SAFETY: the calls take numbers.
        .map(|fd| unsafe {
            let copy = fcntl(fd, LINUX_F_DUPFD_CLOEXEC, above);
            (fd, copy, fcntl(fd, LINUX_F_GETFD))
        })
        .collect();
    // SAFETY: the pointers lead to C strings and lists that end with NULL. If
    // execve returns, every descriptor gets its old file back.
    unsafe {
        for (file, fd) in &placed.copies {
            dup2(file.as_raw_fd(), *fd);
        }
        for fd in &placed.closed {
            close(*fd);
        }
        if attributes.flags & SPAWN_SETPGROUP != 0 {
            setpgid(0, attributes.group);
        }
        let signals = signals::prepare_exec(&defaults, &blocked);
        execve(
            command.file.as_ptr(),
            arguments.as_ptr(),
            environment.as_ptr(),
        );
        let error = io::Error::last_os_error();
        signals.restore();
        for (fd, copy, flags) in saved {
            if copy < 0 {
                close(fd);
            } else {
                dup2(copy, fd);
                fcntl(fd, LINUX_F_SETFD, flags);
                close(copy);
            }
        }
        map_io_error(error)
    }
}

/// The first bytes of a program. It must be a file that may be run.
fn read_start(path: &Path) -> Result<Vec<u8>, i32> {
    let text = c_string(path.to_owned())?;
    if !fs::metadata(path).map_err(map_io_error)?.is_file() {
        return Err(EACCES);
    }
    // SAFETY: `text` is a C string.
    host_result(unsafe { access(text.as_ptr(), LINUX_X_OK) })?;
    let mut start = Vec::new();
    // The host can still run a file that may not be read.
    if let Ok(file) = File::open(path) {
        let _ = file.take(START_SIZE).read_to_end(&mut start);
    }
    Ok(start)
}

/// The program that a script names after `#!`, and its argument.
fn interpreter(start: &[u8]) -> Option<(PathBuf, Option<CString>)> {
    let line = start
        .strip_prefix(b"#!")?
        .split(|byte| *byte == b'\n')
        .next()?;
    let line = line.trim_ascii();
    let end = line.iter().position(|byte| byte.is_ascii_whitespace());
    let (path, argument) = line.split_at(end.unwrap_or(line.len()));
    let argument = argument.trim_ascii();
    Some((
        PathBuf::from(OsStr::from_bytes(path)),
        CString::new(argument)
            .ok()
            .filter(|argument| !argument.is_empty()),
    ))
}

/// A list of C strings that ends with NULL. `room` counts down.
fn read_texts(cpu: &Guest, list: u64, room: &mut usize) -> Result<Vec<CString>, i32> {
    let mut texts = Vec::new();
    if list == 0 {
        return Ok(texts);
    }
    for index in 0.. {
        let mut pointer = [0u8; 8];
        read_guest(cpu, list.wrapping_add(index * 8), &mut pointer)?;
        let pointer = u64::from_le_bytes(pointer);
        if pointer == 0 {
            break;
        }
        *room = room.checked_sub(POINTER_SIZE + 1).ok_or(E2BIG)?;
        let text = read_text(cpu, pointer, *room, E2BIG)?;
        *room -= text.len().min(*room);
        texts.push(CString::new(text).map_err(|_| EINVAL)?);
    }
    Ok(texts)
}

fn pointers(texts: &[CString]) -> Vec<*const c_char> {
    let all = texts.iter().map(|text| text.as_ptr());
    all.chain([ptr::null()]).collect()
}

/// Both systems put the same things into the same bits, with their own
/// numbers for signals. A process that goes on is 0xffff on Linux, and on macOS
/// one stopped by SIGCONT.
fn guest_status(status: c_int) -> c_int {
    let signal = |host: c_int| signals::from_host(host & 0x7f) as c_int;
    match status & 0x7f {
        0 => status,
        _ if status == 0xffff => (signals::SIGCONT as c_int) << 8 | 0x7f,
        0x7f => signal(status >> 8) << 8 | 0x7f,
        ended_by => status & 0x80 | signal(ended_by),
    }
}

fn get_groups(cpu: &Guest) -> Result<u64, i32> {
    // SAFETY: with a size of zero, the call only counts.
    let count = host_result(unsafe { getgroups(0, ptr::null_mut()) })? as usize;
    let room = cpu.x(0) as u32 as usize;
    if room == 0 {
        return Ok(count as u64);
    }
    if room < count {
        return Err(EINVAL);
    }
    let mut groups = vec![0u32; count.max(1)];
    // SAFETY: the list has that size.
    unsafe { getgroups(count as c_int, groups.as_mut_ptr()) };
    let bytes: Vec<u8> = groups[..count]
        .iter()
        .flat_map(|group| group.to_le_bytes())
        .collect();
    write_guest(cpu, cpu.x(1), &bytes)?;
    Ok(count as u64)
}

fn set_groups(cpu: &Guest) -> Result<u64, i32> {
    const MOST_GROUPS: u32 = 16; // NGROUPS_MAX
    let count = cpu.x(0) as u32;
    if count > MOST_GROUPS {
        return Err(EINVAL);
    }
    let mut bytes = vec![0u8; count as usize * 4];
    read_guest(cpu, cpu.x(1), &mut bytes)?;
    let groups: Vec<u32> = (0..count as usize).map(|i| int(&bytes, i * 4)).collect();
    // SAFETY: the list has that size.
    host_result(unsafe { setgroups(groups.len(), groups.as_ptr()) })
}

fn int(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(bytes[at..at + 4].try_into().expect("4 bytes"))
}

fn word(bytes: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(bytes[at..at + 8].try_into().expect("8 bytes"))
}

unsafe extern "C" {
    fn access(path: *const c_char, mode: c_int) -> c_int;
    fn close(fd: c_int) -> c_int;
    fn dup2(from: c_int, to: c_int) -> c_int;
    fn execve(
        path: *const c_char,
        arguments: *const *const c_char,
        environment: *const *const c_char,
    ) -> c_int;
    fn fcntl(fd: c_int, command: c_int, ...) -> c_int;
    fn getgroups(count: c_int, groups: *mut u32) -> c_int;
    fn getpgid(process: c_int) -> c_int;
    fn getsid(process: c_int) -> c_int;
    fn setegid(group: u32) -> c_int;
    fn seteuid(user: u32) -> c_int;
    fn setgid(group: u32) -> c_int;
    fn setgroups(count: usize, groups: *const u32) -> c_int;
    fn setpgid(process: c_int, group: c_int) -> c_int;
    fn setregid(real: u32, effective: u32) -> c_int;
    fn setreuid(real: u32, effective: u32) -> c_int;
    fn setsid() -> c_int;
    fn setuid(user: u32) -> c_int;
    fn syscall(number: c_long, ...) -> c_long;
    fn waitid(kind: c_int, id: u32, info: *mut u64, options: c_int) -> c_int;
    fn wait4(process: c_int, status: *mut c_int, options: c_int, usage: *mut u64) -> c_int;

    fn posix_spawn(
        process: *mut c_int,
        path: *const c_char,
        actions: *const c_void,
        attributes: *const c_void,
        arguments: *const *const c_char,
        environment: *const *const c_char,
    ) -> c_int;
    fn posix_spawn_file_actions_init(actions: *mut c_void) -> c_int;
    fn posix_spawn_file_actions_destroy(actions: *mut c_void) -> c_int;
    fn posix_spawn_file_actions_addchdir_np(actions: *mut c_void, path: *const c_char) -> c_int;
    fn posix_spawn_file_actions_addclose(actions: *mut c_void, fd: c_int) -> c_int;
    fn posix_spawn_file_actions_adddup2(actions: *mut c_void, from: c_int, to: c_int) -> c_int;
    fn posix_spawnattr_init(attributes: *mut c_void) -> c_int;
    fn posix_spawnattr_destroy(attributes: *mut c_void) -> c_int;
    fn posix_spawnattr_setflags(attributes: *mut c_void, flags: c_short) -> c_int;
    fn posix_spawnattr_setpgroup(attributes: *mut c_void, group: c_int) -> c_int;
    fn posix_spawnattr_setsigdefault(attributes: *mut c_void, signals: *const HostSet) -> c_int;
    fn posix_spawnattr_setsigmask(attributes: *mut c_void, signals: *const HostSet) -> c_int;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scripts_name_their_interpreter() {
        let found = |text: &str| interpreter(text.as_bytes());
        assert_eq!(found("#!/bin/sh\necho"), Some(("/bin/sh".into(), None)));
        assert_eq!(
            found("#! /usr/bin/env lua -i \n"),
            Some(("/usr/bin/env".into(), Some(c"lua -i".to_owned())))
        );
        assert_eq!(found("echo"), None);
    }

    #[test]
    fn a_status_has_darwin_signals() {
        assert_eq!(guest_status(3 << 8), 3 << 8);
        assert_eq!(guest_status(7), 10); // SIGBUS
        assert_eq!(guest_status(0x80 | 11), 0x80 | 11);
        assert_eq!(guest_status(19 << 8 | 0x7f), 17 << 8 | 0x7f); // SIGSTOP
        assert_eq!(guest_status(0xffff), 19 << 8 | 0x7f);
    }
}
