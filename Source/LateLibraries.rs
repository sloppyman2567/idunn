//! `dlopen` and `dlsym`: libraries that a program loads while it runs.
//!
//! The guest's half is Source/Libraries/LibSystem/Images.c, which traps with a number in
//! x16. Which image a name or handle means follows dyld's DyldAPIs.cpp. The
//! host loads and maps the images and writes a block of memory with their start
//! functions and new tables of all images. The guest does the rest: it tells
//! libobjc and calls the start functions.
//!
//! Old tables stay as they are, because other threads may be reading them.
//! Nothing is ever unloaded.

use std::os::unix::ffi::OsStrExt;

use crate::frost_cpu::{Cpu, prot};
use crate::loader::{
    Image, LATE_IMAGES, LATE_IMAGES_END, LoadError, Loader, Opened, Scope, Start,
    ThreadLocalTemplate,
};
use crate::machine::Guest;
use crate::missing::{MissingSymbols, Part};
use crate::runner::map_image;
use crate::syscalls::{MappingKind, SyscallTable, read_text};

pub const SVC_IMMEDIATE: u16 = 0x53;
const OPEN: u64 = 0;
const SYMBOL: u64 = 1;
const PREFLIGHT: u64 = 2;

const RTLD_LOCAL: u64 = 0x4;
const RTLD_NOLOAD: u64 = 0x10;
const RTLD_FIRST: u64 = 0x100;
const RTLD_NEXT: u64 = -1i64 as u64;
const RTLD_DEFAULT: u64 = -2i64 as u64;
const RTLD_SELF: u64 = -3i64 as u64;
const RTLD_MAIN_ONLY: u64 = -5i64 as u64;
/// A handle is the address of the image's header, with this for RTLD_FIRST.
const ONLY_THIS_IMAGE: u64 = 1;

const PAGE_SIZE: u64 = 16384;
const MAX_NAME_SIZE: usize = 4096;

/// What libSystem knows about the images: `struct image` in Images.c and
/// `struct template` in Thread.c.
#[derive(Default)]
pub struct Tables {
    /// The header and the name.
    images: Vec<[u64; 2]>,
    templates: Vec<[u64; 3]>,
}

/// Where a block has its tables.
pub struct TableAddresses {
    pub images: u64,
    pub templates: u64,
}

impl Tables {
    /// Add images and append the tables of all of them to `block`, which goes to
    /// `address`. A program without a path is named `program`.
    pub fn extend(
        &mut self,
        block: &mut Vec<u8>,
        address: u64,
        images: &[Image],
        templates: &[ThreadLocalTemplate],
        program: &[u8],
    ) -> TableAddresses {
        block.resize(block.len().next_multiple_of(8), 0);
        for image in images {
            let name = address + block.len() as u64;
            match &image.path {
                Some(path) => block.extend(path.as_os_str().as_bytes()),
                None => block.extend(program),
            }
            block.push(0);
            self.images.push([image.header_address(), name]);
        }
        let parts = templates.iter().map(|t| [t.address, t.size, t.offset]);
        self.templates.extend(parts);
        block.resize(block.len().next_multiple_of(8), 0);
        TableAddresses {
            images: append(block, address, self.images.as_flattened()),
            templates: append(block, address, self.templates.as_flattened()),
        }
    }
}

/// Append words to a block and return their address.
fn append(block: &mut Vec<u8>, address: u64, words: &[u64]) -> u64 {
    let start = address + block.len() as u64;
    block.extend(words.iter().flat_map(|word| word.to_le_bytes()));
    start
}

pub struct Libraries<'a> {
    pub loader: Loader<'a>,
    pub tables: Tables,
}

/// The results of a trap. An error is also written to the guest.
pub struct Reply {
    pub x0: u64,
    pub x1: u64,
    /// What could not be found.
    pub missing: Option<String>,
}

