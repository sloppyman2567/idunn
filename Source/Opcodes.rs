//! The older fixup format (`LC_DYLD_INFO`), which linkers use for programs
//! that support macOS versions before chained fixups.
//!
//! Small instruction streams walk over the pointers of an image. The rebase
//! stream lists pointers into the image itself. The bind, lazy bind and weak
//! bind streams list pointers to symbols. Mach-O's `loader.h` has the values.

use crate::fixups::{FixupError, Import, ImportSource, import_source};
use crate::macho::MachO;
use crate::reader::Reader;

const OPCODE_MASK: u8 = 0xf0;
const IMMEDIATE_MASK: u8 = 0x0f;
const TYPE_POINTER: u8 = 1;
const POINTER_SIZE: u64 = 8;

const REBASE_DONE: u8 = 0x00;
const REBASE_SET_TYPE: u8 = 0x10;
const REBASE_SET_SEGMENT_AND_OFFSET: u8 = 0x20;
const REBASE_ADD_ADDRESS: u8 = 0x30;
const REBASE_ADD_ADDRESS_SCALED: u8 = 0x40;
const REBASE_DO_IMMEDIATE_TIMES: u8 = 0x50;
const REBASE_DO_TIMES: u8 = 0x60;
const REBASE_DO_ADD_ADDRESS: u8 = 0x70;
const REBASE_DO_TIMES_SKIPPING: u8 = 0x80;

const BIND_DONE: u8 = 0x00;
const BIND_SET_ORDINAL_IMMEDIATE: u8 = 0x10;
const BIND_SET_ORDINAL: u8 = 0x20;
const BIND_SET_ORDINAL_SPECIAL: u8 = 0x30;
const BIND_SET_SYMBOL: u8 = 0x40;
const BIND_SET_TYPE: u8 = 0x50;
const BIND_SET_ADDEND: u8 = 0x60;
const BIND_SET_SEGMENT_AND_OFFSET: u8 = 0x70;
const BIND_ADD_ADDRESS: u8 = 0x80;
const BIND_DO: u8 = 0x90;
const BIND_DO_ADD_ADDRESS: u8 = 0xa0;
const BIND_DO_ADD_ADDRESS_SCALED: u8 = 0xb0;
const BIND_DO_TIMES_SKIPPING: u8 = 0xc0;
const SYMBOL_WEAK_IMPORT: u8 = 0x1;

const ENDS_EARLY: FixupError = FixupError::Malformed("fixup opcodes end early");

/// Which bind stream is read. They share their opcodes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Table {
    Regular,
    /// Function pointers that macOS may fill in at the first call. Every
    /// entry ends with a "done".
    Lazy,
    /// Symbols that all images share. A missing one is not an error: the
    /// pointer keeps what the other streams put there.
    Weak,
}

/// The place of the next pointer.
#[derive(Clone, Copy)]
struct Place {
    segment: Option<usize>,
    offset: u64,
}

impl Place {
    /// The pointer's bytes in `file`.
    fn slot<'a>(&self, image: &MachO, file: &'a mut [u8]) -> Result<&'a mut [u8], FixupError> {
        let segment = self
            .segment
            .and_then(|index| image.segments.get(index))
            .ok_or(FixupError::Malformed("fixup in an unknown segment"))?;
        let end = self.offset.checked_add(POINTER_SIZE);
        if end.is_none_or(|end| end > segment.filesize) {
            return Err(FixupError::Malformed("pointer outside its segment"));
        }
        // The parser checked that the segment is inside the file.
        let start = (segment.fileoff + self.offset) as usize;
        Ok(&mut file[start..start + POINTER_SIZE as usize])
    }

    /// Linkers go backwards with large numbers that wrap around.
    fn advance(&mut self, distance: u64) {
        self.offset = self.offset.wrapping_add(distance);
    }
}

/// Call `visit` for `count` pointers with `skip` bytes between them.
fn repeat(
    place: &mut Place,
    count: u64,
    skip: u64,
    mut visit: impl FnMut(&Place) -> Result<(), FixupError>,
) -> Result<(), FixupError> {
    let step = skip.wrapping_add(POINTER_SIZE);
    // Such a step could stay inside the segment for 2^64 rounds.
    if count > 1 && step > i64::MAX as u64 || count > 1 && step == 0 {
        return Err(FixupError::Malformed("repeated fixups go backwards"));
    }
    for _ in 0..count {
        visit(place)?;
        place.advance(step);
    }
    Ok(())
}

