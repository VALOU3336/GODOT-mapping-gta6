use super::*;
use std::ops::Range;

const VIRTUAL: u64 = 0x5000_0000;
const PHYSICAL: u64 = 0x6000_0000;

fn word(data: &[u8], at: usize) -> Result<u64> {
    Ok(u64::from_le_bytes(
        data.get(at..at + 8).ok_or("Pointeur tronqué")?.try_into()?,
    ))
}

fn count(data: &[u8], at: usize) -> Result<usize> {
    Ok(u32::from_le_bytes(data.get(at..at + 4).ok_or("Compte tronqué")?.try_into()?) as usize)
}

fn target(data: &[u8], at: usize, tag: u64) -> Result<usize> {
    let value = word(data, at)?;
    value
        .checked_sub(tag)
        .filter(|v| *v < 0x1000_0000)
        .map(|v| v as usize)
        .ok_or_else(|| format!("Pointeur invalide à {at:#x}").into())
}

fn set_target(data: &mut [u8], at: usize, tag: u64, address: usize) {
    data[at..at + 8].copy_from_slice(&(tag + address as u64).to_le_bytes());
}

fn buffer_size(data: &[u8], field: usize) -> Result<usize> {
    let stride = u16::from_le_bytes(data[field - 12..field - 10].try_into()?) as usize;
    Ok(count(data, field - 16)? * stride)
}

pub(super) fn visual(source: &Rpf9Sections, edit: &Rpf9Sections) -> Result<Rpf9Sections> {
    const RESERVE: Range<usize> = 0x2d2610..0x2d2700;
    let original = &source.virtual_section;
    let mut virtual_bytes = edit.virtual_section.clone();
    if source.physical.len() != 0x2ea200
        || original.len() != 0x32270
        || virtual_bytes.len() != original.len()
        || source.physical[RESERVE].iter().any(|b| *b != 0)
        || target(original, 0x22218, PHYSICAL)? + buffer_size(original, 0x22218)? != RESERVE.start
    {
        return Err("Disposition GPU ds_17 différente de la ressource mesurée".into());
    }

    let mut moved = Vec::new();
    for (field, old_at) in [(0x2af98, 0x140ae0), (0x21f78, 0x25d770)] {
        if target(original, field, PHYSICAL)? != old_at {
            return Err("Emplacement d’un buffer GPU d’origine différent".into());
        }
        let new_at = target(&virtual_bytes, field, PHYSICAL)?;
        if old_at == new_at {
            continue;
        }
        let old_len = buffer_size(original, field)?.next_multiple_of(16);
        let new_len = buffer_size(&virtual_bytes, field)?.next_multiple_of(16);
        if new_at < source.physical.len()
            || new_len <= old_len
            || edit.physical[old_at..old_at + old_len]
                .iter()
                .any(|b| *b != 0)
        {
            return Err("Réallocation GPU ds_17 inattendue".into());
        }
        let replacement = edit
            .physical
            .get(new_at..new_at + new_len)
            .ok_or("Tampon GPU tronqué")?;
        moved.push((field, old_at..old_at + old_len, replacement));
    }
    let extra: usize = moved
        .iter()
        .map(|(_, old, bytes)| bytes.len() - old.len())
        .sum();
    if extra > RESERVE.len() {
        return Err(format!(
            "Réserve GPU insuffisante ({extra}/{} octets)",
            RESERVE.len()
        )
        .into());
    }
    let mut physical = edit.physical[..source.physical.len()].to_vec();
    for (_, range, replacement) in moved.iter().rev() {
        let delta = replacement.len() - range.len();
        physical.copy_within(range.end..RESERVE.end - delta, range.end + delta);
        physical[range.start..range.start + replacement.len()].copy_from_slice(replacement);
    }

    for field in (0..original.len() - 7).step_by(8) {
        let old = word(original, field)?;
        if old >> 28 != 6 {
            continue;
        }
        let at = (old - PHYSICAL) as usize;
        if moved
            .iter()
            .any(|(slot, r, _)| *slot != field && r.contains(&at))
            || (RESERVE.start..RESERVE.end).contains(&at)
        {
            return Err("Une référence GPU partage un emplacement à réutiliser".into());
        }
        let current = word(&virtual_bytes, field)?;
        if current != old && !moved.iter().any(|(slot, _, _)| *slot == field) {
            return Err("Une autre référence GPU a changé".into());
        }
        let shift: usize = moved
            .iter()
            .filter(|(_, r, _)| r.end <= at && at < RESERVE.start)
            .map(|(_, r, bytes)| bytes.len() - r.len())
            .sum();
        set_target(&mut virtual_bytes, field, PHYSICAL, at + shift);
    }
    let page_map = target(original, 8, VIRTUAL)?;
    if target(&virtual_bytes, 8, VIRTUAL)? != page_map {
        return Err("Carte des pages du maillage déplacée".into());
    }
    virtual_bytes[page_map..page_map + 48].copy_from_slice(&original[page_map..page_map + 48]);
    let expected = read_drawable(&edit.virtual_section, Some(&edit.physical))?;
    let actual = read_drawable(&virtual_bytes, Some(&physical))?;
    for (before, after) in expected.levels.iter().zip(&actual.levels) {
        if before.as_ref().map(Vec::len) != after.as_ref().map(Vec::len) {
            return Err("Nombre de modèles modifié par le compactage".into());
        }
        for (before, after) in before.iter().flatten().zip(after.iter().flatten()) {
            if before.geometries.len() != after.geometries.len() {
                return Err("Nombre de géométries modifié par le compactage".into());
            }
            for (before, after) in before.geometries.iter().zip(&after.geometries) {
                let before = before.as_ref().map_err(|why| why.to_string())?;
                let after = after.as_ref().map_err(|why| why.to_string())?;
                if before.vertex_data != after.vertex_data
                    || before.index_data != after.index_data
                    || before.shader != after.shader
                {
                    return Err("Données GPU ou matériaux modifiés par le compactage".into());
                }
            }
        }
    }
    println!(
        "Maillage compact : {extra} octets utilisés sur {} de réserve",
        RESERVE.len()
    );
    Ok(Rpf9Sections {
        form: source.form,
        virtual_section: virtual_bytes,
        physical,
    })
}

