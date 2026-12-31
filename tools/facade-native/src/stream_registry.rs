use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::Path;

use or_io::container::rpf::{gta6_patch::read_row_by_chunks, Gta6Mount, GtaViKeys};
use or_io::gta6::hash::{name_hash32, name_hash64};
use or_io::hash::literal_string_hash;
use or_io::meta::binary::rbm::{
    gta6::read_model,
    schema::{RbmClass, RbmDataBlock, RbmModel},
};

use super::Result;

const VIRTUAL: u64 = 0x5000_0000;
const BLOCK_MASK: u64 = 0xfff;
const OFFSET_SHIFT: u32 = 20;
const HEADER: usize = 16;
const MAX_STREAM_FILES: usize = 256;
const MAX_MODELS: usize = MAX_STREAM_FILES - PROFILES.len();
// Keep in sync with MapRuntimePackage.h.
const MAX_PLACEMENTS: usize = 8192;
const MAX_PLACEMENT_LINE: usize = 512;
const MAP_TYPES: u32 = literal_string_hash(b"CMapTypes");
const ARCHETYPE: u32 = literal_string_hash(b"CBaseArchetypeDef");
const INVALID: &str = "Le registre natif ne correspond pas au format vérifié.";

struct Profile {
    name: &'static str,
    archive: u64,
    entry: u64,
    donor_key: u64,
    digest: &'static str,
    capacity: usize,
}

const PROFILES: [Profile; 3] = [
    Profile {
        name: "am_electronics",
        archive: 0xbd49_6102_968a_c38e,
        entry: 0xdcdc_332d_bdb1_bf13,
        donor_key: 0x450f_449e_3d93_f610,
        digest: "54c3c0c2c5a5e79a899485d3c45a5ced59519f8d71cdfa21abadf986454f0224",
        capacity: 42,
    },
    Profile {
        name: "am_chairs",
        archive: 0xaa0f_5b0e_ce2f_90dd,
        entry: 0x82ce_4e4b_f6a1_2370,
        donor_key: 0x20ac_7cf7_82d0_987b,
        digest: "bb59fba598d4e953d721862d8ee9122ed173e2dc6da1bd523619e493b53745d3",
        capacity: 161,
    },
    Profile {
        name: "am_tables",
        archive: 0xb7fb_707c_2b4b_1109,
        entry: 0xd3a3_b4af_a5f6_1422,
        donor_key: 0x2076_b119_d23b_e3d4,
        digest: "575984d0eebb10847eb11a5c2ec5d37753caa016b66f8dad0384e0ab33b095ec",
        capacity: 91,
    },
];

struct Asset {
    name: String,
    low: [f32; 3],
    high: [f32; 3],
}

pub(super) fn valid_asset_name(name: &str) -> bool {
    name.starts_with("mapper_")
        && name.len() <= 63
        && name
            .bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_')
}

impl Asset {
    fn open(path: &Path) -> Result<Self> {
        let name = path
            .file_stem()
            .and_then(|value| value.to_str())
            .ok_or(INVALID)?;
        if !valid_asset_name(name) {
            return Err(format!("Nom de ressource personnalisée invalide : {name}").into());
        }
        let bytes = fs::read(path)?;
        if bytes.get(..4) != Some(b"RSC8") || word(&bytes, 4)? >> 8 != 0x1f {
            return Err(format!("En-tête de maillage invalide : {name}").into());
        }
        let virtual_len = (word(&bytes, 8)? & 0x7fff_fff0) as usize;
        let physical_len = (word(&bytes, 12)? & !15) as usize;
        if virtual_len < 0xe0
            || physical_len == 0
            || bytes.len() != HEADER + virtual_len + physical_len
        {
            return Err(format!("Sections de maillage invalides : {name}").into());
        }
        let drawable = &bytes[HEADER..HEADER + virtual_len];
        let low = vector(drawable, 0x30)?;
        let high = vector(drawable, 0x40)?;
        if low
            .iter()
            .zip(high)
            .any(|(a, b)| !a.is_finite() || !b.is_finite() || *a >= b)
        {
            return Err(format!("Dimensions du maillage invalides : {name}").into());
        }
        Ok(Self {
            name: name.into(),
            low,
            high,
        })
    }
}

