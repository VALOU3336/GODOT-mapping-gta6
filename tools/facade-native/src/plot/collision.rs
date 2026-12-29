//! The collision shapes that stand in a plot, deleted in place: the arrays close up, the trees are
//! fitted again and the file keeps its size. What a file cannot have deleted is put far under the
//! ground instead, one volume of the file at a time.
use std::collections::{BTreeMap, BTreeSet, HashSet};

use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::headerless::{
    fit_composite_box, reshape_bound_body, write_bound, write_bound_vertices, write_drawable_bound,
    Bound, BoundChild, BoundGeometry, BoundHolder, BoundReshape, ChildBound, Primitive,
};

use super::shape::{cross, dot, sub, Bounds, Solid, Stance, Volume, P3};
use super::{Point, Result};

/// How far under its place the last shape of a file goes, which cannot be deleted.
const AWAY: f32 = 500.0;
/// How far under the lowest ground of the plots go the shapes of a volume that keeps them all.
const UNDER: f64 = 20.0;
/// How far the other shapes of such a volume may move: its places are written with less precision.
const SHIFT: f32 = 0.02;
/// No neighbour across an edge of a triangle.
const OPEN: u16 = 0xFFFF;
/// Shapes this close around a kept original belong to it.
const ITS_OWN: f64 = 0.05;

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub(super) struct Cleared {
    pub primitives: usize,
    /// Shapes that cross the edge of a plot and stay.
    pub kept: usize,
    /// Shapes that stand whole in a plot and could not be taken out.
    pub stuck: usize,
}

fn primitive(mesh: &BoundGeometry, shape: &Primitive, place: &impl Fn(Point) -> P3) -> Solid {
    let at = |i: u16| place(mesh.vertices[usize::from(i)]);
    match *shape {
        Primitive::Triangle { vertices, .. } => Solid::triangle(vertices.map(at)),
        Primitive::Sphere { centre, radius } => Solid::round(vec![at(centre)], radius.into()),
        Primitive::Capsule { ends, radius } | Primitive::Cylinder { ends, radius } => {
            Solid::round(ends.map(at).to_vec(), radius.into())
        }
        Primitive::Box(alternate) => {
            let [a, b, c, d] = alternate.map(at);
            // Each other corner faces one of these across the box.
            let facing =
                |p: P3| -> P3 { std::array::from_fn(|i| (a[i] + b[i] + c[i] + d[i]) / 2.0 - p[i]) };
            Solid::block([a, facing(b), facing(c), d, facing(d), c, b, facing(a)])
        }
    }
}

/// A child that is itself a shape, taken as its box.
fn lone(shape: &ChildBound, place: &impl Fn(Point) -> P3) -> Option<Solid> {
    let (half, _) = shape.extent()?;
    let centre = match *shape {
        ChildBound::Sphere { centre, .. }
        | ChildBound::TaperedCapsule { centre, .. }
        | ChildBound::Disc { centre, .. }
        | ChildBound::Cylinder { centre, .. }
        | ChildBound::Hull { centre, .. }
        | ChildBound::Frustum { centre, .. } => centre,
        ChildBound::Capsule {
            box_min, box_max, ..
        }
        | ChildBound::Box { box_min, box_max } => {
            std::array::from_fn(|i| (box_min[i] + box_max[i]) / 2.0)
        }
        ChildBound::Geometry(_) => return None,
    };
    Some(Solid::block(std::array::from_fn(|k| {
        place(std::array::from_fn(|i| match k >> i & 1 {
            0 => centre[i] - half[i],
            _ => centre[i] + half[i],
        }))
    })))
}

/// How a shape stands towards the plots, the shapes of a kept original being left out of them.
fn fate(solid: &Solid, plots: &[Volume], kept: &[Bounds]) -> Stance {
    match solid.stance(plots) {
        Stance::Outside => Stance::Outside,
        _ if (kept.iter()).any(|b| solid.points.iter().all(|p| b.holds(*p, ITS_OWN))) => {
            Stance::Outside
        }
        stance => stance,
    }
}

fn placed(m: &[[f32; 4]; 4], p: Point) -> Point {
    std::array::from_fn(|i| p[0] * m[0][i] + p[1] * m[1][i] + p[2] * m[2][i] + m[3][i])
}

