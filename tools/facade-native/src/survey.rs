//! Read-only sample of native facades and the collision resources crossing their probes.
use super::*;
use or_io::container::rpf::{
    gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Mount, GtaViKeys,
};
use or_io::gta6::headerless::{Bound, Drawable};

struct Sample {
    name: String,
    archive: u64,
    hash: u64,
    virtual_len: usize,
    pose: [[f32; 4]; 4],
    eye: Point,
}

#[derive(Clone, Copy)]
struct Ray {
    start: Point,
    end: Point,
}

#[derive(Default)]
struct Contacts {
    boxes: usize,
    triangles: usize,
    untested: usize,
}

fn vector<const N: usize>(value: &str) -> Result<[f32; N]> {
    let values = value
        .split(',')
        .map(str::parse)
        .collect::<std::result::Result<Vec<f32>, _>>()?;
    if values.iter().any(|v| !v.is_finite()) {
        return Err("Coordonnées non finies".into());
    }
    values
        .try_into()
        .map_err(|_| format!("{N} coordonnées attendues").into())
}

fn hash(value: &str) -> Result<u64> {
    Ok(u64::from_str_radix(value, 16)?)
}

fn sample(line: &str) -> Result<Sample> {
    let fields = line.split('\t').collect::<Vec<_>>();
    let [name, archive, entry, virtual_len, _, pose, eye] = fields.as_slice() else {
        return Err("Sept colonnes attendues pour un modèle".into());
    };
    let pose = vector::<16>(pose)?;
    Ok(Sample {
        name: name.to_string(),
        archive: hash(archive)?,
        hash: hash(entry)?,
        virtual_len: virtual_len.parse()?,
        pose: std::array::from_fn(|column| std::array::from_fn(|row| pose[column * 4 + row])),
        eye: vector(eye)?,
    })
}

fn entry(mount: &Gta6Mount, hash: u64) -> Result<&or_io::container::rpf::Gta6Entry> {
    let mut matching = mount
        .archive
        .entries
        .iter()
        .filter(|row| row.name64 == hash);
    let row = matching
        .next()
        .ok_or_else(|| format!("Entrée absente {hash:016x}"))?;
    if matching.next().is_some() {
        return Err(format!("Entrée ambiguë {hash:016x}").into());
    }
    Ok(row)
}

fn normal([a, b, c]: Triangle) -> Option<Point> {
    let normal = cross(sub(b, a), sub(c, a));
    let length = dot(normal, normal).sqrt();
    (length > 0.0001).then(|| normal.map(|v| v / length))
}