fn bytes<const N: usize>(data: &[u8], at: usize) -> Result<[u8; N]> {
    Ok(data
        .get(at..at.saturating_add(N))
        .ok_or(INVALID)?
        .try_into()?)
}

fn word(data: &[u8], at: usize) -> Result<u32> {
    Ok(u32::from_le_bytes(bytes(data, at)?))
}

fn wide(data: &[u8], at: usize) -> Result<u64> {
    Ok(u64::from_le_bytes(bytes(data, at)?))
}

fn put(data: &mut [u8], at: usize, bytes: &[u8]) -> Result<()> {
    data.get_mut(at..at.saturating_add(bytes.len()))
        .ok_or(INVALID)?
        .copy_from_slice(bytes);
    Ok(())
}

fn vector(data: &[u8], at: usize) -> Result<[f32; 3]> {
    Ok([
        f32::from_le_bytes(bytes(data, at)?),
        f32::from_le_bytes(bytes(data, at + 4)?),
        f32::from_le_bytes(bytes(data, at + 8)?),
    ])
}

fn put_vector(data: &mut [u8], at: usize, point: [f32; 3]) -> Result<()> {
    for (i, n) in point.into_iter().enumerate() {
        put(data, at + i * 4, &n.to_le_bytes())?;
    }
    Ok(())
}

fn virtual_offset(address: u64) -> Result<usize> {
    let offset = address
        .checked_sub(VIRTUAL)
        .filter(|n| *n < 0x1000_0000)
        .ok_or(INVALID)?;
    Ok(offset as usize)
}

fn field(class: &RbmClass, name: &[u8]) -> Result<usize> {
    let key = literal_string_hash(name);
    Ok(class
        .entries
        .iter()
        .find(|e| e.name_hash == key)
        .ok_or(INVALID)?
        .offset as usize)
}

fn block(model: &RbmModel, pointer: u64) -> Result<(&RbmDataBlock, usize)> {
    let data = model.block((pointer & BLOCK_MASK) as i32).ok_or(INVALID)?;
    let offset = (pointer >> OFFSET_SHIFT) as usize;
    if offset >= data.data.len() {
        return Err(INVALID.into());
    }
    Ok((data, offset))
}

fn archetypes(model: &RbmModel) -> Result<(&RbmDataBlock, usize, Vec<u64>)> {
    let root = model.block(model.root_block_id as i32).ok_or(INVALID)?;
    if root.data_type != MAP_TYPES {
        return Err(INVALID.into());
    }
    let array = field(model.class_for(MAP_TYPES).ok_or(INVALID)?, b"archetypes")?;
    let count = u16::from_le_bytes(bytes(&root.data, array + 8)?) as usize;
    let (list, offset) = block(model, wide(&root.data, array)?)?;
    let items = (0..count)
        .map(|i| wide(&list.data, offset + 8 * i))
        .collect::<Result<Vec<_>>>()?;
    Ok((list, virtual_offset(root.data_addr)? + array, items))
}

