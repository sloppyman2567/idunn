//! The dynamic loader: finds a program's libraries, gives each one an
//! address, and writes the final pointers into a copy of every image.
//!
//! This does the part of dyld's work that comes before `main`, and again for
//! libraries that `dlopen` loads (Source/LateLibraries.rs). Search order,
//! load order and symbol rules follow dyld's Loader.cpp and
//! JustInTimeLoader.cpp. Nothing here touches the CPU: the runner maps the
//! finished images.

use std::borrow::Cow;
use std::cell::RefCell;
use std::env;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::exports::{self, Export, ExportError};
use crate::fixups::{self, FixupError, Import, ImportSource};
use crate::macho::{
    self, DylibKind, FileRange, InitializerKind, MAX_TLV_ALIGNMENT, MachO, MachOError,
    OpcodeFixups, TLV_DESCRIPTOR_SIZE,
};
use crate::missing::{Missing, MissingSymbols, Part, Roots};
use crate::opcodes::{self, Table};
use crate::system_libraries;

// arm64 macOS uses 16 KiB pages.
const PAGE_SIZE: u64 = 16384;
const MH_WEAK_DEFINES: u32 = 0x8000;
const VM_PROT_EXECUTE: u8 = 4;
/// Every thread allocates this much, so a damaged size must not be used.
const MAX_THREAD_LOCALS: u64 = 64 * 1024 * 1024;
/// The space for variables of libraries that `dlopen` loads. It costs no memory
/// until a library uses it.
const LATE_THREAD_LOCALS: u64 = 256 * 1024;
/// Where those libraries go. The runner keeps mmap out of it.
pub const LATE_IMAGES: u64 = 0x71_0000_0000;
pub const LATE_IMAGES_END: u64 = 0x7e_0000_0000;

/// A program or library with its final pointers in place.
pub struct Image<'a> {
    /// `None` for a program that was given as bytes only.
    pub path: Option<PathBuf>,
    pub macho: MachO,
    /// The file with fixups applied.
    pub bytes: Cow<'a, [u8]>,
    /// Load address minus preferred address, wrapping.
    pub slide: u64,
    /// One entry per `macho.dylibs`; `None` is a missing weak library.
    dependents: Vec<Option<usize>>,
    dependents_loaded: bool,
    /// Opened with RTLD_LOCAL, so only a handle leads to its symbols.
    hidden: bool,
}

impl Image<'_> {
    pub fn name(&self) -> String {
        match &self.path {
            Some(path) => path.display().to_string(),
            None => "the program".to_string(),
        }
    }

    fn fixup_error(&self, error: FixupError) -> LoadError {
        LoadError::Fixups {
            image: self.name(),
            error,
        }
    }

    pub fn header_address(&self) -> u64 {
        self.macho.header_address().wrapping_add(self.slide)
    }

    fn contains(&self, address: u64) -> bool {
        let unslid = address.wrapping_sub(self.slide);
        let mut segments = self.macho.segments.iter();
        // Not __PAGEZERO, which has no bytes and no rights.
        segments.any(|segment| {
            segment.maxprot != 0
                && unslid >= segment.vmaddr
                && unslid - segment.vmaddr < segment.vmsize
        })
    }

    fn is_code(&self, address: u64) -> bool {
        let unslid = address.wrapping_sub(self.slide);
        self.macho.segments.iter().any(|segment| {
            segment.initprot & VM_PROT_EXECUTE != 0
                && unslid >= segment.vmaddr
                && unslid - segment.vmaddr < segment.vmsize
        })
    }
}

/// A program with all its libraries, ready to map.
pub struct Program<'a> {
    /// Has the images, the program first. It can load more of them later.
    pub loader: Loader<'a>,
    /// Functions to call before `main`, in order.
    pub initializers: Vec<u64>,
    /// The images in the order in which they start. libSystem's
    /// `idunn_image_starts` is called before each one's functions, so libSystem
    /// itself is not listed. Empty without libSystem.
    pub start_order: Vec<usize>,
    /// libSystem's `exit`, which a return from `main` leads to.
    pub exit: Option<u64>,
    /// Our libSystem's `struct startup`, which the runner fills.
    pub startup: Option<u64>,
    /// The end of the last image.
    pub end: u64,
}

/// The start functions of an image.
#[derive(Debug, PartialEq, Eq)]
pub struct Start {
    pub image: usize,
    pub functions: Vec<u64>,
}

/// What `Loader::open` found.
#[derive(Debug)]
pub struct Opened {
    pub image: usize,
    /// The images from this one on are new, and have to be mapped.
    pub first_new: usize,
    /// How many thread-local templates there were before.
    pub first_template: usize,
    /// The new images, in the order in which they start.
    pub starts: Vec<Start>,
}

/// Where `dlsym` looks, as in dyld's DyldAPIs.cpp.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scope {
    /// All images in load order, without hidden ones.
    All,
    Program,
    /// One image and the libraries it needs, and theirs.
    From(usize),
    /// Only the libraries that an image needs, and theirs.
    After(usize),
    Only(usize),
}

