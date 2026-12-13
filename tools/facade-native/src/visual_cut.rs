use std::collections::BTreeMap;
use std::io::Write;

use super::*;
use or_io::gta6::headerless::{Drawable, Geometry, GeometryReplaced};

#[derive(Clone, Copy)]
struct Corner {
    position: Point,
    weights: [f32; 3],
}

impl Corner {
    fn between(self, to: Self, t: f32, axis: usize, plane: f32) -> Self {
        let lerp = |a: Point, b: Point| std::array::from_fn(|i| a[i] + t * (b[i] - a[i]));
        let mut position = lerp(self.position, to.position);
        position[axis] = plane;
        Self {
            position,
            weights: lerp(self.weights, to.weights),
        }
    }

    fn edge(self, source: [u32; 3]) -> Option<[u32; 2]> {
        let opposite = self.weights.iter().position(|&w| w.abs() < 1e-6)?;
        let mut edge = [source[(opposite + 1) % 3], source[(opposite + 2) % 3]];
        edge.sort_unstable();
        Some(edge)
    }
}

fn split_polygon(
    polygon: &[Corner],
    axis: usize,
    plane: f32,
    sign: f32,
) -> (Vec<Corner>, Vec<Corner>) {
    let mut inward = Vec::new();
    let mut outward = Vec::new();
    for (a, b) in polygon
        .iter()
        .copied()
        .zip(polygon.iter().copied().cycle().skip(1))
    {
        let a_dist = (a.position[axis] - plane) * sign;
        let b_dist = (b.position[axis] - plane) * sign;
        if a_dist >= 0.0 {
            inward.push(a);
        }
        if a_dist <= 0.0 {
            outward.push(a);
        }
        if (a_dist < 0.0 && b_dist > 0.0) || (a_dist > 0.0 && b_dist < 0.0) {
            let shared = a.between(b, a_dist / (a_dist - b_dist), axis, plane);
            inward.push(shared);
            outward.push(shared);
        }
    }
    (inward, outward)
}

fn area(triangle: Triangle) -> f32 {
    let normal = cross(sub(triangle[1], triangle[0]), sub(triangle[2], triangle[0]));
    dot(normal, normal).sqrt() * 0.5
}

fn triangulate(polygon: &[Corner]) -> impl Iterator<Item = [Corner; 3]> + '_ {
    polygon
        .get(1..)
        .into_iter()
        .flat_map(|rim| rim.windows(2))
        .filter_map(|edge| {
            let face = [polygon[0], edge[0], edge[1]];
            (area(face.map(|p| p.position)) > 1e-8).then_some(face)
        })
}

fn corners(face: Triangle) -> Vec<Corner> {
    face.iter()
        .enumerate()
        .map(|(i, &position)| Corner {
            position,
            weights: std::array::from_fn(|k| u8::from(k == i) as f32),
        })
        .collect()
}

/// Keeps convex pieces until all cuts have run, with interpolation tied to the source face.
fn subtract_polygon(
    face: &[Corner],
    opening: Opening,
    order: [usize; 3],
) -> Option<Vec<Vec<Corner>>> {
    if (0..3).any(|axis| {
        face.iter()
            .all(|p| p.position[axis] <= opening.low[axis] + EPSILON)
            || face
                .iter()
                .all(|p| p.position[axis] >= opening.high[axis] - EPSILON)
    }) {
        return None;
    }
    let mut inward = face.to_vec();
    let mut keep = Vec::new();
    for axis in order {
        for (plane, sign) in [(opening.low[axis], 1.0), (opening.high[axis], -1.0)] {
            let (remaining, outside) = split_polygon(&inward, axis, plane, sign);
            if triangulate(&remaining).next().is_none() {
                return None;
            }
            if triangulate(&outside).next().is_some() {
                keep.push(outside);
            }
            inward = remaining;
        }
    }
    Some(keep)
}

fn subtract_volume(face: &[Corner], cut: CutVolume, order: [usize; 3]) -> Option<Vec<Vec<Corner>>> {
    if !cut.is_oriented() {
        return subtract_polygon(face, cut.bounds, order);
    }
    let local: Vec<_> = face
        .iter()
        .map(|corner| Corner {
            position: cut.local(corner.position),
            weights: corner.weights,
        })
        .collect();
    let mut pieces = subtract_polygon(&local, cut.bounds, [cut.depth, 1 - cut.depth, 2])?;
    for corner in pieces.iter_mut().flatten() {
        corner.position = cut.model(corner.position);
    }
    Some(pieces)
}

