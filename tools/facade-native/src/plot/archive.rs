//! The game's level archive read in parallel, the names of its files and the files already generated
//! that stand in for the archive's.
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

use or_io::container::rpf::{
    gta6_form_h, gta6_patch::read_row_by_chunks, Gta6Mount, GtaViKeys, NameResolver, Rpf9Form,
    Rpf9Sections,
};
use or_io::gta6::hash::name_hash64;

use super::super::{stream_facade, stream_resource};
use super::{explain, Result};

pub(super) const DRAWABLE: u32 = 2;
pub(super) const DICTIONARY: u32 = 4;
pub(super) const BOUND: u32 = 6;
pub(super) const MAP_DATA: u32 = 73;
pub(super) const MAP_TYPES: u32 = 74;

const THREADS: usize = 8;
/// The largest base file read.
const MAX_BASE_FILE: u64 = 256 << 20;

/// The extension the game gives each type of file a plot changes.
pub(super) fn extension(kind: u32) -> &'static str {
    match kind {
        DRAWABLE => ".zdr",
        DICTIONARY => ".zdd",
        BOUND => ".zbn",
        _ => ".zmap",
    }
}

/// One resource of the archive.
#[derive(Debug, Clone, Copy)]
pub(super) struct Row {
    group: usize,
    entry: u32,
    at: u64,
    pub word: u64,
    pub kind: u32,
    virtual_size: u32,
    flags: u32,
}

impl Row {
    fn version(&self) -> Result<u8> {
        let version = gta6_form_h::version(self.kind).ok_or("Version RSC8 inconnue")?;
        if self.virtual_size & 0xf != u32::from(version >> 4)
            || self.flags & 0xf != u32::from(version & 0xf)
        {
            return Err("Le descripteur d’origine ne correspond pas à la version RSC8".into());
        }
        Ok(version)
    }

    pub fn label(&self) -> String {
        format!("{:016x}{}", self.word, extension(self.kind))
    }
}

/// A finished file: its game name, its bytes and where the archive holds the original.
pub(super) struct Output {
    pub name: String,
    pub bytes: Vec<u8>,
    pub archive: u64,
    pub key: u64,
    pub digest: String,
}

pub(super) struct Store {
    path: PathBuf,
    keys: GtaViKeys,
    groups: Vec<(u64, Gta6Mount)>,
    pub rows: Vec<Row>,
    by_word: HashMap<(u32, u64), Vec<usize>>,
    names: NameResolver,
    map_names_held: bool,
    /// Files already generated, by type and name; `None` where a folder holds the name twice.
    base: BTreeMap<(u32, u64), Option<PathBuf>>,
}

impl Store {
    pub fn open(path: &Path, exe: &Path, names: Option<&Path>) -> Result<Self> {
        let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
        let mut file = fs::File::open(path)?;
        let root = Gta6Mount::open_root(&mut file, &keys)?;
        let mut groups = Vec::new();
        let mut rows = Vec::new();
        for outer in &root.archive.entries {
            if !outer.is_nested_archive() || outer.start.is_none() {
                continue;
            }
            let mount = root.open_nested(&mut file, outer, &keys)?;
            for entry in &mount.archive.entries {
                let nested = mount.archive.entry_extra(entry.index as usize);
                let Some(layout) = nested.and_then(|extra| extra.nested) else {
                    continue;
                };
                if matches!(
                    layout.resource_type,
                    DRAWABLE | DICTIONARY | BOUND | MAP_DATA | MAP_TYPES
                ) {
                    rows.push(Row {
                        group: groups.len(),
                        entry: entry.index,
                        at: mount.base + entry.start.unwrap_or(0),
                        word: entry.name64,
                        kind: layout.resource_type,
                        virtual_size: layout.virtual_size,
                        flags: layout.flags,
                    });
                }
            }
            groups.push((outer.name64, mount));
        }
        // Read in the order of the disk.
        rows.sort_by_key(|row| row.at);
        let mut by_word = HashMap::<_, Vec<_>>::new();
        for (index, row) in rows.iter().enumerate() {
            by_word.entry((row.kind, row.word)).or_default().push(index);
        }
        Ok(Self {
            path: path.to_owned(),
            keys,
            groups,
            rows,
            by_word,
            names: NameResolver::load_with_defaults(names),
            map_names_held: false,
            base: BTreeMap::new(),
        })
    }

