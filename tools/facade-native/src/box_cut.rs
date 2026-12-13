use std::io::Write;

use super::*;
use or_io::gta6::headerless::{write_bound_vertices, Bound, BoundGeometry};

fn geometry(bound: &mut Bound, child: usize) -> Result<&mut BoundGeometry> {
    match bound.children.get_mut(child).and_then(|c| c.bound.as_mut()) {
        Some(Ok(ChildBound::Geometry(mesh))) => Ok(mesh),
        _ => Err("La collision sélectionnée ne contient pas de géométrie modifiable".into()),
    }
}

fn residual_boxes(holes: &[Opening]) -> Result<Vec<Opening>> {
    if holes
        .iter()
        .any(|hole| (0..3).any(|axis| hole.low[axis] < 0.0 || hole.high[axis] > 1.0))
    {
        return Err("Les limites de l’ouverture dans la boîte sont des fractions de 0 à 1".into());
    }
    let mut keep = vec![Opening {
        low: [0.0; 3],
        high: [1.0; 3],
    }];
    let order = if holes.len() == 1 {
        [0, 1, 2]
    } else {
        [2, 0, 1]
    };
    for (index, hole) in holes.iter().enumerate() {
        let mut next = Vec::new();
        let mut touched = false;
        for mut piece in keep {
            if (0..3).any(|axis| {
                piece.high[axis] <= hole.low[axis] || piece.low[axis] >= hole.high[axis]
            }) {
                next.push(piece);
                continue;
            }
            touched = true;
            for axis in order {
                if hole.low[axis] > piece.low[axis] {
                    let mut slab = piece;
                    slab.high[axis] = hole.low[axis];
                    next.push(slab);
                    piece.low[axis] = hole.low[axis];
                }
                if hole.high[axis] < piece.high[axis] {
                    let mut slab = piece;
                    slab.low[axis] = hole.high[axis];
                    next.push(slab);
                    piece.high[axis] = hole.high[axis];
                }
            }
        }
        if !touched {
            return Err(format!(
                "Ouverture {} : aucun volume de collision restant à découper",
                index + 1
            )
            .into());
        }
        keep = next;
    }
    Ok(keep)
}

pub(super) fn split_batch(
    source: &Rpf9Sections,
    child: usize,
    primitive: usize,
    holes: &[Opening],
) -> Result<(Rpf9Sections, usize)> {
    split(source, child, primitive, holes, None)
}

pub(super) fn split_confirmed(
    source: &Rpf9Sections,
    child: usize,
    primitive: usize,
    holes: &[Opening],
    wholly_inside: bool,
) -> Result<Rpf9Sections> {
    Ok(split(source, child, primitive, holes, Some(wholly_inside))?.0)
}

fn split(
    source: &Rpf9Sections,
    child: usize,
    primitive: usize,
    holes: &[Opening],
    confirmed: Option<bool>,
) -> Result<(Rpf9Sections, usize)> {
    let keep = residual_boxes(holes)?;
    let mut decoded = BoundHolder::Bound.read(source)?;
    let mesh = geometry(&mut decoded, child)?;
    let Some(Primitive::Box(vertices)) = mesh.primitives.get(primitive) else {
        return Err("La primitive choisie n’est pas une boîte".into());
    };
    if keep.is_empty() {
        if confirmed != Some(true) {
            return Err("L’ouverture couvrirait une boîte de collision entière dont les limites ne sont pas confirmées".into());
        }
        let mut changed = source.clone();
        reshape_bound_body(
            &mut changed,
            BoundHolder::Bound,
            &BoundReshape::DeletePrimitive { child, primitive },
        )?;
        return Ok((changed, 0));
    }
    let corners = vertices.map(|i| mesh.vertices[i as usize]);
    let axes = box_axes(corners);
    if dot(axes[0], cross(axes[1], axes[2])).abs() < 1e-8 {
        return Err("La boîte sélectionnée a un volume nul".into());
    }
    let first = mesh.vertices.len();
    let material = mesh
        .primitive_materials
        .get(primitive)
        .copied()
        .unwrap_or(0);
    let mut chart = Vec::new();
    for slab in &keep {
        let [a, b, c] = slab.low;
        let [x, y, z] = slab.high;
        for coordinate in [[a, b, c], [a, y, z], [x, b, z], [x, y, c]] {
            chart.push(std::array::from_fn(|axis| {
                corners[0][axis] + (0..3).map(|i| coordinate[i] * axes[i][axis]).sum::<f32>()
            }));
        }
    }
    let mut changed = source.clone();
    if confirmed.is_some()
        && keep.len() == 1
        && mesh.primitives.iter().enumerate().all(|(i, other)| {
            i == primitive
                || match other {
                    Primitive::Triangle {
                        vertices: other, ..
                    } => other.iter().all(|o| !vertices.contains(o)),
                    Primitive::Sphere { centre, .. } => !vertices.contains(centre),
                    Primitive::Cylinder { ends, .. } | Primitive::Capsule { ends, .. } => {
                        ends.iter().all(|o| !vertices.contains(o))
                    }
                    Primitive::Box(other) => other.iter().all(|o| !vertices.contains(o)),
                }
        })
    {
        // A single remnant keeps the box's index, materials, and original vertex slots.
        for (&index, point) in vertices.iter().zip(chart) {
            mesh.vertices[index as usize] = point;
        }
        write_bound_vertices(&mut changed.virtual_section, &decoded)?;
        return Ok((changed, 1));
    }
    if confirmed.is_some() {
        resource_pack::prepare_collision_scratch(&mut changed)?;
    }
    for _ in &chart {
        reshape_bound_body(
            &mut changed,
            BoundHolder::Bound,
            &BoundReshape::AddVertex { child },
        )?;
    }
    let mut displaced = BoundHolder::Bound.read(&changed)?;
    let moved = geometry(&mut displaced, child)?;
    if moved.vertices.len() != first + chart.len() {
        return Err("Le nombre de sommets alloués ne correspond pas à la découpe".into());
    }
    moved.vertices[first..].copy_from_slice(&chart);
    write_bound_vertices(&mut changed.virtual_section, &displaced)?;
    for index in 0..keep.len() {
        let last = u16::try_from(first + 4 * index + 3)?;
        let corners = [last - 3, last - 2, last - 1, last];
        reshape_bound_body(
            &mut changed,
            BoundHolder::Bound,
            &if confirmed.is_some() {
                BoundReshape::AddBoxLike {
                    child,
                    template: primitive,
                    corners,
                }
            } else {
                BoundReshape::AddPrimitive {
                    child,
                    record: Primitive::Box(corners),
                    material,
                }
            },
        )?;
    }
    reshape_bound_body(
        &mut changed,
        BoundHolder::Bound,
        &BoundReshape::DeletePrimitive { child, primitive },
    )?;
    Ok((changed, keep.len()))
}

