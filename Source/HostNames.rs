//! Names and addresses of computers, for `Source/Libraries/LibSystem/Hosts.c`.
//!
//! The host's C library looks names up, so its `/etc/hosts`, name servers and other
//! services count. That can take many seconds, and nothing can interrupt it. So it
//! happens on a thread of its own, while the guest's thread waits for the answer in a
//! way that signals and the end of the process interrupt.
//!
//! The guest traps with `svc #0x56` and an operation in x16. A question gets a number,
//! which the guest waits with, and then takes the answer: bytes in the guest's layouts.
//!
//! Sources: Libinfo's `si_getaddrinfo.c`, `libinfo.c` and `netdb.h`, xnu's `bsd/net/if.h`
//! and `if_types.h`, and the headers of glibc and Linux.

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::io::{PipeReader, PipeWriter, Write, pipe};
use std::os::fd::AsRawFd;
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use crate::host_library::BridgeError;
use crate::machine::{Guest, POLLIN, PollFd, Polled, lock};
use crate::signals::block_host_signals;
use crate::threads::watched;

pub const SVC_IMMEDIATE: u16 = 0x56;
const LIBRARY: &str = "names";
/// The longest name with its NUL (NI_MAXHOST).
const MOST_TEXT: usize = 1025;

// netdb.h. The host's errors are negative.
const EAI_AGAIN: i32 = 2;
const EAI_BADFLAGS: i32 = 3;
const EAI_FAIL: i32 = 4;
const EAI_FAMILY: i32 = 5;
const EAI_MEMORY: i32 = 6;
const EAI_NONAME: i32 = 8;
const EAI_BADHINTS: i32 = 12;
const AI_NUMERICSERV: u32 = 0x1000;
/// AI_V4MAPPED_CFG and AI_ADDRCONFIG.
const AI_DEFAULT: u32 = 0x600;
const AI_FLAGS: [(u32, c_int); 8] = [
    (0x1, 0x1),              // AI_PASSIVE
    (0x2, 0x2),              // AI_CANONNAME
    (0x4, 0x4),              // AI_NUMERICHOST
    (0x100, 0x10),           // AI_ALL
    (0x200, 0x8),            // AI_V4MAPPED_CFG
    (0x400, 0x20),           // AI_ADDRCONFIG
    (0x800, 0x8),            // AI_V4MAPPED
    (AI_NUMERICSERV, 0x400), // AI_NUMERICSERV
];
const NI_FLAGS: [(u32, c_int); 5] = [
    (0x1, 0x4),   // NI_NOFQDN
    (0x2, 0x1),   // NI_NUMERICHOST
    (0x4, 0x8),   // NI_NAMEREQD
    (0x8, 0x2),   // NI_NUMERICSERV
    (0x10, 0x10), // NI_DGRAM
];
const SOCK_STREAM: c_int = 1;
const SOCK_DGRAM: c_int = 2;
const SOCK_RAW: c_int = 3;

const AF_INET: u8 = 2;
const AF_LINK: u8 = 18;
const AF_INET6: u8 = 30;
const LINUX_AF_INET: c_int = 2;
const LINUX_AF_INET6: c_int = 10;
const LINUX_AF_PACKET: c_int = 17;

/// The flags of an interface that have the same number, IFF_UP to IFF_POINTOPOINT and
/// IFF_RUNNING to IFF_ALLMULTI.
const SAME_IFF: u32 = 0x3df;
const IFF_MULTICAST: u32 = 0x8000;
const LINUX_IFF_MULTICAST: u32 = 0x1000;
const LINUX_ARPHRD_ETHER: u16 = 1;
const LINUX_ARPHRD_LOOPBACK: u16 = 772;

/// `struct addrinfo` of the host, whose last fields have another order.
#[repr(C)]
struct AddressInfo {
    flags: c_int,
    family: c_int,
    kind: c_int,
    protocol: c_int,
    address_length: u32,
    address: *const u8,
    canonical_name: *const c_char,
    next: *mut AddressInfo,
}

/// `struct ifaddrs`
#[repr(C)]
struct InterfaceAddress {
    next: *mut InterfaceAddress,
    name: *const c_char,
    flags: u32,
    address: *const u8,
    netmask: *const u8,
    destination: *const u8,
    data: *const u32,
}

