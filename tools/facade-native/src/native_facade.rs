//! Resolve a whole drawable and the sector collision resources from the original archive.
use super::*;
use or_io::container::rpf::{
    gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Entry, Gta6Kind, Gta6Mount,
    GtaViKeys, PatchPlan, PatchRefusal,
};
use or_io::gta6::{
    hash::{name_hash32, name_hash64},
    map::{self, MapBody},
};
use std::collections::{BTreeMap, BTreeSet};

const MAX_DEPTH_EXTENSION: f32 = 0.50;

#[derive(Default)]
pub(super) struct Resolver {
    groups: BTreeMap<u64, Gta6Mount>,
    placements: Option<placement_cache::Index>,
}

fn kind(group: &Gta6Mount, entry: &Gta6Entry) -> Option<Gta6Kind> {
    let code = group
        .archive
        .entry_extra(entry.index as usize)?
        .nested?
        .resource_type;
    Gta6Kind::of(entry.class, Some(code))
        .filter(|&value| value != Gta6Kind::Resource)
        .or_else(|| Gta6Kind::from_type_code(code))
}

fn sections(
    group: &Gta6Mount,
    file: &mut fs::File,
    keys: &GtaViKeys,
    row: &Gta6Entry,
) -> Result<Rpf9Sections> {
    let layout = group
        .archive
        .entry_extra(row.index as usize)
        .and_then(|extra| extra.nested)
        .ok_or("Descripteur de ressource absent")?;
    let bytes = read_row_by_chunks(group, file, keys, row.index)?;
    read_inflated(&bytes, (layout.virtual_size & !0xf) as usize)
}

fn section_patch(group: &Gta6Mount, entry: u32, sections: Rpf9Sections) -> BodyPatch {
    BodyPatch {
        base: group.base,
        entry,
        body: [sections.virtual_section, sections.physical].concat(),
    }
}

impl Resolver {
    pub(super) fn plan(
        &mut self,
        file: &mut fs::File,
        keys: &GtaViKeys,
        game: &Path,
        facade: &mapper_export::Facade,
    ) -> Result<(Vec<BodyPatch>, Vec<PatchPlan>)> {
        let label = facade
            .label
            .strip_suffix(".#dr")
            .ok_or("Ce placement ne désigne pas un drawable individuel")?;
        if label.is_empty() || name_hash32(label.as_bytes()) != facade.model {
            return Err("Le nom du modèle ne correspond pas à son identifiant d’origine".into());
        }
        let hash = name_hash64(label.as_bytes());
        if self.groups.is_empty() {
            let root = Gta6Mount::open_root(file, keys)?;
            for entry in root
                .archive
                .entries
                .iter()
                .filter(|row| row.is_nested_archive() && row.start.is_some())
            {
                self.groups
                    .insert(entry.name64, root.open_nested(file, entry, keys)?);
            }
        }
        let matched: Vec<_> = self
            .groups
            .values()
            .flat_map(|group| {
                group
                    .archive
                    .entries
                    .iter()
                    .filter(move |row| {
                        row.name64 == hash && kind(group, row) == Some(Gta6Kind::Drawable)
                    })
                    .map(move |row| (group, row))
            })
            .collect();
        let [(group, row)] = matched.as_slice() else {
            return Err(format!(
                "Le maillage doit correspondre à une entrée unique de levels.rpf ({} trouvées)",
                matched.len()
            )
            .into());
        };
        let original = sections(group, file, keys, row)?;
        if self.placements.is_none() {
            self.placements = Some(placement_cache::Index::open(game)?);
        }
        let position = std::array::from_fn(|i| facade.pose[3][i]);
        let nearby = self.placements.as_ref().unwrap().near(position);
        confirm_placement(&self.groups, &nearby, file, keys, facade, hash)?;
        println!(
            "Maillage résolu {hash:016x}, secteur à {:#x}, {} octets virtuels",
            group.base,
            original.virtual_section.len()
        );
        let model = read_drawable(&original.virtual_section, Some(&original.physical))?;
        if model.bound.is_some() {
            return Err(
                "Le modèle contient une collision intégrée qui demande un export spécifique".into(),
            );
        }
        let requested = facade
            .openings
            .iter()
            .map(|&cut| checked_direction(&model, cut))
            .collect::<Result<Vec<_>>>()?;
        let mut volumes = requested.clone();
        let collisions = find_collisions(group, file, keys, facade, &mut volumes, true)?;
        let cut_visual = visual_cut::carve_volumes(&original, &volumes)?;
        let mut visual = super::resource_pack::visual(&original, &cut_visual).or_else(|_| {
            visual_cut::reclaim_vertices(&original, &cut_visual, |work| {
                super::resource_pack::visual(&original, work)
            })
        })?;
        let mut edited = Vec::new();
        for (row, value) in collisions {
            let fixed = value
                .rebuild()
                .map_err(|why| format!("Ressource de collision {row} · {why}"))?;
            edited.push((row, value.original, fixed));
        }
        let pairs = edited
            .iter()
            .map(|(_, old, new)| (old, new))
            .collect::<Vec<_>>();
        let mut visual_patch = section_patch(group, row.index, visual.clone());
        let mut plan = plan_patch(file, keys, &visual_patch);
        if matches!(plan, Err(PatchRefusal::ChunkDoesNotFit { .. }))
            && original.physical.len() % 0x10000 != 0
        {
            for slack in [256, 512, 1024] {
                let pack = |work: &Rpf9Sections| {
                    super::resource_pack::visual_with_tail_slack(&original, work, slack)
                };
                let Ok(candidate) = pack(&cut_visual)
                    .or_else(|_| visual_cut::reclaim_vertices(&original, &cut_visual, pack))
                else {
                    continue;
                };
                let patch = section_patch(group, row.index, candidate.clone());
                if let Ok(alternate) = plan_patch(file, keys, &patch) {
                    println!("Maillage vérifié après redistribution des tampons hors de la fin de page GPU");
                    plan = Ok(alternate);
                    visual_patch = patch;
                    visual = candidate;
                    break;
                }
            }
        }
        let mut plans = vec![plan.map_err(|why| format!("Maillage {} : {why}", row.index))?];
        mapper_export::verify_passages(&original, &visual, &pairs, facade.pose, &volumes)?;
        let mut patches = vec![visual_patch];
        for (row, _, new) in edited {
            let patch = section_patch(group, row, new);
            plans.push(
                plan_patch(file, keys, &patch).map_err(|why| format!("Collision {row} : {why}"))?,
            );
            patches.push(patch);
        }
        for (index, (&before, &after)) in requested.iter().zip(&volumes).enumerate() {
            if after.depth_length() > before.depth_length() {
                let metres = |depth: f32| format!("{depth:.2}").replace('.', ",");
                mapper_message("MAPPER_EXPORT_NOTE", &format!("{} · Ouverture {} · profondeur ajustée de {} m à {} m pour traverser le mur.", facade.label.trim_end_matches(".#dr"), index + 1, metres(before.depth_length()), metres(after.depth_length())));
            }
        }
        Ok((patches, plans))
    }
}

