//! The detail around the editor's camera. The editor writes `request.json`; the answer is
//! `selection.json`, what stands there, and `snapshot.json`, which of it is ready to load.
//! Once the view is complete the next streets are prepared, so that they are there on arrival.
use std::collections::{HashSet, VecDeque};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Condvar, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use openrage_app::gta6::world::Lod;
use openrage_app::gta6_world::instances::InstanceIndex;
use serde_json::{Value, json};

use crate::atomic;
use crate::selection::{Eye, World};
use crate::store::{SIDE, Store};

/// Snapshots follow each other no faster than the editor reads them.
const PUBLISH: Duration = Duration::from_millis(40);
/// The surroundings are not on screen: they are told less often.
const PUBLISH_AHEAD: Duration = Duration::from_millis(250);
/// Map files or sectors read at a time between two looks at the camera.
const STEP: usize = 32;
/// Most models prepared around a view.
const MAX_AHEAD: usize = 700;

#[derive(Default)]
struct Tasks {
    /// The library's, the view's and the surroundings' models, in the order they are wanted.
    asked: VecDeque<u32>,
    seen: VecDeque<u32>,
    ahead: VecDeque<u32>,
    grounds: VecDeque<String>,
    shown: VecDeque<Vec<u32>>,
    busy: HashSet<u32>,
    done: Vec<(u32, bool)>,
    stop: bool,
}

enum Task { Model(u32), Shown(Vec<u32>), Ground(String) }

impl Tasks {
    fn next(&mut self) -> Option<Task> {
        while let Some(model) = self.asked.pop_front().or_else(|| self.seen.pop_front()).or_else(|| self.ahead.pop_front()) {
            if self.busy.insert(model) { return Some(Task::Model(model)); }
        }
        self.shown.pop_front().map(Task::Shown).or_else(|| self.grounds.pop_front().map(Task::Ground))
    }
}

#[derive(Default)]
struct Queue { tasks: Mutex<Tasks>, work: Condvar, news: Condvar }

impl Queue {
    fn lock(&self) -> MutexGuard<'_, Tasks> {
        self.tasks.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn give(&self, change: impl FnOnce(&mut Tasks)) {
        change(&mut self.lock());
        self.work.notify_all();
    }

    fn work(&self, lod: &Lod, store: &Store) {
        loop {
            let mut tasks = self.lock();
            let task = loop {
                if tasks.stop { return; }
                if let Some(task) = tasks.next() { break task; }
                tasks = self.work.wait(tasks).unwrap_or_else(|e| e.into_inner());
            };
            drop(tasks);
            match task {
                Task::Model(model) => {
                    let found = store.prepare(lod, model);
                    let mut tasks = self.lock();
                    tasks.busy.remove(&model);
                    tasks.done.push((model, found.is_some()));
                    tasks.grounds.extend(found.unwrap_or_default());
                    self.news.notify_one();
                }
                Task::Shown(models) => store.touch(&models),
                Task::Ground(name) => { store.ground(&name); }
            }
        }
    }

    /// The models finished since the last call; waits a moment for some.
    fn finished(&self, wait: Duration) -> Vec<(u32, bool)> {
        let tasks = self.lock();
        let (mut tasks, _) = self.news.wait_timeout_while(tasks, wait, |t| t.done.is_empty()).unwrap_or_else(|e| e.into_inner());
        std::mem::take(&mut tasks.done)
    }
}

fn eye(value: &Value) -> Option<Eye> {
    let values = value.as_array().filter(|v| v.len() == 3)?;
    let position: Eye = std::array::from_fn(|i| values[i].as_f64().unwrap_or(f64::NAN) as f32);
    position.iter().all(|v| v.is_finite()).then_some(position)
}

#[derive(Clone)]
struct Request { seq: u64, eye: Eye, ahead: Option<Eye>, radius: f32, maximum: usize }

impl Request {
    fn read(data: &[u8]) -> Option<Self> {
        let value: Value = serde_json::from_slice(data).ok()?;
        let position = eye(&value["eye"])?;
        let close = |next: &Eye| (next[0] - position[0]).hypot(next[1] - position[1]) < 150.0;
        Some(Self {
            seq: value["seq"].as_u64()?, eye: position, ahead: eye(&value["ahead"]).filter(close),
            radius: value["radius"].as_f64().unwrap_or(32.0).clamp(18.0, 100.0) as f32,
            maximum: value["max_models"].as_u64().unwrap_or(512).clamp(128, 2048) as usize,
        })
    }

    /// The surroundings to prepare: around the way the camera takes, and how far.
    fn surroundings(&self) -> (Eye, f32) {
        let next = self.ahead.unwrap_or(self.eye);
        let middle = std::array::from_fn(|i| (self.eye[i] + next[i]) / 2.0);
        (middle, (self.radius * 2.0 + 24.0).min(self.radius + 80.0))
    }
}

/// What the editor shows, or is about to.
struct View {
    request: Request,
    revision: u64,
    models: Vec<u32>,
    around: Vec<u32>,
    started: Instant,
    selection_ms: u128,
    published: Option<Instant>,
    changed: bool,
    /// The editor knows that everything in it is ready.
    complete: bool,
}