pub(super) type Node = [u8; 16];

pub(super) fn node_word(node: &Node, at: usize) -> usize {
    u16::from_le_bytes([node[at], node[at + 1]]) as usize
}

fn set_node_word(node: &mut Node, at: usize, value: usize) {
    node[at..at + 2].copy_from_slice(&(value as u16).to_le_bytes());
}

fn cover(nodes: &[Node]) -> Node {
    let mut node = [0; 16];
    for at in (0..12).step_by(2) {
        let values = nodes.iter().map(|n| i16::from_le_bytes([n[at], n[at + 1]]));
        let value = if at < 6 { values.min() } else { values.max() }.unwrap();
        node[at..at + 2].copy_from_slice(&value.to_le_bytes());
    }
    node
}

pub(super) fn write_tree(leaves: &[Node], out: &mut Vec<Node>) {
    if let [leaf] = leaves {
        out.push(*leaf);
        return;
    }
    let mut node = cover(leaves);
    set_node_word(&mut node, 12, leaves.len() * 2 - 1);
    out.push(node);
    let (left, right) = leaves.split_at(leaves.len() / 2);
    write_tree(left, out);
    write_tree(right, out);
}

fn compact_subtree(tree: &[Node], records: &[u8]) -> Option<Vec<Node>> {
    let old: Vec<_> = tree
        .iter()
        .copied()
        .filter(|n| node_word(n, 14) > 0)
        .collect();
    let start = node_word(old.first()?, 12);
    let mut end = start;
    for leaf in &old {
        if node_word(leaf, 12) != end {
            return None;
        }
        end += node_word(leaf, 14);
    }
    if (end - start).div_ceil(4) >= old.len()
        || (start..end).any(|i| records.get(i * 16 + 3).is_none_or(|&kind| kind == 4))
    {
        return None;
    }
    let mut leaves = Vec::new();
    for first in (start..end).step_by(4) {
        let count = (end - first).min(4);
        let overlap: Vec<_> = old
            .iter()
            .copied()
            .filter(|n| {
                let a = node_word(n, 12);
                first < a + node_word(n, 14) && a < first + count
            })
            .collect();
        let mut leaf = cover(&overlap);
        set_node_word(&mut leaf, 12, first);
        set_node_word(&mut leaf, 14, count);
        leaves.push(leaf);
    }
    let mut result = Vec::new();
    write_tree(&leaves, &mut result);
    Some(result)
}

