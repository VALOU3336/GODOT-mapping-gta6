
use super::*;
use or_io::container::rpf::{gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Mount, GtaViKeys};
use or_io::gta6::hash::name_hash64;
use std::collections::{BTreeMap, BTreeSet};


const ATLAS: u64 = 0xbf87340ba0ddc5e9;
pub(super) const PROFILES: &str = include_str!("../../../gta6mapper/data/prop_resource_profiles.tsv");

struct Donor<'a> {
    name: &'a str,
    shader: u32,
    diffuse: u64,
    boxes: usize,
    filter: bool,
    distances: [f32; 2],
    aliases: &'a str,
    palette_to_clear: Option<u64>,
}

fn donor(archive: &str, model: &str) -> Result<Donor<'static>> {
    for line in PROFILES.lines().skip(1) {
        let fields: Vec<_> = line.split('\t').collect();
        let [a, m, _, name, shader, diffuse, _, boxes, _, filter, near, medium, _, aliases, palette, lod_mode] = fields.as_slice() else {
            return Err("Profil de ressources invalide".into());
        };
        if a.eq_ignore_ascii_case(archive) && m.eq_ignore_ascii_case(model) {
            if !matches!(*lod_mode, "imported" | "deterministic") { return Err("Stratégie de détail inconnue".into()); }
            return Ok(Donor { name, shader: u32::from_str_radix(shader, 16)?,
                diffuse: u64::from_str_radix(diffuse, 16)?, boxes: boxes.parse()?, filter: *filter == "1",
                distances: [near.parse()?, medium.parse()?], aliases,
                palette_to_clear: if *palette == "-" { None } else { Some(u64::from_str_radix(palette, 16)?) } });
        }
    }
    Err("Ce donneur ne figure pas dans le profil de ressources vérifié".into())
}

fn profile(mount: &Gta6Mount, index: u32) -> Option<(usize, usize)> {
    let descriptor = mount.archive.entry_extra(index as usize)?.nested?;
    let virtual_len = (descriptor.virtual_size & !0xf) as usize;
    let physical = (descriptor.flags & !0xf) as usize;
    (descriptor.resource_type & 0xff == 2 && virtual_len > 1000 && physical > 9000 && physical < 600_000)
        .then_some((virtual_len, physical))
}

fn components(drawable: &or_io::gta6::headerless::Drawable) -> Option<(usize, Vec<usize>)> {
    let mut triangles = Vec::new();
    if drawable.shaders.len() != 1 || drawable.levels[3].is_some() {
        return None;
    }
    for level in &drawable.levels[..3] {
        let models = level.as_ref()?;
        let [model] = models.as_slice() else { return None };
        let [Ok(mesh)] = model.geometries.as_slice() else { return None };
        if !model.in_main_view() || mesh.shader != 0 { return None }
        triangles.push(mesh.triangles.len());
    }
    let bound = drawable.bound.as_ref()?;
    let boxes = bound.children.iter()
        .filter(|child| matches!(child.bound, Some(Ok(ChildBound::Box { .. })))).count();
    (boxes > 0).then_some((boxes, triangles))
}

fn open(source: &Path, exe: &Path, archive: &str, model: &str) -> Result<(fs::File, GtaViKeys, BodyPatch, Rpf9Sections)> {
    let expected = donor(archive, model)?;
    let archive = u64::from_str_radix(archive, 16)?;
    let model = u64::from_str_radix(model, 16)?;
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Archive build not supported")?;
    let mut source = fs::File::open(source)?;
    let root = Gta6Mount::open_root(&mut source,&keys)?;
    let group_entry = root.archive.entries.iter().find(|r| r.name64 == archive).ok_or("Archive not found")?;
    let group = root.open_nested(&mut source,group_entry,&keys)?;
    let row = group.archive.entries.iter().find(|r| r.name64 == model).ok_or("Model not found")?;
    let (virt,_) = profile(&group,row.index).ok_or("Resource profile unsupported")?;
    let body = read_row_by_chunks(&group,&mut source,&keys,row.index)?;
    let resource = read_inflated(&body,virt)?;
    let drawable = read_drawable(&resource.virtual_section,Some(&resource.physical))?;
    let (boxes, _) = components(&drawable).ok_or("Le profil doit contenir trois LOD et des volumes de collision")?;
    if expected.boxes == 0 || boxes < expected.boxes {
        return Err("Le nombre de volumes natifs est inférieur au profil de collision".into());
    }
    let shader = &drawable.shaders[0];
    if drawable.name.strip_suffix(".#dr") != Some(expected.name) || shader.name_hash != expected.shader
        || shader.texture_keys.first().copied().flatten() != Some(expected.diffuse) {
        return Err("La ressource installée ne correspond pas au matériau du profil vérifié".into());
    }
    Ok((source,keys,BodyPatch{base:group.base,entry:row.index,body},resource))
}

