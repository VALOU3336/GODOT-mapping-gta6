//! What stands around a place, the most useful first.
use std::collections::{HashMap, HashSet};

use openrage_app::gta6::world::{Close, Lod};
use openrage_app::gta6_world::instances::InstanceIndex;
use openrage_app::world::Levels;
use serde_json::{Value, json};

pub type Eye = [f32; 3];
type Pose = [f32; 16];

/// Large models stay shown this much farther than street furniture.
const STRUCTURES: f32 = 16.0;

/// A model near the camera and where it stands.
pub struct Shown {
    pub model: u32,
    pub label: String,
    pub poses: Vec<Pose>,
    /// Ground cover: drawn, but nothing to pick or edit.
    pub visual_only: bool,
}

/// The part of the map read so far.
pub struct World<'a> {
    lod: &'a Lod,
    close: HashMap<u32, Close>,
    pub instances: Option<InstanceIndex>,
}

fn distance_sq(pose: &Pose, eye: Eye) -> f32 {
    (pose[12] - eye[0]).powi(2) + (pose[13] - eye[1]).powi(2)
}

fn rank(label: &str) -> u8 {
    if label.contains("_hd") || label.contains("road") || label.contains("ground") {
        0
    } else if small(label) {
        2
    } else {
        1
    }
}

fn small(label: &str) -> bool {
    label.starts_with("prop_") || label.starts_with("prefab_")
}

/// How far map files are read for a radius, as `Lod::near` counts. Their boxes overlap
/// and a large model's origin can lie outside the ring used for street furniture.
fn reach(radius: f32) -> f32 {
    ((radius + STRUCTURES + 85.0) / 200.0).max(0.65)
}

impl<'a> World<'a> {
    pub fn new(lod: &'a Lod) -> Self {
        Self { lod, close: HashMap::new(), instances: None }
    }

    /// The map files needed around a place that are not read yet.
    pub fn missing_files(&self, eye: Eye, radius: f32) -> Vec<u32> {
        self.lod.near(&eye, reach(radius)).into_iter().filter(|file| !self.close.contains_key(file)).collect()
    }

    pub fn read_files(&mut self, files: &[u32]) {
        // One that cannot be read is not asked for again.
        self.close.extend(files.iter().map(|file| (*file, Close::default())));
        self.close.extend(self.lod.read(files));
    }

    pub fn missing_sectors(&self, eye: Eye, radius: f32) -> Vec<u32> {
        self.instances.as_ref().map(|index| index.missing(&eye, radius)).unwrap_or_default()
    }

    pub fn read_sectors(&mut self, sectors: &[u32]) {
        if let Some(index) = &mut self.instances { index.load(self.lod, sectors); }
    }

    /// Lets go of what lies outside `radius` around a place.
    pub fn forget(&mut self, eye: Eye, radius: f32) {
        let near = self.lod.near(&eye, reach(radius));
        self.close.retain(|file, _| near.contains(file));
        if let Some(index) = &mut self.instances { index.forget(|distance| distance(&eye) <= radius); }
    }

