//! Clears a plot of the city: every original object that stands in it goes under the ground with its
//! far versions, the meshes it shares with a neighbour are cut, its collisions are deleted and what
//! its walls hid is no longer hidden.
//!
//! Everything is an edit in place of the game's files: each result keeps the size and the header of
//! its original, is read again and is compared with what was asked before anything is written.
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::headerless::BoundHolder;
use or_io::gta6::map::{occluders, stream};

use super::{Point, Result};

mod archive;
mod collision;
mod ground;
mod mesh;
mod placement;
mod plan;
mod report;
mod shape;
mod world;

use archive::{Output, Store, DICTIONARY, DRAWABLE};
use placement::MapEdit;
use plan::Plan;
use report::{Object, Report};
use shape::{Bounds, Solid, Stance, Volume};
use world::{Element, Placed, World};

const BINDINGS: &str = "plot.txt";
const REPORT: &str = "report.json";
const MAX_FILES: usize = 96;
/// The largest list of folders read.
const MAX_LIST: u64 = 16 << 20;
/// How far down an object goes where nothing else decides: a lowered object keeps streaming with its
/// map, and at this depth no street, basement or canal of the city shows it.
const DEPTH: f64 = 85.0;
/// Room kept over the lowest point the streaming box of its map reaches.
const FLOOR: f64 = 0.25;
/// The share of a model placed once that must be in a plot for the model to go; under it, only its
/// faces in the plot do.
const WHOLE: f64 = 0.9;
/// Occluders this close around a removed object were its body's.
const BODY: f64 = 0.1;
/// Occluders this close around a plot were in the walls it cuts away: left there, they would hide
/// what those walls did. One too many removed only costs speed.
const WALLS: f64 = 0.5;

/// The arguments of both commands: levels.rpf, the executable, the plan, the output and the names,
/// then the folders of files already generated. A command line is short: a text file may stand for
/// many folders, one a line.
pub(super) fn run(args: &[String], write: bool) -> Result<()> {
    let [levels, exe, plan, output, names, base @ ..] = args else {
        return Err("Arguments de parcelle manquants".into());
    };
    let names = (names != "-").then(|| Path::new(names.as_str()));
    let folders = base_folders(base)?;
    let base: Vec<&Path> = folders.iter().map(Path::new).collect();
    clear(
        Path::new(levels),
        Path::new(exe),
        Path::new(plan),
        Path::new(output),
        names,
        &base,
        write,
    )
    .map_err(|why| explain(why).into())
}

fn base_folders(base: &[String]) -> Result<Vec<String>> {
    let mut folders = Vec::new();
    for path in base {
        if !Path::new(path).is_file() {
            folders.push(path.clone());
            continue;
        }
        let long = fs::metadata(path)?.len() > MAX_LIST;
        let text = (!long).then(|| fs::read_to_string(path).ok()).flatten();
        let text = text.ok_or("La liste des dossiers de départ est illisible")?;
        folders.extend(text.lines().filter(|l| !l.is_empty()).map(str::to_owned));
    }
    Ok(folders)
}

/// An error as the Mapper shows it: those of the libraries are not written for its users.
fn explain(why: Box<dyn std::error::Error>) -> String {
    let foreign = why.is::<std::io::Error>()
        || why.is::<or_io::Error>()
        || why.is::<or_io::container::rpf::PatchRefusal>()
        || why.is::<or_io::gta6::map::MapError>()
        || why.is::<or_io::gta6::headerless::HeaderlessError>()
        || why.is::<or_io::meta::MetaError>();
    match foreign {
        true => format!("Fichier du jeu illisible : {why}"),
        false => why.to_string(),
    }
}