fn registry(stock: &[u8], profile: &Profile, assets: &[&Asset]) -> Result<(Vec<u8>, usize)> {
    let model = read_model(stock, &[])?;
    let (list, array, old) = archetypes(&model)?;
    let class = model.class_for(ARCHETYPE).ok_or(INVALID)?;
    let hard_names = [
        field(class, b"name")?,
        field(class, b"assetName")?,
        field(class, b"physicsDictionary")?,
    ];
    let mut template = None;
    for pointer in &old {
        let (data, pos) = block(&model, *pointer)?;
        if data.data_type == ARCHETYPE && wide(&data.data, pos + 8)? == profile.donor_key {
            template = Some(
                data.data
                    .get(pos..pos + class.data_size as usize)
                    .ok_or(INVALID)?,
            );
            break;
        }
    }
    let template = template.ok_or(INVALID)?;
    let name = word(template, hard_names[0])?;
    if word(template, field(class, b"assetType")?)? != 2
        || wide(template, 32)? != profile.donor_key
        || word(template, hard_names[1])? != name
        || word(template, hard_names[2])? != name
    {
        return Err(INVALID.into());
    }
    let count = model.data_blocks.len();
    let structure_end =
        virtual_offset(wide(stock, 0x28)?)? + 32 * u16::from_le_bytes(bytes(stock, 0x48)?) as usize;
    let enums = u16::from_le_bytes(bytes(stock, 0x4a)?) as usize;
    let enum_end = if enums == 0 {
        0
    } else {
        virtual_offset(wide(stock, 0x30)?)? + 32 * enums
    };
    let used = stock.iter().rposition(|b| *b != 0).ok_or(INVALID)? + 1;
    let occupied = model.data_blocks.iter().try_fold(used, |end, data| {
        Ok::<usize, Box<dyn std::error::Error>>(
            end.max(virtual_offset(data.data_addr)? + data.data.len()),
        )
    })?;
    let entries = occupied
        .max(structure_end)
        .max(enum_end)
        .next_multiple_of(16);
    let list_at = (entries + template.len() * assets.len()).next_multiple_of(16);
    let new_len = old.len() + assets.len();
    let table = (list_at + new_len * 8).next_multiple_of(16);
    let old_table = virtual_offset(wide(stock, 0x38)?)?;
    let end = table + (count + 2) * 16;
    if count + 2 > BLOCK_MASK as usize
        || new_len > u16::MAX as usize
        || end > stock.len()
        || stock[entries..end].iter().any(|b| *b != 0)
    {
        return Err(format!(
            "Le registre {} manque de place pour {} modèles.",
            profile.name,
            assets.len()
        )
        .into());
    }
    let mut body = stock.to_vec();
    put(&mut body, table, &stock[old_table..old_table + count * 16])?;
    for (i, (kind, len, offset)) in [
        (ARCHETYPE, template.len() * assets.len(), entries),
        (list.data_type, new_len * 8, list_at),
    ]
    .into_iter()
    .enumerate()
    {
        let block_at = table + (count + i) * 16;
        put(&mut body, block_at, &kind.to_le_bytes())?;
        put(&mut body, block_at + 4, &(len as u32).to_le_bytes())?;
        put(
            &mut body,
            block_at + 8,
            &(VIRTUAL + offset as u64).to_le_bytes(),
        )?;
    }
    put(&mut body, 0x38, &(VIRTUAL + table as u64).to_le_bytes())?;
    put(&mut body, 0x4c, &((count + 2) as u16).to_le_bytes())?;
    put(&mut body, array, &((count + 2) as u64).to_le_bytes())?;
    put(&mut body, array + 8, &(new_len as u16).to_le_bytes())?;
    put(&mut body, array + 10, &(new_len as u16).to_le_bytes())?;
    for (i, pointer) in old.iter().enumerate() {
        put(&mut body, list_at + 8 * i, &pointer.to_le_bytes())?;
    }

    let guid_field = field(class, b"guid")?;
    let id_field = field(class, b"id")?;
    let box_min = field(class, b"bbMin")?;
    let box_max = field(class, b"bbMax")?;
    let center_field = field(class, b"bsCentre")?;
    let radius_field = field(class, b"bsRadius")?;
    let distance = field(class, b"lodDist")?;
    let mut new_pointers = Vec::with_capacity(assets.len());
    for (i, asset) in assets.iter().enumerate() {
        let offset = i * template.len();
        let pointer = (count + 1) as u64 | (offset as u64) << OFFSET_SHIFT;
        new_pointers.push(pointer);
        put(
            &mut body,
            list_at + 8 * (old.len() + i),
            &pointer.to_le_bytes(),
        )?;
        let record = &mut body[entries + offset..entries + offset + template.len()];
        record.copy_from_slice(template);
        let key = name_hash64(asset.name.as_bytes());
        put(record, 8, &key.to_le_bytes())?;
        put(record, 32, &key.to_le_bytes())?;
        let code = name_hash32(asset.name.as_bytes());
        for at in hard_names {
            put(record, at, &code.to_le_bytes())?;
        }
        let guid = name_hash64(format!("vise-addon:{}", asset.name).as_bytes()).to_le_bytes();
        put(record, guid_field, &guid)?;
        put(record, id_field, &guid)?;
        let center: [f64; 3] = std::array::from_fn(|axis| {
            let low = f64::from(asset.low[axis]);
            low + (f64::from(asset.high[axis]) - low) * 0.5
        });
        let radius = center
            .iter()
            .zip(asset.high)
            .map(|(a, b)| (f64::from(b) - a).powi(2))
            .sum::<f64>()
            .sqrt() as f32;
        if !radius.is_finite() {
            return Err(
                format!("Le rayon de visibilité dépasse le format : {}", asset.name).into(),
            );
        }
        put_vector(record, box_min, asset.low)?;
        put_vector(record, box_max, asset.high)?;
        put_vector(record, center_field, center.map(|n| n as f32))?;
        put(record, radius_field, &radius.to_le_bytes())?;
        put(record, distance, &145.0_f32.to_le_bytes())?;
    }

    let read = read_model(&body, &[])?;
    let (_, _, items) = archetypes(&read)?;
    let root = model.block(model.root_block_id as i32).ok_or(INVALID)?;
    let relative_array = array - virtual_offset(root.data_addr)?;
    let original_unchanged = model
        .data_blocks
        .iter()
        .zip(&read.data_blocks)
        .enumerate()
        .all(|(i, (a, b))| {
            if i + 1 != model.root_block_id as usize {
                return a == b;
            }
            a.data_type == b.data_type
                && a.data_addr == b.data_addr
                && a.data.get(..relative_array) == b.data.get(..relative_array)
                && a.data.get(relative_array + 12..) == b.data.get(relative_array + 12..)
        });
    if !original_unchanged
        || read.data_blocks.len() != count + 2
        || items.len() != new_len
        || items[..old.len()] != old
        || items[old.len()..] != new_pointers
    {
        return Err("Les entrées stock ont changé pendant la relecture du registre.".into());
    }
    for (asset, pointer) in assets.iter().zip(new_pointers) {
        let (data, pos) = block(&read, pointer)?;
        if data.data_type != ARCHETYPE
            || word(&data.data, pos + hard_names[0])? != name_hash32(asset.name.as_bytes())
            || wide(&data.data, pos + 32)? != name_hash64(asset.name.as_bytes())
        {
            return Err("La définition personnalisée relue ne correspond pas au maillage.".into());
        }
    }
    let mut file = Vec::with_capacity(HEADER + body.len());
    file.extend_from_slice(b"RSC8");
    file.extend_from_slice(&0x1f03_u32.to_le_bytes());
    file.extend_from_slice(&(body.len() as u32).to_le_bytes());
    file.extend_from_slice(&3_u32.to_le_bytes());
    file.extend_from_slice(&body);
    Ok((file, old.len()))
}

