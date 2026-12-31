//! Prepared files on their way to the editor, kept in memory. A walk through the city shows
//! gigabytes of them: a disk that is nearly full, or shared with the game, cannot keep up.
use std::collections::HashMap;
use std::sync::{Arc, Mutex, MutexGuard};

pub type Blob = Arc<Vec<u8>>;

/// Files by name. Those the editor has had leave first, then the oldest.
pub struct Memory {
    limit: u64,
    held: Mutex<Held>,
}

#[derive(Default)]
struct Held {
    clock: u64,
    total: u64,
    files: HashMap<String, File>,
}

struct File {
    had: bool,
    used: u64,
    blob: Blob,
}

impl Held {
    fn remove(&mut self, name: &str) -> Option<Blob> {
        let File { blob, .. } = self.files.remove(name)?;
        self.total -= blob.len() as u64;
        Some(blob)
    }

    fn shrink(&mut self, size: u64) {
        if self.total <= size { return; }
        let mut order: Vec<(bool, u64, String)> = self.files.iter().map(|(name, file)| (!file.had, file.used, name.clone())).collect();
        order.sort_unstable();
        // Some more room than needed, so that this is not done for every file.
        for (_, _, name) in order {
            if self.total <= size / 10 * 9 { break; }
            self.remove(&name);
        }
    }
}

impl Memory {
    pub fn new(limit: u64) -> Self {
        Self { limit, held: Mutex::default() }
    }

    fn held(&self) -> MutexGuard<'_, Held> {
        self.held.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn size(&self, name: &str) -> Option<u64> {
        self.held().files.get(name).map(|file| file.blob.len() as u64)
    }

    /// How many files have such a name.
    pub fn count(&self, named: impl Fn(&str) -> bool) -> usize {
        self.held().files.keys().filter(|name| named(name)).count()
    }

    /// Lets go of the files that are not wanted any more.
    pub fn keep(&self, wanted: impl Fn(&str) -> bool) {
        let mut held = self.held();
        let gone: Vec<String> = held.files.keys().filter(|name| !wanted(name)).cloned().collect();
        for name in gone { held.remove(&name); }
    }

    pub fn put(&self, name: &str, bytes: Vec<u8>) -> Blob {
        let blob = Arc::new(bytes);
        let mut held = self.held();
        held.remove(name);
        held.clock += 1;
        held.total += blob.len() as u64;
        let file = File { had: false, used: held.clock, blob: Arc::clone(&blob) };
        held.files.insert(name.to_owned(), file);
        held.shrink(self.limit);
        blob
    }

    /// A file others may ask for too: it stays.
    pub fn get(&self, name: &str) -> Option<Blob> {
        let mut held = self.held();
        held.clock += 1;
        let now = held.clock;
        let file = held.files.get_mut(name)?;
        (file.had, file.used) = (true, now);
        Some(Arc::clone(&file.blob))
    }

    /// A file the one who asks keeps: it leaves.
    pub fn take(&self, name: &str) -> Option<Blob> {
        self.held().remove(name)
    }

    /// Lets go of files down to a size.
    pub fn shrink(&self, size: u64) {
        self.held().shrink(size);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_the_editor_has_had_leaves_first() {
        let memory = Memory::new(1000);
        for name in ["a", "b", "c"] { memory.put(name, vec![0; 300]); }
        assert_eq!(memory.get("a").map(|blob| blob.len()), Some(300));
        memory.put("d", vec![0; 300]);
        assert_eq!(["a", "b", "c", "d"].map(|name| memory.size(name).is_some()), [false, true, true, true], "1200 bytes are too many, and a was handed over");
        assert_eq!(memory.take("c").map(|blob| blob.len()), Some(300));
        assert!(memory.size("c").is_none() && memory.take("c").is_none());
        memory.put("b", vec![0; 100]);
        let total = || memory.held().total;
        assert_eq!(total(), 400, "a file put again counts once");
        assert_eq!(memory.count(|name| name != "d"), 1);
        memory.keep(|name| name == "d");
        assert_eq!((total(), memory.size("d")), (300, Some(300)));
        memory.shrink(0);
        assert_eq!((total(), memory.count(|_| true)), (0, 0));
    }
}
