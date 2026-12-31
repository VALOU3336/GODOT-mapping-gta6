use std::fs;
use std::io::Write;
use std::path::Path;

use or_io::codec::texture::{generate_mip_chain, load_png, MipFilter, RgbaImage};
use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::hash::{name_hash32, name_hash64};
use or_io::gta6::headerless::{
    embed_texture, read_drawable, read_drawable_head, Drawable, ModelTexture,
};

use super::{prop_trial, read, stream_mesh_integrity, stream_registry, Result};

const VIRTUAL: u64 = 0x5000_0000;
/// The shader of the material whose UVs cover the whole mesh. Its other textures are dirt, relief and
/// wear painted for the game's own model: on another mesh they stretch into dark streaks.
const PAINTED: u32 = 0xfb0d_7769;
const DISTANCES: [f32; 3] = [24.0, 65.0, 145.0];

pub(super) fn pack(
    input: &Path,
    collision: &Path,
    image: &Path,
    output: &Path,
    sources: Option<[&Path; 3]>,
    terrain_files: Option<(&Path, &Path)>,
) -> Result<()> {
    let name = output
        .file_stem()
        .and_then(|v| v.to_str())
        .ok_or("Nom de prop absent")?;
    if !stream_registry::valid_asset_name(name)
        || output.extension().and_then(|v| v.to_str()) != Some("zdr")
    {
        return Err("Nom de ressource de prop incompatible".into());
    }
    if fs::metadata(input)?.len() > 128 << 20 || fs::metadata(image)?.len() > 64 << 20 {
        return Err("Le maillage ou l’albédo dépasse la taille maximale".into());
    }
    let mut sections = read(&fs::read(input)?)?;
    let old = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    let old_counts = checked_triangle_counts(&old)?;
    if old_counts[..3].contains(&0) || old.shaders.len() != 1 {
        return Err(
            "Un matériau et trois niveaux de détail sont requis dans le maillage converti".into(),
        );
    }
    if let Some(sources) = sources {
        stream_mesh_integrity::check(&old, sources)?;
    }
    let ids = if name.starts_with("mapper_t3_") {
        if fs::metadata(collision)?.len() > 1024 {
            return Err("Collision de terrain trop longue".into());
        }
        super::terrain_collision::materials(&fs::read(collision)?)?
    } else {
        Vec::new()
    };
    let terrain = !ids.is_empty()
        || (fs::metadata(collision)?.len() == super::terrain_collision::MARKER.len() as u64
            && fs::read(collision)? == super::terrain_collision::MARKER);
    if terrain {
        if sources.is_none() {
            return Err("Les trois sources de terrain sont requises".into());
        }
    } else {
        prop_trial::apply_stream_collision_rows(&mut sections, collision)?;
    }
    let albedo = format!("{name}_albedo");
    let key = name_hash64(albedo.as_bytes());
    let hash = name_hash32(albedo.as_bytes());
    let (width, height, samples) = chain(load_png(image)?)?;
    let texture = ModelTexture::tiled(&albedo, width as u16, height as u16, 29, &samples)?;
    let effect = super::terrain_material::Effect::for_name(name);
    if terrain_files.is_some() != effect.is_some() {
        return Err("Dépendances du shader incorrectes".into());
    }
    let mut expected = old.shaders.clone();
    if let (Some((levels, exe)), Some(effect)) = (terrain_files, effect) {
        expected[0] = super::terrain_material::Material::from_game(levels, exe, effect)?.bind(
            &mut sections,
            key,
            hash,
        )?;
    }
    embed_texture(&mut sections, false, key, hash, &texture)?;
    let virtual_section = &mut sections.virtual_section;
    let group = pointer(virtual_section, 0x10)?;
    let dictionary = pointer(virtual_section, group + 0x08)?;
    let embedded = pointer(
        virtual_section,
        pointer(virtual_section, dictionary + 0x30)?,
    )?;
    let shader = pointer(virtual_section, pointer(virtual_section, group + 0x10)?)?;
    let binding = pointer(virtual_section, shader + 0x10)?;
    if effect.is_some() {
        for i in super::terrain_material::LAYERS {
            put_word(virtual_section, binding + i * 8, VIRTUAL + embedded as u64)?;
        }
    } else {
        let diffuse = pointer(virtual_section, pointer(virtual_section, binding)? + 0x30)?;
        let original_key = *expected[0]
            .texture_keys
            .first()
            .ok_or("Liaison diffuse absente")?;
        if Some(word(virtual_section, diffuse + 8)?) != original_key {
            return Err(
                "La texture diffuse du matériau ne correspond pas au profil converti".into(),
            );
        }
        expected[0].texture_keys[0] = Some(key);
        put_word(virtual_section, binding, VIRTUAL + embedded as u64)?;
        if expected[0].name_hash == PAINTED {
            clear_borrowed(virtual_section, binding, &mut expected[0].texture_keys)?;
        }
    }
    let offset = virtual_section.len().next_multiple_of(16);
    virtual_section.resize(offset, 0);
    let drawable_name = format!("{name}.#dr");
    virtual_section.extend_from_slice(drawable_name.as_bytes());
    virtual_section.push(0);
    put_word(virtual_section, 0xa8, VIRTUAL + offset as u64)?;
    for (level, distance) in DISTANCES.into_iter().enumerate() {
        let start = 0x70 + level * 4;
        virtual_section[start..start + 4].copy_from_slice(&distance.to_le_bytes());
    }
    if terrain {
        super::terrain_collision::install(virtual_section, &old, &ids)?;
    }
    let checked = read_drawable(virtual_section, Some(&sections.physical))?;
    if terrain {
        super::terrain_collision::verify(virtual_section, &checked)?;
    }
    if checked_triangle_counts(&checked)? != old_counts
        || !same_geometry(&old, &checked)?
        || checked.box_min != old.box_min
        || checked.box_max != old.box_max
        || checked.shaders != expected
        || checked.name != drawable_name
        || checked.bound.is_none()
        || checked.lod_distances[..3] != DISTANCES
    {
        return Err("Le maillage, la collision ou le matériau diffère après relecture".into());
    }
    let header = read_drawable_head(virtual_section, Some(&sections.physical), false)?;
    let mut textures = header.textures.into_iter();
    let item = textures.next().ok_or("L’albédo embarqué est absent")??;
    let pixels = item
        .texture
        .texture
        .as_ref()
        .map_err(|why| why.to_string())?;
    if item.key != key
        || item.hash != hash
        || textures.next().is_some()
        || u32::from(item.texture.width) != width
        || u32::from(item.texture.height) != height
        || usize::from(item.texture.mip_levels) != samples.len()
        || !pixels
            .pixels
            .iter()
            .copied()
            .eq(samples.iter().flatten().copied())
    {
        return Err("Les niveaux de texture embarqués diffèrent après relecture".into());
    }
    write_loose(sections, output)?;
    println!("model-key {}", name_hash64(name.as_bytes()));
    println!(
        "{name} · {old_counts:?} triangles · albédo {width} × {height}, {} niveaux",
        samples.len()
    );
    Ok(())
}

