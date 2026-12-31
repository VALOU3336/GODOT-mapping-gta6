use super::{read, read_inflated, resource_pack, tequesta_export, write_rpf9_resource, Path, Result};
use or_io::container::rpf::{
    gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Mount, GtaViKeys, Rpf9Sections,
};
use or_io::gta6::hash::name_hash64;
use or_io::gta6::headerless::{
    fit_composite_box, read_drawable, read_drawable_head, reshape_bound_body, write_drawable_bound,
    BoundChild, BoundHolder, BoundReshape, ChildBound,
};
use std::{fs, io::Write};

const AIRPORT: u64 = 0x0b7ffff504c41aa9;
const WINDSOCK: u64 = 0x62709451e88b87d0;
const VIRTUAL_BYTES: usize = 8112;
const VIRTUAL_ADDRESS: u64 = 0x5000_0000;
const ALBEDO: u64 = 0xbf87340ba0ddc5e9;
const KENNEY_ATLAS: &str = "mapper_kenney_crate_alb";

fn fit_box_collision(sections: &mut Rpf9Sections, scale: f32) -> Result<()> {
    let holder = BoundHolder::Drawable;
    let original = holder.read(sections)?;
    let first = original.children.first().and_then(|child| child.bound.as_ref());
    if !matches!(first, Some(Ok(ChildBound::Box { .. }))) {
        return Err("Le donneur n’a pas la primitive de boîte attendue".into());
    }
    for child in (1..original.children.len()).rev() {
        reshape_bound_body(sections, holder, &BoundReshape::DeleteChild { child })?;
    }

    let mut collision = holder.read(sections)?;
    let half = 0.125_f32 * scale;
    collision.box_min = [-half, -half, 0.0];
    collision.box_max = [half, half, 2.0 * half];
    collision.centroid = [0.0, 0.0, half];
    collision.radius = 3.0_f32.sqrt() * half + 0.001;
    let child = &mut collision.children[0];
    child.matrix[0][..3].copy_from_slice(&[1.0, 0.0, 0.0]);
    child.matrix[1][..3].copy_from_slice(&[0.0, 1.0, 0.0]);
    child.matrix[2][..3].copy_from_slice(&[0.0, 0.0, 1.0]);
    child.matrix[3][..3].copy_from_slice(&[0.0, 0.0, half]);
    child.bound = Some(Ok(ChildBound::Box { box_min: [-half; 3], box_max: [half; 3] }));
    write_drawable_bound(&mut sections.virtual_section, &sections.physical, &collision)?;

    let back = holder.read(sections)?;
    if back.children.len() != 1 || back.box_min != collision.box_min || back.box_max != collision.box_max {
        return Err("Les dimensions de collision diffèrent à la relecture".into());
    }
    println!("Collision relue : une boîte de {:.2} cm, base à Z = 0", half * 200.0);
    Ok(())
}

