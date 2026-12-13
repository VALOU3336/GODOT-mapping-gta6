//! Reuse typed allocations without moving page boundaries or touching signed rows.
use super::*;
use std::ops::Range;

const VIRTUAL: u64 = 0x5000_0000;
const PHYSICAL: u64 = 0x6000_0000;

fn field<const N: usize>(data: &[u8], at: usize) -> Result<[u8; N]> {
    Ok(data
        .get(at..at + N)
        .ok_or("En-tête de ressource tronqué")?
        .try_into()?)
}

fn ptr(data: &[u8], at: usize, tag: u64) -> Result<usize> {
    u64::from_le_bytes(field(data, at)?)
        .checked_sub(tag)
        .filter(|v| *v < 0x1000_0000)
        .map(|v| v as usize)
        .ok_or_else(|| format!("Pointeur inattendu à {at:#x}").into())
}

pub(super) fn exclude_drawable_from_ray_tracing(data: &mut [u8]) -> Result<usize> {
    use or_io::gta6::headerless::trace_words;

    const RAY_TRACING: u8 = 0x20;
    let read = |bytes: &[u8]| -> Result<_> {
        trace_words(Rpf9Role::Drawable, bytes)
            .into_iter()
            .next()
            .ok_or("Descripteur de drawable absent")?
            .map_err(Into::into)
    };
    let before = read(data)?;
    let mut masks = std::collections::BTreeSet::new();
    for (index, models) in before.levels.iter().enumerate() {
        let Some(models) = models.as_ref().filter(|models| !models.is_empty()) else {
            continue;
        };
        let level = ptr(data, 0x50 + 8 * index, VIRTUAL)?;
        let list = ptr(data, level, VIRTUAL)?;
        for (index, model) in models.iter().enumerate() {
            let mask = ptr(data, list + index * 8, VIRTUAL)? + 0x34;
            if data.get(mask) != Some(&model.render_mask) {
                return Err("Indicateur de rendu introuvable".into());
            }
            if model.render_mask & RAY_TRACING != 0 {
                masks.insert(mask);
            }
        }
    }
    for &mask in &masks {
        data[mask] &= !RAY_TRACING;
    }
    let after = read(data)?;
    for (before, after) in before.levels.iter().zip(&after.levels) {
        if let (Some(before), Some(after)) = (before, after) {
            if !before.iter().zip(after).all(|(a, b)| a.render_mask & !RAY_TRACING == b.render_mask) {
                return Err("Indicateurs de rendu incohérents après relecture".into());
            }
        }
    }
    Ok(masks.len())
}

fn count(data: &[u8], at: usize) -> Result<usize> {
    Ok(u32::from_le_bytes(field(data, at)?) as usize)
}

fn set_ptr(data: &mut [u8], at: usize, tag: u64, destination: usize) {
    data[at..at + 8].copy_from_slice(&(tag + destination as u64).to_le_bytes());
}

fn set_count(data: &mut [u8], at: usize, value: usize) {
    data[at..at + 4].copy_from_slice(&(value as u32).to_le_bytes());
}

fn targets(data: &[u8], tag: u64) -> impl Iterator<Item = (usize, usize)> + '_ {
    data.chunks_exact(8)
        .enumerate()
        .filter_map(move |(word, value)| {
            let value = u64::from_le_bytes(value.try_into().unwrap());
            (value >> 28 == tag >> 28).then(|| (word * 8, (value - tag) as usize))
        })
}

fn buffer_len(data: &[u8], at: usize) -> Result<usize> {
    let start = at.checked_sub(16).ok_or("En-tête GPU absent")?;
    let words = count(data, start)?;
    let stride = u16::from_le_bytes(field(data, start + 4)?) as usize;
    let kind = u16::from_le_bytes(field(data, start + 6)?);
    let flags = count(data, start + 8)?;
    if !matches!(
        (flags, kind),
        (0x1601, 9) | (0x1380 | 0x980 | 0x982, 8) | (0x1600, 4)
    ) || words == 0
        || stride == 0
    {
        return Err(format!("Allocation GPU inconnue à {at:#x}").into());
    }
    words
        .checked_mul(stride)
        .ok_or_else(|| "Taille GPU hors limites".into())
}

