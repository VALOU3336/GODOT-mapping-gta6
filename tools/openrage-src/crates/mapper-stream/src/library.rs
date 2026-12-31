//! Prepares many models by name, for the pictures of the editor's library.
//!
//! `job.json` in the job folder: the `models` in the order they are wanted, the `side` of their
//! textures, and how many models may be `waiting` for the editor to take them (0: any number).
//! With a `folder` they are written there; without, the editor takes them from memory over the
//! line `line.json` tells about. Each finished model adds a line to `ready.txt`: its place in the
//! list, then its hash, or `-` when the game has no such model or it cannot be read.
use std::collections::VecDeque;
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use openrage_app::gta6::world::Lod;
use serde_json::{Value, json};

use crate::atomic;
use crate::line::Line;
use crate::memory::Memory;
use crate::store::{SIDE, Store, file_of};

/// Textures shared by many models are kept as long as there is room.
const MEMORY: u64 = 384 << 20;

struct Job {
    models: Vec<String>,
    folder: Option<PathBuf>,
    side: u32,
    waiting: usize,
}

impl Job {
    fn read(job: &Path) -> Result<Self> {
        let value: Value = serde_json::from_slice(&fs::read(job.join("job.json")).context("Reading job.json")?)?;
        let models = value["models"].as_array().context("models required")?;
        Ok(Self {
            models: models.iter().filter_map(|name| name.as_str().map(str::to_owned)).collect(),
            folder: value["folder"].as_str().map(PathBuf::from),
            side: value["side"].as_u64().map_or(SIDE, |side| side.clamp(16, u64::from(SIDE)) as u32),
            waiting: value["waiting"].as_u64().unwrap_or(0) as usize,
        })
    }
}

/// The models the editor has left to take.
struct Left<'a> {
    memory: &'a Memory,
    folder: Option<&'a Path>,
    files: Mutex<VecDeque<PathBuf>>,
}

impl Left<'_> {
    fn add(&self, model: u32) {
        if let Some(folder) = self.folder { self.files.lock().unwrap_or_else(|e| e.into_inner()).push_back(folder.join(file_of(model))); }
    }

    fn count(&self) -> usize {
        if self.folder.is_none() { return self.memory.count(|name| name.ends_with(".model")); }
        let mut files = self.files.lock().unwrap_or_else(|e| e.into_inner());
        files.retain(|file| file.is_file());
        files.len()
    }
}

pub fn run(game: &Path, job: &Path) -> Result<()> {
    let list = Job::read(job)?;
    let stop = job.join("stop");
    let lod = Lod::open(game, &|_, _, _| {})?;
    let memory = Arc::new(Memory::new(MEMORY));
    let store = match &list.folder {
        Some(folder) => Store::in_folder(game, folder.clone(), list.side, u64::MAX)?,
        None => Store::in_memory(game, list.side, &memory),
    };
    let ready = Mutex::new(File::create(job.join("ready.txt"))?);
    let line = Line::new();
    if list.folder.is_none() { atomic(&job.join("line.json"), &line.address())?; }
    let left = Left { memory: &memory, folder: list.folder.as_deref(), files: Mutex::default() };
    let next = AtomicUsize::new(0);
    let answer = |name: &str| store.hand_over(&lod, name);
    let work = || while !stop.exists() {
        if list.waiting > 0 && left.count() >= list.waiting {
            thread::sleep(Duration::from_millis(3));
            continue;
        }
        let i = next.fetch_add(1, Ordering::Relaxed);
        let Some(name) = list.models.get(i) else { return };
        let model = lod.model_named(name).filter(|model| store.prepare(&lod, *model));
        if let Some(model) = model.filter(|_| list.waiting > 0) { left.add(model); }
        let line = model.map_or_else(|| format!("{i} -\n"), |model| format!("{i} {model:08x}\n"));
        // A line at a time: the editor reads the file while it grows.
        let _ = ready.lock().unwrap_or_else(|e| e.into_inner()).write_all(line.as_bytes());
    };
    thread::scope(|scope| {
        if list.folder.is_none() { line.serve(scope, &answer); }
        thread::scope(|workers| (0..crate::workers()).for_each(|_| { workers.spawn(work); }));
        // The editor hangs up once it has all it wants: after the last model it still takes its textures.
        let since = Instant::now();
        while list.folder.is_none() && !stop.exists() {
            let called = line.met.load(Ordering::Relaxed) > 0;
            if called && line.open.load(Ordering::Relaxed) == 0 { break; }
            if !called && (left.count() == 0 || since.elapsed() > Duration::from_secs(30)) { break; }
            thread::sleep(Duration::from_millis(10));
        }
        line.closing.store(true, Ordering::Relaxed);
    });
    atomic(&job.join("done.json"), &json!({"stopped": stop.exists()}))
}
