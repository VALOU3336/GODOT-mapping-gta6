//! Embedded, deterministic single-child RSC8 terrain bound. The first 512
//! faces are the walking surface at every LOD. Grass is visual only.
use super::{Point, Result};
use or_io::gta6::headerless::{ChildBound, Drawable};
use std::collections::BTreeMap;

pub const MARKER: &[u8] = b"TERRAIN_GRID_16_V1";
const PAINT: &[u8] = b"TERRAIN_GRID_16_V2 ";
// Dry beachfront on Xbox 1.0.2.1, n01_e05_9. Do not copy underwater flags.
const BEACH: u64 = 0x1084;
pub fn materials(data: &[u8]) -> Result<Vec<u8>> {
    let rows = data
        .strip_prefix(PAINT)
        .ok_or("En-tête de terrain incorrect")?;
    if rows.len() != F || !rows.iter().all(|v| matches!(v, b'0' | b'1')) {
        return Err("Il faut un matériau autorisé par triangle".into());
    }
    Ok(rows.iter().map(|v| v - b'0').collect())
}
const BASE: u64 = 0x5000_0000;
const SIDE: usize = 17;
const V: usize = SIDE * SIDE;
const F: usize = 16 * 16 * 2;
const NODES: usize = F / 2 - 1;
type Face = [usize; 3];

fn faces() -> [Face; F] {
    std::array::from_fn(|i| {
        let a = i / 32 * SIDE + i / 2 % 16;
        if i % 2 == 0 {
            [a, a + 1, a + SIDE]
        } else {
            [a + 1, a + SIDE + 1, a + SIDE]
        }
    })
}

fn floor(draw: &Drawable) -> Result<[Point; V]> {
    let mut points = [[0.; 3]; V];
    for level in 0..3 {
        let mut meshes = draw.levels[level]
            .iter()
            .flatten()
            .flat_map(|m| &m.geometries);
        let mesh = meshes
            .next()
            .ok_or("LOD de terrain absent")?
            .as_ref()
            .map_err(|e| e.to_string())?;
        let pos = mesh.positions.as_ref().map_err(|e| e.to_string())?;
        if meshes.next().is_some()
            || mesh.triangles.len() < F
            || (level == 2 && mesh.triangles.len() != F)
        {
            return Err("Structure de sol incorrecte".into());
        }
        let mut seen = [None; V];
        for (face, ids) in faces().iter().zip(&mesh.triangles) {
            for (&i, &id) in face.iter().zip(ids) {
                let p = *pos.get(id as usize).ok_or("Sommet manquant")?;
                let x = (i % SIDE) as f32 * 0.25;
                let y = (i / SIDE) as f32 * 0.25;
                if !p.iter().all(|v| v.is_finite())
                    || (p[0] - x).abs() > 0.001
                    || (p[1] - y).abs() > 0.001
                    || p[2].abs() > 128.
                    || seen[i].is_some_and(|s| s != id)
                    || (level != 0 && (points[i][2] - p[2]).abs() > 0.001)
                {
                    return Err(
                        format!("LOD {level}, sommet {i} hors grille ({x}, {y}) : {p:?}").into(),
                    );
                }
                seen[i] = Some(id);
                if level == 0 {
                    points[i] = [x, y, p[2]];
                }
            }
        }
    }
    Ok(points)
}

fn put<const N: usize>(b: &mut [u8], at: usize, data: [u8; N]) {
    b[at..at + N].copy_from_slice(&data);
}
fn vec3(b: &mut [u8], at: usize, p: Point) {
    for (i, v) in p.into_iter().enumerate() {
        put(b, at + i * 4, v.to_le_bytes());
    }
}
fn dot(a: Point, b: Point) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}
fn sub(a: Point, b: Point) -> Point {
    std::array::from_fn(|i| a[i] - b[i])
}
fn normal(p: &[Point], [a, c, d]: Face) -> Point {
    let u = sub(p[c], p[a]);
    let v = sub(p[d], p[a]);
    let n = [
        u[1] * v[2] - u[2] * v[1],
        u[2] * v[0] - u[0] * v[2],
        u[0] * v[1] - u[1] * v[0],
    ];
    n.map(|x| x / dot(n, n).sqrt())
}

