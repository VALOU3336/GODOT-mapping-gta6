use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use or_io::container::rpf::rsc8::Rsc8;
use or_io::container::rpf::{
    gta6_form_h, gta6_patch::read_row_by_chunks, BodyPatch, Gta6Mount, GtaViKeys, NameResolver,
};
use or_io::gta6::hash::name_hash64;
use or_io::gta6::headerless::{read_dictionary, read_drawable, BoundHolder};
use or_io::gta6::map::{occluders, stream};

use super::{mapper_export, read_inflated, stream_resource, Result};

const BINDINGS: &str = "facades.txt";
/// Names the Mapper's project the files come from; it is no resource.
const PROJECT: &str = "projet.txt";
const MAX_STOCK_FILES: usize = 96;
const MAX_STOCK_BYTES: u64 = 512 << 20;

type ArchivedGroups = BTreeMap<u64, (u64, Gta6Mount)>;

struct StockFile {
    name: String,
    archive: u64,
    key: u64,
    original_digest: String,
    bytes: Vec<u8>,
}

pub(super) fn export(
    archive: &Path,
    exe: &Path,
    request: &Path,
    output: &Path,
    names_dir: Option<&Path>,
) -> Result<()> {
    let install = fs::canonicalize(archive)?;
    let parent = fs::canonicalize(output.parent().ok_or("Dossier de sortie invalide")?)?;
    let output = parent.join(
        output
            .file_name()
            .ok_or("Nom du dossier de sortie absent")?,
    );
    if parent.starts_with(install.parent().ok_or("Dossier du jeu absent")?) || output.exists() {
        return Err("Choisis un nouveau dossier de streaming hors de l’installation du jeu".into());
    }
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let mut file = fs::File::open(archive)?;
    let (patches, _) = mapper_export::plan(&mut file, &keys, archive, request, false)?;
    let names = NameResolver::load_with_defaults(names_dir);
    let resources = prepare_stock_files(&mut file, &keys, &patches, &names)?;

    fs::create_dir(&output)?;
    let mut written = Vec::new();
    let result = (|| -> Result<()> {
        let mut bindings = String::new();
        for stock in resources {
            write_new(output.join(&stock.name), &stock.bytes, &mut written)?;
            bindings.push_str(&format!(
                "{}\t{:016x}\t{:016x}\t{}\n",
                stock.name, stock.archive, stock.key, stock.original_digest,
            ));
            println!(
                "stock {} {:016x} {:016x}",
                stock.name, stock.archive, stock.key
            );
        }
        write_new(output.join(BINDINGS), bindings.as_bytes(), &mut written)
    })();
    if result.is_err() {
        for path in written {
            let _ = fs::remove_file(path);
        }
        let _ = fs::remove_dir(&output);
    }
    result
}

fn write_new(path: PathBuf, bytes: &[u8], written: &mut Vec<PathBuf>) -> Result<()> {
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)?;
    written.push(path);
    Ok(file.write_all(bytes)?)
}

fn archive_groups(file: &mut fs::File, keys: &GtaViKeys) -> Result<ArchivedGroups> {
    let root = Gta6Mount::open_root(file, keys)?;
    let mut groups = BTreeMap::new();
    for row in root
        .archive
        .entries
        .iter()
        .filter(|row| row.is_nested_archive() && row.start.is_some())
    {
        let group = root.open_nested(file, row, keys)?;
        groups.insert(group.base, (row.name64, group));
    }
    Ok(groups)
}