/// The shapes of one child to delete, ascending; `None` where the whole child goes.
type Doomed = (usize, Option<Vec<usize>>);

/// What became of a child that holds shapes to delete.
enum Outcome {
    /// It was deleted.
    Gone,
    /// It lies whole under its place.
    Sunk,
    /// These shapes were deleted.
    Cut(Vec<usize>),
    /// These shapes lie under the ground and the child holds as many as before.
    Buried(Vec<usize>),
}

/// How many shapes a child holds.
fn size(child: &BoundChild) -> usize {
    match &child.bound {
        Some(Ok(ChildBound::Geometry(mesh))) => mesh.primitives.len(),
        _ => 1,
    }
}

/// Gives `read` every shape of `bound`, placed.
pub(super) fn each_shape(
    bound: &Bound,
    place: &impl Fn(Point) -> P3,
    mut read: impl FnMut(&Solid),
) {
    for child in &bound.children {
        let place = |p: Point| place(placed(&child.matrix, p));
        match &child.bound {
            Some(Ok(ChildBound::Geometry(mesh))) => {
                for shape in &mesh.primitives {
                    read(&primitive(mesh, shape, &place));
                }
            }
            Some(Ok(shape)) => {
                if let Some(solid) = lone(shape, &place) {
                    read(&solid);
                }
            }
            _ => {}
        }
    }
}

fn doomed(
    bound: &Bound,
    place: &impl Fn(Point) -> P3,
    plots: &[Volume],
    kept: &[Bounds],
) -> (Vec<Doomed>, Cleared) {
    let mut all = Vec::new();
    let mut cleared = Cleared::default();
    for (index, child) in bound.children.iter().enumerate() {
        let place = |p: Point| place(placed(&child.matrix, p));
        match &child.bound {
            Some(Ok(ChildBound::Geometry(mesh))) => {
                let mut gone = Vec::new();
                for (k, shape) in mesh.primitives.iter().enumerate() {
                    match fate(&primitive(mesh, shape, &place), plots, kept) {
                        Stance::Inside => gone.push(k),
                        Stance::Crossing => cleared.kept += 1,
                        Stance::Outside => {}
                    }
                }
                if gone.is_empty() {
                    continue;
                }
                if gone.len() == mesh.primitives.len() {
                    all.push((index, None));
                } else if mesh.bvh.is_none() {
                    // A convex child has no tree: its shapes only go together.
                    cleared.stuck += gone.len();
                } else {
                    all.push((index, Some(gone)));
                }
            }
            Some(Ok(shape)) => match lone(shape, &place).map(|s| fate(&s, plots, kept)) {
                Some(Stance::Inside) => all.push((index, None)),
                Some(Stance::Crossing) => cleared.kept += 1,
                _ => {}
            },
            _ => {}
        }
    }
    (all, cleared)
}

/// The lowest and the highest corner of the box of a file's bound.
pub(super) fn span(bound: &[u8]) -> Option<[Point; 2]> {
    let vector = |at: usize| -> Option<Point> {
        let mut out = [0.0; 3];
        for (i, slot) in out.iter_mut().enumerate() {
            *slot = f32::from_le_bytes(bound.get(at + 4 * i..at + 4 * i + 4)?.try_into().ok()?);
        }
        Some(out)
    };
    Some([vector(0x30)?, vector(0x20)?])
}

/// Whether the bound of a file reaches one of the plots above its ground.
pub(super) fn reaches(bound: &[u8], plots: &[Volume]) -> bool {
    let Some([lo, hi]) = span(bound) else {
        return false;
    };
    let corners = std::array::from_fn(|k| {
        std::array::from_fn(|i| f64::from(if k >> i & 1 == 0 { lo[i] } else { hi[i] }))
    });
    Solid::block(corners).stance(plots) != Stance::Outside
}