fn primitives(b: &mut [u8], p: &[Point], tris: &[Face]) {
    let mut edges = BTreeMap::new();
    for (i, t) in tris.iter().enumerate() {
        for k in 0..3 {
            edges.insert((t[k], t[(k + 1) % 3]), (i, t[(k + 2) % 3]));
        }
    }
    for (i, &t) in tris.iter().enumerate() {
        let n = normal(p, t);
        for k in 0..3 {
            let at = i * 16;
            let (mut angle, mut adjacent) = (255, u16::MAX);
            if let Some(&(j, other)) = edges.get(&(t[(k + 1) % 3], t[k])) {
                adjacent = j as u16;
                angle = if dot(n, sub(p[other], p[t[0]])) < -1e-6 {
                    (dot(n, normal(p, tris[j])).clamp(-1., 1.).acos() * 255. / std::f32::consts::PI)
                        .clamp(1., 254.) as u8
                } else {
                    0
                };
            }
            b[at + k] = angle;
            put(b, at + 4 + k * 2, (t[k] as u16).to_le_bytes());
            put(b, at + 10 + k * 2, adjacent.to_le_bytes());
        }
    }
}

// Depth-first tree with four consecutive triangles per leaf. Internal
// nodes carry the skip count including the node itself.
fn tree(b: &mut [u8], q: &[[i16; 3]], tris: &[Face], first: usize) {
    let mut lo = [i16::MAX; 3];
    let mut hi = [i16::MIN; 3];
    for &v in tris.iter().flatten() {
        for a in 0..3 {
            lo[a] = lo[a].min(q[v][a].saturating_sub(2));
            hi[a] = hi[a].max(q[v][a].saturating_add(2));
        }
    }
    for (i, v) in lo.into_iter().chain(hi).enumerate() {
        put(b, 2 * i, v.to_le_bytes());
    }
    if tris.len() == 4 {
        put(b, 12, (first as u16).to_le_bytes());
        put(b, 14, 4u16.to_le_bytes());
    } else {
        let half = tris.len() / 2;
        put(b, 12, ((half - 1) as u16).to_le_bytes());
        tree(&mut b[16..], q, &tris[..half], first);
        tree(&mut b[half / 2 * 16..], q, &tris[half..], first + half);
    }
}

