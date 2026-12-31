//! A model in one file the editor shows as it is: surfaces laid out like Godot 4.3
//! keeps them, and materials that name shared texture files.
//!
//! `GM6M`, version, length of the JSON, 0; the JSON, padded to 16 bytes; then the
//! buffers, each at a multiple of 16 from there. Positions stay in the game's axes.
use std::collections::HashMap;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

use anyhow::Result;
use openrage_app::gta6_textures::{Catalog, catalog};
use rage_formats::drawable::{Drawable, Mesh, Shader, param, terrain_atlas_layers};
use rage_formats::shaders;
use serde_json::{Value, json};

use crate::memory::{Blob, Memory};
use crate::texture::{self, HEADER, Picture};

const MAGIC: &[u8; 4] = b"GM6M";
const VERSION: u32 = 1;

/// `Mesh.ArrayFormat` of Godot, and the version of its layout.
const NORMAL_AND_TANGENT: u64 = 1 << 1 | 1 << 2;
const COLOUR: u64 = 1 << 3;
const UV: u64 = 1 << 4;
const UV2: u64 = 1 << 5;
const ALWAYS: u64 = 1 | 1 << 12 | 1 << 35;

/// Writes a file under another name first: a reader never sees half of it.
pub fn publish(path: &Path, bytes: &[u8]) -> Result<()> {
    let temporary = path.with_extension(format!("{}-{:?}.tmp", std::process::id(), std::thread::current().id()).replace(['(', ')'], ""));
    crate::retry_sharing(|| fs::write(&temporary, bytes))?;
    if let Err(error) = crate::retry_sharing(|| fs::rename(&temporary, path)) {
        let _ = fs::remove_file(&temporary);
        // Another Mapper may have published the same file.
        if !path.is_file() {
            return Err(error.into());
        }
    }
    Ok(())
}

/// Where prepared files go: a folder that stays, or memory the editor takes them from.
#[derive(Clone)]
pub enum Place {
    Folder(PathBuf),
    Memory(Arc<Memory>),
}

impl Place {
    /// The size of a file that is there already.
    pub fn size(&self, name: &str) -> Option<u64> {
        match self {
            Place::Folder(folder) => folder.join(name).metadata().ok().filter(|meta| meta.is_file()).map(|meta| meta.len()),
            Place::Memory(memory) => memory.size(name),
        }
    }

    pub fn put(&self, name: &str, bytes: Vec<u8>) -> Result<()> {
        match self {
            Place::Folder(folder) => publish(&folder.join(name), &bytes),
            Place::Memory(memory) => { memory.put(name, bytes); Ok(()) }
        }
    }
}

/// A texture file and the bytes it takes on the graphics card.
#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub file: String,
    pub bytes: u64,
}

type Slot = Arc<OnceLock<Option<Entry>>>;

/// The textures prepared so far, each once however many models use it.
pub struct Textures {
    place: Place,
    game: PathBuf,
    side: u32,
    known: Mutex<HashMap<String, Slot>>,
}

impl Textures {
    pub fn new(game: &Path, place: Place, side: u32) -> Self {
        Self { place, game: game.to_owned(), side, known: Mutex::default() }
    }

    /// The list of the game's textures; reading it takes a moment the first time.
    pub fn catalog(&self) -> Arc<Catalog> {
        catalog(&self.game)
    }

    fn get(&self, name: &str) -> Option<Entry> {
        let slot = Arc::clone(self.known.lock().unwrap_or_else(|e| e.into_inner()).entry(name.to_owned()).or_default());
        slot.get_or_init(|| self.prepare(name)).clone()
    }

    /// Deletes texture files; whoever needs one again has it read anew.
    pub fn remove(&self, files: &[String]) {
        let gone: std::collections::HashSet<&str> = files.iter().map(String::as_str).collect();
        self.known.lock().unwrap_or_else(|e| e.into_inner())
            .retain(|_, slot| !matches!(slot.get(), Some(Some(entry)) if gone.contains(entry.file.as_str())));
        if let Place::Folder(folder) = &self.place {
            for file in files { let _ = fs::remove_file(folder.join(file)); }
        }
    }