pub(super) fn vertex_payload(sections: &Rpf9Sections, bytes: &[u8]) -> Result<usize> {
    let mut matches = targets(&sections.virtual_section, PHYSICAL).filter_map(|(field, at)| {
        let flags = count(&sections.virtual_section, field.checked_sub(8)?).ok()?;
        (flags == 0x1601
            && buffer_len(&sections.virtual_section, field).ok() == Some(bytes.len())
            && sections.physical.get(at..at + bytes.len()) == Some(bytes))
        .then_some(at)
    });
    let offset = matches.next().ok_or("Tampon de sommets non retrouvé")?;
    if matches.next().is_some() {
        return Err("Tampon de sommets partagé".into());
    }
    Ok(offset)
}

fn verify_drawable(expected: &Rpf9Sections, actual: &Rpf9Sections) -> Result<()> {
    let a = read_drawable(&expected.virtual_section, Some(&expected.physical))?;
    let b = read_drawable(&actual.virtual_section, Some(&actual.physical))?;
    if a.shaders != b.shaders {
        return Err("Matériaux différents après compactage".into());
    }
    for (a, b) in a.levels.iter().zip(&b.levels) {
        if a.as_ref().map(Vec::len) != b.as_ref().map(Vec::len) {
            return Err("LOD différent après compactage".into());
        }
        for (a, b) in a.iter().flatten().zip(b.iter().flatten()) {
            if a.geometries.len() != b.geometries.len() {
                return Err("Géométries différentes après compactage".into());
            }
            for (a, b) in a.geometries.iter().zip(&b.geometries) {
                let a = a.as_ref().map_err(|why| why.to_string())?;
                let b = b.as_ref().map_err(|why| why.to_string())?;
                if a.vertex_data != b.vertex_data
                    || a.index_data != b.index_data
                    || a.shader != b.shader
                {
                    return Err("Tampon différent après compactage".into());
                }
            }
        }
    }
    Ok(())
}

#[derive(Clone, Copy)]
struct GpuBuffer {
    field: usize,
    source: usize,
    size: usize,
}

struct GpuWindow {
    span: Range<usize>,
    used: usize,
    buffers: Vec<GpuBuffer>,
}

fn redistribute_gpu_buffers(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    allocations: &[(usize, usize, usize)],
    tail_slack: usize,
) -> Result<Rpf9Sections> {
    let limit = original.physical.len();
    let head = limit / 0x10000 * 0x10000;
    let mut windows = Vec::<GpuWindow>::new();
    for (i, &(start, field, old_size)) in allocations.iter().enumerate() {
        let page_end = if start < head { head } else { limit };
        let old_end = start + old_size;
        let next = allocations
            .get(i + 1)
            .map_or(page_end, |item| item.0.min(page_end));
        let size = buffer_len(&edited.virtual_section, field)?.next_multiple_of(16);
        let source = ptr(&edited.virtual_section, field, PHYSICAL)?;
        if start % 16 != 0
            || old_end > next
            || (source != start && (source < limit || size <= old_size))
            || (source == start && size > old_size)
        {
            return Err("Disposition des allocations GPU non prise en charge".into());
        }
        // Only merge typed allocations or a measured, zero-filled gap within a page.
        let end =
            if next - old_end <= 4096 && original.physical[old_end..next].iter().all(|&b| b == 0) {
                next
            } else {
                old_end
            };
        if let Some(window) = windows
            .last_mut()
            .filter(|w| w.span.end == start && start != head)
        {
            window.span.end = end;
            window.used += size;
            window.buffers.push(GpuBuffer {
                field,
                source,
                size,
            });
        } else {
            windows.push(GpuWindow {
                span: start..end,
                used: size,
                buffers: vec![GpuBuffer {
                    field,
                    source,
                    size,
                }],
            });
        }
    }
    let capacity = |window: &GpuWindow| {
        if window.span.start >= head && window.span.end == limit {
            window.span.len().saturating_sub(tail_slack)
        } else {
            window.span.len()
        }
    };
    for from in 0..windows.len() {
        while windows[from].used > capacity(&windows[from]) {
            let shortage = windows[from].used - capacity(&windows[from]);
            let choice = windows[from]
                .buffers
                .iter()
                .enumerate()
                .filter_map(|(i, b)| {
                    windows
                        .iter()
                        .enumerate()
                        .find(|&(j, w)| from != j && capacity(w).saturating_sub(w.used) >= b.size)
                        .map(|(j, _)| (i, j, b.size))
                })
                .min_by_key(|&(_, _, size)| (size < shortage, size.abs_diff(shortage)));
            let (i, to, size) = choice.ok_or_else(|| {
                format!(
                    "Réserve GPU insuffisante : {shortage} octets au-delà de la page GPU {:#x}",
                    windows[from].span.end
                )
            })?;
            let buffer = windows[from].buffers.remove(i);
            windows[from].used -= size;
            windows[to].used += size;
            windows[to].buffers.push(buffer);
        }
    }
    let mut result = edited.clone();
    result.physical.truncate(limit);
    for window in windows {
        let mut dest = window.span.start;
        for b in window.buffers {
            let data = edited
                .physical
                .get(b.source..b.source + b.size)
                .ok_or("Données GPU tronquées")?;
            result.physical[dest..dest + b.size].copy_from_slice(data);
            set_ptr(&mut result.virtual_section, b.field, PHYSICAL, dest);
            dest += b.size;
        }
        result.physical[dest..window.span.end].fill(0);
    }
    Ok(result)
}