fn subtree_size(node: &Node) -> usize {
    if node_word(node, 14) == 0 {
        node_word(node, 12)
    } else {
        1
    }
}

pub(super) fn compact_nodes(
    tree: &[Node],
    records: &[u8],
    remaining: &mut usize,
    out: &mut Vec<Node>,
) -> Result<()> {
    let root = *tree.first().ok_or("Sous-arbre BVH vide")?;
    if subtree_size(&root) != tree.len() {
        return Err("Taille de sous-arbre BVH incohérente".into());
    }
    if *remaining == 0 || tree.len() == 1 {
        out.extend_from_slice(tree);
        return Ok(());
    }
    if (5..=15).contains(&tree.len()) {
        if let Some(compact) = compact_subtree(tree, records) {
            *remaining = remaining.saturating_sub(tree.len() - compact.len());
            out.extend(compact);
            return Ok(());
        }
    }
    let split = 1 + subtree_size(&tree[1]);
    if split >= tree.len() {
        return Err("Branches du BVH invalides".into());
    }
    let at = out.len();
    out.push(root);
    compact_nodes(&tree[1..split], records, remaining, out)?;
    compact_nodes(&tree[split..], records, remaining, out)?;
    let size = out.len() - at;
    set_node_word(&mut out[at], 12, size);
    Ok(())
}

fn copy_array(
    source: &[u8],
    destination: &mut [u8],
    field: usize,
    length: usize,
    at: usize,
) -> Result<()> {
    let old = target(source, field, VIRTUAL)?;
    destination[at..at + length].copy_from_slice(
        source
            .get(old..old + length)
            .ok_or("Tableau de collision tronqué")?,
    );
    set_target(destination, field, VIRTUAL, at);
    Ok(())
}

