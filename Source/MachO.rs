use std::fmt;
use std::ops::Range;

const HEADER_SIZE: usize = 32;
const MH_MAGIC_64: u32 = 0xfeed_facf;
const MH_CIGAM_64: u32 = 0xcffa_edfe;
const CPU_TYPE_ARM64: u32 = 0x0100_000c;
const CPU_SUBTYPE_MASK: u32 = 0xff00_0000;
const CPU_SUBTYPE_ARM64_ALL: u32 = 0;
const CPU_SUBTYPE_ARM64_V8: u32 = 1;
const FAT_MAGIC: u32 = 0xcafe_babe;
const FAT_MAGIC_64: u32 = 0xcafe_babf;
const FAT_HEADER_SIZE: usize = 8;
const FAT_ARCH_SIZE: usize = 20;
const FAT_ARCH_64_SIZE: usize = 32;
/// Java's classes begin with the same four bytes. The next number is at least 45 there.
const MOST_PARTS: usize = 31;
const MH_EXECUTE: u32 = 2;
const MH_DYLIB: u32 = 6;
const MH_BUNDLE: u32 = 8;
const LC_SEGMENT_64: u32 = 0x19;
const LC_MAIN: u32 = 0x8000_0028;
const SEGMENT_64_SIZE: usize = 72;
const SECTION_64_SIZE: usize = 80;
const ENTRY_POINT_SIZE: usize = 24;
const DYLINKER_SIZE: usize = 12;
const DYLD_INFO_SIZE: usize = 48;
const DYLIB_SIZE: usize = 24;
const RPATH_SIZE: usize = 12;
const LINKEDIT_DATA_SIZE: usize = 16;

const LC_LOAD_DYLIB: u32 = 0x0c;
const LC_ID_DYLIB: u32 = 0x0d;
const LC_LOAD_DYLINKER: u32 = 0x0e;
const LC_ROUTINES_64: u32 = 0x1a;
const LC_LAZY_LOAD_DYLIB: u32 = 0x20;
const LC_DYLD_INFO: u32 = 0x22;
const LC_LOAD_WEAK_DYLIB: u32 = 0x8000_0018;
const LC_RPATH: u32 = 0x8000_001c;
const LC_REEXPORT_DYLIB: u32 = 0x8000_001f;
const LC_DYLD_INFO_ONLY: u32 = 0x8000_0022;
const LC_LOAD_UPWARD_DYLIB: u32 = 0x8000_0023;
const LC_DYLD_EXPORTS_TRIE: u32 = 0x8000_0033;
const LC_DYLD_CHAINED_FIXUPS: u32 = 0x8000_0034;
const LC_THREAD: u32 = 0x04;
const LC_UNIXTHREAD: u32 = 0x05;
const SG_NORELOC: u32 = 0x4;
const SG_READ_ONLY: u32 = 0x10;
const SECTION_TYPE: u32 = 0xff;
const S_MOD_INIT_FUNC_POINTERS: u32 = 0x09;
const S_INTERPOSING: u32 = 0x0d;
/// A page. More has no use, and linkers do not make it.
pub const MAX_TLV_ALIGNMENT: u64 = 16384;
const S_THREAD_LOCAL_REGULAR: u32 = 0x11;
const S_THREAD_LOCAL_ZEROFILL: u32 = 0x12;
const S_THREAD_LOCAL_VARIABLES: u32 = 0x13;
const S_INIT_FUNC_OFFSETS: u32 = 0x16;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileType {
    Executable,
    Dylib,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Segment {
    pub name: String,
    pub vmaddr: u64,
    pub vmsize: u64,
    pub fileoff: u64,
    pub filesize: u64,
    pub maxprot: u8,
    pub initprot: u8,
    pub flags: u32,
}

impl Segment {
    /// dyld makes these segments (`__DATA_CONST`) read-only after fixups.
    pub fn read_only_after_fixups(&self) -> bool {
        self.flags & SG_READ_ONLY != 0
    }
}

/// Bytes `offset..offset + size` of the file, checked against its length.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct FileRange {
    pub offset: usize,
    pub size: usize,
}

impl FileRange {
    pub fn of<'a>(&self, bytes: &'a [u8]) -> &'a [u8] {
        &bytes[self.offset..self.offset + self.size]
    }
}