pub(super) fn extract(source: &Path, exe: &Path, archive: &str, model: &str, out: &Path) -> Result<()> {
    let (_,_,_,resource) = open(source,exe,archive,model)?;
    let loose = write_rpf9_resource(&resource)?;
    fs::write(out,loose)?;
    Ok(())
}

fn clear_palette(resource: &mut Rpf9Sections, palette: u64) -> Result<()> {
    use or_io::gta6::headerless::ParameterValue;

    const PALETTE_PARAMETER: u32 = 0x2c8d_7182;
    let data = &mut resource.virtual_section;
    let mut shaders = read_drawable(data, Some(&resource.physical))?.shaders;
    let [shader] = shaders.as_mut_slice() else { return Err("Un seul matériau est attendu".into()); };
    let slot = shader.parameters.iter().find_map(|parameter| match parameter.value {
        ParameterValue::Texture { slot } if parameter.hash == PALETTE_PARAMETER => Some(usize::from(slot)),
        _ => None,
    }).ok_or("Le matériau ne déclare pas de palette")?;
    if shader.texture_keys.get(slot) != Some(&Some(palette)) {
        return Err("La palette native ne correspond pas au profil".into());
    }
    let group = prop_trial::virtual_ptr(data, 0x10)?;
    let shaders_at = prop_trial::virtual_ptr(data, group + 0x10)?;
    let shader_at = prop_trial::virtual_ptr(data, shaders_at)?;
    let bindings = prop_trial::virtual_ptr(data, shader_at + 0x10)?;
    let field = bindings + slot * 8;
    data.get_mut(field..field + 8).ok_or("Liaison de palette hors du matériau")?.fill(0);
    shader.texture_keys[slot] = None;
    if read_drawable(data, Some(&resource.physical))?.shaders != shaders {
        return Err("Le matériau relu diffère après retrait de la palette".into());
    }
    Ok(())
}

pub(super) fn pack(source: &Path, exe: &Path, archive: &str, model: &str, converted: &Path, boxes: &Path, out: &Path, independent: bool) -> Result<()> {
    let profile = donor(archive, model)?;
    let (mut original,keys,mut patch,template) = open(source,exe,archive,model)?;
    let mut edited = read(&fs::read(converted)?)?;
    let before = read_drawable(&template.virtual_section,Some(&template.physical))?;
    let after = read_drawable(&edited.virtual_section,Some(&edited.physical))?;
    if before.name != after.name || before.shaders != after.shaders || before.lod_distances != after.lod_distances {
        return Err("Model name or material changed by converter".into());
    }
    let diffuse = before.shaders[0].texture_keys.first().and_then(|x|*x).ok_or("No diffuse atlas slot")?;
    let target = if independent { profile.diffuse } else { ATLAS };
    if diffuse != target {
        let mut shaders = before.shaders.clone();
        shaders[0].texture_keys[0] = Some(target);
        or_io::gta6::headerless::write_shaders(
            Rpf9Role::Drawable, &mut edited.virtual_section, None, &shaders
        )?;
    }
    if let Some(palette) = profile.palette_to_clear.filter(|_| independent) {
        clear_palette(&mut edited, palette)?;
    }
    let mut distances = before.lod_distances;
    if independent && profile.distances != [0.0; 2] {
        let [near, medium] = profile.distances;
        if !(near > 0.0 && near < medium && medium <= 145.0 && medium < distances[2]) {
            return Err("Distances de la ressource hors limites".into());
        }
        for (index, distance) in [near, medium].into_iter().enumerate() {
            let offset = 0x70 + index * 4;
            let field = edited.virtual_section.get_mut(offset..offset + 4).ok_or("Distances LOD absentes")?;
            if field != distances[index].to_le_bytes() { return Err("Champs de distance inattendus".into()); }
            field.copy_from_slice(&distance.to_le_bytes());
            distances[index] = distance;
        }
    }
    prop_trial::apply_profile_collision_rows(&mut edited, boxes, independent && profile.filter)?;
    let edited = resource_pack::visual(&template,&edited).or_else(|_| resource_pack::visual_with_tail_slack(&template,&edited,16))?;
    let sealed = read_drawable(&edited.virtual_section, Some(&edited.physical))?;
    if sealed.shaders[0].texture_keys[0] != Some(target) || sealed.lod_distances != distances {
        return Err("La texture ou les distances de détail diffèrent après relecture du paquet".into());
    }
    patch.body = [edited.virtual_section,edited.physical].concat();
    let plan = plan_patch(&mut original,&keys,&patch)?;
    tequesta_export::write_compact(&mut original,&keys,&[plan],&[patch],out)
}

