//! Extended attributes: named pieces of data that belong to a file, such as
//! the Finder's tags. The rules come from xnu `bsd/vfs/vfs_syscalls.c`,
//! `bsd/vfs/vfs_xattr.c` and `bsd/sys/xattr.h`.
//!
//! Linux lets programs name attributes only in its `user.` space, so a Mac
//! attribute `a` is `user.a` there. Samba and netatalk do the same. Other Linux
//! attributes are not shown.

use std::ffi::{CString, c_char, c_int, c_void};
use std::io;
use std::os::fd::RawFd;

use super::file_calls::{read_guest, write_guest};
use super::{EINVAL, ENAMETOOLONG, map_io_error, read_guest_path};
use crate::machine::Guest;

pub const DARWIN_GETXATTR: u64 = 234;
pub const DARWIN_FGETXATTR: u64 = 235;
pub const DARWIN_SETXATTR: u64 = 236;
pub const DARWIN_FSETXATTR: u64 = 237;
pub const DARWIN_REMOVEXATTR: u64 = 238;
pub const DARWIN_FREMOVEXATTR: u64 = 239;
pub const DARWIN_LISTXATTR: u64 = 240;
pub const DARWIN_FLISTXATTR: u64 = 241;

const ERANGE: i32 = 34;
const E2BIG: i32 = 7;
const ENOATTR: i32 = 93;
const LINUX_ENODATA: i32 = 61;

const XATTR_NOFOLLOW: u32 = 0x1;
const XATTR_CREATE: u32 = 0x2;
const XATTR_REPLACE: u32 = 0x4;
const XATTR_SHOWCOMPRESSION: u32 = 0x20;
const LINUX_XATTR_CREATE: c_int = 1;
const LINUX_XATTR_REPLACE: c_int = 2;
const XATTR_MAXNAMELEN: usize = 127;
/// Linux allows no larger value or list.
const LINUX_XATTR_SIZE_MAX: usize = 65536;
const PREFIX: &[u8] = b"user.";

/// The file that a call is about.
pub enum File {
    Path(CString),
    Descriptor(RawFd),
}

/// `number` is the call for a path, also if `file` is a descriptor.
pub fn call(cpu: &Guest, number: u64, file: &File) -> Result<u64, i32> {
    let options = match number {
        DARWIN_LISTXATTR => cpu.x(3),
        DARWIN_REMOVEXATTR => cpu.x(2),
        _ => cpu.x(5),
    } as u32;
    // xnu refuses some of the others too. The rest would limit where a path
    // may lead, which is not checked here.
    let mut allowed = XATTR_CREATE | XATTR_REPLACE | XATTR_SHOWCOMPRESSION;
    if matches!(file, File::Path(_)) {
        allowed |= XATTR_NOFOLLOW;
    }
    if options & !allowed != 0 {
        return Err(EINVAL);
    }
    let follow = options & XATTR_NOFOLLOW == 0;
    if number == DARWIN_LISTXATTR {
        return list(cpu, file, follow);
    }
    let name = attribute_name(cpu)?;
    // Only the resource fork has positions.
    if matches!(number, DARWIN_GETXATTR | DARWIN_SETXATTR) && cpu.x(4) as u32 != 0 {
        return Err(EINVAL);
    }
    match number {
        DARWIN_GETXATTR => get(cpu, file, &name, follow),
        DARWIN_SETXATTR => set(cpu, file, &name, options),
        _ => {
            // SAFETY: the texts end with a zero.
            let result = unsafe {
                match file {
                    File::Path(path) if follow => removexattr(path.as_ptr(), name.as_ptr()),
                    File::Path(path) => lremovexattr(path.as_ptr(), name.as_ptr()),
                    File::Descriptor(fd) => fremovexattr(*fd, name.as_ptr()),
                }
            };
            host_size(result as isize).map(|_| 0)
        }
    }
}

fn attribute_name(cpu: &Guest) -> Result<CString, i32> {
    let name = read_guest_path(cpu, cpu.x(1))?;
    if name.is_empty() {
        return Err(EINVAL);
    }
    if name.len() > XATTR_MAXNAMELEN {
        return Err(ENAMETOOLONG);
    }
    CString::new([PREFIX, &name].concat()).map_err(|_| EINVAL)
}

fn get(cpu: &Guest, file: &File, name: &CString, follow: bool) -> Result<u64, i32> {
    let mut value = vec![0u8; LINUX_XATTR_SIZE_MAX];
    let (to, room) = (value.as_mut_ptr().cast(), value.len());
    // SAFETY: the texts end with a zero, and `value` has `room` bytes.
    let size = host_size(unsafe {
        match file {
            File::Path(path) if follow => getxattr(path.as_ptr(), name.as_ptr(), to, room),
            File::Path(path) => lgetxattr(path.as_ptr(), name.as_ptr(), to, room),
            File::Descriptor(fd) => fgetxattr(*fd, name.as_ptr(), to, room),
        }
    })?;
    // These sizes only ask for the size of the value.
    let asks = match cpu.x(3) {
        0 => matches!(file, File::Descriptor(_)),
        size => size == u64::MAX || size == u64::from(u32::MAX),
    };
    let address = if asks { 0 } else { cpu.x(2) };
    give(cpu, address, cpu.x(3), &value[..size])
}