/// The older fixup tables (`LC_DYLD_INFO`). An unused one is empty.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct OpcodeFixups {
    pub rebase: FileRange,
    pub bind: FileRange,
    pub weak_bind: FileRange,
    pub lazy_bind: FileRange,
}

/// How an image depends on a library (`LC_LOAD_DYLIB` and its variants).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DylibKind {
    Regular,
    /// The program still starts when the library is missing.
    Weak,
    /// The library's exports count as exports of this image.
    Reexport,
    /// The library depends on this image too, so it starts later.
    Upward,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DylibReference {
    pub name: String,
    pub kind: DylibKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InitializerKind {
    /// `__mod_init_func`: 64-bit function pointers, valid after fixups.
    Pointers,
    /// `__init_offsets`: 32-bit offsets from the Mach-O header.
    Offsets,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InitializerSection {
    pub kind: InitializerKind,
    pub range: FileRange,
}

/// The thread-local variables of an image. Every thread gets a copy of the
/// template, and code finds a variable through its descriptor.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ThreadLocals {
    /// `__thread_vars`: descriptors of [`TLV_DESCRIPTOR_SIZE`] bytes.
    pub descriptors: Vec<FileRange>,
    /// The template: `__thread_data` and then `__thread_bss`.
    pub address: u64,
    pub size: u64,
    /// How much of it is in the file. The rest is zeros.
    pub file_size: u64,
    pub alignment: u64,
}

/// A function that returns the variable's address, a key, and the variable's
/// place in the template (dyld `struct TLV_Thunk`), 8 bytes each.
pub const TLV_DESCRIPTOR_SIZE: usize = 24;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MachO {
    pub header_flags: u32,
    pub segments: Vec<Segment>,
    /// The `LC_MAIN` entry point. Dylibs have none.
    pub entry: Option<u64>,
    pub stack_size: u64,
    /// The library's own name (`LC_ID_DYLIB`).
    pub install_name: Option<String>,
    /// In load command order: library ordinal 1 is the first entry.
    pub dylibs: Vec<DylibReference>,
    pub rpaths: Vec<String>,
    pub chained_fixups: Option<FileRange>,
    pub opcode_fixups: Option<OpcodeFixups>,
    pub exports_trie: Option<FileRange>,
    pub initializers: Vec<InitializerSection>,
    /// Pairs of pointers: a function of this library, and the one that it replaces in all others.
    pub interposing: Vec<FileRange>,
    pub thread_locals: ThreadLocals,
}

impl MachO {
    /// Preferred address of the Mach-O header.
    pub fn header_address(&self) -> u64 {
        self.text().vmaddr
    }

    fn text(&self) -> &Segment {
        self.segments
            .iter()
            .find(|segment| segment.name == "__TEXT")
            .expect("parse requires a __TEXT segment")
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MachOError {
    TooSmall {
        needed: usize,
        found: usize,
    },
    BadMagic {
        magic: u32,
    },
    BigEndianNotSupported,
    /// A universal file with parts for these CPU types only.
    NoArm64Part {
        cpu_types: Vec<u32>,
    },
    UniversalPartOutOfBounds {
        offset: u64,
        size: u64,
        file_len: usize,
    },
    UnsupportedCpuType {
        cpu_type: u32,
    },
    UnsupportedFileType {
        file_type: u32,
        expected: FileType,
    },
    LoadCommandsOutOfBounds {
        end: usize,
        file_len: usize,
    },
    TruncatedLoadCommand {
        offset: usize,
        file_len: usize,
    },
    InvalidLoadCommandSize {
        offset: usize,
        size: u32,
    },
    LoadCommandsSizeMismatch {
        consumed: u64,
        declared: u64,
    },
    UnsupportedLoadCommand {
        offset: usize,
        command: u32,
    },
    TruncatedSegment {
        offset: usize,
    },
    InvalidSectionTable {
        offset: usize,
    },
    InvalidString {
        offset: usize,
    },
    DataOutOfBounds {
        offset: usize,
        file_len: usize,
    },
    SegmentFileOutOfBounds {
        name: String,
        fileoff: u64,
        filesize: u64,
        file_len: usize,
    },
    SegmentAddressOverflow {
        name: String,
    },
    SegmentFileLargerThanMemory {
        name: String,
        filesize: u64,
        vmsize: u64,
    },
    UnsupportedProtection {
        name: String,
        protection: i32,
    },
    MissingTextSegment,
    DuplicateEntryPoint,
    MissingEntryPoint,
    UnsupportedTextFileOffset {
        fileoff: u64,
    },
    EntryOutOfBounds {
        entryoff: u64,
        text_filesize: u64,
    },
    EntryAddressOverflow,
}

impl fmt::Display for MachOError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::TooSmall { needed, found } => {
                write!(
                    f,
                    "file is too small for a Mach-O header: need {needed} bytes, found {found}"
                )
            }
            Self::BadMagic { magic } => write!(f, "not a 64-bit Mach-O file (magic 0x{magic:08x})"),
            Self::BigEndianNotSupported => write!(f, "big-endian Mach-O files are not supported"),
            Self::NoArm64Part { cpu_types } => {
                write!(
                    f,
                    "universal file without a part for ARM64; its CPU types are"
                )?;
                cpu_types
                    .iter()
                    .try_for_each(|cpu_type| write!(f, " 0x{cpu_type:08x}"))
            }
            Self::UniversalPartOutOfBounds {
                offset,
                size,
                file_len,
            } => {
                write!(
                    f,
                    "the ARM64 part of the universal file has {size} bytes at byte {offset}, which does not fit in the {file_len}-byte file"
                )
            }
            Self::UnsupportedCpuType { cpu_type } => {
                write!(f, "unsupported CPU type 0x{cpu_type:08x}; expected ARM64")
            }
            Self::UnsupportedFileType {
                file_type,
                expected,
            } => {
                let expected = match expected {
                    FileType::Executable => "MH_EXECUTE",
                    FileType::Dylib => "MH_DYLIB",
                };
                write!(
                    f,
                    "unsupported Mach-O file type {file_type}; expected {expected}"
                )
            }
            Self::LoadCommandsOutOfBounds { end, file_len } => {
                write!(
                    f,
                    "load commands end at byte {end}, past the {file_len}-byte file"
                )
            }
            Self::TruncatedLoadCommand { offset, file_len } => {
                write!(
                    f,
                    "truncated load command at byte {offset} (file length {file_len})"
                )
            }
            Self::InvalidLoadCommandSize { offset, size } => {
                write!(f, "invalid load command size {size} at byte {offset}")
            }
            Self::LoadCommandsSizeMismatch { consumed, declared } => {
                write!(
                    f,
                    "load command sizes total {consumed} bytes, but the header declares {declared}"
                )
            }
            Self::UnsupportedLoadCommand { offset, command } => {
                write!(
                    f,
                    "unsupported load command 0x{command:08x} at byte {offset}"
                )
            }
            Self::TruncatedSegment { offset } => {
                write!(f, "truncated LC_SEGMENT_64 command at byte {offset}")
            }
            Self::InvalidSectionTable { offset } => {
                write!(
                    f,
                    "section table does not fit in the LC_SEGMENT_64 command at byte {offset}"
                )
            }
            Self::InvalidString { offset } => {
                write!(f, "invalid path in the load command at byte {offset}")
            }
            Self::DataOutOfBounds { offset, file_len } => {
                write!(
                    f,
                    "the load command at byte {offset} points outside the {file_len}-byte file"
                )
            }
            Self::SegmentFileOutOfBounds {
                name,
                fileoff,
                filesize,
                file_len,
            } => {
                write!(
                    f,
                    "segment {name} file range [{fileoff}, {}) is outside the {file_len}-byte file",
                    fileoff.saturating_add(*filesize)
                )
            }
            Self::SegmentAddressOverflow { name } => {
                write!(f, "segment {name} virtual range overflows 64 bits")
            }
            Self::SegmentFileLargerThanMemory {
                name,
                filesize,
                vmsize,
            } => {
                write!(
                    f,
                    "segment {name} file size {filesize} exceeds its memory size {vmsize}"
                )
            }
            Self::UnsupportedProtection { name, protection } => {
                write!(
                    f,
                    "segment {name} has unsupported protection 0x{protection:x}"
                )
            }
            Self::MissingTextSegment => write!(f, "Mach-O file has no __TEXT segment"),
            Self::DuplicateEntryPoint => write!(f, "Mach-O file has more than one LC_MAIN command"),
            Self::MissingEntryPoint => {
                write!(f, "Mach-O file has no LC_MAIN command (entry point)")
            }
            Self::UnsupportedTextFileOffset { fileoff } => {
                write!(f, "unsupported __TEXT file offset {fileoff}; expected 0")
            }
            Self::EntryOutOfBounds {
                entryoff,
                text_filesize,
            } => {
                write!(
                    f,
                    "LC_MAIN entry offset 0x{entryoff:x} is outside the {text_filesize}-byte __TEXT segment"
                )
            }
            Self::EntryAddressOverflow => write!(f, "entry point address overflows 64 bits"),
        }
    }
}