fn confirm_placement(
    groups: &BTreeMap<u64, Gta6Mount>,
    nearby: &BTreeSet<(u64, u64)>,
    file: &mut fs::File,
    keys: &GtaViKeys,
    facade: &mapper_export::Facade,
    hash: u64,
) -> Result<()> {
    let mut matching = BTreeSet::new();
    let mut placed_here = false;
    let mut missed = 0;
    for (archive, map_hash) in nearby {
        let Some(group) = groups.get(archive) else {
            continue;
        };
        let row = mapper_export::entry(group, *map_hash)?;
        let parsed = sections(group, file, keys, row)
            .and_then(|body| Ok(map::from_sections(&body.virtual_section, &body.physical)?));
        let data = match parsed {
            Ok(MapBody::Data(data)) => data,
            _ => {
                missed += 1;
                continue;
            }
        };
        if data
            .prop_lists
            .iter()
            .chain(&data.grass_lists)
            .any(|list| list.archetype_name == facade.model && list.instances != 0)
        {
            return Err("Ce maillage sert aussi à des instances groupées".into());
        }
        for entity in data
            .entities
            .into_iter()
            .filter(|entity| entity.archetype_word == hash || entity.archetype_name == facade.model)
        {
            matching.insert(entity.position.map(|p| (p * 100.0).round() as i32));
            if entity
                .position
                .into_iter()
                .zip(facade.pose[3])
                .all(|(a, b)| (a - b).abs() <= 0.02)
            {
                println!(
                    "Placement vérifié dans la carte {:016x}, LOD {}, parent {}, enfants {}",
                    row.name64, entity.lod_level, entity.parent_index, entity.num_children
                );
                let [x, y, z, w] = entity.model_rotation();
                let imaginary = [x, y, z];
                let matrix_matches = (0..3).all(|axis| {
                    let mut basis = [0.0; 3];
                    basis[axis] = 1.0;
                    let cross_axis = cross(imaginary, basis);
                    let next = cross(imaginary, cross_axis);
                    let scale = if axis == 2 {
                        entity.scale_z
                    } else {
                        entity.scale_xy
                    };
                    (0..3).all(|i| {
                        (scale * (basis[i] + 2.0 * (w * cross_axis[i] + next[i]))
                            - facade.pose[axis][i])
                            .abs()
                            <= 0.02
                    })
                });
                placed_here |= !entity.interior
                    && matches!(entity.lod_level, 0 | 5)
                    && entity.num_children == 0
                    && matrix_matches;
            }
        }
    }
    if matching.len() > 1 {
        return Err("Le même maillage est placé plusieurs fois dans le secteur".into());
    }
    if !placed_here || missed != 0 {
        return Err(format!("Placement détaillé unique non confirmé ({} position(s), {missed} carte(s) illisible(s))", matching.len()).into());
    }
    Ok(())
}