    fn prepare(&self, name: &str) -> Option<Entry> {
        let file = format!("{}-{}.tex", name.to_ascii_lowercase(), self.side);
        if let Some(size) = self.place.size(&file).filter(|size| *size > HEADER as u64) {
            return Some(Entry { file, bytes: size - HEADER as u64 });
        }
        let picture = self.picture(name)?;
        let bytes = picture.data.len() as u64;
        self.place.put(&file, picture.file()).ok()?;
        Some(Entry { file, bytes })
    }

    /// A texture of the game, or four grounds in one picture.
    fn picture(&self, name: &str) -> Option<Picture> {
        let catalog = self.catalog();
        let read = |key: &str, side: u32| catalog.levels(u64::from_str_radix(key, 16).ok()?, side);
        match terrain_atlas_layers(name) {
            Some(keys) => {
                let [a, b, c, d] = keys.map(|key| read(key, self.side / 2));
                texture::atlas([&a?, &b?, &c?, &d?], self.side)
            }
            None => texture::complete(&read(name, self.side)?),
        }
    }

    /// A texture file for the editor, worked out again if it has left memory meanwhile.
    pub fn hand_over(&self, file: &str) -> Option<Blob> {
        let Place::Memory(memory) = &self.place else { return None };
        memory.get(file).or_else(|| {
            let name = file.strip_suffix(&format!("-{}.tex", self.side))?;
            Some(memory.put(file, self.picture(name)?.file()))
        })
    }
}

/// The textures a shader shows, by their place in the model's list.
struct Channels {
    base: Option<usize>,
    overlay: Option<usize>,
    terrain: Option<usize>,
    mask: Option<usize>,
    second_uv: bool,
}

struct Writer<'a> {
    textures: &'a Textures,
    files: Vec<Entry>,
    blob: Vec<u8>,
    materials: Vec<Value>,
}

