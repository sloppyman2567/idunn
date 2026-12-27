//! Stand-ins for functions, variables and classes that no library has.
//!
//! Every missing symbol gets a slot of its own in the guest's memory. For
//! `Missing::StopWhenUsed` the slots are never mapped, so any use faults. For
//! `Missing::Stub` they are data:
//!
//! - A class is a real one below NSObject, without any methods. Messages that
//!   nobody understands come from Foundation to `Process::missing_message`.
//! - Anything else looks like a constant that holds a string, its own name.
//!   Many constants of Apple are strings that programs only compare. A symbol
//!   does not tell if it is a function, but a call of one faults, because the
//!   slots are not code, and `Process::fault` answers it with zero.

use std::collections::HashMap;

/// Where the slots are. Each symbol gets some space, because programs also use
/// addresses inside a variable.
const START: u64 = 0x7e_0000_0000;
const SLOT_SIZE: u64 = 256;

const CLASS_PREFIX: &str = "_OBJC_CLASS_$_";
const METACLASS_PREFIX: &str = "_OBJC_METACLASS_$_";
const IVAR_PREFIX: &str = "_OBJC_IVAR_$_";

// The parts of a class's slot: `struct objc_class` and `struct class_data` in
// Source/LibObjc/Runtime.h, for the class and for its metaclass.
const CLASS_SIZE: u64 = 40;
const METACLASS: u64 = CLASS_SIZE;
const CLASS_DATA: u64 = 2 * CLASS_SIZE;
const CLASS_DATA_SIZE: u64 = 72;
const METACLASS_DATA: u64 = CLASS_DATA + CLASS_DATA_SIZE;
const DATA_META: u64 = 1;
/// An object with nothing but its class.
const OBJECT_SIZE: u64 = 8;
// The parts of a constant's slot: a pointer to the string behind it.
const STRING: u64 = 64;
/// What clang writes into a constant string of ASCII.
const ASCII_STRING: u64 = 0x7c8;

/// Functions that programs do not expect to come back from.
const NEVER_RETURN: [&str; 6] = [
    "___cxa_bad_cast",
    "___cxa_pure_virtual",
    "___cxa_rethrow",
    "___cxa_throw",
    "__ZSt9terminatev",
    "_swift_unexpectedError",
];

/// What to do about libraries and symbols that are not there.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Missing {
    /// Do not start the program, like dyld.
    Refuse,
    /// Start it, and stop when it uses something that is missing.
    StopWhenUsed,
    /// Start it, name what it uses, and go on as well as possible.
    Stub,
}

impl Missing {
    const OPTIONS: [(&str, Self); 2] = [
        ("--allow-missing", Self::StopWhenUsed),
        ("--stub-missing", Self::Stub),
    ];

    pub fn from_option(option: &str) -> Option<Self> {
        let known = Self::OPTIONS.iter().find(|(name, _)| *name == option);
        known.map(|(_, missing)| *missing)
    }

    /// The option of the command line that leads to it.
    pub fn option(self) -> Option<&'static str> {
        let known = Self::OPTIONS.iter().find(|(_, missing)| *missing == self);
        known.map(|(name, _)| *name)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MissingSymbol {
    pub symbol: String,
    pub expected_in: String,
}

impl MissingSymbol {
    pub fn returns(&self) -> bool {
        !NEVER_RETURN.contains(&self.symbol.as_str())
    }
}

/// What our own libraries have that stand-ins refer to.
#[derive(Clone, Copy, Debug, Default)]
pub struct Roots {
    pub object: u64,
    pub object_metaclass: u64,
    pub empty_cache: u64,
    pub constant_string: u64,
}

/// The missing symbols of a program, in the order of their slots.
#[derive(Debug, Default)]
pub struct MissingSymbols {
    symbols: Vec<MissingSymbol>,
    slots: HashMap<String, usize>,
    /// What to map at the start of `range`. Empty if nothing is mapped there.
    pub memory: Vec<u8>,
}

impl MissingSymbols {
    /// The address for a symbol. A class and its metaclass share a slot.
    pub fn add(&mut self, symbol: &str, expected_in: String) -> u64 {
        let (name, offset) = match symbol.strip_prefix(METACLASS_PREFIX) {
            Some(class) => (format!("{CLASS_PREFIX}{class}"), METACLASS),
            None => (symbol.to_string(), 0),
        };
        let slot = *self.slots.entry(name).or_insert_with_key(|name| {
            self.symbols.push(MissingSymbol {
                symbol: name.clone(),
                expected_in,
            });
            self.symbols.len() - 1
        });
        slot_address(slot) + offset
    }

    pub fn len(&self) -> usize {
        self.symbols.len()
    }