pub(super) fn visual(original: &Rpf9Sections, edited: &Rpf9Sections) -> Result<Rpf9Sections> {
    visual_with_tail_slack(original, edited, 0)
}

pub(super) fn visual_with_tail_slack(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    tail_slack: usize,
) -> Result<Rpf9Sections> {
    if original.virtual_section.len() != edited.virtual_section.len() {
        return Err("Le maillage change la longueur de sa section virtuelle".into());
    }
    let limit = original.physical.len();
    if edited.physical.len() == limit && tail_slack == 0 {
        return Ok(edited.clone());
    }
    let before = &original.virtual_section;
    let mut result = edited.clone();
    result.physical.truncate(limit);
    let mut buffers: Vec<_> = targets(before, PHYSICAL)
        .filter(|&(_, at)| at < limit)
        .map(|(field, at)| Ok((at, field, buffer_len(before, field)?.next_multiple_of(16))))
        .collect::<Result<_>>()?;
    buffers.sort_unstable();
    if tail_slack != 0 || !pack_gpu_in_place(original, edited, &mut result, &buffers)? {
        result = redistribute_gpu_buffers(original, edited, &buffers, tail_slack)?;
    }
    let map = ptr(before, 8, VIRTUAL)?;
    if ptr(&result.virtual_section, 8, VIRTUAL)? != map {
        return Err("Carte de pages GPU déplacée".into());
    }
    result.virtual_section[map + 8..map + 10].copy_from_slice(&before[map + 8..map + 10]);
    verify_drawable(edited, &result)?;
    Ok(result)
}

fn pack_gpu_in_place(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    result: &mut Rpf9Sections,
    buffers: &[(usize, usize, usize)],
) -> Result<bool> {
    let limit = original.physical.len();
    let mut delta = 0isize;
    for (i, &(start, field, old_len)) in buffers.iter().enumerate() {
        let old_end = start + old_len;
        // A block-mapped physical section has a 64 KiB-aligned head and a short tail.
        let head = limit / 0x10000 * 0x10000;
        let page_end = if start < head { head } else { limit };
        let next = buffers
            .get(i + 1)
            .map_or(page_end, |item| item.0.min(page_end));
        if start % 16 != 0 || old_end > next {
            return Err("Allocations GPU partagées ou disposition de page inconnue".into());
        }
        let new_at = ptr(&edited.virtual_section, field, PHYSICAL)?;
        let len = buffer_len(&edited.virtual_section, field)?.next_multiple_of(16);
        if (new_at != start && (new_at < limit || len <= old_len))
            || (new_at == start && len > old_len)
        {
            return Err("Relocalisation de maillage inattendue".into());
        }
        let offset = start
            .checked_add_signed(delta)
            .ok_or("Position de tampon GPU invalide")?;
        let written_end = offset + len;
        if written_end > page_end {
            return Ok(false);
        }
        if offset != start || new_at != start || len != old_len {
            let data = edited
                .physical
                .get(new_at..new_at + len)
                .ok_or("Données GPU tronquées")?;
            result.physical[offset..written_end].copy_from_slice(data);
            set_ptr(&mut result.virtual_section, field, PHYSICAL, offset);
        }
        delta += (len as isize) - (old_len as isize);
        let gap = next - old_end;
        if gap != 0 && delta != 0 {
            let reserved = gap <= 4096 && edited.physical[old_end..next].iter().all(|&v| v == 0);
            if reserved && delta > 0 {
                delta = (delta - gap as isize).max(0);
                if delta == 0 {
                    result.physical[written_end..next].fill(0);
                }
            } else if !reserved && delta > 0 {
                return Ok(false);
            } else if !reserved && delta < 0 {
                result.physical[written_end..old_end].fill(0);
                delta = 0;
            }
        }
        if next == page_end {
            if delta > 0 {
                return Ok(false);
            }
            if delta < 0 {
                result.physical[written_end..old_end].fill(0);
            }
            delta = 0;
        }
    }
    Ok(true)
}