fn set(cpu: &Guest, file: &File, name: &CString, options: u32) -> Result<u64, i32> {
    let flags = match options & (XATTR_CREATE | XATTR_REPLACE) {
        0 => 0,
        XATTR_CREATE => LINUX_XATTR_CREATE,
        XATTR_REPLACE => LINUX_XATTR_REPLACE,
        _ => return Err(EINVAL),
    };
    let size = usize::try_from(cpu.x(3)).map_err(|_| E2BIG)?;
    if size != 0 && cpu.x(2) == 0 {
        return Err(EINVAL);
    }
    if size > LINUX_XATTR_SIZE_MAX {
        return Err(E2BIG);
    }
    let mut value = vec![0u8; size];
    read_guest(cpu, cpu.x(2), &mut value)?;
    let from = value.as_ptr().cast();
    // SAFETY: the texts end with a zero, and `value` has `size` bytes.
    let result = unsafe {
        match file {
            File::Path(path) if options & XATTR_NOFOLLOW == 0 => {
                setxattr(path.as_ptr(), name.as_ptr(), from, size, flags)
            }
            File::Path(path) => lsetxattr(path.as_ptr(), name.as_ptr(), from, size, flags),
            File::Descriptor(fd) => fsetxattr(*fd, name.as_ptr(), from, size, flags),
        }
    };
    host_size(result as isize).map(|_| 0)
}

fn list(cpu: &Guest, file: &File, follow: bool) -> Result<u64, i32> {
    let mut names = vec![0u8; LINUX_XATTR_SIZE_MAX];
    let (to, room) = (names.as_mut_ptr().cast(), names.len());
    // SAFETY: the path ends with a zero, and `names` has `room` bytes.
    let size = host_size(unsafe {
        match file {
            File::Path(path) if follow => listxattr(path.as_ptr(), to, room),
            File::Path(path) => llistxattr(path.as_ptr(), to, room),
            File::Descriptor(fd) => flistxattr(*fd, to, room),
        }
    })?;
    let address = if cpu.x(2) == 0 { 0 } else { cpu.x(1) };
    give(cpu, address, cpu.x(2), &mac_names(&names[..size]))
}

/// The names of the `user.` space without that prefix. Each ends with a zero.
fn mac_names(names: &[u8]) -> Vec<u8> {
    names
        .split_inclusive(|byte| *byte == 0)
        .filter_map(|name| name.strip_prefix(PREFIX))
        .collect::<Vec<_>>()
        .concat()
}

/// Copy data out, or only tell its size if there is no buffer.
fn give(cpu: &Guest, address: u64, room: u64, data: &[u8]) -> Result<u64, i32> {
    if address != 0 {
        if (data.len() as u64) > room {
            return Err(ERANGE);
        }
        write_guest(cpu, address, data)?;
    }
    Ok(data.len() as u64)
}

fn host_size(result: isize) -> Result<usize, i32> {
    usize::try_from(result).map_err(|_| {
        let error = io::Error::last_os_error();
        match error.raw_os_error() {
            Some(LINUX_ENODATA) => ENOATTR,
            _ => map_io_error(error),
        }
    })
}

unsafe extern "C" {
    fn getxattr(path: *const c_char, name: *const c_char, to: *mut c_void, size: usize) -> isize;
    fn lgetxattr(path: *const c_char, name: *const c_char, to: *mut c_void, size: usize) -> isize;
    fn fgetxattr(fd: c_int, name: *const c_char, to: *mut c_void, size: usize) -> isize;
    fn setxattr(
        path: *const c_char,
        name: *const c_char,
        from: *const c_void,
        size: usize,
        flags: c_int,
    ) -> c_int;
    fn lsetxattr(
        path: *const c_char,
        name: *const c_char,
        from: *const c_void,
        size: usize,
        flags: c_int,
    ) -> c_int;
    fn fsetxattr(
        fd: c_int,
        name: *const c_char,
        from: *const c_void,
        size: usize,
        flags: c_int,
    ) -> c_int;
    fn removexattr(path: *const c_char, name: *const c_char) -> c_int;
    fn lremovexattr(path: *const c_char, name: *const c_char) -> c_int;
    fn fremovexattr(fd: c_int, name: *const c_char) -> c_int;
    fn listxattr(path: *const c_char, to: *mut c_char, size: usize) -> isize;
    fn llistxattr(path: *const c_char, to: *mut c_char, size: usize) -> isize;
    fn flistxattr(fd: c_int, to: *mut c_char, size: usize) -> isize;
}

#[cfg(test)]
mod tests {
    use super::mac_names;

    #[test]
    fn shows_only_attributes_that_programs_can_name() {
        let names = b"security.selinux\0user.com.apple.quarantine\0user.a\0trusted.b\0";
        assert_eq!(mac_names(names), b"com.apple.quarantine\0a\0");
        assert_eq!(mac_names(b""), b"");
    }
}
