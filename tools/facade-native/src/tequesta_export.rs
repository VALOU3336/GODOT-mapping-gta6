use super::*;
use or_io::container::rpf::{
    gta6_patch::{every_table_span, read_row_by_chunks, write_planned_copy_with},
    plan_patch, BodyPatch, Gta6Mount, GtaViKeys, PatchPlan,
};
use std::io::Write;

const ARCHIVE: u64 = 0xd79eb8429f30365d;
const DRAWABLE: u64 = 0x9e4642d07c22e337;
const COLLISION: u64 = 0x29f5036841fea80e;
const WALL_X: f32 = 6.185;
const CHILD: usize = 0;
const PRIMITIVE: usize = 708;
pub(super) const ACTIVE_ADDON: &str = "tequesta.rpfmod";
pub(super) const STAGED_ADDON: &str = "tequesta.ready.rpfmod";

pub(super) enum ExportFormat {
    Check,
    Compact,
    LegacyCopy,
}

pub(super) fn addon_folder(workspace: &Path) -> Result<PathBuf> {
    let workspace = workspace.canonicalize()?;
    let folder = workspace.join("mods").join("TequestaFacade").join("files");
    if folder.canonicalize()? != folder {
        return Err("Le dossier du mod Tequesta doit se trouver dans le projet".into());
    }
    Ok(folder)
}

pub(super) fn install_addon(workspace: &Path) -> Result<()> {
    let folder = addon_folder(workspace)?;
    let ready = folder.join(STAGED_ADDON);
    if ready.canonicalize()? != ready {
        return Err("Le paquet prêt doit se trouver directement dans le dossier du mod".into());
    }
    // VODKA reads the entire package before starting. Publishing doesn't alter any open session.
    fs::rename(ready, folder.join(ACTIVE_ADDON))?;
    Ok(())
}

#[cfg(windows)]
pub(super) fn install(trial: &Path) -> Result<()> {
    use std::os::windows::{fs::OpenOptionsExt, process::CommandExt};

    let trial = trial.canonicalize()?;
    if trial.file_name().and_then(|name| name.to_str()) != Some("Tequesta-Test")
        || !trial.join("archive-verified.txt").is_file()
    {
        return Err("Dossier de test Tequesta non reconnu".into());
    }
    let game = trial.join("game");
    if game.canonicalize()? != game {
        return Err("Le dossier de jeu doit être la copie Tequesta de ce projet".into());
    }
    let current = game.join("levels.rpf");
    let ready = game.join("levels.mapper-ready.rpf");
    if current.canonicalize()? != current || ready.canonicalize()? != ready {
        return Err(
            "L’archive et son export doivent se trouver directement dans la copie Tequesta".into(),
        );
    }
    if fs::metadata(&ready)?.len() != fs::metadata(&current)?.len() {
        return Err("L’archive prête a une longueur incorrecte".into());
    }
    let tasks = std::process::Command::new("tasklist.exe")
        .args(["/fo", "csv", "/nh", "/fi", "IMAGENAME eq vodka.exe"])
        .creation_flags(0x0800_0000)
        .output()?;
    if !tasks.status.success() {
        return Err("Impossible de vérifier si le jeu utilise la copie".into());
    }
    if String::from_utf8_lossy(&tasks.stdout)
        .lines()
        .any(|line| line.to_ascii_lowercase().starts_with("\"vodka.exe\""))
    {
        return Err("L’archive est prête. Ferme la partie VODKA, puis relance Exporter jeu pour l’installer.".into());
    }
    // Test that readers have released the copy. The final rename can still fail if a new reader wins the race.
    drop(
        fs::OpenOptions::new()
            .read(true)
            .share_mode(0)
            .open(&current)?,
    );
    fs::rename(&ready, &current)?;
    println!("Archive Tequesta installée dans la copie de test.");
    Ok(())
}

#[cfg(not(windows))]
pub(super) fn install(_: &Path) -> Result<()> {
    Err("Installation Tequesta prise en charge sous Windows".into())
}

fn row(mount: &Gta6Mount, hash: u64) -> Result<&or_io::container::rpf::Gta6Entry> {
    let mut entries = mount
        .archive
        .entries
        .iter()
        .filter(|entry| entry.name64 == hash);
    let entry = entries
        .next()
        .ok_or_else(|| format!("Entrée Tequesta absente ({hash:#018x})"))?;
    if entries.next().is_some() {
        return Err(format!("Entrée Tequesta ambiguë ({hash:#018x})").into());
    }
    Ok(entry)
}