fn checked_direction(
    drawable: &or_io::gta6::headerless::Drawable,
    mut cut: CutVolume,
) -> Result<CutVolume> {
    let hits = |candidate: CutVolume| {
        let (a, b) = candidate.ray(0.5, 0.5, 0.0);
        survey::hits_drawable(drawable, a, b)
    };
    if hits(cut) {
        return Ok(cut);
    }
    // Older projects can store an aligned box with a different depth axis.
    if !cut.is_oriented() {
        cut.depth = 1 - cut.depth;
        if hits(cut) {
            return Ok(cut);
        }
    }
    Err(format!("Le maillage ne rencontre pas le centre de l’ouverture ({:.3?}). Déplace le volume sur la paroi ou augmente sa profondeur.", cut.centre()).into())
}

struct Collision {
    original: Rpf9Sections,
    cuts: BTreeMap<usize, BTreeMap<usize, Vec<WallCut>>>,
}

impl Collision {
    fn rebuild(&self) -> Result<Rpf9Sections> {
        let mut compact = self.original.clone();
        for (&child, boxes) in &self.cuts {
            let mut modified = compact.clone();
            // Removing a box shifts the higher primitive indices. Work backwards
            // through each child so every selected index still names its original box.
            for (&primitive, cuts) in boxes.iter().rev() {
                let gaps = cuts.iter().map(|edit| edit.volume).collect::<Vec<_>>();
                modified = box_cut::split_confirmed(
                    &modified,
                    child,
                    primitive,
                    &gaps,
                    cuts.iter().any(|edit| edit.wholly_inside),
                )
                .map_err(|why| format!("boîte {child}/{primitive} · {why}"))?;
            }
            compact = match super::resource_pack::collision(&compact, &modified, child) {
                Ok(packed) => packed,
                Err(why) if boxes.len() == 1 => {
                    let (&primitive, _) = boxes.first_key_value().unwrap();
                    super::resource_pack::relocate_box_slabs(&compact, &modified, child, primitive)
                        .map_err(|detail| format!("{why} · {detail}"))?
                }
                Err(why) => return Err(why),
            };
        }
        Ok(compact)
    }
}

struct WallCut {
    volume: Opening,
    wholly_inside: bool,
}

#[derive(Clone, Copy)]
struct SolidBox {
    corner: Point,
    edges: [Point; 3],
}

impl SolidBox {
    fn project(self) -> Result<impl Fn(Point) -> Point> {
        let projections = [
            cross(self.edges[1], self.edges[2]),
            cross(self.edges[2], self.edges[0]),
            cross(self.edges[0], self.edges[1]),
        ];
        let det = dot(self.edges[0], projections[0]);
        if det.abs() <= 1e-8 {
            return Err("Boîte de collision sans volume".into());
        }
        Ok(move |point| projections.map(|axis| dot(sub(point, self.corner), axis) / det))
    }