impl Libraries<'_> {
    /// `None` for an unknown number.
    pub fn call(
        &mut self,
        guest: &Guest,
        syscalls: &mut SyscallTable,
        number: u64,
    ) -> Option<Reply> {
        let (result, error_register) = match number {
            OPEN => (self.open(guest, syscalls), 4),
            SYMBOL => (self.symbol(guest), 3),
            PREFLIGHT => (self.preflight(guest), 4),
            _ => return None,
        };
        Some(result.unwrap_or_else(|(text, missing)| {
            let (buffer, room) = (guest.x(error_register), guest.x(error_register + 1));
            let mut text = text.into_bytes();
            text.truncate((room as usize).saturating_sub(1));
            text.push(0);
            if room > 0 {
                guest.write(buffer, &text);
            }
            Reply {
                x0: 0,
                x1: 0,
                missing,
            }
        }))
    }

    /// `open(path, mode, caller, struct loaded *, error, error size)`. Returns a
    /// handle, and whether the structure was filled because there are new images.
    fn open(&mut self, guest: &Guest, syscalls: &mut SyscallTable) -> Result<Reply, Failure> {
        let name = text(guest, guest.x(0))?;
        let mode = guest.x(1);
        let caller = self.loader.image_containing(guest.x(2));
        let may_load = mode & RTLD_NOLOAD == 0;
        let opened = self
            .loader
            .open(&name, caller, may_load, mode & RTLD_LOCAL != 0)
            .map_err(|error| {
                let is_missing = matches!(error, LoadError::LibraryNotFound { .. });
                let missing = (is_missing && may_load).then(|| format!("dlopen {name}"));
                (format!("dlopen({name}, 0x{mode:04X}): {error}"), missing)
            })?;
        let header = self.loader.images[opened.image].header_address();
        let is_new = opened.first_new < self.loader.images.len();
        if is_new {
            self.map(guest, syscalls, &opened)
                .map_err(|error| (format!("dlopen({name}, 0x{mode:04X}): {error}"), None))?;
        }
        Ok(Reply {
            x0: if mode & RTLD_FIRST != 0 {
                header | ONLY_THIS_IMAGE
            } else {
                header
            },
            x1: is_new.into(),
            missing: None,
        })
    }

    /// `preflight(path, 0, caller, 0, error, error size)`. Returns 1 if `open`
    /// would find the library.
    fn preflight(&mut self, guest: &Guest) -> Result<Reply, Failure> {
        let name = text(guest, guest.x(0))?;
        let caller = self.loader.image_containing(guest.x(2));
        let result = self.loader.preflight(&name, caller);
        result.map_err(|error| (format!("dlopen_preflight({name}): {error}"), None))?;
        Ok(Reply {
            x0: 1,
            x1: 0,
            missing: None,
        })
    }

    /// Map the new images and tell the guest about them in `struct loaded`.
    fn map(
        &mut self,
        guest: &Guest,
        syscalls: &mut SyscallTable,
        opened: &Opened,
    ) -> Result<(), String> {
        // Each image's header, the number of its start functions, and these. A
        // zero ends the list.
        let mut words = Vec::new();
        for Start { image, functions } in &opened.starts {
            words.push(self.loader.images[*image].header_address());
            words.push(functions.len() as u64);
            words.extend(functions);
        }
        words.push(0);
        let new = &self.loader.images[opened.first_new..];
        let address = self.loader.next_address();
        let mut block = Vec::new();
        let starts = append(&mut block, address, &words);
        let templates = &self.loader.thread_locals.templates[opened.first_template..];
        let tables = self.tables.extend(&mut block, address, new, templates, b"");
        let size = block.len() as u64;
        let end = self.loader.reserve(size).ok_or("no room for its tables")?;

        // Memory may only change while no thread runs.
        let cpu = guest.pause();
        for image in &self.loader.images[opened.first_new..] {
            map_image(&cpu, syscalls, image).map_err(|error| error.to_string())?;
        }
        map_stand_ins(&cpu, syscalls, &mut self.loader)?;
        if !cpu.map(address, end - address, prot::READ_WRITE)
            || !cpu.write(address, &block)
            || !cpu.protect(address, end - address, prot::READ)
        {
            return Err("its tables could not be mapped".to_string());
        }
        drop(cpu);
        syscalls.reserve_mapping(address, end, prot::READ, prot::READ, MappingKind::Anonymous);

        let mut loaded = Vec::new();
        let fields = [
            tables.images,
            self.loader.images.len() as u64,
            tables.templates,
            self.loader.thread_locals.templates.len() as u64,
            opened.first_new as u64,
            opened.first_template as u64,
            starts,
        ];
        append(&mut loaded, 0, &fields);
        if !guest.write(guest.x(3), &loaded) {
            return Err("its tables could not be passed on".to_string());
        }
        Ok(())
    }

    /// `symbol(handle, name, caller, error, error size)`. Returns the address.
    fn symbol(&self, guest: &Guest) -> Result<Reply, Failure> {
        let (handle, name) = (guest.x(0), text(guest, guest.x(1))?);
        let caller = || {
            let caller = self.loader.image_containing(guest.x(2));
            caller.ok_or_else(|| (format!("dlsym({name}): called by unknown image"), None))
        };
        let scope = match handle {
            RTLD_DEFAULT => Scope::All,
            RTLD_MAIN_ONLY => Scope::Program,
            RTLD_NEXT => Scope::After(caller()?),
            RTLD_SELF => Scope::From(caller()?),
            _ => {
                let header = handle & !ONLY_THIS_IMAGE;
                let mut images = self.loader.images.iter();
                let image = images.position(|image| image.header_address() == header);
                match image {
                    Some(image) if handle & ONLY_THIS_IMAGE != 0 => Scope::Only(image),
                    Some(image) => Scope::From(image),
                    None => {
                        let text = format!("dlsym(0x{handle:x}, {name}): invalid handle");
                        return Err((text, None));
                    }
                }
            }
        };
        let error = |what: String| format!("dlsym(0x{handle:x}, {name}): {what}");
        match self.loader.symbol(scope, &format!("_{name}")) {
            Ok(Some(address)) => Ok(Reply {
                x0: address,
                x1: 0,
                missing: None,
            }),
            Ok(None) => Err((
                error("symbol not found".to_string()),
                Some(format!("dlsym {name}")),
            )),
            Err(problem) => Err((error(problem.to_string()), None)),
        }
    }
}