impl std::error::Error for MachOError {}

/// One of the files in a universal file (`struct fat_arch` in `mach-o/fat.h`).
struct Part {
    cpu_type: u32,
    cpu_subtype: u32,
    offset: u64,
    size: u64,
}

/// The parts that a universal file lists at its start, whose numbers are big-endian. `None`
/// if it is another file, or the list is not all there.
fn universal_parts(start: &[u8]) -> Option<Vec<Part>> {
    let number = |bytes: &[u8]| {
        bytes
            .iter()
            .fold(0, |number, byte| number << 8 | u64::from(*byte))
    };
    let header = start.get(..FAT_HEADER_SIZE)?;
    let (entry_size, field) = match number(&header[..4]) as u32 {
        FAT_MAGIC => (FAT_ARCH_SIZE, 4),
        FAT_MAGIC_64 => (FAT_ARCH_64_SIZE, 8),
        _ => return None,
    };
    let count = number(&header[4..]) as usize;
    if !(1..=MOST_PARTS).contains(&count) {
        return None;
    }
    let list = start[FAT_HEADER_SIZE..].get(..count * entry_size)?;
    let parts = list.chunks_exact(entry_size).map(|entry| Part {
        cpu_type: number(&entry[..4]) as u32,
        cpu_subtype: number(&entry[4..8]) as u32,
        offset: number(&entry[8..8 + field]),
        size: number(&entry[8 + field..8 + 2 * field]),
    });
    Some(parts.collect())
}