impl Writer<'_> {
    fn texture(&mut self, name: Option<&str>) -> Option<usize> {
        let entry = self.textures.get(name?)?;
        Some(self.files.iter().position(|e| *e == entry).unwrap_or_else(|| {
            self.files.push(entry);
            self.files.len() - 1
        }))
    }

    fn channels(&mut self, shader: &Shader) -> Channels {
        let base = self.texture(shader.base_texture());
        let terrain = self.texture(shader.terrain());
        let overlay = shader.overlay_texture().filter(|name| Some(*name) != shader.base_texture());
        Channels {
            base,
            overlay: self.texture(overlay),
            terrain,
            mask: if terrain.is_some() { self.texture(shader.terrain_mask()) } else { None },
            second_uv: shader.sampler(param::LAYER_1_TEX).is_none(),
        }
    }

    /// The same choices as the glTF the editor used to import: see `write_mapper_scene`.
    fn material(&mut self, label: String, shader: &Shader, channels: &Channels, tint: [f32; 4]) -> usize {
        let decal = shaders::is_decal(shader.name_hash);
        let alpha = if decal { "blend" } else if shaders::alpha_is_not_opacity(shader.name_hash) { "opaque" } else { "mask" };
        let colour = channels.base.or(channels.overlay);
        let mut material = json!({"name": label, "tint": tint, "alpha": alpha, "base": colour});
        if let Some(atlas) = channels.terrain {
            material["layers"] = json!(atlas);
            material["lookup"] = json!(channels.mask);
            material["ground"] = json!(shader.terrain());
        } else if let Some(overlay) = channels.overlay.filter(|_| !decal) {
            material["layers"] = json!(overlay);
            material["uv2"] = json!(channels.second_uv);
            material["only"] = json!(channels.base.is_none());
        }
        self.materials.iter().position(|m| *m == material).unwrap_or_else(|| {
            self.materials.push(material);
            self.materials.len() - 1
        })
    }

    fn buffer(&mut self, bytes: &[u8]) -> [usize; 2] {
        self.blob.resize(self.blob.len().next_multiple_of(16), 0);
        let at = self.blob.len();
        self.blob.extend_from_slice(bytes);
        [at, bytes.len()]
    }

    fn surface(&mut self, mesh: &Mesh, material: Option<usize>, terrain: bool, uv2: bool) -> Value {
        let count = mesh.positions.len();
        let mut format = ALWAYS;
        let mut vertices = floats(&mesh.positions);
        if mesh.normals.len() == count {
            format |= NORMAL_AND_TANGENT;
            vertices.extend(mesh.normals.iter().flat_map(|n| packed_normal(*n)));
        }
        let first = Some(&mesh.uvs).filter(|uvs| uvs.len() == count);
        let second = Some(&mesh.uvs1).filter(|uvs| uvs.len() == count).or(first).filter(|_| uv2);
        let mut attributes = Vec::with_capacity(count * 20);
        for i in 0..count {
            if terrain {
                let weights = mesh.layer_weights.get(i).filter(|_| mesh.layer_weights.len() == count).unwrap_or(&[1.0, 0.0, 0.0, 0.0]);
                attributes.extend([weights[0], weights[1], weights[2], 1.0].map(|v| (finite(v) * 255.0).clamp(0.0, 255.0) as u8));
            }
            for uvs in [first, second].into_iter().flatten() {
                attributes.extend(uvs[i].iter().flat_map(|v| finite(*v).to_le_bytes()));
            }
        }
        format |= if terrain { COLOUR } else { 0 } | if first.is_some() { UV } else { 0 } | if second.is_some() { UV2 } else { 0 };
        // Godot's front faces turn the other way.
        let corners = mesh.indices.as_chunks::<3>().0.iter().flat_map(|[a, b, c]| [*a, *c, *b]);
        let indices: Vec<u8> = if count <= 1 << 16 {
            corners.flat_map(|i| (i as u16).to_le_bytes()).collect()
        } else {
            corners.flat_map(u32::to_le_bytes).collect()
        };
        let (lo, hi) = mesh.positions.iter().fold(([f32::MAX; 3], [f32::MIN; 3]), |(lo, hi), p| {
            (std::array::from_fn(|k| lo[k].min(finite(p[k]))), std::array::from_fn(|k| hi[k].max(finite(p[k]))))
        });
        json!({
            "material": material, "format": format, "vertices": count, "indices": mesh.indices.len() / 3 * 3,
            "vertex": self.buffer(&vertices), "attribute": self.buffer(&attributes), "index": self.buffer(&indices),
            "box": [lo[0], lo[1], lo[2], hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]],
        })
    }
}

/// A model without its textures' pixels.
pub struct Package {
    pub file: Vec<u8>,
    pub textures: Vec<Entry>,
}

