//! The faces of a model that stand in a plot, made flat in place: each names one vertex three times,
//! so the model keeps its buffers, its counts and its size.
use std::collections::BTreeMap;
use std::ops::Range;

use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::headerless::{read_dictionary, read_drawable, Drawable, Entry, Geometry};

use super::shape::{placed, Bounds, Pose, Solid, Stance, Volume, P3};
use super::Result;

/// How far beside the bounds of a kept original its far version may be drawn.
const COARSE: f64 = 0.25;

/// One model of a file with the pose it is placed at.
#[derive(Debug, Clone)]
pub(super) struct Target {
    /// The code of the model in its dictionary; `None` where the file is the model.
    pub entry: Option<u32>,
    pub pose: Pose,
    /// The bounds of the originals that stay and that the model shows from afar.
    pub spared: Vec<Bounds>,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub(super) struct Cut {
    /// The name the model states of itself.
    pub name: String,
    /// Faces made flat.
    pub faces: usize,
    /// Faces that cross the edge of a plot, left as they were.
    pub straddling: usize,
}

fn word(v: &[u8], at: usize) -> Result<u64> {
    (v.get(at..at + 8))
        .and_then(|b| b.try_into().ok())
        .map(u64::from_le_bytes)
        .ok_or_else(|| "Modèle tronqué".into())
}

fn half(v: &[u8], at: usize) -> Result<usize> {
    let b = v.get(at..at + 2).ok_or("Modèle tronqué")?;
    Ok(usize::from(u16::from_le_bytes([b[0], b[1]])))
}

/// The offset a pointer at `at` gives in the section `lead` names: 5 the virtual one, 6 the physical.
fn follow(v: &[u8], at: usize, lead: u64) -> Result<usize> {
    let to = word(v, at)?;
    if to >> 28 != lead {
        return Err("Pointeur de modèle inconnu".into());
    }
    Ok((to & 0x0fff_ffff) as usize)
}

/// Where the root of a target's drawable lies.
fn root(v: &[u8], entry: Option<u32>) -> Result<usize> {
    let Some(code) = entry else { return Ok(0) };
    let codes = follow(v, 0x20, 5)?;
    let entries = follow(v, 0x30, 5)?;
    for i in 0..half(v, 0x28)? {
        if v.get(codes + 4 * i..codes + 4 * i + 4) == Some(&code.to_le_bytes()) {
            return follow(v, entries + 8 * i, 5);
        }
    }
    Err("Modèle absent de son dictionnaire".into())
}

/// The index data of each geometry in the physical section, in the reader's order.
fn index_buffers(v: &[u8], root: usize) -> Result<Vec<Range<usize>>> {
    let mut found = Vec::new();
    for level in 0..4 {
        if word(v, root + 0x50 + 8 * level)? == 0 {
            continue;
        }
        let level = follow(v, root + 0x50 + 8 * level, 5)?;
        for model in 0..half(v, level + 8)? {
            let model = follow(v, follow(v, level, 5)? + 8 * model, 5)?;
            for geometry in 0..half(v, model + 0x36)? {
                let geometry = follow(v, follow(v, model + 8, 5)? + 8 * geometry, 5)?;
                let buffer = follow(v, follow(v, geometry + 0x40, 5)?, 5)?;
                let at = follow(v, buffer + 0x18, 6)?;
                let (stride, count) = (half(v, buffer + 0x0C)?, word(v, buffer + 8)? as u32);
                found.push(at..at + stride * count as usize);
            }
        }
    }
    Ok(found)
}

fn models<T>(
    body: &Rpf9Sections,
    entry: Option<u32>,
    read: impl FnOnce(&Drawable) -> Result<T>,
) -> Result<T> {
    let (v, p) = (&body.virtual_section[..], Some(&body.physical[..]));
    let Some(code) = entry else {
        return read(&read_drawable(v, p)?);
    };
    match read_dictionary(v, p)?
        .entries
        .into_iter()
        .find(|(c, _)| *c == code)
    {
        Some((_, Ok(Entry::Drawable(drawable)))) => read(&drawable),
        Some((_, Err(why))) => Err(why.into()),
        _ => Err("Modèle absent de son dictionnaire".into()),
    }
}

fn geometries(drawable: &Drawable) -> Result<Vec<&Geometry>> {
    (drawable.levels.iter().flatten().flatten())
        .flat_map(|model| &model.geometries)
        .map(|g| g.as_ref().map_err(|why| why.to_string().into()))
        .collect()
}

/// How many faces of a model `base` holds flat that `original` does not.
pub(super) fn flat_since(
    original: &Rpf9Sections,
    base: &Rpf9Sections,
    entry: Option<u32>,
) -> Result<usize> {
    models(original, entry, |whole| {
        models(base, entry, |now| {
            let flat = |t: &[u32; 3]| t[0] == t[1] && t[1] == t[2];
            let pairs = geometries(whole)?.into_iter().zip(geometries(now)?);
            Ok(pairs
                .flat_map(|(a, b)| a.triangles.iter().zip(&b.triangles))
                .filter(|(a, b)| !flat(a) && flat(b))
                .count())
        })
    })
}

/// The first corner of a packed triangle, given to its three corners.
fn flattened(packed: u32) -> u32 {
    let corner = packed & 0x7f;
    (packed & !0x1f_ffff) | corner | corner << 7 | corner << 14
}

/// The vertices of a geometry. Once faces are flat, a file no longer reaches the box its reader
/// checks the vertices with: those of the game's file stand for them where they are the same.
fn vertices<'a>(now: &'a Geometry, old: Option<&'a Geometry>) -> Result<&'a [[f32; 3]]> {
    let same = old.filter(|old| old.vertex_data == now.vertex_data);
    match (&now.positions, same.map(|old| &old.positions)) {
        (Ok(points), _) | (Err(_), Some(Ok(points))) => Ok(points),
        (Err(why), _) => Err(format!("sommets illisibles : {why}").into()),
    }
}

/// Cuts the faces of `targets` that stand in one of `plots` out of `base`, an edit of `original`.
pub(super) fn cut(
    original: &Rpf9Sections,
    base: &Rpf9Sections,
    targets: &[Target],
    plots: &[Volume],
) -> Result<(Rpf9Sections, Vec<Cut>)> {
    let mut body = base.clone();
    let mut cuts = Vec::new();
    let mut buffers = BTreeMap::<usize, Range<usize>>::new();
    for target in targets {
        let v = &base.virtual_section[..];
        let places = index_buffers(v, root(v, target.entry)?)?;
        let mut cut = Cut::default();
        let mut wanted = Vec::new();
        // The land itself is never cut, whatever name its archetype goes by.
        let land = models(original, target.entry, |whole| {
            cut.name = whole.name.split('.').next().unwrap_or_default().to_owned();
            Ok(super::ground::land(&cut.name))
        })?;
        if land {
            cuts.push(cut);
            continue;
        }
        models(original, target.entry, |whole| {
            models(base, target.entry, |now| {
                let (whole, now) = (geometries(whole)?, geometries(now)?);
                if now.len() != places.len() {
                    return Err("Les faces ne sont pas à la place attendue".into());
                }
                for (k, (new, place)) in now.iter().zip(&places).enumerate() {
                    if base.physical.get(place.clone()) != Some(&new.index_data[..]) {
                        return Err("Les faces ne sont pas à la place attendue".into());
                    }
                    let points = vertices(new, whole.get(k).copied())?;
                    buffers.insert(place.start, place.clone());
                    let data = body
                        .physical
                        .get_mut(place.clone())
                        .ok_or("Modèle tronqué")?;
                    let world: Vec<_> = points.iter().map(|p| placed(&target.pose, *p)).collect();
                    let spared = &target.spared[..];
                    wanted.push(flatten(
                        &world,
                        &new.triangles,
                        data,
                        plots,
                        spared,
                        &mut cut,
                    )?);
                }
                Ok(())
            })
        })?;
        models(&body, target.entry, |after| {
            let after = geometries(after)?;
            let same = after.len() == wanted.len()
                && after
                    .iter()
                    .zip(&wanted)
                    .all(|(g, faces)| g.triangles == *faces);
            match same {
                true => Ok(()),
                false => Err("Les faces relues diffèrent de celles attendues".into()),
            }
        })?;
        cuts.push(cut);
    }
    // Nothing outside the index buffers of the targets was written.
    let mut end = 0;
    for range in buffers
        .values()
        .chain([&(base.physical.len()..base.physical.len())])
    {
        if end < range.start && body.physical[end..range.start] != base.physical[end..range.start] {
            return Err("Un octet étranger aux faces a changé".into());
        }
        end = end.max(range.end);
    }
    Ok((body, cuts))
}

/// Flattens the faces of one geometry in its index data, `world` being its vertices as placed; the
/// triangles it then holds.
fn flatten(
    world: &[P3],
    triangles: &[[u32; 3]],
    data: &mut [u8],
    plots: &[Volume],
    spared: &[Bounds],
    cut: &mut Cut,
) -> Result<Vec<[u32; 3]>> {
    // A header of three words whose first counts the meshlets, four words a meshlet, the triangles.
    let meshlets = data.get(..2).ok_or("Modèle tronqué")?;
    let first = 12 + 16 * usize::from(u16::from_le_bytes([meshlets[0], meshlets[1]]));
    let mut faces = triangles.to_vec();
    for (i, face) in faces.iter_mut().enumerate() {
        if face[0] == face[1] && face[1] == face[2] {
            continue;
        }
        let corners = face.map(|k| world[k as usize]);
        match Solid::triangle(corners).stance(plots) {
            Stance::Outside => {}
            _ if (spared.iter()).any(|b| corners.iter().all(|p| b.holds(*p, COARSE))) => {}
            Stance::Crossing => cut.straddling += 1,
            Stance::Inside => {
                let at = first + 4 * i;
                let slot = data.get_mut(at..at + 4).ok_or("Modèle tronqué")?;
                let packed = u32::from_le_bytes([slot[0], slot[1], slot[2], slot[3]]);
                slot.copy_from_slice(&flattened(packed).to_le_bytes());
                *face = [face[0]; 3];
                cut.faces += 1;
            }
        }
    }
    Ok(faces)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flat_face_keeps_its_meshlet_and_its_first_corner() {
        let packed = 0xABC0_0000 | 5 | 9 << 7 | 100 << 14;
        let flat = flattened(packed);
        assert_eq!(flat >> 21, packed >> 21);
        assert_eq!([flat & 0x7f, flat >> 7 & 0x7f, flat >> 14 & 0x7f], [5; 3]);
    }

    #[test]
    fn only_whole_faces_above_the_ground_of_the_plot_are_cut() {
        // Four faces over one meshlet: inside, across the edge, on the ground, beside.
        let world = [
            [0.0, 0.0, 1.0],
            [1.0, 0.0, 1.0],
            [0.0, 1.0, 2.0], // inside
            [9.0, 0.0, 1.0], // outside
            [0.0, 0.0, 0.0],
            [1.0, 0.0, 0.1],
            [0.0, 1.0, 0.0], // ground
            [9.0, 9.0, 1.0],
            [8.0, 9.0, 1.0],
        ];
        let triangles: [[u32; 3]; 4] = [[0, 1, 2], [0, 1, 3], [4, 5, 6], [3, 7, 8]];
        let mut data = vec![1, 0, 0, 0x80];
        data.resize(12 + 16, 0);
        for t in &triangles {
            data.extend((t[0] | t[1] << 7 | t[2] << 14).to_le_bytes());
        }
        let before = data.clone();
        let plot = Volume::new("a", [0.0, 0.0, 0.0, 10.0, 0.0, 3.0, 3.0]);
        let mut cut = Cut::default();
        // What stands within the bounds of an original that stays is left to it.
        let around = Bounds {
            centre: [0.5, 0.5, 1.5],
            half: [[0.5, 0.0, 0.0], [0.0, 0.5, 0.0], [0.0, 0.0, 0.5]],
        };
        let plots = std::slice::from_ref(&plot);
        let same = flatten(&world, &triangles, &mut data, plots, &[around], &mut cut).unwrap();
        assert_eq!((&same[..], cut.faces, &data), (&triangles[..], 0, &before));
        let mut cut = Cut::default();
        let left = flatten(&world, &triangles, &mut data, plots, &[], &mut cut).unwrap();
        assert_eq!(left, [[0, 0, 0], [0, 1, 3], [4, 5, 6], [3, 7, 8]]);
        assert_eq!(
            cut,
            Cut {
                faces: 1,
                straddling: 1,
                ..Cut::default()
            }
        );
        assert_eq!(data[28..32], [0; 4]);
        assert_eq!((&data[..28], &data[32..]), (&before[..28], &before[32..]));
        // Once flat, a face is not counted again.
        let mut again = Cut::default();
        flatten(&world, &left, &mut data, plots, &[], &mut again).unwrap();
        assert_eq!(again.faces, 0);
    }

    #[test]
    fn a_file_already_cut_takes_the_vertices_of_the_game_only_where_they_are_its_own() {
        let geometry = |positions, data: u8| Geometry {
            shader: 0,
            vertex_count: 1,
            channels: Vec::new(),
            triangles: Vec::new(),
            positions,
            vertices: Default::default(),
            vertex_data: vec![data],
            index_data: Vec::new(),
        };
        let unread = || read_drawable(&[], None).map(|_| Vec::new());
        let game = geometry(Ok(vec![[1.0; 3]]), 7);
        assert_eq!(
            vertices(&geometry(unread(), 7), Some(&game)).unwrap(),
            [[1.0; 3]]
        );
        assert_eq!(
            vertices(&geometry(Ok(vec![[2.0; 3]]), 8), Some(&game)).unwrap(),
            [[2.0; 3]]
        );
        assert!(vertices(&geometry(unread(), 8), Some(&game)).is_err());
        assert!(vertices(&geometry(unread(), 7), None).is_err());
    }
}
