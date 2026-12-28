//! System calls about the process, its limits, and the computer: identity,
//! `sysctl`, resource limits and use.

use std::ffi::{c_int, c_void};
use std::fs;
use std::io;
use std::thread;

use super::file_calls::{read_guest, write_guest};
use super::{EINVAL, ENOENT, ENOMEM, EPERM, MAXFILESPERPROC, SyscallTable, map_io_error};
use crate::frost_cpu::has_feature;
use crate::machine::Guest;

pub const DARWIN_GETPID: u64 = 20;
pub const DARWIN_GETUID: u64 = 24;
pub const DARWIN_GETEUID: u64 = 25;
pub const DARWIN_GETPPID: u64 = 39;
pub const DARWIN_GETEGID: u64 = 43;
pub const DARWIN_GETGID: u64 = 47;
pub const DARWIN_SETPRIORITY: u64 = 96;
pub const DARWIN_GETPRIORITY: u64 = 100;
pub const DARWIN_GETRUSAGE: u64 = 117;
pub const DARWIN_GETRLIMIT: u64 = 194;
pub const DARWIN_SETRLIMIT: u64 = 195;
pub const DARWIN_SYSCTL: u64 = 202;
pub const DARWIN_SYSCTLBYNAME: u64 = 274;
pub const DARWIN_ISSETUGID: u64 = 327;
pub const DARWIN_GETENTROPY: u64 = 500;

// xnu bsd/sys/resource.h.
const RLIM_INFINITY: u64 = i64::MAX as u64;
const RLIMIT_POSIX_FLAG: u32 = 0x1000;
const RLIMIT_NOFILE: usize = 8;
const RLIMIT_CORE: usize = 4;
/// Linux's number for each Darwin limit: CPU, FSIZE, DATA, STACK, CORE, AS,
/// MEMLOCK, NPROC, NOFILE.
const LINUX_LIMITS: [c_int; 9] = [0, 1, 2, 3, 4, 9, 8, 6, 7];
const LARGEST_WHO: u32 = 2; // PRIO_USER. Larger ones are macOS's own.
const GETENTROPY_MAX: u64 = 256;

// xnu bsd/sys/sysctl.h.
const CTL_KERN: i32 = 1;
const KERN_PROC: i32 = 14;
const KERN_PROC_ALL: i32 = 0;
const KERN_PROC_PID: i32 = 1;
const KERN_PROC_PGRP: i32 = 2;
const KERN_PROC_UID: i32 = 5;
const KERN_PROC_RUID: i32 = 6;
const KINFO_PROC_SIZE: usize = 648;
const CTL_VM: i32 = 2;
const CTL_HW: i32 = 6;
const CTL_MAXNAME: u32 = 12;

/// A macOS 14.0 on an M1, whose instructions FrostJIT has almost all of.
const DARWIN_RELEASE: &str = "23.0.0";
const MACOS_BUILD: &str = "23A344";
const MACOS_VERSION: &str = "14.0";

enum Value {
    Int(i32),
    Long(u64),
    Text(String),
    Bytes(Vec<u8>),
    Processes(Vec<u8>),
}

/// xnu proc_limitgetcur_nofile: MIN(RLIMIT_NOFILE soft limit, maxfilesperproc).
pub(super) fn guest_nofile_limit() -> u64 {
    let mut limits = [u64::MAX; 2];
    // SAFETY: the host's struct rlimit is two 64-bit numbers.
    unsafe { getrlimit(LINUX_LIMITS[RLIMIT_NOFILE], limits.as_mut_ptr()) };
    limits[0].min(MAXFILESPERPROC)
}

impl SyscallTable {
    pub(super) fn system_call(&mut self, cpu: &Guest, number: u64) -> Option<Result<u64, i32>> {
        // SAFETY: the calls about the identity take nothing and cannot fail.
        Some(match number {
            DARWIN_GETPID => Ok(std::process::id().into()),
            DARWIN_GETPPID => Ok(std::os::unix::process::parent_id().into()),
            DARWIN_GETUID => Ok(unsafe { getuid() }.into()),
            DARWIN_GETEUID => Ok(unsafe { geteuid() }.into()),
            DARWIN_GETGID => Ok(unsafe { getgid() }.into()),
            DARWIN_GETEGID => Ok(unsafe { getegid() }.into()),
            DARWIN_ISSETUGID => Ok(0),
            DARWIN_GETPRIORITY => get_priority(cpu),
            DARWIN_SETPRIORITY => set_priority(cpu),
            DARWIN_GETRUSAGE => resource_use(cpu),
            DARWIN_GETRLIMIT => self.get_limit(cpu),
            DARWIN_SETRLIMIT => self.set_limit(cpu),
            DARWIN_SYSCTL => sysctl(cpu, &self.command),
            DARWIN_SYSCTLBYNAME => sysctl_by_name(cpu),
            DARWIN_GETENTROPY => entropy(cpu),
            _ => return None,
        })
    }