/// Unbinds every texture but the first, which is the model's own.
fn clear_borrowed(bytes: &mut [u8], binding: usize, keys: &mut [Option<u64>]) -> Result<()> {
    for (slot, key) in keys.iter_mut().enumerate().skip(1) {
        let at = binding + slot * 8;
        match *key {
            Some(expected) => {
                let texture = pointer(bytes, pointer(bytes, at)? + 0x30)?;
                if word(bytes, texture + 8)? != expected {
                    return Err(
                        "Une texture du matériau ne correspond pas au profil converti".into(),
                    );
                }
                put_word(bytes, at, 0)?;
                *key = None;
            }
            None if word(bytes, at)? != 0 => {
                return Err("Une liaison de texture du matériau est illisible".into());
            }
            None => {}
        }
    }
    Ok(())
}

fn chain(image: RgbaImage) -> Result<(u32, u32, Vec<Vec<u8>>)> {
    if !(1..=4096).contains(&image.width) || !(1..=4096).contains(&image.height) {
        return Err("Résolution de l’albédo hors limites".into());
    }
    let width = image.width.next_power_of_two().max(8);
    let height = image.height.next_power_of_two().max(8);
    let (sw, sh) = (image.width as usize, image.height as usize);
    let (dw, dh) = (width as usize, height as usize);
    let pixels = if (sw, sh) == (dw, dh) {
        image.data
    } else {
        // Preserve the colours and the normalized UV positions of small palette textures.
        let mut pixels = Vec::with_capacity(dw * dh * 4);
        for y in 0..dh {
            for x in 0..dw {
                let at = ((2 * y + 1) * sh / (2 * dh) * sw + (2 * x + 1) * sw / (2 * dw)) * 4;
                pixels.extend_from_slice(&image.data[at..at + 4]);
            }
        }
        pixels
    };
    let levels = generate_mip_chain(width, height, &pixels, None, MipFilter::Box, true)?;
    Ok((width, height, levels))
}

fn word(bytes: &[u8], at: usize) -> Result<u64> {
    Ok(u64::from_le_bytes(
        bytes
            .get(at..at.saturating_add(8))
            .ok_or("Pointeur de maillage absent")?
            .try_into()?,
    ))
}

fn put_word(bytes: &mut [u8], at: usize, n: u64) -> Result<()> {
    bytes
        .get_mut(at..at.saturating_add(8))
        .ok_or("Liaison de maillage hors limites")?
        .copy_from_slice(&n.to_le_bytes());
    Ok(())
}