unsafe extern "C" {
    fn getaddrinfo(
        name: *const c_char,
        service: *const c_char,
        hints: *const AddressInfo,
        result: *mut *mut AddressInfo,
    ) -> c_int;
    fn freeaddrinfo(list: *mut AddressInfo);
    fn getnameinfo(
        address: *const c_void,
        length: u32,
        name: *mut c_char,
        name_size: u32,
        service: *mut c_char,
        service_size: u32,
        flags: c_int,
    ) -> c_int;
    fn getifaddrs(result: *mut *mut InterfaceAddress) -> c_int;
    fn freeifaddrs(list: *mut InterfaceAddress);
}

type Answer = Result<Vec<u8>, i32>;

struct Question {
    /// Has a byte when the answer is there.
    ready: PipeReader,
    answer: Mutex<Option<Answer>>,
}

#[derive(Default)]
pub struct HostNames {
    questions: Mutex<HashMap<u64, Arc<Question>>>,
    last: AtomicU64,
}

impl HostNames {
    /// The new x0 and x1, or `None` if a signal came first and the guest has to make the
    /// call again.
    pub fn call(&self, guest: &Guest, operation: u64) -> Result<Option<(u64, u64)>, BridgeError> {
        let number = match operation {
            0 => self.look_up(guest)?,
            1 => self.name(guest)?,
            2 => return Ok(self.wait(guest)),
            3 => return self.take(guest).map(Some),
            4 => self.ask(|| Ok(interfaces())),
            _ => {
                return Err(BridgeError::UnknownFunction {
                    library: LIBRARY,
                    number: operation,
                });
            }
        };
        Ok(Some((number, 0)))
    }

    /// Let a thread answer. Returns the question's number, or 0 if it cannot start.
    fn ask(&self, answer: impl FnOnce() -> Answer + Send + 'static) -> u64 {
        let Ok((ready, writer)) = pipe() else {
            return 0;
        };
        let question = Arc::new(Question {
            ready,
            answer: Mutex::default(),
        });
        let asked = Arc::clone(&question);
        let work = move |mut writer: PipeWriter| {
            *lock(&asked.answer) = Some(answer());
            let _ = writer.write_all(&[1]);
        };
        // Signals are for the guest's threads.
        let blocked = block_host_signals();
        let started = thread::Builder::new().spawn(watched(move || work(writer)));
        drop(blocked);
        if started.is_err() {
            return 0;
        }
        let number = self.last.fetch_add(1, Ordering::Relaxed) + 1;
        lock(&self.questions).insert(number, question);
        number
    }

    fn question(&self, guest: &Guest) -> Option<Arc<Question>> {
        lock(&self.questions).get(&guest.x(0)).cloned()
    }

    /// Wait for the answer to question x0. The results are an error of netdb.h or 0, and
    /// the size of the answer.
    fn wait(&self, guest: &Guest) -> Option<(u64, u64)> {
        let failed = Some((EAI_MEMORY as u64, 0));
        let Some(question) = self.question(guest) else {
            return failed;
        };
        let mut fds = [PollFd::new(question.ready.as_raw_fd(), POLLIN)];
        match guest.poll(&mut fds, None) {
            Ok(Polled::Done) => {}
            Ok(Polled::Ended | Polled::Interrupted) => return None,
            Err(_) => return failed,
        }
        match &*lock(&question.answer) {
            Some(Ok(bytes)) => Some((0, bytes.len() as u64)),
            Some(Err(error)) => {
                lock(&self.questions).remove(&guest.x(0));
                Some((*error as u64, 0))
            }
            None => failed,
        }
    }

    /// Copy the answer to question x0 to x1, and forget it. With x1 as NULL, only forget it.
    fn take(&self, guest: &Guest) -> Result<(u64, u64), BridgeError> {
        let question = lock(&self.questions).remove(&guest.x(0));
        let address = guest.x(1);
        if let Some(question) = question
            && let Some(Ok(bytes)) = &*lock(&question.answer)
            && address != 0
            && !guest.write(address, bytes)
        {
            return Err(BridgeError::BadPointer {
                function: "getaddrinfo",
                address,
            });
        }
        Ok((0, 0))
    }