pub(super) fn collision(
    source: &Rpf9Sections,
    edit: &Rpf9Sections,
    minimum_nodes: usize,
) -> Result<Vec<u8>> {
    const CHILD: usize = 0x4a4c0;
    const BVH: usize = 0x4bac0;
    const PRIMITIVES: usize = 0xb0;
    const END: usize = 0x28170;
    const MATERIAL: usize = 0x3ce90;
    const MATERIAL_END: usize = 0x3e160;
    let original = &source.virtual_section;
    let edited = &edit.virtual_section;
    let fields = [
        (CHILD + 0x88, PRIMITIVES),
        (CHILD + 0xb0, 0x20480),
        (CHILD + 0x118, MATERIAL),
        (BVH + 0x50, 0x12d30),
    ];
    for data in [original, edited] {
        let children = target(data, 0x70, VIRTUAL)?;
        if target(data, children + 80, VIRTUAL)? != CHILD
            || target(data, CHILD + 0x130, VIRTUAL)? != BVH
            || target(data, 8, VIRTUAL)? != 0x4c230
            || word(data, BVH + 0x60)? != 0
        {
            return Err("Disposition de la collision ds_17 différente des tableaux mesurés".into());
        }
    }
    if original.len() != 0x4c330 {
        return Err("Taille de collision ds_17 inattendue".into());
    }
    for (field, base) in fields {
        if target(original, field, VIRTUAL)? != base {
            return Err("Tableau de collision d’origine déplacé".into());
        }
    }
    for field in (0..original.len() - 7).step_by(8) {
        let raw = word(original, field)?;
        if raw >> 28 == 5 {
            let at = (raw - VIRTUAL) as usize;
            if ((PRIMITIVES..END).contains(&at) || (MATERIAL..MATERIAL_END).contains(&at))
                && !fields.contains(&(field, at))
            {
                return Err(
                    format!("Référence collision inattendue {field:#x} vers {at:#x}").into(),
                );
            }
        }
    }
    let primitive_count = count(edited, CHILD + 0xd4)?;
    let vertex_bytes = count(edited, CHILD + 0xd0)? * 6;
    let primitive_bytes = primitive_count * 16;
    let bvh_at = PRIMITIVES + primitive_bytes;
    let node_count = count(edited, BVH + 0x58)?;
    let old_nodes = target(edited, BVH + 0x50, VIRTUAL)?;
    let old_primitives = target(edited, CHILD + 0x88, VIRTUAL)?;
    let nodes = edited
        .get(old_nodes..old_nodes + node_count * 16)
        .ok_or("BVH tronqué")?
        .as_chunks::<16>()
        .0;
    let records = edited
        .get(old_primitives..old_primitives + primitive_bytes)
        .ok_or("Primitives tronquées")?;
    let max_nodes = END.saturating_sub(vertex_bytes.next_multiple_of(16) + bvh_at) / 16;
    let mut remaining = node_count.saturating_sub(max_nodes).max(minimum_nodes);
    let mut compact_bvh = Vec::new();
    compact_nodes(nodes, records, &mut remaining, &mut compact_bvh)?;
    let vertices_at = bvh_at + compact_bvh.len() * 16;
    if vertices_at + vertex_bytes > END || MATERIAL + primitive_count > MATERIAL_END {
        return Err("Les tableaux de collision dépassent leurs allocations d’origine".into());
    }
    let mut bytes = original.clone();
    bytes[CHILD..CHILD + 0x150].copy_from_slice(&edited[CHILD..CHILD + 0x150]);
    bytes[BVH..BVH + 0x70].copy_from_slice(&edited[BVH..BVH + 0x70]);
    bytes[PRIMITIVES..END].fill(0);
    bytes[MATERIAL..MATERIAL_END].fill(0);
    copy_array(
        edited,
        &mut bytes,
        CHILD + 0x88,
        primitive_bytes,
        PRIMITIVES,
    )?;
    copy_array(edited, &mut bytes, CHILD + 0xb0, vertex_bytes, vertices_at)?;
    copy_array(edited, &mut bytes, CHILD + 0x118, primitive_count, MATERIAL)?;
    bytes[bvh_at..vertices_at].copy_from_slice(compact_bvh.as_flattened());
    set_target(&mut bytes, BVH + 0x50, VIRTUAL, bvh_at);
    for field in [BVH + 0x58, BVH + 0x5c] {
        bytes[field..field + 4].copy_from_slice(&(compact_bvh.len() as u32).to_le_bytes());
    }
    let actual = BoundHolder::Bound.read(&read_collision(&bytes)?)?;
    let mut expected = BoundHolder::Bound.read(edit)?;
    if let Some(Ok(ChildBound::Geometry(mesh))) = &mut expected.children[10].bound {
        let bvh = mesh
            .bvh
            .as_mut()
            .ok_or("BVH absent de la collision modifiée")?;
        bvh.nodes = compact_bvh.len() as u32;
        bvh.leaves = compact_bvh.iter().filter(|n| node_word(n, 14) > 0).count() as u32;
    }
    if format!("{actual:?}") != format!("{expected:?}") {
        return Err("La collision relue diffère après compactage".into());
    }
    println!(
        "Collision compacte : {} nœuds BVH libérés, {} octets",
        node_count - compact_bvh.len(),
        bytes.len()
    );
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packing_keeps_each_primitive_in_a_covering_leaf() -> Result<()> {
        let leaf = |first, items, min: i16, max: i16| {
            let mut node = [0; 16];
            node[0..2].copy_from_slice(&min.to_le_bytes());
            node[6..8].copy_from_slice(&max.to_le_bytes());
            set_node_word(&mut node, 12, first);
            set_node_word(&mut node, 14, items);
            node
        };
        let leaves = [leaf(0, 2, -11, 1), leaf(2, 1, 0, 5), leaf(3, 3, 4, 13)];
        let mut original = Vec::new();
        write_tree(&leaves, &mut original);
        let mut packed = Vec::new();
        let mut remaining = 2;
        compact_nodes(&original, &[0; 6 * 16], &mut remaining, &mut packed)?;
        assert_eq!(remaining, 0);
        let mut root = original[0];
        set_node_word(&mut root, 12, 3);
        assert_eq!(packed, [root, leaf(0, 4, -11, 13), leaf(4, 2, 4, 13)]);
        Ok(())
    }
}