#[cfg(test)]
fn subtract(face: Triangle, opening: Opening) -> Option<Vec<[Corner; 3]>> {
    Some(
        subtract_polygon(&corners(face), opening, [0, 1, 2])?
            .iter()
            .flat_map(|piece| triangulate(piece))
            .collect(),
    )
}

fn blend<const N: usize>(values: &[[f32; N]], source: [u32; 3], weights: [f32; 3]) -> [f32; N] {
    std::array::from_fn(|axis| {
        (0..3)
            .map(|i| values[source[i] as usize][axis] * weights[i])
            .sum()
    })
}

fn direction(value: Point) -> Point {
    let squared = dot(value, value);
    if squared <= 1e-12 {
        value
    } else {
        value.map(|component| component / squared.sqrt())
    }
}

fn tangent(values: &[[f32; 4]], source: [u32; 3], weights: [f32; 3]) -> [f32; 4] {
    let [x, y, z, sign] = blend(values, source, weights);
    let [x, y, z] = direction([x, y, z]);
    [x, y, z, if sign < 0.0 { -1.0 } else { 1.0 }]
}

fn substitute<T: Copy>(values: &mut Vec<T>, first: usize, slots: &[(u32, u32)]) {
    if values.is_empty() {
        return;
    }
    for (offset, &(slot, _)) in slots.iter().enumerate() {
        values[slot as usize] = values[first + offset];
    }
    values.drain(first..first + slots.len());
}

fn reuse_duplicate_slots(mesh: &Geometry, edit: &mut GeometryEdit) -> usize {
    let first = mesh.vertex_count as usize;
    let added = edit.positions.len() - first;
    if added == 0 {
        return 0;
    }
    let mut keys = BTreeMap::new();
    let mut used = vec![false; first];
    for &index in edit.triangles.iter().flatten() {
        if let Some(slot) = used.get_mut(index as usize) {
            *slot = true;
        }
    }
    let mut duplicates: Vec<_> = used
        .iter()
        .enumerate()
        .filter_map(|(i, &in_use)| (!in_use).then_some((i as u32, i as u32)))
        .collect();
    for i in 0..first {
        if !used[i] {
            continue;
        }
        // Compare the stored channel bytes, including UVs, colors and the tangent frame.
        let packed: Vec<u8> = mesh
            .channels
            .iter()
            .flat_map(|channel| {
                let size = usize::from(channel.size);
                let offset = channel.offset as usize + size * i;
                mesh.vertex_data[offset..offset + size].iter().copied()
            })
            .collect();
        match keys.entry(packed) {
            std::collections::btree_map::Entry::Vacant(slot) => {
                slot.insert(i as u32);
            }
            std::collections::btree_map::Entry::Occupied(slot) => {
                duplicates.push((i as u32, *slot.get()))
            }
        }
    }
    if duplicates.len() < added {
        println!(
            "{} emplacements disponibles pour {added} sommets supplémentaires",
            duplicates.len()
        );
    }
    duplicates.truncate(added);
    if duplicates.is_empty() {
        return 0;
    }
    let mut redirects: Vec<_> = (0..first as u32).collect();
    for &(slot, canonical) in &duplicates {
        redirects[slot as usize] = canonical;
    }
    for index in edit.triangles.iter_mut().flatten() {
        let at = *index as usize;
        *index = if at < first {
            redirects[at]
        } else if at - first < duplicates.len() {
            duplicates[at - first].0
        } else {
            (at - duplicates.len()) as u32
        };
    }
    substitute(&mut edit.positions, first, &duplicates);
    substitute(&mut edit.normals, first, &duplicates);
    substitute(&mut edit.tangents, first, &duplicates);
    for (_, vertices) in &mut edit.uvs {
        substitute(vertices, first, &duplicates);
    }
    for (_, vertices) in &mut edit.colours {
        substitute(vertices, first, &duplicates);
    }
    for (_, vertices) in &mut edit.uv_tangents {
        substitute(vertices, first, &duplicates);
    }
    duplicates.len()
}