    pub fn is_empty(&self) -> bool {
        self.symbols.is_empty()
    }

    /// The start and end of the addresses that belong to missing symbols.
    pub fn range(&self) -> (u64, u64) {
        let slots = slot_address(self.symbols.len());
        (START, slots.max(START + self.memory.len() as u64))
    }

    /// The missing symbol that `address` stands for.
    pub fn at(&self, address: u64) -> Option<&MissingSymbol> {
        let slot = address.checked_sub(START)? / SLOT_SIZE;
        self.symbols.get(usize::try_from(slot).ok()?)
    }

    /// The name of the missing class that is at `address`, or whose metaclass
    /// is.
    pub fn class_at(&self, address: u64) -> Option<&str> {
        let offset = address.checked_sub(START)? % SLOT_SIZE;
        let symbol = self
            .at(address)
            .filter(|_| [0, METACLASS].contains(&offset));
        symbol?.symbol.strip_prefix(CLASS_PREFIX)
    }

    /// Fill `memory` with the stand-ins, and their names after the last slot.
    pub fn build(&mut self, roots: &Roots) {
        let mut memory = vec![0; (slot_address(self.symbols.len()) - START) as usize];
        for (slot, missing) in self.symbols.iter().enumerate() {
            let symbol = missing.symbol.as_str();
            let address = slot_address(slot);
            if symbol.starts_with(IVAR_PREFIX) {
                // The place of a variable, right after the object's class.
                put(&mut memory, address, &[OBJECT_SIZE]);
                continue;
            }
            let class = symbol.strip_prefix(CLASS_PREFIX);
            let name = class.unwrap_or(symbol.strip_prefix('_').unwrap_or(symbol));
            let name_address = START + memory.len() as u64;
            memory.extend_from_slice(name.as_bytes());
            memory.push(0);
            if class.is_some() && roots.object != 0 {
                put_class(&mut memory, address, name_address, roots);
            } else if class.is_none() && roots.constant_string != 0 {
                put(&mut memory, address, &[address + STRING]);
                let length = name.len() as u64;
                let string = [roots.constant_string, ASCII_STRING, name_address, length];
                put(&mut memory, address + STRING, &string);
            }
        }
        self.memory = memory;
    }
}

fn slot_address(slot: usize) -> u64 {
    START + slot as u64 * SLOT_SIZE
}

fn put(memory: &mut [u8], address: u64, words: &[u64]) {
    let bytes: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
    let start = (address - START) as usize;
    memory[start..start + bytes.len()].copy_from_slice(&bytes);
}

fn put_class(memory: &mut [u8], address: u64, name: u64, roots: &Roots) {
    let (cache, above) = (roots.empty_cache, roots.object_metaclass);
    let (metaclass, data) = (address + METACLASS, address + CLASS_DATA);
    let metaclass_data = address + METACLASS_DATA;
    put(memory, address, &[metaclass, roots.object, cache, 0, data]);
    put(memory, metaclass, &[above, above, cache, 0, metaclass_data]);
    for (data, flags, size) in [
        (data, 0, OBJECT_SIZE),
        (metaclass_data, DATA_META, CLASS_SIZE),
    ] {
        // The flags and where its own variables start, their end, no layout.
        put(memory, data, &[flags | size << 32, size, 0, name]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_class_shares_its_slot_with_the_metaclass() {
        let mut missing = MissingSymbols::default();
        let class = missing.add("_OBJC_CLASS_$_View", "UI".into());
        let constant = missing.add("_kName", "UI".into());
        let metaclass = missing.add("_OBJC_METACLASS_$_View", "UI".into());
        assert_eq!((missing.len(), metaclass), (2, class + METACLASS));
        assert_eq!(missing.add("_kName", "Other".into()), constant);
        assert_eq!(missing.class_at(class), Some("View"));
        assert_eq!(missing.class_at(metaclass), Some("View"));
        assert_eq!(missing.class_at(class + 8), None);
        assert_eq!(missing.class_at(constant), None);

        missing.build(&Roots {
            object: 1,
            object_metaclass: 2,
            empty_cache: 3,
            constant_string: 4,
        });
        let word = |address: u64| {
            let start = (address - START) as usize;
            u64::from_le_bytes(missing.memory[start..start + 8].try_into().unwrap())
        };
        assert_eq!([word(class), word(class + 8)], [metaclass, 1]);
        assert_eq!([word(metaclass), word(metaclass + 8)], [2, 2]);
        let string = word(constant);
        assert_eq!([word(string), word(string + 24)], [4, 5]);
        let text = (word(string + 16) - START) as usize;
        assert_eq!(&missing.memory[text..], b"kName\0");
    }
}
