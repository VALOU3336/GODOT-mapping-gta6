//! Reference materials loaded from the installed Xbox 1.0.2.1 archives.
//! Keep the original sampler layout and resolve only the painted colour locally.
use super::{read_inflated, Result};
use or_io::container::rpf::{
    gta6_patch::read_row_by_chunks, Gta6Mount, GtaViKeys, Rpf9Role, Rpf9Sections,
};
use or_io::gta6::headerless::{read_drawable, stated_words, write_materials_with, Shader};
use std::path::Path;

pub const LAYERS: [usize; 4] = [14, 12, 9, 13];
const SAMPLERS: [u32; 4] = [0xce7b968e, 0xd883aa9e, 0x32b9df09, 0x3d10f3b7];

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Effect {
    Beach,
    Rock,
    Meadow,
}

impl Effect {
    pub fn for_name(name: &str) -> Option<Self> {
        if name.starts_with("mapper_t3_s") {
            Some(Self::Beach)
        } else if name.starts_with("mapper_t3_r") {
            Some(Self::Rock)
        } else if name.starts_with("mapper_t3_g") {
            Some(Self::Meadow)
        } else {
            None
        }
    }

    // Key of the nested archive, drawable and first effect, all from Xbox 1.0.2.1.
    fn donor(self) -> (u64, u64, &'static str, u32) {
        match self {
            Self::Meadow => (
                0x8272472519d53fa3,
                0x6470c07781f5f504,
                "n01_w07_026_hd.#dr",
                0x76fcff28,
            ),
            Self::Beach => (
                0x5f2dd2180da7982a,
                0x4e275709fca58930,
                "n01_e05_004_hd.#dr",
                0x61fad45c,
            ),
            Self::Rock => (
                0x94573ef9ff6d3697,
                0xe41aaa0a94378dae,
                "sb_40_ground_rocks.#dr",
                0x360e396b,
            ),
        }
    }

    fn accepts(self, shader: &Shader) -> bool {
        if shader.name_hash != self.donor().3 {
            return false;
        }
        shader.texture_keys.len() == 17
            && shader.parameters.get(16).map(|p| p.hash) == Some(0x3fb7964f)
            && shader.texture_keys[2]
                == Some(match self {
                    Self::Beach => 0x5a5eaf433128b3c4,
                    Self::Rock => 0x3fb347dace547ef9,
                    Self::Meadow => 0xd4a461cc1249d91e,
                })
            && LAYERS
                .iter()
                .zip(SAMPLERS)
                .all(|(&i, h)| shader.parameters.get(i).map(|p| p.hash) == Some(h))
    }
}

pub struct Material {
    shader: Shader,
    words: Vec<(u64, u32)>,
}
impl Material {
    pub fn from_game(levels: &Path, exe: &Path, effect: Effect) -> Result<Self> {
        let (archive, drawable, label, _) = effect.donor();
        let keys =
            GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Profil de sol indisponible")?;
        let mut file = std::fs::File::open(levels)?;
        let root = Gta6Mount::open_root(&mut file, &keys)?;
        let entry = root
            .archive
            .entries
            .iter()
            .find(|e| e.name64 == archive)
            .ok_or("Archive de matériau absente")?;
        let group = root.open_nested(&mut file, entry, &keys)?;
        let row = group
            .archive
            .entries
            .iter()
            .find(|e| e.name64 == drawable)
            .ok_or("Terrain de référence absent")?;
        let desc = group
            .archive
            .entry_extra(row.index as usize)
            .and_then(|e| e.nested)
            .ok_or("Descripteur absent")?;
        let size = (desc.virtual_size & !15) as usize;
        let physical = (desc.flags & !15) as usize;
        if desc.resource_type != 2 || size == 0 || size + physical > 16 << 20 {
            return Err("Taille de terrain refusée".into());
        }
        let data = read_row_by_chunks(&group, &mut file, &keys, row.index)?;
        if data.len() != size + physical {
            return Err("Sections de matériau incompatibles".into());
        }
        let r = read_inflated(&data, size)?;
        let model = read_drawable(&r.virtual_section, Some(&r.physical))?;
        let shader = model
            .shaders
            .first()
            .ok_or("Shader de référence absent")?
            .clone();
        if model.name != label || !effect.accepts(&shader) {
            return Err(format!("Matériau de référence incompatible ({label})").into());
        }
        let words = stated_words(&r.virtual_section, Rpf9Role::Drawable, None);
        Ok(Self { shader, words })
    }
    pub fn painted(&self, key: u64) -> Shader {
        let mut shader = self.shader.clone();
        for i in LAYERS {
            shader.texture_keys[i] = Some(key);
        }
        shader
    }
    pub fn bind(&self, sections: &mut Rpf9Sections, key: u64, hash: u32) -> Result<Shader> {
        let shader = self.painted(key);
        write_materials_with(
            Rpf9Role::Drawable,
            sections,
            None,
            std::slice::from_ref(&shader),
            &|k| {
                if k == key {
                    Some(hash)
                } else {
                    self.words.iter().find(|x| x.0 == k).map(|x| x.1)
                }
            },
        )
        .map_err(|why| format!("Shader de sol non convertible : {why:?}"))?;
        Ok(shader)
    }
}
