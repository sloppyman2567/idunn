//! Chained fixups (`LC_DYLD_CHAINED_FIXUPS`): the pointers in an image that
//! need its load address or the address of a symbol.
//!
//! The pointers of a page form a chain. Each one holds the distance to the
//! next and either a target in the same image (rebase) or the index of an
//! import (bind). The structures are in dyld's `mach-o/fixup-chains.h`.

use crate::macho::{MachO, Segment};

const IMPORT: u32 = 1;
const IMPORT_ADDEND: u32 = 2;
const IMPORT_ADDEND64: u32 = 3;
const PTR_64: u16 = 2; // a rebase target is an unslid address
const PTR_64_OFFSET: u16 = 6; // a rebase target is an offset from the header
const PAGE_START_NONE: u16 = 0xffff;
const PAGE_START_MULTI: u16 = 0x8000; // used by 32-bit formats only
const SEGMENT_STARTS_SIZE: usize = 22;
// Both 64-bit formats count the distance to the next pointer in 4-byte steps.
const STRIDE: u64 = 4;

/// Where an import is looked up.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImportSource {
    /// The image's library with this number, counted from 1.
    Library(usize),
    ThisImage,
    MainExecutable,
    /// The first loaded image that exports the symbol.
    Flat,
    /// The one definition all images share, such as a C++ inline function.
    Weak,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Import<'a> {
    pub symbol: &'a str,
    pub source: ImportSource,
    /// Bind to address 0 if the symbol is missing.
    pub weak_import: bool,
    pub addend: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FixupError {
    Malformed(&'static str),
    UnsupportedImportFormat(u32),
    UnsupportedPointerFormat(u16),
    UnsupportedOrdinal(i32),
}

/// The meaning of a library ordinal.
pub fn import_source(ordinal: i32) -> Result<ImportSource, FixupError> {
    match ordinal {
        1.. => Ok(ImportSource::Library(ordinal as usize)),
        0 => Ok(ImportSource::ThisImage),
        -1 => Ok(ImportSource::MainExecutable),
        -2 => Ok(ImportSource::Flat),
        -3 => Ok(ImportSource::Weak),
        other => Err(FixupError::UnsupportedOrdinal(other)),
    }
}

/// Read the import table of a chained fixups blob.
pub fn imports(blob: &[u8]) -> Result<Vec<Import<'_>>, FixupError> {
    if u32_at(blob, 0)? != 0 {
        return Err(FixupError::Malformed("unknown version"));
    }
    let imports_offset = u32_at(blob, 8)? as usize;
    let symbols_offset = u32_at(blob, 12)? as usize;
    let count = u32_at(blob, 16)? as usize;
    let format = u32_at(blob, 20)?;
    if u32_at(blob, 24)? != 0 {
        return Err(FixupError::Malformed("compressed symbol names"));
    }
    let entry_size = match format {
        IMPORT => 4,
        IMPORT_ADDEND => 8,
        IMPORT_ADDEND64 => 16,
        other => return Err(FixupError::UnsupportedImportFormat(other)),
    };
    // The count is not trusted for an allocation until the table fits.
    let table = count
        .checked_mul(entry_size)
        .and_then(|size| imports_offset.checked_add(size))
        .and_then(|end| blob.get(imports_offset..end))
        .ok_or(FixupError::Malformed("import table out of range"))?;
    let symbols = blob
        .get(symbols_offset..)
        .ok_or(FixupError::Malformed("symbol names out of range"))?;

    table
        .chunks_exact(entry_size)
        .map(|entry| {
            let (ordinal, weak_import, name, addend) = if format == IMPORT_ADDEND64 {
                let word = u64_at(entry, 0)?;
                let ordinal = match word as u16 {
                    special @ 0xfff1.. => i32::from(special as i16),
                    ordinal => i32::from(ordinal),
                };
                (
                    ordinal,
                    word >> 16 & 1 != 0,
                    (word >> 32) as usize,
                    u64_at(entry, 8)?,
                )
            } else {
                let word = u32_at(entry, 0)?;
                let ordinal = match word as u8 {
                    special @ 0xf1.. => i32::from(special as i8),
                    ordinal => i32::from(ordinal),
                };
                let addend = if format == IMPORT_ADDEND {
                    i64::from(u32_at(entry, 4)? as i32) as u64
                } else {
                    0
                };
                (ordinal, word >> 8 & 1 != 0, (word >> 9) as usize, addend)
            };
            let source = import_source(ordinal)?;
            let symbol = symbols
                .get(name..)
                .and_then(|name| {
                    let end = name.iter().position(|byte| *byte == 0)?;
                    std::str::from_utf8(&name[..end]).ok()
                })
                .ok_or(FixupError::Malformed("bad symbol name"))?;
            Ok(Import {
                symbol,
                source,
                weak_import,
                addend,
            })
        })
        .collect()
}

