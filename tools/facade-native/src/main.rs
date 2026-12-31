use std::fs;
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

mod box_cut;
mod cut_volume;
mod ds17_export;
mod ds17_pack;
mod mapper_export;
mod native_facade;
mod placement_cache;
mod prop_trial;
mod prop_model;
mod resource_pack;
mod overlay_format;
mod plot;
mod survey;
mod stream_registry;
mod stream_model;
mod terrain_collision;
mod terrain_material;
mod stream_mesh_integrity;
mod stream_resource;
mod stream_facade;
mod tequesta_export;
mod visual_cut;

use or_io::container::rpf::{
    read_rpf9_body, write_rpf9_resource, Rpf9Form, Rpf9Role, Rpf9Sections,
};
use or_io::gta6::headerless::{
    read_drawable, replace_geometry, reshape_bound_body, BoundGeometry, BoundHolder, BoundReshape,
    ChildBound, GeometryAt, GeometryEdit, Primitive,
};

#[cfg(test)]
mod tests;

type Point = [f32; 3];
use cut_volume::CutVolume;
type Triangle = [Point; 3];
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const EPSILON: f32 = 0.0005;

fn verify_rpf_tables(source: &Path, copy: &Path, exe: &Path) -> Result<()> {
    use or_io::container::rpf::GtaViKeys;

    let keys = GtaViKeys::for_install_with(None, Some(exe))?
        .ok_or("Clés d’archive absentes de l’exécutable local")?;
    let (mut original, mut patched) = (fs::File::open(source)?, fs::File::open(copy)?);
    compare_rpf_tables(&mut original, &mut patched, &keys)?;
    Ok(())
}

fn compare_rpf_tables(original: &mut fs::File, patched: &mut fs::File, keys: &or_io::container::rpf::GtaViKeys) -> Result<Vec<(u64, u64)>> {
    use or_io::container::rpf::gta6_patch::every_table_span;

    let len = original.metadata()?.len();
    if patched.metadata()?.len() != len {
        return Err("Longueur différente pour la copie RPF9".into());
    }
    let tables = every_table_span(original, keys)?;
    if tables.is_empty() || every_table_span(patched, keys)? != tables {
        return Err("La disposition des tables RPF9 diffère dans la copie".into());
    }
    let (mut a, mut b) = (vec![0; 1 << 20], vec![0; 1 << 20]);
    let mut total = 0;
    for (start, end) in &tables {
        original.seek(SeekFrom::Start(*start))?;
        patched.seek(SeekFrom::Start(*start))?;
        let mut remaining = end - start;
        total += remaining;
        while remaining != 0 {
            let count = remaining.min(a.len() as u64) as usize;
            original.read_exact(&mut a[..count])?;
            patched.read_exact(&mut b[..count])?;
            if a[..count] != b[..count] {
                return Err(format!("Table RPF9 différente à {start:#x}").into());
            }
            remaining -= count as u64;
        }
    }
    println!("Longueur RPF9 identique ({len} octets), {} en-têtes et tables imbriqués identiques ({total} octets comparés)", tables.len());
    Ok(tables)
}

fn read(bytes: &[u8]) -> Result<Rpf9Sections> {
    let (body, content) = read_rpf9_body(Cursor::new(bytes), 0, 256 << 20)?;
    Rpf9Sections::of(&body, &content).ok_or_else(|| "Format de ressource GTA VI non reconnu".into())
}

fn read_inflated(bytes: &[u8], virtual_len: usize) -> Result<Rpf9Sections> {
    let address = bytes
        .get(8..16)
        .and_then(|b| b.try_into().ok())
        .map(u64::from_le_bytes);
    let map = address
        .and_then(|a| a.checked_sub(0x5000_0000))
        .filter(|&offset| offset < 0x1000_0000);
    let Some(map) = map else {
        return Err("Pointeur de sections absent dans la ressource extraite".into());
    };
    let Some((virtual_section, physical)) = bytes.split_at_checked(virtual_len) else {
        return Err("Section virtuelle plus longue que la ressource".into());
    };
    let Some(counts) = virtual_section.get(map as usize + 8..map as usize + 10) else {
        return Err("Table de sections hors de la section virtuelle".into());
    };
    if bytes.get(..8) != Some(&[0; 8]) || counts[0] == 0 || (counts[1] == 0) != physical.is_empty()
    {
        return Err("Table de sections incohérente avec l’extraction".into());
    }
    Ok(Rpf9Sections {
        form: Rpf9Form::BlockMapped,
        virtual_section: virtual_section.to_vec(),
        physical: physical.to_vec(),
    })
}

