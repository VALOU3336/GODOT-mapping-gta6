use super::*;
use or_io::container::rpf::Rpf9Form;

const WALL: [Point; 8] = [
    [-1.55, 0.0, 0.0],
    [-0.55, 0.0, 0.0],
    [0.55, 0.0, 0.0],
    [1.55, 0.0, 0.0],
    [-1.55, 0.0, 2.15],
    [-0.55, 0.0, 2.15],
    [0.55, 0.0, 2.15],
    [1.55, 0.0, 2.15],
];
const FACES: [[usize; 3]; 6] = [
    [0, 1, 5],
    [0, 5, 4],
    [1, 2, 6],
    [1, 6, 5],
    [2, 3, 7],
    [2, 7, 6],
];

fn set(bytes: &mut [u8], at: usize, value: impl AsRef<[u8]>) {
    let value = value.as_ref();
    bytes[at..at + value.len()].copy_from_slice(value);
}

fn pointer(bytes: &mut [u8], at: usize, offset: usize) {
    set(bytes, at, (0x5000_0000u64 + offset as u64).to_le_bytes());
}

fn point_at(bytes: &mut [u8], at: usize, point: Point) {
    for (axis, coordinate) in point.iter().enumerate() {
        set(bytes, at + axis * 4, coordinate.to_le_bytes());
    }
}

fn mapped(mut data: Vec<u8>, graphics: Vec<u8>) -> Rpf9Sections {
    pointer(&mut data, 8, 0x800);
    data[0x808] = 1;
    data[0x809] = u8::from(!graphics.is_empty());
    Rpf9Sections {
        form: Rpf9Form::BlockMapped,
        virtual_section: data,
        physical: graphics,
    }
}

fn drawable() -> Rpf9Sections {
    let mut system = vec![0; 0x900];
    let mut graphics = vec![0; 0x200];
    for (field, target) in [
        (0x10, 0x100),
        (0x50, 0x180),
        (0xA8, 0x700),
        (0x110, 0x140),
        (0x140, 0x720),
        (0x180, 0x1A0),
        (0x1A0, 0x1B0),
        (0x1B8, 0x200),
        (0x1C8, 0x260),
        (0x1D0, 0x280),
        (0x200, 0x210),
        (0x218, 0x300),
        (0x250, 0x500),
        (0x340, 0x380),
        (0x500, 0x550),
        (0x740, 0x780),
    ] {
        pointer(&mut system, field, target);
    }
    for (at, value) in [
        (0x118, 1u16),
        (0x11A, 1),
        (0x188, 1),
        (0x18A, 1),
        (0x1C0, 1),
        (0x1E6, 1),
        (0x30C, 4),
        (0x30E, 9),
        (0x508, 1),
        (0x50A, 6),
        (0x55C, 4),
        (0x55E, 8),
    ] {
        set(&mut system, at, value.to_le_bytes());
    }
    system[0x1E4] = 1;
    set(&mut system, 0x700, b"wall#dr\0");
    set(&mut system, 0x7C, 1000.0f32.to_le_bytes());
    set(&mut system, 0x720, 0xABCD_0123u32.to_le_bytes());
    point_at(&mut system, 0x30, [-1.55, 0.0, 0.0]);
    point_at(&mut system, 0x40, [1.55, 0.0, 2.15]);
    point_at(&mut system, 0x260, [-1.55, 0.0, 0.0]);
    point_at(&mut system, 0x270, [1.55, 0.0, 2.15]);
    set(&mut system, 0x318, 0x6000_0000u64.to_le_bytes());
    set(&mut system, 0x308, 48u32.to_le_bytes());
    set(&mut system, 0x310, 0x1601u32.to_le_bytes());
    set(&mut system, 0x380, 0x60u32.to_le_bytes());
    system[0x450] = 12;
    system[0x484] = 6;
    set(
        &mut system,
        0x4B8,
        (1u64 | (12 << 2) | (8 << 10)).to_le_bytes(),
    );
    set(&mut graphics, 0, (0x30u32 << 8 | 0x63).to_le_bytes());
    set(&mut graphics, 0x5C, 0x200u32.to_le_bytes());
    for (i, p) in WALL.iter().enumerate() {
        point_at(&mut graphics, 0x60 + i * 12, *p);
    }
    set(&mut system, 0x50C, (8u32 << 8).to_le_bytes());
    set(&mut system, 0x558, 20u32.to_le_bytes());
    set(&mut system, 0x560, 0x1380u32.to_le_bytes());
    set(&mut system, 0x568, 0x6000_0100u64.to_le_bytes());
    let header = [0x8000_0001u32, 6, 8, 7 | 5 << 7, 0, 0, 0];
    for (i, word) in header.iter().enumerate() {
        set(&mut graphics, 0x100 + i * 4, word.to_le_bytes());
    }
    for (i, [a, b, c]) in FACES.iter().copied().enumerate() {
        set(
            &mut graphics,
            0x11C + 4 * i,
            ((a | b << 7 | c << 14) as u32).to_le_bytes(),
        );
    }
    for i in 0..8u16 {
        set(&mut graphics, 0x134 + i as usize * 2, i.to_le_bytes());
    }
    mapped(system, graphics)
}