fn mount(file: &mut (impl Read + Seek), keys: &GtaViKeys) -> Result<Gta6Mount> {
    let root = Gta6Mount::open_root(file, keys)?;
    Ok(root.open_nested(file, row(&root, ARCHIVE)?, keys)?)
}

fn world([x, y, z]: Point) -> Point {
    [
        -954.687988 + (-0.9849744 * x - 0.17270149 * y),
        -1502.410034 + (0.17270149 * x - 0.9849744 * y),
        11.6814 + z,
    ]
}

fn collision_openings(source: &Rpf9Sections, openings: &[Opening]) -> Result<Vec<Opening>> {
    let bound = BoundHolder::Bound.read(source)?;
    let child = &bound
        .children
        .get(CHILD)
        .ok_or("Collision Tequesta : enfant absent")?;
    let Some(Ok(ChildBound::Geometry(mesh))) = &child.bound else {
        return Err("Collision Tequesta : géométrie absente".into());
    };
    let Some(Primitive::Box(vertices)) = mesh.primitives.get(PRIMITIVE) else {
        return Err("Collision Tequesta : boîte de façade absente".into());
    };
    let corners = vertices.map(|i| placed(child.matrix, mesh.vertices[i as usize]));
    let edges = box_axes(corners);
    let normals = [
        cross(edges[1], edges[2]),
        cross(edges[2], edges[0]),
        cross(edges[0], edges[1]),
    ];
    let determinant = dot(edges[0], normals[0]);
    if determinant.abs() < 1e-8
        || edges[0][1] < 5.0
        || edges[1][0].abs() > 0.05
        || edges[2][2] < 6.0
    {
        return Err("Orientation ou dimensions différentes de la boîte de façade vérifiée".into());
    }
    let fraction = |p| normals.map(|normal| dot(sub(world(p), corners[0]), normal) / determinant);
    openings
        .iter()
        .enumerate()
        .map(|(i, opening)| {
            let inside = fraction([WALL_X, opening.low[1], opening.low[2]]);
            let outside = fraction([WALL_X, opening.high[1], opening.high[2]]);
            let side_a = fraction([opening.low[0], opening.low[1], opening.low[2]])[1];
            let side_b = fraction([opening.high[0], opening.low[1], opening.low[2]])[1];
            let width_min = inside[0].min(outside[0]);
            let width_max = inside[0].max(outside[0]);
            if width_min < 0.0
                || width_max > 1.0
                || outside[2] <= 0.0
                || inside[2] >= 1.0
                || side_a.min(side_b) > 0.0
                || side_a.max(side_b) < 1.0
            {
                return Err(format!(
                    "Ouverture {} hors de la boîte de façade Tequesta prise en charge",
                    i + 1
                )
                .into());
            }
            Opening::new(
                [width_min, 0.0, inside[2].max(0.0)],
                [width_max, 1.0, outside[2].min(1.0)],
            )
        })
        .collect()
}

pub(super) fn export(
    source: &Path,
    exe: &Path,
    out: &Path,
    openings: &[Opening],
    format: ExportFormat,
) -> Result<()> {
    if openings.is_empty() || openings.len() > 12 {
        return Err("Tequesta accepte entre une et douze ouvertures par export".into());
    }
    if !matches!(format, ExportFormat::Check) && out.exists() {
        return Err("Une archive exportée attend déjà son installation".into());
    }
    let keys = GtaViKeys::for_install_with(None, Some(exe))?
        .ok_or("Exécutable local incompatible avec l’archive")?;
    let mut original = fs::File::open(source)?;
    let (patches, plans) = plan_facade(&mut original, &keys, openings)?;
    match format {
        ExportFormat::Check => return Ok(()),
        ExportFormat::Compact => return write_compact(&mut original, &keys, &plans, &patches, out),
        ExportFormat::LegacyCopy => {}
    }

    copy_verified(source, exe, out, openings.len(), &keys, plans, &patches)
}