/// Deletes from the bound `holder` names in `base` every shape that stands whole in a plot, except
/// those of the originals in `kept`. `place` puts a point of the bound in the world. A child that
/// refuses to lose shapes has them put under the ground, and never stops the others.
pub(super) fn clear(
    base: &Rpf9Sections,
    holder: BoundHolder,
    place: impl Fn(Point) -> P3,
    plots: &[Volume],
    kept: &[Bounds],
) -> Result<(Rpf9Sections, Cleared)> {
    let bound = holder.read(base)?;
    let (all, mut cleared) = doomed(&bound, &place, plots, kept);
    if all.is_empty() {
        return Ok((base.clone(), cleared));
    }
    let lowest = plots.iter().map(|v| v.zmin).fold(f64::MAX, f64::min);
    let mut body = base.clone();
    let mut left = bound.children.len();
    let mut done = BTreeMap::new();
    // Backwards, so that an index still names the shape it was read for.
    for (child, shapes) in all.iter().rev() {
        let count = (shapes.as_ref()).map_or_else(|| size(&bound.children[*child]), Vec::len);
        let shapes = shapes.as_deref();
        let edited = (removed(&body, holder, *child, shapes, left))
            .or_else(|_| sunk(&body, holder, *child, shapes))
            .or_else(|_| buried(&body, holder, &place, *child, shapes, lowest));
        let Ok((edited, outcome)) = edited else {
            cleared.stuck += count;
            continue;
        };
        let taken = match &outcome {
            Outcome::Buried(shapes) => shapes.len(),
            _ => count,
        };
        left -= usize::from(matches!(outcome, Outcome::Gone));
        cleared.primitives += taken;
        cleared.stuck += count - taken;
        done.insert(*child, outcome);
        body = edited;
    }
    if body.physical != base.physical {
        return Err("La taille d’une collision a changé".into());
    }
    prove(&bound, &holder.read(&body)?, &done, &place, lowest)?;
    Ok((body, cleared))
}

type Edited = Result<(Rpf9Sections, Outcome)>;

/// `body` with the shapes of a child deleted, or the child itself where `shapes` is `None` and it
/// is not the last of the `left` ones.
fn removed(
    body: &Rpf9Sections,
    holder: BoundHolder,
    child: usize,
    shapes: Option<&[usize]>,
    left: usize,
) -> Edited {
    let mut edited = body.clone();
    let outcome = match shapes {
        Some(shapes) => {
            for &primitive in shapes.iter().rev() {
                let op = BoundReshape::DeletePrimitive { child, primitive };
                reshape_bound_body(&mut edited, holder, &op)?;
            }
            Outcome::Cut(shapes.to_vec())
        }
        None if left > 1 => {
            reshape_bound_body(&mut edited, holder, &BoundReshape::DeleteChild { child })?;
            Outcome::Gone
        }
        None => return Err("Une collision garde un volume au moins".into()),
    };
    match edited.virtual_section.len() == body.virtual_section.len() {
        true => Ok((edited, outcome)),
        false => Err("La taille d’une collision a changé".into()),
    }
}

/// `body` with a whole child moved far under its place.
fn sunk(
    body: &Rpf9Sections,
    holder: BoundHolder,
    child: usize,
    shapes: Option<&[usize]>,
) -> Edited {
    if holder != BoundHolder::Bound || shapes.is_some() {
        return Err("Ce volume de collision ne se déplace pas".into());
    }
    let mut body = body.clone();
    let mut edited = holder.read(&body)?;
    edited.children[child].matrix[3][2] -= AWAY;
    fit_composite_box(&mut edited)?;
    write_bound(&mut body.virtual_section, &edited)?;
    Ok((body, Outcome::Sunk))
}

/// The vertices a shape names.
fn corners(shape: &Primitive) -> Vec<u16> {
    match *shape {
        Primitive::Triangle { vertices, .. } => vertices.to_vec(),
        Primitive::Sphere { centre, .. } => vec![centre],
        Primitive::Capsule { ends, .. } | Primitive::Cylinder { ends, .. } => ends.to_vec(),
        Primitive::Box(corners) => corners.to_vec(),
    }
}

