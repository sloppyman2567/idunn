//! What goes between programs when one sends a Mach message: a packet on the port's socket, with
//! the files of the rights in it. Both ends are an Idunn, but the other one is another process, so
//! nothing in a packet is trusted.

use std::ffi::{c_int, c_void};
use std::fs::File;
use std::io::{self, Read, Seek, Write};
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::ptr;
use std::sync::Arc;

use crate::ports::{Once, Receive, Right, Send};

/// The size of `mach_msg_header_t`.
pub const HEADER_SIZE: usize = 24;
/// Linux takes this many files with one packet (SCM_MAX_FD).
pub const MOST_FILES: usize = 253;

const MAGIC: u32 = u32::from_le_bytes(*b"idn1");
const IS_COMPLEX: u32 = 1;
const TO_SEND_ONCE: u32 = 2;
/// The body is in the first file, because it is too large for a socket.
const IN_FILE: u32 = 4;
const LARGEST_PACKET: usize = 1 << 16;
const FIXED_SIZE: usize = 28;
const RECORD_SIZE: usize = 20;

const KIND_NULL: u8 = 0;
const KIND_DEAD: u8 = 1;
const KIND_RECEIVE: u8 = 2;
const KIND_SEND: u8 = 3;
const KIND_ONCE: u8 = 4;

/// A message on its way.
#[derive(Default)]
pub struct Message {
    /// As the program gave it, with the header.
    pub size: u32,
    pub id: u32,
    pub is_complex: bool,
    /// It went to a send-once right.
    pub to_once: bool,
    /// The reply port, and then those of all descriptors in their order.
    pub rights: Vec<Right>,
    /// What follows the header, and then the memory of all descriptors in their order.
    pub body: Vec<u8>,
}

/// Who sent a message, as Linux says.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Sender {
    pub process: u32,
    pub user: u32,
    pub group: u32,
}

#[repr(C)]
struct Buffer {
    base: *mut c_void,
    length: usize,
}

/// `struct msghdr` of 64-bit Linux.
#[repr(C)]
struct HostMessage {
    name: *mut c_void,
    name_length: u32,
    buffers: *mut Buffer,
    buffer_count: usize,
    control: *mut c_void,
    control_length: usize,
    flags: c_int,
}

const SOL_SOCKET: c_int = 1;
const SCM_RIGHTS: c_int = 1;
const SCM_CREDENTIALS: c_int = 2;
const MSG_PEEK: c_int = 0x2;
const MSG_DONTWAIT: c_int = 0x40;
const MSG_NOSIGNAL: c_int = 0x4000;
const MSG_CMSG_CLOEXEC: c_int = 0x4000_0000;
const MFD_CLOEXEC: u32 = 1;
/// The length, the level and the type in front of a control message.
const CONTROL_HEADER: usize = 16;

unsafe extern "C" {
    fn sendmsg(fd: c_int, message: *const HostMessage, flags: c_int) -> isize;
    fn recvmsg(fd: c_int, message: *mut HostMessage, flags: c_int) -> isize;
    fn memfd_create(name: *const std::ffi::c_char, flags: u32) -> c_int;
}

/// Send bytes and files at once, without waiting.
fn send_packet(fd: RawFd, bytes: &[u8], files: &[RawFd]) -> io::Result<()> {
    let mut control = vec![0u64; (CONTROL_HEADER + 4 * files.len()).div_ceil(8)];
    control[0] = (CONTROL_HEADER + 4 * files.len()) as u64;
    control[1] = SOL_SOCKET as u64 | (SCM_RIGHTS as u64) << 32;
    for (pair, files) in control[2..].iter_mut().zip(files.chunks(2)) {
        *pair = files[0] as u32 as u64 | (files.get(1).copied().unwrap_or(0) as u32 as u64) << 32;
    }
    let mut buffer = Buffer {
        base: bytes.as_ptr().cast_mut().cast(),
        length: bytes.len(),
    };
    let message = HostMessage {
        name: ptr::null_mut(),
        name_length: 0,
        buffers: &mut buffer,
        buffer_count: 1,
        control: control.as_mut_ptr().cast(),
        control_length: if files.is_empty() {
            0
        } else {
            8 * control.len()
        },
        flags: 0,
    };
    // SAFETY: the lengths match, and the call changes nothing.
    match unsafe { sendmsg(fd, &message, MSG_DONTWAIT | MSG_NOSIGNAL) } {
        -1 => Err(io::Error::last_os_error()),
        _ => Ok(()),
    }
}