/// The memory that every thread gets for the thread-local variables of all
/// images together.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ThreadLocalBlock {
    pub size: u64,
    /// What each thread gets, with some space for libraries that come later.
    pub room: u64,
    pub alignment: u64,
    pub templates: Vec<ThreadLocalTemplate>,
}

/// What one image's part of the block starts with. The rest is zeros.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ThreadLocalTemplate {
    pub address: u64,
    pub size: u64,
    /// Where it goes in the block.
    pub offset: u64,
}

#[derive(Debug)]
pub enum LoadError {
    Program(MachOError),
    LibraryNotFound {
        name: String,
        needed_by: String,
        tried: Vec<PathBuf>,
    },
    LibraryRead {
        path: PathBuf,
        error: io::Error,
    },
    Library {
        path: PathBuf,
        error: MachOError,
    },
    SymbolNotFound {
        symbol: String,
        needed_by: String,
        expected_in: String,
    },
    ThreadLocals {
        image: String,
    },
    ThreadLocalRoom {
        image: String,
    },
    NotLoaded {
        name: String,
    },
    LibraryOrdinal {
        image: String,
        ordinal: u64,
    },
    Exports {
        image: String,
        symbol: String,
        error: ExportError,
    },
    Fixups {
        image: String,
        error: FixupError,
    },
    InitializerOutsideCode {
        image: String,
        address: u64,
    },
    AddressSpace {
        image: String,
    },
}

impl fmt::Display for LoadError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Program(error) => error.fmt(f),
            Self::LibraryNotFound {
                name,
                needed_by,
                tried,
            } => {
                write!(f, "library {name} not found, needed by {needed_by}")?;
                for (index, path) in tried.iter().enumerate() {
                    let separator = if index == 0 { "; tried " } else { ", " };
                    write!(f, "{separator}{}", path.display())?;
                }
                Ok(())
            }
            Self::LibraryRead { path, error } => {
                write!(f, "cannot read library {}: {error}", path.display())
            }
            Self::Library { path, error } => write!(f, "library {}: {error}", path.display()),
            Self::ThreadLocals { image } => {
                write!(f, "damaged thread-local variables in {image}")
            }
            Self::ThreadLocalRoom { image } => {
                write!(
                    f,
                    "no room is left for the thread-local variables of {image}"
                )
            }
            Self::NotLoaded { name } => write!(f, "library {name} is not loaded"),
            Self::SymbolNotFound {
                symbol,
                needed_by,
                expected_in,
            } => write!(
                f,
                "symbol {symbol} not found in {expected_in}, needed by {needed_by}"
            ),
            Self::LibraryOrdinal { image, ordinal } => {
                write!(
                    f,
                    "{image} refers to its library {ordinal}, which it does not list"
                )
            }
            Self::Exports {
                image,
                symbol,
                error: ExportError::Malformed,
            } => write!(f, "damaged exports trie in {image}, looking up {symbol}"),
            Self::Exports {
                image,
                symbol,
                error: ExportError::UnsupportedFlags(flags),
            } => write!(
                f,
                "symbol {symbol} in {image} has unsupported export flags 0x{flags:x}"
            ),
            Self::Fixups { image, error } => match error {
                FixupError::Malformed(what) => {
                    write!(f, "damaged fixups in {image}: {what}")
                }
                FixupError::UnsupportedImportFormat(format) => {
                    write!(f, "unsupported chained import format {format} in {image}")
                }
                FixupError::UnsupportedPointerFormat(format) => write!(
                    f,
                    "unsupported chained pointer format {format} in {image}; arm64e is not supported"
                ),
                FixupError::UnsupportedOrdinal(ordinal) => {
                    write!(f, "unsupported library ordinal {ordinal} in {image}")
                }
            },
            Self::InitializerOutsideCode { image, address } => write!(
                f,
                "{image} lists a start function at 0x{address:x}, outside its code"
            ),
            Self::AddressSpace { image } => {
                write!(f, "no room for {image} in the guest address space")
            }
        }
    }
}

impl std::error::Error for LoadError {}