fn prepare_stock_files(
    file: &mut fs::File,
    keys: &GtaViKeys,
    patches: &[BodyPatch],
    names: &NameResolver,
) -> Result<Vec<StockFile>> {
    if patches.is_empty() || patches.len() > MAX_STOCK_FILES {
        return Err("Nombre de ressources de façade hors limites".into());
    }
    let groups = archive_groups(file, keys)?;
    let mut resources = Vec::new();
    let mut seen = BTreeSet::new();
    let mut kinds = BTreeSet::new();
    let mut total_bytes = 0;
    for patch in patches {
        let (archive, group) = groups.get(&patch.base).ok_or("Secteur de façade inconnu")?;
        let row = group
            .archive
            .entries
            .get(patch.entry as usize)
            .ok_or("Ressource de façade inconnue")?;
        let layout = group
            .archive
            .entry_extra(row.index as usize)
            .and_then(|extra| extra.nested)
            .ok_or("Descripteur de façade absent")?;
        let suffix = match layout.resource_type {
            2 => ".zdr",
            6 => ".zbn",
            _ => return Err("Type de ressource de façade incompatible avec le streaming".into()),
        };
        let version = gta6_form_h::version(layout.resource_type).ok_or("Version RSC8 inconnue")?;
        if layout.virtual_size & 0xf != u32::from(version >> 4)
            || layout.flags & 0xf != u32::from(version & 0xf)
        {
            return Err("Le descripteur d’origine ne correspond pas à la version RSC8".into());
        }
        let basename = names.lookup(row.name64).ok_or_else(|| {
            format!(
                "Nom stock absent pour la ressource {:016x}{suffix}",
                row.name64
            )
        })?;
        let stem = basename.strip_suffix(suffix).unwrap_or(basename);
        let name = stock_file_name(stem, suffix, row.name64)?;
        if !seen.insert(name.clone()) {
            return Err("Deux ressources revendiquent le même nom stock".into());
        }
        if stock_row(&groups, row.name64, layout.resource_type).is_none() {
            return Err(format!("Remplacement ambigu : {name}").into());
        }

        let virtual_len = (layout.virtual_size & !0xf) as usize;
        let original = read_row_by_chunks(group, file, keys, row.index)?;
        let old = read_inflated(&original, virtual_len)?;
        let edited = read_inflated(&patch.body, virtual_len)?;
        if old.physical.len() != edited.physical.len() || original == patch.body {
            return Err(format!("Disposition stock ou découpe invalide : {name}").into());
        }
        let bytes = stream_resource::stored_rsc8(edited, version)?;
        total_bytes += bytes.len() as u64;
        if total_bytes > MAX_STOCK_BYTES {
            return Err("Les ressources stock occupent plus de 512 Mio".into());
        }
        let checked = checked_body(&bytes, version, virtual_len, old.physical.len())?;
        if checked.data() != patch.body {
            return Err(format!("Les sections diffèrent après relecture : {name}").into());
        }
        verify_shape(&name, layout.resource_type, &old, &checked)?;
        kinds.insert(layout.resource_type);
        resources.push(StockFile {
            name,
            archive: *archive,
            key: row.name64,
            original_digest: blake3::hash(&original).to_hex().to_string(),
            bytes,
        });
    }
    if kinds != BTreeSet::from([2, 6]) {
        return Err("Une façade requiert son maillage et sa collision".into());
    }
    Ok(resources)
}

fn stock_row(groups: &ArchivedGroups, key: u64, kind: u32) -> Option<(u64, &Gta6Mount, u32)> {
    let mut found = groups.values().flat_map(|(archive, group)| {
        group.archive.entries.iter().filter_map(move |row| {
            if row.name64 != key {
                return None;
            }
            let layout = group.archive.entry_extra(row.index as usize)?.nested?;
            (layout.resource_type == kind).then_some((*archive, group, row.index))
        })
    });
    let first = found.next()?;
    found.next().is_none().then_some(first)
}

fn checked_body(
    bytes: &[u8],
    version: u8,
    virtual_len: usize,
    physical_len: usize,
) -> Result<Rsc8> {
    let words = [
        0x1f00_u32 | u32::from(version),
        (virtual_len as u32) | u32::from(version >> 4),
        (physical_len as u32) | u32::from(version & 0xf),
    ];
    if bytes.len() != 16 + virtual_len + physical_len
        || bytes.get(..4) != Some(b"RSC8")
        || !words
            .iter()
            .enumerate()
            .all(|(i, word)| bytes[4 + 4 * i..8 + 4 * i] == word.to_le_bytes())
    {
        return Err("L’en-tête RSC8 ne correspond pas au format et aux tailles stock".into());
    }
    Ok(Rsc8::from_bytes(bytes)?)
}