    pub fn of_kind(&self, kind: u32) -> Vec<usize> {
        (0..self.rows.len())
            .filter(|&i| self.rows[i].kind == kind)
            .collect()
    }

    /// The only row of this type and name; `None` where the archive holds none or several.
    pub fn unique(&self, kind: u32, word: u64) -> Option<usize> {
        match self.by_word.get(&(kind, word))?.as_slice() {
            [one] => Some(*one),
            _ => None,
        }
    }

    pub fn name(&self, word: u64) -> Option<&str> {
        self.names.lookup(word)
    }

    /// `read` over each of `rows` on several threads, each result with its row; the first error stops all.
    pub fn each<T: Send>(
        &self,
        rows: &[usize],
        read: impl Fn(usize, Rpf9Sections) -> Result<T> + Sync,
    ) -> Result<Vec<(usize, T)>> {
        let next = AtomicUsize::new(0);
        let done = Mutex::new(Vec::with_capacity(rows.len()));
        let failed = Mutex::new(None::<String>);
        let work = || -> Result<()> {
            let mut file = fs::File::open(&self.path)?;
            let mut own = Vec::new();
            while let Some(&row) = rows.get(next.fetch_add(1, Ordering::Relaxed)) {
                if failed.lock().is_ok_and(|f| f.is_some()) {
                    return Ok(());
                }
                own.push((row, read(row, self.sections(&mut file, row)?)?));
            }
            done.lock().map_err(|_| "Lecture interrompue")?.extend(own);
            Ok(())
        };
        std::thread::scope(|scope| {
            for _ in 0..THREADS.min(rows.len()) {
                scope.spawn(|| {
                    if let Err(why) = work() {
                        if let Ok(mut slot) = failed.lock() {
                            slot.get_or_insert_with(|| explain(why));
                        }
                    }
                });
            }
        });
        if let Some(why) = failed.into_inner().map_err(|_| "Lecture interrompue")? {
            return Err(why.into());
        }
        let mut done = done.into_inner().map_err(|_| "Lecture interrompue")?;
        if done.len() != rows.len() {
            return Err("Lecture de l’archive incomplète".into());
        }
        done.sort_by_key(|(row, _)| *row);
        Ok(done)
    }

    fn raw(&self, file: &mut fs::File, row: usize) -> Result<Vec<u8>> {
        let row = &self.rows[row];
        Ok(read_row_by_chunks(
            &self.groups[row.group].1,
            file,
            &self.keys,
            row.entry,
        )?)
    }

    fn sections(&self, file: &mut fs::File, row: usize) -> Result<Rpf9Sections> {
        let bytes = self.raw(file, row)?;
        let split = (self.rows[row].virtual_size & !0xf) as usize;
        let (virtual_section, physical) = bytes
            .split_at_checked(split)
            .ok_or("Section virtuelle plus longue que la ressource")?;
        Ok(Rpf9Sections {
            form: Rpf9Form::BlockMapped,
            virtual_section: virtual_section.to_vec(),
            physical: physical.to_vec(),
        })
    }

    /// Whether an edit of this row starts from a file already generated.
    pub fn has_base(&self, row: usize) -> bool {
        self.base
            .contains_key(&(self.rows[row].kind, self.rows[row].word))
    }

    /// The version an edit starts from: the file already generated where there is one. One that
    /// does not have the size and the header of the game's is refused.
    pub fn start_from(&self, row: usize, original: Rpf9Sections) -> Result<Rpf9Sections> {
        let key = (self.rows[row].kind, self.rows[row].word);
        let path = match self.base.get(&key) {
            None => return Ok(original),
            Some(Some(path)) => path,
            Some(None) => {
                let name = self.name(key.1).map_or_else(
                    || self.rows[row].label(),
                    |name| format!("{name}{}", extension(key.0)),
                );
                return Err(format!("Fichier de départ présent deux fois : {name}").into());
            }
        };
        let bytes = match fs::metadata(path)?.len() {
            0..=MAX_BASE_FILE => fs::read(path)?,
            _ => Vec::new(),
        };
        base_sections(&bytes, self.rows[row].version()?, &original).ok_or_else(|| {
            let name = path.file_name().unwrap_or_default().to_string_lossy();
            format!("Le fichier de départ {name} ne correspond pas à celui du jeu").into()
        })
    }

