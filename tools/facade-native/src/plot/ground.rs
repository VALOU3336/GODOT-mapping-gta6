//! The ground a plot is cleared down to, and the surface under an original that goes on its own.
//!
//! A plot states one height for its ground, but the land under it slopes. What people stand on where
//! nothing else is lower is ground too, however high it rises over that height: a lawn is no floor.
use std::collections::{BTreeSet, HashMap};
use std::sync::Arc;

use or_io::container::rpf::Rpf9Sections;
use or_io::gta6::headerless::BoundHolder;

use super::archive::{Store, BOUND};
use super::shape::{cross, dot, sub, Solid, Volume, GROUND, P3};
use super::{collision, Point, Result};

/// The side of a square of the index.
const CELL: f64 = 4.0;
/// A face this close to a place in plan still covers it: the edge of a bank is on the bank.
const BESIDE: f64 = 0.05;
/// How upright the normal of a face people stand on is.
const LEVEL: f64 = 0.7;
/// The distance between two places looked at, and the most of them in one plot.
const STEP: f64 = 0.5;
const PLACES: f64 = 90_000.0;
/// Without land under it, the lowest floor this close to the stated height is the ground there.
const FLOOR: f64 = 1.5;
/// Land deeper than this under a plot is under something else.
const DEEP: f64 = 4.0;
/// Nobody falls between two grounds this far apart: what fills the gap is the foot of a wall.
const GAP: f64 = 0.6;
/// How far below what it was the ground may end up.
const LOST: f64 = 0.3;
/// How far around an original the lowest surface is looked for, and how far the land is where none is
/// that near: a large building has no land under it.
const AROUND: f64 = 12.0;
const FAR_LAND: f64 = 100.0;

/// Whether a file or a model is a square of the game's land: `n03_w02_46`, `s04_w04_021_hd`.
pub(super) fn land(name: &str) -> bool {
    let b = name.as_bytes();
    let part = |at: usize, sides: [u8; 2]| {
        b.get(at..at + 4).is_some_and(|p| {
            sides.contains(&p[0]) && p[1].is_ascii_digit() && p[2].is_ascii_digit() && p[3] == b'_'
        })
    };
    let square = |at: usize| part(at, *b"ns") && part(at + 4, *b"ew");
    let rest = name.get(8..).unwrap_or_default();
    // A square, one of its parts, or the coarse models of one or two squares.
    let model = rest.starts_with(|c: char| c.is_ascii_digit())
        || ["slod", "lod"].iter().any(|level| rest.starts_with(level))
        || square(8);
    square(0) && model || name.starts_with("terrain_low_poly")
}

/// The coarse collisions, which only stand in for the others far away.
fn coarse(name: &str) -> bool {
    name.contains("low_poly")
}

/// The faces of `solid` people can stand on.
pub(super) fn tops(solid: &Solid) -> Vec<[P3; 3]> {
    let p = &solid.points;
    let up = |t: &[P3; 3]| {
        let n = cross(sub(t[1], t[0]), sub(t[2], t[0]));
        n[2] > LEVEL * dot(n, n).sqrt()
    };
    let faces: Vec<[P3; 3]> = match p.len() {
        3 => vec![[p[0], p[1], p[2]]],
        8 => (0..3)
            .flat_map(|axis| {
                let (u, v) = (1 << ((axis + 1) % 3), 1 << ((axis + 2) % 3));
                [0, 1 << axis].map(|side| [side, side | u, side | u | v, side | v].map(|k| p[k]))
            })
            .flat_map(|[a, b, c, d]| [[a, b, c], [a, c, d], [a, c, b], [a, d, c]])
            .filter(|t| {
                // Of the two ways round, the one that faces out of the box.
                let middle: P3 = std::array::from_fn(|i| (p[0][i] + p[7][i]) / 2.0);
                let n = cross(sub(t[1], t[0]), sub(t[2], t[0]));
                dot(n, sub(t[0], middle)) > 0.0
            })
            .collect(),
        _ => Vec::new(),
    };
    faces.into_iter().filter(up).collect()
}

