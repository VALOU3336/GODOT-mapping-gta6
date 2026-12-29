//! A map edited in place: objects lowered under the ground and occluders taken away. The arrays keep
//! their addresses and the file its size; only the words that say so change.
use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::map::{occluders, stream};

use super::shape::{dot, P3};
use super::world::{Element, ENTITY};
use super::Result;

const ENTITIES: usize = 0xD0;
const BOXES: usize = 0x110;
const MODELS: usize = 0x120;
const PROP_LISTS: usize = 0x148;
const PROP_LIST: usize = 0x170;
const BOX: usize = 0x50;
const MODEL: usize = 0x40;
/// How far under its place an occluding box is put away, and the half side it keeps there.
const AWAY: f64 = 500.0;
const TINY: f64 = 0.05;

/// A place in one of the two sections.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Spot {
    physical: bool,
    at: usize,
}

impl Spot {
    fn plus(self, by: usize) -> Self {
        Self {
            at: self.at + by,
            ..self
        }
    }
}

/// The data blocks of a map, which its pointers name by number.
struct Blocks {
    root: Spot,
    blocks: Vec<(Spot, usize)>,
}

fn section(body: &Rpf9Sections, physical: bool) -> &[u8] {
    match physical {
        true => &body.physical,
        false => &body.virtual_section,
    }
}

fn bytes<const N: usize>(body: &Rpf9Sections, spot: Spot) -> Result<[u8; N]> {
    (section(body, spot.physical).get(spot.at..spot.at + N))
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| "Carte tronquée".into())
}

fn address(word: u64) -> Result<Spot> {
    match word >> 28 {
        5 | 6 => Ok(Spot {
            physical: word >> 28 == 6,
            at: (word & 0x0fff_ffff) as usize,
        }),
        _ => Err("Adresse de carte inconnue".into()),
    }
}

impl Blocks {
    fn read(body: &Rpf9Sections) -> Result<Self> {
        let head = |at| Spot {
            physical: false,
            at,
        };
        let root = u32::from_le_bytes(bytes(body, head(0x20))?) as usize;
        let table = address(u64::from_le_bytes(bytes(body, head(0x38))?))?;
        let count = u16::from_le_bytes(bytes(body, head(0x4C))?);
        let blocks = (0..usize::from(count))
            .map(|k| {
                let row = table.plus(16 * k);
                let size = u32::from_le_bytes(bytes(body, row.plus(4))?) as usize;
                let at = u64::from_le_bytes(bytes(body, row.plus(8))?);
                match size {
                    0 => Ok((head(0), 0)),
                    _ => Ok((address(at)?, size)),
                }
            })
            .collect::<Result<Vec<_>>>()?;
        let root = root
            .checked_sub(1)
            .and_then(|r| blocks.get(r))
            .ok_or("Racine de carte absente")?
            .0;
        Ok(Self { root, blocks })
    }

    /// Where the pointer at `spot` leads.
    fn follow(&self, body: &Rpf9Sections, spot: Spot) -> Result<Spot> {
        let word = u64::from_le_bytes(bytes(body, spot)?);
        let (block, size) = ((word & 0xfff) as usize)
            .checked_sub(1)
            .and_then(|b| self.blocks.get(b))
            .ok_or("Pointeur de carte invalide")?;
        let inside = (word >> 20) as usize;
        if inside >= *size {
            return Err("Pointeur de carte hors de son bloc".into());
        }
        Ok(block.plus(inside))
    }
}

/// What to do to one map.
#[derive(Debug, Default)]
pub(super) struct MapEdit {
    /// Each element with how far it goes down.
    pub lowered: Vec<(Element, f32)>,
    /// Each element a starting file moved, with the height it goes back to.
    pub restored: Vec<(Element, f32)>,
    pub boxes: Vec<usize>,
    /// Each occluding model with its triangles taken away, ascending.
    pub triangles: Vec<(usize, Vec<usize>)>,
}

/// The bytes an edit writes and where, so that nothing else can be shown to have changed.
struct Writer {
    body: Rpf9Sections,
    written: Vec<(Spot, usize)>,
}

impl Writer {
    fn put(&mut self, spot: Spot, value: &[u8]) -> Result<()> {
        let section = match spot.physical {
            true => &mut self.body.physical,
            false => &mut self.body.virtual_section,
        };
        section
            .get_mut(spot.at..spot.at + value.len())
            .ok_or("Écriture hors de la carte")?
            .copy_from_slice(value);
        self.written.push((spot, value.len()));
        Ok(())
    }

