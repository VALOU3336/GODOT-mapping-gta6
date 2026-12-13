use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};

use anyhow::{Context, Result};
use openrage_app::{
    gta6::world::{Close, Lod, Quality},
    world::Levels,
};
use std::sync::Mutex;
use openrage_app::gta6_world::instances::InstanceIndex;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

type Eye = [f32; 3];
type Placements = HashMap<u32, Vec<[f32; 16]>>;

#[derive(Default)]
struct City {
    districts: HashMap<(i32, i32), String>,
    terrain: Placements,
}

impl City {
    fn read(path: &Path) -> Self {
        let Some(manifest) = fs::read(path).ok().and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok()) else {
            return Self::default();
        };
        let districts = manifest["districts"].as_array().into_iter().flatten().filter_map(|row| {
            Some(((row[0].as_i64()? as i32, row[1].as_i64()? as i32), row[2].as_str()?.to_owned()))
        }).collect();
        let terrain = manifest["terrain"].as_array().into_iter().flatten().filter_map(|row| {
            Some((u32::from_str_radix(row["model"].as_str()?, 16).ok()?, serde_json::from_value(row["transforms"].clone()).ok()?))
        }).collect();
        Self { districts, terrain }
    }

    fn sector(&self, eye: Eye) -> String {
        let district = self.districts.get(&((eye[0] / 64.0).floor() as i32, (eye[1] / 64.0).floor() as i32))
            .map(String::as_str).unwrap_or("outside_city");
        let key = |coordinate: f32| ((coordinate / 512.0).floor() as i32).to_string().replace('-', "m");
        format!("{}_{}_{}", district, key(eye[0]), key(eye[1]))
    }

    fn nearby_terrain(&self, centre: Eye, radius: f32) -> Placements {
        self.terrain.iter().filter_map(|(&hash, transforms)| {
            let near: Vec<_> = transforms.iter().copied().filter(|t| {
                tile_distance_sq(t[12], t[13], centre) < radius.powi(2)
            }).collect();
            (!near.is_empty()).then_some((hash, near))
        }).collect()
    }
}

fn atomic(path: &Path, value: &Value) -> Result<()> {
    let tmp = path.with_extension("tmp");
    retry_sharing(|| fs::write(&tmp, serde_json::to_vec(value).map_err(std::io::Error::other)?))
        .with_context(|| format!("Writing {}", tmp.display()))?;
    retry_sharing(|| fs::rename(&tmp, path)).with_context(|| format!("Publishing {}", path.display()))
}

fn retry_sharing<T>(mut operation: impl FnMut() -> std::io::Result<T>) -> std::io::Result<T> {
    for attempt in 0..25 {
        match operation() {
            Err(error) if attempt < 24 && cfg!(windows) && matches!(error.raw_os_error(), Some(5 | 32 | 33)) => {
                thread::sleep(Duration::from_millis(4 + attempt));
            }
            result => return result,
        }
    }
    unreachable!()
}

fn read_request(out: &Path) -> Option<Value> {
    serde_json::from_slice(&fs::read(out.join("request.json")).ok()?).ok()
}

fn current(out: &Path, seq: u64) -> bool {
    !out.join("stop").exists()
        && read_request(out).is_some_and(|request| request["seq"].as_u64() == Some(seq))
}

fn eye(value: &Value) -> Option<Eye> {
    let values = value.as_array()?;
    if values.len() != 3 {
        return None;
    }
    let position = std::array::from_fn(|i| values[i].as_f64().unwrap_or(f64::NAN) as f32);
    position.iter().all(|v| v.is_finite()).then_some(position)
}

fn distance_sq(x: f32, y: f32, eye: Eye) -> f32 {
    (x - eye[0]).powi(2) + (y - eye[1]).powi(2)
}

fn rank(label: &str) -> u8 {
    if label.contains("_hd") || label.contains("road") || label.contains("ground") {
        0
    } else if label.starts_with("prop_") || label.starts_with("prefab_") {
        2
    } else {
        1
    }
}

// Regular 64 m world terrain tiles. Their placement is at the centre, so a
// tile can contain the camera even when its centre lies beyond the prop radius.
fn terrain_tile(label: &str) -> bool {
    let Some((name, _)) = label.split_once('.') else { return false };
    let mut parts = name.split('_');
    let digits = |part: Option<&str>, length: usize| {
        part.is_some_and(|part| part.len() == length && part.bytes().all(|c| c.is_ascii_digit()))
    };
    digits(parts.next().and_then(|part| part.strip_prefix(['s', 'n'])), 2)
        && digits(parts.next().and_then(|part| part.strip_prefix(['w', 'e'])), 2)
        && digits(parts.next(), 3)
        && parts.next() == Some("hd")
        && parts.next().is_none()
}