    /// Takes the files of `folders` that carry a name of the game; the first folder that holds a
    /// name wins. Each is read when an edit starts from it: the others are not this run's business.
    pub fn take_base(&mut self, folders: &[&Path]) -> Result<()> {
        for folder in folders {
            let mut files = Vec::new();
            walk(folder, 0, &mut files)?;
            files.sort();
            let mut own = HashSet::new();
            for path in files {
                let Some(key) = base_key(&path) else { continue };
                if !self.by_word.contains_key(&key) {
                    continue;
                }
                match self.base.get_mut(&key) {
                    None => {
                        self.base.insert(key, Some(path));
                        own.insert(key);
                    }
                    Some(held) if own.contains(&key) => *held = None,
                    Some(_) => {}
                }
            }
        }
        Ok(())
    }

    /// The game's name of a row's file, with its extension; `None` where no known name matches or
    /// where the archive holds two files of that name.
    pub fn file_name(&mut self, row: usize) -> Option<String> {
        let Row { word, kind, .. } = self.rows[row];
        self.unique(kind, word)?;
        if self.name(word).is_none() {
            self.derive_name(word, kind);
        }
        let suffix = extension(kind);
        let known = self.name(word)?;
        let stem = known.strip_suffix(suffix).unwrap_or(known);
        stream_facade::stock_file_name(stem, suffix, word).ok()
    }

    /// Looks for the name of `word` among those that follow from the names of the maps.
    fn derive_name(&mut self, word: u64, kind: u32) {
        if kind == MAP_DATA && !self.map_names_held {
            self.map_names_held = true;
            let words: HashSet<u64> = (self.rows.iter())
                .filter(|row| row.kind == MAP_DATA)
                .map(|row| row.word)
                .collect();
            let known: Vec<String> = (words.iter())
                .filter_map(|word| self.name(*word).map(str::to_owned))
                .collect();
            let missing = (words.into_iter())
                .filter(|word| self.name(*word).is_none())
                .collect();
            let found =
                or_io::gta6::map_names::name_maps(known.iter().map(String::as_str), &missing);
            for (word, name) in found {
                self.names.insert(word, name);
            }
        }
        if self.name(word).is_none() {
            let areas: HashSet<String> = (self.rows.iter())
                .filter(|row| row.kind == MAP_DATA)
                .filter_map(|row| self.name(row.word))
                .map(|name| area(name).to_owned())
                .collect();
            let found = areas.iter().find_map(|area| {
                candidates(area)
                    .into_iter()
                    .find(|name| name_hash64(name.as_bytes()) == word)
            });
            if let Some(name) = found {
                self.names.insert(word, name);
            }
        }
    }

    /// `edited` as the file the game streams, read again and compared with what was asked.
    pub fn pack(&self, row: usize, name: String, edited: &Rpf9Sections) -> Result<Output> {
        let raw = self.raw(&mut fs::File::open(&self.path)?, row)?;
        let entry = &self.rows[row];
        let version = entry.version()?;
        let split = (entry.virtual_size & !0xf) as usize;
        let bytes = stream_resource::stored_rsc8(edited.clone(), version)?;
        if edited.virtual_section.len() != split
            || bytes.len() != 16 + raw.len()
            || bytes[..16] != header(version, split, raw.len() - split)
            || bytes[16..16 + split] != edited.virtual_section[..]
            || bytes[16 + split..] != edited.physical[..]
        {
            return Err(format!("La taille ou l’en-tête a changé : {name}").into());
        }
        Ok(Output {
            name,
            bytes,
            archive: self.groups[entry.group].0,
            key: entry.word,
            digest: blake3::hash(&raw).to_hex().to_string(),
        })
    }
}

/// The part of a map's name that names its district.
fn area(map: &str) -> &str {
    const PARTS: [&str; 8] = [
        "_lod",
        "_hd",
        "_slod",
        "_instances",
        "_interior",
        "_occl",
        "_placement",
        "_strm",
    ];
    let end = PARTS.iter().filter_map(|part| map.find(part)).min();
    &map[..end.unwrap_or(map.len())]
}

/// The names a district gives its collisions, its dictionaries and its occlusion.
fn candidates(area: &str) -> Vec<String> {
    let mut names = Vec::new();
    for tail in [
        "",
        "_occl",
        "_lod",
        "_slod",
        "_slod1",
        "_slod2",
        "_slod3",
        "_slod4",
        "_children",
        "_lod_children",
        "_slod_children",
        "_slod1_children",
        "_slod2_children",
        "_slod3_children",
        "_slod4_children",
    ] {
        names.push(format!("{area}{tail}"));
    }
    for number in 0..64 {
        for head in ["", "hi@"] {
            names.push(format!("{head}{area}_{number}"));
        }
    }
    names
}

