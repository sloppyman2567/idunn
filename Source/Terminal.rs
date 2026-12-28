//! Terminals: the requests of ioctl for them (xnu bsd/sys/ttycom.h), and what
//! happens to background programs that touch one.

use std::os::fd::{AsRawFd, RawFd};
use std::sync::Mutex;
use std::time::Duration;

use super::file_calls::{fd_argument, host_result, read_guest, write_guest};
use super::sockets::EOPNOTSUPP;
use super::{EINTR, EINVAL, EIO, ENOTTY, ESRCH, GuestFd, SyscallTable, ioctl};
use crate::machine::{Guest, POLLIN, PollFd, Polled, lock};
use crate::signals::{self, SIGTTIN, SIGTTOU};

const TIOCFLUSH: u32 = 0x8004_7410;
const TIOCGETA: u32 = 0x4048_7413;
const TIOCSETA: u32 = 0x8048_7414;
const TIOCSETAW: u32 = 0x8048_7415;
const TIOCSETAF: u32 = 0x8048_7416;
const TIOCGETD: u32 = 0x4004_741a;
const TIOCPTYUNLK: u32 = 0x2000_7452;
const TIOCPTYGNAME: u32 = 0x4080_7453;
const TIOCPTYGRANT: u32 = 0x2000_7454;
const TIOCSPGRP: u32 = 0x8004_7476;

const LINUX_TCFLSH: u64 = 0x540b;
const LINUX_TIOCGPGRP: u64 = 0x540f;
const LINUX_TIOCSPGRP: u64 = 0x5410;
const LINUX_TIOCGPTN: u64 = 0x8004_5430;
const LINUX_TIOCSPTLCK: u64 = 0x4004_5431;
const LINUX_TCGETS2: u64 = 0x802c_542a;
const LINUX_TCSETS2: u64 = 0x402c_542b; // then the ones for TCSADRAIN and TCSAFLUSH

/// What a request that both systems have does with its argument.
#[derive(Clone, Copy)]
enum Argument {
    /// The host gets this number instead.
    Value(u64),
    /// The host fills so many bytes for the guest.
    Out(usize),
    /// The host reads so many bytes of the guest.
    In(usize),
}
use Argument::{In, Out, Value};

/// Darwin's request, Linux's, the argument, and whether a program in the
/// background is stopped for it.
const SAME: [(u32, u64, Argument, bool); 23] = [
    (0x2000_740d, 0x540c, Value(0), false), // TIOCEXCL
    (0x2000_740e, 0x540d, Value(0), false), // TIOCNXCL
    (0x2000_745e, 0x5409, Value(1), false), // TIOCDRAIN
    (0x2000_7461, 0x540e, Value(0), false), // TIOCSCTTY
    (0x4004_7463, 0x5429, Out(4), false),   // TIOCGSID
    (0x8008_7467, 0x5414, In(8), true),     // TIOCSWINSZ
    (0x4008_7468, 0x5413, Out(8), false),   // TIOCGWINSZ
    (0x4004_746a, 0x5415, Out(4), false),   // TIOCMGET
    (0x8004_746b, 0x5417, In(4), false),    // TIOCMBIC
    (0x8004_746c, 0x5416, In(4), false),    // TIOCMBIS
    (0x8004_746d, 0x5418, In(4), false),    // TIOCMSET
    (0x2000_746e, 0x540a, Value(1), false), // TIOCSTART
    (0x2000_746f, 0x540a, Value(0), false), // TIOCSTOP
    (0x8004_7470, 0x5420, In(4), false),    // TIOCPKT
    (0x2000_7471, 0x5422, Value(0), false), // TIOCNOTTY
    (0x8001_7472, 0x5412, In(1), true),     // TIOCSTI
    (0x4004_7473, 0x5411, Out(4), false),   // TIOCOUTQ
    (TIOCSPGRP, LINUX_TIOCSPGRP, In(4), true),
    (0x4004_7477, LINUX_TIOCGPGRP, Out(4), false),
    (0x2000_747a, 0x5428, Value(0), false), // TIOCCBRK
    (0x2000_747b, 0x5427, Value(0), false), // TIOCSBRK
    (0x2000_7480, 0x540a, Value(2), false), // TIOCIXOFF
    (0x2000_7481, 0x540a, Value(3), false), // TIOCIXON
];