    /// The edited body, once every other byte is shown to be `base`'s.
    fn finish(self, base: &Rpf9Sections) -> Result<Rpf9Sections> {
        let mut check = self.body.clone();
        for (spot, len) in &self.written {
            let old = section(base, spot.physical)[spot.at..spot.at + len].to_vec();
            let section = match spot.physical {
                true => &mut check.physical,
                false => &mut check.virtual_section,
            };
            section[spot.at..spot.at + len].copy_from_slice(&old);
        }
        if check.virtual_section != base.virtual_section || check.physical != base.physical {
            return Err("Un octet étranger à la modification a changé".into());
        }
        Ok(self.body)
    }
}

/// `edit` made to `base`, then read again and compared with what was asked.
pub(super) fn apply(base: &Rpf9Sections, edit: &MapEdit) -> Result<Rpf9Sections> {
    let blocks = Blocks::read(base)?;
    let mut writer = Writer {
        body: base.clone(),
        written: Vec::new(),
    };
    let mut wanted = stream::from_sections(&base.virtual_section, &base.physical)?;
    let lowered = edit.lowered.iter().map(|&(e, drop)| (e, None, drop));
    let restored = edit.restored.iter().map(|&(e, to)| (e, Some(to), 0.0));
    for (element, to, drop) in lowered.chain(restored) {
        let (spot, height) = height_spot(base, &blocks, &wanted, element)?;
        if f32::from_le_bytes(bytes(base, spot)?).to_bits() != height.to_bits() {
            return Err("La hauteur d’un objet n’est pas à la place attendue".into());
        }
        let new = to.unwrap_or(height - drop);
        writer.put(spot, &new.to_le_bytes())?;
        match element.item.checked_sub(wanted.entities.len()) {
            None => wanted.entities[element.item].position[2] = new,
            Some(list) => wanted.prop_lists[list].instances[element.one][2][3] = new,
        }
    }
    let mut hidden = occluders::from_sections(&base.virtual_section, &base.physical)?;
    if !edit.boxes.is_empty() {
        let array = blocks.follow(base, blocks.root.plus(BOXES))?;
        for &k in &edit.boxes {
            put_away(&mut writer, array.plus(BOX * k), &mut hidden.boxes[k])?;
        }
    }
    if !edit.triangles.is_empty() {
        let array = blocks.follow(base, blocks.root.plus(MODELS))?;
        for (k, gone) in &edit.triangles {
            let record = array.plus(MODEL * k);
            let model = &mut hidden.models[*k];
            let vertices = 12 * model.vertices.len();
            let mut index = 0;
            model.triangles.retain(|_| {
                index += 1;
                gone.binary_search(&(index - 1)).is_err()
            });
            let data = blocks.follow(base, record.plus(0x28))?.plus(vertices);
            let left = model.triangles.as_flattened().to_vec();
            writer.put(data, &left)?;
            writer.put(
                record.plus(0x20),
                &((vertices + left.len()) as u32).to_le_bytes(),
            )?;
            writer.put(
                record.plus(0x32),
                &(model.triangles.len() as u16).to_le_bytes(),
            )?;
        }
    }
    let body = writer.finish(base)?;
    if stream::from_sections(&body.virtual_section, &body.physical)? != wanted {
        return Err("La carte relue contient un autre changement".into());
    }
    let read = occluders::from_sections(&body.virtual_section, &body.physical)?;
    let same_boxes = read.boxes.len() == hidden.boxes.len()
        && (read.boxes.iter().zip(&hidden.boxes)).all(|(a, b)| {
            (a.corners.iter().flatten().zip(b.corners.iter().flatten()))
                .all(|(a, b)| (a - b).abs() < 0.02)
        });
    if !same_boxes || read.models != hidden.models {
        return Err("Les occlusions relues diffèrent de celles attendues".into());
    }
    Ok(body)
}

fn height_spot(
    body: &Rpf9Sections,
    blocks: &Blocks,
    map: &stream::StreamMap,
    element: Element,
) -> Result<(Spot, f32)> {
    let missing = "Objet absent de sa carte";
    let Some(list) = element.item.checked_sub(map.entities.len()) else {
        let e = map.entities.get(element.item).ok_or(missing)?;
        let pointers = blocks.follow(body, blocks.root.plus(ENTITIES))?;
        let record = blocks.follow(body, pointers.plus(8 * element.item))?;
        return Ok((record.plus(0x40), e.position[2]));
    };
    let t = (map.prop_lists.get(list))
        .and_then(|l| l.instances.get(element.one))
        .filter(|_| element.one != ENTITY)
        .ok_or(missing)?;
    let lists = blocks.follow(body, blocks.root.plus(PROP_LISTS))?;
    let instances = blocks.follow(body, lists.plus(PROP_LIST * list + 0x90))?;
    Ok((instances.plus(0x40 * element.one + 0x2C), t[2][3]))
}

