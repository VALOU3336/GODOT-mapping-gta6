use super::*;
use or_io::container::rpf::{plan_patch, BodyPatch, Gta6Mount, GtaViKeys};
use std::collections::{BTreeMap, BTreeSet};

const TEQUESTA: u32 = 0x0588c623;
const DS17: u32 = 0x7a03b083;
const MAX_OPENINGS: usize = 96;

pub(super) struct Facade {
    pub model: u32,
    pub label: String,
    pub pose: [[f32; 4]; 4],
    pub openings: Vec<CutVolume>,
}

fn fields<const N: usize>(text: &str) -> Result<[f32; N]> {
    let values = text
        .split(',')
        .map(str::parse::<f32>)
        .collect::<std::result::Result<Vec<_>, _>>()?;
    if values
        .iter()
        .any(|value| !value.is_finite() || value.abs() > 1_000_000.0)
    {
        return Err("Coordonnées de façade invalides".into());
    }
    values
        .try_into()
        .map_err(|_| format!("{N} coordonnées attendues").into())
}

fn read_request(path: &Path) -> Result<Vec<Facade>> {
    let mut groups = BTreeMap::<u32, Facade>::new();
    let input = fs::read_to_string(path)?;
    for (number, line) in input.lines().enumerate() {
        if number >= MAX_OPENINGS {
            return Err("Le lot dépasse 96 ouvertures".into());
        }
        let parts: Vec<_> = line.split('\t').collect();
        let [model, label, matrix, box_data, axis] = parts.as_slice() else {
            return Err("Requête de découpe invalide".into());
        };
        let model = u32::from_str_radix(model, 16)?;
        let pose = fields::<12>(matrix)?;
        let pose = std::array::from_fn(|column| {
            std::array::from_fn(|row| {
                if row == 3 {
                    f32::from(column == 3)
                } else {
                    pose[3 * column + row]
                }
            })
        });
        let opening = if *axis == "oriented" {
            let [x, y, z, wx, wy, dx, dy, hw, hd, hh] = fields::<10>(box_data)?;
            CutVolume::oriented([x, y, z], [wx, wy], [dx, dy], [hw, hd, hh])?
        } else {
            let [lx, ly, lz, hx, hy, hz] = fields::<6>(box_data)?;
            let depth = axis.parse::<usize>()?;
            if depth > 1 {
                return Err("La profondeur doit suivre un axe horizontal".into());
            }
            CutVolume::aligned(Opening::new([lx, ly, lz], [hx, hy, hz])?, depth)
        };
        let group = groups.entry(model).or_insert_with(|| Facade {
            model,
            label: label.to_string(),
            pose,
            openings: Vec::new(),
        });
        if group.pose != pose || group.label != *label {
            return Err(format!("{label} est utilisé à plusieurs emplacements. L’export modifierait des copies en même temps.").into());
        }
        if group.openings.len() >= 12 {
            return Err(format!("{label} dépasse douze ouvertures.").into());
        }
        group.openings.push(opening);
    }
    if groups.is_empty() {
        return Err("Aucune ouverture à exporter".into());
    }
    Ok(groups.into_values().collect())
}

fn pose_matches(pose: [[f32; 4]; 4], known: [[f32; 4]; 4]) -> bool {
    pose.into_iter()
        .flatten()
        .zip(known.into_iter().flatten())
        .all(|(a, b)| (a - b).abs() <= 0.001)
}

pub(super) fn export(
    source: &Path,
    exe: &Path,
    request: &Path,
    output: &Path,
    exclude_facades_from_ray_tracing: bool,
) -> Result<()> {
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Clés RPF9 absentes")?;
    let mut file = fs::File::open(source)?;
    let (patches, plans) = plan(
        &mut file,
        &keys,
        source,
        request,
        exclude_facades_from_ray_tracing,
    )?;
    tequesta_export::write_compact(&mut file, &keys, &plans, &patches, output)
}