fn clear(
    levels: &Path,
    exe: &Path,
    plan: &Path,
    output: &Path,
    names: Option<&Path>,
    base: &[&Path],
    write: bool,
) -> Result<()> {
    let install = fs::canonicalize(levels)?;
    let parent = output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let parent = fs::canonicalize(parent).map_err(|_| "Dossier de sortie invalide")?;
    let output = parent.join(output.file_name().ok_or("Nom de sortie absent")?);
    if parent.starts_with(install.parent().ok_or("Dossier du jeu absent")?) || output.exists() {
        return Err("Choisis une nouvelle sortie hors de l’installation du jeu".into());
    }
    let text = fs::read(plan).map_err(|_| "Plan de parcelle illisible")?;
    let mut plan = Plan::parse(
        std::str::from_utf8(&text).map_err(|_| "Le plan de parcelle n’est pas en UTF-8")?,
    )?;
    let mut store = Store::open(levels, exe, names)?;
    store.take_base(base)?;
    let mut report = Report::default();
    let changes = changes(&store, &mut plan, &mut report)?;
    let mut files = Vec::new();
    for change in changes {
        let label = store.rows[change.row].label();
        let name = store.file_name(change.row);
        for (model, faces) in change.cut {
            report
                .cut
                .push((name.clone().unwrap_or_else(|| label.clone()), model, faces));
        }
        match name {
            Some(name) => files.push(store.pack(change.row, name, &change.body)?),
            None => report.warn("unknown_name", label),
        }
    }
    files.sort_by(|a, b| a.name.cmp(&b.name));
    report.files = files
        .iter()
        .map(|f| (f.name.clone(), f.bytes.len()))
        .collect();
    if files.len() > MAX_FILES {
        report.warn("too_many_files", files.len().to_string());
    }
    report.cut.sort();
    println!(
        "{} objets abaissés, {} versions lointaines, {} faces, {} collisions, {} occlusions, {} fichiers.",
        report.lowered.len(),
        report.far,
        report.cut.iter().map(|(_, _, faces)| faces).sum::<usize>(),
        report.primitives,
        report.occluding_triangles + report.occluding_boxes,
        files.len()
    );
    match write {
        true => publish(&output, &files, &report),
        false => write_new(&output, report.json().as_bytes()),
    }
}

fn write_new(path: &Path, bytes: &[u8]) -> Result<()> {
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)?;
    let written = file.write_all(bytes);
    drop(file);
    if written.is_err() {
        let _ = fs::remove_file(path);
    }
    Ok(written?)
}

/// Writes the folder whole, or leaves none.
fn publish(output: &Path, files: &[Output], report: &Report) -> Result<()> {
    fs::create_dir(output)?;
    let mut written: Vec<PathBuf> = Vec::new();
    let mut put = |name: &str, bytes: &[u8]| -> Result<()> {
        let path = output.join(name);
        write_new(&path, bytes)?;
        written.push(path);
        Ok(())
    };
    let result = (|| {
        let mut bindings = String::new();
        for file in files {
            put(&file.name, &file.bytes)?;
            bindings.push_str(&format!(
                "{}\t{:016x}\t{:016x}\t{}\n",
                file.name, file.archive, file.key, file.digest
            ));
        }
        put(BINDINGS, bindings.as_bytes())?;
        put(REPORT, report.json().as_bytes())
    })();
    if result.is_err() {
        for path in written {
            let _ = fs::remove_file(path);
        }
        let _ = fs::remove_dir(output);
    }
    result
}

/// A file of the game the plan changes, on top of the one the run started from. It is given even
/// where that one already was as the plan wants it: the output then stands on its own.
struct Change {
    row: usize,
    body: Rpf9Sections,
    /// Each model cut in it with the number of faces.
    cut: Vec<(String, usize)>,
}

struct Selection {
    /// Each object to lower, and how far.
    lowered: BTreeMap<Element, f32>,
    /// The models to cut, by the element that places them.
    cut: BTreeSet<Element>,
    /// The originals the plan keeps.
    asked: Vec<Element>,
    /// The same with their far versions: a starting file may have put them away.
    restored: BTreeSet<Element>,
    /// The bounds of the originals that stay, by the far version that shows them.
    spared: BTreeMap<Element, Vec<Bounds>>,
    /// The bounds of the originals the plan keeps.
    kept: Vec<Bounds>,
    /// The bounds of the originals the plan deletes.
    deleted: Vec<Bounds>,
}

/// An original the plan deletes: its row's id, and the plot it stands in if it is in one.
struct Deleted {
    element: Element,
    id: String,
    plot: Option<usize>,
}

fn changes(store: &Store, plan: &mut Plan, report: &mut Report) -> Result<Vec<Change>> {
    let mut world = World::read(store, plan)?;
    let deleted = deletions(&world, plan, report);
    // The street under an original is only looked for where the usual depth may not reach it.
    let high: Vec<(Element, [f64; 3])> = (deleted.iter())
        .filter(|d| d.plot.is_none())
        .filter_map(|d| {
            let placed = world.placed(d.element)?;
            let room = f64::from(placed.position[2] - world.floor(d.element.map)) - FLOOR;
            let [low, top] = world.bounds(&placed)?.span(2);
            let [x, y, _] = world.bounds(&placed)?.centre;
            (top - DEPTH.min(room) > 0.0).then_some((d.element, [x, y, low + 0.5]))
        })
        .collect();
    let places: Vec<_> = high.iter().map(|(_, place)| *place).collect();
    let survey = ground::survey(store, &mut plan.plots, &places)?;
    let streets = (high.iter().zip(&survey.streets))
        .map(|((element, _), street)| (*element, street.unwrap_or(0.0)))
        .collect();
    let chosen = select(&mut world, plan, deleted, &streets, report)?;
    let mut changes = map_changes(&world, plan, &chosen, report)?;
    changes.extend(mesh_changes(&world, plan, &chosen, report)?);
    changes.extend(collision_changes(store, plan, &survey, &chosen, report)?);
    Ok(changes)
}