fn fit_drawable_slot(sections: &mut Rpf9Sections, original: &Rpf9Sections) -> Result<()> {
    if sections.physical.len() > original.physical.len() {
        return Err("Les tampons et la texture dépassent le bloc physique du donneur".into());
    }
    let limit = original.virtual_section.len();
    let end = sections.virtual_section.len();
    if end > limit {
        let head = read_drawable_head(&sections.virtual_section, Some(&sections.physical), false)?;
        let embedded = head.textures.into_iter().collect::<std::result::Result<Vec<_>, _>>()?;
        if embedded.len() != 1 || embedded[0].key != name_hash64(KENNEY_ATLAS.as_bytes()) {
            return Err("Seul l’atlas de cet essai peut utiliser la réserve du donneur".into());
        }

        // The eleven contiguous box records after child 0 were removed by fit_box_collision.
        let bytes = &mut sections.virtual_section;
        let spare = 4512..5744;
        let destination = spare.start..spare.start + (end - limit);
        if destination.end > spare.end {
            return Err("L’atlas dépasse la place libérée par les collisions du donneur".into());
        }
        for (index, field) in bytes.chunks_exact(8).enumerate() {
            let word = u64::from_le_bytes(field.try_into()?);
            if let Some(target) = word.checked_sub(VIRTUAL_ADDRESS) {
                if spare.contains(&(target as usize)) && !spare.contains(&(index * 8)) {
                    return Err("Un pointeur actif utilise encore la réserve du donneur".into());
                }
            }
        }
        for field in bytes.chunks_exact_mut(8) {
            let word = u64::from_le_bytes((*field).try_into()?);
            if let Some(target) = word.checked_sub(VIRTUAL_ADDRESS) {
                if (limit as u64..end as u64).contains(&target) {
                    let moved = VIRTUAL_ADDRESS + spare.start as u64 + target - limit as u64;
                    field.copy_from_slice(&moved.to_le_bytes());
                }
            }
        }
        bytes.copy_within(limit..end, spare.start);
        bytes[destination.end..spare.end].fill(0);
        bytes.truncate(limit);
    }
    if sections.virtual_section.len() != limit {
        return Err("Longueur inattendue de la section virtuelle du donneur".into());
    }
    sections.physical.resize(original.physical.len(), 0);
    if end > limit {
        bind_atlas(sections)?;
    }
    let drawable = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    if drawable.bound.as_ref().map(|b| b.children.len()) != Some(1) {
        return Err("La collision diffère après compactage".into());
    }
    if end > limit {
        let head = read_drawable_head(&sections.virtual_section, Some(&sections.physical), false)?;
        let texture = head.textures.first().ok_or("Atlas introuvable après compactage")?
            .as_ref().map_err(ToString::to_string)?;
        let _ = texture.texture.texture.as_ref().map_err(ToString::to_string)?;
        if drawable.shaders[0].texture_keys[0] != Some(texture.key) {
            return Err("La clé de l’atlas diffère après compactage".into());
        }
        println!("Atlas intégré relu, {}x{}", texture.texture.width, texture.texture.height);
    }
    Ok(())
}

pub(super) fn virtual_ptr(data: &[u8], field: usize) -> Result<usize> {
    let word = data.get(field..field + 8).ok_or("Pointeur de texture hors de la section virtuelle")?;
    let address = u64::from_le_bytes(word.try_into()?);
    let target = address.checked_sub(VIRTUAL_ADDRESS).filter(|&p| p < data.len() as u64)
        .ok_or("Pointeur de texture invalide")?;
    Ok(target as usize)
}

fn bind_atlas(sections: &mut Rpf9Sections) -> Result<()> {
    let v = &mut sections.virtual_section;
    let before = read_drawable(v, Some(&sections.physical))?;
    let diffuse = before.shaders.first().and_then(|shader| shader.texture_keys.first());
    if diffuse != Some(&Some(ALBEDO)) {
        return Err("La première liaison du donneur doit être la texture diffuse d’origine".into());
    }
    let group = virtual_ptr(v, 0x10)?;
    let dictionary = virtual_ptr(v, group + 0x08)?;
    let textures = virtual_ptr(v, dictionary + 0x30)?;
    let object = virtual_ptr(v, textures)?;
    let shader = virtual_ptr(v, virtual_ptr(v, group + 0x10)?)?;
    let bindings = virtual_ptr(v, shader + 0x10)?;
    v[bindings..bindings + 8].copy_from_slice(&(VIRTUAL_ADDRESS + object as u64).to_le_bytes());
    Ok(())
}

fn open_donor(source: &Path, exe: &Path) -> Result<(fs::File, GtaViKeys, BodyPatch)> {
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Exécutable local incompatible avec l’archive")?;
    let mut original = fs::File::open(source)?;
    let root = Gta6Mount::open_root(&mut original, &keys)?;
    let airport = root.archive.entries.iter().find(|row| row.name64 == AIRPORT).ok_or("Archive donneuse introuvable")?;
    let group = root.open_nested(&mut original, airport, &keys)?;
    let entry = group.archive.entries.iter().find(|row| row.name64 == WINDSOCK).ok_or("Drawable donneur introuvable")?;
    let body = read_row_by_chunks(&group, &mut original, &keys, entry.index)?;
    let patch = BodyPatch {
        base: group.base,
        entry: entry.index,
        body,
    };
    Ok((original, keys, patch))
}