/// The rest of ioctl, for a terminal. It runs without the lock on the table,
/// because it can stop this process or wait until everything is written.
pub fn terminal_call(table: &Mutex<SyscallTable>, guest: &Guest) -> Result<u64, i32> {
    let file = lock(table).descriptor(fd_argument(guest))?;
    match file {
        GuestFd::Pipe(_) | GuestFd::Queue(_) => return Err(ENOTTY),
        // xnu gives the request to the protocol, which does not know it.
        GuestFd::Socket(_) => return Err(EOPNOTSUPP),
        _ => {}
    }
    let terminal = Terminal {
        guest,
        fd: file.host_file().as_raw_fd(),
    };
    let (request, address) = (guest.x(1) as u32, guest.x(2));
    if let Some((_, host, argument, stops)) = SAME.iter().find(|same| same.0 == request) {
        let result = terminal.same_call(*host, *argument, *stops, address);
        // Linux has its own error for a group that does not exist.
        return result.map_err(|error| match error {
            ESRCH if request == TIOCSPGRP => EINVAL,
            _ => error,
        });
    }
    match request {
        TIOCGETA => {
            let settings = terminal.settings()?.to_darwin();
            write_guest(guest, address, &settings)
        }
        TIOCSETA | TIOCSETAW | TIOCSETAF => {
            let mut new = [0; DARWIN_SETTINGS_SIZE];
            read_guest(guest, address, &mut new)?;
            let mut settings = terminal.settings()?;
            settings.change(&new);
            let host = LINUX_TCSETS2 + u64::from(request - TIOCSETA);
            terminal.change(host, settings.0.as_mut_ptr() as u64)
        }
        TIOCFLUSH => {
            let mut which = [0; 4];
            read_guest(guest, address, &mut which)?;
            // FREAD and FWRITE. Nothing means both.
            terminal.change(
                LINUX_TCFLSH,
                match u32::from_le_bytes(which) & 3 {
                    1 => 0,
                    2 => 1,
                    _ => 2,
                },
            )
        }
        TIOCGETD => {
            terminal.settings()?;
            write_guest(guest, address, &[0; 4])
        }
        // The host creates the other end with the right owner.
        TIOCPTYGRANT => terminal.number().map(|_| 0),
        TIOCPTYUNLK => {
            let mut locked = 0i32;
            terminal.call(LINUX_TIOCSPTLCK, &raw mut locked as u64)
        }
        TIOCPTYGNAME => {
            let mut name = format!("/dev/pts/{}", terminal.number()?).into_bytes();
            name.resize(128, 0);
            write_guest(guest, address, &name)
        }
        _ => Err(ENOTTY),
    }
}

/// Wait for input before a read. Returns false if the read ends without any.
/// On a terminal, a program in the background gets SIGTTIN first (xnu's
/// `ttread`), and the settings can limit the wait, which the host's `poll` does
/// not know.
pub fn wait_for_input(guest: &Guest, fd: RawFd) -> Result<bool, i32> {
    let terminal = Terminal { guest, fd };
    if terminal.is_in_background() {
        if guest.machine.signals.is_held(SIGTTIN) {
            if guest.thread.is_blocked(SIGTTIN) {
                return Err(EIO);
            }
            return Err(terminal.signal_group(SIGTTIN));
        }
        // The host stops us in the read.
        return Ok(true);
    }
    let limit = match terminal.settings() {
        Ok(mut settings) => settings.longest_wait(),
        Err(_) => None,
    };
    let mut fds = [PollFd::new(fd, POLLIN)];
    match guest.poll(&mut fds, limit) {
        Ok(Polled::Ended) => Err(EINTR),
        Ok(Polled::Interrupted) => Err(signals::ERESTART),
        // An error of the descriptor shows in the read.
        Ok(Polled::Done) => Ok(limit.is_none() || fds[0].revents != 0),
        Err(_) => Ok(true),
    }
}

struct Terminal<'a> {
    guest: &'a Guest<'a>,
    fd: RawFd,
}