fn object(store: &Store, placed: &Placed, note: &str) -> Object {
    Object {
        model: placed.name,
        name: store.name(placed.word).unwrap_or_default().to_owned(),
        position: placed.position,
        note: note.to_owned(),
    }
}

/// How far an object goes down: under what it stood on and under the `ground` there, but not out of
/// the streaming box of its map, where it could no longer be loaded. `None` where both cannot be.
fn depth(bounds: Option<Bounds>, position: Point, floor: f32, ground: Option<f64>) -> Option<f32> {
    let z = f64::from(position[2]);
    let [low, top] = bounds.map_or([z, z], |b| b.span(2));
    let hidden = top - ground.map_or(low, |g| g.min(low)) + 2.0;
    let room = z - f64::from(floor) - FLOOR;
    let wanted = DEPTH.max((hidden + 18.0).ceil());
    (hidden <= room).then(|| wanted.min(room) as f32)
}

/// Why a model cannot be cut where it stands; `None` where it can.
fn uncuttable(world: &World, placed: &Placed) -> Option<&'static str> {
    match world.archetype(placed.word) {
        _ if placed.interior => Some("interior"),
        None => Some("unreadable"),
        Some(a) if a.interior => Some("interior"),
        Some(a) if !matches!(a.asset, 2 | 3) => Some("edge"),
        Some(_) if world.times_placed(placed.word) != 1 => Some("shared"),
        Some(_) => None,
    }
}

/// Whether an original is a building in one piece: placed once, wide and high.
fn building(world: &World, placed: &Placed) -> bool {
    let Some(b) = world.bounds(placed) else {
        return false;
    };
    let size = |i: usize| b.span(i)[1] - b.span(i)[0];
    uncuttable(world, placed).is_none() && size(0).max(size(1)) >= 8.0 && size(2) >= 3.0
}

/// The plot an object is nearest to.
fn nearest(world: &World, placed: &Placed, plots: &[Volume]) -> Option<usize> {
    let (x, y) = (f64::from(placed.position[0]), f64::from(placed.position[1]));
    let centre = world
        .bounds(placed)
        .map_or([x, y], |b| [b.centre[0], b.centre[1]]);
    let away = |i: &usize| plots[*i].distance(centre);
    (0..plots.len()).min_by(|a, b| away(a).total_cmp(&away(b)))
}

fn deletions(world: &World, plan: &Plan, report: &mut Report) -> Vec<Deleted> {
    let mut deleted = Vec::new();
    for (row, found) in plan.deleted.iter().zip(world.named(&plan.deleted)) {
        if found.is_empty() {
            report.warn("not_found", format!("D {} {:08x}", row.id, row.model));
        }
        for element in found {
            let Some(placed) = world.placed(element) else {
                continue;
            };
            let inside = world.stance(&placed, &plan.plots).0 != Stance::Outside;
            let plot = (inside.then(|| nearest(world, &placed, &plan.plots))).flatten();
            // In a plot, the plot deletes what the building leaves behind.
            if plot.is_none() && building(world, &placed) {
                let name = world.store.name(placed.word).unwrap_or_default();
                report.warn("building_deleted", format!("{} {name}", row.id));
            }
            deleted.push(Deleted {
                element,
                id: row.id.clone(),
                plot,
            });
        }
    }
    deleted
}

/// The lower of two grounds, one that is not known giving way to the other.
fn lower(a: Option<f64>, b: Option<f64>) -> Option<f64> {
    match (a, b) {
        (Some(a), Some(b)) => Some(a.min(b)),
        _ => a.or(b),
    }
}

/// Every far version above `element`, the nearest first.
fn above(world: &mut World, element: Element) -> Result<Vec<Element>> {
    let mut chain = Vec::new();
    let mut at = element;
    // The game has a handful of levels: more would be a loop.
    while chain.len() < 16 {
        let Some(parent) = world.parent(at)? else {
            break;
        };
        chain.push(parent);
        at = parent;
    }
    Ok(chain)
}