fn read_collision(bytes: &[u8]) -> Result<Rpf9Sections> {
    if bytes.get(..8) == Some(&[0; 8]) {
        read_inflated(bytes, bytes.len())
    } else {
        read(bytes)
    }
}

fn read_model(path: &Path, virtual_len: usize) -> Result<Rpf9Sections> {
    let bytes = fs::read(path)?;
    if virtual_len == 0 {
        read(&bytes)
    } else {
        read_inflated(&bytes, virtual_len)
    }
}

fn point(words: &[String]) -> Result<Point> {
    let p = [
        words[0].parse::<f32>()?,
        words[1].parse()?,
        words[2].parse()?,
    ];
    if p.iter().any(|value| !value.is_finite()) {
        return Err("Coordonnées non finies".into());
    }
    Ok(p)
}

fn sub(a: Point, b: Point) -> Point {
    std::array::from_fn(|axis| a[axis] - b[axis])
}

fn dot(a: Point, b: Point) -> f32 {
    (0..3).map(|axis| a[axis] * b[axis]).sum()
}

fn cross(a: Point, b: Point) -> Point {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn segment_box(start: Point, end: Point, low: Point, high: Point) -> Option<f32> {
    let (mut near, mut far) = (0.0f32, 1.0f32);
    for axis in 0..3 {
        let direction = end[axis] - start[axis];
        if direction.abs() <= 1e-8 {
            if start[axis] < low[axis] || start[axis] > high[axis] {
                return None;
            }
        } else {
            let a = (low[axis] - start[axis]) / direction;
            let b = (high[axis] - start[axis]) / direction;
            near = near.max(a.min(b));
            far = far.min(a.max(b));
            if near > far {
                return None;
            }
        }
    }
    Some(near)
}

fn oriented_box_hit(start: Point, end: Point, corner: Point, edges: [Point; 3]) -> Option<f32> {
    let normals = [
        cross(edges[1], edges[2]),
        cross(edges[2], edges[0]),
        cross(edges[0], edges[1]),
    ];
    let determinant = dot(edges[0], normals[0]);
    if determinant.abs() < 1e-8 {
        return None;
    }
    let in_box = |point| normals.map(|normal| dot(sub(point, corner), normal) / determinant);
    segment_box(in_box(start), in_box(end), [0.0; 3], [1.0; 3])
}

fn box_axes(corners: [Point; 4]) -> [Point; 3] {
    let doubled_centre: Point =
        std::array::from_fn(|axis| corners.iter().map(|p| p[axis]).sum::<f32>() * 0.5);
    std::array::from_fn(|i| sub(sub(doubled_centre, corners[i + 1]), corners[0]))
}

fn segment_hit(start: Point, end: Point, [a, b, c]: Triangle) -> Option<f32> {
    let direction = sub(end, start);
    let ab = sub(b, a);
    let ac = sub(c, a);
    let cross_direction = cross(direction, ac);
    let determinant = dot(ab, cross_direction);
    if determinant.abs() < 1e-8 {
        return None;
    }
    let offset = sub(start, a);
    let u = dot(offset, cross_direction) / determinant;
    let v = dot(direction, cross(offset, ab)) / determinant;
    let time = dot(ac, cross(offset, ab)) / determinant;
    (u >= -EPSILON && v >= -EPSILON && u + v <= 1.0 + EPSILON && (0.0..=1.0).contains(&time))
        .then_some(time)
}

fn placed(matrix: [[f32; 4]; 4], vertex: Point) -> Point {
    std::array::from_fn(|axis| {
        matrix[3][axis] + (0..3).map(|i| matrix[i][axis] * vertex[i]).sum::<f32>()
    })
}

fn collision_triangle(
    geometry: &BoundGeometry,
    primitive: &Primitive,
    matrix: [[f32; 4]; 4],
) -> Option<Triangle> {
    let Primitive::Triangle { vertices, .. } = primitive else {
        return None;
    };
    Some(vertices.map(|index| placed(matrix, geometry.vertices[index as usize])))
}

fn bounds_paths(path: &Path) -> Result<Vec<PathBuf>> {
    if path.is_file() {
        return Ok(vec![path.to_owned()]);
    }
    let mut result = Vec::new();
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        if entry.file_type()?.is_dir() {
            result.extend(bounds_paths(&entry.path())?);
        } else if entry
            .path()
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("zbn"))
        {
            result.push(entry.path());
        }
    }
    result.sort();
    Ok(result)
}