    /// `getaddrinfo`: x0 and x1 are the name and the service, or NULL, and x2 to x5 the
    /// family, type, protocol and flags. The checks are those of `si_addrinfo`.
    fn look_up(&self, guest: &Guest) -> Result<u64, BridgeError> {
        let (name, service) = (text(guest, guest.x(0))?, text(guest, guest.x(1))?);
        let [family, kind, protocol] = [2, 3, 4].map(|x| guest.x(x) as c_int);
        let flags = match guest.x(5) as u32 {
            0 => AI_DEFAULT,
            flags => flags,
        };
        Ok(self.ask(move || {
            let name = name.filter(|name| !name.is_empty());
            let service = service.filter(|service| !service.is_empty());
            if name.is_none() && service.is_none() {
                return Err(EAI_NONAME);
            }
            let family = match u8::try_from(family) {
                Ok(0) => 0,
                Ok(AF_INET) => LINUX_AF_INET,
                Ok(AF_INET6) => LINUX_AF_INET6,
                _ => return Err(EAI_FAMILY),
            };
            // UDP and TCP have numbers 17 and 6, and the two of ICMP 1 and 58.
            let fits = match (kind, protocol) {
                (0 | SOCK_RAW, 0 | 1 | 6 | 17 | 58) => true,
                (SOCK_DGRAM, 0 | 17) | (SOCK_STREAM, 0 | 6) => true,
                _ => false,
            };
            if !fits {
                return Err(EAI_BADHINTS);
            }
            let is_number = |text: &CString| text.to_str().is_ok_and(|t| t.parse::<u16>().is_ok());
            if flags & AI_NUMERICSERV != 0 && service.as_ref().is_some_and(|s| !is_number(s)) {
                return Err(EAI_NONAME);
            }
            let mut flags = host_flags(&AI_FLAGS, flags);
            if family != LINUX_AF_INET6 {
                flags &= !(0x8 | 0x10);
            }
            addresses(
                name.as_deref(),
                service.as_deref(),
                flags,
                family,
                kind,
                protocol,
            )
        }))
    }

    /// `getnameinfo`: x0 is an address of x1 bytes, and x2 has the flags. The answer is the
    /// name and the service, each with a NUL.
    fn name(&self, guest: &Guest) -> Result<u64, BridgeError> {
        let (pointer, flags) = (guest.x(0), guest.x(2) as u32);
        let mut address = vec![0; (guest.x(1) as usize).min(28)];
        if !guest.read(pointer, &mut address) {
            return Err(BridgeError::BadPointer {
                function: "getnameinfo",
                address: pointer,
            });
        }
        Ok(self.ask(move || {
            let (family, size) = match address.get(1) {
                Some(&AF_INET) => (LINUX_AF_INET, 16),
                Some(&AF_INET6) => (LINUX_AF_INET6, 28),
                _ => return Err(EAI_FAMILY),
            };
            if address.len() < size {
                return Err(EAI_FAMILY);
            }
            address[..2].copy_from_slice(&(family as u16).to_ne_bytes());
            // A link-local address can have its interface inside (`si_nameinfo`).
            let is_link_local = size == 28 && address[8] == 0xfe && address[9] & 0xc0 == 0x80;
            if is_link_local && address[10..12] != [0, 0] {
                let index = u16::from_be_bytes([address[10], address[11]]);
                address[10..12].fill(0);
                address[24..28].copy_from_slice(&u32::from(index).to_ne_bytes());
            }
            let (mut name, mut service) = ([0u8; MOST_TEXT], [0u8; MOST_TEXT]);
            // SAFETY: the buffers have the sizes that the call gets.
            let error = unsafe {
                getnameinfo(
                    address.as_ptr().cast(),
                    size as u32,
                    name.as_mut_ptr().cast(),
                    MOST_TEXT as u32,
                    service.as_mut_ptr().cast(),
                    MOST_TEXT as u32,
                    host_flags(&NI_FLAGS, flags),
                )
            };
            if error != 0 {
                return Err(darwin_error(error));
            }
            let mut answer = Vec::new();
            for text in [name, service] {
                let text = CStr::from_bytes_until_nul(&text).unwrap_or_default();
                answer.extend_from_slice(text.to_bytes_with_nul());
            }
            Ok(answer)
        }))
    }
}