fn set_bench_box(child: &mut BoundChild, low: [f32; 3], high: [f32; 3]) -> Result<()> {
    if !matches!(child.bound, Some(Ok(ChildBound::Box { .. }))) {
        return Err("Type de collision du donneur inattendu".into());
    }
    child.matrix[0][..3].copy_from_slice(&[1.0, 0.0, 0.0]);
    child.matrix[1][..3].copy_from_slice(&[0.0, 1.0, 0.0]);
    child.matrix[2][..3].copy_from_slice(&[0.0, 0.0, 1.0]);
    let center: [f32; 3] = std::array::from_fn(|axis| (low[axis] + high[axis]) * 0.5);
    child.matrix[3][..3].copy_from_slice(&center);
    child.bound = Some(Ok(ChildBound::Box {
        box_min: std::array::from_fn(|axis| low[axis] - center[axis]),
        box_max: std::array::from_fn(|axis| high[axis] - center[axis]),
    }));
    Ok(())
}

fn fit_bench_collision(sections: &mut Rpf9Sections) -> Result<()> {
    let holder = BoundHolder::Drawable;
    let before = holder.read(sections)?;
    if before.children.len() < 5 || !matches!(before.children[2].bound, Some(Ok(ChildBound::Cylinder { .. }))) {
        return Err("Le donneur ne contient pas les primitives attendues pour le banc".into());
    }
    for child in (5..before.children.len()).rev() {
        reshape_bound_body(sections, holder, &BoundReshape::DeleteChild { child })?;
    }
    let mut collision = holder.read(sections)?;
    set_bench_box(&mut collision.children[0], [-0.465, -0.125, 0.0], [-0.215, 0.125, 0.25])?;
    set_bench_box(&mut collision.children[1], [0.302, -0.018, 0.0], [0.338, 0.018, 0.4601])?;
    set_bench_box(&mut collision.children[3], [0.2124, -0.025, 0.2156], [0.4218, 0.0, 0.3256])?;
    set_bench_box(&mut collision.children[4], [0.2077, -0.025, 0.3335], [0.4164, 0.0, 0.4377])?;
    let bucket = &mut collision.children[2];
    bucket.matrix[0][..3].copy_from_slice(&[1.0, 0.0, 0.0]);
    bucket.matrix[1][..3].copy_from_slice(&[0.0, 0.0, 1.0]);
    bucket.matrix[2][..3].copy_from_slice(&[0.0, -1.0, 0.0]);
    bucket.matrix[3][..3].copy_from_slice(&[0.0, 0.0, 0.06]);
    bucket.bound = Some(Ok(ChildBound::Cylinder { centre: [0.0; 3], radius: 0.0721, half_height: 0.06 }));
    fit_composite_box(&mut collision)?;
    write_drawable_bound(&mut sections.virtual_section, &sections.physical, &collision)?;
    if holder.read(sections)?.children.len() != 5 {
        return Err("Les cinq volumes du banc ne sont pas relus".into());
    }
    Ok(())
}

pub(super) fn export_bench(source: &Path, exe: &Path, converted: &Path, out: &Path) -> Result<()> {
    let mut sections = read(&fs::read(converted)?)?;
    fit_bench_collision(&mut sections)?;
    export_group(source, exe, sections, out)
}

pub(super) fn export_prop_bundle(source: &Path, exe: &Path, converted: &Path, volumes: &Path, out: &Path) -> Result<()> {
    let mut sections = read(&fs::read(converted)?)?;
    apply_collision_rows(&mut sections, volumes)?;
    export_group(source, exe, sections, out)
}

pub(super) fn apply_collision_rows(sections: &mut Rpf9Sections, volumes: &Path) -> Result<()> {
    apply_profile_collision_rows(sections, volumes, false)
}

pub(super) fn apply_profile_collision_rows(sections: &mut Rpf9Sections, volumes: &Path, solid_filter: bool) -> Result<()> {
    apply_collision_rows_with(sections, volumes, solid_filter, false)
}

pub(super) fn apply_stream_collision_rows(sections: &mut Rpf9Sections, volumes: &Path) -> Result<()> {
    apply_collision_rows_with(sections, volumes, true, true)
}

/// Material options a gate frame carries and a wall of the game does not: the camera passes, and
/// shots go through with an effect. Measured over the whole game, where solid props have neither.
const SEEN_THROUGH: u64 = 0xc000_0000;

/// Whether a box is a low, thin guard: the camera may pass it, as it does the railings of the game,
/// rather than jump each time one comes between it and the player.
fn low_guard(low: [f32; 3], high: [f32; 3]) -> bool {
    let [x, y, height]: [f32; 3] = std::array::from_fn(|axis| high[axis] - low[axis]);
    x.min(y) <= 0.25 && (0.3..=1.35).contains(&height)
}