fn checked_stream(levels: &Path, stream: &Path) -> Result<std::path::PathBuf> {
    let install = fs::canonicalize(levels)?
        .parent()
        .ok_or("Archive du jeu introuvable")?
        .to_owned();
    let stream = fs::canonicalize(stream)?;
    if stream.starts_with(install) {
        return Err(
            "Le dossier des ressources doit être distinct de l’installation du jeu.".into(),
        );
    }
    Ok(stream)
}

fn assets_in(stream: &Path) -> Result<Vec<Asset>> {
    let addon = stream.join("addon");
    match fs::symlink_metadata(&addon) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Ok(info) if info.file_type().is_dir() && fs::canonicalize(&addon)? == addon => (),
        _ => return Err("Dossier des maillages de streaming invalide.".into()),
    }
    let mut assets = Vec::new();
    let mut total_bytes = 0;
    for file in fs::read_dir(addon)? {
        let file = file?;
        if file.path().extension().and_then(|ext| ext.to_str()) != Some("zdr") {
            return Err("Le dossier des maillages contient une ressource inattendue.".into());
        }
        let size = file.metadata()?.len();
        if !file.file_type()?.is_file() || size > 128 << 20 {
            return Err("Maillage de streaming incompatible.".into());
        }
        total_bytes += size;
        // Leave room for placement data and the three registry resources.
        if total_bytes > 508 << 20 || assets.len() == MAX_MODELS {
            return Err("Le paquet de maillages dépasse la capacité de streaming vérifiée.".into());
        }
        assets.push(Asset::open(&file.path())?);
    }
    assets.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(assets)
}

type RegistryFile = (String, Vec<u8>, usize, usize);