fn bounds() -> Rpf9Sections {
    let mut system = vec![0; 0x900];
    let child = 0x100;
    system[0x10] = 6;
    system[0x11] = 1;
    system[child + 0x10] = 5;
    for root in [0, child] {
        point_at(&mut system, root + 0x20, [2.0, 0.1, 2.5]);
        point_at(&mut system, root + 0x30, [-2.0, -0.1, -0.1]);
        set(&mut system, root + 0x14, 3.5f32.to_le_bytes());
    }
    for (field, target) in [
        (0x70, 0x260),
        (0x260, child),
        (0x78, 0x280),
        (0x80, 0x280),
        (0x88, 0x2C0),
        (0x188, 0x300),
        (0x1B0, 0x360),
        (0x230, 0x3A0),
        (0x3F0, 0x420),
    ] {
        pointer(&mut system, field, target);
    }
    for axis in 0..4 {
        set(&mut system, 0x280 + 20 * axis, 1.0f32.to_le_bytes());
    }
    set(&mut system, 0x2C0, 0x13u64.to_le_bytes());
    for (at, value) in [(0x98, 1u16), (0x9A, 1), (0x184, 8), (0x42E, 6)] {
        set(&mut system, at, value.to_le_bytes());
    }
    for (at, value) in [(0x1D0, 8u32), (0x1D4, 6), (0x3F8, 1)] {
        set(&mut system, at, value.to_le_bytes());
    }
    point_at(&mut system, 0x190, [0.001; 3]);
    point_at(&mut system, 0x3B0, [2.0, 0.1, 2.5]);
    point_at(&mut system, 0x3C0, [-2.0, -0.1, -0.1]);
    point_at(&mut system, 0x3D0, [10000.0; 3]);
    for (i, p) in WALL.iter().enumerate() {
        for (axis, value) in p.iter().enumerate() {
            set(
                &mut system,
                0x360 + i * 6 + axis * 2,
                ((value * 1000.0).round() as i16).to_le_bytes(),
            );
        }
    }
    for (i, face) in FACES.iter().enumerate() {
        let at = 0x300 + i * 16;
        set(&mut system, at, [255, 255, 255, 0]);
        for (k, index) in face.iter().enumerate() {
            set(&mut system, at + 4 + k * 2, (*index as u16).to_le_bytes());
            set(&mut system, at + 10 + k * 2, u16::MAX.to_le_bytes());
        }
    }
    mapped(system, Vec::new())
}

fn ray(x: f32, faces: impl IntoIterator<Item = Triangle>) -> bool {
    faces
        .into_iter()
        .any(|face| segment_hit([x, -1.0, 1.0], [x, 1.0, 1.0], face).is_some())
}

#[test]
fn native_wall_roundtrip_opens_centre_and_keeps_side() -> Result<()> {
    let opening = Opening::new([-0.55, -0.2, 0.0], [0.55, 0.2, 2.15])?;
    let original_visual = read(&write_rpf9_resource(&drawable())?)?;
    let original_collision = read(&write_rpf9_resource(&bounds())?)?;
    let (visual, visual_removed) = carve_drawable(&original_visual, opening)?;
    let (collision, collision_removed) = carve_bound(&original_collision, opening)?;
    assert_eq!((visual_removed, collision_removed), (2, 2));
    let render_at = |sections: &Rpf9Sections| -> Result<Vec<Triangle>> {
        let model = read_drawable(&sections.virtual_section, Some(&sections.physical))?;
        let mesh = model.levels[0].as_ref().unwrap()[0].geometries[0]
            .as_ref()
            .unwrap();
        let positions = mesh.positions.as_ref().unwrap();
        Ok(mesh
            .triangles
            .iter()
            .map(|tri| tri.map(|i| positions[i as usize]))
            .collect())
    };
    let collision_at = |sections: &Rpf9Sections| -> Result<Vec<Triangle>> {
        let bound = BoundHolder::Bound.read(sections)?;
        let child = &bound.children[0];
        let Some(Ok(ChildBound::Geometry(mesh))) = &child.bound else {
            panic!("expected wall geometry");
        };
        Ok(mesh
            .primitives
            .iter()
            .filter_map(|p| collision_triangle(mesh, p, child.matrix))
            .collect())
    };
    for original in [
        render_at(&original_visual)?,
        collision_at(&original_collision)?,
    ] {
        assert!(ray(0.0, original));
    }
    for modified in [
        render_at(&read(&write_rpf9_resource(&visual)?)?)?,
        collision_at(&read(&write_rpf9_resource(&collision)?)?)?,
    ] {
        assert_eq!(modified.len(), 4);
        assert!(!ray(0.0, modified.iter().copied()));
        assert!(ray(-1.0, modified.iter().copied()));
        assert!(ray(1.0, modified));
    }
    Ok(())
}

#[test]
fn rejects_narrower_gap_crossing_original_triangles() -> Result<()> {
    let opening = Opening::new([-0.4, -0.2, 0.0], [0.4, 0.2, 2.15])?;
    assert!(opening.removes(FACES[2].map(|i| WALL[i])).is_err());
    assert!(!opening.removes(FACES[0].map(|i| WALL[i]))?);
    Ok(())
}

#[test]
fn box_probe_detects_contact_and_miss_in_placed_coordinates() {
    let edges = [[1.0, 1.0, 0.0], [-1.0, 1.0, 0.0], [0.0, 0.0, 2.0]];
    let corner = [3.0, 2.0, 0.0];
    let hit = oriented_box_hit([3.0, 1.0, 0.5], [3.0, 5.0, 0.5], corner, edges);
    assert_eq!(hit, Some(0.25));
    assert_eq!(
        oriented_box_hit([3.0, 1.0, 2.1], [3.0, 5.0, 2.1], corner, edges),
        None
    );
}