impl Terminal<'_> {
    fn call(&self, request: u64, argument: u64) -> Result<u64, i32> {
        // SAFETY: the callers pass what the request expects.
        host_result(unsafe { ioctl(self.fd, request, argument) })
    }

    /// A call that a program in the background may only do if it ignores or
    /// blocks SIGTTOU. The host has the same rule, but it does not know all of
    /// the guest's signals.
    fn change(&self, request: u64, argument: u64) -> Result<u64, i32> {
        if self.guest.thread.is_blocked(SIGTTOU) {
            let _blocked = signals::block_host_signal(SIGTTOU);
            return self.call(request, argument);
        }
        if self.guest.machine.signals.is_held(SIGTTOU) && self.is_in_background() {
            return Err(self.signal_group(SIGTTOU));
        }
        self.call(request, argument)
    }

    fn same_call(
        &self,
        request: u64,
        argument: Argument,
        stops: bool,
        address: u64,
    ) -> Result<u64, i32> {
        let mut data = [0u8; 8];
        let host = match argument {
            Value(value) => value,
            In(size) => {
                read_guest(self.guest, address, &mut data[..size])?;
                data.as_mut_ptr() as u64
            }
            Out(_) => data.as_mut_ptr() as u64,
        };
        if stops {
            self.change(request, host)?;
        } else {
            self.call(request, host)?;
        }
        if let Out(size) = argument {
            write_guest(self.guest, address, &data[..size])?;
        }
        Ok(0)
    }

    /// True if this is the controlling terminal and another group has it.
    fn is_in_background(&self) -> bool {
        let mut group = 0i32;
        self.call(LINUX_TIOCGPGRP, &raw mut group as u64).is_ok()
            // SAFETY: cannot fail.
            && group != unsafe { getpgrp() }
    }

    /// Send a signal that the guest handles to its group. The call runs again
    /// after the handler, if the handler wants that.
    fn signal_group(&self, signal: u32) -> i32 {
        signals::send_to_group(signal);
        self.guest.wait_for_signal();
        signals::ERESTART
    }

    /// The number of the other end of a pseudo-terminal.
    fn number(&self) -> Result<u32, i32> {
        let mut number = 0u32;
        self.call(LINUX_TIOCGPTN, &raw mut number as u64)?;
        Ok(number)
    }

    fn settings(&self) -> Result<Settings, i32> {
        let mut settings = Settings([0; 11]);
        self.call(LINUX_TCGETS2, settings.0.as_mut_ptr() as u64)?;
        Ok(settings)
    }
}

/// Linux's `struct termios2` in words: four sets of flags, a byte for the line
/// discipline with 19 characters, and two speeds.
struct Settings([u32; 11]);

/// Darwin's `struct termios`: four sets of flags with 64 bits, 20 characters
/// and two speeds.
const DARWIN_SETTINGS_SIZE: usize = 72;
const DARWIN_CHARACTERS: usize = 32;
const DARWIN_SPEEDS: usize = 56;
const LINUX_CHARACTERS: usize = 17;

/// Darwin's bits and Linux's, for input, output, control and local flags.
const FLAGS: [&[(u32, u32)]; 4] = [
    &[
        (0x0001, 0x0001), // IGNBRK
        (0x0002, 0x0002), // BRKINT
        (0x0004, 0x0004), // IGNPAR
        (0x0008, 0x0008), // PARMRK
        (0x0010, 0x0010), // INPCK
        (0x0020, 0x0020), // ISTRIP
        (0x0040, 0x0040), // INLCR
        (0x0080, 0x0080), // IGNCR
        (0x0100, 0x0100), // ICRNL
        (0x0200, 0x0400), // IXON
        (0x0400, 0x1000), // IXOFF
        (0x0800, 0x0800), // IXANY
        (0x2000, 0x2000), // IMAXBEL
        (0x4000, 0x4000), // IUTF8
    ],
    &[
        (0x0001, 0x0001), // OPOST
        (0x0002, 0x0004), // ONLCR
        (0x0004, 0x1800), // OXTABS
        (0x0010, 0x0008), // OCRNL
        (0x0020, 0x0010), // ONOCR
        (0x0040, 0x0020), // ONLRET
    ],
    &[
        (0x0100, 0x0010),           // CS6, and with the next one CS8
        (0x0200, 0x0020),           // CS7
        (0x0400, 0x0040),           // CSTOPB
        (0x0800, 0x0080),           // CREAD
        (0x1000, 0x0100),           // PARENB
        (0x2000, 0x0200),           // PARODD
        (0x4000, 0x0400),           // HUPCL
        (0x8000, 0x0800),           // CLOCAL
        (0x0003_0000, 0x8000_0000), // CRTSCTS
    ],
    &[
        (0x0001, 0x0800),      // ECHOKE
        (0x0002, 0x0010),      // ECHOE
        (0x0004, 0x0020),      // ECHOK
        (0x0008, 0x0008),      // ECHO
        (0x0010, 0x0040),      // ECHONL
        (0x0020, 0x0400),      // ECHOPRT
        (0x0040, 0x0200),      // ECHOCTL
        (0x0080, 0x0001),      // ISIG
        (0x0100, 0x0002),      // ICANON
        (0x0400, 0x8000),      // IEXTEN
        (0x0800, 0x1_0000),    // EXTPROC
        (0x0040_0000, 0x0100), // TOSTOP
        (0x0080_0000, 0x1000), // FLUSHO
        (0x2000_0000, 0x4000), // PENDIN
        (0x8000_0000, 0x0080), // NOFLSH
    ],
];
const LINUX_ICANON: u32 = 2;
const CIGNORE: u32 = 1; // TCSASOFT: leave the control flags and the speeds
const LINUX_CBAUD: u32 = 0x100f;
const LINUX_BOTHER: u32 = 0x1000; // the speeds are in their own fields
const LINUX_CIBAUD: u32 = LINUX_CBAUD << 16;