/// The text for `dlerror`, and what is missing.
type Failure = (String, Option<String>);

fn text(guest: &Guest, address: u64) -> Result<String, Failure> {
    let bytes = read_text(guest, address, MAX_NAME_SIZE, 0);
    let text = bytes.ok().and_then(|bytes| String::from_utf8(bytes).ok());
    text.ok_or_else(|| ("the name cannot be read".to_string(), None))
}

/// Keep mmap out of the addresses for what comes later.
pub fn reserve_addresses(syscalls: &mut SyscallTable) {
    for (start, end) in [(LATE_IMAGES, LATE_IMAGES_END), MissingSymbols::range()] {
        syscalls.reserve_mapping(start, end, prot::NONE, prot::NONE, MappingKind::Anonymous);
    }
}

/// Map the stand-ins for missing symbols that have none yet.
pub fn map_stand_ins(
    cpu: &Cpu,
    syscalls: &mut SyscallTable,
    loader: &mut Loader,
) -> Result<(), String> {
    let before = loader.missing().built();
    let parts = loader.stand_ins().map_err(|error| error.to_string())?;
    for Part { address, bytes } in &parts {
        // What is left of a page belongs to the part from before.
        let start = address.next_multiple_of(PAGE_SIZE);
        let end = (address + bytes.len() as u64).next_multiple_of(PAGE_SIZE);
        if (start < end && !cpu.map(start, end - start, prot::READ_WRITE))
            || !cpu.write(*address, bytes)
        {
            return Err("the stand-ins for missing symbols could not be mapped".to_string());
        }
        let both = prot::READ_WRITE;
        syscalls.reserve_mapping(start, end, both, both, MappingKind::Anonymous);
    }
    let new = loader.missing().built() - before;
    if new > 0 {
        let more = if before > 0 { "more " } else { "" };
        eprintln!("idunn: {new} {more}names are missing and have stand-ins");
    }
    Ok(())
}