/// Near-level faces, found by place.
#[derive(Debug, Default, PartialEq)]
pub(super) struct Ground {
    faces: Vec<[P3; 3]>,
    cells: HashMap<[i64; 2], Vec<u32>>,
}

fn cell(v: f64) -> i64 {
    (v / CELL).floor() as i64
}

impl Ground {
    pub fn new(faces: Vec<[P3; 3]>) -> Self {
        let mut cells = HashMap::<[i64; 2], Vec<u32>>::new();
        for (k, face) in faces.iter().enumerate() {
            let span = |i: usize| {
                let v = face.map(|p| p[i]);
                let low = v.iter().copied().fold(f64::MAX, f64::min) - BESIDE;
                let high = v.iter().copied().fold(f64::MIN, f64::max) + BESIDE;
                cell(low)..=cell(high)
            };
            for x in span(0) {
                for y in span(1) {
                    cells.entry([x, y]).or_default().push(k as u32);
                }
            }
        }
        Self { faces, cells }
    }

    /// Each face that covers the place, with its height there.
    fn at(&self, [x, y]: [f64; 2]) -> impl Iterator<Item = (usize, f64)> + '_ {
        (self.cells.get(&[cell(x), cell(y)]).into_iter().flatten()).filter_map(move |&k| {
            let t = &self.faces[k as usize];
            let n = cross(sub(t[1], t[0]), sub(t[2], t[0]));
            let covers = (0..3).all(|i| {
                let (a, b) = (t[i], t[(i + 1) % 3]);
                let (dx, dy) = (b[0] - a[0], b[1] - a[1]);
                let length = dx.hypot(dy).max(1e-9);
                (dx * (y - a[1]) - dy * (x - a[0])) / length >= -BESIDE
            });
            covers.then(|| {
                let z = t[0][2] - (n[0] * (x - t[0][0]) + n[1] * (y - t[0][1])) / n[2];
                (k as usize, z)
            })
        })
    }

    /// The highest face at the place that is not over `top`.
    pub fn under(&self, place: [f64; 2], top: f64) -> Option<f64> {
        (self.at(place).map(|(_, z)| z))
            .filter(|z| *z <= top)
            .reduce(f64::max)
    }
}

/// What the collisions say of the plots and of a few other places.
#[derive(Default)]
pub(super) struct Survey {
    /// The files whose box reaches one of the plots in plan.
    pub rows: Vec<usize>,
    /// Every place of the plots that has a ground, with its height.
    places: Vec<([f64; 2], f64)>,
    /// The part of the plots each place stands for, in square metres.
    each: f64,
    /// The lowest surface around each original asked about, in the same order.
    pub streets: Vec<Option<f64>>,
}

struct Tops {
    land: bool,
    faces: Vec<[P3; 3]>,
}

/// The faces people can stand on in the bound of a file, those near `plots`.
pub(super) fn supports(body: &Rpf9Sections, name: &str, plots: &[Volume]) -> Vec<[P3; 3]> {
    let reach: Vec<_> = plots.iter().map(Volume::reach).collect();
    supports_in(body, name, &reach)
}

type Reach = [[f64; 2]; 2];

fn meets(lo: [f64; 2], hi: [f64; 2], boxes: &[Reach]) -> bool {
    (boxes.iter()).any(|[from, to]| (0..2).all(|i| lo[i] <= to[i] && hi[i] >= from[i]))
}

fn supports_in(body: &Rpf9Sections, name: &str, reach: &[Reach]) -> Vec<[P3; 3]> {
    let mut faces = Vec::new();
    if coarse(name) {
        return faces;
    }
    if let Ok(bound) = BoundHolder::Bound.read(body) {
        collision::each_shape(&bound, &|p: Point| p.map(f64::from), |solid| {
            faces.extend(tops(solid).into_iter().filter(|t| {
                let low = |i: usize| t[0][i].min(t[1][i]).min(t[2][i]);
                let high = |i: usize| t[0][i].max(t[1][i]).max(t[2][i]);
                meets([low(0), low(1)], [high(0), high(1)], reach)
            }));
        });
    }
    faces
}