/// `body` with the shapes of a child, all of them where `shapes` is `None`, moved under `lowest`:
/// the child keeps its counts and its materials. A shape that shares its vertices with one that
/// stays can only follow where it is a triangle, given the vertices of another that goes.
fn buried(
    body: &Rpf9Sections,
    holder: BoundHolder,
    place: &impl Fn(Point) -> P3,
    child: usize,
    shapes: Option<&[usize]>,
    lowest: f64,
) -> Edited {
    let mut body = body.clone();
    let mut edited = holder.read(&body)?;
    let changed = &mut edited.children[child];
    let matrix = changed.matrix;
    let Some(Ok(ChildBound::Geometry(mesh))) = &mut changed.bound else {
        return Err("Seul un volume de triangles perd des formes".into());
    };
    let gone = match shapes {
        Some(shapes) => shapes.iter().copied().collect(),
        None => (0..mesh.primitives.len()).collect(),
    };
    let place = |p: Point| place(placed(&matrix, p));
    let gone = bury(mesh, gone, &place, lowest).ok_or("Aucune forme ne peut être enterrée")?;
    match holder {
        BoundHolder::Drawable => {
            write_drawable_bound(&mut body.virtual_section, &body.physical, &edited)?
        }
        BoundHolder::Bound => {
            write_bound(&mut body.virtual_section, &edited)?;
            write_bound_vertices(&mut body.virtual_section, &edited)?;
        }
        BoundHolder::Fragment => return Err("La collision d’un fragment reste entière".into()),
    }
    Ok((body, Outcome::Buried(gone)))
}

/// Moves the shapes `gone` of `mesh` under `lowest`; those that went, `None` where none could.
fn bury(
    mesh: &mut BoundGeometry,
    mut gone: BTreeSet<usize>,
    place: &impl Fn(Point) -> P3,
    lowest: f64,
) -> Option<Vec<usize>> {
    mesh.bvh?;
    let at = |v: &[Point], i: u16| place(v[usize::from(i)]);
    let (own, spare) = loop {
        let staying = (mesh.primitives.iter().enumerate()).filter(|(k, _)| !gone.contains(k));
        let used: HashSet<u16> = staying.flat_map(|(_, p)| corners(p)).collect();
        let own = |k: usize| {
            corners(&mesh.primitives[k])
                .iter()
                .all(|v| !used.contains(v))
        };
        let spare = gone.iter().find_map(|&k| match mesh.primitives[k] {
            Primitive::Triangle { vertices, .. } if own(k) => {
                let [a, b, c] = vertices.map(|i| at(&mesh.vertices, i));
                let normal = cross(sub(b, a), sub(c, a));
                (dot(normal, normal) > 1e-8).then_some(vertices)
            }
            _ => None,
        });
        let held: Vec<usize> = (gone.iter().copied())
            .filter(|&k| {
                let follows =
                    spare.is_some() && matches!(mesh.primitives[k], Primitive::Triangle { .. });
                !own(k) && !follows
            })
            .collect();
        if held.is_empty() {
            let own: BTreeSet<u16> = (gone.iter())
                .flat_map(|&k| corners(&mesh.primitives[k]))
                .filter(|v| !used.contains(v))
                .collect();
            break (own, spare);
        }
        for k in held {
            gone.remove(&k);
        }
    };
    if gone.is_empty() {
        return None;
    }
    let mut rewired = HashSet::new();
    for &k in &gone {
        let shared = corners(&mesh.primitives[k])
            .iter()
            .any(|v| !own.contains(v));
        if let (true, Some(vertices)) = (shared, spare) {
            mesh.primitives[k] = Primitive::Triangle {
                vertices,
                neighbours: [OPEN; 3],
                edges: [0xFF; 3],
            };
            rewired.insert(k as u16);
        }
    }
    for shape in &mut mesh.primitives {
        if let Primitive::Triangle {
            neighbours, edges, ..
        } = shape
        {
            for (neighbour, edge) in neighbours.iter_mut().zip(edges) {
                if rewired.contains(neighbour) {
                    (*neighbour, *edge) = (OPEN, 0xFF);
                }
            }
        }
    }
    let round = |k: &usize| match mesh.primitives[*k] {
        Primitive::Sphere { radius, .. }
        | Primitive::Capsule { radius, .. }
        | Primitive::Cylinder { radius, .. } => f64::from(radius),
        // The corners a box does not state may be over those it does.
        Primitive::Box(c) => {
            let z = c.map(|i| at(&mesh.vertices, i)[2]);
            z.iter().copied().fold(f64::MIN, f64::max) - z.iter().copied().fold(f64::MAX, f64::min)
        }
        Primitive::Triangle { .. } => 0.0,
    };
    let top = (own.iter().map(|i| at(&mesh.vertices, *i)[2])).fold(f64::MIN, f64::max)
        + gone.iter().map(round).fold(0.0, f64::max);
    let drop = top - lowest + UNDER;
    // The same way down, in the axes of the volume.
    let origin = place([0.0; 3]);
    let down: Point = std::array::from_fn(|axis| {
        let along = sub(
            place(std::array::from_fn(|i| f32::from(u8::from(i == axis)))),
            origin,
        );
        (-drop * along[2] / dot(along, along)) as f32
    });
    for i in own {
        for (value, by) in mesh.vertices[usize::from(i)].iter_mut().zip(down) {
            *value += by;
        }
    }
    Some(gone.into_iter().collect())
}