fn placement_bindings(content: &str) -> Result<BTreeMap<&str, (&'static str, &'static str)>> {
    let catalogue: BTreeMap<_, _> = PROFILES.lines().skip(1).map(|line| {
        let fields: Vec<_> = line.split('\t').collect();
        (fields[2], (fields[0], fields[1], fields[3]))
    }).collect();
    let mut selected = BTreeMap::new();
    let mut stock_keys = BTreeSet::<u64>::new();
    for line in content.lines() {
        let fields: Vec<_> = line.split_whitespace().collect();
        match fields.as_slice() {
            ["A", _, key, _, _, _, _, _, name] => {
                stock_keys.insert(name_hash64(name.as_bytes()));
                stock_keys.insert(key.parse()?);
            }
            ["H", _, name, _, _, _, _] => {
                stock_keys.insert(name_hash64(name.as_bytes()));
            }
            ["R", _, original, _, _, _, _, key, _, _, _, _, _, replacement] => {
                stock_keys.insert(name_hash64(original.as_bytes()));
                stock_keys.insert(name_hash64(replacement.as_bytes()));
                stock_keys.insert(key.parse()?);
            }
            ["P", _, key, _, _, _, _, _, name, _, _, _] => {
                let &(group, model, expected_name) = catalogue.get(key).ok_or("Profil de placement absent du catalogue")?;
                if *name != expected_name { return Err("Nom du modèle différent du profil de placement".into()); }
                selected.insert(*key, (group, model));
            }
            ["A" | "H" | "R" | "P", ..] => return Err("Placement ou modification du décor invalide".into()),
            _ => {}
        }
    }
    if selected.is_empty() { return Err("Aucun prop natif déclaré dans les placements".into()); }
    for (key, (group, model)) in &selected {
        let expected = donor(group, model)?;
        if stock_keys.contains(&key.parse::<u64>()?) || stock_keys.contains(&name_hash64(expected.name.as_bytes()))
            || expected.aliases.split(',').any(|alias| alias != "-" && stock_keys.contains(&name_hash64(alias.as_bytes()))) {
            return Err(format!("Un modèle d’origine du mapping partage la ressource de {}", expected.name).into());
        }
    }
    Ok(selected)
}