/// Add `slide` to every pointer in the rebase stream.
pub fn apply_rebases(
    opcodes: &[u8],
    image: &MachO,
    slide: u64,
    file: &mut [u8],
) -> Result<(), FixupError> {
    let mut reader = Reader::new(opcodes, 0);
    let mut kind = 0;
    let mut place = Place {
        segment: None,
        offset: 0,
    };
    while !reader.is_at_end() {
        let byte = reader.byte().ok_or(ENDS_EARLY)?;
        let immediate = byte & IMMEDIATE_MASK;
        let mut number = || reader.uleb128().ok_or(ENDS_EARLY);
        // How many pointers to change, and the distances around them.
        let (count, skip, after) = match byte & OPCODE_MASK {
            REBASE_DONE => break,
            REBASE_SET_TYPE => {
                kind = immediate;
                continue;
            }
            REBASE_SET_SEGMENT_AND_OFFSET => {
                place = Place {
                    segment: Some(immediate.into()),
                    offset: number()?,
                };
                continue;
            }
            REBASE_ADD_ADDRESS => {
                place.advance(number()?);
                continue;
            }
            REBASE_ADD_ADDRESS_SCALED => {
                place.advance(u64::from(immediate) * POINTER_SIZE);
                continue;
            }
            REBASE_DO_IMMEDIATE_TIMES => (u64::from(immediate), 0, 0),
            REBASE_DO_TIMES => (number()?, 0, 0),
            REBASE_DO_ADD_ADDRESS => (1, 0, number()?),
            REBASE_DO_TIMES_SKIPPING => (number()?, number()?, 0),
            _ => return Err(FixupError::Malformed("unknown rebase opcode")),
        };
        if kind != TYPE_POINTER {
            return Err(FixupError::Malformed("unsupported rebase type"));
        }
        repeat(&mut place, count, skip, |place| {
            let slot = place.slot(image, file)?;
            let value = u64::from_le_bytes((&*slot).try_into().expect("eight bytes"));
            slot.copy_from_slice(&value.wrapping_add(slide).to_le_bytes());
            Ok(())
        })?;
        place.advance(after);
    }
    Ok(())
}

/// List the symbols a bind stream uses, in the order `apply_binds` expects
/// their addresses.
pub fn imports(opcodes: &[u8], table: Table) -> Result<Vec<Import<'_>>, FixupError> {
    let mut imports = Vec::new();
    walk_binds(opcodes, table, |import, _, _, _| {
        imports.extend(import);
        Ok(())
    })?;
    Ok(imports)
}

/// Write the address of each import to the pointers that use it. `None`
/// leaves them alone.
pub fn apply_binds(
    opcodes: &[u8],
    table: Table,
    image: &MachO,
    targets: &[Option<u64>],
    file: &mut [u8],
) -> Result<(), FixupError> {
    let mut targets = targets.iter();
    let mut target = None;
    walk_binds(opcodes, table, |import, place, count, skip| {
        if import.is_some() {
            target = *targets.next().expect("one target for each import");
        }
        repeat(place, count, skip, |place| {
            let slot = place.slot(image, file)?;
            if let Some(address) = target {
                slot.copy_from_slice(&address.to_le_bytes());
            }
            Ok(())
        })
    })
}