/// How far the surroundings of a view are looked at.
enum Scout { Files(Vec<u32>), Sectors(Vec<u32>), Choose, Rest }

struct Service<'a> {
    out: &'a Path,
    store: &'a Store,
    queue: &'a Queue,
    world: World<'a>,
    index: Receiver<Result<InstanceIndex>>,
    indexing: bool,
    last_request: Vec<u8>,
    last_library: Vec<u8>,
    ready: HashSet<u32>,
    unreadable: HashSet<u32>,
    view: Option<View>,
    scout: Scout,
    lod: &'a Lod,
}

impl Service<'_> {
    fn run(&mut self, owned: bool) -> Result<()> {
        let mut looked = Instant::now();
        let mut asked = Instant::now();
        while !self.out.join("stop").exists() {
            if owned && looked.elapsed() > Duration::from_secs(30) {
                looked = Instant::now();
                let stale = fs::metadata(self.out.join("alive")).and_then(|file| file.modified())
                    .map_or(true, |modified| modified.elapsed().is_ok_and(|age| age > Duration::from_secs(180)));
                if stale { break; }
            } else if !owned && asked.elapsed() > Duration::from_secs(900) {
                break;
            }
            if let Some(request) = self.fresh_request() {
                asked = Instant::now();
                self.answer(request, 0)?;
                continue;
            }
            self.library()?;
            if self.indexing && let Ok(found) = self.index.try_recv() {
                self.indexing = false;
                match found {
                    Ok(index) => self.world.instances = Some(index),
                    // The rest of the detail does not need it.
                    Err(error) => atomic(&self.out.join("provider.json"), &json!({"state": "ready", "version": 7, "instances": format!("{error:#}")}))?,
                }
                if let Some((request, revision)) = self.view.as_ref().map(|view| (view.request.clone(), view.revision + 1)) {
                    self.answer(request, revision)?;
                }
                continue;
            }
            // An editor left alone needs no quick answers.
            let calm = self.view.as_ref().is_none_or(|view| view.started.elapsed() > Duration::from_secs(5));
            let done = self.queue.finished(Duration::from_millis(if calm { 25 } else { 8 }));
            let news = !done.is_empty();
            for (model, readable) in done {
                if readable { self.ready.insert(model); } else { self.unreadable.insert(model); }
            }
            if let Some(view) = &mut self.view { view.changed |= news; }
            if news && self.store.full() { self.make_room(); }
            let complete = self.publish()?;
            if complete && !news { self.look_around(); }
        }
        Ok(())
    }

    /// Keeps the folder of prepared models within its size, without what is on screen or next to it.
    fn make_room(&mut self) {
        let keep: HashSet<u32> = self.view.iter().flat_map(|view| view.models.iter().chain(&view.around)).copied().collect();
        for model in self.store.make_room(&keep) { self.ready.remove(&model); }
    }

    fn fresh_request(&mut self) -> Option<Request> {
        let data = fs::read(self.out.join("request.json")).ok().filter(|data| *data != self.last_request)?;
        let request = Request::read(&data)?;
        self.last_request = data;
        Some(request)
    }

    /// Models the editor's library asks for by name: they come before everything else.
    fn library(&mut self) -> Result<()> {
        let Some(data) = fs::read(self.out.join("library.json")).ok().filter(|data| *data != self.last_library) else { return Ok(()) };
        let Ok(value) = serde_json::from_slice::<Value>(&data) else { return Ok(()) };
        self.last_library = data;
        let names: Vec<&str> = value["models"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
        let known: Vec<(&str, Option<u32>)> = names.iter().map(|name| (*name, self.lod.model_named(name))).collect();
        self.queue.give(|tasks| {
            for model in known.iter().filter_map(|(_, model)| *model).rev() {
                if !self.store.has(model) { tasks.asked.push_front(model); }
            }
        });
        let hashes: serde_json::Map<String, Value> = known.into_iter()
            .map(|(name, model)| (name.to_owned(), model.map_or(Value::Null, |model| json!(format!("{model:08x}"))))).collect();
        atomic(&self.out.join("library-models.json"), &json!({"seq": value["seq"], "models": hashes}))
    }

    /// The models of a list that are still to prepare, in its order.
    fn missing(&mut self, models: &[u32]) -> Vec<u32> {
        let mut pending = Vec::new();
        for model in models {
            if self.ready.contains(model) || self.unreadable.contains(model) { continue; }
            if self.store.has(*model) { self.ready.insert(*model); } else { pending.push(*model); }
        }
        pending
    }

    /// Chooses what to show for a request, and has the missing models prepared.
    fn answer(&mut self, request: Request, revision: u64) -> Result<()> {
        let started = Instant::now();
        let mut shown = self.world.around(request.eye, request.radius, &self.unreadable);
        let available = shown.len();
        shown.truncate(request.maximum);
        let models: Vec<u32> = shown.iter().map(|entry| entry.model).collect();
        let pending = self.missing(&models);
        self.queue.give(|tasks| {
            tasks.ahead.clear();
            tasks.seen = pending.into();
        });
        atomic(&self.out.join("selection.json"), &json!({
            "seq": request.seq, "revision": revision, "eye": request.eye, "radius": request.radius, "available_models": available,
            "instances": shown.iter().map(|entry| entry.describe()).collect::<Vec<_>>(),
        }))?;
        let (middle, far) = request.surroundings();
        self.world.forget(middle, far + 96.0);
        self.scout = Scout::Files(self.world.missing_files(middle, far));
        self.view = Some(View {
            request, revision, models, around: Vec::new(), started, selection_ms: started.elapsed().as_millis(), published: None, changed: true, complete: false,
        });
        self.publish()?;
        Ok(())
    }

    /// Tells the editor what is ready. Whether the view is complete.
    fn publish(&mut self) -> Result<bool> {
        let Some(view) = &mut self.view else { return Ok(false) };
        let known = |model: &&u32| self.ready.contains(model) || self.unreadable.contains(model);
        let remaining = view.models.len() - view.models.iter().filter(known).count();
        let finished = remaining == 0 && !view.complete;
        let due = finished || view.published.is_none_or(|last| last.elapsed() >= if view.complete { PUBLISH_AHEAD } else { PUBLISH });
        if !view.changed || !due { return Ok(remaining == 0); }
        let names = |models: &[u32]| models.iter().filter(|m| self.ready.contains(m)).map(|m| format!("{m:08x}")).collect::<Vec<_>>();
        atomic(&self.out.join("snapshot.json"), &json!({
            "seq": view.request.seq, "revision": view.revision, "ready": names(&view.models), "ahead": names(&view.around),
            "remaining": remaining, "total": view.models.iter().filter(|model| !self.unreadable.contains(model)).count(),
            "elapsed_ms": view.started.elapsed().as_millis(), "selection_ms": view.selection_ms,
            "state": if remaining == 0 { "ready" } else { "loading" },
        }))?;
        view.published = Some(Instant::now());
        view.changed = false;
        view.complete = remaining == 0;
        Ok(remaining == 0)
    }

    /// Prepares the surroundings of a complete view, a step at a time: the camera may move on.
    fn look_around(&mut self) {
        let Some(request) = self.view.as_ref().map(|view| view.request.clone()) else { return };
        let (middle, far) = request.surroundings();
        self.scout = match std::mem::replace(&mut self.scout, Scout::Rest) {
            Scout::Files(mut files) => {
                let rest = files.split_off(files.len().min(STEP));
                self.world.read_files(&files);
                if rest.is_empty() { Scout::Sectors(self.world.missing_sectors(middle, far)) } else { Scout::Files(rest) }
            }
            Scout::Sectors(mut sectors) => {
                let rest = sectors.split_off(sectors.len().min(STEP));
                self.world.read_sectors(&sectors);
                if rest.is_empty() { Scout::Choose } else { Scout::Sectors(rest) }
            }
            Scout::Choose => {
                let Some(view) = &mut self.view else { return };
                let seen: HashSet<u32> = view.models.iter().copied().collect();
                let around: Vec<u32> = self.world.around(middle, far, &self.unreadable).into_iter()
                    .map(|entry| entry.model).filter(|model| !seen.contains(model)).take(MAX_AHEAD).collect();
                let shown = view.models.clone();
                view.around = around;
                view.changed = true;
                let around = view.around.clone();
                let pending = self.missing(&around);
                self.queue.give(|tasks| {
                    tasks.ahead = pending.into();
                    tasks.shown.push_back(shown);
                });
                Scout::Rest
            }
            Scout::Rest => Scout::Rest,
        };
    }
}