fn tile_distance_sq(x: f32, y: f32, eye: Eye) -> f32 {
    ((x - eye[0]).abs() - 32.0).max(0.0).powi(2)
        + ((y - eye[1]).abs() - 32.0).max(0.0).powi(2)
}

fn display_priority(label: &str, distance: f32, terrain: bool) -> (u32, u8) {
    let band = (distance.sqrt() / 12.0) as u32;
    if terrain && band == 0 {
        (0, 0)
    } else {
        (band, rank(label) + 1)
    }
}

fn model_path(folder: &Path, model: u32) -> PathBuf {
    folder.join(format!("{model:08x}.glb"))
}

fn raw_folder(folder: &Path, model: u32, temporary: bool) -> PathBuf {
    if temporary { folder.join(format!("{model:08x}")) } else { folder.to_owned() }
}

fn cached_group(root: &Path, sector: &str) -> Option<String> {
    let prefix = format!("{sector}__");
    fs::read_dir(root).ok()?.filter_map(|entry| {
        let entry = entry.ok()?;
        let name = entry.file_name().into_string().ok()?;
        (name.starts_with(&prefix) && entry.file_type().ok()?.is_dir()).then_some(name)
    }).max()
}

fn detail_file(root: &Path, group: &str, hash: u32) -> PathBuf {
    root.join(group).join(format!("World/{hash:08x}/M_{hash:08x}/StaticMeshes/M_{hash:08x}.uasset"))
}

fn reap_raw(folder: &Path, retained: &HashSet<u32>) {
    let Ok(items) = fs::read_dir(folder) else { return };
    let Ok(parent) = folder.canonicalize() else { return };
    for entry in items.flatten() {
        let Some(hash) = entry.file_name().to_str().filter(|name| name.len() == 8).and_then(|name| u32::from_str_radix(name, 16).ok()) else { continue };
        let file = model_path(&entry.path(), hash);
        if !retained.contains(&hash) && file.metadata().and_then(|meta| meta.modified())
            .is_ok_and(|stamp| stamp.elapsed().is_ok_and(|age| age > Duration::from_secs(60))) {
            // These directories are generated per model inside this provider's scratch folder.
            if entry.file_type().is_ok_and(|kind| kind.is_dir() && !kind.is_symlink())
                && entry.path().canonicalize().is_ok_and(|path| path.parent() == Some(parent.as_path())) {
                let _ = fs::remove_dir_all(entry.path());
            }
        }
    }
}

fn texture_path(folder: &Path, model: u32, png: &[u8]) -> Option<String> {
    let digest = format!("{:x}", Sha256::digest(png));
    let relative = format!("textures/{digest}.png");
    let target = folder.join(&relative);
    if !target.is_file() {
        let partial = target.with_extension(format!("{}-{model:08x}.tmp", std::process::id()));
        fs::write(&partial, png).ok()?;
        if fs::rename(&partial, &target).is_err() {
            let _ = fs::remove_file(partial);
            if !target.is_file() { return None; }
        }
    }
    Some(relative)
}

fn convert(
    lod: &Lod,
    folder: &Path,
    hashes: &[u32],
    out: &Path,
    published: &(dyn Fn(u32) -> Result<()> + Sync),
    temporary: bool,
) -> Result<Vec<u32>> {
    let stop = out.join("stop");
    let results = Mutex::new(Vec::new());
    lod.load_each(hashes, Quality::Mapper, &|(hash, name, model)| {
        let convert = || -> Result<Option<u32>> {
            if stop.exists() {
                return Ok(None);
            }
            let folder = raw_folder(folder, hash, temporary);
            let file = model_path(&folder, hash);
            if file.exists() {
                published(hash)?;
                return Ok(Some(hash));
            }
            if temporary { fs::create_dir_all(folder.join("textures"))?; }
            let Some(glb) = openrage_app::models::to_mapper_glb(&model, &name, &|png| texture_path(&folder, hash, png)) else {
                return Ok(None);
            };
            let tmp = file.with_extension(format!("{}.partial", std::process::id()));
            retry_sharing(|| fs::write(&tmp, &glb)).with_context(|| format!("Writing {}", tmp.display()))?;
            if let Err(error) = retry_sharing(|| fs::rename(&tmp, &file)) {
                let _ = fs::remove_file(&tmp);
                if !file.exists() {
                    return Err(error).with_context(|| format!("Publishing {}", file.display()));
                }
            }
            published(hash)?;
            Ok(Some(hash))
        };
        let result = convert();
        results.lock().unwrap_or_else(|e| e.into_inner()).push(result);
    });
    results.into_inner().unwrap_or_else(|e| e.into_inner()).into_iter()
        .collect::<Result<Vec<_>>>().map(|results| results.into_iter().flatten().collect())
}

