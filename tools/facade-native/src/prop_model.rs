
use super::*;
use or_io::container::rpf::{gta6_patch::read_row_by_chunks, plan_patch, BodyPatch, Gta6Mount, GtaViKeys};


const ATLAS: u64 = 0xbf87340ba0ddc5e9;

fn profile(mount: &Gta6Mount, index: u32) -> Option<(usize, usize)> {
    let descriptor = mount.archive.entry_extra(index as usize)?.nested?;
    let virtual_len = (descriptor.virtual_size & !0xf) as usize;
    let physical = (descriptor.flags & !0xf) as usize;
    (descriptor.resource_type & 0xff == 2 && virtual_len > 1000 && physical > 9000 && physical < 600_000)
        .then_some((virtual_len, physical))
}

fn components(drawable: &or_io::gta6::headerless::Drawable) -> Option<(usize, Vec<usize>)> {
    let mut triangles = Vec::new();
    if drawable.shaders.len() != 1 || drawable.levels[3].is_some() {
        return None;
    }
    for level in &drawable.levels[..3] {
        let models = level.as_ref()?;
        let [model] = models.as_slice() else { return None };
        let [Ok(mesh)] = model.geometries.as_slice() else { return None };
        if !model.in_main_view() || mesh.shader != 0 { return None }
        triangles.push(mesh.triangles.len());
    }
    let bound = drawable.bound.as_ref()?;
    let boxes = bound.children.iter()
        .filter(|child| matches!(child.bound, Some(Ok(ChildBound::Box { .. })))).count();
    (boxes > 0).then_some((boxes, triangles))
}

fn open(source: &Path, exe: &Path, archive: &str, model: &str) -> Result<(fs::File, GtaViKeys, BodyPatch, Rpf9Sections)> {
    let archive = u64::from_str_radix(archive, 16)?;
    let model = u64::from_str_radix(model, 16)?;
    if !matches!((archive, model),
        (0x0b7ffff504c41aa9, 0x62709451e88b87d0)
        | (0xc7a32de6a59d60d1, 0x9b061bf63eb7f145)
        | (0x60175adfb0b320f6, 0x5af55abeabde2b50)
    ) {
        return Err("Ce donneur ne figure pas dans le profil de ressources vérifié".into());
    }
    let keys = GtaViKeys::for_install_with(None, Some(exe))?.ok_or("Archive build not supported")?;
    let mut source = fs::File::open(source)?;
    let root = Gta6Mount::open_root(&mut source,&keys)?;
    let group_entry = root.archive.entries.iter().find(|r| r.name64 == archive).ok_or("Archive not found")?;
    let group = root.open_nested(&mut source,group_entry,&keys)?;
    let row = group.archive.entries.iter().find(|r| r.name64 == model).ok_or("Model not found")?;
    let (virt,_) = profile(&group,row.index).ok_or("Resource profile unsupported")?;
    let body = read_row_by_chunks(&group,&mut source,&keys,row.index)?;
    let resource = read_inflated(&body,virt)?;
    let drawable = read_drawable(&resource.virtual_section,Some(&resource.physical))?;
    components(&drawable).ok_or("Profile requires a simple 3-LOD model with at least one collision box")?;
    Ok((source,keys,BodyPatch{base:group.base,entry:row.index,body},resource))
}

pub(super) fn extract(source: &Path, exe: &Path, archive: &str, model: &str, out: &Path) -> Result<()> {
    let (_,_,_,resource) = open(source,exe,archive,model)?;
    let loose = write_rpf9_resource(&resource)?;
    fs::write(out,loose)?;
    Ok(())
}

pub(super) fn pack(source: &Path, exe: &Path, archive: &str, model: &str, converted: &Path, boxes: &Path, out: &Path) -> Result<()> {
    let (mut original,keys,mut patch,template) = open(source,exe,archive,model)?;
    let mut edited = read(&fs::read(converted)?)?;
    let before = read_drawable(&template.virtual_section,Some(&template.physical))?;
    let after = read_drawable(&edited.virtual_section,Some(&edited.physical))?;
    if before.name != after.name || before.shaders != after.shaders {
        return Err("Model name or material changed by converter".into());
    }
    let diffuse = before.shaders[0].texture_keys.first().and_then(|x|*x).ok_or("No diffuse atlas slot")?;
    if diffuse != ATLAS {
        let mut shaders = before.shaders.clone();
        shaders[0].texture_keys[0] = Some(ATLAS);
        or_io::gta6::headerless::write_shaders(
            Rpf9Role::Drawable, &mut edited.virtual_section, None, &shaders
        )?;
        let rebound = read_drawable(&edited.virtual_section, Some(&edited.physical))?;
        if rebound.shaders[0].texture_keys[0] != Some(ATLAS) { return Err("Atlas key failed to roundtrip".into()) }
    }
    prop_trial::apply_collision_rows(&mut edited, boxes)?;
    let edited = resource_pack::visual(&template,&edited).or_else(|_| resource_pack::visual_with_tail_slack(&template,&edited,16))?;
    patch.body = [edited.virtual_section,edited.physical].concat();
    let plan = plan_patch(&mut original,&keys,&patch)?;
    tequesta_export::write_compact(&mut original,&keys,&[plan],&[patch],out)
}