/// Load a program and every library it needs.
///
/// Libraries go right after the program in memory. Without a `path`,
/// `@executable_path` names cannot be found.
pub fn load<'a>(
    bytes: &'a [u8],
    path: Option<&Path>,
    missing_policy: Missing,
) -> Result<Program<'a>, LoadError> {
    let bytes = &bytes[macho::arm64_part(bytes).map_err(LoadError::Program)?];
    let macho = macho::parse(bytes).map_err(LoadError::Program)?;
    let mut loader = Loader {
        images: vec![Image {
            path: path.map(real_path),
            macho,
            bytes: Cow::Borrowed(bytes),
            slide: 0,
            dependents: Vec::new(),
            dependents_loaded: false,
            hidden: false,
        }],
        thread_locals: ThreadLocalBlock {
            alignment: MAX_TLV_ALIGNMENT,
            ..ThreadLocalBlock::default()
        },
        next_address: LATE_IMAGES,
        replacements: Vec::new(),
        missing_policy,
        missing: RefCell::default(),
    };
    loader.load_dependents(0, &mut Vec::new())?;
    let end = loader.assign_addresses(0, 0)?;
    loader.replacements = loader.find_replacements()?;
    for index in 0..loader.images.len() {
        loader.apply_fixups(index)?;
    }
    loader.place_thread_locals(0, MAX_THREAD_LOCALS)?;
    loader.thread_locals.room = loader.thread_locals.size + LATE_THREAD_LOCALS;

    // libSystem prepares the function before the first image after it.
    let libsystem = loader.image_at(Path::new(system_libraries::LIBSYSTEM));
    let image_starts = loader.find_in_libsystem("_idunn_image_starts")?;
    let mut initializers = Vec::new();
    let mut start_order = Vec::new();
    for start in loader.starts(0, 0)? {
        if let Some(image_starts) = image_starts
            && Some(start.image) != libsystem
        {
            initializers.push(image_starts);
            start_order.push(start.image);
        }
        initializers.extend(start.functions);
    }
    let exit = loader.find_in_libsystem("_exit")?;
    let startup = loader.find_in_libsystem("_idunn_startup")?;
    Ok(Program {
        loader,
        initializers,
        start_order,
        exit,
        startup,
        end,
    })
}

/// The images of a program, and how to find more.
pub struct Loader<'a> {
    pub images: Vec<Image<'a>>,
    pub thread_locals: ThreadLocalBlock,
    /// Where the next thing that comes after the start goes.
    next_address: u64,
    replacements: Vec<Replacement>,
    pub missing_policy: Missing,
    // Filled while the pointers are set, which only borrows the images.
    missing: RefCell<MissingSymbols>,
}

/// An exported symbol's address in the guest.
#[derive(Clone, Copy)]
struct Definition {
    address: u64,
    weak: bool,
}

/// A function that a library puts in the place of another one (`__interpose`).
struct Replacement {
    /// The only image that it is for, or `None` for all without one of their own.
    only: Option<usize>,
    old: u64,
    new: u64,
}

/// Which libraries a lookup may continue in.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Search {
    /// The image and the libraries it re-exports.
    Reexports,
    /// The image alone, for lookups that visit every image anyway.
    ImageOnly,
}

impl<'a> Loader<'a> {
    /// Load the libraries of one image, then theirs. `chain` has the images
    /// that led here, because their `LC_RPATH`s count too.
    fn load_dependents(&mut self, index: usize, chain: &mut Vec<usize>) -> Result<(), LoadError> {
        if self.images[index].dependents_loaded {
            return Ok(());
        }
        chain.push(index);
        for reference in self.images[index].macho.dylibs.clone() {
            let dependent = self.find_library(&reference.name, chain)?;
            if dependent.is_none()
                && reference.kind != DylibKind::Weak
                && self.missing_policy == Missing::Refuse
            {
                return Err(LoadError::LibraryNotFound {
                    tried: self.candidates(&reference.name, chain),
                    needed_by: self.images[index].name(),
                    name: reference.name,
                });
            }
            self.images[index].dependents.push(dependent);
        }
        // Set before going deeper, so libraries that need each other end here.
        self.images[index].dependents_loaded = true;
        for dependent in self.images[index].dependents.clone().into_iter().flatten() {
            self.load_dependents(dependent, chain)?;
        }
        chain.pop();
        Ok(())
    }

    fn find_library(&mut self, name: &str, chain: &[usize]) -> Result<Option<usize>, LoadError> {
        // A library that is loaded under this name does not need the search
        // paths of the image that asks for it again.
        let loaded = |image: &Image| image.macho.install_name.as_deref() == Some(name);
        if name.starts_with("@rpath/")
            && let Some(index) = self.images.iter().position(loaded)
        {
            return Ok(Some(index));
        }

        if let Some((own_name, bytes)) = system_libraries::find(name) {
            return self.add_library(PathBuf::from(own_name), Cow::Borrowed(bytes));
        }
        for candidate in self.candidates(name, chain) {
            if !candidate.is_file() {
                continue;
            }
            let path = real_path(&candidate);
            if let Some(index) = self.image_at(&path) {
                return Ok(Some(index));
            }
            let mut bytes = fs::read(&path).map_err(|error| LoadError::LibraryRead {
                path: path.clone(),
                error,
            })?;
            let part = macho::arm64_part(&bytes).map_err(|error| LoadError::Library {
                path: path.clone(),
                error,
            })?;
            bytes.truncate(part.end);
            bytes.drain(..part.start);
            return self.add_library(path, Cow::Owned(bytes));
        }
        Ok(None)
    }

    /// Add a library unless it is loaded already.
    fn add_library(
        &mut self,
        path: PathBuf,
        bytes: Cow<'a, [u8]>,
    ) -> Result<Option<usize>, LoadError> {
        if let Some(index) = self.image_at(&path) {
            return Ok(Some(index));
        }
        let macho = macho::parse_dylib(&bytes).map_err(|error| LoadError::Library {
            path: path.clone(),
            error,
        })?;
        self.images.push(Image {
            path: Some(path),
            macho,
            bytes,
            slide: 0,
            dependents: Vec::new(),
            dependents_loaded: false,
            hidden: false,
        });
        Ok(Some(self.images.len() - 1))
    }