/// Take a packet with its files and its sender, without waiting.
fn receive_packet(fd: RawFd, bytes: &mut [u8]) -> io::Result<(usize, Vec<File>, Sender)> {
    let room = 2 * CONTROL_HEADER + 4 * MOST_FILES + size_of::<Sender>() + 8;
    let mut control = vec![0u64; room.div_ceil(8)];
    let mut buffer = Buffer {
        base: bytes.as_mut_ptr().cast(),
        length: bytes.len(),
    };
    let mut message = HostMessage {
        name: ptr::null_mut(),
        name_length: 0,
        buffers: &mut buffer,
        buffer_count: 1,
        control: control.as_mut_ptr().cast(),
        control_length: 8 * control.len(),
        flags: 0,
    };
    // SAFETY: the lengths match, and the buffers live until the call ends.
    let taken = unsafe { recvmsg(fd, &mut message, MSG_DONTWAIT | MSG_CMSG_CLOEXEC) };
    if taken < 0 {
        return Err(io::Error::last_os_error());
    }
    let (mut files, mut sender) = (Vec::new(), Sender::default());
    let control: Vec<u32> = control[..message.control_length.div_ceil(8)]
        .iter()
        .flat_map(|word| [*word as u32, (word >> 32) as u32])
        .collect();
    let mut rest = &control[..];
    while let [length, _, level, kind, after @ ..] = rest {
        let words = (*length as usize).saturating_sub(CONTROL_HEADER) / 4;
        let content = &after[..words.min(after.len())];
        if *level == SOL_SOCKET as u32 && *kind == SCM_RIGHTS as u32 {
            // SAFETY: the descriptors are new, and nothing else has them.
            files.extend(
                content
                    .iter()
                    .map(|fd| unsafe { File::from_raw_fd(*fd as c_int) }),
            );
        } else if let ([process, user, group], true) = (content, *kind == SCM_CREDENTIALS as u32) {
            sender = Sender {
                process: *process,
                user: *user,
                group: *group,
            };
        }
        rest = after.get(words.next_multiple_of(2)..).unwrap_or_default();
    }
    Ok((taken as usize, files, sender))
}

/// A file in memory with these bytes.
fn memory_file(bytes: &[u8]) -> io::Result<File> {
    // SAFETY: the name is a C string, and the descriptor is new.
    let mut file = match unsafe { memfd_create(c"message".as_ptr(), MFD_CLOEXEC) } {
        -1 => return Err(io::Error::last_os_error()),
        fd => unsafe { File::from_raw_fd(fd) },
    };
    file.write_all(bytes)?;
    file.rewind()?;
    Ok(file)
}

impl Right {
    /// How many files it takes along.
    pub fn file_count(&self) -> usize {
        match self {
            Self::Null | Self::Dead => 0,
            Self::Receive(receive) => 3 + receive.watchers.len(),
            Self::Send(_) => 2,
            Self::Once(_) => 1,
        }
    }

    fn write(&self, records: &mut Vec<u8>, files: &mut Vec<RawFd>) {
        let (kind, id, watchers) = match self {
            Self::Null => (KIND_NULL, [0; 16], 0),
            Self::Dead => (KIND_DEAD, [0; 16], 0),
            Self::Receive(receive) => {
                files.extend(
                    [&receive.end, &receive.socket, &receive.senders].map(|f| f.as_raw_fd()),
                );
                files.extend(receive.watchers.iter().map(|file| file.as_raw_fd()));
                (KIND_RECEIVE, receive.id, receive.watchers.len() as u8)
            }
            Self::Send(send) => {
                files.extend([send.socket.as_raw_fd(), send.alive.as_raw_fd()]);
                (KIND_SEND, send.id, 0)
            }
            Self::Once(once) => {
                files.push(once.socket.as_raw_fd());
                (KIND_ONCE, [0; 16], 0)
            }
        };
        records.extend([kind, watchers, 0, 0]);
        records.extend(id);
    }

    fn read(record: &[u8], files: &mut impl Iterator<Item = File>) -> Option<Self> {
        let id = record[4..20].try_into().ok()?;
        let mut file = || files.next().map(Arc::new);
        Some(match record[0] {
            KIND_NULL => Self::Null,
            KIND_DEAD => Self::Dead,
            KIND_RECEIVE => {
                let (end, socket, senders) = (file()?, file()?, file()?);
                let watchers = (0..record[1]).map(|_| file()).collect::<Option<_>>()?;
                {
                    let mut receive = Receive::from_files(id, end, socket, senders);
                    receive.watchers = watchers;
                    Self::Receive(Box::new(receive))
                }
            }
            KIND_SEND => Self::Send(Send {
                id,
                socket: file()?,
                alive: file()?,
            }),
            KIND_ONCE => Self::Once(Once::new(file()?)),
            _ => return None,
        })
    }
}

