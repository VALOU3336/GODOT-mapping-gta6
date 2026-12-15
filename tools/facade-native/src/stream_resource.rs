use or_io::container::rpf::Rpf9Sections;

use super::Result;

/// A stored RSC8 resource. The version nibbles are kept in the size words, as in the RPF9 row.
pub(super) fn stored_rsc8(mut sections: Rpf9Sections, version: u8) -> Result<Vec<u8>> {
    let mut output = Vec::new();
    output.extend_from_slice(b"RSC8");
    output.extend_from_slice(&(0x1f00_u32 | u32::from(version)).to_le_bytes());
    for (section, flags) in [
        (&mut sections.virtual_section, version >> 4),
        (&mut sections.physical, version & 0xf),
    ] {
        let padded = section.len().next_multiple_of(16);
        if padded > 128 << 20 {
            return Err("Section RSC8 trop longue pour le streaming".into());
        }
        output.extend_from_slice(&(u32::try_from(padded)? | u32::from(flags)).to_le_bytes());
        section.resize(padded, 0);
    }
    output.extend_from_slice(&sections.virtual_section);
    output.extend_from_slice(&sections.physical);
    Ok(output)
}
