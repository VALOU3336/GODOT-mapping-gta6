use std::fs::File;
use std::io::Read;
use std::path::Path;

use or_interchange::{gltf, Primitive};
use or_io::gta6::headerless::{Drawable, Geometry};

use super::Result;

pub(super) fn check(drawable: &Drawable, sources: [&Path; 3]) -> Result<()> {
    for (level, path) in sources.into_iter().enumerate() {
        check_level(drawable, level, path)
            .map_err(|why| format!("LOD {level} · conversion du maillage : {why}"))?;
    }
    println!("3 LOD comparés aux maillages GLB avant intégration de la texture.");
    Ok(())
}

fn check_level(drawable: &Drawable, level: usize, path: &Path) -> Result<()> {
    const MAX_SOURCE_BYTES: u64 = 64 * 1024 * 1024;
    let mut bytes = Vec::new();
    File::open(path)?
        .take(MAX_SOURCE_BYTES + 1)
        .read_to_end(&mut bytes)?;
    if !bytes.starts_with(b"glTF") || bytes.len() as u64 > MAX_SOURCE_BYTES {
        return Err("le GLB doit contenir sa géométrie et tenir dans 64 Mio".into());
    }
    let source = gltf::read::load(path, &bytes)?;
    let mut primitives = source
        .objects
        .iter()
        .flat_map(|object| &object.meshes)
        .flat_map(|mesh| &mesh.primitives);
    let primitive = primitives.next().ok_or("aucun maillage source")?;
    if primitives.next().is_some() {
        return Err("plusieurs primitives dans le GLB généré par le Mapper".into());
    }
    let mut geometries = drawable.levels[level]
        .iter()
        .flatten()
        .flat_map(|model| &model.geometries);
    let geometry = geometries
        .next()
        .ok_or("aucun maillage natif")?
        .as_ref()
        .map_err(|why| why.to_string())?;
    if geometries.next().is_some() {
        return Err("un autre maillage apparaît dans le niveau natif".into());
    }
    compare(primitive, geometry)
}

fn compare(source: &Primitive, native: &Geometry) -> Result<()> {
    let positions = native.positions.as_ref().map_err(|why| why.to_string())?;
    let normals = &native.vertices.normals;
    let Some(source_uvs) = source.uvs.first() else {
        return Err("coordonnées de texture absentes du maillage source".into());
    };
    let (_, native_uvs) = native
        .vertices
        .uvs
        .iter()
        .find(|(channel, _)| Some(channel) == source.uv_channels.first())
        .or_else(|| native.vertices.uvs.first())
        .ok_or("coordonnées de texture absentes du maillage natif")?;
    let count = source.positions.len();
    if [
        positions.len(),
        normals.len(),
        source.normals.len(),
        source_uvs.len(),
        native_uvs.len(),
    ]
    .into_iter()
    .any(|length| length != count)
    {
        return Err("le nombre de sommets ou d’attributs a changé".into());
    }
    let (triangles, remainder) = source.indices.as_chunks::<3>();
    if !remainder.is_empty() || triangles != native.triangles.as_slice() {
        return Err("les indices ou l’orientation des triangles ont changé".into());
    }
    let quanta = position_quanta(native)?;
    for i in 0..count {
        let tolerance = std::array::from_fn(|axis| {
            // The writer can keep a donor's block if the source fits within two extra quanta.
            3.0 * quanta[axis] + 4.0 * f32::EPSILON * source.positions[i][axis].abs() + 1e-6
        });
        if !close(source.positions[i], positions[i], tolerance) {
            return Err(format!("le sommet {i} a changé de position").into());
        }
        // The source is normalized. Native 10-bit octahedral normals can differ by a few thousandths.
        if !close(source.normals[i], normals[i], [0.008; 3]) {
            return Err(format!("la normale du sommet {i} a changé").into());
        }
        // The signed 16-bit UV channel rounds with a step of 1/8192.
        if !close(
            source_uvs[i],
            native_uvs[i],
            [0.5 / 8192.0 + f32::EPSILON; 2],
        ) {
            return Err(format!("la coordonnée de texture du sommet {i} a changé").into());
        }
    }
    Ok(())
}

fn position_quanta(native: &Geometry) -> Result<[f32; 3]> {
    let channel = native.channels.iter().find(|c| c.index == 0);
    if channel.is_some_and(|c| c.code == 6) {
        return Ok([0.0; 3]);
    }
    // The positions reader has already checked this header and the axis word.
    let bytes = native
        .vertex_data
        .get(0x6C..0x7C)
        .ok_or("bloc de quantification absent")?;
    let axes = match u32::from_le_bytes(bytes[..4].try_into()?) {
        0 => [2, 1, 0],
        1 => [2, 0, 1],
        2 => [0, 1, 2],
        _ => return Err("axes de quantification invalides".into()),
    };
    let mut quanta = [0.0; 3];
    for (axis, bytes) in axes.into_iter().zip(bytes[4..].chunks_exact(4)) {
        quanta[axis] = f32::from_le_bytes(bytes.try_into()?).abs();
    }
    Ok(quanta)
}

fn close<const N: usize>(source: [f32; N], native: [f32; N], tolerance: [f32; N]) -> bool {
    (0..N).all(|axis| {
        source[axis].is_finite()
            && native[axis].is_finite()
            && tolerance[axis].is_finite()
            && (source[axis] - native[axis]).abs() <= tolerance[axis]
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use or_io::gta6::headerless::Channel;

    #[test]
    fn geometry_check_rejects_changes_to_faces_and_vertex_attributes() {
        let source = Primitive {
            positions: vec![[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
            normals: vec![[0.0, 0.0, 1.0]; 3],
            indices: vec![0, 1, 2],
            uvs: vec![vec![[0.0, 0.0], [1.0, 0.0], [0.0, 1.0]]],
            uv_channels: vec![28],
            ..Primitive::default()
        };
        let mut mesh = Geometry {
            shader: 0,
            vertex_count: 3,
            channels: vec![Channel {
                index: 0,
                offset: 0,
                size: 12,
                code: 6,
            }],
            triangles: vec![[0, 1, 2]],
            positions: Ok(source.positions.clone()),
            vertices: Default::default(),
            vertex_data: Vec::new(),
            index_data: Vec::new(),
        };
        mesh.vertices.normals = source.normals.clone();
        mesh.vertices.uvs = vec![(28, source.uvs[0].clone())];
        mesh.vertices.uvs[0].1[0][0] = 0.5 / 8192.0;
        compare(&source, &mesh).expect("quantized source is accepted");

        mesh.triangles[0].swap(1, 2);
        assert!(compare(&source, &mesh)
            .unwrap_err()
            .to_string()
            .contains("orientation"));
        mesh.triangles[0].swap(1, 2);
        mesh.positions.as_mut().unwrap()[0][0] = 0.02;
        assert!(compare(&source, &mesh)
            .unwrap_err()
            .to_string()
            .contains("position"));
        mesh.positions.as_mut().unwrap()[0][0] = 0.0;
        mesh.vertices.normals[0][2] = -1.0;
        assert!(compare(&source, &mesh)
            .unwrap_err()
            .to_string()
            .contains("normale"));
        mesh.vertices.normals[0][2] = 1.0;
        mesh.vertices.uvs[0].1[0][0] = 0.125;
        assert!(compare(&source, &mesh)
            .unwrap_err()
            .to_string()
            .contains("texture"));
    }
}