fn build_registries(levels: &Path, exe: &Path, assets: &[Asset]) -> Result<Vec<RegistryFile>> {
    let names = assets
        .iter()
        .map(|a| name_hash32(a.name.as_bytes()))
        .collect::<BTreeSet<_>>();
    let keys64 = assets
        .iter()
        .map(|a| name_hash64(a.name.as_bytes()))
        .collect::<BTreeSet<_>>();
    if names.len() != assets.len() || keys64.len() != assets.len() {
        return Err("Deux modèles personnalisés partagent un identifiant natif.".into());
    }
    let mut groups = [Vec::new(), Vec::new(), Vec::new()];
    let mut pending = assets.iter();
    loop {
        let before: usize = groups.iter().map(Vec::len).sum();
        for (group, profile) in groups.iter_mut().zip(&PROFILES) {
            if group.len() < profile.capacity {
                if let Some(asset) = pending.next() {
                    group.push(asset);
                }
            }
        }
        if groups.iter().map(Vec::len).sum::<usize>() == before {
            break;
        }
    }

    if pending.next().is_some() {
        return Err("Capacité des registres de modèles dépassée.".into());
    }
    let keys = GtaViKeys::for_install_with(None, Some(exe))?
        .ok_or("Version des archives non prise en charge")?;
    let mut original = fs::File::open(levels)?;
    let root = Gta6Mount::open_root(&mut original, &keys)?;
    let mut ready = Vec::new();
    for (profile, models) in PROFILES.iter().zip(&groups) {
        let group = root
            .archive
            .entries
            .iter()
            .find(|r| r.name64 == profile.archive)
            .ok_or(INVALID)?;
        let mounted = root.open_nested(&mut original, group, &keys)?;
        let entry = mounted
            .archive
            .entries
            .iter()
            .find(|r| r.name64 == profile.entry)
            .ok_or(INVALID)?;
        let meta = mounted
            .archive
            .entry_extra(entry.index as usize)
            .and_then(|e| e.nested)
            .ok_or(INVALID)?;
        if meta.flags & !0xf != 0 || meta.resource_type & 0xff != 74 {
            return Err(INVALID.into());
        }
        let body = read_row_by_chunks(&mounted, &mut original, &keys, entry.index)?;
        let sections = super::read_inflated(&body, (meta.virtual_size & !0xf) as usize)?;
        let raw = &sections.virtual_section;
        if !sections.physical.is_empty() || blake3::hash(raw).to_hex().as_str() != profile.digest {
            return Err(format!(
                "L’archive d’origine ne correspond pas au profil {}",
                profile.name
            )
            .into());
        }
        let stock = read_model(raw, &[])?;
        for pointer in archetypes(&stock)?.2 {
            let (block, offset) = block(&stock, pointer)?;
            let class = stock.class_for(block.data_type).ok_or(INVALID)?;
            let name = word(&block.data, offset + field(class, b"name")?)?;
            if names.contains(&name) || keys64.contains(&wide(&block.data, offset + 8)?) {
                return Err(
                    "Un modèle personnalisé partage le nom d’un archétype d’origine.".into(),
                );
            }
        }
        if !models.is_empty() {
            let (bytes, stock_count) = registry(raw, profile, models)?;
            ready.push((
                format!("{}.ztyp", profile.name),
                bytes,
                stock_count,
                models.len(),
            ));
        }
    }
    Ok(ready)
}

pub(super) fn compile(levels: &Path, exe: &Path, stream: &Path) -> Result<()> {
    let stream = checked_stream(levels, stream)?;
    let assets = assets_in(&stream)?;
    if assets.is_empty() {
        return Err("Le paquet ne contient aucun maillage à enregistrer.".into());
    }
    let ready = build_registries(levels, exe, &assets)?;
    for (name, _, _, _) in &ready {
        let path = stream.join(name);
        if path.exists() {
            return Err(format!("Le registre existe déjà : {}", path.display()).into());
        }
    }
    for (name, bytes, stock_count, models) in ready {
        let path = stream.join(name);
        let mut file = fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .open(&path)?;
        file.write_all(&bytes)?;
        println!(
            "{} : {stock_count} définitions d’origine, {models} modèles ajoutés",
            path.display()
        );
    }
    Ok(())
}