/// Whether a file that starts like this is for macOS: a Mach-O file or a universal one.
pub fn is_mac_file(start: &[u8]) -> bool {
    start.starts_with(&MH_MAGIC_64.to_le_bytes()) || universal_parts(start).is_some()
}

/// Where the ARM64 code is: in one part of a universal file, or in the whole of any other.
/// xnu takes the part with the highest grade (`ml_grade_binary`). It prefers arm64e, which
/// comes last here because its pointers are not supported.
pub fn arm64_part(bytes: &[u8]) -> Result<Range<usize>, MachOError> {
    let Some(parts) = universal_parts(bytes) else {
        return Ok(0..bytes.len());
    };
    let grade = |part: &&Part| match part.cpu_subtype & !CPU_SUBTYPE_MASK {
        CPU_SUBTYPE_ARM64_V8 => 2,
        CPU_SUBTYPE_ARM64_ALL => 1,
        _ => 0,
    };
    let for_arm64 = parts.iter().filter(|part| part.cpu_type == CPU_TYPE_ARM64);
    let Some(part) = for_arm64.max_by_key(grade) else {
        let cpu_types = parts.iter().map(|part| part.cpu_type).collect();
        return Err(MachOError::NoArm64Part { cpu_types });
    };
    let end = part.offset.checked_add(part.size);
    match end {
        Some(end) if end <= bytes.len() as u64 => Ok(part.offset as usize..end as usize),
        _ => Err(MachOError::UniversalPartOutOfBounds {
            offset: part.offset,
            size: part.size,
            file_len: bytes.len(),
        }),
    }
}

/// Parse a program.
pub fn parse(bytes: &[u8]) -> Result<MachO, MachOError> {
    parse_file(bytes, FileType::Executable)
}

/// Parse a dynamic library.
pub fn parse_dylib(bytes: &[u8]) -> Result<MachO, MachOError> {
    parse_file(bytes, FileType::Dylib)
}