fn probe_bounds(path: &Path, start: Point, end: Point) -> Result<()> {
    let mut files_read = 0;
    let mut nearby = 0;
    let mut hits = 0;
    let mut box_hits = 0;
    let mut others = 0;
    for path in bounds_paths(path)? {
        let bound = match read_collision(&fs::read(&path)?)
            .and_then(|sections| Ok(BoundHolder::Bound.read(&sections)?))
        {
            Ok(bound) => bound,
            Err(error) => {
                eprintln!("IGNORÉ {} | {error}", path.display());
                continue;
            }
        };
        files_read += 1;
        if segment_box(start, end, bound.box_min, bound.box_max).is_none() {
            continue;
        }
        nearby += 1;
        let contact = |time| -> Point {
            std::array::from_fn(|axis| start[axis] + time * (end[axis] - start[axis]))
        };
        for (child_index, child) in bound.children.iter().enumerate() {
            if let Some(Ok(ChildBound::Box { box_min, box_max })) = &child.bound {
                let corner = placed(child.matrix, *box_min);
                let edges = std::array::from_fn(|axis| {
                    let mut edge_end = *box_min;
                    edge_end[axis] = box_max[axis];
                    sub(placed(child.matrix, edge_end), corner)
                });
                if let Some(time) = oriented_box_hit(start, end, corner, edges) {
                    box_hits += 1;
                    println!(
                        "BOÎTE {} | enfant {child_index} | {:.3?}",
                        path.display(),
                        contact(time)
                    );
                }
                continue;
            }
            let Some(Ok(ChildBound::Geometry(geometry))) = &child.bound else {
                others += 1;
                continue;
            };
            for (index, primitive) in geometry.primitives.iter().enumerate() {
                if let Primitive::Box(vertices) = primitive {
                    let corners =
                        vertices.map(|i| placed(child.matrix, geometry.vertices[i as usize]));
                    let edges = box_axes(corners);
                    if let Some(time) = oriented_box_hit(start, end, corners[0], edges) {
                        box_hits += 1;
                        println!(
                            "BOÎTE {} | enfant {child_index} primitive {index} | {:.3?}",
                            path.display(),
                            contact(time)
                        );
                    }
                    continue;
                }
                let Some(triangle) = collision_triangle(geometry, primitive, child.matrix) else {
                    others += 1;
                    continue;
                };
                if let Some(time) = segment_hit(start, end, triangle) {
                    hits += 1;
                    let at = contact(time);
                    println!("CONTACT {} | enfant {child_index} triangle {index} | {at:.3?} | {triangle:.3?}", path.display());
                }
            }
            others += geometry.unknown_shapes.len();
        }
    }
    println!(
        "{files_read} ressources lues, {nearby} sur le trajet, {hits} contacts triangulaires, {box_hits} contacts de boîtes, {others} autres formes dans les ressources concernées"
    );
    if files_read == 0 {
        return Err("Aucune collision décodée".into());
    }
    Ok(())
}

fn probe_drawable(path: &Path, virtual_len: usize, start: Point, end: Point) -> Result<()> {
    let sections = read_model(path, virtual_len)?;
    let decoded = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
    let mut hits = 0;
    for (level, models) in decoded.levels.iter().enumerate() {
        let Some(models) = models else { continue };
        for (model, item) in models.iter().enumerate() {
            for (geometry, mesh) in item.geometries.iter().enumerate() {
                let mesh = mesh.as_ref().map_err(|why| why.to_string())?;
                let positions = mesh.positions.as_ref().map_err(|why| why.to_string())?;
                for (face, triangle) in mesh.triangles.iter().enumerate() {
                    let triangle = triangle.map(|index| positions[index as usize]);
                    if let Some(time) = segment_hit(start, end, triangle) {
                        hits += 1;
                        println!("CONTACT LOD {level} modèle {model} géométrie {geometry} triangle {face} | fraction {time:.3} | {triangle:.3?}");
                    }
                }
            }
        }
    }
    println!("{hits} contacts visuels");
    Ok(())
}