fn header(version: u8, virtual_len: usize, physical_len: usize) -> [u8; 16] {
    let mut out = [0; 16];
    out[..4].copy_from_slice(b"RSC8");
    let words = [
        0x1f00 | u32::from(version),
        virtual_len as u32 | u32::from(version >> 4),
        physical_len as u32 | u32::from(version & 0xf),
    ];
    for (slot, word) in out[4..].chunks_exact_mut(4).zip(words) {
        slot.copy_from_slice(&word.to_le_bytes());
    }
    out
}

/// The sections of a generated file, where it has the header and the sizes of the archive's.
fn base_sections(bytes: &[u8], version: u8, original: &Rpf9Sections) -> Option<Rpf9Sections> {
    let (v, p) = (original.virtual_section.len(), original.physical.len());
    if bytes.len() != 16 + v + p || bytes[..16] != header(version, v, p) {
        return None;
    }
    Some(Rpf9Sections {
        form: Rpf9Form::BlockMapped,
        virtual_section: bytes[16..16 + v].to_vec(),
        physical: bytes[16 + v..].to_vec(),
    })
}

fn base_key(path: &Path) -> Option<(u32, u64)> {
    let kind = match path.extension()?.to_str()?.to_ascii_lowercase().as_str() {
        "zdr" => DRAWABLE,
        "zdd" => DICTIONARY,
        "zbn" => BOUND,
        "zmap" => MAP_DATA,
        _ => return None,
    };
    let stem = path.file_stem()?.to_str()?.to_ascii_lowercase();
    Some((kind, name_hash64(stem.as_bytes())))
}

fn walk(folder: &Path, depth: usize, files: &mut Vec<PathBuf>) -> Result<()> {
    let refuse = || format!("Dossier de départ illisible : {}", folder.display());
    for entry in fs::read_dir(folder).map_err(|_| refuse())? {
        let entry = entry?;
        let kind = entry.file_type()?;
        if kind.is_file() {
            files.push(entry.path());
        } else if kind.is_dir() && depth < 16 && !entry.file_name().eq_ignore_ascii_case("addon") {
            // What an addon folder holds is new to the game, whatever its name.
            walk(&entry.path(), depth + 1, files)?;
        }
        if files.len() > 100_000 {
            return Err(refuse().into());
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn body(v: usize, p: usize) -> Rpf9Sections {
        Rpf9Sections {
            form: Rpf9Form::BlockMapped,
            virtual_section: vec![1; v],
            physical: vec![2; p],
        }
    }

    #[test]
    fn a_base_file_must_have_the_sizes_and_the_header_of_the_original() {
        let bytes = stream_resource::stored_rsc8(body(32, 16), 0x2f).unwrap();
        assert_eq!(bytes[..16], header(0x2f, 32, 16));
        assert_eq!(
            base_sections(&bytes, 0x2f, &body(32, 16)).unwrap().physical,
            [2; 16]
        );
        assert!(base_sections(&bytes, 0x2f, &body(16, 32)).is_none());
        assert!(base_sections(&bytes, 0x2e, &body(32, 16)).is_none());
        assert!(base_sections(&bytes[..63], 0x2f, &body(32, 16)).is_none());
        assert!(base_sections(b"", 0x2f, &body(32, 16)).is_none());
    }

    #[test]
    fn a_base_file_is_known_by_its_type_and_its_name() {
        let key = |name: &str| base_key(Path::new(name));
        assert_eq!(key("a/HI@xx_1.ZBN"), Some((BOUND, name_hash64(b"hi@xx_1"))));
        assert_eq!(key("a/xx.zmap"), Some((MAP_DATA, name_hash64(b"xx"))));
        assert_eq!(key("a/facades.txt"), None);
    }

    #[test]
    fn a_district_names_its_collisions_and_its_far_models() {
        assert_eq!(area("zq_16_lod_41_235_343"), "zq_16");
        assert_eq!(area("zq_16b_interior_shop_milo_"), "zq_16b");
        assert_eq!(area("zq2_occl"), "zq2");
        let names = candidates("zq_16");
        for name in [
            "zq_16_slod1_children",
            "hi@zq_16_2",
            "zq_16_0",
            "zq_16_occl",
        ] {
            assert!(names.iter().any(|n| n == name), "{name}");
        }
    }
}