pub(super) fn verify(levels: &Path, exe: &Path, stream: &Path, mapping: &Path) -> Result<()> {
    let stream = checked_stream(levels, stream)?;
    let assets = assets_in(&stream)?;
    let ready = if assets.is_empty() {
        Vec::new()
    } else {
        build_registries(levels, exe, &assets)?
    };
    let expected = ready
        .iter()
        .map(|(name, ..)| name.as_str())
        .collect::<BTreeSet<_>>();
    let mut has_stock = false;
    for file in fs::read_dir(&stream)? {
        let file = file?;
        let name = file.file_name();
        if name == "addon" && file.file_type()?.is_dir() {
            continue;
        }
        if name == "stock" && file.file_type()?.is_dir() {
            has_stock = true;
            continue;
        }
        if !file.file_type()?.is_file()
            || !name.to_str().is_some_and(|name| expected.contains(name))
        {
            return Err("Le dossier de streaming contient un fichier inattendu.".into());
        }
    }
    if assets.is_empty() && !has_stock {
        return Err("Le paquet ne contient aucune ressource streamée.".into());
    }
    for (name, expected, ..) in &ready {
        let path = stream.join(name);
        let info = fs::symlink_metadata(&path)?;
        if !info.file_type().is_file()
            || info.len() != expected.len() as u64
            || fs::read(path)? != *expected
        {
            return Err(
                format!("Le registre {name} diffère des maillages et du jeu d’origine.").into(),
            );
        }
    }
    let models = assets
        .iter()
        .map(|asset| (asset.name.as_str(), name_hash64(asset.name.as_bytes())))
        .collect::<BTreeMap<_, _>>();
    verify_placements(mapping, &models)?;
    use super::terrain_material::{Effect, Material};
    let mut materials = BTreeMap::new();
    for asset in &assets {
        let effect = Effect::for_name(&asset.name);
        if let Some(effect) = effect {
            if let std::collections::btree_map::Entry::Vacant(slot) = materials.entry(effect) {
                slot.insert(Material::from_game(levels, exe, effect)?);
            }
        }
        verify_drawable(
            &stream.join("addon").join(format!("{}.zdr", asset.name)),
            &asset.name,
            effect.and_then(|e| materials.get(&e)),
        )?;
    }
    if has_stock {
        let stock = stream.join("stock");
        if fs::canonicalize(&stock)? != stock {
            return Err("Dossier des façades lié à un autre emplacement.".into());
        }
        let stock_count = super::stream_facade::verify(levels, exe, &stock)?;
        if assets.len() + ready.len() + stock_count > MAX_STREAM_FILES {
            return Err("Le paquet mixte dépasse 256 ressources streamées.".into());
        }
    }
    println!(
        "{} maillages, {} registres et leurs placements relus.",
        assets.len(),
        ready.len()
    );
    Ok(())
}

fn verify_placements(mapping: &Path, models: &BTreeMap<&str, u64>) -> Result<()> {
    let info = fs::symlink_metadata(mapping)?;
    if !info.file_type().is_file() || info.len() > 4 << 20 {
        return Err("Fichier de placements incompatible.".into());
    }
    verify_placement_rows(&fs::read_to_string(mapping)?, models)
}