/// Reads the collisions of the game around `plots` and `originals`, each a place and the height of
/// what stands there, and gives every plot whose land rises over its stated height that land.
pub(super) fn survey(store: &Store, plots: &mut [Volume], originals: &[P3]) -> Result<Survey> {
    if plots.is_empty() && originals.is_empty() {
        return Ok(Survey::default());
    }
    let around = |far: f64| -> Vec<Reach> {
        let beside = originals.iter().map(|p| {
            let at = |by: f64| [p[0] + by, p[1] + by];
            [at(-far), at(far)]
        });
        plots.iter().map(Volume::reach).chain(beside).collect()
    };
    let (near_by, far_off, in_plots) = (around(AROUND), around(FAR_LAND), plots.len());

    let read = store.each(&store.of_kind(BOUND), |row, body| {
        let Some([lo, hi]) = collision::span(&body.virtual_section) else {
            return Ok(None);
        };
        let flat = |p: Point| [f64::from(p[0]), f64::from(p[1])];
        let name = store.name(store.rows[row].word).unwrap_or_default();
        let land = land(name);
        let reach = if land { &far_off } else { &near_by };
        if !meets(flat(lo), flat(hi), reach) {
            return Ok(None);
        }
        let near = meets(flat(lo), flat(hi), &reach[..in_plots]);
        let faces = supports_in(&body, name, reach);
        Ok(Some((near, Tops { land, faces })))
    })?;
    let mut rows = Vec::new();
    let mut all = Vec::new();
    for (row, found) in read {
        if let Some((near, tops)) = found {
            rows.extend(near.then_some(row));
            all.push(tops);
        }
    }
    let gather = |land: bool| -> Vec<[P3; 3]> {
        (all.iter().filter(|t| t.land == land))
            .flat_map(|t| &t.faces)
            .copied()
            .collect()
    };
    let (land, built) = (Ground::new(gather(true)), Ground::new(gather(false)));
    let mut places = Vec::new();
    let (mut looked, mut area) = (0, 0.0);
    for plot in plots {
        looked += plot.places(STEP, PLACES).len();
        area += plot.area();
        places.extend(relief(plot, &land, &built));
    }
    let streets = originals
        .iter()
        .map(|p| street(*p, &land, &built))
        .collect();
    Ok(Survey {
        rows,
        places,
        each: area / looked.max(1) as f64,
        streets,
    })
}

/// Gives `plot` the land and the lowest floors that rise over its stated height, if any do; every
/// place of it that has a ground, with its height.
fn relief(plot: &mut Volume, land: &Ground, built: &Ground) -> Vec<([f64; 2], f64)> {
    let (low, top) = (plot.zmin - DEEP, plot.zmin + plot.height());
    let mut kept = BTreeSet::new();
    let mut rises = false;
    let mut places = Vec::new();
    let land_at = |place| land.under(place, top).filter(|z| *z >= low);
    let floors_at = |place| -> Vec<(usize, f64)> {
        (built.at(place))
            .filter(|(_, z)| (z - plot.zmin).abs() <= FLOOR)
            .collect()
    };
    let lowest = |floors: &[(usize, f64)]| floors.iter().map(|(_, z)| *z).reduce(f64::min);
    for place in plot.places(STEP, PLACES) {
        let ground = match land_at(place) {
            Some(z) => z,
            None => {
                let floors = floors_at(place);
                let Some(z) = lowest(&floors) else {
                    continue;
                };
                if z > plot.zmin + GROUND {
                    let beside = [[GAP, 0.0], [-GAP, 0.0], [0.0, GAP], [0.0, -GAP]];
                    let lower = beside.iter().any(|by| {
                        let place = [place[0] + by[0], place[1] + by[1]];
                        (land_at(place).or_else(|| lowest(&floors_at(place))))
                            .is_some_and(|other| other < z - GROUND)
                    });
                    if lower {
                        continue;
                    }
                    let level = floors.iter().filter(|(_, other)| other - z <= GROUND);
                    kept.extend(level.map(|(k, _)| *k));
                }
                z
            }
        };
        rises |= ground > plot.zmin + GROUND;
        places.push((place, ground));
    }
    if rises {
        let mut faces: Vec<[P3; 3]> = kept.iter().map(|&k| built.faces[k]).collect();
        faces.extend(&land.faces);
        plot.relief = Some(Arc::new(Ground::new(faces)));
    }
    places
}