pub fn run(game: &Path, out: &Path, owned: bool) -> Result<()> {
    let live = out.parent().context("cache parent required")?;
    let lod = Lod::open(game, &|_, _, _| {})?;
    let store = Store::new(game, live.join("models-v4"), Some(live.join("models-v3/textures")), SIDE)?;
    let queue = Queue::default();
    // The first time this reads every map file of the game: the rest of the detail must not wait for it.
    let (sender, index) = mpsc::channel();
    let (home, file): (PathBuf, PathBuf) = (game.to_owned(), live.join("instance-index-v2.json"));
    thread::spawn(move || sender.send(InstanceIndex::open(&home, &file)));
    atomic(&out.join("provider.json"), &json!({"state": "ready", "version": 7}))?;
    thread::scope(|scope| {
        for _ in 0..crate::workers() { scope.spawn(|| queue.work(&lod, &store)); }
        scope.spawn(|| store.warm());
        scope.spawn(|| store.count());
        let mut service = Service {
            out, store: &store, queue: &queue, world: World::new(&lod), index, indexing: true, last_request: Vec::new(),
            last_library: Vec::new(), ready: HashSet::new(), unreadable: HashSet::new(), view: None, scout: Scout::Rest, lod: &lod,
        };
        let served = service.run(owned);
        queue.give(|tasks| tasks.stop = true);
        served
    })
}