fn cut_mesh(
    mesh: &Geometry,
    openings: &[CutVolume],
    hits: &mut [usize],
) -> Result<Option<(GeometryEdit, usize)>> {
    let positions = mesh.positions.as_ref().map_err(|why| why.to_string())?;
    let mut triangles = Vec::with_capacity(mesh.triangles.len());
    let mut points = Vec::<([u32; 3], Corner)>::new();
    let mut edge_points = BTreeMap::<[u32; 2], Vec<usize>>::new();
    let mut changed = 0;
    let order = if openings.len() == 1 {
        [0, 1, 2]
    } else {
        [0, 2, 1]
    };
    for &source in &mesh.triangles {
        let face = source.map(|i| positions[i as usize]);
        let mut pieces = vec![corners(face)];
        let mut altered = false;
        for (&opening, hit_count) in openings.iter().zip(hits.iter_mut()) {
            let mut retained = Vec::new();
            let mut touched = false;
            for polygon in pieces {
                if let Some(outside) = subtract_volume(&polygon, opening, order) {
                    retained.extend(outside);
                    touched = true;
                } else {
                    retained.push(polygon);
                }
            }
            pieces = retained;
            if touched {
                *hit_count += 1;
                altered = true;
            }
        }
        if !altered {
            triangles.push(source);
            continue;
        }
        changed += 1;
        let first = points.len();
        for face in pieces.iter().flat_map(|piece| triangulate(piece)) {
            let mut indices = [0; 3];
            for (index, point) in face.into_iter().enumerate() {
                if let Some(at) = point.weights.iter().position(|&w| w >= 1.0 - 1e-7) {
                    indices[index] = source[at];
                } else {
                    let same = |p: &Corner| {
                        let delta = sub(p.position, point.position);
                        dot(delta, delta) < 1e-12
                    };
                    let edge = point.edge(source);
                    let existing = points[first..]
                        .iter()
                        .position(|(_, p)| same(p))
                        .map(|at| first + at)
                        .or_else(|| {
                            edge.and_then(|key| edge_points.get(&key))
                                .and_then(|points_on_edge| {
                                    points_on_edge
                                        .iter()
                                        .copied()
                                        .find(|&at| same(&points[at].1))
                                })
                        });
                    let at = if let Some(existing) = existing {
                        existing
                    } else {
                        let at = points.len();
                        points.push((source, point));
                        if let Some(key) = edge {
                            edge_points.entry(key).or_default().push(at);
                        }
                        at
                    };
                    indices[index] = (positions.len() + at) as u32;
                }
            }
            if indices[0] != indices[1] && indices[0] != indices[2] && indices[1] != indices[2] {
                triangles.push(indices);
            }
        }
    }
    if changed == 0 {
        return Ok(None);
    }
    if triangles.is_empty() {
        return Err("La découpe consommerait une géométrie complète".into());
    }
    let vertex = &mesh.vertices;
    if !points.is_empty()
        && (!vertex.reference.is_empty()
            || !vertex.skipped.is_empty()
            || !vertex.weights.is_empty()
            || !vertex.joints.is_empty())
    {
        return Err(format!(
            "Canaux de sommets non pris en charge pour la subdivision : {:?}",
            vertex.skipped
        )
        .into());
    }
    let mut edit = GeometryEdit {
        positions: positions.clone(),
        normals: vertex.normals.clone(),
        tangents: vertex.tangents.clone(),
        uvs: vertex.uvs.clone(),
        colours: vertex.colours.clone(),
        uv_tangents: vertex.uv_tangents.clone(),
        triangles,
        ..GeometryEdit::default()
    };
    for (source, point) in points {
        edit.positions.push(point.position);
        if !vertex.normals.is_empty() {
            edit.normals
                .push(direction(blend(&vertex.normals, source, point.weights)));
        }
        if !vertex.tangents.is_empty() {
            edit.tangents
                .push(tangent(&vertex.tangents, source, point.weights));
        }
        for ((_, out), (_, original)) in edit.uvs.iter_mut().zip(&vertex.uvs) {
            out.push(blend(original, source, point.weights));
        }
        for ((_, out), (_, original)) in edit.colours.iter_mut().zip(&vertex.colours) {
            out.push(blend(original, source, point.weights));
        }
        for ((_, out), (_, original)) in edit.uv_tangents.iter_mut().zip(&vertex.uv_tangents) {
            out.push(tangent(original, source, point.weights));
        }
    }
    Ok(Some((edit, changed)))
}

fn density(positions: &[Point], triangles: &[[u32; 3]], uv: &[[f32; 2]]) -> f64 {
    let mut spatial = 0.0;
    let mut texture = 0.0;
    for &triangle in triangles {
        spatial += f64::from(area(triangle.map(|i| positions[i as usize]))) * 2.0;
        let [a, b, c] = triangle.map(|i| uv[i as usize].map(f64::from));
        texture += ((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])).abs();
    }
    if texture > 0.0 {
        spatial / texture
    } else {
        0.0
    }
}