#[derive(Clone)]
struct Table {
    field: usize,
    old: Range<usize>,
    data: Vec<u8>,
}

struct TreeTable {
    child: usize,
    header: usize,
    field: usize,
    original: Range<usize>,
    nodes: Vec<ds17_pack::Node>,
    primitives: Vec<u8>,
}

fn collision_table(
    old: &[u8],
    new: &[u8],
    field: usize,
    old_len: usize,
    new_len: usize,
) -> Result<Table> {
    let from = ptr(old, field, VIRTUAL)?;
    let to = ptr(new, field, VIRTUAL)?;
    Ok(Table {
        field,
        old: from..from + old_len,
        data: new
            .get(to..to + new_len)
            .ok_or("Tableau de collision tronqué")?
            .to_vec(),
    })
}

fn tree_table(old: &[u8], new: &[u8], child: usize) -> Result<TreeTable> {
    let geometry =
        |v: &[u8]| ptr(v, 0x70, VIRTUAL).and_then(|list| ptr(v, list + child * 8, VIRTUAL));
    let (a, b) = (geometry(old)?, geometry(new)?);
    if a != b || old.get(a + 0x10) != Some(&5) {
        return Err("Géométrie avec BVH requise".into());
    }
    let header = ptr(old, a + 0x130, VIRTUAL)?;
    if ptr(new, b + 0x130, VIRTUAL)? != header
        || u64::from_le_bytes(field(old, header + 0x60)?) != 0
        || u64::from_le_bytes(field(new, header + 0x60)?) != 0
    {
        return Err("Arbre avec index auxiliaire ou pointeur inconnu".into());
    }
    let field_at = header + 0x50;
    let original = ptr(old, field_at, VIRTUAL)?;
    let size = count(old, header + 0x58)? * 16;
    let updated = ptr(new, field_at, VIRTUAL)?;
    let updated_size = count(new, header + 0x58)? * 16;
    let records = ptr(new, b + 0x88, VIRTUAL)?;
    let records_size = count(new, b + 0xd4)? * 16;
    Ok(TreeTable {
        child,
        header,
        field: field_at,
        original: original..original + size,
        nodes: new
            .get(updated..updated + updated_size)
            .ok_or("Arbre de collision tronqué")?
            .as_chunks::<16>()
            .0
            .to_vec(),
        primitives: new
            .get(records..records + records_size)
            .ok_or("Primitives de collision tronquées")?
            .to_vec(),
    })
}

fn material_table(data: &[u8], child: usize) -> Result<Table> {
    let geometry = ptr(data, ptr(data, 0x70, VIRTUAL)? + child * 8, VIRTUAL)?;
    let field_at = geometry + 0x118;
    let from = ptr(data, field_at, VIRTUAL)?;
    let len = count(data, geometry + 0xd4)?;
    let old = from..from + len;
    Ok(Table {
        field: field_at,
        old: old.clone(),
        data: data
            .get(old)
            .ok_or("Matériaux de collision tronqués")?
            .to_vec(),
    })
}

fn allocate(tables: &[Table], spaces: &[Range<usize>]) -> Option<Vec<usize>> {
    fn place(tables: &[Table], spaces: &mut [Range<usize>], out: &mut Vec<usize>) -> bool {
        let Some((table, remaining)) = tables.split_first() else {
            return true;
        };
        for i in 0..spaces.len() {
            let at = spaces[i].start.next_multiple_of(16);
            let end = at + table.data.len();
            if end > spaces[i].end {
                continue;
            }
            let previous = spaces[i].start;
            spaces[i].start = end;
            out.push(at);
            if place(remaining, spaces, out) {
                return true;
            }
            out.pop();
            spaces[i].start = previous;
        }
        false
    }
    let mut places = Vec::new();
    place(tables, &mut spaces.to_vec(), &mut places).then_some(places)
}