/// The lowest surface near an original, the land rather than what is built on it.
fn street([x, y, z]: P3, land: &Ground, built: &Ground) -> Option<f64> {
    let lowest = |ground: &Ground, far: f64| {
        const STEPS: i32 = 24;
        let step = far / f64::from(STEPS);
        (-STEPS..=STEPS)
            .flat_map(|i| (-STEPS..=STEPS).map(move |j| [f64::from(i) * step, f64::from(j) * step]))
            .filter(|[dx, dy]| dx.hypot(*dy) <= far)
            .flat_map(|[dx, dy]| ground.at([x + dx, y + dy]).map(|(_, z)| z))
            .filter(|found| *found <= z)
            .reduce(f64::min)
    };
    (lowest(land, AROUND).or_else(|| lowest(land, FAR_LAND))).or_else(|| lowest(built, AROUND))
}

impl Survey {
    /// How many square metres had a ground in `before` and have none near it in `after`.
    pub fn lost(&self, before: Vec<[P3; 3]>, after: Vec<[P3; 3]>) -> f64 {
        let (before, after) = (Ground::new(before), Ground::new(after));
        let holds = |ground: &Ground, place: [f64; 2], z: f64| {
            (ground.at(place)).any(|(_, found)| found >= z - LOST && found <= z + FLOOR)
        };
        let lost = (self.places.iter())
            .filter(|(place, z)| holds(&before, *place, *z) && !holds(&after, *place, *z))
            .count();
        lost as f64 * self.each
    }
}

#[cfg(test)]
mod tests {
    use super::super::shape::Stance;
    use super::*;

    /// A square of 40 m that climbs along x, 0.1 m a metre, `at` metres over 10 in its middle.
    fn slope(at: f64) -> Vec<[P3; 3]> {
        let p = |x: f64, y: f64| [x, y, 10.0 + at + 0.1 * x];
        let (a, b, c, d) = (
            p(-20.0, -20.0),
            p(20.0, -20.0),
            p(20.0, 20.0),
            p(-20.0, 20.0),
        );
        vec![[a, b, c], [a, c, d]]
    }

    fn floor(z: f64, half: f64) -> Vec<[P3; 3]> {
        let (a, b) = ([-half, -half, z], [half, half, z]);
        vec![[a, [half, -half, z], b], [a, b, [-half, half, z]]]
    }

    fn plot() -> Volume {
        Volume::new("a", [0.0, 0.0, 10.0, 20.0, 30.0, 5.0, 5.0])
    }

    #[test]
    fn the_squares_of_land_are_known_by_their_names() {
        for name in [
            "n03_w02_46",
            "s04_w04_021_hd",
            "s04_w04_slod2",
            "s01_w01_s04_w04_slod4",
            "terrain_low_poly_collisions_64",
        ] {
            assert!(land(name), "{name}");
        }
        for name in [
            "nm_16_0",
            "s04_w04",
            "n05_w12_placement_hd_1",
            "area_codes_low_poly_collisions_4",
            "",
        ] {
            assert!(!land(name), "{name}");
        }
    }