impl Message {
    /// Send it without waiting. It is only gone if this worked.
    pub fn send(&mut self, socket: RawFd) -> io::Result<()> {
        let (mut records, mut files) = (Vec::new(), Vec::new());
        for right in &self.rights {
            right.write(&mut records, &mut files);
        }
        let is_large = FIXED_SIZE + records.len() + self.body.len() > LARGEST_PACKET;
        let content = is_large.then(|| memory_file(&self.body)).transpose()?;
        if let Some(content) = &content {
            files.insert(0, content.as_raw_fd());
        }
        let flags = [
            (self.is_complex, IS_COMPLEX),
            (self.to_once, TO_SEND_ONCE),
            (is_large, IN_FILE),
        ];
        let flags =
            (flags.iter().filter(|(is_set, _)| *is_set)).fold(0, |all, (_, flag)| all | flag);
        let numbers = [
            MAGIC,
            self.size,
            self.id,
            flags,
            self.rights.len() as u32,
            self.body.len() as u32,
            0,
        ];
        let mut packet: Vec<u8> = numbers.iter().flat_map(|n| n.to_le_bytes()).collect();
        packet.extend(records);
        if !is_large {
            packet.extend(&self.body);
        }
        send_packet(socket, &packet, &files)?;
        // The rights are at the other end now.
        for right in std::mem::take(&mut self.rights) {
            if let Right::Once(mut once) = right {
                once.is_used = true;
            }
        }
        Ok(())
    }

    /// The size of the next message, as the program that sent it gave it.
    pub fn next_size(socket: RawFd) -> io::Result<u32> {
        let mut bytes = [0u8; FIXED_SIZE];
        let mut buffer = Buffer {
            base: bytes.as_mut_ptr().cast(),
            length: bytes.len(),
        };
        let mut message = HostMessage {
            name: ptr::null_mut(),
            name_length: 0,
            buffers: &mut buffer,
            buffer_count: 1,
            control: ptr::null_mut(),
            control_length: 0,
            flags: 0,
        };
        // SAFETY: the lengths match, and the buffers live until the call ends.
        match unsafe { recvmsg(socket, &mut message, MSG_PEEK | MSG_DONTWAIT) } {
            -1 => Err(io::Error::last_os_error()),
            _ => Ok(u32::from_le_bytes([bytes[4], bytes[5], bytes[6], bytes[7]])),
        }
    }

    /// Take the next message. The outer error is the host's; `None` is a packet that no Idunn sends.
    pub fn receive(socket: RawFd) -> io::Result<Option<(Self, Sender)>> {
        let mut bytes = vec![0; LARGEST_PACKET];
        let (length, files, sender) = receive_packet(socket, &mut bytes)?;
        bytes.truncate(length);
        Ok(Self::read(&bytes, files).map(|message| (message, sender)))
    }

    fn read(bytes: &[u8], files: Vec<File>) -> Option<Self> {
        let number = |index: usize| {
            let bytes = bytes.get(4 * index..4 * index + 4)?.try_into().ok()?;
            Some(u32::from_le_bytes(bytes))
        };
        let (size, flags) = (number(1)?, number(3)?);
        let (count, length) = (number(4)? as usize, number(5)? as usize);
        if number(0)? != MAGIC || count > 1 + MOST_FILES * 32 {
            return None;
        }
        let mut files = files.into_iter();
        let records = bytes.get(FIXED_SIZE..FIXED_SIZE + count * RECORD_SIZE)?;
        let body = if flags & IN_FILE != 0 {
            let mut file = files.next()?;
            // Its true size, whatever the number says.
            (file.metadata().ok()?.len() == length as u64).then_some(())?;
            let mut body = Vec::with_capacity(length);
            file.read_to_end(&mut body).ok()?;
            body
        } else {
            bytes[FIXED_SIZE + records.len()..].to_vec()
        };
        let rights = records
            .chunks_exact(RECORD_SIZE)
            .map(|record| Right::read(record, &mut files))
            .collect::<Option<_>>()?;
        (body.len() == length && body.len() + HEADER_SIZE >= size as usize).then_some(())?;
        Some(Self {
            size,
            id: number(2)?,
            is_complex: flags & IS_COMPLEX != 0,
            to_once: flags & TO_SEND_ONCE != 0,
            rights,
            body,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ports::new_id;

    #[test]
    fn packets_that_no_idunn_sends_are_refused() {
        let numbers = |values: [u32; 7]| -> Vec<u8> {
            values
                .iter()
                .flat_map(|value| value.to_le_bytes())
                .collect()
        };
        let good = [
            numbers([MAGIC, 28, 5, 0, 1, 4, 0]),
            vec![0; RECORD_SIZE],
            vec![7; 4],
        ]
        .concat();
        let message = Message::read(&good, Vec::new()).expect("a message");
        assert_eq!(
            (message.size, message.id, &message.body[..]),
            (28, 5, &[7; 4][..])
        );
        for (at, value) in [
            (0, 0),
            (4, 200),
            (16, 2),
            (16, u32::MAX),
            (20, 5),
            (12, IN_FILE),
        ] {
            let mut bad = good.clone();
            bad[at..at + 4].copy_from_slice(&value.to_le_bytes());
            assert!(Message::read(&bad, Vec::new()).is_none(), "{value} at {at}");
        }
        for kind in [KIND_RECEIVE, KIND_SEND, KIND_ONCE, 9] {
            let mut bad = good.clone();
            bad[FIXED_SIZE] = kind; // without its files
            assert!(Message::read(&bad, Vec::new()).is_none(), "kind {kind}");
        }
        assert!(Message::read(&good[..20], Vec::new()).is_none());
        assert_ne!(new_id(), new_id());
    }
}