    /// The models around a place. Reads what is missing of the map first.
    pub fn around(&mut self, eye: Eye, radius: f32, unreadable: &HashSet<u32>) -> Vec<Shown> {
        let missing = self.missing_files(eye, radius);
        self.read_files(&missing);
        let sectors = self.missing_sectors(eye, radius);
        self.read_sectors(&sectors);
        let files = self.lod.near(&eye, reach(radius));
        let mut cut = self.lod.cut_as(
            Levels::Detail, &eye, 2.0,
            (&|_| true, &|model| unreadable.contains(&model)),
            self.close.iter().filter(|(file, _)| files.contains(file)).map(|(_, close)| close),
        );
        let cover = self.instances.as_ref()
            .map(|index| index.place(eye, radius, |model| self.lod.has_model(model), &mut cut.draw)).unwrap_or_default();
        let mut ranked = Vec::new();
        for (model, mut poses) in cut.draw {
            if !self.lod.has_model(model) { continue; }
            let label = self.lod.mapper_label(model);
            let limit = if small(label) { radius } else { radius + STRUCTURES };
            poses.retain(|pose| distance_sq(pose, eye) < limit * limit);
            if poses.is_empty() { continue; }
            poses.sort_by(|a, b| a.iter().zip(b).map(|(x, y)| x.total_cmp(y)).find(|order| order.is_ne()).unwrap_or(std::cmp::Ordering::Equal));
            poses.dedup();
            let distance = poses.iter().map(|pose| distance_sq(pose, eye)).fold(f32::INFINITY, f32::min);
            let priority = ((distance.sqrt() / 12.0) as u32, rank(label));
            ranked.push((priority, distance, Shown { model, label: label.to_owned(), poses, visual_only: cover.contains(&model) }));
        }
        ranked.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)).then(a.2.model.cmp(&b.2.model)));
        ranked.into_iter().map(|entry| entry.2).collect()
    }
}

impl Shown {
    pub fn describe(&self) -> Value {
        let model = format!("{:08x}", self.model);
        let values: Vec<f32> = if self.visual_only {
            self.poses.iter().flat_map(instance_row).collect()
        } else {
            self.poses.iter().flat_map(editor_pose).collect()
        };
        json!({
            "label": if self.label.is_empty() { &model } else { &self.label }, "model": model,
            "poses": base64(&values.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>()), "visual_only": self.visual_only,
        })
    }
}

/// Game axes to the editor's: x, height, then the way back.
fn turned(v: &[f32]) -> [f32; 3] {
    // Adding zero keeps a negative zero out of what the editor writes in a project.
    [v[0] + 0.0, v[2] + 0.0, -v[1] + 0.0]
}

/// A placement as the editor keeps it: the three axes of its basis, then its origin.
fn editor_pose(m: &Pose) -> [f32; 12] {
    let (x, up, back, at) = (turned(&m[0..3]), turned(&m[8..11]), turned(&m[4..7]).map(|v| -v + 0.0), turned(&m[12..15]));
    std::array::from_fn(|i| [x, up, back, at][i / 3][i % 3])
}

/// The rows Godot's `MultiMesh.buffer` holds for a surface that stays in the game's axes.
fn instance_row(m: &Pose) -> [f32; 12] {
    let columns = [turned(&m[0..3]), turned(&m[4..7]), turned(&m[8..11]), turned(&m[12..15])];
    std::array::from_fn(|i| columns[i % 4][i / 4])
}

fn base64(bytes: &[u8]) -> String {
    const SIGNS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for three in bytes.chunks(3) {
        let word = three.iter().enumerate().fold(0u32, |w, (i, b)| w | u32::from(*b) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= three.len() { char::from(SIGNS[(word >> (18 - 6 * i) & 63) as usize]) } else { '=' });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn placements_turn_into_the_axes_of_the_editor() {
        let mut m = [0.0f32; 16];
        (m[0], m[5], m[10], m[15]) = (1.0, 2.0, 3.0, 1.0);
        m[12..15].copy_from_slice(&[10.0, 20.0, 30.0]);
        assert_eq!(editor_pose(&m), [1.0, 0.0, 0.0, 0.0, 3.0, 0.0, 0.0, 0.0, 2.0, 10.0, 30.0, -20.0]);
        assert_eq!(instance_row(&m), [1.0, 0.0, 0.0, 10.0, 0.0, 0.0, 3.0, 30.0, 0.0, -2.0, 0.0, -20.0]);
        assert!(editor_pose(&m).iter().all(|v| !(*v == 0.0 && v.is_sign_negative())));
    }

    #[test]
    fn base64_is_the_usual_one() {
        assert_eq!([&b""[..], b"M", b"Ma", b"Man", b"\xff\xfe\xfd\xfc"].map(base64), ["", "TQ==", "TWE=", "TWFu", "//79/A=="]);
    }
}
