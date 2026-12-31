//! Prepared models: in memory on their way to the editor, or in a folder kept between
//! sessions and within a size.
use std::collections::{HashMap, HashSet};
use std::fs;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, RwLock};
use std::time::{Duration, SystemTime};

use anyhow::Result;
use openrage_app::gta6::world::Lod;
use sha2::{Digest, Sha256};

use crate::memory::{Blob, Memory};
use crate::package::{self, Entry, Place, Textures, publish};

/// Textures are at most this wide and high, like the ones the editor showed before.
pub const SIDE: u32 = 1024;
/// Left free on the disk, whatever else is on it: a folder of models shrinks to stay clear of it.
const RESERVE: u64 = 4 << 30;
/// Files another Mapper may just have written are left alone.
const RECENT: Duration = Duration::from_secs(3600);

pub struct Store {
    place: Place,
    textures: Textures,
    /// What a folder may hold, and what is in it.
    limit: u64,
    shelf: Mutex<Shelf>,
    /// Held by those who write models, and alone by the one who removes some.
    gate: RwLock<()>,
}

struct Kept { used: i64, size: u64, textures: Vec<String> }

/// What is in the folder, and when it was last shown: a count from the start on, less than
/// nothing for what only earlier sessions showed.
#[derive(Default)]
struct Shelf {
    clock: i64,
    total: u64,
    models: HashMap<u32, Kept>,
    /// How many models name a texture, and its size.
    textures: HashMap<String, (usize, u64)>,
}

impl Shelf {
    fn add_new(&mut self, model: u32, size: u64, textures: Vec<Entry>) {
        self.clock += 1;
        self.add(model, size, textures, self.clock);
    }

    fn add(&mut self, model: u32, size: u64, textures: Vec<Entry>, used: i64) {
        if self.models.contains_key(&model) { return; }
        self.total += size;
        for entry in &textures {
            let known = self.textures.entry(entry.file.clone()).or_insert_with(|| {
                self.total += entry.bytes;
                (0, entry.bytes)
            });
            known.0 += 1;
        }
        self.models.insert(model, Kept { used, size, textures: textures.into_iter().map(|entry| entry.file).collect() });
    }

    /// Takes the models shown longest ago off the shelf, with the textures only they use, down to
    /// a size. The models and the textures to remove.
    fn clear(&mut self, size: u64, keep: &HashSet<u32>) -> (Vec<u32>, Vec<String>) {
        let mut oldest: Vec<(i64, u32)> = self.models.iter().filter(|(model, _)| !keep.contains(model)).map(|(model, kept)| (kept.used, *model)).collect();
        oldest.sort_unstable();
        let (mut models, mut textures) = (Vec::new(), Vec::new());
        for (_, model) in oldest {
            if self.total <= size { break; }
            let Some(kept) = self.models.remove(&model) else { continue };
            self.total -= kept.size;
            for name in kept.textures {
                let Some(known) = self.textures.get_mut(&name) else { continue };
                known.0 -= 1;
                if known.0 == 0 {
                    self.total -= known.1;
                    self.textures.remove(&name);
                    textures.push(name);
                }
            }
            models.push(model);
        }
        (models, textures)
    }
}

impl Store {
    /// Models that stay in a folder, together at most `limit` bytes.
    pub fn in_folder(game: &Path, folder: PathBuf, side: u32, limit: u64) -> Result<Self> {
        let pictures = folder.join("textures");
        fs::create_dir_all(&pictures)?;
        let textures = Textures::new(game, Place::Folder(pictures), side);
        Ok(Self { place: Place::Folder(folder), textures, limit, shelf: Mutex::default(), gate: RwLock::default() })
    }

    /// Models the editor takes from memory: see `hand_over`.
    pub fn in_memory(game: &Path, side: u32, memory: &Arc<Memory>) -> Self {
        let place = Place::Memory(Arc::clone(memory));
        Self { textures: Textures::new(game, place.clone(), side), place, limit: 0, shelf: Mutex::default(), gate: RwLock::default() }
    }

    fn folder(&self) -> Option<&Path> {
        match &self.place { Place::Folder(folder) => Some(folder), Place::Memory(_) => None }
    }

    fn shelf(&self) -> MutexGuard<'_, Shelf> {
        self.shelf.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Reads the list of the game's textures now rather than with the first model.
    pub fn warm(&self) {
        self.textures.catalog();
    }

    pub fn has(&self, model: u32) -> bool {
        self.place.size(&file_of(model)).is_some()
    }