/// Run a bind stream. `bind` gets the import if it is not the one of the
/// call before, the place of the first pointer, which it moves on, the number
/// of pointers and the bytes between them.
fn walk_binds<'a>(
    opcodes: &'a [u8],
    table: Table,
    mut bind: impl FnMut(Option<Import<'a>>, &mut Place, u64, u64) -> Result<(), FixupError>,
) -> Result<(), FixupError> {
    let mut reader = Reader::new(opcodes, 0);
    let mut kind = if table == Table::Lazy {
        TYPE_POINTER
    } else {
        0
    };
    let mut source = match table {
        Table::Weak => ImportSource::Weak,
        _ => ImportSource::ThisImage,
    };
    let mut symbol = None;
    let mut weak_import = false;
    let mut addend = 0;
    let mut changed = true;
    let mut place = Place {
        segment: None,
        offset: 0,
    };
    while !reader.is_at_end() {
        let byte = reader.byte().ok_or(ENDS_EARLY)?;
        let immediate = byte & IMMEDIATE_MASK;
        let (count, skip, after) = match byte & OPCODE_MASK {
            BIND_DONE if table == Table::Lazy => continue,
            BIND_DONE => break,
            opcode @ (BIND_SET_ORDINAL_IMMEDIATE | BIND_SET_ORDINAL | BIND_SET_ORDINAL_SPECIAL) => {
                let ordinal = match opcode {
                    BIND_SET_ORDINAL => reader
                        .uleb128()
                        .and_then(|ordinal| i32::try_from(ordinal).ok())
                        .ok_or(FixupError::Malformed("bad library ordinal"))?,
                    // The special ones are the low bits of a negative number.
                    BIND_SET_ORDINAL_SPECIAL if immediate != 0 => {
                        i32::from((OPCODE_MASK | immediate) as i8)
                    }
                    _ => i32::from(immediate),
                };
                source = import_source(ordinal)?;
                changed = true;
                continue;
            }
            BIND_SET_SYMBOL => {
                let name = reader.string().ok_or(ENDS_EARLY)?;
                symbol = Some(
                    std::str::from_utf8(name)
                        .map_err(|_| FixupError::Malformed("bad symbol name"))?,
                );
                weak_import = immediate & SYMBOL_WEAK_IMPORT != 0;
                changed = true;
                continue;
            }
            BIND_SET_TYPE => {
                kind = immediate;
                continue;
            }
            BIND_SET_ADDEND => {
                addend = reader.sleb128().ok_or(ENDS_EARLY)? as u64;
                changed = true;
                continue;
            }
            BIND_SET_SEGMENT_AND_OFFSET => {
                place = Place {
                    segment: Some(immediate.into()),
                    offset: reader.uleb128().ok_or(ENDS_EARLY)?,
                };
                continue;
            }
            BIND_ADD_ADDRESS => {
                place.advance(reader.uleb128().ok_or(ENDS_EARLY)?);
                continue;
            }
            BIND_DO => (1, 0, 0),
            BIND_DO_ADD_ADDRESS => (1, 0, reader.uleb128().ok_or(ENDS_EARLY)?),
            BIND_DO_ADD_ADDRESS_SCALED => (1, 0, u64::from(immediate) * POINTER_SIZE),
            BIND_DO_TIMES_SKIPPING => (
                reader.uleb128().ok_or(ENDS_EARLY)?,
                reader.uleb128().ok_or(ENDS_EARLY)?,
                0,
            ),
            // 0xd0 is the chain format of early arm64e programs.
            _ => return Err(FixupError::Malformed("unknown bind opcode")),
        };
        if kind != TYPE_POINTER {
            return Err(FixupError::Malformed("unsupported bind type"));
        }
        let symbol = symbol.ok_or(FixupError::Malformed("bind without a symbol"))?;
        let import = std::mem::take(&mut changed).then_some(Import {
            symbol,
            source,
            weak_import,
            addend,
        });
        bind(import, &mut place, count, skip)?;
        place.advance(after);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::macho::Segment;

    /// The number of pointers in the test image's only segment.
    const COUNT: usize = 8;

    fn image() -> MachO {
        MachO {
            header_flags: 0,
            segments: vec![Segment {
                name: "__TEXT".to_string(),
                vmaddr: 0,
                vmsize: 0x4000,
                fileoff: 0,
                filesize: COUNT as u64 * POINTER_SIZE,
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

    fn pointers(file: &[u8]) -> Vec<u64> {
        file.chunks_exact(8)
            .map(|pointer| u64::from_le_bytes(pointer.try_into().expect("eight bytes")))
            .collect()
    }

    fn rebase(opcodes: &[u8]) -> Result<Vec<u64>, FixupError> {
        let mut file = vec![0; COUNT * 8];
        apply_rebases(opcodes, &image(), 1, &mut file).map(|()| pointers(&file))
    }

    #[test]
    fn runs_every_rebase_opcode() {
        // Pointer type, segment 0 offset 8, then two in a row.
        assert_eq!(
            rebase(&[0x11, 0x20, 8, 0x52]),
            Ok(vec![0, 1, 1, 0, 0, 0, 0, 0])
        );
        // One and 8 bytes on, two in a row, one pointer on, one more.
        assert_eq!(
            rebase(&[0x11, 0x20, 0, 0x70, 8, 0x60, 2, 0x41, 0x51, 0]),
            Ok(vec![1, 0, 1, 1, 0, 1, 0, 0])
        );
        // Three with 8 bytes between them, which ends at offset 48. Then 40
        // back, as a number that wraps around, and one more.
        let mut opcodes = vec![0x11, 0x20, 0, 0x80, 3, 8, 0x30];
        opcodes.extend([0xd8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1]);
        opcodes.push(0x51);
        assert_eq!(rebase(&opcodes), Ok(vec![1, 1, 1, 0, 1, 0, 0, 0]));
    }

    #[test]
    fn rejects_damaged_rebases() {
        for opcodes in [
            &[0x20, 0, 0x51][..],      // no type
            &[0x11, 0x51],             // no segment
            &[0x11, 0x21, 0, 0x51],    // no such segment
            &[0x11, 0x20, 57, 0x51],   // ends after the segment
            &[0x11, 0x20, 0, 0x60, 9], // one too many
            &[0x11, 0x20, 0x80],       // a number without an end
            &[0x11, 0x20, 0, 0x90],    // unknown opcode
        ] {
            let result = rebase(opcodes);
            assert!(
                matches!(result, Err(FixupError::Malformed(_))),
                "{opcodes:x?}: {result:?}"
            );
        }
        // The largest count with a step of zero must not run forever.
        let mut endless = vec![0x11, 0x20, 0, 0x80];
        endless.extend([0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1]);
        endless.extend([0xf8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1]);
        assert!(rebase(&endless).is_err());
    }

    fn bind(opcodes: &[u8], table: Table, targets: &[Option<u64>]) -> Vec<u64> {
        let mut file = vec![0; COUNT * 8];
        apply_binds(opcodes, table, &image(), targets, &mut file).expect("binds should apply");
        pointers(&file)
    }

    #[test]
    fn runs_every_bind_opcode() {
        let opcodes = [
            0x11, 0x41, b'_', b'a', 0, 0x51, 0x70, 0, // library 1, weak import "_a", offset 0
            0x90, 0xa0, 8, // two, then 8 bytes on
            0x20, 0x90, 1, 0x40, b'_', b'b', 0, 0x60, 0x7c, // library 144, "_b" - 4
            0xb1, 0x3e, 0xc0, 2, 0, // one, a pointer on, flat lookup, two in a row
            0, 0x90, // done; the rest is padding
        ];
        let import = |symbol, source, weak_import, addend: i64| Import {
            symbol,
            source,
            weak_import,
            addend: addend as u64,
        };
        assert_eq!(
            imports(&opcodes, Table::Regular),
            Ok(vec![
                import("_a", ImportSource::Library(1), true, 0),
                import("_b", ImportSource::Library(144), false, -4),
                import("_b", ImportSource::Flat, false, -4),
            ])
        );
        assert_eq!(
            bind(&opcodes, Table::Regular, &[Some(5), Some(6), Some(7)]),
            [5, 5, 0, 6, 0, 7, 7, 0]
        );
    }

    #[test]
    fn lazy_and_weak_tables_have_their_own_defaults() {
        // Each entry ends with a "done", and there is no type.
        let lazy = [
            0x70, 0, 0x11, 0x40, b'a', 0, 0x90, 0, 0x70, 8, 0x12, 0x40, b'b', 0, 0x90, 0,
        ];
        assert_eq!(
            bind(&lazy, Table::Lazy, &[Some(3), Some(4)]),
            [3, 4, 0, 0, 0, 0, 0, 0]
        );
        // There is no library, and a missing symbol leaves the pointer alone.
        let weak = [0x40, b'a', 0, 0x51, 0x70, 8, 0x90, 0x40, b'b', 0, 0x90, 0];
        let imports = imports(&weak, Table::Weak).expect("weak binds are valid");
        assert!(
            imports
                .iter()
                .all(|import| import.source == ImportSource::Weak)
        );
        assert_eq!(
            bind(&weak, Table::Weak, &[None, Some(9)]),
            [0, 0, 9, 0, 0, 0, 0, 0]
        );
    }
}