    #[test]
    fn people_stand_on_the_top_of_a_box_only() {
        let corners =
            std::array::from_fn(|k| [0, 1, 2].map(|i| if k >> i & 1 == 0 { 0.0 } else { 2.0 }));
        let found = tops(&Solid::block(corners));
        assert_eq!(found.len(), 2);
        assert!(found.iter().flatten().all(|p| p[2] == 2.0));
        let wall = [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.1, 3.0]];
        assert!(tops(&Solid::triangle(wall)).is_empty());
        let mut down = slope(0.0)[0];
        assert_eq!(tops(&Solid::triangle(down)).len(), 1);
        down.swap(1, 2);
        assert!(tops(&Solid::triangle(down)).is_empty());
    }

    #[test]
    fn land_that_climbs_over_the_stated_height_stays() {
        let mut plot = plot();
        let places = relief(&mut plot, &Ground::new(slope(0.3)), &Ground::default());
        assert_eq!(places.len(), 400);
        let plots = [plot];
        for face in slope(0.3) {
            assert_eq!(Solid::triangle(face).stance(&plots), Stance::Outside);
        }
        // A wall on it goes, and so does a floor over it.
        let wall = [[1.0, 0.0, 10.2], [3.0, 0.0, 10.4], [2.0, 0.0, 12.0]];
        assert_eq!(Solid::triangle(wall).stance(&plots), Stance::Inside);
        for face in floor(11.5, 2.0) {
            assert_eq!(Solid::triangle(face).stance(&plots), Stance::Inside);
        }
    }

    #[test]
    fn a_level_plot_keeps_the_height_it_states() {
        let mut plot = plot();
        let places = relief(
            &mut plot,
            &Ground::new(floor(10.1, 20.0)),
            &Ground::new(floor(10.6, 3.0)),
        );
        assert!(plot.relief.is_none() && places.iter().all(|(_, z)| *z == 10.1));
    }

    #[test]
    fn a_floor_with_nothing_under_it_is_the_ground_there() {
        let mut plot = plot();
        let mut built = floor(10.6, 3.0);
        built.extend(floor(13.0, 3.0));
        relief(&mut plot, &Ground::default(), &Ground::new(built));
        let plots = [plot];
        let stance = |z: f64| Solid::triangle(floor(z, 3.0)[0]).stance(&plots);
        assert_eq!(
            (stance(10.6), stance(13.0)),
            (Stance::Outside, Stance::Inside)
        );
    }

    #[test]
    fn the_foot_of_a_wall_between_two_grounds_goes_with_the_wall() {
        let mut plot = plot();
        let at = |x: f64, half: f64, z: f64| {
            floor(z, 1.0)
                .into_iter()
                .map(move |t| t.map(|[a, b, z]| [x + a * half, b * 9.0, z]))
        };
        let land: Vec<_> = at(-5.2, 5.0, 10.0).chain(at(5.2, 5.0, 10.0)).collect();
        let places = relief(
            &mut plot,
            &Ground::new(land),
            &Ground::new(at(0.0, 0.2, 10.7).collect()),
        );
        assert!(plot.relief.is_none() && places.iter().all(|(_, z)| *z == 10.0));
    }

    #[test]
    fn a_lost_ground_is_counted_and_a_floor_that_goes_is_not() {
        let mut plot = plot();
        let places = relief(&mut plot, &Ground::new(slope(0.0)), &Ground::default());
        let survey = Survey {
            places,
            each: 0.25,
            ..Survey::default()
        };
        let mut before = slope(0.0);
        before.extend(floor(13.0, 3.0));
        assert_eq!(survey.lost(before.clone(), slope(0.0)), 0.0);
        assert_eq!(survey.lost(before.clone(), floor(13.0, 3.0)), 100.0);
        assert_eq!(survey.lost(Vec::new(), Vec::new()), 0.0);
    }

    #[test]
    fn the_street_is_the_lowest_land_near_an_original_and_under_it() {
        let land = Ground::new(slope(0.0));
        let found = street([0.0, 0.0, 60.0], &land, &Ground::new(floor(5.0, 3.0))).unwrap();
        assert!((found - 8.8).abs() < 0.02, "{found}");
        let roof = street(
            [0.0, 0.0, 60.0],
            &Ground::default(),
            &Ground::new(floor(40.0, 3.0)),
        );
        assert_eq!(roof, Some(40.0));
        // From the middle of a wide roof, the land beside the building.
        let away = street([60.0, 0.0, 60.0], &land, &Ground::new(floor(40.0, 70.0))).unwrap();
        assert!((7.9..9.0).contains(&away), "{away}");
        assert_eq!(street([0.0, 0.0, 5.0], &land, &Ground::default()), None);
    }
}