/// Reads an edited file again and refuses it when it no longer holds what its original does.
fn verify_shape(
    name: &str,
    kind: u32,
    original: &super::Rpf9Sections,
    edited: &Rsc8,
) -> Result<()> {
    let (v, p) = edited.data().split_at(edited.virtual_size());
    let (old_v, old_p) = (&original.virtual_section[..], &original.physical[..]);
    let same = match kind {
        2 => {
            let before = read_drawable(old_v, Some(old_p))?;
            let after = read_drawable(v, Some(p))?;
            before.name == after.name && before.shaders == after.shaders
        }
        4 => {
            let models = |v, p| -> Result<Vec<(u32, bool)>> {
                let entries = read_dictionary(v, Some(p))?.entries;
                Ok(entries.iter().map(|(code, e)| (*code, e.is_ok())).collect())
            };
            models(old_v, old_p)? == models(v, p)?
        }
        6 => {
            BoundHolder::Bound.read(&read_inflated(edited.data(), edited.virtual_size())?)?;
            true
        }
        _ => {
            let held = |v, p| -> Result<_> {
                let map = stream::from_sections(v, p)?;
                let hidden = occluders::from_sections(v, p)?;
                let lists: Vec<_> = map.prop_lists.iter().map(|l| l.instances.len()).collect();
                let counts = [map.entities.len(), hidden.boxes.len(), hidden.models.len()];
                Ok((map.name, lists, counts))
            };
            held(old_v, old_p)? == held(v, p)?
        }
    };
    if !same {
        return Err(format!("Le contenu de la ressource stock a changé : {name}").into());
    }
    Ok(())
}

pub(super) fn verify(archive: &Path, exe: &Path, folder: &Path) -> Result<usize> {
    let game = fs::canonicalize(archive)?;
    let stock = fs::canonicalize(folder)?;
    if stock.starts_with(game.parent().ok_or("Dossier du jeu absent")?)
        || !fs::symlink_metadata(folder)?.file_type().is_dir()
    {
        return Err("Dossier stock inadapté au streaming".into());
    }
    let bindings = stock.join(BINDINGS);
    let meta = fs::symlink_metadata(&bindings)?;
    if !meta.file_type().is_file() || meta.len() > 32768 {
        return Err("Provenance des façades invalide".into());
    }
    let text = fs::read_to_string(bindings)?;
    let mut expected = BTreeSet::from([BINDINGS]);
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let mut file = fs::File::open(archive)?;
    let groups = archive_groups(&mut file, &keys)?;
    let mut total_bytes = 0;
    for (number, line) in text.lines().enumerate() {
        if number >= MAX_STOCK_FILES {
            return Err("Trop de ressources de façade".into());
        }
        let fields = line.split('\t').collect::<Vec<_>>();
        let [name, archive, key, digest] = fields.as_slice() else {
            return Err("Provenance des façades invalide".into());
        };
        let (stem, ext) = name.rsplit_once('.').ok_or("Extension stock absente")?;
        let (kind, suffix) = match ext {
            "zdr" => (2, ".zdr"),
            "zdd" => (4, ".zdd"),
            "zbn" => (6, ".zbn"),
            "zmap" => (73, ".zmap"),
            _ => return Err("Extension stock inattendue".into()),
        };
        let key = u64::from_str_radix(key, 16)?;
        if stock_file_name(stem, suffix, key)? != *name || !expected.insert(*name) {
            return Err("Nom stock incorrect ou répété".into());
        }
        let (original_archive, group, index) =
            stock_row(&groups, key, kind).ok_or("Ressource stock absente ou ambiguë")?;
        if original_archive != u64::from_str_radix(archive, 16)? {
            return Err("Secteur de provenance différent du jeu installé".into());
        }
        let layout = group
            .archive
            .entry_extra(index as usize)
            .and_then(|extra| extra.nested)
            .ok_or("Descripteur stock absent")?;
        let source_bytes = read_row_by_chunks(group, &mut file, &keys, index)?;
        if blake3::hash(&source_bytes).to_hex().as_str() != *digest {
            return Err(format!("Ressource d’origine différente : {name}").into());
        }
        let original = read_inflated(&source_bytes, (layout.virtual_size & !0xf) as usize)?;
        let path = stock.join(name);
        let info = fs::symlink_metadata(&path)?;
        total_bytes += info.len();
        if !info.file_type().is_file() || info.len() > 128 << 20 || total_bytes > MAX_STOCK_BYTES {
            return Err(format!("Fichier stock incompatible : {name}").into());
        }
        let bytes = fs::read(path)?;
        let version = gta6_form_h::version(kind).ok_or("Version RSC8 stock inconnue")?;
        let edited = checked_body(
            &bytes,
            version,
            original.virtual_section.len(),
            original.physical.len(),
        )?;
        verify_shape(name, kind, &original, &edited)?;
    }
    if expected.len() == 1 {
        return Err("Aucune ressource stock dans le paquet".into());
    }
    for file in fs::read_dir(stock)? {
        let file = file?;
        let known = file.file_name().to_str().is_some_and(|name| {
            expected.contains(name)
                || name == PROJECT && file.metadata().is_ok_and(|meta| meta.len() <= 128)
        });
        if !file.file_type()?.is_file() || !known {
            return Err("Fichier inattendu dans le dossier des ressources stock".into());
        }
    }
    println!(
        "{} ressources stock reliées à l’archive d’origine.",
        expected.len() - 1
    );
    Ok(expected.len() - 1)
}