pub(super) fn plan_facade(
    original: &mut fs::File, keys: &GtaViKeys, openings: &[Opening],
) -> Result<(Vec<BodyPatch>, Vec<PatchPlan>)> {
    let group = mount(original, keys)?;
    let visual_entry = row(&group, DRAWABLE)?.index;
    let collision_entry = row(&group, COLLISION)?.index;
    let visual_body = read_row_by_chunks(&group, original, keys, visual_entry)?;
    let collision_body = read_row_by_chunks(&group, original, keys, collision_entry)?;
    let drawable = read_inflated(&visual_body, 172528)?;
    let bound = read_collision(&collision_body)?;
    let holes = collision_openings(&bound, openings)?;
    let visual =
        visual_cut::pack_tequesta(&drawable, &visual_cut::carve_batch(&drawable, openings)?)?;
    let (collision, slabs) = box_cut::split_batch(&bound, CHILD, PRIMITIVE, &holes)?;
    let collision = box_cut::pack_tequesta(&collision_body, &collision.virtual_section)?;
    println!(
        "{} ouvertures, boîte remplacée par {slabs} parties solides",
        openings.len()
    );
    let patches = vec![
        BodyPatch {
            base: group.base,
            entry: visual_entry,
            body: [visual.virtual_section, visual.physical].concat(),
        },
        BodyPatch {
            base: group.base,
            entry: collision_entry,
            body: collision,
        },
    ];
    let plans = patches
        .iter()
        .zip(["Maillage", "Collision"])
        .map(|(patch, label)| {
            plan_patch(original, keys, patch).map_err(|error| format!("{label} : {error}"))
        })
        .collect::<std::result::Result<Vec<_>, _>>()?;
    println!("Deux ressources prêtes à écrire dans leurs blocs RPF9 d’origine");
    Ok((patches, plans))
}

fn copy_verified(
    source: &Path, exe: &Path, out: &Path, count: usize, keys: &GtaViKeys, plans: Vec<PatchPlan>, patches: &[BodyPatch],
) -> Result<()> {
    // Keep an unverified export away from the copy used by the game and from the ready filename.
    let nonce = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_nanos();
    let temp = out.with_extension(format!("rpf.{}-{nonce}.verifying", std::process::id()));
    let mut progress = None;
    let report = write_planned_copy_with(source, &temp, keys, plans, &mut |done, size| {
        let percent = done.saturating_mul(100).checked_div(size).unwrap_or(100) / 10 * 10;
        if progress != Some(percent) {
            println!("Copie RPF9 {percent} %");
            progress = Some(percent);
        }
        true
    })?;
    let verify = || -> Result<()> {
        verify_rpf_tables(source, &temp, exe)?;
        let mut file = fs::File::open(&temp)?;
        let output_group = mount(&mut file, keys)?;
        for patch in patches {
            if read_row_by_chunks(&output_group, &mut file, keys, patch.entry)? != patch.body {
                return Err(format!(
                    "L’entrée {} ne correspond pas à la ressource exportée",
                    patch.entry
                )
                .into());
            }
        }
        // Creating the ready name fails if another editor published its copy first.
        fs::hard_link(&temp, out)?;
        Ok(())
    };
    let result = verify();
    let _ = fs::remove_file(&temp);
    result?;
    println!(
        "{} ouvertures vérifiées dans la copie, {} blocs modifiés.",
        count,
        report.chunks_changed
    );
    Ok(())
}

pub(super) struct ArchiveView<'a> {
    pub(super) file: &'a mut fs::File,
    pub(super) overlay: &'a overlay_format::Overlay,
    pub(super) position: u64,
}

impl Seek for ArchiveView<'_> {
    fn seek(&mut self, to: SeekFrom) -> std::io::Result<u64> {
        self.position = self.file.seek(to)?;
        Ok(self.position)
    }
}

impl Read for ArchiveView<'_> {
    fn read(&mut self, destination: &mut [u8]) -> std::io::Result<usize> {
        let count = self.file.read(destination)?;
        self.overlay.apply(self.position, &mut destination[..count]);
        self.position += count as u64;
        Ok(count)
    }
}

pub(super) fn open_overlay(path: &Path) -> Result<overlay_format::Overlay> {
    let mut bytes = Vec::new();
    fs::File::open(path)?.take(overlay_format::MAX_BYTES as u64 + 1).read_to_end(&mut bytes)?;
    Ok(overlay_format::Overlay::decode(&bytes)?)
}

fn validate_overlay(original: &mut fs::File, exe: &Path, overlay: &overlay_format::Overlay) -> Result<()> {
    overlay.verify_source(original)?;
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Exécutable local incompatible avec l’archive")?;
    for (start, end) in every_table_span(original, &keys)? {
        if overlay.intersects(start, usize::try_from(end - start)?) {
            return Err("L’add-on touche une table RPF9 signée".into());
        }
    }
    Ok(())
}