fn parse_file(bytes: &[u8], expected: FileType) -> Result<MachO, MachOError> {
    if bytes.len() < HEADER_SIZE {
        return Err(MachOError::TooSmall {
            needed: HEADER_SIZE,
            found: bytes.len(),
        });
    }

    let magic = read_u32(bytes, 0)?;
    if magic == MH_CIGAM_64 {
        return Err(MachOError::BigEndianNotSupported);
    }
    if magic != MH_MAGIC_64 {
        return Err(MachOError::BadMagic { magic });
    }

    let cpu_type = read_u32(bytes, 4)?;
    if cpu_type != CPU_TYPE_ARM64 {
        return Err(MachOError::UnsupportedCpuType { cpu_type });
    }

    let file_type = read_u32(bytes, 12)?;
    // Bundles are libraries that only dlopen loads.
    let is_expected = match expected {
        FileType::Executable => file_type == MH_EXECUTE,
        FileType::Dylib => matches!(file_type, MH_DYLIB | MH_BUNDLE),
    };
    if !is_expected {
        return Err(MachOError::UnsupportedFileType {
            file_type,
            expected,
        });
    }

    let ncmds = read_u32(bytes, 16)?;
    let sizeofcmds = read_u32(bytes, 20)?;
    let header_flags = read_u32(bytes, 24)?;
    let commands_end = HEADER_SIZE.checked_add(sizeofcmds as usize).ok_or(
        MachOError::LoadCommandsOutOfBounds {
            end: usize::MAX,
            file_len: bytes.len(),
        },
    )?;
    if commands_end > bytes.len() {
        return Err(MachOError::LoadCommandsOutOfBounds {
            end: commands_end,
            file_len: bytes.len(),
        });
    }

    let mut cursor = HEADER_SIZE;
    let mut segments = Vec::new();
    let mut entry_point = None;
    let mut install_name = None;
    let mut dylibs = Vec::new();
    let mut rpaths = Vec::new();
    let mut chained_fixups = None;
    let mut opcode_fixups = None;
    let mut exports_trie = None;
    let mut initializers = Vec::new();
    let mut interposing = Vec::new();
    let mut thread_locals = ThreadLocals::default();

    for _ in 0..ncmds {
        if cursor.checked_add(8).is_none_or(|end| end > commands_end) {
            return Err(MachOError::TruncatedLoadCommand {
                offset: cursor,
                file_len: bytes.len(),
            });
        }

        let command = read_u32(bytes, cursor)?;
        let command_size = read_u32(bytes, cursor + 4)?;
        if command_size < 8 || command_size % 8 != 0 {
            return Err(MachOError::InvalidLoadCommandSize {
                offset: cursor,
                size: command_size,
            });
        }

        let command_end = cursor
            .checked_add(command_size as usize)
            .filter(|end| *end <= commands_end)
            .ok_or(MachOError::TruncatedLoadCommand {
                offset: cursor,
                file_len: bytes.len(),
            })?;

        let require_size = |size: usize| {
            if (command_size as usize) < size {
                return Err(MachOError::TruncatedLoadCommand {
                    offset: cursor,
                    file_len: bytes.len(),
                });
            }
            Ok(())
        };

        match command {
            LC_SEGMENT_64 => {
                if command_size < SEGMENT_64_SIZE as u32 {
                    return Err(MachOError::TruncatedSegment { offset: cursor });
                }
                let segment = parse_segment(bytes, cursor, command_size, commands_end)?;
                parse_sections(
                    bytes,
                    cursor,
                    &segment,
                    &mut initializers,
                    &mut interposing,
                    &mut thread_locals,
                )?;
                segments.push(segment);
            }
            LC_MAIN => {
                require_size(ENTRY_POINT_SIZE)?;
                if entry_point.is_some() {
                    return Err(MachOError::DuplicateEntryPoint);
                }
                entry_point = Some((read_u64(bytes, cursor + 8)?, read_u64(bytes, cursor + 16)?));
            }
            // The runner does dyld's work itself, so the path is not used.
            LC_LOAD_DYLINKER => require_size(DYLINKER_SIZE)?,
            LC_ID_DYLIB => {
                require_size(DYLIB_SIZE)?;
                install_name = Some(read_command_string(bytes, cursor, command_end, DYLIB_SIZE)?);
            }
            LC_LOAD_DYLIB | LC_LOAD_WEAK_DYLIB | LC_REEXPORT_DYLIB | LC_LOAD_UPWARD_DYLIB => {
                require_size(DYLIB_SIZE)?;
                dylibs.push(DylibReference {
                    name: read_command_string(bytes, cursor, command_end, DYLIB_SIZE)?,
                    kind: match command {
                        LC_LOAD_WEAK_DYLIB => DylibKind::Weak,
                        LC_REEXPORT_DYLIB => DylibKind::Reexport,
                        LC_LOAD_UPWARD_DYLIB => DylibKind::Upward,
                        _ => DylibKind::Regular,
                    },
                });
            }
            LC_RPATH => {
                require_size(RPATH_SIZE)?;
                rpaths.push(read_command_string(bytes, cursor, command_end, RPATH_SIZE)?);
            }
            LC_DYLD_CHAINED_FIXUPS | LC_DYLD_EXPORTS_TRIE => {
                require_size(LINKEDIT_DATA_SIZE)?;
                let range = read_file_range(bytes, cursor, cursor + 8)?;
                if command == LC_DYLD_CHAINED_FIXUPS {
                    chained_fixups = range;
                } else {
                    exports_trie = range;
                }
            }
            LC_DYLD_INFO | LC_DYLD_INFO_ONLY => {
                require_size(DYLD_INFO_SIZE)?;
                let table = |offset: usize| {
                    read_file_range(bytes, cursor, cursor + offset).map(Option::unwrap_or_default)
                };
                opcode_fixups = Some(OpcodeFixups {
                    rebase: table(8)?,
                    bind: table(16)?,
                    weak_bind: table(24)?,
                    lazy_bind: table(32)?,
                });
                exports_trie = read_file_range(bytes, cursor, cursor + 40)?;
            }
            // LC_ROUTINES_64 names a library's -init function. Refuse what
            // would otherwise be left out without a word.
            LC_LAZY_LOAD_DYLIB | LC_ROUTINES_64 | LC_THREAD | LC_UNIXTHREAD => {
                return Err(MachOError::UnsupportedLoadCommand {
                    offset: cursor,
                    command,
                });
            }
            _ => {
                // Metadata commands such as UUID, build version, symbols and
                // code signature do not change the bytes the CPU runs.
            }
        }

        cursor = command_end;
    }

    if cursor != commands_end {
        return Err(MachOError::LoadCommandsSizeMismatch {
            consumed: (cursor - HEADER_SIZE) as u64,
            declared: sizeofcmds as u64,
        });
    }

    let text = segments
        .iter()
        .find(|segment| segment.name == "__TEXT")
        .ok_or(MachOError::MissingTextSegment)?;
    if text.fileoff != 0 {
        return Err(MachOError::UnsupportedTextFileOffset {
            fileoff: text.fileoff,
        });
    }
    let (entry, stack_size) = match (expected, entry_point) {
        (FileType::Dylib, _) => (None, 0),
        (FileType::Executable, None) => return Err(MachOError::MissingEntryPoint),
        (FileType::Executable, Some((entryoff, stack_size))) => {
            if entryoff >= text.filesize {
                return Err(MachOError::EntryOutOfBounds {
                    entryoff,
                    text_filesize: text.filesize,
                });
            }
            let entry = text
                .vmaddr
                .checked_add(entryoff)
                .ok_or(MachOError::EntryAddressOverflow)?;
            (Some(entry), stack_size)
        }
    };

    Ok(MachO {
        header_flags,
        segments,
        entry,
        stack_size,
        install_name,
        dylibs,
        rpaths,
        chained_fixups,
        opcode_fixups,
        exports_trie,
        initializers,
        interposing,
        thread_locals,
    })
}