pub(super) fn stock_file_name(name: &str, suffix: &str, key: u64) -> Result<String> {
    let name = name.to_ascii_lowercase();
    let bare = name.strip_prefix("hi@").unwrap_or(&name);
    if bare.is_empty()
        || name.len() > 112
        || name.starts_with("mapper_")
        || !bare
            .bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_' || c == b'-')
        || name_hash64(name.as_bytes()) != key
    {
        return Err(format!("Nom stock incompatible : {name}").into());
    }
    Ok(format!("{name}{suffix}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use or_io::container::rpf::{Rpf9Form, Rpf9Sections};

    #[test]
    fn stock_names_must_match_their_archive_key_and_cannot_contain_paths() {
        assert_eq!(
            stock_file_name("hi@ds_24_9", ".zbn", 0xb4b421b5e61ec031).unwrap(),
            "hi@ds_24_9.zbn"
        );
        assert!(stock_file_name("hi@ds_24_9", ".zbn", 0).is_err());
        assert!(stock_file_name("../ds_24_9", ".zbn", name_hash64(b"../ds_24_9")).is_err());
        assert!(stock_file_name("mapper_wall", ".zdr", name_hash64(b"mapper_wall")).is_err());
    }

    #[test]
    fn stock_header_preserves_the_bound_version_and_exact_section_sizes() {
        let body = Rpf9Sections {
            form: Rpf9Form::BlockMapped,
            virtual_section: vec![1; 32],
            physical: vec![2; 16],
        };
        let mut bytes = stream_resource::stored_rsc8(body, 0x2f).unwrap();
        let reread = checked_body(&bytes, 0x2f, 32, 16).unwrap();
        assert_eq!(&reread.data()[..32], &[1; 32]);
        assert_eq!(&reread.data()[32..], &[2; 16]);
        assert!(checked_body(&bytes, 0x2f, 16, 32).is_err());
        bytes[12] ^= 1;
        assert!(checked_body(&bytes, 0x2f, 32, 16).is_err());
    }
}