fn pointer(bytes: &[u8], at: usize) -> Result<usize> {
    let offset = word(bytes, at)?
        .checked_sub(VIRTUAL)
        .filter(|n| *n < bytes.len() as u64)
        .ok_or("Structure de maillage hors limites")?;
    Ok(offset as usize)
}

pub(super) fn checked_triangle_counts(drawable: &Drawable) -> Result<[usize; 4]> {
    let mut counts = [0; 4];
    let axes = [0, 1, 2];
    let tolerance: [f32; 3] = std::array::from_fn(|axis| {
        ((drawable.box_max[axis] - drawable.box_min[axis]).abs() / 4096.0).max(0.005)
    });
    if axes.iter().any(|&axis| {
        !drawable.box_min[axis].is_finite()
            || !drawable.box_max[axis].is_finite()
            || drawable.box_min[axis] > drawable.box_max[axis]
    }) {
        return Err("Les limites du maillage ne sont pas valides.".into());
    }
    for (level, models) in drawable.levels.iter().enumerate() {
        for geometry in models.iter().flatten().flat_map(|m| &m.geometries) {
            let geometry = geometry.as_ref().map_err(|why| why.to_string())?;
            let positions = geometry.positions.as_ref().map_err(|why| why.to_string())?;
            if positions.len() != geometry.vertex_count as usize
                || positions.iter().any(|point| {
                    axes.iter().any(|&axis| {
                        !point[axis].is_finite()
                            || point[axis] < drawable.box_min[axis] - tolerance[axis]
                            || point[axis] > drawable.box_max[axis] + tolerance[axis]
                    })
                })
                || geometry
                    .triangles
                    .iter()
                    .flatten()
                    .any(|&index| index as usize >= positions.len())
            {
                return Err(format!(
                    "Un sommet ou un triangle du niveau {level} sort du maillage déclaré."
                )
                .into());
            }
            counts[level] += geometry.triangles.len();
        }
    }
    if counts[..3].contains(&0) {
        return Err("Les trois niveaux de détail doivent contenir des triangles.".into());
    }
    Ok(counts)
}

fn same_geometry(before: &Drawable, after: &Drawable) -> Result<bool> {
    for (first, second) in before.levels.iter().zip(&after.levels) {
        let (Some(first), Some(second)) = (first, second) else {
            if first.is_some() != second.is_some() {
                return Ok(false);
            }
            continue;
        };
        if first.len() != second.len() {
            return Ok(false);
        }
        for (first, second) in first.iter().zip(second) {
            if first.geometries.len() != second.geometries.len() {
                return Ok(false);
            }
            for (a, b) in first.geometries.iter().zip(&second.geometries) {
                let a = a.as_ref().map_err(|why| why.to_string())?;
                let b = b.as_ref().map_err(|why| why.to_string())?;
                if a.shader != b.shader
                    || a.vertex_data != b.vertex_data
                    || a.index_data != b.index_data
                {
                    return Ok(false);
                }
            }
        }
    }
    Ok(true)
}

fn write_loose(sections: Rpf9Sections, output: &Path) -> Result<()> {
    let file_data = super::stream_resource::stored_rsc8(sections, 0xb1)?;
    let mut file = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(output)?;
    Ok(file.write_all(&file_data)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Three texture slots at 0: the model's own, a borrowed one, an empty one.
    fn bindings(borrowed: u64) -> Vec<u8> {
        let mut bytes = vec![0; 0x100];
        for (at, value) in [
            (0x00, VIRTUAL + 0x20),
            (0x08, VIRTUAL + 0x60),
            (0x90, VIRTUAL + 0xc0),
            (0xc8, borrowed),
        ] {
            put_word(&mut bytes, at, value).unwrap();
        }
        bytes
    }

    #[test]
    fn a_model_keeps_no_texture_of_the_material_it_borrows() {
        let mut bytes = bindings(42);
        let mut keys = [Some(7), Some(42), None];
        clear_borrowed(&mut bytes, 0, &mut keys).unwrap();
        assert_eq!(keys, [Some(7), None, None]);
        assert_eq!(word(&bytes, 0).unwrap(), VIRTUAL + 0x20);
        assert_eq!(word(&bytes, 8).unwrap(), 0);
        assert_eq!(bytes[0x18..], bindings(42)[0x18..]);
    }

    #[test]
    fn an_unexpected_texture_is_refused() {
        assert!(clear_borrowed(&mut bindings(43), 0, &mut [Some(7), Some(42), None]).is_err());
        assert!(clear_borrowed(&mut bindings(42), 0, &mut [Some(7), None, None]).is_err());
    }
}