    /// Prepares a model unless it is there. Whether it can be read.
    pub fn prepare(&self, lod: &Lod, model: u32) -> bool {
        let _writing = self.gate.read().unwrap_or_else(|e| e.into_inner());
        if self.has(model) { return true; }
        // A damaged model must cost only itself.
        catch_unwind(AssertUnwindSafe(|| {
            let (name, drawables) = lod.drawables(model)?;
            let package = package::encode(&name, &drawables, &self.textures)?;
            let size = package.file.len() as u64;
            self.place.put(&file_of(model), package.file).ok()?;
            if self.folder().is_some() { self.shelf().add_new(model, size, package.textures); }
            Some(())
        })).ok().flatten().is_some()
    }

    /// A file for the editor, which keeps a model it took; textures stay for the other models.
    /// What has left memory meanwhile is read from the game again.
    pub fn hand_over(&self, lod: &Lod, name: &str) -> Option<Blob> {
        let Place::Memory(memory) = &self.place else { return None };
        let Some(model) = name.strip_suffix(".model") else { return self.textures.hand_over(name) };
        let model = u32::from_str_radix(model, 16).ok()?;
        memory.take(name).or_else(|| self.prepare(lod, model).then(|| memory.take(name)).flatten())
    }

    /// Writes a terrain picture as a PNG, which projects name by its digest, if that one is wanted.
    /// The digest.
    pub fn ground(&self, name: &str, folder: &Path, wanted: impl Fn(&str) -> bool) -> Option<String> {
        let png = package::ground_png(&self.textures.catalog(), name, SIDE)?;
        let digest = format!("{:x}", Sha256::digest(&*png));
        let file = folder.join(format!("{digest}.png"));
        if wanted(&digest) && !file.is_file() {
            fs::create_dir_all(folder).ok()?;
            publish(&file, &png).ok()?;
        }
        Some(digest)
    }

    /// Counts what earlier sessions left in the folder, the oldest first.
    pub fn count(&self) {
        let Some(folder) = self.folder() else { return };
        let pictures = folder.join("textures");
        let sizes: HashMap<String, (SystemTime, u64)> = files_of(&pictures, ".tex").into_iter().map(|(time, size, name)| (name, (time, size))).collect();
        let mut models = files_of(folder, ".model");
        models.sort_unstable();
        let mut named = HashSet::new();
        let count = models.len() as i64;
        for (i, (_, size, name)) in models.into_iter().enumerate() {
            let Ok(model) = u32::from_str_radix(name.trim_end_matches(".model"), 16) else { continue };
            let textures = package::textures_of(&folder.join(&name)).into_iter()
                .filter_map(|file| sizes.get(&file).map(|(_, bytes)| Entry { file, bytes: *bytes })).collect::<Vec<_>>();
            named.extend(textures.iter().map(|entry| entry.file.clone()));
            self.shelf().add(model, size, textures, i as i64 - count);
        }
        let recent = |time: &SystemTime| time.elapsed().map_or(true, |age| age < RECENT);
        for (name, _) in sizes.iter().filter(|(name, (time, _))| !named.contains(*name) && !recent(time)) {
            let _ = fs::remove_file(pictures.join(name));
        }
    }

    /// Notes that these models are used now, also for the next session.
    pub fn touch(&self, models: &[u32]) {
        let Some(folder) = self.folder() else { return };
        let mut shelf = self.shelf();
        shelf.clock += 1;
        let clock = shelf.clock;
        for model in models {
            if let Some(kept) = shelf.models.get_mut(model) { kept.used = clock; }
        }
        drop(shelf);
        let now = SystemTime::now();
        for model in models {
            let Ok(file) = fs::File::options().append(true).open(folder.join(file_of(*model))) else { continue };
            let old = file.metadata().and_then(|m| m.modified()).is_ok_and(|t| t.elapsed().is_ok_and(|age| age > RECENT));
            if old { let _ = file.set_modified(now); }
        }
    }

    /// Whether the folder has grown over its size.
    pub fn full(&self) -> bool {
        let Some(folder) = self.folder() else { return false };
        let total = self.shelf().total;
        total > allowed(self.limit, total, crate::free_space(folder))
    }

    /// Removes what was not used for longest, except these models. The models removed.
    pub fn make_room(&self, keep: &HashSet<u32>) -> Vec<u32> {
        let Some(folder) = self.folder() else { return Vec::new() };
        // Nobody may be about to name a texture that goes.
        let _alone = self.gate.write().unwrap_or_else(|e| e.into_inner());
        // Some more room than needed, so that this is not done for every model.
        let mut shelf = self.shelf();
        let size = allowed(self.limit, shelf.total, crate::free_space(folder)) / 10 * 8;
        let (models, textures) = shelf.clear(size, keep);
        drop(shelf);
        for model in &models { let _ = fs::remove_file(folder.join(file_of(*model))); }
        self.textures.remove(&textures);
        models
    }
}