#[derive(Clone, Copy)]
struct Opening {
    low: Point,
    high: Point,
}

impl Opening {
    fn new(low: Point, high: Point) -> Result<Self> {
        if (0..3).any(|axis| high[axis] - low[axis] <= 2.0 * EPSILON) {
            return Err("Les trois dimensions du volume doivent être positives".into());
        }
        Ok(Self { low, high })
    }

    fn removes(&self, face: Triangle) -> Result<bool> {
        // A boundary-only contact has no surface inside the opening.
        let mut polygon = face.to_vec();
        for axis in 0..3 {
            for (plane, sign) in [
                (self.low[axis] + EPSILON, 1.0),
                (self.high[axis] - EPSILON, -1.0),
            ] {
                let mut clipped = Vec::new();
                if polygon.len() < 3 {
                    return Ok(false);
                }
                for (a, b) in polygon.iter().zip(polygon.iter().cycle().skip(1)) {
                    let da = sign * (a[axis] - plane);
                    let db = sign * (b[axis] - plane);
                    if da >= 0.0 {
                        clipped.push(*a);
                    }
                    if (da >= 0.0) != (db >= 0.0) {
                        let t = da / (da - db);
                        clipped.push(std::array::from_fn(|k| a[k] + t * (b[k] - a[k])));
                    }
                }
                polygon = clipped;
            }
        }
        if polygon.len() < 3 {
            return Ok(false);
        }
        let first = polygon[0];
        let area = polygon[1..]
            .windows(2)
            .map(|pair| {
                let normal = cross(sub(pair[0], first), sub(pair[1], first));
                dot(normal, normal).sqrt()
            })
            .sum::<f32>();
        if area < 1e-8 {
            return Ok(false);
        }
        if face.iter().all(|p| {
            (0..3).all(|axis| {
                p[axis] >= self.low[axis] - EPSILON && p[axis] <= self.high[axis] + EPSILON
            })
        }) {
            Ok(true)
        } else {
            Err(format!("Triangle à subdiviser au bord de l’ouverture : {face:.3?}").into())
        }
    }
}

fn carve_drawable(source: &Rpf9Sections, opening: Opening) -> Result<(Rpf9Sections, usize)> {
    let decoded = read_drawable(&source.virtual_section, Some(&source.physical))?;
    let mut changed = source.clone();
    let mut removed = 0;
    for (level, models) in decoded.levels.iter().enumerate() {
        let Some(models) = models else { continue };
        for (model, item) in models.iter().enumerate() {
            for (geometry, mesh) in item.geometries.iter().enumerate() {
                let mesh = mesh.as_ref().map_err(|why| why.to_string())?;
                let positions = mesh.positions.as_ref().map_err(|why| why.to_string())?;
                let mut triangles = Vec::new();
                for triangle in &mesh.triangles {
                    if opening.removes(triangle.map(|index| positions[index as usize]))? {
                        removed += 1;
                    } else {
                        triangles.push(*triangle);
                    }
                }
                if triangles.len() == mesh.triangles.len() {
                    continue;
                }
                if triangles.is_empty() {
                    return Err("L’ouverture retirerait une géométrie entière".into());
                }
                let edit = GeometryEdit {
                    positions: positions.clone(),
                    triangles,
                    ..GeometryEdit::default()
                };
                replace_geometry(
                    &mut changed,
                    Rpf9Role::Drawable,
                    None,
                    GeometryAt {
                        level,
                        model,
                        geometry,
                    },
                    &edit,
                )?;
            }
        }
    }
    Ok((changed, removed))
}