fn select(
    world: &mut World,
    plan: &Plan,
    deletions: Vec<Deleted>,
    streets: &BTreeMap<Element, f64>,
    report: &mut Report,
) -> Result<Selection> {
    let store = world.store;
    let plots = &plan.plots[..];
    let mut kept = BTreeSet::new();
    for (row, found) in plan.kept.iter().zip(world.named(&plan.kept)) {
        if found.is_empty() {
            report.warn("not_found", format!("K {:08x}", row.model));
        }
        kept.extend(found);
    }
    // Each element asked for, with the plan's id and the ground it must go under.
    let mut asked = BTreeMap::<Element, (String, Option<f64>)>::new();
    let mut deleted = Vec::new();
    let mut in_plot = BTreeSet::new();
    for d in deletions {
        deleted.extend(world.placed(d.element).and_then(|p| world.bounds(&p)));
        let ground = match d.plot {
            Some(plot) => Some(plots[plot].zmin),
            None => streets.get(&d.element).copied(),
        };
        in_plot.extend(d.plot.map(|_| d.element));
        asked.insert(d.element, (d.id, ground));
    }
    let mut cut = BTreeSet::new();
    // The originals that stay up, whatever the reason.
    let mut stays = BTreeSet::new();
    for element in world.elements(|p| !p.far) {
        let Some(placed) = world.placed(element) else {
            continue;
        };
        let (stance, share) = world.stance(&placed, plots);
        if stance == Stance::Outside || asked.contains_key(&element) || world.land(&placed) {
            continue;
        }
        if kept.contains(&element) {
            report.kept.push(object(store, &placed, "asked"));
            stays.insert(element);
            continue;
        }
        let reason = uncuttable(world, &placed);
        // A model of its own that also stands beside the plot belongs to a neighbour too.
        let whole = stance == Stance::Inside && (share >= WHOLE || reason.is_some());
        if whole || reason.is_some() && world.stands(&placed, plots) {
            if let Some(plot) = nearest(world, &placed, plots) {
                asked.insert(element, (plots[plot].id.clone(), Some(plots[plot].zmin)));
                in_plot.insert(element);
            }
            continue;
        }
        match reason {
            None => {
                cut.insert(element);
            }
            Some(reason) => {
                report.kept.push(object(store, &placed, reason));
                stays.insert(element);
                if reason == "shared" {
                    report.warn("shared_model", model_label(store, &placed));
                }
            }
        }
    }
    let mut lowered = BTreeMap::new();
    asked.retain(|&element, (_, ground)| {
        let Some(placed) = world.placed(element) else {
            return false;
        };
        let (bounds, floor) = (world.bounds(&placed), world.floor(element.map));
        match depth(bounds, placed.position, floor, *ground) {
            Some(by) => {
                lowered.insert(element, by);
                return true;
            }
            // Too high to go under the ground: its faces in the plot can still go.
            None if in_plot.contains(&element) && uncuttable(world, &placed).is_none() => {
                cut.insert(element);
            }
            None => {
                report.kept.push(object(store, &placed, "depth"));
                stays.insert(element);
            }
        }
        false
    });
    let world_cell = std::cell::RefCell::new(&mut *world);
    let (gone, _) = world::climb(
        asked.keys().copied(),
        |element| world_cell.borrow_mut().parent(element),
        |parent| world_cell.borrow_mut().children(parent),
    )?;
    // The far versions all of whose children stay show nothing that goes.
    let (intact, _) = world::climb(
        stays.iter().copied(),
        |element| world_cell.borrow_mut().parent(element),
        |parent| world_cell.borrow_mut().children(parent),
    )?;
    let interior = |world: &World, element: Element| {
        (world
            .placed(element)
            .and_then(|p| world.archetype(p.word).copied()))
        .is_some_and(|a| a.interior)
    };
    // What an interior holds has far versions in the map of the interior: they go or stay with it.
    let mut held = BTreeSet::new();
    for &element in &stays {
        if interior(world, element) {
            held.extend(world.shown_from_afar(element)?);
        }
    }
    // Each far version goes under the lowest ground of what it stands in for.
    let mut far = BTreeMap::<Element, Option<f64>>::new();
    for (&element, (_, ground)) in &asked {
        for parent in above(world, element)? {
            if !gone.contains(&parent) {
                break;
            }
            let known = far.entry(parent).or_default();
            *known = lower(*known, *ground);
        }
        if interior(world, element) {
            for shown in world.shown_from_afar(element)? {
                if !gone.contains(&shown) && !held.contains(&shown) {
                    far.insert(shown, *ground);
                }
            }
        }
    }
    let flat = plots.iter().map(|p| p.zmin).reduce(f64::min);
    for &element in gone.iter().chain(far.keys()).collect::<BTreeSet<_>>() {
        let Some(placed) = world.placed(element) else {
            continue;
        };
        if let Some((id, _)) = asked.get(&element) {
            report.lowered.push(object(store, &placed, id));
        } else {
            let ground = far.get(&element).copied().flatten().or(flat);
            let (bounds, floor) = (world.bounds(&placed), world.floor(element.map));
            match depth(bounds, placed.position, floor, ground) {
                Some(by) => {
                    lowered.insert(element, by);
                }
                // The faces of its own it has in a plot are cut below.
                None if uncuttable(world, &placed).is_none()
                    && world.stance(&placed, plots).0 != Stance::Outside => {}
                None => report.kept.push(object(store, &placed, "depth")),
            }
        }
        report.far += usize::from(placed.far && lowered.contains_key(&element));
    }
    let mut spared = BTreeMap::<Element, Vec<Bounds>>::new();
    let mut restored = kept.clone();
    for &element in stays.iter().chain(&kept).collect::<BTreeSet<_>>() {
        let bounds = world.placed(element).and_then(|p| world.bounds(&p));
        for parent in above(world, element)? {
            if lowered.contains_key(&parent) {
                break;
            }
            if kept.contains(&element) {
                restored.insert(parent);
            }
            spared.entry(parent).or_default().extend(bounds);
        }
    }
    // What stands for the plot and for its neighbours alike is cut, at every level.
    for element in world.elements(|p| p.far) {
        let Some(placed) = world.placed(element) else {
            continue;
        };
        let settled = lowered.contains_key(&element) || kept.contains(&element);
        if settled || intact.contains(&element) || held.contains(&element) || world.land(&placed) {
            continue;
        }
        let (stance, share) = world.stance(&placed, plots);
        if stance == Stance::Outside {
            continue;
        }
        let reason = uncuttable(world, &placed);
        // A far version of nothing in any map stands for what the plot clears.
        let alone = share >= 0.5 && !gone.contains(&element) && world.alone(element)?;
        if alone && stance == Stance::Inside && share >= WHOLE {
            let ground = nearest(world, &placed, plots).map(|i| plots[i].zmin);
            let (bounds, floor) = (world.bounds(&placed), world.floor(element.map));
            if let Some(by) = depth(bounds, placed.position, floor, ground) {
                lowered.insert(element, by);
                report.far += 1;
                continue;
            }
        }
        match reason {
            None => {
                cut.insert(element);
            }
            Some(_) if share < 0.5 || gone.contains(&element) => {}
            Some(_) if alone => report.kept.push(object(store, &placed, "alone")),
            Some("shared") => report.kept.push(object(store, &placed, "far")),
            Some(reason) => report.kept.push(object(store, &placed, reason)),
        }
    }
    let bounds = |element: &Element| world.placed(*element).and_then(|p| world.bounds(&p));
    Ok(Selection {
        kept: kept.iter().filter_map(bounds).collect(),
        asked: kept.into_iter().collect(),
        restored,
        spared,
        lowered,
        cut,
        deleted,
    })
}