/// The box whose record is at `spot` made tiny, far under the place it stood at. The array keeps its
/// length, so nothing that counts or numbers the boxes moves.
fn put_away(writer: &mut Writer, spot: Spot, read: &mut occluders::BoxOccluder) -> Result<()> {
    let row = |k: usize| -> Result<P3> {
        let mut out = [0.0; 3];
        for (i, slot) in out.iter_mut().enumerate() {
            let at = spot.plus(0x20 + 16 * k + 4 * i);
            *slot = f64::from(f32::from_le_bytes(bytes(&writer.body, at)?));
        }
        Ok(out)
    };
    let rows = [row(0)?, row(1)?, row(2)?];
    let mut centre: P3 =
        std::array::from_fn(|i| read.corners.iter().map(|c| f64::from(c[i])).sum::<f64>() / 8.0);
    centre[2] -= AWAY;
    // A box states its corners along its own axes, turned about the world's origin.
    let own = rows.map(|r| dot(r, centre) as f32);
    let tiny = TINY as f32;
    for (i, mid) in own.into_iter().enumerate() {
        for (at, face) in [(0x00, mid - tiny), (0x10, mid + tiny)] {
            writer.put(spot.plus(at + 4 * i), &face.to_le_bytes())?;
        }
    }
    read.corners = std::array::from_fn(|corner| {
        std::array::from_fn(|i| {
            (0..3)
                .map(|a| {
                    let side = if corner >> a & 1 == 0 { -tiny } else { tiny };
                    (own[a] + side) * rows[a][i] as f32
                })
                .sum::<f32>()
        })
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use or_io::container::rpf::Rpf9Form;

    fn body() -> Rpf9Sections {
        Rpf9Sections {
            form: Rpf9Form::BlockMapped,
            virtual_section: vec![0; 64],
            physical: vec![0; 32],
        }
    }

    #[test]
    fn a_write_outside_the_edit_is_noticed() {
        let base = body();
        let spot = Spot {
            physical: true,
            at: 4,
        };
        let mut writer = Writer {
            body: base.clone(),
            written: Vec::new(),
        };
        writer.put(spot, &[1, 2, 3, 4]).unwrap();
        assert!(writer.put(spot.plus(27), &[1, 2]).is_err());
        assert_eq!(writer.finish(&base).unwrap().physical[4..8], [1, 2, 3, 4]);
        let mut writer = Writer {
            body: base.clone(),
            written: Vec::new(),
        };
        writer.put(spot, &[1, 2, 3, 4]).unwrap();
        writer.body.physical[9] = 1;
        assert!(writer.finish(&base).is_err());
    }

    #[test]
    fn a_box_put_away_keeps_its_axes_and_leaves_its_place() {
        let mut base = body();
        base.virtual_section.resize(BOX, 0);
        let (s, c) = 30f32.to_radians().sin_cos();
        let rows = [[c, s, 0.0], [-s, c, 0.0], [0.0, 0.0, 1.0]];
        for (k, row) in rows.iter().enumerate() {
            for (i, v) in row.iter().enumerate() {
                let at = 0x20 + 16 * k + 4 * i;
                base.virtual_section[at..at + 4].copy_from_slice(&v.to_le_bytes());
            }
        }
        let mut read = occluders::BoxOccluder {
            corners: [[-576.0, 1179.0, 4.0]; 8],
        };
        let mut writer = Writer {
            body: base.clone(),
            written: Vec::new(),
        };
        put_away(
            &mut writer,
            Spot {
                physical: false,
                at: 0,
            },
            &mut read,
        )
        .unwrap();
        assert_eq!(
            writer.body.virtual_section[0x20..],
            base.virtual_section[0x20..]
        );
        for corner in read.corners {
            assert!((corner[0] + 576.0).abs() < 0.2 && (corner[1] - 1179.0).abs() < 0.2);
            assert!((corner[2] + 496.0).abs() < 0.2);
        }
    }

    #[test]
    fn a_pointer_names_a_block_and_a_place_in_it() {
        let mut base = body();
        base.virtual_section[..8].copy_from_slice(&((3u64 << 20) | 2).to_le_bytes());
        let here = Spot {
            physical: false,
            at: 0,
        };
        let blocks = Blocks {
            root: here,
            blocks: vec![
                (here, 8),
                (
                    Spot {
                        physical: true,
                        at: 16,
                    },
                    8,
                ),
            ],
        };
        assert_eq!(
            blocks.follow(&base, here).unwrap(),
            Spot {
                physical: true,
                at: 19
            }
        );
        base.virtual_section[2] = 0x80;
        assert!(blocks.follow(&base, here).is_err());
        assert!(address(0x5000_0010).is_ok() && address(0x7000_0010).is_err());
    }
}