/// Write the final pointers into `file`, a copy of the image's bytes.
///
/// `slide` is the load address minus the preferred address, and `targets`
/// has the address of each import with its addend added.
pub fn apply(
    blob: &[u8],
    image: &MachO,
    slide: u64,
    targets: &[u64],
    file: &mut [u8],
) -> Result<(), FixupError> {
    let starts_offset = u32_at(blob, 4)? as usize;
    let starts = blob
        .get(starts_offset..)
        .ok_or(FixupError::Malformed("chain starts out of range"))?;
    let segment_count = u32_at(starts, 0)? as usize;
    if segment_count > image.segments.len() {
        return Err(FixupError::Malformed("too many segments"));
    }
    for (index, segment) in image.segments.iter().take(segment_count).enumerate() {
        let info_offset = u32_at(starts, 4 + index * 4)? as usize;
        if info_offset == 0 {
            continue;
        }
        let info = starts
            .get(info_offset..)
            .ok_or(FixupError::Malformed("segment starts out of range"))?;
        apply_segment(info, image, segment, slide, targets, file)?;
    }
    Ok(())
}

fn apply_segment(
    info: &[u8],
    image: &MachO,
    segment: &Segment,
    slide: u64,
    targets: &[u64],
    file: &mut [u8],
) -> Result<(), FixupError> {
    let page_size = u64::from(u16_at(info, 4)?);
    let format = u16_at(info, 6)?;
    let segment_offset = u64_at(info, 8)?;
    let page_count = usize::from(u16_at(info, 20)?);
    if page_count == 0 {
        return Ok(());
    }
    if page_size != 0x1000 && page_size != 0x4000 {
        return Err(FixupError::Malformed("bad page size"));
    }
    // What a rebase target has to be added to.
    let base = match format {
        PTR_64 => slide,
        PTR_64_OFFSET => image.header_address().wrapping_add(slide),
        other => return Err(FixupError::UnsupportedPointerFormat(other)),
    };
    if segment.vmaddr.wrapping_sub(image.header_address()) != segment_offset {
        return Err(FixupError::Malformed("segment offset does not match"));
    }
    // The parser checked that this range is inside the file.
    let start = segment.fileoff as usize;
    let data = &mut file[start..start + segment.filesize as usize];

    for page in 0..page_count {
        let first = u16_at(info, SEGMENT_STARTS_SIZE + page * 2)?;
        if first == PAGE_START_NONE {
            continue;
        }
        if first & PAGE_START_MULTI != 0 {
            return Err(FixupError::Malformed("bad page start"));
        }
        let mut at = page as u64 * page_size + u64::from(first);
        loop {
            let slot = usize::try_from(at)
                .ok()
                .and_then(|at| data.get_mut(at..at.checked_add(8)?))
                .ok_or(FixupError::Malformed("pointer outside its segment"))?;
            let raw = u64_at(slot, 0)?;
            let value = if raw >> 63 != 0 {
                let target = targets
                    .get((raw & 0xff_ffff) as usize)
                    .ok_or(FixupError::Malformed("import index out of range"))?;
                target.wrapping_add(raw >> 24 & 0xff)
            } else {
                let top_byte = (raw >> 36 & 0xff) << 56;
                (raw & 0xf_ffff_ffff).wrapping_add(base) | top_byte
            };
            slot.copy_from_slice(&value.to_le_bytes());

            let next = raw >> 51 & 0xfff;
            if next == 0 {
                break;
            }
            at += next * STRIDE;
        }
    }
    Ok(())
}

fn field<const N: usize>(bytes: &[u8], offset: usize) -> Result<[u8; N], FixupError> {
    offset
        .checked_add(N)
        .and_then(|end| bytes.get(offset..end))
        .map(|field| field.try_into().expect("the slice has N bytes"))
        .ok_or(FixupError::Malformed("data out of range"))
}

fn u16_at(bytes: &[u8], offset: usize) -> Result<u16, FixupError> {
    field(bytes, offset).map(u16::from_le_bytes)
}

fn u32_at(bytes: &[u8], offset: usize) -> Result<u32, FixupError> {
    field(bytes, offset).map(u32::from_le_bytes)
}