fn model_label(store: &Store, placed: &Placed) -> String {
    match store.name(placed.word) {
        Some(name) => name.to_owned(),
        None => format!("{:08x}", placed.name),
    }
}

fn map_changes(
    world: &World,
    plan: &Plan,
    chosen: &Selection,
    report: &mut Report,
) -> Result<Vec<Change>> {
    let mut edits = BTreeMap::<usize, MapEdit>::new();
    for (&element, &by) in &chosen.lowered {
        edits
            .entry(element.map)
            .or_default()
            .lowered
            .push((element, by));
    }
    let mut asked = BTreeSet::new();
    // A starting file may have put away what this plan keeps.
    for &element in &chosen.restored {
        if world.store.has_base(element.map) {
            let edit = edits.entry(element.map).or_default();
            edit.restored.push((element, 0.0));
        }
    }
    let plots: Vec<Volume> = plan.plots.iter().map(|v| v.grown(WALLS)).collect();
    let volumes: Vec<(&Volume, [[f64; 2]; 2])> = (plots.iter().chain(&plan.filled))
        .map(|v| (v, v.reach()))
        .collect();
    let hiding: Vec<usize> = (world.occluding.iter())
        .filter(|(_, [lo, hi])| {
            let meets = |from: [f64; 2], to: [f64; 2]| {
                (0..2).all(|i| f64::from(lo[i]) <= to[i] && f64::from(hi[i]) >= from[i])
            };
            volumes.iter().any(|(_, [from, to])| meets(*from, *to))
                || chosen.deleted.iter().any(|b| {
                    let [x, y] = [b.span(0), b.span(1)];
                    meets([x[0] - BODY, y[0] - BODY], [x[1] + BODY, y[1] + BODY])
                })
        })
        .map(|(row, _)| *row)
        .collect();
    let store = world.store;
    let found = store.each(&hiding, |row, body| {
        let removed = |body: &Rpf9Sections| -> Result<(Removed, bool)> {
            let hidden = occluders::from_sections(&body.virtual_section, &body.physical)?;
            let (boxes, triangles) = removed_occluders(&hidden, &volumes, &chosen.deleted);
            let any = !boxes.is_empty() || !triangles.is_empty();
            Ok(((boxes, triangles), any))
        };
        let base = store.start_from(row, body.clone())?;
        let (gone, any) = removed(&base)?;
        Ok((gone, any || base != body && removed(&body)?.1))
    })?;
    for (row, ((boxes, triangles), wanted)) in found {
        report.occluding_boxes += boxes.len();
        report.occluding_triangles += triangles.iter().map(|(_, t)| t.len()).sum::<usize>();
        if wanted {
            asked.insert(row);
            let edit = edits.entry(row).or_default();
            (edit.boxes, edit.triangles) = (boxes, triangles);
        }
    }
    let rows: Vec<usize> = edits.keys().copied().collect();
    let done = store.each(&rows, |row, original| {
        let before = stream::from_sections(&original.virtual_section, &original.physical)?;
        let base = store.start_from(row, original.clone())?;
        let now = stream::from_sections(&base.virtual_section, &base.physical)?;
        let same = before.entities.len() == now.entities.len()
            && before.prop_lists.len() == now.prop_lists.len()
            && (before.prop_lists.iter().zip(&now.prop_lists))
                .all(|(a, b)| a.instances.len() == b.instances.len());
        if !same {
            return Err(format!(
                "Le fichier de départ {} n’a pas les objets du jeu",
                store.rows[row].label()
            )
            .into());
        }
        let height =
            |map: &stream::StreamMap, e: Element| match e.item.checked_sub(map.entities.len()) {
                None => map.entities[e.item].position[2],
                Some(list) => map.prop_lists[list].instances[e.one][2][3],
            };
        let edit = &edits[&row];
        let asked = asked.contains(&row) || !edit.lowered.is_empty();
        let edit = MapEdit {
            // An object the starting file already put away stays where it is.
            lowered: (edit.lowered.iter().copied())
                .filter(|(e, _)| height(&before, *e) - height(&now, *e) < 1.0)
                .collect(),
            restored: (edit.restored.iter())
                .map(|(e, _)| (*e, height(&before, *e)))
                .filter(|(e, to)| to - height(&now, *e) >= 1.0)
                .collect(),
            boxes: edit.boxes.clone(),
            triangles: edit.triangles.clone(),
        };
        let body = placement::apply(&base, &edit)?;
        let wanted = asked && body != original || !edit.restored.is_empty();
        Ok(wanted.then_some(body))
    })?;
    let done = done
        .into_iter()
        .filter_map(|(row, body)| Some((row, body?)));
    Ok(done
        .map(|(row, body)| Change {
            row,
            body,
            cut: Vec::new(),
        })
        .collect())
}