    fn limits(&self, index: usize) -> Result<[u64; 2], i32> {
        let mut limits = [0u64; 2];
        // SAFETY: the host's struct rlimit is two 64-bit numbers.
        if unsafe { getrlimit(LINUX_LIMITS[index], limits.as_mut_ptr()) } != 0 {
            return Err(map_io_error(io::Error::last_os_error()));
        }
        if index == RLIMIT_NOFILE {
            limits[0] = self.nofile_limit;
        }
        Ok(limits.map(|limit| limit.min(RLIM_INFINITY)))
    }

    fn get_limit(&self, cpu: &Guest) -> Result<u64, i32> {
        let limits = self.limits(limit_index(cpu)?)?;
        write_guest(cpu, cpu.x(1), &words(&limits))
    }

    fn set_limit(&mut self, cpu: &Guest) -> Result<u64, i32> {
        let index = limit_index(cpu)?;
        let mut bytes = [0u8; 16];
        read_guest(cpu, cpu.x(1), &mut bytes)?;
        let soft = u64::from_le_bytes(bytes[..8].try_into().expect("8 bytes"));
        let hard = u64::from_le_bytes(bytes[8..].try_into().expect("8 bytes"));
        let [_, highest] = self.limits(index)?;
        if soft > hard {
            return Err(EINVAL);
        }
        if hard > highest {
            return Err(EPERM);
        }
        // Limits on memory would also hit FrostJIT, so those are only checked.
        match index {
            RLIMIT_NOFILE => {
                self.nofile_limit = soft.min(MAXFILESPERPROC);
                // The host has files of its own open, so never lower its limit.
                let mut host = [0u64; 2];
                // SAFETY: as in `limits`.
                unsafe {
                    getrlimit(LINUX_LIMITS[index], host.as_mut_ptr());
                    host[0] = host[0].max(self.nofile_limit + 64).min(host[1]);
                    setrlimit(LINUX_LIMITS[index], host.as_ptr());
                }
            }
            0 | 1 | RLIMIT_CORE => {
                let host = [soft, hard].map(|limit| match limit {
                    RLIM_INFINITY => u64::MAX,
                    limit => limit,
                });
                // SAFETY: as in `limits`.
                if unsafe { setrlimit(LINUX_LIMITS[index], host.as_ptr()) } != 0 {
                    return Err(map_io_error(io::Error::last_os_error()));
                }
            }
            _ => {}
        }
        Ok(0)
    }
}

fn limit_index(cpu: &Guest) -> Result<usize, i32> {
    let index = (cpu.x(0) as u32 & !RLIMIT_POSIX_FLAG) as usize;
    (index < LINUX_LIMITS.len()).then_some(index).ok_or(EINVAL)
}

fn get_priority(cpu: &Guest) -> Result<u64, i32> {
    if cpu.x(0) as u32 > LARGEST_WHO {
        return Ok(0);
    }
    // SAFETY: the error number tells a failure from the priority -1.
    unsafe {
        *__errno_location() = 0;
        let priority = getpriority(cpu.x(0) as u32, cpu.x(1) as u32);
        match *__errno_location() {
            0 => Ok(i64::from(priority) as u64),
            _ => Err(map_io_error(io::Error::last_os_error())),
        }
    }
}

fn set_priority(cpu: &Guest) -> Result<u64, i32> {
    if cpu.x(0) as u32 > LARGEST_WHO {
        return Ok(0);
    }
    // SAFETY: the call takes numbers.
    match unsafe { setpriority(cpu.x(0) as u32, cpu.x(1) as u32, cpu.x(2) as c_int) } {
        0 => Ok(0),
        _ => Err(map_io_error(io::Error::last_os_error())),
    }
}