fn u64_at(bytes: &[u8], offset: usize) -> Result<u64, FixupError> {
    field(bytes, offset).map(u64::from_le_bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::macho::MachO;

    const HEADER: u64 = 0x1_0000_0000;

    /// An image with one 32-byte segment at the start of its file.
    fn image() -> MachO {
        MachO {
            header_flags: 0,
            segments: vec![Segment {
                name: "__TEXT".to_string(),
                vmaddr: HEADER,
                vmsize: 0x4000,
                fileoff: 0,
                filesize: 32,
                maxprot: 3,
                initprot: 3,
                flags: 0,
            }],
            entry: None,
            stack_size: 0,
            install_name: None,
            dylibs: Vec::new(),
            rpaths: Vec::new(),
            chained_fixups: None,
            opcode_fixups: None,
            exports_trie: None,
            initializers: Vec::new(),
            interposing: Vec::new(),
            thread_locals: Default::default(),
        }
    }

    /// Chain starts for one page whose first pointer is at `first`.
    fn starts(format: u16, first: u16) -> Vec<u8> {
        let mut blob = Vec::new();
        for word in [0u32, 28, 0, 0, 0, IMPORT, 0, 1, 8, 24] {
            blob.extend(word.to_le_bytes());
        }
        blob.extend(0x4000u16.to_le_bytes());
        blob.extend(format.to_le_bytes());
        blob.extend(0u64.to_le_bytes());
        blob.extend(0u32.to_le_bytes());
        blob.extend(1u16.to_le_bytes());
        blob.extend(first.to_le_bytes());
        blob
    }

    fn file(pointers: [u64; 4]) -> Vec<u8> {
        pointers
            .iter()
            .flat_map(|word| word.to_le_bytes())
            .collect()
    }

    #[test]
    fn follows_a_chain_in_both_pointer_formats() {
        let next = |bytes: u64| (bytes / STRIDE) << 51;
        let bind = 1 << 63 | 3 << 24 | 1; // import 1, addend 3
        for (format, target) in [(PTR_64, HEADER + 0x10), (PTR_64_OFFSET, 0x10)] {
            let rebase = target | 0x80 << 36 | next(16);
            let mut bytes = file([7, rebase, 7, bind]);
            apply(
                &starts(format, 8),
                &image(),
                0x4000,
                &[1, 0x500],
                &mut bytes,
            )
            .expect("chain should apply");
            let moved = 0x80 << 56 | (HEADER + 0x4010);
            assert_eq!(bytes, file([7, moved, 7, 0x503]), "format {format}");
        }
    }

    #[test]
    fn rejects_damaged_chains() {
        let run = |format, first, pointers| {
            apply(
                &starts(format, first),
                &image(),
                0,
                &[1],
                &mut file(pointers),
            )
        };
        // The next pointer, the first pointer and an import out of range.
        for result in [
            run(PTR_64, 24, [0, 0, 0, 1 << 51]),
            run(PTR_64, 28, [0; 4]),
            run(PTR_64, 0, [1 << 63 | 1, 0, 0, 0]),
        ] {
            assert!(
                matches!(result, Err(FixupError::Malformed(_))),
                "{result:?}"
            );
        }
        assert_eq!(
            run(1, 0, [0; 4]),
            Err(FixupError::UnsupportedPointerFormat(1))
        );
        assert_eq!(run(PTR_64, PAGE_START_NONE, [9; 4]), Ok(()));
    }

    #[test]
    fn reads_every_import_format() {
        let table = |format: u32, entry: &[u8]| {
            let names = 28 + entry.len() as u32;
            let mut blob = Vec::new();
            for word in [0u32, 0, 28, names, 1, format, 0] {
                blob.extend(word.to_le_bytes());
            }
            blob.extend(entry);
            blob.extend(b"\0_a\0");
            // Leaked so that the imports can point into it.
            imports(blob.leak())
        };
        let import = |source, addend| {
            Ok(vec![Import {
                symbol: "_a",
                source,
                weak_import: true,
                addend,
            }])
        };
        let word = |ordinal: u32| 1 << 9 | 1 << 8 | ordinal;

        assert_eq!(
            table(IMPORT, &word(2).to_le_bytes()),
            import(ImportSource::Library(2), 0)
        );
        let mut entry = word(0xfd).to_le_bytes().to_vec();
        entry.extend((-8i32).to_le_bytes());
        assert_eq!(
            table(IMPORT_ADDEND, &entry),
            import(ImportSource::Weak, 8u64.wrapping_neg())
        );
        let mut entry = (1u64 << 32 | 1 << 16 | 0xfffe).to_le_bytes().to_vec();
        entry.extend((1u64 << 40).to_le_bytes());
        assert_eq!(
            table(IMPORT_ADDEND64, &entry),
            import(ImportSource::Flat, 1 << 40)
        );
        assert_eq!(
            table(4, &entry),
            Err(FixupError::UnsupportedImportFormat(4))
        );
    }
}