fn verify_placement_rows(text: &str, models: &BTreeMap<&str, u64>) -> Result<()> {
    let mut lines = text.split_terminator('\n');
    if lines
        .next()
        .map(|line| line.strip_suffix('\r').unwrap_or(line))
        != Some("MAPLOADER_WORLD 3")
    {
        return Err("Format des placements streamés incompatible.".into());
    }
    let mut ids = BTreeSet::new();
    let mut placed = BTreeSet::new();
    for (number, line) in lines.enumerate() {
        let row = line.trim_start_matches([' ', '\t', '\r']);
        if row.is_empty() || row.starts_with('#') {
            continue;
        }
        let invalid = || {
            format!(
                "Opération invalide à la ligne {} des placements.",
                number + 2
            )
        };
        if ids.len() == MAX_PLACEMENTS {
            return Err(
                format!("Le chargeur accepte {MAX_PLACEMENTS} opérations par export.").into(),
            );
        }
        let mut fields = row.split_ascii_whitespace();
        let kind = fields.next().ok_or_else(invalid)?;
        let id = fields.next().ok_or_else(invalid)?;
        if line.len() > MAX_PLACEMENT_LINE
            || id.len() > 48
            || !id
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'-'))
            || !ids.insert(id)
            || !matches!(kind, "A" | "H" | "R" | "P")
        {
            return Err(invalid().into());
        }
        if kind != "P" {
            continue;
        }
        let fields = fields.collect::<Vec<_>>();
        let [key, _, _, _, _, model_kind, name, collision, damage, distance] = fields.as_slice()
        else {
            return Err("Un placement de prop contient des champs invalides.".into());
        };
        if *model_kind != "0"
            || !matches!(distance.parse::<i32>(), Ok(30..=155))
            || !matches!(*collision, "0" | "1")
            || !matches!(*damage, "0" | "1")
            || models.get(name).copied() != Some(key.parse::<u64>()?)
        {
            return Err(format!("Le placement ne correspond pas au maillage {name}.").into());
        }
        placed.insert(*name);
    }
    if placed.len() != models.len() {
        return Err("Un maillage streamé ne correspond à aucun placement.".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fmt::Write as _;

    #[test]
    fn placement_limits_count_stock_rows_and_distinct_ids() {
        let models = BTreeMap::from([("mapper_test", 5)]);
        let mut input =
            String::from("MAPLOADER_WORLD 3\r\nP prop 5 0 0 0 0 0 mapper_test 1 0 145\r\n");
        for i in 1..MAX_PLACEMENTS {
            writeln!(input, "A stock_{i} 3 0 0 0 0 0 sample").unwrap();
        }
        input.push_str(" \t# commentaire\r\n\r\n");
        assert!(verify_placement_rows(&input, &models).is_ok());
        input.push_str("H overflow sample 0 0 0 0.3\n");
        assert!(verify_placement_rows(&input, &models).is_err());
        for extra in [
            "H prop sample 0 0 0 0.3\n".to_string(),
            format!("A {} 3 0 0 0 0 0 sample\n", "x".repeat(513)),
        ] {
            let input =
                format!("MAPLOADER_WORLD 3\nP prop 5 0 0 0 0 0 mapper_test 1 0 145\n{extra}");
            assert!(verify_placement_rows(&input, &models).is_err());
        }
    }
}

fn verify_drawable(
    path: &Path,
    name: &str,
    reference: Option<&super::terrain_material::Material>,
) -> Result<()> {
    use or_io::gta6::headerless::{read_drawable, read_drawable_head, ChildBound};

    let bytes = fs::read(path)?;
    let split = HEADER + (word(&bytes, 8)? & 0x7fff_fff0) as usize;
    let (virtual_section, physical) = (&bytes[HEADER..split], &bytes[split..]);
    let draw = read_drawable(virtual_section, Some(physical))?;
    super::stream_model::checked_triangle_counts(&draw).map_err(|why| format!("{name} : {why}"))?;
    let header = read_drawable_head(virtual_section, Some(physical), false)?;
    let key = name_hash64(format!("{name}_albedo").as_bytes());
    let collision = draw.bound.as_ref().is_some_and(|shape| {
        (1..=16).contains(&shape.children.len())
            && shape
                .children
                .iter()
                .all(|child| matches!(child.bound, Some(Ok(ChildBound::Box { .. }))))
    });
    let collision = (collision && !name.starts_with("mapper_t3_"))
        || super::terrain_collision::verify(virtual_section, &draw).is_ok();
    let albedo = header.textures.len() == 1
        && header.textures[0]
            .as_ref()
            .is_ok_and(|texture| texture.key == key && texture.texture.texture.is_ok());
    let material = if super::terrain_material::Effect::for_name(name).is_some() {
        reference.is_some_and(|b| draw.shaders.first() == Some(&b.painted(key)))
    } else {
        draw.shaders.first().and_then(|s| s.texture_keys.first()) == Some(&Some(key))
    };
    if draw.name != format!("{name}.#dr")
        || draw.shaders.len() != 1
        || !material
        || draw.levels[..3].iter().any(Option::is_none)
        || !collision
        || !albedo
    {
        return Err(format!(
            "Maillage, matériau, niveau de détail ou collision invalide pour {name}."
        )
        .into());
    }
    Ok(())
}