/// `struct rusage` has the same fields on both systems. macOS counts memory in
/// bytes.
fn resource_use(cpu: &Guest) -> Result<u64, i32> {
    let mut usage = [0u64; 18];
    // SAFETY: the host's struct rusage is 18 64-bit numbers.
    if unsafe { getrusage(cpu.x(0) as c_int, usage.as_mut_ptr()) } != 0 {
        return Err(map_io_error(io::Error::last_os_error()));
    }
    write_guest(cpu, cpu.x(1), &encode_usage(usage))
}

/// The host's struct rusage as the guest's. macOS counts the memory in bytes.
pub(super) fn encode_usage(mut usage: [u64; 18]) -> Vec<u8> {
    const MAXRSS: usize = 4;
    usage[MAXRSS] *= 1024;
    words(&usage)
}

fn entropy(cpu: &Guest) -> Result<u64, i32> {
    let size = cpu.x(1);
    if size > GETENTROPY_MAX {
        return Err(EINVAL);
    }
    let mut bytes = vec![0u8; size as usize];
    // SAFETY: the buffer has that size. Never give the guest a partial
    // result or report the zeroed buffer as random data on host failure.
    let received = unsafe { getrandom(bytes.as_mut_ptr().cast(), bytes.len(), 0) };
    if received < 0 {
        return Err(map_io_error(io::Error::last_os_error()));
    }
    if received as usize != bytes.len() {
        return Err(super::EIO);
    }
    write_guest(cpu, cpu.x(0), &bytes)
}

/// `sysctl(name, count, old, old_size, new, new_size)`.
fn sysctl(cpu: &Guest, command: &[u8; 16]) -> Result<u64, i32> {
    let count = cpu.x(1) as u32;
    if !(2..=CTL_MAXNAME).contains(&count) {
        return Err(EINVAL);
    }
    let mut bytes = vec![0u8; count as usize * 4];
    read_guest(cpu, cpu.x(0), &mut bytes)?;
    let name: Vec<i32> = bytes
        .chunks_exact(4)
        .map(|part| i32::from_le_bytes(part.try_into().expect("4 bytes")))
        .collect();
    let value = match name.as_slice() {
        [CTL_KERN, 1] => lookup("kern.ostype"),
        [CTL_KERN, 2] => lookup("kern.osrelease"),
        [CTL_KERN, 4] => lookup("kern.version"),
        [CTL_KERN, 6] => lookup("kern.maxproc"),
        [CTL_KERN, 7] => lookup("kern.maxfiles"),
        [CTL_KERN, 8] => lookup("kern.argmax"),
        [CTL_KERN, 10] => lookup("kern.hostname"),
        [CTL_KERN, KERN_PROC, query @ ..] => Some(process_info(query, command)?),
        [CTL_KERN, 65] => lookup("kern.osversion"),
        [CTL_VM, 2] => lookup("vm.loadavg"),
        [CTL_HW, 1] => lookup("hw.machine"),
        [CTL_HW, 2] => lookup("hw.model"),
        [CTL_HW, 3] => lookup("hw.ncpu"),
        [CTL_HW, 4] => lookup("hw.byteorder"),
        // An int, which cannot hold the memory of a modern computer.
        [CTL_HW, 5] => Some(Value::Int(memory_size().min(i32::MAX as u64) as i32)),
        [CTL_HW, 7] => Some(Value::Int(super::PAGE_SIZE as i32)),
        [CTL_HW, 24] => lookup("hw.memsize"),
        [CTL_HW, 25] => lookup("hw.activecpu"),
        _ => None,
    };
    return_value(cpu, value.ok_or(ENOENT)?)
}