pub(super) fn plan(
    file: &mut fs::File,
    keys: &GtaViKeys,
    source: &Path,
    request: &Path,
    exclude_facades_from_ray_tracing: bool,
) -> Result<(Vec<BodyPatch>, Vec<or_io::container::rpf::PatchPlan>)> {
    let facades = read_request(request)?;
    let mut patches = Vec::new();
    let mut plans = Vec::new();
    let mut rows = BTreeSet::new();
    let mut resolver = super::native_facade::Resolver::default();
    let root = exclude_facades_from_ray_tracing
        .then(|| Gta6Mount::open_root(file, keys))
        .transpose()?;
    let mut excluded = 0;
    for facade in facades {
        let aligned = facade.openings.iter().all(|cut| !cut.is_oriented());
        let bounds = || {
            facade
                .openings
                .iter()
                .map(|cut| cut.bounds)
                .collect::<Vec<_>>()
        };
        let prepared = match facade.model {
            TEQUESTA
                if aligned
                    && pose_matches(
                        facade.pose,
                        [
                            [-0.9849744, 0.17270149, 0.0, 0.0],
                            [-0.17270149, -0.9849744, 0.0, 0.0],
                            [0.0, 0.0, 1.0, 0.0],
                            [-954.687988, -1502.410034, 11.6814, 1.0],
                        ],
                    ) =>
            {
                tequesta_export::plan_facade(file, keys, &bounds())
            }
            DS17 if aligned && pose_matches(facade.pose, ds17_export::POSE) => {
                ds17_export::plan_facade(file, keys, &bounds())
            }
            _ => resolver.plan(
                file,
                keys,
                source.parent().ok_or("Dossier du jeu absent")?,
                &facade,
            ),
        };
        let (mut facade_patches, mut facade_plans) =
            prepared.map_err(|error| format!("{} · {error}", facade.label))?;
        if let Some(root) = &root {
            // Each facade planner returns its drawable first, followed by its collision resources.
            let drawable = &mut facade_patches[0];
            let changed = exclude_drawable(file, keys, root, &facade.label, drawable)
                .map_err(|why| format!("{} · {why}", facade.label))?;
            if changed != 0 {
                facade_plans[0] = plan_patch(file, keys, drawable)
                    .map_err(|why| format!("{} · Maillage d’essai : {why}", facade.label))?;
                excluded += changed;
            }
            println!("{} : {changed} modèle(s) exclu(s) du ray tracing", facade.label);
        }
        for patch in &facade_patches {
            if !rows.insert((patch.base, patch.entry)) {
                return Err("Deux façades modifient la même ressource native. Regroupe les coupes d’un même placement ou exporte les lots séparément.".into());
            }
        }
        patches.extend(facade_patches);
        plans.extend(facade_plans);
    }
    if exclude_facades_from_ray_tracing && excluded == 0 {
        return Err("Les modèles de ce lot ne participent pas au ray tracing".into());
    }
    Ok((patches, plans))
}

fn exclude_drawable(
    file: &mut fs::File,
    keys: &GtaViKeys,
    root: &Gta6Mount,
    label: &str,
    patch: &mut BodyPatch,
) -> Result<usize> {
    let archive = root
        .archive
        .entries
        .iter()
        .find(|row| row.is_nested_archive() && root.absolute_start(row) == Some(patch.base))
        .ok_or("Secteur du maillage introuvable")?;
    let group = root.open_nested(file, archive, keys)?;
    let layout = group
        .archive
        .entry_extra(patch.entry as usize)
        .and_then(|extra| extra.nested)
        .ok_or("Descripteur de ressource absent")?;
    let virtual_section = patch
        .body
        .get_mut(..(layout.virtual_size & !0xf) as usize)
        .ok_or("Section virtuelle tronquée")?;
    let expected = or_io::gta6::hash::name_hash64(label.trim_end_matches(".#dr").as_bytes());
    if or_io::gta6::headerless::stated_model_word(virtual_section)? != expected {
        return Err("Le maillage ne correspond pas au modèle de façade".into());
    }
    super::resource_pack::exclude_drawable_from_ray_tracing(virtual_section)
}