/// The material of a box filling `low..high`, made from the one its donor carries.
fn box_material(donor: u64, low: [f32; 3], high: [f32; 3]) -> u64 {
    if low_guard(low, high) { donor } else { donor & !SEEN_THROUGH }
}

fn apply_collision_rows_with(sections: &mut Rpf9Sections, volumes: &Path, solid_filter: bool, grow: bool) -> Result<()> {
    if fs::metadata(volumes)?.len() > 4096 {
        return Err("Fichier de collisions trop grand".into());
    }
    let rows = fs::read_to_string(volumes)?.lines().map(|line| -> Result<_> {
        let fields = line.split_whitespace().map(str::parse::<f32>).collect::<std::result::Result<Vec<_>, _>>()?;
        let [x, y, z, end_x, end_y, end_z] = fields.as_slice() else { return Err("Six coordonnées attendues par volume".into()); };
        if fields.iter().any(|v| !v.is_finite() || v.abs() > 40.0) || x >= end_x || y >= end_y || z >= end_z {
            return Err("Volume de collision invalide ou trop éloigné du pivot".into());
        }
        Ok(([*x, *y, *z], [*end_x, *end_y, *end_z]))
    }).collect::<Result<Vec<_>>>()?;

    let holder = BoundHolder::Drawable;
    let original = holder.read(sections)?;
    let is_box = |child: &BoundChild| matches!(child.bound, Some(Ok(ChildBound::Box { .. })));
    let boxes = original.children.iter().filter(|child| is_box(child)).count();
    let capacity = if grow { 16 } else { boxes };
    if rows.is_empty() || rows.len() > capacity || boxes == 0 {
        return Err("Le lot ne tient pas dans les volumes de collision de la ressource".into());
    }
    let original = if rows.len() > boxes {
        let template = original.children.iter().position(is_box).ok_or("Gabarit de volume absent")?;
        for _ in boxes..rows.len() {
            reshape_bound_body(sections, holder, &BoundReshape::CopyChild { child: template })?;
        }
        holder.read(sections)?
    } else {
        original
    };
    let mut remaining = boxes.max(rows.len());
    for (index, child) in original.children.iter().enumerate().rev() {
        let is_box = matches!(child.bound, Some(Ok(ChildBound::Box { .. })));
        if !is_box || remaining > rows.len() {
            reshape_bound_body(sections, holder, &BoundReshape::DeleteChild { child: index })?;
            if is_box { remaining -= 1; }
        }
    }
    let mut edited = holder.read(&sections)?;
    const SOLID_FLAGS: [u64; 2] = [0x3e, 0x0020_07f3_3e40];
    for (child, (low, high)) in edited.children.iter_mut().zip(rows.iter().copied()) {
        set_bench_box(child, low, high)?;
        if solid_filter {
            if child.flags.is_none() { return Err("Le volume ne fournit pas de filtre de collision remplaçable".into()); }
            child.flags = Some(SOLID_FLAGS);
            let donor = child.material_id.ok_or("Le volume ne fournit pas de matériau de collision")?;
            child.material_id = Some(box_material(donor, low, high));
        }
    }
    fit_composite_box(&mut edited)?;
    write_drawable_bound(&mut sections.virtual_section, &sections.physical, &edited)?;
    let back = holder.read(&sections)?;
    if back.children.len() != rows.len() || back.box_min != edited.box_min || back.box_max != edited.box_max {
        return Err("Les volumes du lot diffèrent après relecture".into());
    }
    if solid_filter && back.children.iter().any(|child| child.flags != Some(SOLID_FLAGS)) {
        return Err("Le filtre de collision diffère après relecture".into());
    }
    if back.children.iter().zip(&edited.children).any(|(a, b)| a.material_id != b.material_id) {
        return Err("Le matériau de collision diffère après relecture".into());
    }
    println!("{} volumes de collision relus", rows.len());
    Ok(())
}