pub(super) fn collision(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    child: usize,
) -> Result<Rpf9Sections> {
    let old = &original.virtual_section;
    let new = &edited.virtual_section;
    if old.len() == new.len() && original.physical == edited.physical {
        // Deleting primitives and moving vertices can both fit in their original tables.
        return Ok(edited.clone());
    }
    let field_at =
        |v: &[u8]| ptr(v, 0x70, VIRTUAL).and_then(|list| ptr(v, list + child * 8, VIRTUAL));
    let geometry = field_at(old)?;
    let bvh = ptr(old, geometry + 0x130, VIRTUAL)?;
    if field_at(new)? != geometry
        || ptr(new, geometry + 0x130, VIRTUAL)? != bvh
        || u64::from_le_bytes(field(old, bvh + 0x60)?) != 0
        || u64::from_le_bytes(field(new, bvh + 0x60)?) != 0
    {
        return Err("Disposition du BVH ou de la géométrie non prise en charge".into());
    }
    let dimensions = |v: &[u8]| -> Result<[usize; 4]> {
        let primitives = count(v, geometry + 0xd4)?;
        Ok([
            primitives * 16,
            count(v, geometry + 0xd0)? * 6,
            primitives,
            count(v, bvh + 0x58)? * 16,
        ])
    };
    let mut tables = Vec::new();
    for ((field, old_len), size) in [geometry + 0x88, geometry + 0xb0, geometry + 0x118]
        .into_iter()
        .zip(dimensions(old)?.into_iter().take(3))
        .zip(dimensions(new)?.into_iter().take(3))
    {
        tables.push(collision_table(old, new, field, old_len, size)?);
    }
    // The primitive editor also updates the optional material key table and runs.
    for (field, old_len, new_len) in [
        (
            geometry + 0x138,
            8 * usize::from(u16::from_le_bytes(field(old, geometry + 0x140)?)),
            8 * usize::from(u16::from_le_bytes(field(new, geometry + 0x140)?)),
        ),
        (
            geometry + 0x148,
            2 * count(old, geometry + 0x144)?,
            2 * count(new, geometry + 0x144)?,
        ),
    ] {
        if old_len != 0 && new_len != 0 {
            tables.push(collision_table(old, new, field, old_len, new_len)?);
        }
    }
    let main = tree_table(old, new, child)?;
    let children = u16::from_le_bytes(field(old, 0x98)?) as usize;
    let touches = |span: &Range<usize>| {
        tables.iter().any(|t| {
            t.old.end.next_multiple_of(16) == span.start
                || span.end.next_multiple_of(16) == t.old.start
        })
    };
    let donors = (0..children)
        .filter(|&i| i != child)
        .filter_map(|i| {
            let tree = tree_table(old, old, i).ok()?;
            let material = material_table(old, i)
                .ok()
                .filter(|table| touches(&table.old));
            (touches(&tree.original) || material.is_some()).then_some((tree, material))
        })
        .collect::<Vec<_>>();
    for donor in std::iter::once(None).chain(donors.iter().map(Some)) {
        let trees = std::iter::once(&main)
            .chain(donor.map(|(tree, _)| tree))
            .collect::<Vec<_>>();
        let donor_material = donor.and_then(|(_, material)| material.as_ref());
        let mut spans = tables
            .iter()
            .chain(donor_material)
            .map(|t| (t.field, t.old.clone()))
            .collect::<Vec<_>>();
        spans.extend(trees.iter().map(|t| (t.field, t.original.clone())));
        if targets(old, VIRTUAL).any(|(field, to)| {
            spans
                .iter()
                .any(|(owner, span)| span.contains(&to) && (*owner != field || to != span.start))
        }) {
            continue;
        }
        let available = collision_spans(
            old,
            spans.into_iter().map(|(_, span)| span).collect(),
            children,
        )?;
        for minimum in [0, 16, 40, 100, 240, 512] {
            let mut work = tables
                .iter()
                .chain(donor_material)
                .cloned()
                .collect::<Vec<_>>();
            let mut sizes = Vec::new();
            for tree in &trees {
                let mut compact = Vec::new();
                let mut sought = minimum;
                ds17_pack::compact_nodes(&tree.nodes, &tree.primitives, &mut sought, &mut compact)?;
                sizes.push((
                    compact.len(),
                    compact
                        .iter()
                        .filter(|n| ds17_pack::node_word(n, 14) > 0)
                        .count(),
                ));
                work.push(Table {
                    field: tree.field,
                    old: tree.original.clone(),
                    data: compact.as_flattened().to_vec(),
                });
            }
            let Some(places) = allocate(&work, &available) else {
                continue;
            };
            let mut packed = original.clone();
            let out = &mut packed.virtual_section;
            out[geometry..geometry + 0x150].copy_from_slice(&new[geometry..geometry + 0x150]);
            out[bvh..bvh + 0x70].copy_from_slice(&new[bvh..bvh + 0x70]);
            for span in &available {
                out[span.clone()].fill(0);
            }
            for (table, place) in work.iter().zip(places) {
                out[place..place + table.data.len()].copy_from_slice(&table.data);
                set_ptr(out, table.field, VIRTUAL, place);
            }
            let mut expected = BoundHolder::Bound.read(edited)?;
            for (tree, (nodes, leaves)) in trees.iter().zip(sizes) {
                for at in [tree.header + 0x58, tree.header + 0x5c] {
                    out[at..at + 4].copy_from_slice(&(nodes as u32).to_le_bytes());
                }
                let Some(Ok(ChildBound::Geometry(mesh))) = &mut expected.children[tree.child].bound
                else {
                    return Err("Géométrie de collision absente après réécriture".into());
                };
                let bvh = mesh.bvh.as_mut().ok_or("BVH absent après réécriture")?;
                bvh.nodes = nodes as u32;
                bvh.leaves = leaves as u32;
            }
            if format!("{expected:?}") != format!("{:?}", BoundHolder::Bound.read(&packed)?) {
                return Err("La collision compacte diffère après relecture".into());
            }
            println!(
                "Collision relue, {} octets, {} arbre(s) replacé(s)",
                old.len(),
                trees.len()
            );
            return Ok(packed);
        }
    }
    Err("Les tableaux de collision dépassent leurs allocations d’origine".into())
}