fn carve_bound(source: &Rpf9Sections, opening: Opening) -> Result<(Rpf9Sections, usize)> {
    let mut changed = source.clone();
    let bound = BoundHolder::Bound.read(source)?;
    let mut removed = 0;
    for (child, item) in bound.children.iter().enumerate() {
        let Some(Ok(ChildBound::Geometry(geometry))) = &item.bound else {
            return Err("Type de collision non pris en charge dans cette ressource".into());
        };
        if !geometry.unknown_shapes.is_empty() {
            return Err("Formes de collision inconnues".into());
        }
        for (primitive, shape) in geometry.primitives.iter().enumerate().rev() {
            let Some(triangle) = collision_triangle(geometry, shape, item.matrix) else {
                return Err("Collision non triangulaire dans cette ressource".into());
            };
            if opening.removes(triangle)? {
                reshape_bound_body(
                    &mut changed,
                    BoundHolder::Bound,
                    &BoundReshape::DeletePrimitive { child, primitive },
                )?;
                removed += 1;
            }
        }
    }
    Ok((changed, removed))
}

fn carve(model: &Rpf9Sections, collision: &Path, output: &Path, opening: Opening) -> Result<()> {
    let (model, model_removed) = carve_drawable(model, opening)?;
    let (bound, bound_removed) = carve_bound(&read_collision(&fs::read(collision)?)?, opening)?;
    if model_removed == 0 || bound_removed == 0 {
        return Err(format!("La coupe doit atteindre les deux ressources (rendu {model_removed}, collision {bound_removed})").into());
    }
    let model_file = write_rpf9_resource(&model)?;
    let bound_file = write_rpf9_resource(&bound)?;
    let back = read(&model_file)?;
    let (_, remaining_model) = carve_drawable(&back, opening)?;
    let (_, remaining_collision) = carve_bound(&read(&bound_file)?, opening)?;
    if remaining_model != 0 || remaining_collision != 0 {
        return Err("L’ouverture est obstruée après relecture".into());
    }
    fs::create_dir(output)?;
    fs::write(output.join("facade.zdr"), model_file)?;
    fs::write(output.join("facade.zbn"), bound_file)?;
    println!("Relu : {model_removed} triangles visuels et {bound_removed} triangles de collision retirés");
    Ok(())
}

