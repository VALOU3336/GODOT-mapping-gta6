//! Read the original game's existing OpenRAGE placement index. Only the indexed
//! paths are used here; placement transforms are confirmed from the RPF itself.
use super::*;
use or_io::gta6::hash::name_hash64;
use std::collections::BTreeSet;

struct Location {
    archive: u64,
    entry: u64,
    min: Point,
    max: Point,
}

pub(super) struct Index(Vec<Location>);

impl Index {
    pub(super) fn open(game: &Path) -> Result<Self> {
        let canonical = game.canonicalize()?;
        let name = canonical.to_string_lossy();
        let mut h = 0u32;
        for b in name.bytes() {
            h = h.wrapping_add(u32::from(b));
            h = h.wrapping_add(h << 10);
            h ^= h >> 6;
        }
        h = h.wrapping_add(h << 3);
        h ^= h >> 11;
        h = h.wrapping_add(h << 15);
        let local =
            std::env::var_os("LOCALAPPDATA").ok_or("Cache cartographique OpenRage introuvable")?;
        let path = PathBuf::from(local)
            .join("openrage")
            .join(format!("gta6-world-{h:08x}.bin"));
        let bytes = fs::read(&path).map_err(|why| format!("Index des placements absent ({why}). Charge d’abord le détail de la carte dans le mappeur."))?;
        let magic = bytes.get(..8).ok_or("Index des placements tronqué")?;
        if magic != b"ORG6MAP2" {
            return Err("Version d’index de placements inconnue".into());
        }
        let mut cursor = Cursor::new(bytes.get(16..).ok_or("Index des placements tronqué")?);
        let count = u32::from_le_bytes(read_array(&mut cursor)?) as usize;
        if count == 0 || count > 250_000 {
            return Err("Nombre de cartes dans l’index hors limites".into());
        }
        let mut locations = Vec::new();
        for _ in 0..count {
            let len = u32::from_le_bytes(read_array(&mut cursor)?) as usize;
            if len > 1024 {
                return Err("Chemin de carte trop long".into());
            }
            let mut path = vec![0; len];
            cursor.read_exact(&mut path)?;
            let (min, max) = (position(&mut cursor)?, position(&mut cursor)?);
            let path = std::str::from_utf8(&path)?;
            let Some(path) = path.strip_prefix("levels.rpf/") else {
                continue;
            };
            let Some((archive, entry)) = path.rsplit_once(".rpf/entries/") else {
                continue;
            };
            let Some((_, entry)) = entry
                .strip_suffix(".#map")
                .and_then(|row| row.rsplit_once('_'))
            else {
                continue;
            };
            locations.push(Location {
                archive: name_hash64(archive.as_bytes()),
                entry: u64::from_str_radix(entry, 16)?,
                min,
                max,
            });
        }
        Ok(Self(locations))
    }

    pub(super) fn near(&self, point: Point) -> BTreeSet<(u64, u64)> {
        self.0
            .iter()
            .filter(|row| (0..2).all(|i| (row.min[i] - 2.0..=row.max[i] + 2.0).contains(&point[i])))
            .map(|r| (r.archive, r.entry))
            .collect()
    }
}

fn read_array<const N: usize>(source: &mut impl Read) -> Result<[u8; N]> {
    let mut bytes = [0; N];
    source.read_exact(&mut bytes)?;
    Ok(bytes)
}

fn position(source: &mut impl Read) -> Result<Point> {
    Ok([
        f32::from_le_bytes(read_array(source)?),
        f32::from_le_bytes(read_array(source)?),
        f32::from_le_bytes(read_array(source)?),
    ])
}