pub(super) fn verify_bindings(source: &Path, exe: &Path, addon: &Path, mapping: &Path) -> Result<()> {
    if fs::metadata(mapping)?.len() > 4 << 20 { return Err("Fichier de placements trop grand".into()); }
    let content = fs::read_to_string(mapping)?;
    let selected = placement_bindings(&content)?;
    let overlay = tequesta_export::open_overlay(addon)?;
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Archive build not supported")?;
    let mut original = fs::File::open(source)?;
    overlay.verify_source(&mut original)?;
    let root = Gta6Mount::open_root(&mut original, &keys)?;
    for (group, model) in selected.values() {
        let expected = donor(group, model)?;
        let archive_hash = u64::from_str_radix(group, 16)?;
        let model_hash = u64::from_str_radix(model, 16)?;
        let group_entry = root.archive.entries.iter().find(|r| r.name64 == archive_hash).ok_or("Archive de prop absente")?;
        let group = root.open_nested(&mut original, group_entry, &keys)?;
        let row = group.archive.entries.iter().find(|r| r.name64 == model_hash).ok_or("Modèle placé absent de l’archive")?;
        let (virt, _) = profile(&group, row.index).ok_or("Profil du modèle incompatible")?;
        let original_body = read_row_by_chunks(&group, &mut original, &keys, row.index)?;
        let mut view = tequesta_export::ArchiveView { file: &mut original, overlay: &overlay, position: 0 };
        let body = read_row_by_chunks(&group, &mut view, &keys, row.index)?;
        if original_body == body { return Err(format!("Géométrie personnalisée absente pour {}", expected.name).into()); }
        let resource = read_inflated(&body, virt)?;
        let drawable = read_drawable(&resource.virtual_section, Some(&resource.physical))?;
        components(&drawable).ok_or("Ressource personnalisée incompatible")?;
        let shader = &drawable.shaders[0];
        if drawable.name.strip_suffix(".#dr") != Some(expected.name) || shader.name_hash != expected.shader
            || shader.texture_keys.first().copied().flatten() != Some(expected.diffuse) {
            return Err(format!("Texture ou matériau incompatibles pour {}", expected.name).into());
        }
    }
    println!("{} liaisons de modèles et textures relues dans le paquet", selected.len());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stock_placements_and_masks_protect_shared_prop_resources() -> Result<()> {
        let prop = "MAPLOADER_WORLD 3\nP cone 3146311967469863486 1 2 3 0 0 prop_am_gate_res_06a_frame 1 0 145\n";
        let allowed = "H original prop_am_bench_04a 1 2 3 0.9\n";
        assert_eq!(placement_bindings(&format!("{prop}{allowed}"))?.len(), 1);
        for conflict in [
            "A original 3146311967469863486 1 2 3 0 0 stock_frame\n",
            "H hinge Prop_Am_Gate_Res_06a_Hinge 1 2 3 0.9\n",
            "R frame prop_am_gate_res_06a_frame 1 2 3 0.9 1 1 2 3 0 0 bench\n",
            "R frame bench 1 2 3 0.9 1 1 2 3 0 0 prop_am_gate_res_06a_frame\n",
        ] {
            let err = placement_bindings(&format!("{prop}{conflict}")).unwrap_err();
            assert!(err.to_string().contains("partage la ressource"));
        }
        let alias = name_hash64(b"prop_am_gate_res_06a_hinge");
        let err = placement_bindings(&format!("{prop}A original {alias} 1 2 3 0 0 stock_hinge\n")).unwrap_err();
        assert!(err.to_string().contains("partage la ressource"));
        Ok(())
    }

    #[test]
    fn profiles_use_unique_model_and_diffuse_slots() -> Result<()> {
        let mut models = BTreeSet::new();
        let mut textures = BTreeSet::new();
        let mut sources = BTreeSet::new();
        for line in PROFILES.lines().skip(1) {
            let fields: Vec<_> = line.split('\t').collect();
            let [archive, hash, key, _, _, _, _, slots, color, filter, _, _, preferred, _, palette, _] = fields.as_slice() else {
                panic!("Invalid resource profile row: {line}");
            };
            let resource = donor(archive, hash)?;
            assert_eq!(u64::from_str_radix(hash, 16)?, key.parse::<u64>()?);
            assert!(models.insert(*key));
            assert!(textures.insert(resource.diffuse));
            assert!((1..=32).contains(&slots.parse::<u8>()?));
            assert_eq!(resource.boxes, slots.parse::<usize>()?);
            assert!(*color == "-" || (color.len() == 8 && u32::from_str_radix(color, 16).is_ok()));
            assert!(matches!(*filter, "0" | "1"));
            assert!(*palette == "-" || (palette.len() == 16 && resource.palette_to_clear.is_some()));
            assert!(preferred.len() == 64 && preferred.bytes().all(|b| b.is_ascii_hexdigit()));
            assert!(sources.insert(*preferred));
        }
        assert!(models.len() >= 10);
        Ok(())
    }
}