/// A shape as its corners, its size and its material, whatever its index.
fn identity(mesh: &BoundGeometry, k: usize) -> (u8, Vec<u16>, u32, Option<u16>) {
    let (kind, points, radius) = match mesh.primitives[k] {
        Primitive::Triangle { vertices, .. } => (0, vertices.to_vec(), 0.0),
        Primitive::Sphere { centre, radius } => (1, vec![centre], radius),
        Primitive::Capsule { ends, radius } => (2, ends.to_vec(), radius),
        Primitive::Box(corners) => (3, corners.to_vec(), 0.0),
        Primitive::Cylinder { ends, radius } => (4, ends.to_vec(), radius),
    };
    (kind, points, radius.to_bits(), mesh.primitive_key(k))
}

/// Whether `after` is `before` with the shapes `gone` under `lowest` and the others in their place.
fn only_buried(
    before: &BoundGeometry,
    after: &BoundGeometry,
    gone: &[usize],
    place: &impl Fn(Point) -> P3,
    lowest: f64,
) -> bool {
    let near = |i: u16| {
        let (a, b) = (
            before.vertices[usize::from(i)],
            after.vertices[usize::from(i)],
        );
        a.iter().zip(b).all(|(a, b)| (a - b).abs() <= SHIFT)
    };
    before.vertices.len() == after.vertices.len()
        && before.primitives.len() == after.primitives.len()
        && (0..before.primitives.len()).all(|k| match gone.binary_search(&k) {
            Ok(_) => {
                let solid = primitive(after, &after.primitives[k], place);
                (solid.points.iter()).all(|p| p[2] + solid.grown < lowest)
            }
            Err(_) => {
                identity(before, k) == identity(after, k)
                    && corners(&before.primitives[k]).into_iter().all(near)
            }
        })
}

