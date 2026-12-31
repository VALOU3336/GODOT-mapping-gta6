//! Prepares many models by name, for the pictures of the editor's library.
//!
//! `job.json` in the job folder: the `models` in the order they are wanted, the `folder` they
//! go to, the `side` of their textures, and how many files may be `waiting` for the editor to
//! take them away (0: any number). Each finished model adds a line to `ready.txt`: its place in
//! the list, then its hash, or `-` when the game has no such model or it cannot be read.
use std::collections::VecDeque;
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;
use std::time::Duration;

use anyhow::{Context, Result};
use openrage_app::gta6::world::Lod;
use serde_json::{Value, json};

use crate::atomic;
use crate::store::{SIDE, Store};

struct Job {
    models: Vec<String>,
    folder: PathBuf,
    side: u32,
    waiting: usize,
}

impl Job {
    fn read(job: &Path) -> Result<Self> {
        let value: Value = serde_json::from_slice(&fs::read(job.join("job.json")).context("Reading job.json")?)?;
        let models = value["models"].as_array().context("models required")?;
        Ok(Self {
            models: models.iter().filter_map(|name| name.as_str().map(str::to_owned)).collect(),
            folder: value["folder"].as_str().map(PathBuf::from).context("folder required")?,
            side: value["side"].as_u64().map_or(SIDE, |side| side.clamp(16, u64::from(SIDE)) as u32),
            waiting: value["waiting"].as_u64().unwrap_or(0) as usize,
        })
    }
}

/// Holds the readers of the game back while the editor has files left to take.
fn wait_for_room(left: &Mutex<VecDeque<PathBuf>>, waiting: usize, stop: &Path) {
    while waiting > 0 && !stop.exists() {
        let mut files = left.lock().unwrap_or_else(|e| e.into_inner());
        files.retain(|file| file.is_file());
        if files.len() < waiting { return; }
        drop(files);
        thread::sleep(Duration::from_millis(5));
    }
}

pub fn run(game: &Path, job: &Path) -> Result<()> {
    let list = Job::read(job)?;
    let stop = job.join("stop");
    let lod = Lod::open(game, &|_, _, _| {})?;
    let store = Store::new(game, list.folder.clone(), None, list.side)?;
    let ready = Mutex::new(File::create(job.join("ready.txt"))?);
    let (next, left) = (AtomicUsize::new(0), Mutex::new(VecDeque::new()));
    let work = || while !stop.exists() {
        wait_for_room(&left, list.waiting, &stop);
        let i = next.fetch_add(1, Ordering::Relaxed);
        let Some(name) = list.models.get(i) else { return };
        let model = lod.model_named(name).filter(|model| store.prepare(&lod, *model).is_some());
        if let Some(model) = model.filter(|_| list.waiting > 0) {
            left.lock().unwrap_or_else(|e| e.into_inner()).push_back(store.path(model));
        }
        let line = model.map_or_else(|| format!("{i} -\n"), |model| format!("{i} {model:08x}\n"));
        // A line at a time: the editor reads the file while it grows.
        let _ = ready.lock().unwrap_or_else(|e| e.into_inner()).write_all(line.as_bytes());
    };
    thread::scope(|scope| (0..crate::workers()).for_each(|_| { scope.spawn(work); }));
    atomic(&job.join("done.json"), &json!({"stopped": stop.exists()}))
}
