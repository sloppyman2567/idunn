#[path = "Support/mod.rs"]
mod support;

use idunn::macho::{self, MachOError};

#[test]
fn parses_minimal_arm64_executable() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let bytes = support::minimal_macho(&code);
    let image = macho::parse(&bytes).expect("minimal Mach-O should parse");

    assert_eq!(image.segments.len(), 1);
    let text = &image.segments[0];
    assert_eq!(text.name, "__TEXT");
    assert_eq!(text.vmaddr, support::TEXT_VMADDR);
    assert_eq!(text.vmsize, support::TEXT_SIZE);
    assert_eq!(text.initprot, 5);
    assert_eq!(
        image.entry,
        Some(support::TEXT_VMADDR + support::CODE_OFFSET)
    );
    assert_eq!(image.stack_size, 0);
}

#[test]
fn rejects_bad_magic() {
    let bytes = [0u8; 32];
    assert!(matches!(
        macho::parse(&bytes),
        Err(MachOError::BadMagic { magic: 0 })
    ));
}

#[test]
fn rejects_x86_64() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let mut bytes = support::minimal_macho(&code);
    support::write_u32(&mut bytes, 4, 0x0100_0007);
    assert!(matches!(
        macho::parse(&bytes),
        Err(MachOError::UnsupportedCpuType {
            cpu_type: 0x0100_0007
        })
    ));
}

const X86_64: u32 = 0x0100_0007;
const ARM64: u32 = 0x0100_000c;

#[test]
fn finds_the_arm64_part_of_a_universal_file() {
    let (all, v8, arm64e, intel) = ([1; 40], [2; 50], [3; 60], [4; 70]);
    for is_wide in [false, true] {
        let part = |parts: &[(u32, u32, &[u8])]| {
            let file = support::universal(parts, is_wide);
            assert!(macho::is_mac_file(&file));
            macho::arm64_part(&file).map(|part| file[part].to_vec())
        };
        // CPU_SUBTYPE_ARM64_ALL, _V8 and ARM64E with the flags for its pointers.
        let (all, v8) = ((ARM64, 0, &all[..]), (ARM64, 1, &v8[..]));
        let (arm64e, intel) = ((ARM64, 0x8000_0002, &arm64e[..]), (X86_64, 3, &intel[..]));
        assert_eq!(part(&[intel, all]).as_deref(), Ok(all.2));
        assert_eq!(part(&[all, intel, arm64e]).as_deref(), Ok(all.2));
        assert_eq!(part(&[v8, all]).as_deref(), Ok(v8.2));
        assert_eq!(part(&[arm64e]).as_deref(), Ok(arm64e.2));
        assert_eq!(
            part(&[intel]),
            Err(MachOError::NoArm64Part {
                cpu_types: vec![X86_64]
            })
        );
    }
    assert_eq!(macho::arm64_part(&all), Ok(0..40));
}

#[test]
fn rejects_damaged_universal_files() {
    let file = support::universal(&[(X86_64, 3, &[1; 9]), (ARM64, 0, &[2; 40])], false);
    assert!(matches!(
        macho::arm64_part(&file[..file.len() - 1]),
        Err(MachOError::UniversalPartOutOfBounds { size: 40, .. })
    ));
    let mut wide = support::universal(&[(ARM64, 0, &[2; 40])], true);
    wide[16..24].fill(0xff);
    assert!(matches!(
        macho::arm64_part(&wide),
        Err(MachOError::UniversalPartOutOfBounds { .. })
    ));
    // Half a list, no parts, and the start of a Java class (version 52).
    assert!(!macho::is_mac_file(&file[..47]) && macho::is_mac_file(&file[..48]));
    for count in [0, 52] {
        let mut other = file.clone();
        other[7] = count;
        assert!(!macho::is_mac_file(&other));
        assert!(matches!(
            macho::parse(&other[macho::arm64_part(&other).expect("the whole file")]),
            Err(MachOError::BadMagic { .. })
        ));
    }
}

#[test]
fn rejects_truncated_load_commands() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let bytes = support::minimal_macho(&code);
    assert!(matches!(
        macho::parse(&bytes[..40]),
        Err(MachOError::LoadCommandsOutOfBounds { .. })
    ));
}

#[test]
fn rejects_a_library_name_outside_its_command() {
    // LC_LOAD_DYLIB over the 24-byte LC_MAIN: no room is left for a name.
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let mut bytes = support::minimal_macho(&code);
    support::write_u32(&mut bytes, 104, 0x0c);
    for name_offset in [0, 12, 24, 0xffff_ffff] {
        support::write_u32(&mut bytes, 112, name_offset);
        assert!(matches!(
            macho::parse(&bytes),
            Err(MachOError::InvalidString { offset: 104 })
        ));
    }
}

#[test]
fn rejects_dyld_info_outside_the_file() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let mut bytes = support::minimal_macho(&code);
    support::write_u32(&mut bytes, 16, 3);
    support::write_u32(&mut bytes, 20, 72 + 24 + 48);
    support::write_u32(&mut bytes, 128, 0x8000_0022);
    support::write_u32(&mut bytes, 132, 48);
    // The size of each table in turn, all at file offset 0.
    for size_at in [140, 148, 156, 164, 172] {
        let mut bytes = bytes.clone();
        support::write_u32(&mut bytes, size_at, 0x1000);
        assert!(matches!(
            macho::parse(&bytes),
            Err(MachOError::DataOutOfBounds { offset: 128, .. })
        ));
    }
}

#[test]
fn rejects_segment_file_larger_than_memory() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let mut bytes = support::minimal_macho(&code);
    support::write_u64(&mut bytes, 64, 0x100);
    assert!(matches!(
        macho::parse(&bytes),
        Err(MachOError::SegmentFileLargerThanMemory { vmsize: 0x100, .. })
    ));
}

#[test]
fn rejects_missing_entry_point() {
    let code = [support::movz_x(0, 42), support::svc(0x80)];
    let mut bytes = support::minimal_macho(&code);
    support::write_u32(&mut bytes, 104, 0x1b);
    assert!(matches!(
        macho::parse(&bytes),
        Err(MachOError::MissingEntryPoint)
    ));
}