type Removed = (Vec<usize>, Vec<(usize, Vec<usize>)>);

/// The boxes and the triangles that pass through one of `volumes` or lie in one of `bodies`.
fn removed_occluders(
    hidden: &occluders::MapOccluders,
    volumes: &[(&Volume, [[f64; 2]; 2])],
    bodies: &[Bounds],
) -> Removed {
    let meets = |points: &[Point], [from, to]: &[[f64; 2]; 2]| {
        (0..2).all(|i| {
            points.iter().any(|p| f64::from(p[i]) <= to[i])
                && points.iter().any(|p| f64::from(p[i]) >= from[i])
        })
    };
    let within = |points: &[Point]| {
        bodies
            .iter()
            .any(|b| points.iter().all(|p| b.holds(p.map(f64::from), BODY)))
    };
    let boxes = (hidden.boxes.iter().enumerate())
        .filter(|(_, b)| {
            within(&b.corners)
                || volumes.iter().any(|(v, reach)| {
                    meets(&b.corners, reach)
                        && v.hidden_by(&Solid::block(b.corners.map(|p| p.map(f64::from))))
                })
        })
        .map(|(k, _)| k)
        .collect();
    let triangles = (hidden.models.iter().enumerate())
        .filter_map(|(k, model)| {
            let near: Vec<_> = volumes
                .iter()
                .filter(|(_, reach)| meets(&model.vertices, reach))
                .collect();
            let gone: Vec<usize> = (model.triangles.iter().enumerate())
                .filter(|(_, t)| {
                    let t = t.map(|i| model.vertices[usize::from(i)]);
                    within(&t)
                        || near.iter().any(|(v, reach)| {
                            meets(&t, reach)
                                && v.hidden_by(&Solid::triangle(t.map(|p| p.map(f64::from))))
                        })
                })
                .map(|(k, _)| k)
                .collect();
            (!gone.is_empty()).then_some((k, gone))
        })
        .collect();
    (boxes, triangles)
}