    /// Load a library after the start, for the image `caller`. If a part of it
    /// cannot be loaded, nothing stays.
    pub fn open(
        &mut self,
        name: &str,
        caller: Option<usize>,
        may_load: bool,
        hidden: bool,
    ) -> Result<Opened, LoadError> {
        let first_new = self.images.len();
        let (locals, address) = (self.thread_locals.clone(), self.next_address);
        let opened = self.open_new(name, caller, may_load, hidden);
        if opened.is_err() {
            self.images.truncate(first_new);
            (self.thread_locals, self.next_address) = (locals, address);
        }
        opened
    }

    /// Whether `open` would find a library and all that it needs. Nothing stays.
    pub fn preflight(&mut self, name: &str, caller: Option<usize>) -> Result<(), LoadError> {
        let first_new = self.images.len();
        let mut chain = vec![0];
        chain.extend(caller.filter(|caller| *caller != 0));
        let found = self.find_named(name, &chain);
        let result = found.and_then(|image| self.load_dependents(image, &mut chain));
        self.images.truncate(first_new);
        result
    }

    /// The image for a name that a program gave `dlopen`.
    fn find_named(&mut self, name: &str, chain: &[usize]) -> Result<usize, LoadError> {
        let mut found = self.find_library(name, chain)?;
        if found.is_none()
            && let Some(name) = system_libraries::versioned_name(name)
        {
            found = self.find_library(name, chain)?;
        }
        found.ok_or_else(|| LoadError::LibraryNotFound {
            tried: self.candidates(name, chain),
            needed_by: self.images[*chain.last().expect("the program")].name(),
            name: name.to_string(),
        })
    }

    fn open_new(
        &mut self,
        name: &str,
        caller: Option<usize>,
        may_load: bool,
        hidden: bool,
    ) -> Result<Opened, LoadError> {
        let first_new = self.images.len();
        let first_template = self.thread_locals.templates.len();
        let mut chain = vec![0];
        chain.extend(caller.filter(|caller| *caller != 0));
        let image = self.find_named(name, &chain)?;
        if image >= first_new && !may_load {
            return Err(LoadError::NotLoaded {
                name: name.to_string(),
            });
        }
        // Without RTLD_LOCAL, a library that was hidden is not any more.
        self.images[image].hidden = hidden && (image >= first_new || self.images[image].hidden);
        self.load_dependents(image, &mut chain)?;
        self.next_address = self.assign_addresses(first_new, self.next_address)?;
        if self.next_address > LATE_IMAGES_END {
            return Err(LoadError::AddressSpace {
                image: self.images[image].name(),
            });
        }
        for index in first_new..self.images.len() {
            self.apply_fixups(index)?;
        }
        self.place_thread_locals(first_new, self.thread_locals.room)?;
        Ok(Opened {
            image,
            first_new,
            first_template,
            starts: self.starts(image, first_new)?,
        })
    }

    /// Where the next thing that comes after the start goes.
    pub fn next_address(&self) -> u64 {
        self.next_address
    }

    /// Use the next addresses for something else. Returns their end.
    pub fn reserve(&mut self, size: u64) -> Option<u64> {
        let end = self.next_address.checked_add(size)?;
        let end = end.checked_next_multiple_of(PAGE_SIZE)?;
        (end <= LATE_IMAGES_END).then(|| {
            self.next_address = end;
            end
        })
    }

    pub fn image_containing(&self, address: u64) -> Option<usize> {
        let mut images = self.images.iter();
        images.position(|image| image.contains(address))
    }

    /// The address of a symbol for `dlsym`.
    pub fn symbol(&self, scope: Scope, symbol: &str) -> Result<Option<u64>, LoadError> {
        let mut visited = vec![false; self.images.len()];
        let found = match scope {
            Scope::All => self.find_in_all(symbol, false)?,
            Scope::Program => self.find_in(0, symbol)?,
            Scope::Only(index) => self.find_in(index, symbol)?,
            Scope::From(index) => self.find_from(index, symbol, &mut visited)?,
            Scope::After(index) => {
                visited[index] = true;
                self.find_below(index, symbol, &mut visited)?
            }
        };
        Ok(found.map(|found| self.replacement(found.address, None)))
    }

    fn find_from(
        &self,
        index: usize,
        symbol: &str,
        visited: &mut [bool],
    ) -> Result<Option<Definition>, LoadError> {
        if std::mem::replace(&mut visited[index], true) {
            return Ok(None);
        }
        match self.find_export(index, symbol, Search::ImageOnly, &mut Vec::new())? {
            Some(found) => Ok(Some(found)),
            None => self.find_below(index, symbol, visited),
        }
    }

    fn find_below(
        &self,
        index: usize,
        symbol: &str,
        visited: &mut [bool],
    ) -> Result<Option<Definition>, LoadError> {
        for dependent in self.images[index].dependents.iter().flatten() {
            let found = self.find_from(*dependent, symbol, visited)?;
            if found.is_some() {
                return Ok(found);
            }
        }
        Ok(None)
    }