fn triangles(
    drawable: &Drawable,
) -> impl Iterator<Item = (usize, impl Iterator<Item = Triangle> + '_)> + '_ {
    drawable
        .levels
        .iter()
        .enumerate()
        .filter_map(|(level, models)| {
            Some((
                level,
                models
                    .as_ref()?
                    .iter()
                    .flat_map(|model| &model.geometries)
                    .filter_map(|mesh| {
                        let mesh = mesh.as_ref().ok()?;
                        let positions = mesh.positions.as_ref().ok()?;
                        Some(
                            mesh.triangles
                                .iter()
                                .map(|ids| ids.map(|id| positions[id as usize])),
                        )
                    })
                    .flatten(),
            ))
        })
}

fn pick_surface(drawable: &Drawable, sample: &Sample) -> Option<(Point, Point)> {
    let (_, faces) = triangles(drawable).next()?;
    // Sample a near-vertical surface, favouring a point close to the camera and above the base.
    // The sample camera can face several buildings, so this is not an exterior-wall classifier.
    let height = (placed(sample.pose, drawable.box_min)[2] + 1.25).max(sample.eye[2] + 0.25);
    faces
        .filter_map(|face| {
            let world = face.map(|p| placed(sample.pose, p));
            if normal(world)?[2].abs() > 0.15 {
                return None;
            }
            let min_z = world.iter().map(|p| p[2]).fold(f32::INFINITY, f32::min);
            let max_z = world.iter().map(|p| p[2]).fold(f32::NEG_INFINITY, f32::max);
            if max_z - min_z < 0.7 {
                return None;
            }
            let z = height.clamp(min_z + 0.15, max_z - 0.15);
            let mut crossings = Vec::with_capacity(2);
            for i in 0..3 {
                let j = (i + 1) % 3;
                if (world[i][2] <= z) == (world[j][2] <= z) {
                    continue;
                }
                let t = (z - world[i][2]) / (world[j][2] - world[i][2]);
                crossings.push(std::array::from_fn(|axis| {
                    face[i][axis] + t * (face[j][axis] - face[i][axis])
                }));
            }
            let [a, b] = crossings.as_slice() else {
                return None;
            };
            let width = sub(placed(sample.pose, *a), placed(sample.pose, *b));
            if dot(width, width) < 0.16 {
                return None;
            }
            let midpoint = std::array::from_fn(|axis| (a[axis] + b[axis]) * 0.5);
            let offset = sub(placed(sample.pose, midpoint), sample.eye);
            let score = offset[0].hypot(offset[1]) + 3.0 * (z - height).abs();
            Some((score, midpoint, normal(face)?))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, p, n)| (p, n))
}

fn around(point: Point, normal: Point, half: f32) -> Ray {
    Ray {
        start: std::array::from_fn(|i| point[i] - half * normal[i]),
        end: std::array::from_fn(|i| point[i] + half * normal[i]),
    }
}

fn contacts(bound: &Bound, ray: Ray) -> Option<Contacts> {
    let Ray { start, end } = ray;
    segment_box(start, end, bound.box_min, bound.box_max)?;
    let mut count = Contacts::default();
    for child in &bound.children {
        match &child.bound {
            Some(Ok(ChildBound::Geometry(geometry))) => {
                for primitive in &geometry.primitives {
                    if let Primitive::Box(vertices) = primitive {
                        let corners =
                            vertices.map(|i| placed(child.matrix, geometry.vertices[i as usize]));
                        count.boxes += usize::from(
                            oriented_box_hit(start, end, corners[0], box_axes(corners)).is_some(),
                        );
                    } else if let Some(tri) = collision_triangle(geometry, primitive, child.matrix)
                    {
                        count.triangles += usize::from(segment_hit(start, end, tri).is_some());
                    } else {
                        count.untested += 1;
                    }
                }
            }
            Some(Ok(ChildBound::Box { box_min, box_max })) => {
                let corner = placed(child.matrix, *box_min);
                let edges = std::array::from_fn(|axis| {
                    let mut edge_end = *box_min;
                    edge_end[axis] = box_max[axis];
                    sub(placed(child.matrix, edge_end), corner)
                });
                count.boxes += usize::from(oriented_box_hit(start, end, corner, edges).is_some());
            }
            Some(_) => count.untested += 1,
            None => (),
        }
    }
    Some(count)
}

pub(super) fn hits_bound(bound: &Bound, start: Point, end: Point) -> bool {
    contacts(bound, Ray { start, end }).is_some_and(|c| c.boxes + c.triangles > 0)
}

pub(super) fn hits_drawable(drawable: &Drawable, start: Point, end: Point) -> bool {
    triangles(drawable).any(|(_, mut faces)| {
        faces.any(|tri| segment_hit(start, end, tri).is_some())
    })
}

fn report_contact(probe: &str, name: &str, count: Contacts) {
    println!(
        "CONTACT\t{probe}\t{name}\tboites={}\ttriangles={}\tautres={}",
        count.boxes, count.triangles, count.untested
    );
}

// Restrict this experiment to a complete crossing of a vertical, thin collision box.
// The main survey still reports contacts that cannot be used for this test.
fn box_trial(source: &Rpf9Sections, bound: &Bound, ray: Ray) -> Result<String> {
    let mut candidates = Vec::new();
    for (child_index, child) in bound.children.iter().enumerate() {
        let Some(Ok(ChildBound::Geometry(mesh))) = &child.bound else {
            continue;
        };
        for (index, primitive) in mesh.primitives.iter().enumerate() {
            let Primitive::Box(vertices) = primitive else {
                continue;
            };
            let corners = vertices.map(|i| placed(child.matrix, mesh.vertices[i as usize]));
            let edges = box_axes(corners);
            if oriented_box_hit(ray.start, ray.end, corners[0], edges).is_some() {
                candidates.push((child_index, index, corners[0], edges));
            }
        }
    }
    let [(child, primitive, corner, edges)] = candidates.as_slice() else {
        return Err("Il faut une seule boîte de maillage sur le rayon".into());
    };
    let lengths = edges.map(|edge| dot(edge, edge).sqrt());
    let depth = (0..3)
        .min_by(|&a, &b| lengths[a].total_cmp(&lengths[b]))
        .unwrap();
    let up = (0..3)
        .max_by(|&a, &b| {
            (edges[a][2].abs() / lengths[a]).total_cmp(&(edges[b][2].abs() / lengths[b]))
        })
        .unwrap();
    if depth == up || edges[up][2].abs() < 0.99 * lengths[up] {
        return Err("La boîte du rayon ne correspond pas à un mur vertical mince".into());
    }
    let width = 3 - depth - up;
    let basis = [
        cross(edges[1], edges[2]),
        cross(edges[2], edges[0]),
        cross(edges[0], edges[1]),
    ];
    let determinant = dot(edges[0], basis[0]);
    if determinant.abs() < 1e-8 {
        return Err("La boîte est dégénérée".into());
    }
    let to_box = |p| basis.map(|axis| dot(sub(p, *corner), axis) / determinant);
    let from = to_box(ray.start);
    let to = to_box(ray.end);
    if from[depth].min(to[depth]) > 0.0 || from[depth].max(to[depth]) < 1.0 {
        return Err("Le rayon ne traverse pas toute l’épaisseur de la boîte".into());
    }
    let t = (0.5 - from[depth]) / (to[depth] - from[depth]);
    let middle: Point = std::array::from_fn(|i| from[i] + t * (to[i] - from[i]));
    let mut low = [0.0; 3];
    let mut high = [1.0; 3];
    for (axis, radius) in [(width, 0.55), (up, 1.075)] {
        low[axis] = (middle[axis] - radius / lengths[axis]).max(0.0);
        high[axis] = (middle[axis] + radius / lengths[axis]).min(1.0);
    }
    let side = if low[width] * lengths[width] >= 0.12 {
        low[width] * 0.5
    } else if (1.0 - high[width]) * lengths[width] >= 0.12 {
        (1.0 + high[width]) * 0.5
    } else {
        return Err("La boîte ne permet pas de garder un témoin latéral".into());
    };
    let shift =
        |point: Point| std::array::from_fn(|i| point[i] + (side - middle[width]) * edges[width][i]);
    let side_ray = Ray {
        start: shift(ray.start),
        end: shift(ray.end),
    };
    if oriented_box_hit(side_ray.start, side_ray.end, *corner, *edges).is_none() {
        return Err("La boîte d’origine ne bloque pas le témoin latéral".into());
    }

    let (edited, slabs) =
        box_cut::split_batch(source, *child, *primitive, &[Opening::new(low, high)?])?;
    let reread = BoundHolder::Bound.read(&edited)?;
    let blocked = |ray| contacts(&reread, ray).is_some_and(|c| c.boxes + c.triangles > 0);
    if blocked(ray) || !blocked(side_ray) {
        return Err("Échec des rayons centre ou côté après relecture de la collision".into());
    }
    Ok(format!("enfant={child}\tprimitive={primitive}\t{slabs} parties\tcentre libre, côté bloqué\t{} → {} octets virtuels", source.virtual_section.len(), edited.virtual_section.len()))
}

fn visual_fit(
    original: &Rpf9Sections,
    centre: Point,
    axis: usize,
    mount: &Gta6Mount,
    row: u32,
    file: &mut fs::File,
    keys: &GtaViKeys,
) -> Result<String> {
    let mut half = [0.55, 0.55, 1.075];
    half[axis] = 0.35;
    let opening = Opening::new(
        std::array::from_fn(|i| centre[i] - half[i]),
        std::array::from_fn(|i| centre[i] + half[i]),
    )?;
    let edited = visual_cut::carve_batch(original, &[opening])?;
    let delta = |after: usize, before: usize| after as i64 - before as i64;
    let virtual_delta = delta(edited.virtual_section.len(), original.virtual_section.len());
    let physical_delta = delta(edited.physical.len(), original.physical.len());
    if virtual_delta != 0 || physical_delta != 0 {
        return Ok(format!(
            "reallocation\t{virtual_delta:+} virtuel\t{physical_delta:+} physique"
        ));
    }
    plan_patch(
        file,
        keys,
        &BodyPatch {
            base: mount.base,
            entry: row,
            body: [edited.virtual_section, edited.physical].concat(),
        },
    )?;
    Ok("blocs compatibles".into())
}

fn probe_sample(
    file: &mut fs::File,
    keys: &GtaViKeys,
    mount: &Gta6Mount,
    sample: &Sample,
) -> Result<Ray> {
    let row = entry(mount, sample.hash)?.index;
    let body = read_row_by_chunks(mount, file, keys, row)?;
    let original = read_inflated(&body, sample.virtual_len)?;
    let drawable = read_drawable(&original.virtual_section, Some(&original.physical))?;
    let (point, normal) =
        pick_surface(&drawable, sample).ok_or("Pas de surface verticale candidate")?;
    let local = around(point, normal, 0.7);
    let world = Ray {
        start: placed(sample.pose, local.start),
        end: placed(sample.pose, local.end),
    };
    let hits = triangles(&drawable)
        .map(|(level, faces)| {
            let n = faces
                .filter(|&tri| segment_hit(local.start, local.end, tri).is_some())
                .count();
            format!("{level}:{n}")
        })
        .collect::<Vec<_>>()
        .join(",");
    let axis = (0..2).find(|&axis| {
        normal[axis].abs() > 0.999 && normal[1 - axis].abs() <= 0.005 && normal[2].abs() <= 0.005
    });
    println!("MODELE\t{}\t{:016x}\tLOD={hits}\tintegree={}\torientation={}\tpoint={:.3?}\tray={:.3?} → {:.3?}",
        sample.name, sample.hash, drawable.bound.is_some(), if axis.is_some() { "alignee" } else { "oblique" },
        placed(sample.pose, point), world.start, world.end);
    if let Some(count) = drawable
        .bound
        .as_ref()
        .and_then(|bound| contacts(bound, local))
    {
        report_contact(&sample.name, "collision integrée", count);
    }
    if let Some(axis) = axis {
        println!(
            "DECOUPE\t{}\t{}",
            sample.name,
            visual_fit(&original, point, axis, mount, row, file, keys)
                .unwrap_or_else(|error| format!("refus\t{error}"))
        );
    }
    Ok(world)
}

pub(super) fn run(source: &Path, exe: &Path, models: &Path, collisions: &Path) -> Result<()> {
    let time = std::time::Instant::now();
    let samples = fs::read_to_string(models)?
        .lines()
        .filter(|line| !line.is_empty())
        .map(sample)
        .collect::<Result<Vec<_>>>()?;
    let locations = fs::read_to_string(collisions)?;
    let mut file = fs::File::open(source)?;
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let root = Gta6Mount::open_root(&mut file, &keys)?;
    let groups = samples
        .iter()
        .map(|sample| sample.archive)
        .collect::<std::collections::BTreeSet<_>>();
    for group in groups {
        let mount = root.open_nested(&mut file, entry(&root, group)?, &keys)?;
        let mut probes = Vec::new();
        for sample in samples.iter().filter(|sample| sample.archive == group) {
            match probe_sample(&mut file, &keys, &mount, sample) {
                Ok(ray) => probes.push((sample.name.as_str(), ray)),
                Err(error) => println!("MODELE_NON_SONDE\t{}\t{error}", sample.name),
            }
        }
        if group == 0xd79eb8429f30365d {
            probes.push((
                "Tequesta_temoin",
                Ray {
                    start: [-964.575, -1525.880, 3.550],
                    end: [-965.560, -1525.710, 3.550],
                },
            ));
        }
        let mut decoded = 0;
        let mut unreadable = 0;
        for line in locations.lines().filter(|line| !line.is_empty()) {
            let fields = line.split('\t').collect::<Vec<_>>();
            let [archive, row, name] = fields.as_slice() else {
                return Err("Trois colonnes attendues pour une collision".into());
            };
            if hash(archive)? != group {
                continue;
            }
            let row = entry(&mount, hash(row)?)?.index;
            let bound = read_row_by_chunks(&mount, &mut file, &keys, row)
                .map_err(Into::into)
                .and_then(|body| read_collision(&body))
                .and_then(|sections| {
                    let bound = BoundHolder::Bound.read(&sections)?;
                    Ok((sections, bound))
                });
            let (sections, bound) = match bound {
                Ok(bound) => bound,
                Err(error) => {
                    unreadable += 1;
                    println!("COLLISION_NON_LUE\t{group:016x}\t{name}\t{error}");
                    continue;
                }
            };
            decoded += 1;
            for &(probe, ray) in &probes {
                if let Some(count) = contacts(&bound, ray) {
                    let single_box = count.boxes == 1 && count.triangles == 0;
                    if count.boxes + count.triangles + count.untested > 0 {
                        report_contact(probe, name, count);
                    }
                    if single_box && probe != "Tequesta_temoin" {
                        let outcome = box_trial(&sections, &bound, ray)
                            .unwrap_or_else(|error| format!("refus\t{error}"));
                        println!("ESSAI_BOITE\t{probe}\t{name}\t{outcome}");
                    }
                }
            }
        }
        println!("SECTEUR\t{group:016x}\trayons={}\tcollisions_lues={decoded}\tcollisions_non_lues={unreadable}", probes.len());
    }
    println!("DUREE\t{:.2} s", time.elapsed().as_secs_f32());
    Ok(())
}