fn run(args: &[String]) -> Result<()> {
    match (args.first().map(String::as_str), args.len()) {
        (Some("export-kenney-box-trial"), 5 | 6) => prop_trial::export_box(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
            args.get(5).map(|value| value.parse::<f32>()).transpose()?.unwrap_or(1.0),
        ),
        (Some("export-kenney-bench-trial"), 5) => prop_trial::export_bench(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
        ),
        (Some("export-prop-bundle"), 6) => prop_trial::export_prop_bundle(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]), Path::new(&args[5]),
        ),
        (Some("extract-kenney-box-donor"), 4) => prop_trial::extract_donor(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]),
        ),
        (Some("materialize-resource-overlay"), 5) => tequesta_export::materialize_overlay(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
        ),
        (Some("verify-materialized-overlay"), 4) => tequesta_export::verify_materialized_overlay(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]),
        ),
        (Some("merge-resource-overlays"), 6) => tequesta_export::merge_overlays(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]), Path::new(&args[5]),
        ),
        (Some("combine-resource-overlays"), 5..=132) => tequesta_export::combine_overlays(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), args[4..].iter().map(Path::new),
        ),
        (Some("refresh-materialized-overlay"), 6) => tequesta_export::refresh_materialized_overlay(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]), Path::new(&args[5]),
        ),
        (Some("export-mapper-addon" | "export-mapper-rt-test"), 5) => mapper_export::export(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
            args[0] == "export-mapper-rt-test",
        ),
        (Some("export-ds17-addon"), 4) => ds17_export::export(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("verify-ds17-addon"), 4) => ds17_export::verify(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("extract-prop-donor"), 6) => prop_model::extract(Path::new(&args[1]), Path::new(&args[2]), &args[3], &args[4], Path::new(&args[5])),
        (Some("pack-prop-donor" | "pack-prop-textured"), 8) => prop_model::pack(Path::new(&args[1]), Path::new(&args[2]), &args[3], &args[4], Path::new(&args[5]), Path::new(&args[6]), Path::new(&args[7]), args[0] == "pack-prop-textured"),
        (Some("pack-stream-prop"), 5 | 8 | 10) => stream_model::pack(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
            (args.len() >= 8).then(|| [Path::new(&args[5]), Path::new(&args[6]), Path::new(&args[7])]),
            (args.len() == 10).then(|| (Path::new(&args[8]), Path::new(&args[9]))),
        ),
        (Some("verify-stream-package"), 5) => stream_registry::verify(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
        ),
        (Some("export-stream-facades"), 5 | 6) => stream_facade::export(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4]),
            args.get(5).map(Path::new),
        ),
        (Some("verify-stream-facades"), 4) => stream_facade::verify(
            Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]),
        ).map(|_| ()),
        (Some("clear-plot" | "inspect-plot"), 6..) => plot::run(&args[1..], args[0] == "clear-plot"),
        (Some("pack-stream-registries"), 4) => stream_registry::compile(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("prop-resource-profiles"), 1) => { print!("{}", prop_model::PROFILES); Ok(()) },
        (Some("verify-prop-bindings"), 5) => prop_model::verify_bindings(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4])),
        (Some("survey-facades"), 5) => survey::run(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4])),
        (Some("probe-bounds"), 8) => probe_bounds(Path::new(&args[1]), point(&args[2..5])?, point(&args[5..8])?),
        (Some("probe-drawable"), 9) => probe_drawable(Path::new(&args[1]), args[2].parse()?, point(&args[3..6])?, point(&args[6..9])?),
        (Some("audit-panel"), 9) => {
            let (_, removed) = carve_drawable(&read_model(Path::new(&args[1]), args[2].parse()?)?, Opening::new(point(&args[3..6])?, point(&args[6..9])?)?)?;
            println!("{removed} triangles visuels peuvent être retirés comme panneaux entiers");
            Ok(())
        }
        (Some("split-box"), 11) => box_cut::write_copy(Path::new(&args[1]), Path::new(&args[2]), args[3].parse()?, args[4].parse()?, Opening::new(point(&args[5..8])?, point(&args[8..11])?)?),
        (Some("compact-tequesta"), 4) => box_cut::compact_tequesta(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("slice-visual"), 10) => visual_cut::write_copy(Path::new(&args[1]), args[2].parse()?, Path::new(&args[3]), Opening::new(point(&args[4..7])?, point(&args[7..10])?)?),
        (Some("compact-visual"), 4) => visual_cut::compact_tequesta(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("verify-rpf-tables"), 4) => verify_rpf_tables(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3])),
        (Some("install-tequesta"), 2) => tequesta_export::install(Path::new(&args[1])),
        (Some("install-tequesta-addon"), 2) => tequesta_export::install_addon(Path::new(&args[1])),
        (Some("extract-tequesta-addon"), 5) => tequesta_export::extract_overlay(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]), Path::new(&args[4])),
        (Some("export-tequesta" | "check-tequesta" | "export-tequesta-addon"), n) if n >= 10 && (n - 4) % 6 == 0 => {
            let openings = args[4..]
                .chunks_exact(6)
                .map(|p| Opening::new(point(&p[..3])?, point(&p[3..])?))
                .collect::<Result<Vec<_>>>()?;
            let out = if args[0] == "export-tequesta-addon" {
                tequesta_export::addon_folder(Path::new(&args[3]))?.join(tequesta_export::STAGED_ADDON)
            } else {
                PathBuf::from(&args[3])
            };
            tequesta_export::export(
                Path::new(&args[1]),
                Path::new(&args[2]),
                &out,
                &openings,
                match args[0].as_str() {
                    "check-tequesta" => tequesta_export::ExportFormat::Check,
                    "export-tequesta-addon" => tequesta_export::ExportFormat::Compact,
                    _ => tequesta_export::ExportFormat::LegacyCopy,
                },
            )
        }
        (Some("carve-panel"), 11) => carve(&read_model(Path::new(&args[1]), args[2].parse()?)?, Path::new(&args[3]), Path::new(&args[4]), Opening::new(point(&args[5..8])?, point(&args[8..11])?)?),
        _ => Err([
            "Commandes de facade-native",
            "  export-kenney-box-trial <levels.rpf> <exécutable-local> <drawable-converti> <addon-essai.rpfmod>",
            "  export-kenney-bench-trial <levels.rpf> <exécutable-local> <drawable-converti> <addon-essai.rpfmod>",
            "  extract-kenney-box-donor <levels.rpf> <exécutable-local> <nouveau-drawable>",
            "  materialize-resource-overlay <rpf-original> <exécutable-local> <addon.rpfmod> <nouvelle-archive.rpf>",
            "  verify-materialized-overlay <rpf-original> <addon.rpfmod> <copie-locale.rpf>",
            "  merge-resource-overlays <rpf-original> <exécutable-local> <premier.rpfmod> <second.rpfmod> <sortie.rpfmod>",
            "  combine-resource-overlays <rpf-original> <exécutable-local> <sortie.rpfmod> <premier.rpfmod> [autres.rpfmod ...]",
            "  refresh-materialized-overlay <rpf-original> <exécutable-local> <ancien-addon.rpfmod> <nouvel-addon.rpfmod> <copie-locale.rpf>",
            "  export-mapper-addon <rpf-original> <exécutable-local> <lot.tsv> <nouvel-addon.rpfmod>",
            "  export-mapper-rt-test <rpf-original> <exécutable-local> <lot.tsv> <addon-essai.rpfmod>",
            "  clear-plot <levels.rpf> <exécutable-local> <plan.tsv> <nouveau-dossier> <dossier-des-noms|-> [dossier-de-départ|liste.txt ...]",
            "  inspect-plot <levels.rpf> <exécutable-local> <plan.tsv> <nouveau-rapport.json> <dossier-des-noms|-> [dossier-de-départ|liste.txt ...]",
            "  export-ds17-addon <rpf-original> <exécutable-local> <nouvel-addon.rpfmod>",
            "  verify-ds17-addon <rpf-original> <exécutable-local> <addon.rpfmod>",
            "  survey-facades <rpf-original> <exécutable-local> <modèles.tsv> <collisions.tsv>",
            "  probe-bounds <zbn|dossier> <x1 y1 z1> <x2 y2 z2>",
            "  probe-drawable <zdr> <taille-virtuelle|0> <x1 y1 z1> <x2 y2 z2>",
            "  audit-panel <zdr> <taille-virtuelle|0> <x-min y-min z-min> <x-max y-max z-max>",
            "  carve-panel <zdr> <taille-virtuelle|0> <zbn> <nouveau-dossier> <x-min y-min z-min> <x-max y-max z-max>",
            "  split-box <zbn> <nouveau-zbn> <enfant> <primitive> <fractions min x y z> <fractions max x y z>",
            "  compact-tequesta <zbn-original> <zbn-découpé> <zbn-compact>",
            "  slice-visual <zdr> <taille-virtuelle|0> <nouveau-zdr> <x-min y-min z-min> <x-max y-max z-max>",
            "  compact-visual <zdr-original> <zdr-découpé> <zdr-compact>",
            "  verify-rpf-tables <rpf-original> <rpf-copie> <exécutable-local>",
            "  export-tequesta <rpf-original> <exécutable-local> <nouveau-rpf> <x min, y min, z min, x max, y max, z max> […]",
            "  install-tequesta <dossier build/Tequesta-Test>",
        ].join("\n").into()),
    }
}

