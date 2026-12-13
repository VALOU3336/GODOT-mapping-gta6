use super::*;
use or_io::container::rpf::{
    gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Mount, GtaViKeys, PatchPlan,
};

const ARCHIVE: u64 = 0xd79eb8429f30365d;
const DRAWABLE: u64 = 0xb4933281dcfa5da3;
const COLLISION: u64 = 0xa7eb17a4dc70ed7a;
const CHILD: usize = 10;
const PRIMITIVE: usize = 4693;
const VIRTUAL_LEN: usize = 205424;

pub(super) const POSE: [[f32; 4]; 4] = [
    [0.9455184, -0.32556883, 0.0, 0.0],
    [0.32556883, 0.9455184, 0.0, 0.0],
    [0.0, 0.0, 1.0, 0.0],
    [-1048.835, -1485.6599, 14.916901, 1.0],
];

fn opening() -> Result<Opening> {
    Opening::new([24.246, -11.838, -11.496901], [24.946, -10.738, -8.946901])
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

fn collision_opening(source: &Rpf9Sections, visual: Opening) -> Result<Opening> {
    let bound = BoundHolder::Bound.read(source)?;
    let child = bound
        .children
        .get(CHILD)
        .ok_or("Enfant de collision absent")?;
    let Some(Ok(ChildBound::Geometry(mesh))) = &child.bound else {
        return Err("Géométrie de collision absente".into());
    };
    let Some(Primitive::Box(vertices)) = mesh.primitives.get(PRIMITIVE) else {
        return Err("Boîte de collision absente".into());
    };
    let corners = vertices.map(|i| placed(child.matrix, mesh.vertices[i as usize]));
    let edges = box_axes(corners);
    let axes = [
        cross(edges[1], edges[2]),
        cross(edges[2], edges[0]),
        cross(edges[0], edges[1]),
    ];
    let determinant = dot(edges[0], axes[0]);
    if determinant.abs() < 1e-8 {
        return Err("La boîte de collision est dégénérée".into());
    }
    let fractions =
        |point| axes.map(|axis| dot(sub(placed(POSE, point), corners[0]), axis) / determinant);
    let mut low = [f32::INFINITY; 3];
    let mut high = [f32::NEG_INFINITY; 3];
    for mask in 0..8 {
        let point = std::array::from_fn(|i| {
            if mask & (1 << i) == 0 {
                visual.low[i]
            } else {
                visual.high[i]
            }
        });
        for (i, fraction) in fractions(point).into_iter().enumerate() {
            low[i] = low[i].min(fraction);
            high[i] = high[i].max(fraction);
        }
    }
    println!("Collision : boîte {corners:.3?}, arêtes {edges:.3?}, volume {low:.4?} à {high:.4?}");
    Opening::new(
        low.map(|v| v.clamp(0.0, 1.0)),
        high.map(|v| v.clamp(0.0, 1.0)),
    )
}

pub(super) fn export(source: &Path, exe: &Path, out: &Path) -> Result<()> {
    if out.exists() {
        return Err("Le paquet ds_17 existe déjà".into());
    }
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let mut file = fs::File::open(source)?;
    let (patches, plans) = plan_facade(&mut file, &keys, &[opening()?])?;
    tequesta_export::write_compact(&mut file, &keys, &plans, &patches, out)
}

pub(super) fn plan_facade(
    file: &mut fs::File,
    keys: &GtaViKeys,
    openings: &[Opening],
) -> Result<(Vec<BodyPatch>, Vec<PatchPlan>)> {
    let root = Gta6Mount::open_root(file, keys)?;
    let group = root.open_nested(file, entry(&root, ARCHIVE)?, keys)?;
    let drawable = entry(&group, DRAWABLE)?.index;
    let collision = entry(&group, COLLISION)?.index;
    let visual_body = read_row_by_chunks(&group, file, keys, drawable)?;
    let collision_body = read_row_by_chunks(&group, file, keys, collision)?;
    let original_visual = read_inflated(&visual_body, VIRTUAL_LEN)?;
    let original_collision = read_collision(&collision_body)?;
    let holes = openings
        .iter()
        .map(|&opening| collision_opening(&original_collision, opening))
        .collect::<Result<Vec<_>>>()?;
    let edited_visual = visual_cut::carve_batch(&original_visual, openings)?;
    let (edited_collision, slabs) =
        box_cut::split_batch(&original_collision, CHILD, PRIMITIVE, &holes)?;
    super::mapper_export::verify_passages(
        &original_visual,
        &edited_visual,
        &[(&original_collision, &edited_collision)],
        POSE,
        &openings.iter().map(|&cut| CutVolume::aligned(cut, 0)).collect::<Vec<_>>(),
    )?;
    println!(
        "Collision : {slabs} parties solides, {} → {} octets",
        original_collision.virtual_section.len(),
        edited_collision.virtual_section.len()
    );
    let visual = ds17_pack::visual(&original_visual, &edited_visual)?;
    let visual = BodyPatch {
        base: group.base,
        entry: drawable,
        body: [visual.virtual_section, visual.physical].concat(),
    };
    let visual_plan = plan_patch(file, keys, &visual).map_err(|why| format!("Maillage : {why}"))?;
    println!("Maillage accepté dans ses blocs RPF9");
    for nodes in [0, 40, 100, 240] {
        let body = ds17_pack::collision(&original_collision, &edited_collision, nodes)?;
        let collision = BodyPatch {
            base: group.base,
            entry: collision,
            body,
        };
        match plan_patch(file, keys, &collision) {
            Ok(collision_plan) => {
                return Ok((vec![visual, collision], vec![visual_plan, collision_plan]));
            }
            Err(why) => println!("Collision : {why}"),
        }
    }
    Err("La collision compacte dépasse la place compressée dans le RPF9".into())
}

fn read_pair(
    file: &mut (impl Read + Seek),
    keys: &GtaViKeys,
) -> Result<(Rpf9Sections, Rpf9Sections)> {
    let root = Gta6Mount::open_root(file, keys)?;
    let group = root.open_nested(file, entry(&root, ARCHIVE)?, keys)?;
    let visual = read_row_by_chunks(&group, file, keys, entry(&group, DRAWABLE)?.index)?;
    let collision = read_row_by_chunks(&group, file, keys, entry(&group, COLLISION)?.index)?;
    Ok((
        read_inflated(&visual, VIRTUAL_LEN)?,
        read_collision(&collision)?,
    ))
}

pub(super) fn verify(source: &Path, exe: &Path, addon: &Path) -> Result<()> {
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let mut file = fs::File::open(source)?;
    let (visual_before, bound_before) = read_pair(&mut file, &keys)?;
    let overlay = tequesta_export::open_overlay(addon)?;
    overlay.verify_source(&mut file)?;
    let mut view = tequesta_export::ArchiveView {
        file: &mut file,
        overlay: &overlay,
        position: 0,
    };
    let (visual_after, bound_after) = read_pair(&mut view, &keys)?;
    let before = read_drawable(
        &visual_before.virtual_section,
        Some(&visual_before.physical),
    )?;
    let after = read_drawable(&visual_after.virtual_section, Some(&visual_after.physical))?;
    let before_bound = BoundHolder::Bound.read(&bound_before)?;
    let after_bound = BoundHolder::Bound.read(&bound_after)?;
    let opening = opening()?;
    let mid_y = (opening.low[1] + opening.high[1]) * 0.5;
    let mid_z = (opening.low[2] + opening.high[2]) * 0.5;
    let check = |name, y, z, must_hit| -> Result<()> {
        let start = [opening.low[0] - 0.25, y, z];
        let end = [opening.high[0] + 0.25, y, z];
        let world_start = placed(POSE, start);
        let world_end = placed(POSE, end);
        let orig = [
            survey::hits_drawable(&before, start, end),
            survey::hits_bound(&before_bound, world_start, world_end),
        ];
        let patched = [
            survey::hits_drawable(&after, start, end),
            survey::hits_bound(&after_bound, world_start, world_end),
        ];
        println!("{name} : [maillage, collision] {orig:?} → {patched:?}, rayon {world_start:.3?} → {world_end:.3?}");
        if orig != [true; 2] || patched != [must_hit; 2] {
            return Err(format!("Rayon {name} différent de l’effet attendu").into());
        }
        Ok(())
    };
    for y in [mid_y - 0.38, mid_y, mid_y + 0.38] {
        for z in [opening.low[2] + 0.38, mid_z, opening.high[2] - 0.35] {
            check("passage", y, z, false)?;
        }
    }
    check("côté gauche", opening.low[1] - 0.20, mid_z, true)?;
    check("côté droit", opening.high[1] + 0.20, mid_z, true)?;
    check("linteau", mid_y, opening.high[2] + 0.18, true)?;
    println!(
        "Douze rayons vérifiés sur les {} blocs superposés",
        overlay.count()
    );
    Ok(())
}