fn export_group(source: &Path, exe: &Path, mut sections: Rpf9Sections, out: &Path) -> Result<()> {
    let drawable = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    if drawable.name != "prop_barrier_windsock_01a.#dr" || drawable.levels[..3].iter().any(Option::is_none) {
        return Err("Le banc attend le donneur à trois LOD d’origine".into());
    }
    let (mut original, keys, mut patch) = open_donor(source, exe)?;
    let donor = read_inflated(&patch.body, VIRTUAL_BYTES)?;
    sections = resource_pack::visual(&donor, &sections)?;
    let back = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    println!("Distances LOD du donneur : {:?}", back.lod_distances);
    let lod_addresses = [0x50, 0x58, 0x60].map(|field| virtual_ptr(&sections.virtual_section, field));
    let [first, second, third] = lod_addresses;
    let (first, second, third) = (first?, second?, third?);
    if back.levels[..3].iter().any(Option::is_none) || first == second || first == third || second == third {
        return Err("Le banc doit conserver trois enregistrements LOD indépendants".into());
    }
    patch.body = [sections.virtual_section, sections.physical].concat();
    let plan = plan_patch(&mut original, &keys, &patch)?;
    tequesta_export::write_compact(&mut original, &keys, &[plan], &[patch], out)
}

pub(super) fn extract_donor(source: &Path, exe: &Path, out: &Path) -> Result<()> {
    let (_, _, patch) = open_donor(source, exe)?;
    let loose = write_rpf9_resource(&read_inflated(&patch.body, VIRTUAL_BYTES)?)?;
    let mut file = fs::OpenOptions::new().create_new(true).write(true).open(out)?;
    file.write_all(&loose)?;
    Ok(())
}

pub(super) fn export_box(source: &Path, exe: &Path, converted: &Path, out: &Path, scale: f32) -> Result<()> {
    if !(0.25..=4.0).contains(&scale) {
        return Err("L’échelle de la caisse doit être comprise entre 0,25 et 4".into());
    }
    let mut sections = read(&fs::read(converted)?)?;
    let drawable = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    if drawable.name != "prop_barrier_windsock_01a.#dr" {
        return Err("Le drawable converti doit provenir du donneur prop_barrier_windsock_01a".into());
    }
    let half = 0.125 * scale;
    let difference = drawable.box_min.into_iter().zip([-half, -half, 0.0])
        .chain(drawable.box_max.into_iter().zip([half, half, half * 2.0]))
        .any(|(actual, expected)| !actual.is_finite() || (actual - expected).abs() > 0.001);
    if difference {
        return Err("Les dimensions visuelles de la caisse diffèrent de l’échelle de collision".into());
    }
    fit_box_collision(&mut sections, scale)?;

    let (mut original, keys, mut patch) = open_donor(source, exe)?;
    fit_drawable_slot(&mut sections, &read_inflated(&patch.body, VIRTUAL_BYTES)?)?;
    patch.body = [sections.virtual_section, sections.physical].concat();
    let plan = plan_patch(&mut original, &keys, &patch)?;
    tequesta_export::write_compact(&mut original, &keys, &[plan], &[patch], out)
}

#[cfg(test)]
mod tests {
    use super::{box_material, SEEN_THROUGH};

    /// What the boxes of prop_am_gate_res_06a_frame carry; a wall of the game carries 0x7646.
    const GATE: u64 = 0xc000_7646;

    #[test]
    fn the_camera_stops_at_walls_floors_and_columns() {
        for (low, high) in [
            ([0.0, 0.0, 0.0], [6.0, 0.16, 4.2]),
            ([0.0, 0.0, -0.3], [8.0, 5.0, 0.0]),
            ([-0.2, -0.2, 0.0], [0.2, 0.2, 3.3]),
            ([0.0, 0.0, 0.0], [3.2, 0.28, 0.175]),
        ] {
            assert_eq!(box_material(GATE, low, high), 0x7646, "{low:?} {high:?}");
        }
    }

    #[test]
    fn the_camera_still_passes_a_low_railing() {
        assert_eq!(box_material(GATE, [0.0, 0.0, 0.0], [4.0, 0.1, 0.95]), GATE);
        assert_eq!(box_material(GATE, [0.0, 0.0, 4.2], [0.08, 6.0, 5.2]), GATE);
    }

    #[test]
    fn only_the_two_options_leave_the_material() {
        let donor = 0x0010_0000_4400_6e3a | SEEN_THROUGH;
        assert_eq!(box_material(donor, [0.0; 3], [1.0; 3]), 0x0010_0000_0400_6e3a);
    }
}