pub fn file_of(model: u32) -> String {
    format!("{model:08x}.model")
}

/// The size a folder of models may have on a disk with so much free space, if known.
fn allowed(limit: u64, total: u64, free: Option<u64>) -> u64 {
    free.map_or(limit, |free| limit.min((total + free).saturating_sub(RESERVE)))
}

/// The prepared files of a folder: when each was last shown, its size and its name.
fn files_of(folder: &Path, extension: &str) -> Vec<(SystemTime, u64, String)> {
    let entries = fs::read_dir(folder).into_iter().flatten().flatten();
    entries.filter_map(|entry| {
        let name = entry.file_name().into_string().ok().filter(|name| name.ends_with(extension))?;
        let meta = entry.metadata().ok()?;
        Some((meta.modified().ok()?, meta.len(), name))
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(name: &str) -> Entry {
        Entry { file: name.to_owned(), bytes: 1000 }
    }

    #[test]
    fn the_models_shown_longest_ago_go_with_the_textures_only_they_use() {
        let mut shelf = Shelf::default();
        shelf.add_new(1, 10, vec![entry("shared"), entry("a")]);
        shelf.add_new(2, 10, vec![entry("shared"), entry("b")]);
        shelf.add_new(3, 10, vec![entry("c")]);
        shelf.add_new(3, 10, vec![entry("c")]);
        assert_eq!((shelf.total, shelf.models.len()), (4030, 3), "a texture counts once, and so does a model");
        assert_eq!(shelf.clear(5000, &HashSet::new()), (vec![], vec![]), "within its size nothing goes");
        shelf.models.get_mut(&1).unwrap().used = 9;
        assert_eq!(shelf.clear(3100, &HashSet::new()), (vec![2], vec!["b".to_owned()]), "the shared texture stays");
        assert_eq!(shelf.clear(0, &HashSet::from([3])), (vec![1], vec!["shared".to_owned(), "a".to_owned()]), "what is shown stays");
        assert_eq!(shelf.total, 1010);
    }

    #[test]
    fn a_disk_short_of_space_leaves_less_to_the_folder() {
        const GIB: u64 = 1 << 30;
        assert_eq!(allowed(3 * GIB, 2 * GIB, None), 3 * GIB);
        assert_eq!(allowed(3 * GIB, 2 * GIB, Some(100 * GIB)), 3 * GIB);
        assert_eq!(allowed(3 * GIB, 2 * GIB, Some(3 * GIB)), GIB, "the free space it takes to reach the reserve");
        assert_eq!(allowed(3 * GIB, GIB, Some(GIB)), 0);
        assert!(crate::free_space(&std::env::temp_dir()).is_some_and(|free| free > 0));
    }

    #[test]
    fn what_earlier_sessions_left_is_counted_and_orphans_go() {
        let folder = std::env::temp_dir().join(format!("mapper-store-{}", std::process::id()));
        let store = Store::in_folder(&folder, folder.clone(), 16, 1 << 30).unwrap();
        let old = |path: PathBuf, hours: u64| {
            let time = SystemTime::now() - Duration::from_secs(hours * 3600);
            fs::File::options().append(true).open(path).unwrap().set_modified(time).unwrap();
        };
        for (name, hours) in [("0000000a", 9), ("0000000b", 5)] {
            let file = folder.join(format!("{name}.model"));
            fs::write(&file, package::header(&serde_json::json!({"textures": [format!("{name}.tex")]}))).unwrap();
            fs::write(folder.join(format!("textures/{name}.tex")), [0; 1000]).unwrap();
            old(file, hours);
        }
        for (name, hours) in [("orphan.tex", 9), ("fresh.tex", 0)] {
            fs::write(folder.join("textures").join(name), [0; 1000]).unwrap();
            old(folder.join("textures").join(name), hours);
        }
        store.count();
        assert!(!folder.join("textures/orphan.tex").exists() && folder.join("textures/fresh.tex").exists());
        let order = |model: u32| store.shelf().models[&model].used;
        assert!(order(0xa) < order(0xb) && order(0xb) < 0, "the oldest first, all before this session");
        store.touch(&[0xa]);
        assert_eq!(store.shelf().clear(1500, &HashSet::new()).0, [0xb], "the one shown again stays");
        fs::remove_dir_all(folder).unwrap();
    }
}