    fn fit_depth(
        self,
        pose: [[f32; 4]; 4],
        mut cut: CutVolume,
        allow_extension: bool,
    ) -> Result<CutVolume> {
        let project = self.project()?;
        let (a, b) = cut.ray(0.5, 0.5, 0.0);
        let (a, b) = (placed(pose, a), placed(pose, b));
        let ray = sub(b, a);
        let (a, b) = (project(a), project(b));
        if (0..3).any(|axis| a[axis].min(b[axis]) <= 0.0 && a[axis].max(b[axis]) >= 1.0) {
            return Ok(cut);
        }
        let depth = cut.depth;
        let length = cut.depth_length();
        let lengths = self.edges.map(|edge| dot(edge, edge).sqrt());
        let thin = (0..3)
            .min_by(|&i, &j| lengths[i].total_cmp(&lengths[j]))
            .unwrap();
        let parallel = dot(ray, self.edges[thin]).abs() / (dot(ray, ray).sqrt() * lengths[thin]);
        let change = b[thin] - a[thin];
        if parallel < 0.99 || change.abs() < 1e-6 || segment_box(a, b, [0.0; 3], [1.0; 3]).is_none()
        {
            return Err("La profondeur de l’ouverture ne traverse pas toute la boîte de collision. Vérifie que le volume traverse la paroi.".into());
        }
        let near = -a[thin] / change;
        let far = (1.0 - a[thin]) / change;
        let front_extra = -near.min(far).min(0.0) * length;
        let back_extra = (near.max(far) - 1.0).max(0.0) * length;
        // Correct a small depth shortfall only on a wall centred on the passage.
        // A deeper mass could be another room or support and needs a deliberate cut.
        if !allow_extension || front_extra + back_extra > MAX_DEPTH_EXTENSION {
            return Err(format!("La collision du mur dépasse l’ouverture de {:.2} m au total. Augmente la profondeur et vérifie que le volume déborde des deux côtés du mur.", front_extra + back_extra).into());
        }
        cut.bounds.low[depth] -= front_extra + 0.01;
        cut.bounds.high[depth] += back_extra + 0.01;
        Ok(cut)
    }

    fn opening(self, pose: [[f32; 4]; 4], cut: CutVolume) -> Result<WallCut> {
        let local = self.project()?;
        let mut lo = [f32::INFINITY; 3];
        let mut hi = [f32::NEG_INFINITY; 3];
        for corner in cut.corners() {
            let fraction = local(placed(pose, corner));
            for (i, v) in fraction.into_iter().enumerate() {
                lo[i] = lo[i].min(v);
                hi[i] = hi[i].max(v);
            }
        }
        let volume = Opening::new(lo.map(|x| x.clamp(0.0, 1.0)), hi.map(|x| x.clamp(0.0, 1.0)))?;
        let wholly_inside = (0..8).all(|mask| {
            let mut vertex = self.corner;
            for (axis, edge) in self.edges.iter().enumerate() {
                if mask & (1 << axis) != 0 {
                    for i in 0..3 {
                        vertex[i] += edge[i];
                    }
                }
            }
            cut.contains_placed(pose, vertex, 0.002)
        });
        Ok(WallCut {
            volume,
            wholly_inside,
        })
    }
}

fn cut_rays(pose: [[f32; 4]; 4], cut: CutVolume) -> Vec<(Point, Point)> {
    let mut rays = Vec::new();
    for y in [0.15, 0.5, 0.85] {
        for z in [0.15, 0.5, 0.85] {
            let (a, b) = cut.ray(y, z, 0.2);
            rays.push((placed(pose, a), placed(pose, b)));
        }
    }
    rays
}

