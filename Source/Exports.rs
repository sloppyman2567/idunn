//! Symbol lookup in a Mach-O exports trie (`LC_DYLD_EXPORTS_TRIE`).
//!
//! Each node starts with the size of its export data, zero for none, followed
//! by that data, a child count, and for each child the next characters of the
//! symbol name and the child's offset in the trie.

use crate::reader::Reader;

const KIND_MASK: u64 = 0x03;
const KIND_REGULAR: u64 = 0x00;
const KIND_THREAD_LOCAL: u64 = 0x01;
const KIND_ABSOLUTE: u64 = 0x02;
const WEAK_DEFINITION: u64 = 0x04;
const REEXPORT: u64 = 0x08;
const KNOWN_FLAGS: u64 = KIND_MASK | WEAK_DEFINITION | REEXPORT;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Export {
    /// An offset from the Mach-O header.
    Offset { offset: u64, weak: bool },
    /// A value that does not move with the image.
    Absolute { value: u64, weak: bool },
    /// The symbol comes from another library. `ordinal` counts the image's
    /// libraries from 1, and `name` is empty when the name stays the same.
    Reexport { ordinal: u64, name: String },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportError {
    /// The trie does not follow the format.
    Malformed,
    /// Resolver functions and function variants, which pick an address by
    /// running code or checking the CPU.
    UnsupportedFlags(u64),
}

/// Find `symbol` in a trie. `Ok(None)` means the image does not export it.
pub fn find(trie: &[u8], symbol: &str) -> Result<Option<Export>, ExportError> {
    let mut rest = symbol.as_bytes();
    let mut node = 0;
    loop {
        let mut reader = Reader::new(trie, node);
        let size = length(&mut reader)?;
        let data = reader.take(size).ok_or(ExportError::Malformed)?;
        if rest.is_empty() {
            return if data.is_empty() {
                Ok(None)
            } else {
                decode(data).map(Some)
            };
        }

        let children = reader.byte().ok_or(ExportError::Malformed)?;
        let mut next = None;
        for _ in 0..children {
            let edge = reader.string().ok_or(ExportError::Malformed)?;
            let child = length(&mut reader)?;
            // An empty edge would let a damaged trie loop forever.
            if edge.is_empty() {
                return Err(ExportError::Malformed);
            }
            if let Some(tail) = rest.strip_prefix(edge) {
                next = Some((child, tail));
                break;
            }
        }
        let Some((child, tail)) = next else {
            return Ok(None);
        };
        node = child;
        rest = tail;
    }
}

/// A size or offset in the trie.
fn length(reader: &mut Reader) -> Result<usize, ExportError> {
    reader
        .uleb128()
        .and_then(|value| usize::try_from(value).ok())
        .ok_or(ExportError::Malformed)
}

fn decode(data: &[u8]) -> Result<Export, ExportError> {
    let mut reader = Reader::new(data, 0);
    let flags = reader.uleb128().ok_or(ExportError::Malformed)?;
    if flags & !KNOWN_FLAGS != 0 {
        return Err(ExportError::UnsupportedFlags(flags));
    }
    if flags & REEXPORT != 0 {
        let ordinal = reader.uleb128().ok_or(ExportError::Malformed)?;
        let name = reader.string().ok_or(ExportError::Malformed)?;
        let name = String::from_utf8(name.to_vec());
        return Ok(Export::Reexport {
            ordinal,
            name: name.map_err(|_| ExportError::Malformed)?,
        });
    }
    let value = reader.uleb128().ok_or(ExportError::Malformed)?;
    let weak = flags & WEAK_DEFINITION != 0;
    match flags & KIND_MASK {
        // A thread-local export is the address of its descriptor.
        KIND_REGULAR | KIND_THREAD_LOCAL => Ok(Export::Offset {
            offset: value,
            weak,
        }),
        KIND_ABSOLUTE => Ok(Export::Absolute { value, weak }),
        _ => Err(ExportError::UnsupportedFlags(flags)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // "_a" at offset 0x10 and "_ab" re-exported from library 1 as "_x".
    const TRIE: [u8; 25] = [
        0, 1, b'_', b'a', 0, 6, // root
        2, 0, 0x10, 1, b'b', 0, 13, // "_a"
        5, 8, 1, b'_', b'x', 0, 0, // "_ab"
        0, 0, 0, 0, 0,
    ];

    #[test]
    fn finds_exports_and_rejects_other_names() {
        assert_eq!(
            find(&TRIE, "_a"),
            Ok(Some(Export::Offset {
                offset: 0x10,
                weak: false
            }))
        );
        assert_eq!(
            find(&TRIE, "_ab"),
            Ok(Some(Export::Reexport {
                ordinal: 1,
                name: "_x".to_string()
            }))
        );
        for name in ["", "_", "_b", "_abc"] {
            assert_eq!(find(&TRIE, name), Ok(None), "{name:?}");
        }
    }

    #[test]
    fn rejects_damaged_tries() {
        assert_eq!(find(&[], "_a"), Err(ExportError::Malformed));
        assert_eq!(find(&TRIE[..12], "_ab"), Err(ExportError::Malformed));
        // A child that points back at its parent through an empty edge.
        assert_eq!(find(&[0, 1, 0, 0], "_a"), Err(ExportError::Malformed));
        // A resolver function (flag 0x10).
        assert_eq!(
            find(&[0, 1, b'a', 0, 5, 3, 0x10, 1, 2, 0], "a"),
            Err(ExportError::UnsupportedFlags(0x10))
        );
    }
}