pub(super) fn relocate_box_slabs(
    original: &Rpf9Sections,
    edited: &Rpf9Sections,
    child: usize,
    replaced: usize,
) -> Result<Rpf9Sections> {
    let old = &original.virtual_section;
    let new = &edited.virtual_section;
    let unsupported = "La collision ne possède pas de réserve pour séparer les parties du mur";
    // This layout has one geometry, no composite BVH, and one measured free interval
    // after its child flags. Keep the original child and its vertex table at their addresses.
    if child != 0 || count(old, 0x98)? != 0x1_0001 || field::<8>(old, 0xa0)? != [0; 8] {
        return Err(unsupported.into());
    }
    let pointers = ptr(old, 0x70, VIRTUAL)?;
    let matrix = ptr(old, 0x78, VIRTUAL)?;
    let flags = ptr(old, 0x88, VIRTUAL)?;
    let geom = ptr(old, pointers, VIRTUAL)?;
    let bvh = ptr(old, geom + 0x130, VIRTUAL)?;
    if ptr(old, 0x80, VIRTUAL)? != matrix
        || old.get(geom + 0x10) != Some(&5)
        || field::<8>(old, bvh + 0x60)? != [0; 8]
        || targets(old.get(geom..geom + 0x150).ok_or(unsupported)?, VIRTUAL)
            .any(|(word, _)| ![0x88, 0xb0, 0xf0, 0x118, 0x130, 0x138, 0x148].contains(&word))
    {
        return Err(unsupported.into());
    }
    let head = old.len() / 0x10000 * 0x10000;
    let start = (flags + 16).next_multiple_of(16);
    if start >= head
        || !old[start..head].iter().all(|b| *b == 0)
        || targets(old, VIRTUAL).any(|(_, target)| (start..head).contains(&target))
    {
        return Err(unsupported.into());
    }
    let remaining = count(old, geom + 0xd4)?.checked_sub(1).ok_or(unsupported)?;
    let edited_count = count(new, geom + 0xd4)?;
    if !(1..=64).contains(&edited_count.saturating_sub(remaining)) {
        return Err(unsupported.into());
    }
    let tree = tree_table(old, new, child)?;
    let (verts, mats) = (
        ptr(new, geom + 0xb0, VIRTUAL)?,
        ptr(new, geom + 0x118, VIRTUAL)?,
    );
    let mut encoded_vertices = Vec::new();
    let mut records = Vec::new();
    let mut leaves = Vec::new();
    for primitive in remaining..edited_count {
        let mut raw = field::<16>(&tree.primitives, primitive * 16)?;
        if raw[3] != 3 {
            return Err(unsupported.into());
        }
        for at in [4, 6, 8, 10] {
            let index = u16::from_le_bytes(field(&raw, at)?);
            encoded_vertices.extend(field::<6>(new, verts + 6 * usize::from(index & 0x7fff))?);
            let local = (encoded_vertices.len() / 6 - 1) as u16 | (index & 0x8000);
            raw[at..at + 2].copy_from_slice(&local.to_le_bytes());
        }
        records.extend(raw);
        let mut leaf = *tree
            .nodes
            .iter()
            .find(|node| {
                let first = ds17_pack::node_word(node, 12);
                let length = ds17_pack::node_word(node, 14);
                (first..first + length).contains(&primitive)
            })
            .ok_or("Feuille de collision des parties du mur absente")?;
        leaf[12..14].copy_from_slice(&((primitive - remaining) as u16).to_le_bytes());
        leaf[14..16].copy_from_slice(&1u16.to_le_bytes());
        leaves.push(leaf);
    }
    let mut nodes = Vec::new();
    ds17_pack::write_tree(&leaves, &mut nodes);
    let slabs = leaves.len();
    let materials = old
        .get(ptr(old, geom + 0xf0, VIRTUAL)?..)
        .ok_or(unsupported)?;
    let material_count = usize::from(old[geom + 0x120]);
    let materials = materials.get(..material_count * 8).ok_or(unsupported)?;
    let runs = ptr(old, geom + 0x148, VIRTUAL)?;
    let keys = ptr(old, geom + 0x138, VIRTUAL)?;
    let mut index = replaced;
    let mut key = None;
    for offset in (0..2 * count(old, geom + 0x144)?).step_by(4) {
        let [a, b, c, d] = field::<4>(old, runs + offset)?;
        let length = usize::from(u16::from_le_bytes([c, d]));
        if index < length {
            key = Some(field::<8>(
                old,
                keys + 8 * usize::from(u16::from_le_bytes([a, b])),
            )?);
            break;
        }
        index -= length;
    }
    let key = key.ok_or("Groupe natif de la boîte introuvable")?;
    let run = [0u8, 0, slabs as u8, 0];
    let mut result = original.clone();
    reshape_bound_body(
        &mut result,
        BoundHolder::Bound,
        &BoundReshape::DeletePrimitive {
            child,
            primitive: replaced,
        },
    )?;
    let remaining_bound = BoundHolder::Bound.read(&result)?;
    let out = &mut result.virtual_section;
    let mut end = start;
    let mut place = |bytes: &[u8]| -> Result<usize> {
        let offset = end;
        end += bytes.len().next_multiple_of(16);
        if end > head {
            return Err(unsupported.into());
        }
        out[offset..offset + bytes.len()].copy_from_slice(bytes);
        Ok(offset)
    };
    let header = place(&new[geom..geom + 0x150])?;
    let tree_at = place(&old[bvh..bvh + 0x70])?;
    let node_at = place(nodes.as_flattened())?;
    let rec_at = place(&records)?;
    let vert_at = place(&encoded_vertices)?;
    let mat_at = place(materials)?;
    let lookup = place(&new[mats + remaining..mats + edited_count])?;
    let key_at = place(&key)?;
    let run_at = place(&run)?;
    let list_at = place(&[0; 16])?;
    let transforms = field::<64>(old, matrix)?;
    let matrix_at = place(&[transforms, transforms].concat())?;
    let flags = field::<16>(old, flags)?;
    let flags_at = place(&[flags, flags].concat())?;
    for (field, to) in [
        (0x70, list_at),
        (0x78, matrix_at),
        (0x80, matrix_at),
        (0x88, flags_at),
        (list_at, geom),
        (list_at + 8, header),
        (header + 0x88, rec_at),
        (header + 0xb0, vert_at),
        (header + 0xf0, mat_at),
        (header + 0x118, lookup),
        (header + 0x130, tree_at),
        (header + 0x138, key_at),
        (header + 0x148, run_at),
        (tree_at + 0x50, node_at),
    ] {
        set_ptr(out, field, VIRTUAL, to);
    }
    set_count(out, 0x98, 0x2_0002);
    out[header + 0x84..header + 0x86].copy_from_slice(&((4 * slabs) as u16).to_le_bytes());
    set_count(out, header + 0xd0, slabs * 4);
    set_count(out, header + 0xd4, slabs);
    out[header + 0x140..header + 0x142].copy_from_slice(&1u16.to_le_bytes());
    set_count(out, header + 0x144, 2);
    for field in [0x58, 0x5c] {
        set_count(out, tree_at + field, nodes.len());
    }
    let read = BoundHolder::Bound.read(&result)?;
    let Some(Ok(ChildBound::Geometry(mesh))) = read.children.get(1).and_then(|b| b.bound.as_ref())
    else {
        return Err("Les parties du mur ne se relisent pas".into());
    };
    if mesh.primitives.len() != slabs
        || mesh.bvh.is_none()
        || format!("{:?}", remaining_bound.children[0]) != format!("{:?}", read.children[0])
        || read.children[0].flags != read.children[1].flags
        || read.children[0].matrix != read.children[1].matrix
    {
        return Err("Les parties du mur relues sont incomplètes".into());
    }
    println!(
        "{} parties du mur isolées dans la réserve de la même page, {} octets",
        slabs,
        end - start
    );
    Ok(result)
}