/// A local cut interpolates the original UVs. Where the donor's texture density metadata
/// cannot be derived by the writer, retain it if it covers the new mesh at the same detail
/// level. A smaller area-to-UV ratio can reuse the existing finer texture levels.
fn verify_retained_streaming(
    bytes: &[u8],
    place: usize,
    mesh: &Geometry,
    edit: &GeometryEdit,
) -> Result<()> {
    let read = |at: usize, len: usize| bytes.get(at..at + len).ok_or("Table de streaming tronquée");
    let pointer = |at| -> Result<usize> {
        let value = u64::from_le_bytes(read(at, 8)?.try_into()?);
        Ok(value
            .checked_sub(0x5000_0000)
            .filter(|v| *v < bytes.len() as u64)
            .ok_or("Pointeur de streaming invalide")? as usize)
    };
    let float3 = |at| -> Result<Point> {
        let mut p = [0.0; 3];
        for (i, value) in p.iter_mut().enumerate() {
            *value = f32::from_le_bytes(read(at + i * 4, 4)?.try_into()?);
        }
        Ok(p)
    };
    let positions = mesh.positions.as_ref().map_err(|why| why.to_string())?;
    for ((channel, before), (_, after)) in mesh.vertices.uvs.iter().zip(&edit.uvs) {
        let was = density(positions, &mesh.triangles, before);
        let now = density(&edit.positions, &edit.triangles, after);
        if now > was * 1.05 {
            return Err(format!("Les textures du canal {channel} demandent un niveau de détail supérieur après la coupe ({was:.5} → {now:.5})").into());
        }
    }
    let table = pointer(0xb0)?;
    let entry = pointer(table + 48)? + 4 * place;
    let first = u16::from_le_bytes(read(entry, 2)?.try_into()?) as usize;
    let end = u16::from_le_bytes(read(entry + 2, 2)?.try_into()?) as usize;
    if first >= end {
        return Err("Enveloppe de streaming d’origine absente".into());
    }
    let records = pointer(table + 64)?;
    let new_points: Vec<_> = edit
        .positions
        .iter()
        .enumerate()
        .filter_map(|(i, point)| (positions.get(i) != Some(point)).then_some(point))
        .collect();
    let mut covered = vec![false; new_points.len()];
    for index in first..end {
        let at = records + 0x50 * index;
        let min = float3(at)?;
        let max = float3(at + 0x10)?;
        let axes = [float3(at + 0x20)?, float3(at + 0x30)?, float3(at + 0x40)?];
        for (covered, point) in covered.iter_mut().zip(&new_points) {
            *covered |=
                (0..3).all(|a| (min[a] - 0.002..=max[a] + 0.002).contains(&dot(**point, axes[a])));
        }
    }
    if !covered.iter().all(|v| *v) {
        return Err("Un sommet créé sort des enveloppes de streaming existantes".into());
    }
    Ok(())
}

fn write_subdivision(
    sections: &mut Rpf9Sections,
    drawable: &Drawable,
    at: GeometryAt,
    mesh: &Geometry,
    edit: &GeometryEdit,
) -> Result<GeometryReplaced> {
    let result = replace_geometry(sections, Rpf9Role::Drawable, None, at, edit);
    let Err(error) = &result else {
        return Ok(result?);
    };
    if !error
        .to_string()
        .contains("a row 0 word as read stands within 5 % of no power")
    {
        return Ok(result?);
    }
    let prior_levels: usize = drawable.levels[..at.level]
        .iter()
        .flatten()
        .flatten()
        .map(|m| m.geometries.len())
        .sum();
    let models = drawable.levels[at.level].as_ref().ok_or("LOD absent")?;
    let place = prior_levels
        + models[..at.model]
            .iter()
            .map(|m| m.geometries.len())
            .sum::<usize>()
        + at.geometry;
    verify_retained_streaming(&sections.virtual_section, place, mesh, edit)?;
    let mut scratch = sections.clone();
    let table_pointer: [u8; 8] = scratch.virtual_section[0xb0..0xb8].try_into()?;
    // The encoder can write geometry with no texture table. Keep the donor table
    // intact in the resource, rather than inventing the missing density formula.
    scratch.virtual_section[0xb0..0xb8].fill(0);
    let result = replace_geometry(&mut scratch, Rpf9Role::Drawable, None, at, edit)?;
    scratch.virtual_section[0xb0..0xb8].copy_from_slice(&table_pointer);
    *sections = scratch;
    println!("Table de streaming conservée pour {at:?} après contrôle UV et enveloppes");
    Ok(result)
}