/// Collect the sections that the loader needs: functions to call before
/// `main`, replacements for functions, and thread-local variables. The section table size was checked with
/// the segment.
fn parse_sections(
    bytes: &[u8],
    offset: usize,
    segment: &Segment,
    initializers: &mut Vec<InitializerSection>,
    interposing: &mut Vec<FileRange>,
    thread_locals: &mut ThreadLocals,
) -> Result<(), MachOError> {
    let invalid = MachOError::InvalidSectionTable { offset };
    let nsects = read_u32(bytes, offset + 64)? as usize;
    for index in 0..nsects {
        let section = offset + SEGMENT_64_SIZE + index * SECTION_64_SIZE;
        let address = read_u64(bytes, section + 32)?;
        let size = read_u64(bytes, section + 40)?;
        // Find the bytes through the address, as dyld does.
        let file_range = |entry_size: usize| {
            let start = address.checked_sub(segment.vmaddr)?;
            let end = start.checked_add(size)?;
            (size % entry_size as u64 == 0 && end <= segment.filesize).then_some(FileRange {
                offset: (segment.fileoff + start) as usize,
                size: size as usize,
            })
        };
        match read_u32(bytes, section + 64)? & SECTION_TYPE {
            S_MOD_INIT_FUNC_POINTERS => initializers.push(InitializerSection {
                kind: InitializerKind::Pointers,
                range: file_range(8).ok_or(invalid.clone())?,
            }),
            S_INIT_FUNC_OFFSETS => initializers.push(InitializerSection {
                kind: InitializerKind::Offsets,
                range: file_range(4).ok_or(invalid.clone())?,
            }),
            // dyld UnsafeHeader.cpp: most of these have only the name, and not the type.
            kind if kind == S_INTERPOSING
                || (section_name(bytes, section)? == b"__interpose"
                    && [&b"__DATA"[..], b"__AUTH"].iter().any(|name| {
                        section_name(bytes, section + 16).is_ok_and(|n| n.starts_with(name))
                    })) =>
            {
                interposing.push(file_range(16).ok_or(invalid.clone())?);
            }
            S_THREAD_LOCAL_VARIABLES => {
                let range = file_range(TLV_DESCRIPTOR_SIZE).ok_or(invalid.clone())?;
                thread_locals.descriptors.push(range);
            }
            kind @ (S_THREAD_LOCAL_REGULAR | S_THREAD_LOCAL_ZEROFILL) if size > 0 => {
                let alignment = 1u64.checked_shl(read_u32(bytes, section + 52)?);
                let alignment = alignment.filter(|alignment| *alignment <= MAX_TLV_ALIGNMENT);
                let in_segment = address >= segment.vmaddr
                    && address
                        .checked_add(size)
                        .is_some_and(|end| end <= segment.vmaddr + segment.vmsize);
                if thread_locals.size == 0 {
                    thread_locals.address = address;
                }
                // Data comes first, and the parts follow each other.
                let before = address.checked_sub(thread_locals.address);
                let (Some(alignment), Some(before), true) = (
                    alignment,
                    before.filter(|before| *before >= thread_locals.size),
                    in_segment,
                ) else {
                    return Err(invalid);
                };
                if kind == S_THREAD_LOCAL_REGULAR {
                    if file_range(1).is_none() || thread_locals.file_size != thread_locals.size {
                        return Err(invalid);
                    }
                    thread_locals.file_size = before + size;
                }
                thread_locals.size = before + size;
                thread_locals.alignment = thread_locals.alignment.max(alignment);
            }
            _ => {}
        }
    }
    Ok(())
}