/// Refuses a result that is not `before` less the shapes `done` says are gone.
fn prove(
    before: &Bound,
    after: &Bound,
    done: &BTreeMap<usize, Outcome>,
    place: &impl Fn(Point) -> P3,
    lowest: f64,
) -> Result<()> {
    let mut left = after.children.iter();
    for (i, old) in before.children.iter().enumerate() {
        let outcome = done.get(&i);
        if matches!(outcome, Some(Outcome::Gone)) {
            continue;
        }
        let new = left.next().ok_or("Une collision a perdu un volume")?;
        let mut matrix = old.matrix;
        if matches!(outcome, Some(Outcome::Sunk)) {
            matrix[3][2] -= AWAY;
        }
        let gone = match outcome {
            Some(Outcome::Cut(gone)) => &gone[..],
            _ => &[],
        };
        let same = match (&old.bound, &new.bound) {
            (Some(Ok(ChildBound::Geometry(a))), Some(Ok(ChildBound::Geometry(b))))
                if matches!(outcome, Some(Outcome::Buried(_))) =>
            {
                let Some(Outcome::Buried(gone)) = outcome else {
                    continue;
                };
                let place = |p: Point| place(placed(&old.matrix, p));
                only_buried(a, b, gone, &place, lowest)
            }
            (Some(Ok(ChildBound::Geometry(a))), Some(Ok(ChildBound::Geometry(b)))) => {
                a.vertices == b.vertices
                    && b.primitives.len() + gone.len() == a.primitives.len()
                    && ((0..a.primitives.len()).filter(|k| gone.binary_search(k).is_err()))
                        .enumerate()
                        .all(|(now, was)| identity(a, was) == identity(b, now))
            }
            (a, b) => format!("{a:?}") == format!("{b:?}"),
        };
        if !same || new.matrix != matrix || new.flags != old.flags {
            return Err("Une collision voisine a changé".into());
        }
    }
    match left.next() {
        None => Ok(()),
        Some(_) => Err("Une collision contient un volume de trop".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PLOT: [f64; 7] = [0.0, 0.0, 0.0, 10.0, 0.0, 3.0, 3.0];

    fn fated(mesh: &BoundGeometry, k: usize, kept: &[Bounds]) -> Stance {
        let place = |p: Point| p.map(f64::from);
        let solid = primitive(mesh, &mesh.primitives[k], &place);
        fate(&solid, &[Volume::new("a", PLOT)], kept)
    }

    /// A box by its corners along the axes, as a primitive states it.
    fn boxed(lo: Point, hi: Point) -> BoundGeometry {
        BoundGeometry {
            box_min: lo,
            box_max: hi,
            vertices: vec![
                lo,
                [hi[0], hi[1], lo[2]],
                [hi[0], lo[1], hi[2]],
                [lo[0], hi[1], hi[2]],
            ],
            primitives: vec![
                Primitive::Box([0, 1, 2, 3]),
                Primitive::Sphere {
                    centre: 0,
                    radius: 0.5,
                },
                Primitive::Capsule {
                    ends: [0, 1],
                    radius: 0.1,
                },
            ],
            material_ids: Vec::new(),
            primitive_materials: Vec::new(),
            bvh: None,
            unknown_shapes: Vec::new(),
        }
    }

    #[test]
    fn shapes_inside_go_and_those_across_the_edge_stay() {
        assert_eq!(
            fated(&boxed([0.0, 0.0, 0.0], [1.0, 1.0, 3.0]), 0, &[]),
            Stance::Inside
        );
        assert_eq!(
            fated(&boxed([2.0, 0.0, 0.0], [4.0, 1.0, 3.0]), 0, &[]),
            Stance::Crossing
        );
        assert_eq!(
            fated(&boxed([3.0, 0.0, 0.0], [4.0, 1.0, 3.0]), 0, &[]),
            Stance::Outside
        );
        // The ground of the plot, a floor under it, a ball on it.
        assert_eq!(
            fated(&boxed([-2.0, -2.0, -1.0], [2.0, 2.0, 0.1]), 0, &[]),
            Stance::Outside
        );
        assert_eq!(
            fated(&boxed([0.0, 0.0, 0.0], [1.0, 1.0, 3.0]), 1, &[]),
            Stance::Inside
        );
        assert_eq!(
            fated(&boxed([2.0, 0.0, 1.0], [4.0, 1.0, 3.0]), 2, &[]),
            Stance::Crossing
        );
    }

    #[test]
    fn a_box_is_rebuilt_from_its_alternate_corners() {
        let mesh = boxed([0.0, 0.0, 0.0], [1.0, 2.0, 3.0]);
        let solid = primitive(&mesh, &mesh.primitives[0], &|p| p.map(f64::from));
        for x in [0.0, 1.0] {
            for y in [0.0, 2.0] {
                for z in [0.0, 3.0] {
                    assert!(solid.points.contains(&[x, y, z]), "{x} {y} {z}");
                }
            }
        }
    }

    #[test]
    fn the_shapes_of_a_kept_original_stay() {
        let mesh = boxed([0.0, 0.0, 0.0], [1.0, 1.0, 3.0]);
        let around = Bounds {
            centre: [0.5, 0.5, 1.5],
            half: [[0.5, 0.0, 0.0], [0.0, 0.5, 0.0], [0.0, 0.0, 1.5]],
        };
        assert_eq!(fated(&mesh, 0, &[around]), Stance::Outside);
    }

    /// Two triangles of a wall on a vertex they share with a slab that crosses the edge.
    fn joined() -> BoundGeometry {
        let open = |vertices| Primitive::Triangle {
            vertices,
            neighbours: [OPEN; 3],
            edges: [0xFF; 3],
        };
        BoundGeometry {
            box_min: [0.0; 3],
            box_max: [9.0; 3],
            vertices: vec![
                [0.0, 0.0, 1.0],
                [1.0, 0.0, 1.0],
                [0.0, 0.0, 3.0],
                [2.0, 0.0, 3.0],
                [9.0, 0.0, 3.0],
                [9.0, 1.0, 3.0],
            ],
            primitives: vec![
                open([0, 1, 2]),
                Primitive::Triangle {
                    vertices: [1, 3, 2],
                    neighbours: [OPEN, 2, OPEN],
                    edges: [0xFF, 4, 0xFF],
                },
                Primitive::Triangle {
                    vertices: [3, 4, 5],
                    neighbours: [1, OPEN, OPEN],
                    edges: [4, 0xFF, 0xFF],
                },
                Primitive::Sphere {
                    centre: 4,
                    radius: 0.5,
                },
            ],
            material_ids: Vec::new(),
            primitive_materials: Vec::new(),
            bvh: Some(or_io::gta6::headerless::Bvh {
                box_min: [0.0; 3],
                box_max: [9.0; 3],
                nodes: 1,
                leaves: 1,
            }),
            unknown_shapes: Vec::new(),
        }
    }

    #[test]
    fn shapes_that_cannot_be_deleted_go_under_the_ground_and_free_their_neighbours() {
        let place = |p: Point| p.map(f64::from);
        let (before, mut mesh) = (joined(), joined());
        let gone = bury(&mut mesh, [0, 1, 3].into(), &place, 0.0).unwrap();
        // The sphere stands on a vertex the slab keeps.
        assert_eq!(gone, [0, 1]);
        assert!(only_buried(&before, &mesh, &gone, &place, 0.0));
        assert!(!only_buried(&before, &before, &gone, &place, 0.0));
        assert_eq!(
            mesh.primitives[1],
            Primitive::Triangle {
                vertices: [0, 1, 2],
                neighbours: [OPEN; 3],
                edges: [0xFF; 3]
            }
        );
        assert_eq!(
            mesh.primitives[2],
            Primitive::Triangle {
                vertices: [3, 4, 5],
                neighbours: [OPEN; 3],
                edges: [0xFF; 3]
            }
        );
        // With no triangle of its own there is nothing a shared one could follow.
        assert!(bury(&mut joined(), [1].into(), &place, 0.0).is_none());
    }

    #[test]
    fn a_turned_volume_goes_down_in_the_world() {
        // The volume lies on its side: its own y axis points up.
        let place = |p: Point| [f64::from(p[0]), -f64::from(p[2]), f64::from(p[1])];
        let (before, mut mesh) = (joined(), joined());
        let gone = bury(&mut mesh, [0].into(), &place, -5.0);
        assert!(
            gone.is_none(),
            "it shares two vertices with a shape that stays"
        );
        let gone = bury(&mut mesh, [0, 1, 2, 3].into(), &place, -5.0).unwrap();
        assert!(only_buried(&before, &mesh, &gone, &place, -5.0));
        assert!((mesh.vertices[0][2] - 1.0).abs() < 1e-6 && mesh.vertices[0][1] < -20.0);
    }

    #[test]
    fn a_file_is_read_only_where_its_box_reaches_a_plot() {
        let mut head = vec![0u8; 0x40];
        let mut put = |at: usize, p: Point| {
            for (i, v) in p.iter().enumerate() {
                head[at + 4 * i..at + 4 * i + 4].copy_from_slice(&v.to_le_bytes());
            }
        };
        put(0x20, [9.0, 9.0, 9.0]);
        put(0x30, [2.0, 2.0, -9.0]);
        let plot = |x: f64| [Volume::new("a", [x, 0.0, 0.0, 10.0, 0.0, 3.0, 3.0])];
        assert!(reaches(&head, &plot(0.0)) && !reaches(&head, &plot(-2.0)));
        assert!(!reaches(&head[..0x30], &plot(0.0)));
    }
}