pub(super) fn write_copy(
    input: &Path,
    virtual_len: usize,
    output: &Path,
    opening: Opening,
) -> Result<()> {
    let source = read_model(input, virtual_len)?;
    let edit = carve_batch(&source, &[opening])?;
    write_sections(output, &edit)
}

pub(super) fn carve_batch(source: &Rpf9Sections, openings: &[Opening]) -> Result<Rpf9Sections> {
    let volumes = openings
        .iter()
        .map(|&cut| CutVolume::aligned(cut, 0))
        .collect::<Vec<_>>();
    carve_volumes(source, &volumes)
}

pub(super) fn carve_volumes(source: &Rpf9Sections, openings: &[CutVolume]) -> Result<Rpf9Sections> {
    let drawable = read_drawable(&source.virtual_section, Some(&source.physical))?;
    let mut edit = source.clone();
    let mut cuts = Vec::new();
    let mut hits = vec![0; openings.len()];
    for (level, models) in drawable.levels.iter().enumerate() {
        let Some(models) = models else { continue };
        for (model, item) in models.iter().enumerate() {
            for (geometry, mesh) in item.geometries.iter().enumerate() {
                let mesh = mesh.as_ref().map_err(|why| why.to_string())?;
                let Some((mut patch, changed)) = cut_mesh(mesh, openings, &mut hits)
                    .map_err(|e| format!("LOD {level}/{model}/{geometry} : {e}"))?
                else {
                    continue;
                };
                let at = GeometryAt {
                    level,
                    model,
                    geometry,
                };
                let reused = reuse_duplicate_slots(mesh, &mut patch);
                let written = write_subdivision(&mut edit, &drawable, at, mesh, &patch)
                    .map_err(|e| format!("LOD {level}/{model}/{geometry} : {e}"))?;
                println!("LOD {level}/{model}/{geometry} : {changed} triangles traités, {reused} sommets recyclés, {} → {} sommets, {} → {} triangles, +{} octets physiques", mesh.vertex_count, patch.positions.len(), mesh.triangles.len(), patch.triangles.len(), written.written.physical_grown);
                cuts.push(at);
            }
        }
    }
    if let Some(index) = hits.iter().position(|&count| count == 0) {
        return Err(format!(
            "Ouverture {} : aucun triangle touché ou volume déjà découpé",
            index + 1
        )
        .into());
    }
    let reread = read_drawable(&edit.virtual_section, Some(&edit.physical))?;
    for at in cuts {
        let mesh = reread.levels[at.level]
            .as_ref()
            .ok_or("LOD absent après écriture")?[at.model]
            .geometries[at.geometry]
            .as_ref()
            .map_err(|e| e.to_string())?;
        let positions = mesh.positions.as_ref().map_err(|why| why.to_string())?;
        // The native position stream is quantized. Ignore its sub-millimetre edge drift.
        for opening in openings {
            let inner = Opening {
                low: opening.bounds.low.map(|v| v + 0.001),
                high: opening.bounds.high.map(|v| v - 0.001),
            };
            if mesh.triangles.iter().any(|ids| {
                subtract_polygon(
                    &corners(ids.map(|i| opening.local(positions[i as usize]))),
                    inner,
                    [0, 1, 2],
                )
                .is_some()
            }) {
                return Err(
                    format!("Triangle obstruant une ouverture après relecture de {at:?}").into(),
                );
            }
        }
    }
    println!(
        "Maillage relu : virtuel {} → {}, physique {} → {} octets",
        source.virtual_section.len(),
        edit.virtual_section.len(),
        source.physical.len(),
        edit.physical.len()
    );
    Ok(edit)
}

fn select_vertices<T: Copy>(values: &[T], indices: &[usize]) -> Vec<T> {
    if values.is_empty() {
        return Vec::new();
    }
    indices.iter().map(|&i| values[i]).collect()
}

fn select_channels<T: Copy>(channels: &[(u8, Vec<T>)], indices: &[usize]) -> Vec<(u8, Vec<T>)> {
    channels
        .iter()
        .map(|(channel, values)| (*channel, select_vertices(values, indices)))
        .collect()
}