/// A name of up to 16 bytes, of a section or, 16 bytes later, of its segment.
fn section_name(bytes: &[u8], offset: usize) -> Result<&[u8], MachOError> {
    let field = bytes
        .get(offset..offset + 16)
        .ok_or(MachOError::InvalidSectionTable { offset })?;
    Ok(field.split(|byte| *byte == 0).next().unwrap_or_default())
}

/// Read a load command's path. The word at `offset + 8` is its place in the
/// command, after the fixed fields, and it ends at a NUL or with the command.
fn read_command_string(
    bytes: &[u8],
    offset: usize,
    command_end: usize,
    fixed_size: usize,
) -> Result<String, MachOError> {
    let start = read_u32(bytes, offset + 8)? as usize;
    let text = bytes
        .get(offset..command_end)
        .and_then(|command| command.get(start..))
        .filter(|_| start >= fixed_size)
        .and_then(|text| text.split(|byte| *byte == 0).next())
        .filter(|text| !text.is_empty())
        .ok_or(MachOError::InvalidString { offset })?;
    String::from_utf8(text.to_vec()).map_err(|_| MachOError::InvalidString { offset })
}

/// Read a file offset and size pair. A size of zero means no data.
fn read_file_range(
    bytes: &[u8],
    command: usize,
    offset: usize,
) -> Result<Option<FileRange>, MachOError> {
    let start = read_u32(bytes, offset)? as usize;
    let size = read_u32(bytes, offset + 4)? as usize;
    if size == 0 {
        return Ok(None);
    }
    if start.checked_add(size).is_none_or(|end| end > bytes.len()) {
        return Err(MachOError::DataOutOfBounds {
            offset: command,
            file_len: bytes.len(),
        });
    }
    Ok(Some(FileRange {
        offset: start,
        size,
    }))
}