fn mesh_changes(
    world: &World,
    plan: &Plan,
    chosen: &Selection,
    report: &mut Report,
) -> Result<Vec<Change>> {
    let store = world.store;
    cut_before(world, chosen, report)?;
    let mut files = BTreeMap::<usize, Vec<(Placed, mesh::Target)>>::new();
    for &element in &chosen.cut {
        let Some(placed) = world.placed(element) else {
            continue;
        };
        let Some(archetype) = world.archetype(placed.word) else {
            continue;
        };
        let (kind, entry) = model_file(archetype, &placed);
        match store.unique(kind, archetype.model) {
            Some(row) => {
                let target = mesh::Target {
                    entry,
                    pose: placed.pose,
                    spared: chosen.spared.get(&element).cloned().unwrap_or_default(),
                };
                files.entry(row).or_default().push((placed, target));
            }
            None => report.kept.push(object(store, &placed, "unreadable")),
        }
    }
    let rows: Vec<usize> = files.keys().copied().collect();
    let done = store.each(&rows, |row, original| {
        let base = store.start_from(row, original.clone())?;
        let targets: Vec<_> = files[&row].iter().map(|(_, t)| t.clone()).collect();
        let started = base != original;
        let (mut body, cuts) = match mesh::cut(&original, &base, &targets, &plan.plots) {
            Ok(done) => done,
            Err(why) if started => {
                return Err(format!("{} : {why}", store.rows[row].label()).into())
            }
            // A model whose vertices are not understood stays whole.
            Err(_) => return Ok(None),
        };
        let mut cleared = collision::Cleared::default();
        if let [mesh::Target {
            entry: None, pose, ..
        }] = &targets[..]
        {
            if BoundHolder::Drawable.read(&body).is_ok() {
                let place = |p: Point| shape::placed(pose, p);
                match collision::clear(
                    &body,
                    BoundHolder::Drawable,
                    place,
                    &plan.plots,
                    &chosen.kept,
                ) {
                    Ok(done) => (body, cleared) = done,
                    Err(_) => cleared.kept += 1,
                }
            }
        }
        let wanted = body != base
            || started
                && mesh::cut(&original, &original, &targets, &plan.plots)
                    .is_ok_and(|(_, cuts)| cuts.iter().any(|cut| cut.faces != 0));
        Ok(Some((wanted.then_some(body), cuts, cleared)))
    })?;
    let mut changes = Vec::new();
    for (row, done) in done {
        let models = &files[&row];
        let Some((body, cuts, cleared)) = done else {
            for (placed, _) in models {
                report.kept.push(object(store, placed, "unreadable"));
            }
            continue;
        };
        let mut cut = Vec::new();
        for ((placed, _), done) in models.iter().zip(cuts) {
            let label = match store.name(placed.word) {
                Some(name) => name.to_owned(),
                None => done.name,
            };
            if done.straddling != 0 {
                report.warn("straddling_faces", format!("{label} {}", done.straddling));
            }
            if done.faces != 0 {
                if placed.far {
                    report.warn("partial_far", label.clone());
                }
                cut.push((label, done.faces));
            }
        }
        cleared_collisions(report, &model_label(store, &models[0].0), &cleared);
        changes.extend(body.map(|body| Change { row, body, cut }));
    }
    Ok(changes)
}

/// The type and the entry of the file that holds the model of `archetype`.
fn model_file(archetype: &world::Archetype, placed: &Placed) -> (u32, Option<u32>) {
    match archetype.asset {
        3 => (DICTIONARY, Some(placed.name)),
        _ => (DRAWABLE, None),
    }
}

/// Says which kept originals a starting file has already cut faces from: those faces cannot be told
/// from an opening made on purpose, so they are not put back.
fn cut_before(world: &World, chosen: &Selection, report: &mut Report) -> Result<()> {
    let store = world.store;
    let mut files = BTreeMap::new();
    for &element in &chosen.asked {
        let Some(placed) = world.placed(element) else {
            continue;
        };
        let archetype = world.archetype(placed.word);
        let Some(archetype) = archetype.filter(|a| matches!(a.asset, 2 | 3)) else {
            continue;
        };
        let (kind, entry) = model_file(archetype, &placed);
        let row = store.unique(kind, archetype.model);
        if let Some(row) = row.filter(|row| store.has_base(*row)) {
            files.insert(row, (placed, entry));
        }
    }
    let rows: Vec<usize> = files.keys().copied().collect();
    let flat = store.each(&rows, |row, original| {
        let base = store.start_from(row, original.clone())?;
        Ok(mesh::flat_since(&original, &base, files[&row].1).unwrap_or(0))
    })?;
    for (row, faces) in flat.into_iter().filter(|(_, faces)| *faces != 0) {
        let placed = &files[&row].0;
        let same = |o: &Object| o.model == placed.name && o.position == placed.position;
        report.kept.retain(|o| !same(o));
        report.warn(
            "kept_cut",
            format!("{} {faces}", model_label(store, placed)),
        );
    }
    Ok(())
}