fn restore_donor_attributes(
    candidate: &mut Rpf9Sections,
    original: &Geometry,
    written: &Geometry,
    mapping: &[u32],
) -> Result<()> {
    if original.channels.len() != written.channels.len()
        || original
            .channels
            .iter()
            .zip(&written.channels)
            .any(|(a, b)| a.index != b.index || a.size != b.size || a.code != b.code)
    {
        return Err("Déclaration de sommets modifiée pendant la récupération".into());
    }
    let offset = resource_pack::vertex_payload(candidate, &written.vertex_data)?;
    for (a, b) in original
        .channels
        .iter()
        .zip(&written.channels)
        .filter(|(a, _)| a.index != 0)
    {
        let size = usize::from(a.size);
        for (old, &new) in mapping.iter().enumerate() {
            let first = a.offset as usize + size * old;
            let last = offset + b.offset as usize + size * new as usize;
            let from = original
                .vertex_data
                .get(first..first + size)
                .ok_or("Sommet d’origine tronqué")?;
            let to = candidate
                .physical
                .get_mut(last..last + size)
                .ok_or("Nouveau sommet tronqué")?;
            to.copy_from_slice(from);
        }
    }
    Ok(())
}

/// Reclaim buffer space from an unchanged mesh by coalescing byte-identical vertices.
/// Every triangle keeps its original three attribute tuples, materials and winding.
pub(super) fn reclaim_vertices(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    free: impl Fn(&Rpf9Sections) -> Result<Rpf9Sections>,
) -> Result<Rpf9Sections> {
    let before = read_drawable(&original.virtual_section, Some(&original.physical))?;
    let after = read_drawable(&edited.virtual_section, Some(&edited.physical))?;
    let mut donors = Vec::new();
    for (level, models) in before.levels.iter().enumerate() {
        let Some(models) = models else {
            continue;
        };
        for (model, item) in models.iter().enumerate() {
            for (geometry, mesh) in item.geometries.iter().enumerate() {
                let Ok(mesh) = mesh else {
                    continue;
                };
                let Ok(output) =
                    &after.levels[level].as_ref().ok_or("LOD absent")?[model].geometries[geometry]
                else {
                    continue;
                };
                if mesh.vertex_data != output.vertex_data || mesh.index_data != output.index_data {
                    continue;
                }
                let v = &mesh.vertices;
                let Ok(positions) = &mesh.positions else {
                    continue;
                };
                if !v.reference.is_empty()
                    || !v.skipped.is_empty()
                    || !v.weights.is_empty()
                    || !v.joints.is_empty()
                {
                    continue;
                }
                let mut keys = BTreeMap::<Vec<u8>, u32>::new();
                let mut indices = Vec::new();
                let mut map = Vec::new();
                for i in 0..positions.len() {
                    let tuple: Vec<_> = mesh
                        .channels
                        .iter()
                        .flat_map(|channel| {
                            let size = usize::from(channel.size);
                            let at = channel.offset as usize + size * i;
                            mesh.vertex_data[at..at + size].iter().copied()
                        })
                        .collect();
                    let index = keys.entry(tuple).or_insert_with(|| {
                        indices.push(i);
                        (indices.len() - 1) as u32
                    });
                    map.push(*index);
                }
                if positions.len() - indices.len() < 4 {
                    continue;
                }
                let at = GeometryAt {
                    level,
                    model,
                    geometry,
                };
                let edit = GeometryEdit {
                    positions: select_vertices(positions, &indices),
                    normals: select_vertices(&v.normals, &indices),
                    tangents: select_vertices(&v.tangents, &indices),
                    uvs: select_channels(&v.uvs, &indices),
                    colours: select_channels(&v.colours, &indices),
                    uv_tangents: select_channels(&v.uv_tangents, &indices),
                    triangles: mesh
                        .triangles
                        .iter()
                        .map(|t| t.map(|i| map[i as usize]))
                        .collect(),
                    ..GeometryEdit::default()
                };
                donors.push((positions.len() - indices.len(), at, mesh, edit, map));
            }
        }
    }
    donors.sort_by_key(|(saved, ..)| std::cmp::Reverse(*saved));
    let mut work = edited.clone();
    for (saved, at, mesh, edit, mapping) in donors.into_iter().take(12) {
        let mut candidate = work.clone();
        if write_subdivision(&mut candidate, &before, at, mesh, &edit).is_err() {
            continue;
        }
        let decoded = read_drawable(&candidate.virtual_section, Some(&candidate.physical))?;
        let Some(models) = &decoded.levels[at.level] else {
            continue;
        };
        let Ok(mesh_out) = &models[at.model].geometries[at.geometry] else {
            continue;
        };
        // The native writer can round a reindexed tangent when encoding it. Keep the
        // original stored attributes verbatim where the vertex tuple was identical.
        if restore_donor_attributes(&mut candidate, mesh, mesh_out, &mapping).is_err() {
            continue;
        }
        let decoded = read_drawable(&candidate.virtual_section, Some(&candidate.physical))?;
        let Ok(mesh_out) = &decoded.levels[at.level].as_ref().ok_or("LOD absent")?[at.model]
            .geometries[at.geometry]
        else {
            continue;
        };
        let (Ok(before), Ok(after)) = (&mesh.positions, &mesh_out.positions) else {
            continue;
        };
        let same_attributes = mesh.channels.len() == mesh_out.channels.len()
            && mesh.channels.iter().zip(&mesh_out.channels).all(|(a, b)| {
                a.index == b.index
                    && a.size == b.size
                    && a.code == b.code
                    && (a.index == 0
                        || mapping.iter().enumerate().all(|(old, &new)| {
                            let size = usize::from(a.size);
                            let first = a.offset as usize + size * old;
                            let last = b.offset as usize + size * new as usize;
                            mesh.vertex_data.get(first..first + size)
                                == mesh_out.vertex_data.get(last..last + size)
                        }))
            });
        if !same_attributes
            || after.len() != edit.positions.len()
            || mesh_out.triangles != edit.triangles
            || before.iter().zip(&mapping).any(|(p, &i)| {
                let delta = sub(*p, after[i as usize]);
                dot(delta, delta) > 0.000001
            })
        {
            continue;
        }
        work = candidate;
        println!("{} sommets strictement dupliqués retirés de {at:?}", saved);
        if let Ok(packed) = free(&work) {
            return Ok(packed);
        }
    }
    free(&work)
}

