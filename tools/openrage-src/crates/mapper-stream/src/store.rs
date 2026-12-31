//! The folder of prepared models, kept between sessions and within a size.
use std::collections::{HashMap, HashSet};
use std::fs;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, RwLock};
use std::time::{Duration, SystemTime};

use anyhow::Result;
use openrage_app::gta6::world::Lod;
use sha2::{Digest, Sha256};

use crate::package::{self, Entry, Textures, publish};

/// Textures are at most this wide and high, like the ones the editor showed before.
pub const SIDE: u32 = 1024;
/// Everything prepared together. Reading a model from the game again takes a few milliseconds:
/// what matters is that a long flight over the city does not fill the disk.
const LIMIT: u64 = 3 << 30;
/// Files another Mapper may just have written are left alone.
const RECENT: Duration = Duration::from_secs(3600);

pub struct Store {
    folder: PathBuf,
    /// Terrain pictures as PNG: projects name the grounds they paint with by the digest of these files.
    grounds: Option<PathBuf>,
    textures: Textures,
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
    pub fn new(game: &Path, folder: PathBuf, grounds: Option<PathBuf>, side: u32) -> Result<Self> {
        let textures = Textures::new(game, folder.join("textures"), side)?;
        Ok(Self { folder, grounds, textures, shelf: Mutex::default(), gate: RwLock::default() })
    }

    fn shelf(&self) -> MutexGuard<'_, Shelf> {
        self.shelf.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Reads the list of the game's textures now rather than with the first model.
    pub fn warm(&self) {
        self.textures.catalog();
    }

    pub fn path(&self, model: u32) -> PathBuf {
        self.folder.join(format!("{model:08x}.model"))
    }

    pub fn has(&self, model: u32) -> bool {
        self.path(model).is_file()
    }

    /// Prepares a model unless it is there. The terrain pictures it shows, or `None` if it cannot be read.
    pub fn prepare(&self, lod: &Lod, model: u32) -> Option<Vec<String>> {
        let _writing = self.gate.read().unwrap_or_else(|e| e.into_inner());
        if self.has(model) { return Some(Vec::new()); }
        // A damaged model must cost only itself.
        catch_unwind(AssertUnwindSafe(|| {
            let (name, drawables) = lod.drawables(model)?;
            let package = package::encode(&name, &drawables, &self.textures)?;
            publish(&self.path(model), &package.file).ok()?;
            self.shelf().add_new(model, package.file.len() as u64, package.textures);
            Some(package.grounds)
        })).ok().flatten()
    }

    /// Writes a terrain picture as the PNG its digest names, and the digest next to the textures.
    pub fn ground(&self, name: &str) -> Option<()> {
        let grounds = self.grounds.as_ref()?;
        let note = self.folder.join("textures").join(format!("{}.sol", self.textures.stem(name)));
        if note.is_file() { return Some(()); }
        let png = package::ground_png(&self.textures.catalog(), name, SIDE)?;
        let digest = format!("{:x}", Sha256::digest(&*png));
        let file = grounds.join(format!("{digest}.png"));
        if !file.is_file() {
            fs::create_dir_all(grounds).ok()?;
            publish(&file, &png).ok()?;
        }
        publish(&note, digest.as_bytes()).ok()
    }

    /// Counts what earlier sessions left in the folder, the oldest first.
    pub fn count(&self) {
        let pictures = self.folder.join("textures");
        let sizes: HashMap<String, (SystemTime, u64)> = files_of(&pictures, ".tex").into_iter().map(|(time, size, name)| (name, (time, size))).collect();
        let mut models = files_of(&self.folder, ".model");
        models.sort_unstable();
        let mut named = HashSet::new();
        let count = models.len() as i64;
        for (i, (_, size, name)) in models.into_iter().enumerate() {
            let Ok(model) = u32::from_str_radix(name.trim_end_matches(".model"), 16) else { continue };
            let textures = package::textures_of(&self.folder.join(&name)).into_iter()
                .filter_map(|file| sizes.get(&file).map(|(_, bytes)| Entry { file, bytes: *bytes })).collect::<Vec<_>>();
            named.extend(textures.iter().map(|entry| entry.file.clone()));
            self.shelf().add(model, size, textures, i as i64 - count);
        }
        let recent = |time: &SystemTime| time.elapsed().map_or(true, |age| age < RECENT);
        for (name, _) in sizes.iter().filter(|(name, (time, _))| !named.contains(*name) && !recent(time)) {
            let _ = fs::remove_file(pictures.join(name));
        }
    }

    /// Notes that these models are shown now, also for the next session.
    pub fn touch(&self, models: &[u32]) {
        let mut shelf = self.shelf();
        shelf.clock += 1;
        let clock = shelf.clock;
        for model in models {
            if let Some(kept) = shelf.models.get_mut(model) { kept.used = clock; }
        }
        drop(shelf);
        let now = SystemTime::now();
        for model in models {
            let Ok(file) = fs::File::options().append(true).open(self.path(*model)) else { continue };
            let old = file.metadata().and_then(|m| m.modified()).is_ok_and(|t| t.elapsed().is_ok_and(|age| age > RECENT));
            if old { let _ = file.set_modified(now); }
        }
    }

    /// Whether the folder has grown over its size.
    pub fn full(&self) -> bool {
        self.shelf().total > LIMIT
    }

    /// Removes what was not shown for longest, except these models. The models removed.
    pub fn make_room(&self, keep: &HashSet<u32>) -> Vec<u32> {
        // Nobody may be about to name a texture that goes.
        let _alone = self.gate.write().unwrap_or_else(|e| e.into_inner());
        // Some more room than needed, so that this is not done for every model.
        let (models, textures) = self.shelf().clear(LIMIT / 10 * 8, keep);
        for model in &models { let _ = fs::remove_file(self.path(*model)); }
        self.textures.remove(&textures);
        models
    }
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
    fn what_earlier_sessions_left_is_counted_and_orphans_go() {
        let folder = std::env::temp_dir().join(format!("mapper-store-{}", std::process::id()));
        let store = Store::new(&folder, folder.clone(), None, 16).unwrap();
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