    pub fn missing(&self) -> std::cell::Ref<'_, MissingSymbols> {
        self.missing.borrow()
    }

    /// Memory for the stand-ins of symbols that turned out to be missing since
    /// the last call.
    pub fn stand_ins(&mut self) -> Result<Vec<Part>, LoadError> {
        if self.missing_policy != Missing::Stub {
            return Ok(Vec::new());
        }
        let roots = self.roots()?;
        Ok(self.missing.get_mut().build(&roots))
    }

    fn image_at(&self, path: &Path) -> Option<usize> {
        self.images
            .iter()
            .position(|image| image.path.as_deref() == Some(path))
    }

    fn find_in_libsystem(&self, symbol: &str) -> Result<Option<u64>, LoadError> {
        self.find_in_own(system_libraries::LIBSYSTEM, symbol)
    }

    /// The address of a symbol in one of our own libraries, if that is loaded.
    fn find_in_own(&self, library: &str, symbol: &str) -> Result<Option<u64>, LoadError> {
        let Some(index) = self.image_at(Path::new(library)) else {
            return Ok(None);
        };
        Ok(self.find_in(index, symbol)?.map(|found| found.address))
    }

    fn roots(&self) -> Result<Roots, LoadError> {
        let find = |library, symbol| Ok(self.find_in_own(library, symbol)?.unwrap_or(0));
        let (objc, foundation) = (system_libraries::LIBOBJC, system_libraries::CORE_FOUNDATION);
        Ok(Roots {
            object: find(objc, "_OBJC_CLASS_$_NSObject")?,
            object_metaclass: find(objc, "_OBJC_METACLASS_$_NSObject")?,
            empty_cache: find(objc, "__objc_empty_cache")?,
            constant_string: find(foundation, "___CFConstantStringClassReference")?,
        })
    }

    /// Give the images from `first` on a part of the thread-local block, which
    /// must not get larger than `limit`. A variable's descriptor holds its place
    /// in the whole block.
    fn place_thread_locals(&mut self, first: usize, limit: u64) -> Result<(), LoadError> {
        let block = &mut self.thread_locals;
        for image in &mut self.images[first..] {
            let locals = &image.macho.thread_locals;
            if locals.descriptors.is_empty() {
                continue;
            }
            // The template may start in the middle of an aligned piece.
            let alignment = locals.alignment.max(1);
            let wanted = locals.address % alignment;
            let offset = block.size.next_multiple_of(alignment) + wanted;
            let damaged = || LoadError::ThreadLocals {
                image: image.name(),
            };
            let end = offset.checked_add(locals.size).ok_or_else(damaged)?;
            if end > limit {
                return Err(LoadError::ThreadLocalRoom {
                    image: image.name(),
                });
            }
            let mut file = image.bytes.to_vec();
            for range in &locals.descriptors {
                let descriptors = &mut file[range.offset..range.offset + range.size];
                for descriptor in descriptors.chunks_exact_mut(TLV_DESCRIPTOR_SIZE) {
                    let place = &mut descriptor[16..24];
                    let old = u64::from_le_bytes(place.try_into().expect("eight bytes"));
                    if old > locals.size {
                        return Err(damaged());
                    }
                    place.copy_from_slice(&(old + offset).to_le_bytes());
                }
            }
            if locals.file_size > 0 {
                block.templates.push(ThreadLocalTemplate {
                    address: locals.address.wrapping_add(image.slide),
                    size: locals.file_size,
                    offset,
                });
            }
            block.size = end;
            image.bytes = Cow::Owned(file);
        }
        Ok(())
    }

    /// The files a library name can mean, in search order. What is not at its
    /// place may be in the folder for libraries that the user added.
    fn candidates(&self, name: &str, chain: &[usize]) -> Vec<PathBuf> {
        let mut candidates = self.named_files(name, chain);
        if let Some(folder) = added_libraries() {
            let of_system = |path: &&PathBuf| {
                path.starts_with("/usr/lib") || path.starts_with("/System/Library")
            };
            let added = |path: &PathBuf| Some(folder.join(path.strip_prefix("/").ok()?));
            let added: Vec<PathBuf> = candidates
                .iter()
                .filter(of_system)
                .filter_map(added)
                .collect();
            candidates.extend(added);
        }
        candidates
    }

    fn named_files(&self, name: &str, chain: &[usize]) -> Vec<PathBuf> {
        let requester = *chain.last().expect("an image asks for the library");
        if let Some(tail) = name.strip_prefix("@rpath/") {
            let mut candidates = Vec::new();
            for index in chain.iter().rev() {
                for rpath in &self.images[*index].macho.rpaths {
                    if let Some(directory) = self.expand(rpath, *index) {
                        candidates.push(directory.join(tail));
                    }
                }
            }
            return candidates;
        }
        self.expand(name, requester).into_iter().collect()
    }

    /// Replace a leading `@executable_path` or `@loader_path` with the folder
    /// of the program or of image `loader`.
    fn expand(&self, name: &str, loader: usize) -> Option<PathBuf> {
        for (variable, index) in [("@executable_path", 0), ("@loader_path", loader)] {
            let Some(tail) = name.strip_prefix(variable) else {
                continue;
            };
            if tail.is_empty() || tail.starts_with('/') {
                let folder = self.images[index].path.as_deref()?.parent()?;
                return Some(folder.join(tail.trim_start_matches('/')));
            }
        }
        (!name.starts_with('@')).then(|| PathBuf::from(name))
    }

    /// Keep the program at its own address and put the libraries after it, or
    /// put the images from `first` on at `next`. Returns the end of the last one.
    fn assign_addresses(&mut self, first: usize, mut next: u64) -> Result<u64, LoadError> {
        for (index, image) in self.images.iter_mut().enumerate().skip(first) {
            let mapped = || image.macho.segments.iter().filter(|s| s.vmsize != 0);
            let start = mapped().map(|segment| segment.vmaddr).min().unwrap_or(0);
            let start = start & !(PAGE_SIZE - 1);
            // The parser checked that segment ends do not overflow.
            let end = mapped()
                .map(|segment| segment.vmaddr + segment.vmsize)
                .max()
                .unwrap_or(0)
                .checked_next_multiple_of(PAGE_SIZE);
            let end = if index == 0 {
                end
            } else {
                image.slide = next.wrapping_sub(start);
                end.and_then(|end| next.checked_add(end - start))
            };
            next = end.ok_or_else(|| LoadError::AddressSpace {
                image: image.name(),
            })?;
        }
        Ok(next)
    }

    fn apply_fixups(&mut self, index: usize) -> Result<(), LoadError> {
        if let Some(file) = self.with_fixups(index)? {
            self.images[index].bytes = Cow::Owned(file);
        }
        Ok(())
    }

    fn with_fixups(&self, index: usize) -> Result<Option<Vec<u8>>, LoadError> {
        let image = &self.images[index];
        if let Some(range) = image.macho.chained_fixups {
            self.apply_chained_fixups(index, range).map(Some)
        } else if let Some(tables) = image.macho.opcode_fixups {
            self.apply_opcode_fixups(index, tables).map(Some)
        } else {
            Ok(None)
        }
    }

    /// What the libraries that load with the program replace, by the rules of dyld's
    /// `buildInterposingTables`. The library itself still gets the old function, and one that
    /// replaces it again gets the one before.
    fn find_replacements(&self) -> Result<Vec<Replacement>, LoadError> {
        let mut all: Vec<Replacement> = Vec::new();
        for (index, image) in self.images.iter().enumerate().skip(1) {
            if image.macho.interposing.is_empty() {
                continue;
            }
            // The pointers are only right with the fixups, which come after this.
            let fixed = self.with_fixups(index)?;
            let bytes = fixed.as_deref().unwrap_or(&image.bytes);
            for range in &image.macho.interposing {
                for pair in range.of(bytes).chunks_exact(16) {
                    let [new, old] = [&pair[..8], &pair[8..]]
                        .map(|half| u64::from_le_bytes(half.try_into().expect("eight bytes")));
                    if new == 0 || old == 0 {
                        continue;
                    }
                    let earlier = (all.iter_mut()).find(|r| r.only.is_none() && r.old == old);
                    let before = match earlier {
                        Some(earlier) => std::mem::replace(&mut earlier.new, new),
                        None => {
                            let only = None;
                            all.push(Replacement { only, old, new });
                            old
                        }
                    };
                    all.push(Replacement {
                        only: Some(index),
                        old,
                        new: before,
                    });
                }
            }
        }
        Ok(all)
    }

    /// The function that image `index`, or `dlsym`, gets instead of the one at `address`.
    fn replacement(&self, address: u64, index: Option<usize>) -> u64 {
        let find = |only: Option<usize>| {
            let mut all = self.replacements.iter();
            all.find(|r| r.old == address && r.only == only)
        };
        let own = index.and_then(|index| find(Some(index)));
        own.or_else(|| find(None)).map_or(address, |r| r.new)
    }

    fn apply_chained_fixups(&self, index: usize, range: FileRange) -> Result<Vec<u8>, LoadError> {
        let image = &self.images[index];
        let blob = range.of(&image.bytes);
        let targets = fixups::imports(blob)
            .map_err(|error| image.fixup_error(error))?
            .iter()
            .map(|import| self.resolve(index, import))
            .collect::<Result<Vec<u64>, LoadError>>()?;
        let mut file = image.bytes.to_vec();
        fixups::apply(blob, &image.macho, image.slide, &targets, &mut file)
            .map_err(|error| image.fixup_error(error))?;
        Ok(file)
    }

    /// Lazy binds are done at once too, so a missing function stops the
    /// program here and not at the first call.
    fn apply_opcode_fixups(
        &self,
        index: usize,
        tables: OpcodeFixups,
    ) -> Result<Vec<u8>, LoadError> {
        let image = &self.images[index];
        let mut file = image.bytes.to_vec();
        let rebases = tables.rebase.of(&image.bytes);
        opcodes::apply_rebases(rebases, &image.macho, image.slide, &mut file)
            .map_err(|error| image.fixup_error(error))?;
        // Weak binds come last and replace what the others wrote.
        for (range, table) in [
            (tables.bind, Table::Regular),
            (tables.lazy_bind, Table::Lazy),
            (tables.weak_bind, Table::Weak),
        ] {
            let stream = range.of(&image.bytes);
            let targets = opcodes::imports(stream, table)
                .map_err(|error| image.fixup_error(error))?
                .iter()
                .map(|import| match table {
                    Table::Weak => self.resolve_optional(index, import),
                    _ => self.resolve(index, import).map(Some),
                })
                .collect::<Result<Vec<Option<u64>>, LoadError>>()?;
            opcodes::apply_binds(stream, table, &image.macho, &targets, &mut file)
                .map_err(|error| image.fixup_error(error))?;
        }
        Ok(file)
    }

    /// The address for an import. If it does not exist, a weak import is null,
    /// mostly, and any other one is left to `missing_policy`.
    fn resolve(&self, index: usize, import: &Import) -> Result<u64, LoadError> {
        if let Some(address) = self.resolve_optional(index, import)? {
            return Ok(address);
        }
        // All imports from a weak library are weak. Programs link even libSystem
        // so and never look, because it is always there. The same goes for weak
        // imports from a library that only Idunn does not have.
        let is_never_checked = match import.source {
            ImportSource::Library(ordinal) => {
                let library = self.images[index].macho.dylibs.get(ordinal - 1);
                library.is_some_and(|library| library.kind == DylibKind::Weak)
                    || self.dependent(index, ordinal as u64)?.is_none()
            }
            _ => false,
        };
        let has_stand_in = self.missing_policy == Missing::Stub && is_never_checked;
        if import.weak_import && !has_stand_in {
            return Ok(import.addend);
        }
        let expected_in = match import.source {
            ImportSource::Library(ordinal) => match self.dependent(index, ordinal as u64)? {
                Some(library) => self.images[library].name(),
                None => self.images[index].macho.dylibs[ordinal - 1].name.clone(),
            },
            ImportSource::ThisImage => self.images[index].name(),
            ImportSource::MainExecutable => self.images[0].name(),
            ImportSource::Flat => "any loaded image".to_string(),
            ImportSource::Weak => "any image with weak definitions".to_string(),
        };
        if self.missing_policy == Missing::Refuse {
            return Err(LoadError::SymbolNotFound {
                symbol: import.symbol.to_string(),
                needed_by: self.images[index].name(),
                expected_in,
            });
        }
        Ok((self.missing.borrow_mut()).add(import.symbol, expected_in))
    }

    /// The address for an import, or `None` if there is none.
    fn resolve_optional(&self, index: usize, import: &Import) -> Result<Option<u64>, LoadError> {
        let symbol = import.symbol;
        let definition = match import.source {
            ImportSource::Library(ordinal) => match self.dependent(index, ordinal as u64)? {
                Some(library) => self.find_in(library, symbol)?,
                None => None,
            },
            ImportSource::ThisImage => self.find_in(index, symbol)?,
            ImportSource::MainExecutable => self.find_in(0, symbol)?,
            ImportSource::Flat => self.find_in_all(symbol, false)?,
            ImportSource::Weak => self.find_in_all(symbol, true)?,
        };
        Ok(definition.map(|definition| {
            let address = self.replacement(definition.address, Some(index));
            address.wrapping_add(import.addend)
        }))
    }

    fn find_in(&self, index: usize, symbol: &str) -> Result<Option<Definition>, LoadError> {
        self.find_export(index, symbol, Search::Reexports, &mut Vec::new())
    }

    /// Search every image in load order. For a weak definition only images
    /// that define some count, and an ordinary definition beats a weak one.
    fn find_in_all(&self, symbol: &str, weak: bool) -> Result<Option<Definition>, LoadError> {
        let mut found: Option<Definition> = None;
        for (index, image) in self.images.iter().enumerate() {
            if (weak && image.macho.header_flags & MH_WEAK_DEFINES == 0) || (!weak && image.hidden)
            {
                continue;
            }
            let definition = self.find_export(index, symbol, Search::ImageOnly, &mut Vec::new())?;
            if let Some(definition) = definition {
                if !weak || !definition.weak {
                    return Ok(Some(definition));
                }
                found.get_or_insert(definition);
            }
        }
        Ok(found)
    }

    /// Look a symbol up in one image. `visited` stops re-export loops.
    fn find_export(
        &self,
        index: usize,
        symbol: &str,
        search: Search,
        visited: &mut Vec<(usize, String)>,
    ) -> Result<Option<Definition>, LoadError> {
        if visited
            .iter()
            .any(|(image, name)| *image == index && name == symbol)
        {
            return Ok(None);
        }
        visited.push((index, symbol.to_string()));

        let image = &self.images[index];
        let export = match image.macho.exports_trie {
            Some(range) => exports::find(range.of(&image.bytes), symbol).map_err(|error| {
                LoadError::Exports {
                    image: image.name(),
                    symbol: symbol.to_string(),
                    error,
                }
            })?,
            None => None,
        };
        match export {
            Some(Export::Offset { offset, weak }) => {
                return Ok(Some(Definition {
                    address: image.header_address().wrapping_add(offset),
                    weak,
                }));
            }
            Some(Export::Absolute { value, weak }) => {
                return Ok(Some(Definition {
                    address: value,
                    weak,
                }));
            }
            Some(Export::Reexport { ordinal, name }) => {
                let Some(library) = self.dependent(index, ordinal)? else {
                    return Ok(None);
                };
                // A lookup in all images only tries the original name, so a
                // renamed symbol has to be followed all the way from here.
                let (name, search) = if name.is_empty() || name == symbol {
                    (symbol, search)
                } else {
                    (name.as_str(), Search::Reexports)
                };
                return self.find_export(library, name, search, visited);
            }
            None => {}
        }

        if search == Search::Reexports {
            for (reference, dependent) in image.macho.dylibs.iter().zip(&image.dependents) {
                if let (DylibKind::Reexport, Some(library)) = (reference.kind, dependent) {
                    let definition = self.find_export(*library, symbol, search, visited)?;
                    if definition.is_some() {
                        return Ok(definition);
                    }
                }
            }
        }
        Ok(None)
    }

    /// The image's library number `ordinal`, counted from 1. `None` is a weak
    /// library that is not installed.
    fn dependent(&self, index: usize, ordinal: u64) -> Result<Option<usize>, LoadError> {
        let image = &self.images[index];
        ordinal
            .checked_sub(1)
            .and_then(|slot| image.dependents.get(usize::try_from(slot).ok()?))
            .copied()
            .ok_or_else(|| LoadError::LibraryOrdinal {
                image: image.name(),
                ordinal,
            })
    }

    /// The start functions of the image `root` and what it needs, as far as those
    /// images are not older than `first_new`. An image's libraries come before the
    /// image, except upward ones, which wait until the rest is done.
    fn starts(&self, root: usize, first_new: usize) -> Result<Vec<Start>, LoadError> {
        let mut order = Vec::new();
        let mut visited: Vec<bool> = (0..self.images.len()).map(|i| i < first_new).collect();
        let mut roots = vec![root];
        while !roots.is_empty() {
            let mut upward = Vec::new();
            for root in roots {
                self.visit_bottom_up(root, &mut visited, &mut order, &mut upward);
            }
            roots = upward;
            roots.retain(|index| !visited[*index]);
        }
        let start = |image| {
            let mut functions = Vec::new();
            self.image_initializers(&self.images[image], &mut functions)?;
            Ok(Start { image, functions })
        };
        order.into_iter().map(start).collect()
    }

    fn visit_bottom_up(
        &self,
        index: usize,
        visited: &mut [bool],
        order: &mut Vec<usize>,
        upward: &mut Vec<usize>,
    ) {
        if std::mem::replace(&mut visited[index], true) {
            return;
        }
        let image = &self.images[index];
        for (reference, dependent) in image.macho.dylibs.iter().zip(&image.dependents) {
            let Some(dependent) = *dependent else {
                continue;
            };
            if reference.kind == DylibKind::Upward {
                upward.push(dependent);
            } else {
                self.visit_bottom_up(dependent, visited, order, upward);
            }
        }
        order.push(index);
    }

    fn image_initializers(&self, image: &Image, functions: &mut Vec<u64>) -> Result<(), LoadError> {
        // dyld runs all pointer sections before the offset sections.
        for kind in [InitializerKind::Pointers, InitializerKind::Offsets] {
            for section in &image.macho.initializers {
                if section.kind != kind {
                    continue;
                }
                let data = section.range.of(&image.bytes);
                let addresses: Vec<u64> = match kind {
                    InitializerKind::Pointers => data
                        .chunks_exact(8)
                        .map(|entry| u64::from_le_bytes(entry.try_into().expect("eight bytes")))
                        .collect(),
                    InitializerKind::Offsets => data
                        .chunks_exact(4)
                        .map(|entry| u32::from_le_bytes(entry.try_into().expect("four bytes")))
                        .map(|offset| image.header_address().wrapping_add(u64::from(offset)))
                        .collect(),
                };
                for address in addresses {
                    if !image.is_code(address) {
                        return Err(LoadError::InitializerOutsideCode {
                            image: image.name(),
                            address,
                        });
                    }
                    functions.push(address);
                }
            }
        }
        Ok(())
    }
}

/// Where the user puts libraries of the system that Idunn does not have, below
/// their paths on macOS.
fn added_libraries() -> Option<PathBuf> {
    let data = match env::var_os("XDG_DATA_HOME").map(PathBuf::from) {
        Some(folder) if folder.is_absolute() => folder,
        _ => PathBuf::from(env::var_os("HOME")?).join(".local/share"),
    };
    Some(data.join("idunn/Libraries"))
}

/// dyld uses real paths, so one file is one image however it was named.
fn real_path(path: &Path) -> PathBuf {
    fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf())
}