/// Fits the specific Tequesta drawable after `slice-visual` reuses duplicate vertices.
/// Its rewritten index buffer is 32 bytes larger. Within the first GPU block, there
/// are 248 bytes of confirmed padding after the subsequent buffers.
pub(super) fn compact_tequesta(original: &Path, rebuilt: &Path, output: &Path) -> Result<()> {
    let source = read_model(original, 172528)?;
    let edit = read_model(rebuilt, 172528)?;
    let result = pack_tequesta(&source, &edit)?;
    write_sections(output, &result)
}

pub(super) fn pack_tequesta(source: &Rpf9Sections, edit: &Rpf9Sections) -> Result<Rpf9Sections> {
    if edit.physical.len() == source.physical.len()
        && edit.virtual_section.len() == source.virtual_section.len()
    {
        return Ok(edit.clone());
    }
    let data_start = 0x1a8e40;
    let data_end = 0x1abaa0;
    let occupied_end = 0x1bb508;
    let page_gap_end = 0x1bb600;
    let buffer = 0x21e20;
    let physical_at = |bytes: &[u8], at: usize| -> Result<usize> {
        let word = u64::from_le_bytes(
            bytes
                .get(at..at + 8)
                .ok_or("Pointeur GPU tronqué")?
                .try_into()?,
        );
        Ok(word
            .checked_sub(0x6000_0000)
            .filter(|v| *v < 0x1000_0000)
            .ok_or("Pointeur GPU invalide")? as usize)
    };
    let byte_length = |bytes: &[u8]| -> Result<usize> {
        let words = u32::from_le_bytes(bytes[buffer + 8..buffer + 12].try_into()?) as usize;
        let stride = u16::from_le_bytes(bytes[buffer + 12..buffer + 14].try_into()?) as usize;
        Ok(words * stride)
    };
    if source.physical.len() != 1865808
        || edit.physical.len() <= source.physical.len()
        || physical_at(&source.virtual_section, buffer + 0x18)? != data_start
        || byte_length(&source.virtual_section)? != data_end - data_start
        || source.physical[occupied_end..page_gap_end]
            .iter()
            .any(|b| *b != 0)
        || edit.physical[data_start..data_end].iter().any(|b| *b != 0)
        || source.physical[data_end..page_gap_end] != edit.physical[data_end..page_gap_end]
    {
        return Err("Disposition différente de la ressource GPU mesurée à Tequesta".into());
    }
    let appended_at = physical_at(&edit.virtual_section, buffer + 0x18)?;
    let len = byte_length(&edit.virtual_section)?;
    let extra = len
        .checked_sub(data_end - data_start)
        .ok_or("Le tampon réécrit est déjà plus petit")?;
    if extra == 0
        || !extra.is_multiple_of(16)
        || occupied_end + extra > page_gap_end
        || appended_at < source.physical.len()
    {
        return Err("Le tampon d’indices ne tient pas dans la marge réservée de Tequesta".into());
    }
    let new_indices = edit
        .physical
        .get(appended_at..appended_at + len)
        .ok_or("Tampon d’indices réécrit tronqué")?;
    let mut virtual_bytes = edit.virtual_section.clone();
    let mut gpu_bytes = edit.physical[..source.physical.len()].to_vec();
    gpu_bytes.copy_within(data_end..occupied_end, data_end + extra);
    gpu_bytes[data_start..data_start + len].copy_from_slice(new_indices);
    let mut moved = 0;
    for (index, word) in virtual_bytes.chunks_exact_mut(8).enumerate() {
        let field = 8 * index;
        let pointer = u64::from_le_bytes(word.try_into()?);
        if pointer >> 28 != 6 {
            continue;
        }
        let offset = (pointer & 0x0fff_ffff) as usize;
        let destination = if field == buffer + 0x18 {
            data_start
        } else if (data_end..occupied_end).contains(&offset) {
            moved += 1;
            offset + extra
        } else if (data_start..data_end).contains(&offset) {
            return Err("Autre objet pointant dans les anciens indices".into());
        } else {
            continue;
        };
        word.copy_from_slice(&(0x6000_0000u64 + destination as u64).to_le_bytes());
    }
    if moved == 0 {
        return Err("Aucun tampon adjacent n’a été relocalisé".into());
    }
    let expected = read_drawable(&edit.virtual_section, Some(&edit.physical))?;
    let checked = read_drawable(&virtual_bytes, Some(&gpu_bytes))?;
    for (expected, checked) in expected.levels.iter().zip(&checked.levels) {
        if expected.as_ref().map(Vec::len) != checked.as_ref().map(Vec::len) {
            return Err("Nombre de modèles différent après compactage".into());
        }
        for (expected, checked) in expected.iter().flatten().zip(checked.iter().flatten()) {
            if expected.geometries.len() != checked.geometries.len() {
                return Err("Nombre de géométries différent après compactage".into());
            }
            for (expected, checked) in expected.geometries.iter().zip(&checked.geometries) {
                let expected = expected.as_ref().map_err(|why| why.to_string())?;
                let checked = checked.as_ref().map_err(|why| why.to_string())?;
                if expected.vertex_data != checked.vertex_data
                    || expected.index_data != checked.index_data
                    || expected.shader != checked.shader
                {
                    return Err("Les tampons ou les matériaux diffèrent après compactage".into());
                }
            }
        }
    }
    println!("Maillage compact : {} octets, {extra} octets ajoutés aux indices dans la réserve, {moved} pointeurs de tampons déplacés", virtual_bytes.len() + gpu_bytes.len());
    Ok(Rpf9Sections {
        form: edit.form,
        virtual_section: virtual_bytes,
        physical: gpu_bytes,
    })
}

fn write_sections(output: &Path, sections: &Rpf9Sections) -> Result<()> {
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(output)?;
    file.write_all(&sections.virtual_section)?;
    file.write_all(&sections.physical)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_preserves_wall_area_minus_rectangular_opening() -> Result<()> {
        let opening = Opening::new([-0.5, -0.5, 0.0], [0.5, 0.5, 2.0])?;
        let a = [-2.0, 0.0, 0.0];
        let b = [2.0, 0.0, 0.0];
        let c = [2.0, 0.0, 3.0];
        let d = [-2.0, 0.0, 3.0];
        let result: Vec<_> = [[a, b, c], [a, c, d]]
            .into_iter()
            .flat_map(|face| subtract(face, opening).unwrap())
            .map(|face| face.map(|p| p.position))
            .collect();
        assert!((result.iter().copied().map(area).sum::<f32>() - 10.0).abs() < 1e-5);
        assert!(!result
            .iter()
            .any(|&tri| segment_hit([0.0, -1.0, 1.0], [0.0, 1.0, 1.0], tri).is_some()));
        assert!(result
            .iter()
            .any(|&tri| segment_hit([1.0, -1.0, 1.0], [1.0, 1.0, 1.0], tri).is_some()));
        Ok(())
    }
}