/// A text of the guest, or nothing for NULL.
fn text(guest: &Guest, address: u64) -> Result<Option<CString>, BridgeError> {
    if address == 0 {
        return Ok(None);
    }
    let mut text = Vec::new();
    // A longer name than this cannot exist, and the host refuses it.
    while text.len() < MOST_TEXT {
        let mut byte = [0];
        if !guest.read(address.wrapping_add(text.len() as u64), &mut byte) {
            return Err(BridgeError::BadPointer {
                function: "getaddrinfo",
                address,
            });
        }
        if byte[0] == 0 {
            break;
        }
        text.push(byte[0]);
    }
    Ok(CString::new(text).ok())
}

fn host_flags(list: &[(u32, c_int)], flags: u32) -> c_int {
    let set = list.iter().filter(|(darwin, _)| flags & darwin != 0);
    set.fold(0, |all, (_, host)| all | host)
}

/// macOS says that a name is unknown also if only its address, family or service is.
fn darwin_error(error: c_int) -> i32 {
    match error {
        -1 => EAI_BADFLAGS,
        -2 | -5 | -8 | -9 => EAI_NONAME,
        -3 => EAI_AGAIN,
        -6 => EAI_FAMILY,
        -7 => EAI_BADHINTS,
        -10 => EAI_MEMORY,
        _ => EAI_FAIL,
    }
}

/// The answer is a list of `struct found` in `Hosts.c`, after the canonical name with its NUL,
/// which is filled up to a multiple of 4 bytes.
fn addresses(
    name: Option<&CStr>,
    service: Option<&CStr>,
    flags: c_int,
    family: c_int,
    kind: c_int,
    protocol: c_int,
) -> Answer {
    let hints = AddressInfo {
        flags,
        family,
        kind,
        protocol,
        address_length: 0,
        address: ptr::null(),
        canonical_name: ptr::null(),
        next: ptr::null_mut(),
    };
    let mut list = ptr::null_mut();
    let pointer = |text: Option<&CStr>| text.map_or(ptr::null(), CStr::as_ptr);
    // SAFETY: the texts and the hints live until the call ends.
    let error = unsafe { getaddrinfo(pointer(name), pointer(service), &hints, &mut list) };
    if error != 0 {
        return Err(darwin_error(error));
    }
    let mut canonical_name = vec![0];
    let mut found = Vec::new();
    let mut next = list;
    // SAFETY: the list ends with NULL and stays until it is freed.
    while let Some(entry) = unsafe { next.as_ref() } {
        next = entry.next;
        if !entry.canonical_name.is_null() {
            let text = unsafe { CStr::from_ptr(entry.canonical_name) };
            canonical_name = text.to_bytes_with_nul().to_vec();
        }
        // Unless it is asked for more, macOS only has UDP and TCP. Linux adds raw sockets and
        // other protocols that know the service, such as SCTP.
        let is_usual = matches!(
            (entry.kind, entry.protocol),
            (SOCK_DGRAM, 17) | (SOCK_STREAM, 6)
        );
        if protocol == 0 && kind != SOCK_RAW && !is_usual {
            continue;
        }
        // SAFETY: the address belongs to the entry.
        let address = unsafe { socket_address(entry.address) };
        if !address.is_empty() {
            found.push((address, entry.kind, entry.protocol));
        }
    }
    // SAFETY: the list is from getaddrinfo, and nothing points to it any more.
    unsafe { freeaddrinfo(list) };
    // For each address, macOS has UDP before TCP (`si_addrinfo_list`).
    for same in found.chunk_by_mut(|left, right| left.0 == right.0) {
        same.sort_by_key(|(_, kind, _)| *kind != SOCK_DGRAM);
    }
    if found.is_empty() {
        return Err(EAI_NONAME);
    }
    let mut answer = canonical_name;
    answer.resize(answer.len().next_multiple_of(4), 0);
    for (mut address, kind, protocol) in found {
        answer.extend([kind, protocol].map(i32::to_le_bytes).concat());
        address.resize(28, 0);
        answer.extend(address);
    }
    Ok(answer)
}