fn encode(p: &[Point; V], offset: usize) -> Vec<u8> {
    const TABLE: usize = 0xb0;
    const MATRIX: usize = 0xc0;
    const FLAGS: usize = 0x100;
    const G: usize = 0x110;
    const BVH: usize = G + 0x150;
    const TREE: usize = BVH + 0x70;
    const TRIS: usize = TREE + NODES * 16;
    const VERTS: usize = TRIS + F * 16;
    const MAT: usize = (VERTS + V * 6).next_multiple_of(16);
    const IDS: usize = MAT + 16;
    let mut b = vec![0; IDS + F];
    let pointer = |target: usize| (BASE + (offset + target) as u64).to_le_bytes();
    let zmin = p.iter().map(|v| v[2]).fold(f32::INFINITY, f32::min);
    let zmax = p.iter().map(|v| v[2]).fold(f32::NEG_INFINITY, f32::max);
    let center = [2., 2., (zmin + zmax) * 0.5];
    let scale = [
        1. / 16000.,
        1. / 16000.,
        ((zmax - zmin) * 0.5 + 0.01) / 32767.,
    ];
    let radius = scale.map(|x| x * 32767.);
    let lo = sub(center, radius);
    let hi = sub(center, radius.map(|x| -x));
    for (at, kind) in [(0, 0x106u32), (G, 0x4105)] {
        put(&mut b, at + 0x10, kind.to_le_bytes());
        put(&mut b, at + 0x14, dot(radius, radius).sqrt().to_le_bytes());
        vec3(&mut b, at + 0x20, hi);
        put(&mut b, at + 0x2c, 0.005f32.to_le_bytes());
        vec3(&mut b, at + 0x30, lo);
        b[at + 0x3c] = 1;
        vec3(&mut b, at + 0x40, center);
        vec3(&mut b, at + 0x50, center);
        for i in 0..4 {
            put(&mut b, at + 0x60 + i * 4, 1f32.to_le_bytes());
        }
    }
    for (at, target) in [
        (0x70, TABLE),
        (TABLE, G),
        (0x78, MATRIX),
        (0x80, MATRIX),
        (0x88, FLAGS),
        (G + 0x88, TRIS),
        (G + 0xb0, VERTS),
        (G + 0xf0, MAT),
        (G + 0x118, IDS),
        (G + 0x130, BVH),
        (BVH + 0x50, TREE),
    ] {
        put(&mut b, at, pointer(target));
    }
    for i in 0..4 {
        put(&mut b, MATRIX + 20 * i, 1f32.to_le_bytes());
    }
    put(&mut b, FLAGS, 0x3eu64.to_le_bytes());
    put(&mut b, FLAGS + 8, 0x0020_07f3_3e40u64.to_le_bytes());
    put(&mut b, 0x98, [1, 0, 1, 0, 5, 0, 0, 0]);
    put(&mut b, G + 0x84, (V as u16).to_le_bytes());
    vec3(&mut b, G + 0x90, scale);
    put(&mut b, G + 0x9c, (0.005f32 / 65534.).to_le_bytes());
    vec3(&mut b, G + 0xa0, center);
    put(&mut b, G + 0xac, 0.0025f32.to_le_bytes());
    put(&mut b, G + 0xd0, (V as u32).to_le_bytes());
    put(&mut b, G + 0xd4, (F as u32).to_le_bytes());
    b[G + 0xda] = 1;
    b[G + 0x120] = 1;
    vec3(&mut b, BVH, lo);
    b[BVH + 12] = 1;
    vec3(&mut b, BVH + 16, hi);
    put(&mut b, BVH + 28, 0.005f32.to_le_bytes());
    vec3(&mut b, BVH + 32, center);
    vec3(&mut b, BVH + 48, scale.map(|s| 1. / s));
    put(&mut b, BVH + 60, (65534f32 / 0.005).to_le_bytes());
    vec3(&mut b, BVH + 64, scale);
    for at in [0x58, 0x5c] {
        put(&mut b, BVH + at, (NODES as u32).to_le_bytes());
    }
    let q = p.map(|v| std::array::from_fn(|a| ((v[a] - center[a]) / scale[a]).round() as i16));
    for (i, v) in q.iter().flatten().enumerate() {
        put(&mut b, VERTS + 2 * i, v.to_le_bytes());
    }
    let tris = faces();
    primitives(&mut b[TRIS..], p, &tris);
    tree(&mut b[TREE..TRIS], &q, &tris, 0);
    b
}

fn paint(slab: &mut [u8], ids: &[u8]) -> Result<()> {
    if ids.is_empty() {
        return Ok(());
    }
    if ids.len() != F || ids.iter().any(|id| *id > 1) {
        return Err("Indices physiques du terrain invalides".into());
    }
    let at = slab.len() - F;
    slab[0x110 + 0x120] = 2;
    put(slab, at - 8, BEACH.to_le_bytes());
    slab[at..].copy_from_slice(ids);
    Ok(())
}

pub fn install(data: &mut Vec<u8>, draw: &Drawable, ids: &[u8]) -> Result<()> {
    let start = data.len().next_multiple_of(16);
    let mut slab = encode(&floor(draw)?, start);
    paint(&mut slab, ids)?;
    data.resize(start, 0);
    data.extend(slab);
    put(data, 0xc8, (BASE + start as u64).to_le_bytes());
    Ok(())
}