pub(super) fn prepare_collision_scratch(sections: &mut Rpf9Sections) -> Result<()> {
    let data = &mut sections.virtual_section;
    let old = ptr(data, 8, VIRTUAL)?;
    let head: [u8; 16] = field(data, old)?;
    if head
        .iter()
        .enumerate()
        .any(|(i, &v)| i != 8 && i != 9 && v != 0)
    {
        return Err("Carte de pages de la collision inconnue".into());
    }
    if head[8] >= 2 {
        return Ok(());
    }
    // Reserve room for both virtual counts in the scratch resource so the writer
    // never inserts a slot among live records. The ship-ready packing uses the old map.
    let map = data.len().next_multiple_of(16);
    data.resize(
        map + (16 + 8 * (2 + usize::from(head[9]))).next_multiple_of(16),
        0,
    );
    data[map + 8] = 2;
    data[map + 9] = head[9];
    set_ptr(data, 8, VIRTUAL, map);
    Ok(())
}

fn collision_spans(
    old: &[u8],
    mut spans: Vec<Range<usize>>,
    children: usize,
) -> Result<Vec<Range<usize>>> {
    let mut available = Vec::<Range<usize>>::new();
    let head = old.len() / 0x10000 * 0x10000;
    // The type/include table is a measured, fixed-size final allocation on some collision pages.
    if let Ok(flags) = ptr(old, 0x88, VIRTUAL) {
        let start = (flags + children * 16).next_multiple_of(16);
        let end = if flags < head { head } else { old.len() };
        if start < end
            && old[start..end].iter().all(|&b| b == 0)
            && !targets(old, VIRTUAL).any(|(_, at)| (start..end).contains(&at))
        {
            spans.push(start..end);
        }
    }
    spans.sort_unstable_by_key(|r| r.start);
    for span in spans {
        if let Some(previous) = available.last_mut() {
            if previous.end > span.start {
                return Err("Tableaux de collision superposés".into());
            }
            if previous.end.next_multiple_of(16) == span.start
                && span.start != head
                && old[previous.end..span.start].iter().all(|&b| b == 0)
            {
                previous.end = span.end;
                continue;
            }
        }
        available.push(span);
    }
    let pointers = targets(old, VIRTUAL).collect::<Vec<_>>();
    for window in &mut available {
        let page_end = if window.end <= head { head } else { old.len() };
        let next = pointers
            .iter()
            .map(|&(_, at)| at)
            .filter(|&at| at >= window.end)
            .min()
            .unwrap_or(page_end)
            .min(page_end);
        if next.saturating_sub(window.end) <= 4096 && old[window.end..next].iter().all(|&b| b == 0)
        {
            window.end = next;
        }
    }
    Ok(available)
}