/// A model for the editor; `None` when nothing of it is drawn.
pub fn encode(name: &str, drawables: &[(String, Drawable)], textures: &Textures) -> Option<Package> {
    let mut writer = Writer { textures, files: Vec::new(), blob: Vec::new(), materials: Vec::new() };
    let mut parts = Vec::new();
    for (part, drawable) in drawables {
        let shown = |shader: &Shader| shader.base_texture().is_some_and(|t| textures.get(t).is_some());
        let mut ready: HashMap<u16, (Channels, usize)> = HashMap::new();
        let mut surfaces = Vec::new();
        // Every triangle once more by its corners: what a collision shape is made from, without the rest of the file.
        let mut faces = Vec::new();
        for mesh in &drawable.meshes {
            if mesh.positions.is_empty() || mesh.indices.len() < 3 { continue; }
            let Some(shader) = drawable.shaders.get(usize::from(mesh.shader)) else {
                surfaces.push(writer.surface(mesh, None, false, false));
                add_faces(mesh, &mut faces);
                continue;
            };
            if shader.is_unseen() { continue; }
            let (channels, material) = ready.entry(mesh.shader).or_insert_with(|| {
                let channels = writer.channels(shader);
                // Shaders of one kind share their colour, which only shows when none of them has a picture.
                let textured = channels.base.is_some() || drawable.shaders.iter().any(|s| s.name_hash == shader.name_hash && shown(s));
                let tint = if textured { [1.0; 4] } else { shaders::color(shader.name_hash).unwrap_or(openrage_app::models::PLAIN) };
                let label = shader.base_texture().map_or_else(|| format!("{part}_shader_{}", mesh.shader), str::to_owned);
                let material = writer.material(label, shader, &channels, tint);
                (channels, material)
            });
            // An unresolved decal would cover the real surface.
            if channels.base.is_none() && channels.overlay.is_none() && shaders::is_decal(shader.name_hash) { continue; }
            let uv2 = shader.overlay_texture().is_some() && channels.second_uv;
            let (terrain, material) = (channels.terrain.is_some(), *material);
            surfaces.push(writer.surface(mesh, Some(material), terrain, uv2));
            add_faces(mesh, &mut faces);
        }
        if !surfaces.is_empty() { parts.push(json!({"name": part, "surfaces": surfaces, "faces": writer.buffer(&faces)})); }
    }
    if parts.is_empty() { return None; }
    let bytes = writer.blob.len() as u64 + writer.files.iter().map(|e| e.bytes).sum::<u64>();
    let mut file = header(&json!({
        "name": name, "bytes": bytes, "parts": parts, "materials": writer.materials,
        "textures": writer.files.iter().map(|e| &e.file).collect::<Vec<_>>(),
    }));
    file.extend(&writer.blob);
    Some(Package { file, textures: writer.files })
}

/// What a model file starts with, up to its buffers.
pub fn header(description: &Value) -> Vec<u8> {
    let mut json = description.to_string().into_bytes();
    json.resize(json.len().next_multiple_of(16), b' ');
    let mut file = Vec::with_capacity(16 + json.len());
    file.extend(MAGIC);
    [VERSION, json.len() as u32, 0].iter().for_each(|v| file.extend(v.to_le_bytes()));
    file.extend(json);
    file
}

/// The texture files a model file names.
pub fn textures_of(path: &Path) -> Vec<String> {
    let read = || -> Option<Vec<String>> {
        let mut file = fs::File::open(path).ok()?;
        let mut start = [0u8; 16];
        file.read_exact(&mut start).ok()?;
        let length = u32::from_le_bytes(start[8..12].try_into().ok()?);
        let mut json = Vec::new();
        file.take(u64::from(length).min(16 << 20)).read_to_end(&mut json).ok()?;
        serde_json::from_value(serde_json::from_slice::<Value>(&json).ok()?["textures"].take()).ok()
    };
    read().unwrap_or_default()
}

/// A terrain picture as the PNG the editor kept before: the same bytes, whose digest projects refer to.
pub fn ground_png(catalog: &Catalog, name: &str, side: u32) -> Option<Vec<u8>> {
    let picture = catalog.atlas(name, side)?;
    rage_formats::png(picture.width, picture.height, &picture.to_rgba()?).ok()
}

fn finite(v: f32) -> f32 {
    if v.is_finite() { v } else { 0.0 }
}

fn add_faces(mesh: &Mesh, out: &mut Vec<u8>) {
    for corner in mesh.indices.as_chunks::<3>().0.iter().flat_map(|[a, b, c]| [*a, *c, *b]) {
        let at = mesh.positions.get(corner as usize).copied().unwrap_or_default();
        out.extend(at.iter().flat_map(|v| finite(*v).to_le_bytes()));
    }
}

fn floats(data: &[[f32; 3]]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len() * 20);
    out.extend(data.iter().flatten().flat_map(|v| finite(*v).to_le_bytes()));
    out
}