pub(super) fn write_copy(
    input: &Path,
    output: &Path,
    child: usize,
    primitive: usize,
    hole: Opening,
) -> Result<()> {
    let source = read_collision(&fs::read(input)?)?;
    let (result, inserted) = split_batch(&source, child, primitive, &[hole])?;
    let encoded = write_rpf9_resource(&result)?;
    let verified = read(&encoded)?;
    let mut original = BoundHolder::Bound.read(&source)?;
    let mut modified = BoundHolder::Bound.read(&verified)?;
    let original_mesh = geometry(&mut original, child)?;
    let modified_mesh = geometry(&mut modified, child)?;
    if modified_mesh.primitives.len() != original_mesh.primitives.len() - 1 + inserted {
        return Err("Le résultat relu n’a pas le nombre de primitives attendu".into());
    }
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(output)?;
    file.write_all(&verified.virtual_section)?;
    file.write_all(&verified.physical)?;
    println!("Boîte {primitive} remplacée par {inserted} boîtes, relues avec le BVH ; {} → {} octets décompressés", source.virtual_section.len(), verified.virtual_section.len());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn through_box_retains_each_side_and_above() -> Result<()> {
        let pieces = residual_boxes(&[Opening::new([0.3, 0.0, 0.0], [0.6, 1.0, 0.4])?])?;
        let crosses = |x, z| {
            pieces.iter().any(|piece| {
                segment_box([x, -1.0, z], [x, 2.0, z], piece.low, piece.high).is_some()
            })
        };
        assert_eq!(pieces.len(), 3);
        assert!(!crosses(0.45, 0.2));
        assert!(crosses(0.15, 0.2));
        assert!(crosses(0.85, 0.2));
        assert!(crosses(0.45, 0.7));
        Ok(())
    }

    #[test]
    fn two_openings_keep_the_middle_post_and_the_lintel() -> Result<()> {
        let holes = [
            Opening::new([0.17, 0.0, 0.05], [0.37, 1.0, 0.42])?,
            Opening::new([0.62, 0.0, 0.05], [0.82, 1.0, 0.42])?,
        ];
        let pieces = residual_boxes(&holes)?;
        let crosses = |x, z| {
            pieces.iter().any(|piece| {
                segment_box([x, -1.0, z], [x, 2.0, z], piece.low, piece.high).is_some()
            })
        };
        assert_eq!(pieces.len(), 5);
        assert!(!crosses(0.27, 0.2) && !crosses(0.72, 0.2));
        assert!(crosses(0.5, 0.2) && crosses(0.27, 0.7));
        Ok(())
    }
}

/// Packs the edited arrays into the two pages of the measured Tequesta collision.
/// The first page contains one geometry and ends in padding. The second page holds only its BVH nodes.
pub(super) fn compact_tequesta(original: &Path, rebuilt: &Path, output: &Path) -> Result<()> {
    let source = fs::read(original)?;
    let edited = fs::read(rebuilt)?;
    let compact = pack_tequesta(&source, &edited)?;
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(output)?
        .write_all(&compact)?;
    Ok(())
}