fn find_collisions(
    group: &Gta6Mount,
    file: &mut fs::File,
    keys: &GtaViKeys,
    facade: &mapper_export::Facade,
    volumes: &mut [CutVolume],
    allow_extension: bool,
) -> Result<BTreeMap<u32, Collision>> {
    let tests = volumes
        .iter()
        .map(|&gap| cut_rays(facade.pose, gap))
        .collect::<Vec<_>>();
    let initial_depths = volumes
        .iter()
        .map(|cut| cut.depth_length())
        .collect::<Vec<_>>();
    let mut touched = vec![false; tests.len()];
    let mut output = BTreeMap::new();
    let mut extended = false;
    let mut unreadable = 0;
    for row in group
        .archive
        .entries
        .iter()
        .filter(|row| kind(group, row) == Some(Gta6Kind::Bound))
    {
        let parsed = sections(group, file, keys, row).and_then(|body| {
            let bound = BoundHolder::Bound.read(&body)?;
            Ok((body, bound))
        });
        let (original, bound) = match parsed {
            Ok(value) => value,
            Err(_) => {
                unreadable += 1;
                continue;
            }
        };
        let mut cuts = BTreeMap::new();
        for (index, rays) in tests.iter().enumerate() {
            let rays: Vec<_> = rays
                .iter()
                .copied()
                .filter(|&(a, b)| segment_box(a, b, bound.box_min, bound.box_max).is_some())
                .collect();
            if rays.is_empty() {
                continue;
            }
            for (child_index, child) in bound.children.iter().enumerate() {
                let Some(Ok(ChildBound::Geometry(mesh))) = &child.bound else {
                    continue;
                };
                for (id, primitive) in mesh.primitives.iter().enumerate() {
                    if let Primitive::Box(vertices) = primitive {
                        let corners =
                            vertices.map(|i| placed(child.matrix, mesh.vertices[i as usize]));
                        let solid = SolidBox {
                            corner: corners[0],
                            edges: box_axes(corners),
                        };
                        if rays.iter().any(|&(a, b)| {
                            oriented_box_hit(a, b, solid.corner, solid.edges).is_some()
                        }) {
                            let before = volumes[index];
                            let fitted = solid
                                .fit_depth(facade.pose, before, allow_extension)
                                .map_err(|why| {
                                    format!(
                                        "{why} (ouverture {}, collision {:016x})",
                                        index + 1,
                                        row.name64
                                    )
                                })?;
                            if fitted.depth_length() > before.depth_length() {
                                if fitted.depth_length() - initial_depths[index]
                                    > MAX_DEPTH_EXTENSION + 0.02
                                {
                                    return Err(format!("L’ouverture {} doit traverser plusieurs épaisseurs. Augmente la profondeur et vérifie que le volume déborde des deux côtés de la paroi.", index + 1).into());
                                }
                                println!("Ouverture {} : profondeur ajustée de {:.2} m à {:.2} m sur la collision du mur", index + 1,
                                    before.depth_length(), fitted.depth_length());
                                volumes[index] = fitted;
                                extended = true;
                            }
                            let cut = solid.opening(facade.pose, fitted)?;
                            cuts.entry(child_index)
                                .or_insert_with(BTreeMap::new)
                                .entry(id)
                                .or_insert_with(Vec::new)
                                .push(cut);
                            touched[index] = true;
                        }
                    } else if let Some(tri) = collision_triangle(mesh, primitive, child.matrix) {
                        if rays.iter().any(|&(a, b)| segment_hit(a, b, tri).is_some()) {
                            return Err(format!(
                                "Collision triangulée {:016x} sur l’ouverture {}",
                                row.name64,
                                index + 1
                            )
                            .into());
                        }
                    }
                }
            }
        }
        if !cuts.is_empty() {
            println!(
                "Collision résolue {:016x}, {} boîte(s)",
                row.name64,
                cuts.values().map(BTreeMap::len).sum::<usize>()
            );
            output.insert(row.index, Collision { original, cuts });
        }
    }
    if unreadable != 0 {
        return Err(format!("{unreadable} collision(s) du secteur restent illisibles").into());
    }
    if let Some(index) = touched.iter().position(|v| !v) {
        return Err(format!(
            "Aucune boîte de mur retrouvée pour l’ouverture {}",
            index + 1
        )
        .into());
    }
    if extended {
        drop(output);
        return find_collisions(group, file, keys, facade, volumes, false);
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extends_only_the_missing_depth_on_a_confirmed_wall() -> Result<()> {
        let pose = std::array::from_fn(|i| std::array::from_fn(|j| f32::from(i == j)));
        let wall = SolidBox {
            corner: [-2.0, 0.0, 0.0],
            edges: [[4.0, 0.0, 0.0], [0.0, 1.5, 0.0], [0.0, 0.0, 3.0]],
        };
        let request = CutVolume::aligned(Opening::new([-0.6, -0.3, 0.05], [0.6, 1.1, 2.15])?, 1);
        let edit = wall.fit_depth(pose, request, true)?;
        assert_eq!(edit.bounds.low[0], request.bounds.low[0]);
        assert_eq!(edit.bounds.high[0], request.bounds.high[0]);
        assert_eq!(edit.bounds.low[2], request.bounds.low[2]);
        assert_eq!(edit.bounds.high[2], request.bounds.high[2]);
        assert!((edit.bounds.low[1] - (request.bounds.low[1] - 0.01)).abs() < 1e-5);
        assert!((edit.bounds.high[1] - 1.51).abs() < 1e-5);
        assert!(wall.fit_depth(pose, request, false).is_err());
        let beyond = SolidBox {
            edges: [[4.0, 0.0, 0.0], [0.0, 2.0, 0.0], [0.0, 0.0, 3.0]],
            ..wall
        };
        assert!(beyond.fit_depth(pose, request, true).is_err());
        let other = SolidBox {
            corner: [1.0, 0.0, 0.0],
            ..wall
        };
        assert!(other.fit_depth(pose, request, true).is_err());
        Ok(())
    }
}