fn unit(v: [f32; 3]) -> Option<[f32; 3]> {
    let length = v.iter().map(|c| c * c).sum::<f32>().sqrt();
    (length > 1e-6 && length.is_finite()).then(|| v.map(|c| c / length))
}

/// `Vector3.octahedron_encode` of Godot.
fn octahedron(v: [f32; 3]) -> [f32; 2] {
    let size = v[0].abs() + v[1].abs() + v[2].abs();
    let n = v.map(|c| c / size);
    let side = |c: f32| if c >= 0.0 { 1.0 } else { -1.0 };
    let flat = if n[2] >= 0.0 { [n[0], n[1]] } else { [(1.0 - n[1].abs()) * side(n[0]), (1.0 - n[0].abs()) * side(n[1])] };
    flat.map(|c| c * 0.5 + 0.5)
}

/// A normal, and the tangent Godot gives a surface that comes without.
fn packed_normal(normal: [f32; 3]) -> [u8; 8] {
    let n = unit(normal.map(finite)).unwrap_or([0.0, 0.0, 1.0]);
    let a = [n[2], -n[0], n[1]];
    let across = [a[1] * n[2] - a[2] * n[1], a[2] * n[0] - a[0] * n[2], a[0] * n[1] - a[1] * n[0]];
    let tangent = octahedron(unit(across).unwrap_or([1.0, 0.0, 0.0]));
    let bent = tangent[1].max(1.0 / 32767.0) * 0.5 + 0.5;
    let [x, y] = octahedron(n);
    let mut out = [0u8; 8];
    for (i, v) in [x, y, tangent[0], bent].into_iter().enumerate() {
        out[i * 2..i * 2 + 2].copy_from_slice(&((v * 65535.0).clamp(0.0, 65535.0) as u16).to_le_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normals_are_packed_like_godot_does() {
        // Read back from a surface Godot 4.3 made of these normals.
        for (normal, packed) in [
            ([0.0, 1.0, 0.0], "ff7fffff0000ffbf"), ([1.0, 0.0, 0.0], "ffffff7fff7fffbf"),
            ([0.0, 0.0, -1.0], "ffffffffff7f0080"), ([-0.6, 0.0, 0.8], "2449ff7f82a952a4"),
        ] {
            let found: String = packed_normal(normal).iter().map(|b| format!("{b:02x}")).collect();
            assert_eq!(found, packed, "{normal:?}");
        }
    }

    #[test]
    fn a_model_is_one_file_with_aligned_buffers() {
        let textures = Textures::new(Path::new("nowhere"), Place::Memory(Arc::new(Memory::new(1000))), 1024);
        let mesh = Mesh {
            positions: vec![[0.0, 0.0, 0.0], [2.0, 0.0, 0.0], [0.0, 3.0, 1.0]], normals: vec![[0.0, 0.0, 1.0]; 3],
            uvs: vec![[0.5, 0.25]; 3], indices: vec![0, 1, 2], ..Mesh::default()
        };
        let drawable = Drawable { meshes: vec![mesh], shaders: vec![Shader { name_hash: 7, textures: vec![], samplers: vec![] }], ..Drawable::default() };
        let file = encode("essai", &[("essai".into(), drawable)], &textures).unwrap().file;
        let length = u32::from_le_bytes(file[8..12].try_into().unwrap()) as usize;
        let head: Value = serde_json::from_slice(&file[16..16 + length]).unwrap();
        let surface = &head["parts"][0]["surfaces"][0];
        assert_eq!((surface["format"].as_u64(), &surface["box"]), (Some(34_359_742_487), &json!([0.0, 0.0, 0.0, 2.0, 3.0, 1.0])));
        let index = surface["index"][0].as_u64().unwrap() as usize;
        assert_eq!((index % 16, &file[16 + length + index..][..6]), (0, &[0u8, 0, 2, 0, 1, 0][..]), "faces turned around");
        assert_eq!(surface["vertex"][1], json!(3 * 20));
        assert_eq!(head["parts"][0]["faces"][1], json!(36));
    }
}