pub(super) fn merge_overlays(source: &Path, exe: &Path, first: &Path, second: &Path, out: &Path) -> Result<()> {
    combine_overlays(source, exe, out, [first, second])
}

pub(super) fn combine_overlays<'a>(source: &Path, exe: &Path, out: &Path, inputs: impl IntoIterator<Item = &'a Path>) -> Result<()> {
    let mut inputs = inputs.into_iter();
    let mut overlay = open_overlay(inputs.next().ok_or("Aucun paquet à combiner")?)?;
    for path in inputs {
        overlay = overlay.merge(open_overlay(path)?)?;
    }
    validate_overlay(&mut fs::File::open(source)?, exe, &overlay)?;
    publish_compact(out, &overlay.encode())?;
    println!("{} blocs de façade et de props vérifiés", overlay.count());
    Ok(())
}

pub(super) fn materialize_overlay(source: &Path, exe: &Path, addon: &Path, out: &Path) -> Result<()> {
    if out.exists() {
        return Err("L’archive de destination existe déjà".into());
    }
    let overlay = open_overlay(addon)?;
    let mut original = fs::File::open(source)?;
    validate_overlay(&mut original, exe, &overlay)?;
    original.seek(SeekFrom::Start(0))?;

    let nonce = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)?.as_nanos();
    let staging = out.with_extension(format!("rpf.{}-{nonce}.tmp", std::process::id()));
    let mut output = fs::OpenOptions::new().read(true).write(true).create_new(true).open(&staging)?;
    let written = (|| -> Result<()> {
        let mut bytes = vec![0; 8 << 20];
        let mut offset = 0;
        loop {
            let count = original.read(&mut bytes)?;
            if count == 0 { break; }
            overlay.apply(offset, &mut bytes[..count]);
            output.write_all(&bytes[..count])?;
            offset += count as u64;
        }
        output.sync_all()?;
        overlay.verify_applied(&mut output)?;
        Ok(())
    })();
    drop(output);
    let published = written.and_then(|_| {
        verify_rpf_tables(source, &staging, exe)?;
        fs::hard_link(&staging, out)?;
        Ok(())
    });
    let _ = fs::remove_file(staging);
    published?;
    println!("{} blocs relus dans l’archive de ressources locale", overlay.count());
    Ok(())
}

pub(super) fn verify_materialized_overlay(source: &Path, addon: &Path, copy: &Path) -> Result<()> {
    let overlay = open_overlay(addon)?;
    overlay.verify_source(&mut fs::File::open(source)?)?;
    overlay.verify_applied(&mut fs::File::open(copy)?)?;
    Ok(())
}

pub(super) fn refresh_materialized_overlay(source: &Path, exe: &Path, prior: &Path, next: &Path, copy: &Path) -> Result<()> {
    let before = open_overlay(prior)?;
    let after = open_overlay(next)?;
    if !copy.symlink_metadata()?.file_type().is_file() || source.canonicalize()? == copy.canonicalize()? {
        return Err("La destination doit être une copie régulière distincte de l’archive d’origine".into());
    }
    let mut original = fs::File::open(source)?;
    let mut options = fs::OpenOptions::new();
    options.read(true).write(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        options.share_mode(0);
    }
    let mut file = options.open(copy)?;
    #[cfg(not(windows))]
    file.try_lock()?;
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Exécutable local incompatible avec l’archive")?;
    for (start, end) in compare_rpf_tables(&mut original, &mut file, &keys)? {
        let length = usize::try_from(end - start)?;
        if before.intersects(start, length) || after.intersects(start, length) {
            return Err("L’add-on touche une table RPF9 signée".into());
        }
    }
    let refresh = before.prepare_refresh(&after, &mut original, &mut file)?;
    if let Err(error) = refresh.write(&mut file, false).and_then(|_| file.sync_all())
        .and_then(|_| refresh.verify(&mut file, false))
        .and_then(|_| after.verify_applied(&mut file))
    {
        if let Err(restore) = refresh.write(&mut file, true).and_then(|_| file.sync_all())
            .and_then(|_| refresh.verify(&mut file, true)) {
            return Err(format!("Échec de la révision ({error}) et de sa restauration ({restore})").into());
        }
        return Err(error.into());
    }
    println!("{} blocs relus dans la nouvelle révision de la copie locale", after.count());
    Ok(())
}