fn parse_segment(
    bytes: &[u8],
    offset: usize,
    command_size: u32,
    commands_end: usize,
) -> Result<Segment, MachOError> {
    let name_bytes = &bytes[offset + 8..offset + 24];
    let name = name_bytes
        .iter()
        .take_while(|byte| **byte != 0)
        .map(|byte| *byte as char)
        .collect::<String>();
    let vmaddr = read_u64(bytes, offset + 24)?;
    let vmsize = read_u64(bytes, offset + 32)?;
    let fileoff = read_u64(bytes, offset + 40)?;
    let filesize = read_u64(bytes, offset + 48)?;
    let maxprot_raw = read_i32(bytes, offset + 56)?;
    let initprot_raw = read_i32(bytes, offset + 60)?;
    let nsects = read_u32(bytes, offset + 64)?;
    let flags = read_u32(bytes, offset + 68)?;

    if vmaddr.checked_add(vmsize).is_none() {
        return Err(MachOError::SegmentAddressOverflow { name });
    }

    let file_end =
        fileoff
            .checked_add(filesize)
            .ok_or_else(|| MachOError::SegmentFileOutOfBounds {
                name: name.clone(),
                fileoff,
                filesize,
                file_len: bytes.len(),
            })?;
    if file_end > bytes.len() as u64 {
        return Err(MachOError::SegmentFileOutOfBounds {
            name,
            fileoff,
            filesize,
            file_len: bytes.len(),
        });
    }

    // Same rule as dyld's MachOFile::validSegments: only a zero-size
    // SG_NORELOC segment (such as __LLVM) may carry more file bytes than it
    // maps.
    if filesize > vmsize && (vmsize != 0 || flags & SG_NORELOC == 0) {
        return Err(MachOError::SegmentFileLargerThanMemory {
            name,
            filesize,
            vmsize,
        });
    }

    let section_table_size = (nsects as usize)
        .checked_mul(SECTION_64_SIZE)
        .and_then(|size| size.checked_add(SEGMENT_64_SIZE))
        .ok_or(MachOError::InvalidSectionTable { offset })?;
    if section_table_size > command_size as usize || offset + section_table_size > commands_end {
        return Err(MachOError::InvalidSectionTable { offset });
    }

    let maxprot = protection_byte(&name, maxprot_raw)?;
    let initprot = protection_byte(&name, initprot_raw)?;

    Ok(Segment {
        name,
        vmaddr,
        vmsize,
        fileoff,
        filesize,
        maxprot,
        initprot,
        flags,
    })
}

fn protection_byte(name: &str, raw: i32) -> Result<u8, MachOError> {
    if !(0..=7).contains(&raw) {
        return Err(MachOError::UnsupportedProtection {
            name: name.to_string(),
            protection: raw,
        });
    }
    Ok(raw as u8)
}

fn read_u32(bytes: &[u8], offset: usize) -> Result<u32, MachOError> {
    let slice = bytes
        .get(offset..offset + 4)
        .ok_or(MachOError::TruncatedLoadCommand {
            offset,
            file_len: bytes.len(),
        })?;
    Ok(u32::from_le_bytes(slice.try_into().expect("four bytes")))
}

fn read_u64(bytes: &[u8], offset: usize) -> Result<u64, MachOError> {
    let slice = bytes
        .get(offset..offset + 8)
        .ok_or(MachOError::TruncatedLoadCommand {
            offset,
            file_len: bytes.len(),
        })?;
    Ok(u64::from_le_bytes(slice.try_into().expect("eight bytes")))
}

fn read_i32(bytes: &[u8], offset: usize) -> Result<i32, MachOError> {
    let slice = bytes
        .get(offset..offset + 4)
        .ok_or(MachOError::TruncatedLoadCommand {
            offset,
            file_len: bytes.len(),
        })?;
    Ok(i32::from_le_bytes(slice.try_into().expect("four bytes")))
}