fn main() -> std::process::ExitCode {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let command = args.first().map(String::as_str);
    let for_mapper = matches!(command, Some("export-mapper-addon" | "export-stream-facades" | "export-tequesta" | "install-tequesta" | "export-tequesta-addon" | "install-tequesta-addon"));
    match run(&args) {
        Ok(()) => {
            if for_mapper {
                let message = match command {
                    Some("export-mapper-addon") => "Paquet vérifié sur l’archive d’origine.",
                    Some("export-stream-facades") => "Maillage et collisions de façade préparés pour le streaming.",
                    Some("install-tequesta-addon") => "Add-on Tequesta compact publié. Relance le jeu pour le charger.",
                    Some("install-tequesta") => "Archive Tequesta installée dans la copie d’essai.",
                    _ => "Archive Tequesta vérifiée et prête à installer.",
                };
                mapper_result(message);
            }
            std::process::ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("{error}");
            if for_mapper { mapper_result(&error.to_string()); }
            std::process::ExitCode::FAILURE
        }
    }
}

fn mapper_result(message: &str) {
    mapper_message("MAPPER_EXPORT_RESULT", message);
}

fn mapper_message(prefix: &str, message: &str) {
    use std::fmt::Write as _;
    // Godot's Windows process capture can decode console output in the system code page.
    let mut encoded = String::with_capacity(2 * message.len());
    for byte in message.bytes() {
        write!(&mut encoded, "{byte:02x}").expect("writing to String cannot fail");
    }
    println!("{prefix} {encoded}");
}