/// xnu bsd/kern/kern_sysctl.c, fill_user64_proc. Only the running guest
/// is visible. Leave accounting, pointers and unsupported flags at zero.
fn process_info(query: &[i32], command: &[u8; 16]) -> Result<Value, i32> {
    let pid = std::process::id();
    // SAFETY: these host calls take no arguments and cannot fail.
    let (group, uid, euid, gid, egid) =
        unsafe { (getpgrp(), getuid(), geteuid(), getgid(), getegid()) };
    let matches = match *query {
        [KERN_PROC_ALL] | [KERN_PROC_ALL, _] => true,
        [KERN_PROC_PID, id] => id as u32 == pid,
        [KERN_PROC_PGRP, id] => id == group,
        [KERN_PROC_UID, id] => id as u32 == euid,
        [KERN_PROC_RUID, id] => id as u32 == uid,
        [
            KERN_PROC_ALL | KERN_PROC_PID | KERN_PROC_PGRP | KERN_PROC_UID | KERN_PROC_RUID,
            ..,
        ] => {
            return Err(EINVAL);
        }
        _ => return Err(ENOENT),
    };
    if !matches {
        return Ok(Value::Processes(Vec::new()));
    }

    let mut info = vec![0; KINFO_PROC_SIZE];
    info[32..36].copy_from_slice(&0x4004u32.to_le_bytes()); // P_EXEC | P_LP64
    info[36] = 2; // SRUN
    info[40..44].copy_from_slice(&pid.to_le_bytes());
    info[243..259].copy_from_slice(command); // p_comm, followed by NUL

    // eproc begins at 296. Match the identity calls above.
    info[392..396].copy_from_slice(&uid.to_le_bytes());
    info[400..404].copy_from_slice(&gid.to_le_bytes());
    info[420..424].copy_from_slice(&euid.to_le_bytes());
    info[424..426].copy_from_slice(&1u16.to_le_bytes());
    info[428..432].copy_from_slice(&egid.to_le_bytes());
    info[564..568].copy_from_slice(&group.to_le_bytes());
    info[560..564].copy_from_slice(&std::os::unix::process::parent_id().to_le_bytes());
    info[572..576].copy_from_slice(&(-1i32).to_le_bytes()); // NODEV
    Ok(Value::Processes(info))
}

/// `sysctlbyname(name, name_size, old, old_size, new, new_size)`.
fn sysctl_by_name(cpu: &Guest) -> Result<u64, i32> {
    let size = cpu.x(1);
    if size == 0 || size > super::PATH_MAX as u64 {
        return Err(EINVAL);
    }
    let mut name = vec![0u8; size as usize];
    read_guest(cpu, cpu.x(0), &mut name)?;
    let name = String::from_utf8(name).map_err(|_| ENOENT)?;
    return_value(cpu, lookup(name.trim_end_matches('\0')).ok_or(ENOENT)?)
}

/// Names that are not here give ENOENT, which programs take as "this computer
/// does not have it".
fn lookup(name: &str) -> Option<Value> {
    let text = |text: &str| Value::Text(text.to_owned());
    Some(match name {
        "kern.ostype" => text("Darwin"),
        "kern.osrelease" => text(DARWIN_RELEASE),
        "kern.osversion" => text(MACOS_BUILD),
        "kern.osproductversion" => text(MACOS_VERSION),
        "kern.version" => Value::Text(format!("Darwin Kernel Version {DARWIN_RELEASE}")),
        "kern.hostname" => Value::Text(
            fs::read_to_string("/proc/sys/kernel/hostname")
                .map_or_else(|_| "localhost".to_owned(), |name| name.trim().to_owned()),
        ),
        "kern.argmax" => Value::Int(1024 * 1024),
        "kern.maxproc" => Value::Int(4000),
        "kern.maxfiles" => Value::Int(122_880),
        "kern.maxfilesperproc" => Value::Int(MAXFILESPERPROC as i32),
        "vm.loadavg" => Value::Bytes(load_averages()?),
        "hw.machine" => text("arm64"),
        "hw.model" => text("MacBookAir10,1"),
        "hw.byteorder" => Value::Int(1234),
        // Apple's cores run one thread each, so all of these are the same.
        "hw.ncpu" | "hw.activecpu" | "hw.logicalcpu" | "hw.logicalcpu_max" | "hw.physicalcpu"
        | "hw.physicalcpu_max" => Value::Int(
            thread::available_parallelism().map_or(1, |count| count.get().min(1024) as i32),
        ),
        "hw.packages" => Value::Int(1),
        "hw.memsize" => Value::Long(memory_size()),
        "hw.pagesize" | "hw.pagesize32" => Value::Long(super::PAGE_SIZE),
        "hw.cachelinesize" => Value::Long(128),
        // The guest's counter runs in nanoseconds.
        "hw.tbfrequency" => Value::Long(1_000_000_000),
        "hw.cputype" => Value::Int(0x0100_000c),
        "hw.cpusubtype" => Value::Int(2),
        "hw.cpu64bit_capable"
        | "hw.optional.arm64"
        | "hw.optional.floatingpoint"
        | "hw.optional.neon"
        | "hw.optional.AdvSIMD"
        | "hw.optional.arm.AdvSIMD" => Value::Int(1),
        "machdep.cpu.brand_string" => text("Apple M1"),
        _ => {
            // Some features have an older name too (LEGACY_ARM_SYSCTL).
            let feature = match name.strip_prefix("hw.optional.")? {
                "neon_fp16" => "FP16",
                "armv8_crc32" => "CRC32",
                "armv8_1_atomics" => "LSE",
                "armv8_2_fhm" => "FHM",
                "armv8_2_sha512" => "SHA512",
                "armv8_2_sha3" => "SHA3",
                "armv8_3_compnum" => "FCMA",
                name => name.strip_prefix("arm.FEAT_")?,
            };
            Value::Int(has_feature(feature)?.into())
        }
    })
}