fn run() -> Result<()> {
    let args: Vec<_> = std::env::args_os().collect();
    if args.get(1).is_some_and(|arg| arg == "--city-terrain" || arg == "--extract-model") {
        let mode = &args[1];
        let game = PathBuf::from(args.get(2).context("game required")?);
        let out = PathBuf::from(args.get(3).context("output required")?);
        fs::create_dir_all(out.join("textures"))?;
        let lod = Lod::open(&game, &|_, _, _| {})?;
        if mode == "--city-terrain" {
            return city_terrain(&lod, &out);
        }
        let name = args.get(4).and_then(|arg| arg.to_str()).context("model required")?;
        let hash = u32::from_str_radix(name, 16)?;
        anyhow::ensure!(!convert(&lod, &out, &[hash], &out, &|_| Ok(()), false)?.is_empty(), "Model {name} unavailable");
        return Ok(());
    }
    let game = PathBuf::from(args.get(1).context("game required")?);
    let out = PathBuf::from(args.get(2).context("cache required")?);
    let cache = out.parent().context("cache parent required")?;
    let legacy_folder = cache.join("models-v2");
    let folder = cache.join("models-v3");
    let city = args.get(5).map(|path| City::read(Path::new(path))).unwrap_or_default();
    let detail = args.get(6).map(PathBuf::from);
    let temporary = detail.is_some();
    fs::create_dir_all(folder.join("textures"))?;
    let owner = args.get(3).and_then(|arg| arg.to_str()).and_then(|arg| arg.parse::<u32>().ok()).filter(|id| *id != 0);
    let lod = Lod::open(&game, &|_, _, _| {})?;
    let placement_path = args.get(4).map(PathBuf::from).unwrap_or_else(|| cache.join("instance-index-v2.json"));
    atomic(&out.join("provider.json"), &json!({"state": "indexing"}))?;
    let mut instances = InstanceIndex::open(&game, &placement_path)?;
    let mut close: HashMap<u32, Close> = HashMap::new();
    let mut unreadable = HashSet::new();
    let mut last_seq = 0;
    let mut last_seen = Instant::now();
    let mut check_owner = Instant::now();
    atomic(&out.join("provider.json"), &json!({"state": "ready", "version": 4, "instance_sectors": instances.len()}))?;

    loop {
        if out.join("stop").exists() {
            break;
        }
        if owner.is_some() && check_owner.elapsed() > Duration::from_secs(30) {
            check_owner = Instant::now();
            let stale = fs::metadata(out.join("alive")).and_then(|file| file.modified())
                .map_or(true, |modified| modified.elapsed().is_ok_and(|age| age > Duration::from_secs(180)));
            if stale { break; }
        }
        let fresh = read_request(&out).and_then(|request| {
            let seq = request["seq"].as_u64()?;
            (seq > last_seq).then_some((seq, request))
        });
        let Some((seq, request)) = fresh else {
            if owner.is_none() && last_seen.elapsed() > Duration::from_secs(900) {
                break;
            }
            thread::sleep(Duration::from_millis(40));
            continue;
        };
        last_seen = Instant::now();
        last_seq = seq;
        let Some(centre) = eye(&request["eye"]) else { continue };
        let preview = request["preview"].as_bool().unwrap_or(false);
        let workbench = request["workbench"].as_bool().unwrap_or(false);
        let ahead = eye(&request["ahead"]).filter(|next| distance_sq(next[0], next[1], centre) < 22501.0);
        let radius = request["radius"].as_f64().unwrap_or(32.0).clamp(18.0, 100.0) as f32;
        let structure_radius = radius + 16.0;
        let terrain_radius = (radius - 12.0).max(20.0);
        // Map sectors overlap their bounds. Leave room for large models whose
        // origin can sit outside the small ring used for street furniture.
        let sector_range = ((structure_radius + 85.0) / 200.0).max(0.65);
        let maximum = request["max_models"].as_u64().unwrap_or(512).clamp(128, 2048) as usize;
        let start = Instant::now();
        let files = lod.near(&centre, sector_range);
        let mut keep = files.clone();
        if let Some(next) = ahead {
            keep.extend(lod.near(&next, sector_range));
        }
        close.retain(|hash, _| keep.contains(hash));
        let needed: Vec<u32> = files.iter().filter(|hash| !close.contains_key(hash)).copied().collect();
        close.extend(lod.read(&needed));
        let mut cut = lod.cut_as(
            Levels::Detail, &centre, 2.0,
            (&|_| true, &|model| unreadable.contains(&model)),
            close.values(),
        );
        let entity_count: usize = cut.draw.values().map(Vec::len).sum();
        let visual_only = instances.collect(&game, centre, radius, ahead, |hash| lod.has_model(hash), &mut cut.draw);
        let batch_placements = cut.draw.values().map(Vec::len).sum::<usize>() - entity_count;

        let mut support = if workbench {
            lod.detail_parents(close.values(), |model, [x, y, _]| {
                terrain_tile(lod.mapper_label(model)) && tile_distance_sq(x, y, centre) < terrain_radius.powi(2)
            })
        } else {
            HashMap::new()
        };
        if workbench {
            support.extend(city.nearby_terrain(centre, terrain_radius));
        }
        let mut ranked = Vec::new();
        for (hash, transforms) in cut.draw {
            if !lod.has_model(hash) { continue; }
            let name = lod.mapper_label(hash);
            let small = name.starts_with("prop_") || name.starts_with("prefab_");
            let terrain = workbench && terrain_tile(name);
            let limit = if small { radius } else { structure_radius };
            let mut transforms: Vec<_> = transforms.into_iter()
                .filter(|t| {
                    if terrain {
                        tile_distance_sq(t[12], t[13], centre) < terrain_radius.powi(2)
                    } else {
                        distance_sq(t[12], t[13], centre) < limit * limit
                    }
                })
                .collect();
            if transforms.is_empty() { continue; }
            transforms.sort_by(|a, b| a.iter().zip(b).find_map(|(x, y)| {
                let order = x.total_cmp(y);
                order.is_ne().then_some(order)
            }).unwrap_or(std::cmp::Ordering::Equal));
            transforms.dedup();
            let distance = transforms.iter().map(|t| {
                if terrain { tile_distance_sq(t[12], t[13], centre) } else { distance_sq(t[12], t[13], centre) }
            }).fold(f32::INFINITY, f32::min);
            let priority = if workbench { display_priority(name, distance, terrain) }
                else { ((distance.sqrt() / 12.0) as u32, rank(name)) };
            ranked.push((priority, distance, hash, name, transforms, terrain, false));
        }
        for (hash, transforms) in support {
            if ranked.iter().any(|entry| entry.2 == hash) {
                continue;
            }
            let distance = transforms.iter().map(|t| tile_distance_sq(t[12], t[13], centre))
                .fold(f32::INFINITY, f32::min);
            ranked.push(((1, 0), distance, hash, lod.mapper_label(hash), transforms, false, true));
        }
        let band = |distance: f32| (distance.sqrt() / 12.0) as u32;
        ranked.sort_by(|a, b| {
            a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)).then(a.2.cmp(&b.2))
        });
        let available = ranked.len();
        ranked.truncate(maximum);
        let mut enhanced = HashSet::new();
        let mut legacy = HashSet::new();
        let mut pending = Vec::new();
        let sector = city.sector(centre);
        let group = detail.as_ref().and_then(|root| cached_group(root, &sector));
        let cached: HashSet<String> = detail.as_ref().zip(group.as_deref())
            .and_then(|(root, group)| fs::read(root.join(group).join("models.json")).ok())
            .and_then(|bytes| serde_json::from_slice::<Vec<String>>(&bytes).ok())
            .into_iter().flatten().collect();
        let mut compiled = HashSet::new();
        for &(_, _, hash, _, _, _, support) in &ranked {
            let on_disk = support && city.terrain.contains_key(&hash)
                || !support && cached.contains(&format!("{hash:08x}"))
                    && detail.as_ref().zip(group.as_deref()).is_some_and(|(root, group)| detail_file(root, group, hash).is_file());
            if on_disk { compiled.insert(hash); }
            if on_disk || model_path(&raw_folder(&folder, hash, temporary), hash).is_file() {
                enhanced.insert(hash);
                continue;
            }
            let cached = model_path(&legacy_folder, hash).is_file();
            if cached { legacy.insert(hash); }
            if !(unreadable.contains(&hash) || (cached && preview)) { pending.push(hash); }
        }
        if temporary {
            let retained = ranked.iter().map(|entry| entry.2).collect();
            reap_raw(&folder, &retained);
        }
        // Fill holes before replacing the materials of geometry that can already be shown.
        pending.sort_by_key(|hash| legacy.contains(hash));
        let placement_time = start.elapsed().as_millis();
        atomic(&out.join("selection.json"), &json!({
            "seq": seq, "eye": centre, "available_models": available, "batch_placements": batch_placements,
            "detail_sector": sector, "detail_group": group,
            "instances": ranked.iter().map(|((band, _), distance, hash, label, transforms, terrain, support)| json!({
                "model": format!("{hash:08x}"), "label": if label.is_empty() { format!("{hash:08x}") } else { label.to_string() },
                "transforms": transforms, "visual_only": visual_only.contains(hash),
                "near": *band == 0, "distance": distance.sqrt(), "terrain": terrain, "support": support,
                "compiled": compiled.contains(hash),
            })).collect::<Vec<_>>(),
        }))?;
        let total = enhanced.len() + legacy.len() + pending.iter().filter(|hash| !legacy.contains(hash)).count();
        let publish = |enhanced: &HashSet<u32>, remaining: usize| {
            atomic(&out.join("snapshot.json"), &json!({
                "seq": seq, "ready": ranked.iter().filter(|entry| enhanced.contains(&entry.2) || legacy.contains(&entry.2))
                    .map(|entry| format!("{:08x}", entry.2)).collect::<Vec<_>>(),
                "materials": enhanced.iter().map(|hash| format!("{hash:08x}")).collect::<Vec<_>>(),
                "remaining": remaining, "total": total, "elapsed_ms": start.elapsed().as_millis(),
                "selection_ms": placement_time, "state": if remaining == 0 { "ready" } else { "loading" },
            }))
        };
        publish(&enhanced, pending.len())?;
        let mut offset = 0;
        while offset < pending.len() && current(&out, seq) {
            let count = if offset == 0 { 6 } else { 12 };
            let end = (offset + count).min(pending.len());
            let batch = &pending[offset..end];
            let partial = Mutex::new((enhanced.clone(), Instant::now(), 0usize));
            let got = convert(&lod, &folder, batch, &out, &|hash| {
                let mut state = partial.lock().unwrap_or_else(|e| e.into_inner());
                if state.0.insert(hash) { state.2 += 1; }
                if (state.2 == 1 || state.1.elapsed() >= Duration::from_millis(70)) && current(&out, seq) {
                    publish(&state.0, pending.len() - offset - state.2)?;
                    state.1 = Instant::now();
                }
                Ok(())
            }, temporary)?;
            for hash in batch {
                if !got.contains(hash) && !out.join("stop").exists() {
                    unreadable.insert(*hash);
                }
            }
            enhanced.extend(got);
            offset = end;
            if current(&out, seq) { publish(&enhanced, pending.len() - offset)?; }
        }
        if !current(&out, seq) { continue; }

        if let Some(next) = ahead {
            let needed: Vec<u32> = keep.iter().filter(|hash| !close.contains_key(hash)).copied().collect();
            close.extend(lod.read(&needed));
            let mut cut = lod.cut_as(
                Levels::Detail, &next, 2.0,
                (&|_| true, &|model| unreadable.contains(&model)),
                close.values(),
            );
            instances.collect(&game, next, radius, Some(centre), |hash| lod.has_model(hash), &mut cut.draw);
            let mut candidates: Vec<_> = cut.draw.into_iter().filter_map(|(hash, transforms)| {
                if !lod.has_model(hash) || unreadable.contains(&hash) || compiled.contains(&hash)
                    || model_path(&raw_folder(&folder, hash, temporary), hash).exists() {
                    return None;
                }
                let distance = transforms.iter().map(|t| distance_sq(t[12], t[13], next)).fold(f32::INFINITY, f32::min);
                (distance < radius * radius).then(|| (rank(lod.mapper_label(hash)), distance, hash))
            }).collect();
            candidates.sort_by(|a, b| {
                band(a.1).cmp(&band(b.1)).then(a.0.cmp(&b.0)).then(a.1.total_cmp(&b.1))
            });
            let candidates: Vec<_> = candidates.into_iter().take(12).map(|item| item.2).collect();
            let mut warmed = Vec::new();
            for batch in candidates.chunks(4) {
                if !current(&out, seq) { break; }
                warmed.extend(convert(&lod, &folder, batch, &out, &|_| Ok(()), temporary)?);
            }
            if current(&out, seq) {
                atomic(&out.join("prefetch.json"), &json!({
                    "seq": seq, "eye": next, "ready": warmed.iter().map(|hash| format!("{hash:08x}")).collect::<Vec<_>>()
                }))?;
            }
        }
    }
    Ok(())
}