/// The guest's form of an IPv4 or IPv6 address, or nothing.
///
/// # Safety
///
/// The pointer is NULL or leads to a `struct sockaddr` of the host.
unsafe fn socket_address(address: *const u8) -> Vec<u8> {
    let (family, size) = match unsafe { host_family(address) } {
        LINUX_AF_INET => (AF_INET, 16),
        LINUX_AF_INET6 => (AF_INET6, 28),
        _ => return Vec::new(),
    };
    // SAFETY: an address of the family has this size.
    let mut bytes = unsafe { std::slice::from_raw_parts(address, size) }.to_vec();
    bytes[..2].copy_from_slice(&[size as u8, family]);
    bytes
}

/// # Safety
///
/// As above.
unsafe fn host_family(address: *const u8) -> c_int {
    if address.is_null() {
        return 0;
    }
    // SAFETY: every address starts with its family.
    unsafe { address.cast::<u16>().read_unaligned() }.into()
}

/// All interfaces with their addresses, as `struct found_interface` in `Hosts.c`.
fn interfaces() -> Vec<u8> {
    let mut list = ptr::null_mut();
    // SAFETY: the call writes one pointer.
    if unsafe { getifaddrs(&mut list) } != 0 {
        return Vec::new();
    }
    let mut answer = Vec::new();
    let mut next = list;
    // SAFETY: the list ends with NULL and stays until it is freed.
    while let Some(entry) = unsafe { next.as_ref() } {
        next = entry.next;
        // SAFETY: the fields belong to the entry.
        let (name, mut addresses, counts) = unsafe {
            let name = CStr::from_ptr(entry.name).to_bytes();
            let family = host_family(entry.address);
            let addresses = if family == LINUX_AF_PACKET {
                [link_address(name, entry.address), Vec::new(), Vec::new()]
            } else {
                [entry.address, entry.netmask, entry.destination].map(|a| socket_address(a))
            };
            let has_counts = family == LINUX_AF_PACKET && !entry.data.is_null();
            // The first fields of `struct rtnl_link_stats`: packets, bytes, errors and
            // dropped packets, first received and then sent, multicasts and collisions.
            let counts = has_counts.then(|| entry.data.cast::<[u32; 10]>().read());
            (name, addresses, counts.unwrap_or_default())
        };
        if addresses[0].is_empty() {
            continue;
        }
        let mut flags = entry.flags & SAME_IFF;
        if entry.flags & LINUX_IFF_MULTICAST != 0 {
            flags |= IFF_MULTICAST;
        }
        let mut name = name.to_vec();
        name.resize(16, 0);
        answer.extend(name);
        answer.extend(flags.to_le_bytes());
        answer.extend(counts.map(u32::to_le_bytes).concat());
        for address in &mut addresses {
            address.resize(36, 0);
            answer.extend_from_slice(address);
        }
    }
    // SAFETY: the list is from getifaddrs, and nothing points to it any more.
    unsafe { freeifaddrs(list) };
    answer
}

/// `struct sockaddr_dl`, from the host's `struct sockaddr_ll`: a family, a protocol, an index
/// with 4 bytes, a type, a packet type, and a length before the address.
///
/// # Safety
///
/// The address is a `struct sockaddr_ll`.
unsafe fn link_address(name: &[u8], address: *const u8) -> Vec<u8> {
    let bytes = unsafe { std::slice::from_raw_parts(address, 20) };
    let index = u16::from_ne_bytes([bytes[4], bytes[5]]);
    let kind = match u16::from_ne_bytes([bytes[8], bytes[9]]) {
        LINUX_ARPHRD_ETHER => 0x6,     // IFT_ETHER
        LINUX_ARPHRD_LOOPBACK => 0x18, // IFT_LOOP
        _ => 0x1,                      // IFT_OTHER
    };
    // macOS has no address for the loopback, and Linux has zeros.
    let hardware = match kind {
        0x6 => &bytes[12..18],
        _ => &[],
    };
    let mut link = vec![0, AF_LINK];
    link.extend(index.to_le_bytes());
    link.extend([kind, name.len() as u8, hardware.len() as u8, 0]);
    link.extend(name);
    link.extend(hardware);
    link.resize(link.len().max(20), 0);
    link[0] = link.len() as u8;
    link
}