pub(super) fn verify_passages(
    visual_before: &Rpf9Sections,
    visual_after: &Rpf9Sections,
    collision: &[(&Rpf9Sections, &Rpf9Sections)],
    pose: [[f32; 4]; 4],
    openings: &[CutVolume],
) -> Result<()> {
    let before = read_drawable(
        &visual_before.virtual_section,
        Some(&visual_before.physical),
    )?;
    let after = read_drawable(&visual_after.virtual_section, Some(&visual_after.physical))?;
    let bounds = |sections| BoundHolder::Bound.read(sections);
    let pairs = collision
        .iter()
        .map(|(old, new)| Ok((bounds(old)?, bounds(new)?)))
        .collect::<Result<Vec<_>>>()?;
    for (index, cut) in openings.iter().enumerate() {
        let mut original_wall = false;
        for side in [0.15, 0.5, 0.85] {
            for height in [0.15, 0.5, 0.85] {
                let (start, end) = cut.ray(side, height, 0.20);
                let (a, b) = (placed(pose, start), placed(pose, end));
                let still_visual = survey::hits_drawable(&after, start, end);
                let still_solid = pairs
                    .iter()
                    .any(|(_, bound)| survey::hits_bound(bound, a, b));
                if still_visual || still_solid {
                    return Err(format!("Ouverture {} : {} obstrue le passage à la relecture. Vérifie la profondeur du volume.", index + 1,
                        if still_visual { "le maillage" } else { "la collision" }).into());
                }
                original_wall |= survey::hits_drawable(&before, start, end)
                    && pairs
                        .iter()
                        .any(|(bound, _)| survey::hits_bound(bound, a, b));
            }
        }
        if !original_wall {
            return Err(format!(
                "Ouverture {} : aucun mur avec collision principale confirmé à cette position",
                index + 1
            )
            .into());
        }
        // Check the retained jambs and lintel as well as the opening. When a
        // second deliberate cut crosses a witness it has its own passage test.
        let width = 1 - cut.depth;
        let dx = 0.15 / (cut.bounds.high[width] - cut.bounds.low[width]);
        let dz = 0.15 / (cut.bounds.high[2] - cut.bounds.low[2]);
        for (side, height) in [(-dx, 0.5), (1.0 + dx, 0.5), (0.5, 1.0 + dz)] {
            let (start, end) = cut.ray(side, height, 0.20);
            if openings.iter().any(|other| {
                segment_box(
                    other.local(start),
                    other.local(end),
                    other.bounds.low,
                    other.bounds.high,
                )
                .is_some()
            }) {
                continue;
            }
            let (a, b) = (placed(pose, start), placed(pose, end));
            let was_solid = pairs.iter().any(|(old, _)| survey::hits_bound(old, a, b));
            let still_solid = pairs.iter().any(|(_, new)| survey::hits_bound(new, a, b));
            if (!was_solid && still_solid)
                || (was_solid && !still_solid && survey::hits_drawable(&before, start, end))
            {
                return Err(format!(
                    "Ouverture {} · une collision voisine change en dehors de la découpe",
                    index + 1
                )
                .into());
            }
        }
    }
    println!(
        "{} ouverture(s) relue(s), neuf rayons de passage par ouverture",
        openings.len()
    );
    Ok(())
}

pub(super) fn entry(mount: &Gta6Mount, hash: u64) -> Result<&or_io::container::rpf::Gta6Entry> {
    let mut entries = mount
        .archive
        .entries
        .iter()
        .filter(|row| row.name64 == hash);
    let row = entries
        .next()
        .ok_or_else(|| format!("Entrée absente {hash:016x}"))?;
    if entries.next().is_some() {
        return Err(format!("Entrée ambiguë {hash:016x}").into());
    }
    Ok(row)
}