fn city_terrain(lod: &Lod, out: &Path) -> Result<()> {
    const CITY: &str = "/island_01/city/";
    let cell = |v: f32| (v / 64.0).floor() as i32;
    let mut city = HashMap::new();
    let mut files = Vec::new();
    for (id, path, lo, hi) in lod.placement_files() {
        let Some((district, _)) = path.split_once(CITY).and_then(|(_, tail)| tail.split_once('/')) else { continue };
        files.push(id);
        if (hi[0] - lo[0]).max(hi[1] - lo[1]) > 500.0 { continue; }
        for i in cell(lo[0] - 64.0)..=cell(hi[0] + 64.0) {
            for j in cell(lo[1] - 64.0)..=cell(hi[1] + 64.0) {
                let score: f32 = [i, j].into_iter().enumerate().map(|(axis, v)| {
                    let p = (v as f32 + 0.5) * 64.0;
                    (p - p.clamp(lo[axis], hi[axis].max(lo[axis]))).powi(2)
                        + 0.04 * (p - (lo[axis] + hi[axis]) * 0.5).powi(2)
                }).sum();
                let best = city.entry((i, j)).or_insert((score, district));
                if (score, district) < *best { *best = (score, district); }
            }
        }
    }
    for (id, path, lo, hi) in lod.placement_files() {
        if path.contains("/map/terrain/") && (cell(lo[0])..=cell(hi[0])).any(|i| {
            (cell(lo[1])..=cell(hi[1])).any(|j| city.contains_key(&(i, j)))
        }) {
            files.push(id);
        }
    }
    let placements = lod.read(&files);
    let terrain = lod.detail_parents(placements.iter().map(|(_, close)| close), |model, [x, y, _]| {
        city.contains_key(&(cell(x), cell(y))) && terrain_tile(lod.mapper_label(model))
    });
    let mut hashes: Vec<_> = terrain.keys().copied().collect();
    hashes.sort_unstable();
    anyhow::ensure!(!hashes.is_empty(), "No intermediate terrain found");
    let mut cells: Vec<_> = city.into_iter().map(|((x, y), (_, district))| (x, y, district)).collect();
    cells.sort_unstable();
    let rows: Vec<_> = hashes.iter().map(|hash| json!({"model": format!("{hash:08x}"), "transforms": terrain[hash]})).collect();
    atomic(&out.join("city-terrain.json"), &json!({"version": 1, "cell_size": 64, "districts": cells, "terrain": rows}))?;
    println!("Vice City: {} terrain models, {} district cells", hashes.len(), cells.len());
    let mut failed = Vec::new();
    for batch in hashes.chunks(32) {
        let pending: Vec<_> = batch.iter().copied().filter(|hash| !model_path(out, *hash).is_file()).collect();
        let done = convert(lod, out, &pending, out, &|_| Ok(()), false)?;
        failed.extend(pending.into_iter().filter(|hash| !done.contains(hash)).map(|hash| format!("{hash:08x}")));
    }
    atomic(&out.join("extraction.json"), &json!({"failed": failed}))?;
    anyhow::ensure!(failed.is_empty(), "{} terrain sources could not be extracted", failed.len());
    Ok(())
}

fn main() {
    let logical = thread::available_parallelism().map_or(4, |count| count.get());
    rayon::ThreadPoolBuilder::new().num_threads((logical / 2).clamp(2, 6)).build_global().ok();
    if let Err(error) = run() {
        let args: Vec<_> = std::env::args_os().collect();
        let cli = args.get(1).is_some_and(|arg| arg == "--city-terrain" || arg == "--extract-model");
        if let Some(out) = args.get(if cli { 3 } else { 2 }) {
            let _ = fs::write(Path::new(&out).join("error.txt"), format!("{error:#}"));
        }
        eprintln!("DETAIL ERROR: {error:#}");
        std::process::exit(1);
    }
}