pub(super) fn write_compact(original: &mut fs::File, keys: &GtaViKeys, plans: &[PatchPlan], patches: &[BodyPatch], out: &Path) -> Result<()> {
    let mut changes: Vec<_> = plans.iter().flat_map(PatchPlan::replacements).collect();
    changes.sort_unstable_by_key(|entry| entry.0);
    if !(1..=overlay_format::MAX_BLOCKS).contains(&changes.len()) {
        return Err("Nombre de blocs hors limites pour l’addon compact".into());
    }
    let payload: usize = changes.iter().map(|(_, bytes)| bytes.len()).sum();
    if payload + 52 + changes.len() * 44 > overlay_format::MAX_BYTES {
        return Err("Le contenu du mod compact dépasse 16 Mio".into());
    }
    let tables = every_table_span(original, keys)?;
    let mut bytes = overlay_format::MAGIC.to_vec();
    bytes.extend_from_slice(&original.metadata()?.len().to_le_bytes());
    bytes.extend_from_slice(&(changes.len() as u32).to_le_bytes());
    let mut base_bytes = Vec::new();
    for (offset, replacement) in &changes {
        let end = offset.checked_add(replacement.len() as u64).ok_or("Position de bloc hors limites")?;
        if tables.iter().any(|&(first, last)| *offset < last && first < end) {
            return Err("Une modification empiète sur une table RPF9 signée".into());
        }
        original.seek(SeekFrom::Start(*offset))?;
        base_bytes.resize(replacement.len(), 0);
        original.read_exact(&mut base_bytes)?;
        bytes.extend_from_slice(&offset.to_le_bytes());
        bytes.extend_from_slice(&(replacement.len() as u32).to_le_bytes());
        bytes.extend_from_slice(blake3::hash(&base_bytes).as_bytes());
        bytes.extend_from_slice(replacement);
    }
    bytes.extend_from_slice(blake3::hash(&bytes).as_bytes());
    let overlay = overlay_format::Overlay::decode(&bytes)?;
    overlay.verify_source(original)?;
    let mut view = ArchiveView { file: original, overlay: &overlay, position: 0 };
    let table = Gta6Mount::open_root(&mut view, keys)?;
    let mut groups = std::collections::BTreeMap::new();
    for patch in patches {
        if let std::collections::btree_map::Entry::Vacant(slot) = groups.entry(patch.base) {
            let group = if patch.base == 0 { table.clone() } else {
                let entry = table.archive.entries.iter().find(|row| table.absolute_start(row) == Some(patch.base))
                    .ok_or("Archive imbriquée absente de la relecture du paquet")?;
                table.open_nested(&mut view, entry, keys)?
            };
            slot.insert(group);
        }
        let group = &groups[&patch.base];
        if read_row_by_chunks(group, &mut view, keys, patch.entry)? != patch.body {
            return Err("Le mod compact ne restitue pas une ressource découpée".into());
        }
    }
    publish_compact(out, &bytes)?;
    println!("{} blocs vérifiés, mod de {} octets, tables RPF9 conservées", changes.len(), bytes.len());
    Ok(())
}

fn publish_compact(out: &Path, bytes: &[u8]) -> Result<()> {
    let nonce = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)?.as_nanos();
    let temp = out.with_extension(format!("rpfmod.{}-{nonce}.tmp", std::process::id()));
    let mut file = fs::OpenOptions::new().write(true).create_new(true).open(&temp)?;
    let written = file.write_all(bytes).and_then(|_| file.sync_all());
    drop(file);
    let published = written.and_then(|_| fs::hard_link(&temp, out));
    let _ = fs::remove_file(temp);
    published?;
    Ok(())
}

pub(super) fn extract_overlay(source: &Path, exe: &Path, addon: &Path, out: &Path) -> Result<()> {
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Exécutable local incompatible avec l’archive")?;
    let overlay = open_overlay(addon)?;
    let mut file = fs::File::open(source)?;
    overlay.verify_source(&mut file)?;
    let mut view = ArchiveView { file: &mut file, overlay: &overlay, position: 0 };
    let group = mount(&mut view, &keys)?;
    fs::create_dir(out)?;
    for (hash, name) in [(DRAWABLE, "ds_18_ch00_structure.zdr"), (COLLISION, "ds_18_18.zbn")] {
        let body = read_row_by_chunks(&group, &mut view, &keys, row(&group, hash)?.index)?;
        fs::write(out.join(name), body)?;
    }
    println!("{} blocs superposés, deux ressources extraites", overlay.count());
    Ok(())
}