/// The place of each Darwin character in Linux's list. Linux has no second
/// suspend character and none for the status.
const CHARACTERS: [Option<usize>; 20] = [
    Some(4),  // VEOF
    Some(11), // VEOL
    Some(16), // VEOL2
    Some(2),  // VERASE
    Some(14), // VWERASE
    Some(3),  // VKILL
    Some(12), // VREPRINT
    None,
    Some(0),  // VINTR
    Some(1),  // VQUIT
    Some(10), // VSUSP
    None,     // VDSUSP
    Some(8),  // VSTART
    Some(9),  // VSTOP
    Some(15), // VLNEXT
    Some(13), // VDISCARD
    Some(6),  // VMIN
    Some(5),  // VTIME
    None,     // VSTATUS
    None,
];
const VMIN: usize = 16;
const VTIME: usize = 17;
const DARWIN_DISABLED: u8 = 0xff; // _POSIX_VDISABLE, which is 0 on Linux

impl Settings {
    fn character(&mut self, index: usize) -> &mut u8 {
        let at = LINUX_CHARACTERS + index;
        // SAFETY: the characters end inside the array, and any byte is valid.
        unsafe { &mut *self.0.as_mut_ptr().cast::<u8>().add(at) }
    }

    /// How long a read waits for the first byte, if it does not wait for good.
    fn longest_wait(&mut self) -> Option<Duration> {
        let (least, tenths) = (*self.character(6), *self.character(5)); // VMIN, VTIME
        (self.0[3] & LINUX_ICANON == 0 && least == 0)
            .then(|| Duration::from_millis(u64::from(tenths) * 100))
    }

    fn to_darwin(mut self) -> [u8; DARWIN_SETTINGS_SIZE] {
        let mut out = [0; DARWIN_SETTINGS_SIZE];
        for (index, flags) in FLAGS.iter().enumerate() {
            let set = (flags.iter())
                .filter(|(_, linux)| self.0[index] & linux == *linux)
                .fold(0, |set, (darwin, _)| set | darwin);
            out[index * 8..][..4].copy_from_slice(&u32::to_le_bytes(set));
        }
        for (index, linux) in CHARACTERS.iter().enumerate() {
            out[DARWIN_CHARACTERS + index] = match linux.map(|at| *self.character(at)) {
                Some(value) if value != 0 || matches!(index, VMIN | VTIME) => value,
                _ => DARWIN_DISABLED,
            };
        }
        for (index, speed) in [self.0[9], self.0[10]].iter().enumerate() {
            out[DARWIN_SPEEDS + index * 8..][..4].copy_from_slice(&speed.to_le_bytes());
        }
        out
    }

    /// Take over what the guest can set. The rest stays as it was.
    fn change(&mut self, new: &[u8; DARWIN_SETTINGS_SIZE]) {
        let word = |at: usize| u32::from_le_bytes(new[at..at + 4].try_into().expect("4 bytes"));
        let keep_control = word(16) & CIGNORE != 0;
        for (index, flags) in FLAGS.iter().enumerate() {
            if index == 2 && keep_control {
                continue;
            }
            let set = word(index * 8);
            for (darwin, linux) in *flags {
                self.0[index] &= !linux;
                if set & darwin == *darwin {
                    self.0[index] |= linux;
                }
            }
        }
        for (index, linux) in CHARACTERS.iter().enumerate() {
            if let Some(linux) = linux {
                *self.character(*linux) = match new[DARWIN_CHARACTERS + index] {
                    DARWIN_DISABLED if !matches!(index, VMIN | VTIME) => 0,
                    value => value,
                };
            }
        }
        let (input, output) = (word(DARWIN_SPEEDS), word(DARWIN_SPEEDS + 8));
        let speeds = [if input == 0 { output } else { input }, output];
        if !keep_control && speeds != self.0[9..11] {
            self.0[2] &= !(LINUX_CBAUD | LINUX_CIBAUD);
            // Speed 0 hangs up.
            if output != 0 {
                self.0[2] |= LINUX_BOTHER | LINUX_BOTHER << 16;
            }
            self.0[9..11].copy_from_slice(&speeds);
        }
    }
}

unsafe extern "C" {
    fn getpgrp() -> i32;
}