/// xnu's struct loadavg: three numbers with a common scale.
fn load_averages() -> Option<Vec<u8>> {
    const SCALE: u64 = 2048;
    let text = fs::read_to_string("/proc/loadavg").ok()?;
    let mut bytes = Vec::with_capacity(24);
    for average in text.split(' ').take(3) {
        let average: f64 = average.parse().ok()?;
        bytes.extend(((average * SCALE as f64) as u32).to_le_bytes());
    }
    bytes.extend([0; 4]);
    bytes.extend(SCALE.to_le_bytes());
    Some(bytes)
}

fn memory_size() -> u64 {
    // SAFETY: sysconf takes numbers.
    let (pages, size) = unsafe { (sysconf(LINUX_SC_PHYS_PAGES), sysconf(LINUX_SC_PAGESIZE)) };
    (pages.max(0) as u64) * (size.max(0) as u64)
}

/// Copy a value out as xnu's `userland_sysctl` does. Nothing can be set.
fn return_value(cpu: &Guest, value: Value) -> Result<u64, i32> {
    let (old, old_size, new) = (cpu.x(2), cpu.x(3), cpu.x(4));
    if new != 0 {
        return Err(EPERM);
    }
    let mut room = [0u8; 8];
    if old_size != 0 {
        read_guest(cpu, old_size, &mut room)?;
    }
    let room = u64::from_le_bytes(room);
    let processes = matches!(value, Value::Processes(_));
    let bytes = match value {
        // A program may ask for a small number with a 64-bit variable.
        Value::Int(value) if old != 0 && room == 8 => i64::from(value).to_le_bytes().to_vec(),
        Value::Int(value) => value.to_le_bytes().to_vec(),
        Value::Long(value) => value.to_le_bytes().to_vec(),
        Value::Text(text) => [text.as_bytes(), b"\0"].concat(),
        Value::Bytes(bytes) | Value::Processes(bytes) => bytes,
    };
    let copied = if old == 0 {
        // sysctl_prochandle adds KERN_PROCSLOP to size probes and
        // sysdoproc_callback copies only complete records.
        bytes.len() + if processes { 5 * KINFO_PROC_SIZE } else { 0 }
    } else {
        let mut size = bytes.len().min(room as usize);
        if processes {
            size -= size % KINFO_PROC_SIZE;
        }
        write_guest(cpu, old, &bytes[..size])?;
        size
    };
    if old_size != 0 {
        write_guest(cpu, old_size, &(copied as u64).to_le_bytes())?;
    }
    if copied < bytes.len() {
        return Err(ENOMEM);
    }
    Ok(0)
}

fn words(values: &[u64]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

const LINUX_SC_PAGESIZE: c_int = 30;
const LINUX_SC_PHYS_PAGES: c_int = 85;

unsafe extern "C" {
    fn getpgrp() -> i32;
    fn getuid() -> u32;
    fn geteuid() -> u32;
    fn getgid() -> u32;
    fn getegid() -> u32;
    fn getpriority(which: u32, who: u32) -> c_int;
    fn setpriority(which: u32, who: u32, priority: c_int) -> c_int;
    fn getrusage(who: c_int, usage: *mut u64) -> c_int;
    fn getrlimit(resource: c_int, limits: *mut u64) -> c_int;
    fn setrlimit(resource: c_int, limits: *const u64) -> c_int;
    fn getrandom(buffer: *mut c_void, size: usize, flags: u32) -> isize;
    fn sysconf(name: c_int) -> i64;
    fn __errno_location() -> *mut c_int;
}