pub fn verify(data: &[u8], draw: &Drawable) -> Result<()> {
    let ptr = u64::from_le_bytes(data.get(0xc8..0xd0).ok_or("Pointeur absent")?.try_into()?);
    let start = ptr
        .checked_sub(BASE)
        .filter(|x| x % 16 == 0 && *x < data.len() as u64)
        .ok_or("Collision absente")? as usize;
    let mut expected = encode(&floor(draw)?, start);
    let bound = draw.bound.as_ref().ok_or("Sol sans collision")?;
    if draw.name.starts_with("mapper_t3_") {
        let Some(Ok(ChildBound::Geometry(g))) =
            bound.children.first().and_then(|c| c.bound.as_ref())
        else {
            return Err("Maillage de collision absent".into());
        };
        if g.material_ids != [0, BEACH] || g.primitive_materials.len() != F {
            return Err("Palette de collision incompatible".into());
        }
        paint(&mut expected, &g.primitive_materials)?;
    }
    if data[start..].get(..expected.len()) != Some(expected.as_slice())
        || bound.children.len() != 1
        || !matches!(bound.children[0].bound, Some(Ok(ChildBound::Geometry(_))))
    {
        return Err(format!(
            "Collision de terrain non conforme : {:?}",
            bound
                .children
                .first()
                .and_then(|c| c.bound.as_ref()?.as_ref().err())
        )
        .into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_dry_sand_and_default_are_accepted() {
        let mut marker = PAINT.to_vec();
        marker.extend_from_slice(&[b'1'; F]);
        let mut buf = encode(&[[0.; 3]; V], 0);
        paint(&mut buf, &materials(&marker).unwrap()).unwrap();
        assert_eq!(&buf[buf.len() - F..], &[1; F]);
        assert_eq!(&buf[buf.len() - F - 8..buf.len() - F], &BEACH.to_le_bytes());
        marker[PAINT.len()] = b'2';
        assert!(materials(&marker).is_err());
        assert!(materials(&marker[..marker.len() - 1]).is_err());
        assert!(paint(&mut buf, &[2; F]).is_err());
    }

    fn word(b: &[u8], at: usize) -> usize {
        u16::from_le_bytes(b[at..at + 2].try_into().unwrap()) as usize
    }

    #[test]
    fn adjacency_and_open_edges() {
        let mut bytes = vec![0; F * 16];
        let grid = std::array::from_fn::<_, V, _>(|i| [(i % SIDE) as f32, (i / SIDE) as f32, 0.]);
        let tris = faces();
        primitives(&mut bytes, &grid, &tris);
        let mut open = 0;
        for i in 0..F {
            for k in 0..3 {
                let neighbour = word(&bytes, i * 16 + 10 + k * 2);
                if neighbour == u16::MAX as usize {
                    open += 1;
                    assert_eq!(bytes[i * 16 + k], 255);
                } else {
                    assert_eq!(bytes[i * 16 + k], 0);
                    assert!((0..3).any(|j| word(&bytes, neighbour * 16 + 10 + j * 2) == i));
                }
            }
        }
        assert_eq!(open, 64);
    }

    #[test]
    fn bvh_visits_each_face_once() {
        let mut bytes = vec![0; NODES * 16];
        tree(&mut bytes, &[[0; 3]; V], &faces(), 0);
        let mut next = 0;
        for (i, node) in bytes.chunks_exact(16).enumerate() {
            let n = word(node, 12);
            if word(node, 14) == 0 {
                assert!(n >= 3 && i + n <= NODES && (n + 1).is_power_of_two());
            } else {
                assert_eq!(n, next);
                next += word(node, 14);
            }
        }
        assert_eq!(next, F);
    }
}