pub(super) fn pack_tequesta(source: &[u8], edited: &[u8]) -> Result<Vec<u8>> {
    let u32_at = |bytes: &[u8], at: usize| -> Result<u32> {
        Ok(u32::from_le_bytes(
            bytes.get(at..at + 4).ok_or("Champ tronqué")?.try_into()?,
        ))
    };
    let ptr_at = |bytes: &[u8], at: usize| -> Result<usize> {
        let word = u64::from_le_bytes(
            bytes
                .get(at..at + 8)
                .ok_or("Pointeur tronqué")?
                .try_into()?,
        );
        let offset = word
            .checked_sub(0x5000_0000)
            .filter(|v| *v < bytes.len() as u64)
            .ok_or("Pointeur virtuel invalide")?;
        Ok(offset as usize)
    };
    let geometry = 0xdab0;
    let bvh = 0xdd50;
    let pages = 0xde30;
    let slots = [
        (geometry + 0x88, 0xb0),
        (geometry + 0xb0, 0x9ab0),
        (geometry + 0x118, 0xd110),
        (bvh + 0x50, 0x10000),
    ];
    if source.len() != 0x16c70
        || source[0x98..0x9a] != 1u16.to_le_bytes()
        || ptr_at(&source, ptr_at(&source, 0x70)?)? != geometry
        || ptr_at(&source, geometry + 0x130)? != bvh
        || ptr_at(&source, 8)? != pages
        || ptr_at(&edited, ptr_at(&edited, 0x70)?)? != geometry
        || ptr_at(&edited, geometry + 0x130)? != bvh
        || ptr_at(&edited, 8)? != pages
    {
        return Err("Disposition différente de la collision à deux pages de Tequesta".into());
    }
    for (field, expected) in slots {
        if ptr_at(&source, field)? != expected {
            return Err("Un pointeur de la collision d’origine a changé".into());
        }
    }
    let layout = |v: &[u8]| -> Result<[usize; 4]> {
        let primitives = u32_at(v, geometry + 0xd4)? as usize;
        Ok([
            primitives * 16,
            u32_at(v, geometry + 0xd0)? as usize * 6,
            primitives,
            u32_at(v, bvh + 0x58)? as usize * 16,
        ])
    };
    let lengths = layout(&edited)?;
    let vertex_at = (slots[0].1 + lengths[0]).next_multiple_of(16);
    let material_at = 0xde80;
    if vertex_at + lengths[1] > geometry
        || material_at + lengths[2] > 0x10000
        || source[material_at..0x10000].iter().any(|b| *b != 0)
        || lengths[3] > source.len() - 0x10000
    {
        return Err(format!(
            "Les tableaux de collision dépassent les deux pages (BVH {} / {} octets)",
            lengths[3],
            source.len() - 0x10000
        )
        .into());
    }
    // No other aligned virtual reference may point into the rewritten payload ranges.
    for (index, word) in source.chunks_exact(8).enumerate() {
        let at = index * 8;
        let ptr = u64::from_le_bytes(word.try_into()?);
        if ptr >> 28 == 5 {
            let target = (ptr & 0x0fff_ffff) as usize;
            if ((0xb0..geometry).contains(&target) || (material_at..source.len()).contains(&target))
                && !slots.contains(&(at, target))
            {
                return Err(
                    format!("Référence secondaire inattendue à {at:#x} vers {target:#x}").into(),
                );
            }
        }
    }
    // If the writer changes an additional header field, keep it inside the measured
    // header span. Other root words and the page table must agree with the source.
    if source[..0xb0] != edited[..0xb0] || source[pages..material_at] != edited[pages..material_at]
    {
        return Err("L’encodeur a modifié la racine ou la carte des pages".into());
    }
    let mut compact = source.to_vec();
    compact[geometry..pages].copy_from_slice(&edited[geometry..pages]);
    compact[0xb0..geometry].fill(0);
    for ((field, at), length) in [
        slots[0],
        (slots[1].0, vertex_at),
        (slots[2].0, material_at),
        slots[3],
    ]
    .into_iter()
    .zip(lengths)
    {
        let from = ptr_at(&edited, field)?;
        let data = edited
            .get(from..from + length)
            .ok_or("Tableau modifié tronqué")?;
        compact[at..at + length].copy_from_slice(data);
        compact[field..field + 8].copy_from_slice(&(0x5000_0000u64 + at as u64).to_le_bytes());
    }
    let checked = BoundHolder::Bound.read(&read_collision(&compact)?)?;
    let expected = BoundHolder::Bound.read(&read_collision(&edited)?)?;
    if format!("{checked:?}") != format!("{expected:?}") {
        return Err("Le contenu de la collision diffère après compactage".into());
    }
    println!("Collision de Tequesta compacte : {} octets, deux pages conservées, collision relue à l’identique", compact.len());
    Ok(compact)
}