fn cleared_collisions(report: &mut Report, label: &str, cleared: &collision::Cleared) {
    report.primitives += cleared.primitives;
    for (code, count) in [
        ("collision_kept", cleared.kept),
        ("collision_stuck", cleared.stuck),
    ] {
        if count != 0 {
            report.warn(code, format!("{label} {count}"));
        }
    }
}

fn collision_changes(
    store: &Store,
    plan: &Plan,
    survey: &ground::Survey,
    chosen: &Selection,
    report: &mut Report,
) -> Result<Vec<Change>> {
    if plan.plots.is_empty() {
        return Ok(Vec::new());
    }
    let place = |p: Point| p.map(f64::from);
    let supports = std::sync::Mutex::new((Vec::new(), Vec::new()));
    let done = store.each(&survey.rows, |row, body| {
        let name = store.name(store.rows[row].word).unwrap_or_default();
        let base = store.start_from(row, body.clone())?;
        let tops = |body: &Rpf9Sections| ground::supports(body, name, &plan.plots);
        // The land is the ground, however high it rises in the plot.
        let within = !ground::land(name) && collision::reaches(&body.virtual_section, &plan.plots);
        if !within {
            let same = tops(&base);
            let mut held = supports.lock().map_err(|_| "Lecture interrompue")?;
            held.0.extend(&same);
            held.1.extend(same);
            return Ok(None);
        }
        let clear = |body: &Rpf9Sections| {
            collision::clear(body, BoundHolder::Bound, place, &plan.plots, &chosen.kept)
        };
        // A file no reader understands keeps its shapes, and says so.
        let done = clear(&base).map(|(edited, cleared)| {
            let wanted = edited != base
                || base != body && clear(&body).is_ok_and(|(edited, _)| edited != body);
            (wanted.then_some(edited), cleared)
        });
        let done = done.ok();
        let after = done.as_ref().and_then(|(edited, _)| edited.as_ref());
        let (before, after) = (tops(&base), tops(after.unwrap_or(&base)));
        let mut held = supports.lock().map_err(|_| "Lecture interrompue")?;
        held.0.extend(before);
        held.1.extend(after);
        Ok(Some(done))
    })?;
    let (before, after) = supports.into_inner().map_err(|_| "Lecture interrompue")?;
    let lost = survey.lost(before, after);
    if lost > 0.0 {
        report.warn("ground_lost", format!("{:.0} m²", lost.ceil()));
    }
    let mut changes = Vec::new();
    for (row, done) in done {
        let label = || match store.name(store.rows[row].word) {
            Some(name) => name.to_owned(),
            None => store.rows[row].label(),
        };
        match done {
            None => {}
            Some(None) => report.warn("collision_kept", label()),
            Some(Some((body, cleared))) => {
                cleared_collisions(report, &label(), &cleared);
                changes.extend(body.map(|body| Change {
                    row,
                    body,
                    cut: Vec::new(),
                }));
            }
        }
    }
    Ok(changes)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn upright(low: f64, top: f64) -> Bounds {
        Bounds {
            centre: [0.0, 0.0, (low + top) / 2.0],
            half: [
                [1.0, 0.0, 0.0],
                [0.0, 1.0, 0.0],
                [0.0, 0.0, (top - low) / 2.0],
            ],
        }
    }

    #[test]
    fn an_object_goes_under_its_ground_or_stays() {
        let lamp = |ground, floor| {
            depth(
                Some(upright(166.0, 168.0)),
                [0.0, 0.0, 167.0],
                floor,
                ground,
            )
        };
        assert_eq!(lamp(Some(3.0), -400.0), Some(185.0));
        assert_eq!(lamp(Some(160.0), -400.0), Some(85.0));
        // The box of its map stops half way down the tower.
        assert_eq!(lamp(Some(3.0), 60.0), None);
        assert_eq!(lamp(None, 160.0), Some(6.75));
    }

    #[test]
    fn the_lowest_known_ground_is_taken() {
        assert_eq!(lower(Some(3.0), Some(-2.0)), Some(-2.0));
        assert_eq!(
            (lower(None, Some(4.0)), lower(None, None)),
            (Some(4.0), None)
        );
    }

    #[test]
    fn a_text_file_stands_for_the_folders_it_lists() {
        let path = std::env::temp_dir().join(format!("parcelle-{}.txt", std::process::id()));
        fs::write(&path, "D:/un dossier/stream\r\n\nD:/été\n").unwrap();
        let list = path.to_string_lossy().into_owned();
        let read = base_folders(&["D:/avant".to_owned(), list.clone()]).unwrap();
        assert_eq!(read, ["D:/avant", "D:/un dossier/stream", "D:/été"]);
        fs::write(&path, [0xff, 0xfe, 0x00]).unwrap();
        let refused = base_folders(&[list]).is_err();
        fs::remove_file(&path).unwrap();
        assert!(refused);
    }
}
