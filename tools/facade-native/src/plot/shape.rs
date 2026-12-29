//! Oriented volumes and the few convex tests the plot needs. Everything is computed in `f64`:
//! world coordinates run to several kilometres and a wall is a few centimetres thick.
use std::sync::Arc;

use super::ground::Ground;
use super::Point;

pub(super) type P3 = [f64; 3];

/// What stands at most this far above the ground of a plot belongs to the ground.
pub(super) const GROUND: f64 = 0.15;
/// What fills a volume of the mapping has no ground of its own: a floor laid on the street must be
/// seen too, so an occluder in its lowest layer goes with the others.
const FILLED: f64 = -0.05;
/// An object standing on a slope may start this far under the plot's ground.
const SUNK: f64 = 1.0;
/// The same for a small object, which is no ground: a mat, a crate or a pipe laid on it goes.
const LAID: f64 = 0.0;
/// An object wider than this may be a piece of ground.
const WIDE: f64 = 4.0;
/// What this share of a shape is inside, and no part further out than `SPILL`, stands in the plot:
/// a canopy or a roof overhangs the wall it rests on.
const MOST: f64 = 0.9;
const SPILL: f64 = 0.5;
/// A face, a shape or a corner this close to the edge of a plot is still inside it.
const EDGE: f64 = 0.02;
/// How far something must enter a volume to count as passing through it. A neighbour's wall that
/// lies exactly on the edge does not.
const BITE: f64 = 0.01;

pub(super) fn sub(a: P3, b: P3) -> P3 {
    std::array::from_fn(|i| a[i] - b[i])
}

pub(super) fn dot(a: P3, b: P3) -> f64 {
    (0..3).map(|i| a[i] * b[i]).sum()
}

pub(super) fn cross(a: P3, b: P3) -> P3 {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

/// An upright box turned about the vertical.
#[derive(Debug, Clone, PartialEq)]
pub(super) struct Volume {
    pub id: String,
    centre: [f64; 2],
    pub zmin: f64,
    height: f64,
    axis: [f64; 2],
    half: [f64; 2],
    /// How far above `zmin` an occluder must reach to hide something of what stands here.
    hides: f64,
    /// The land in the plot, where it rises over `zmin`.
    pub relief: Option<Arc<Ground>>,
}

/// How a shape or an object stands towards the plots.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum Stance {
    /// Beside them, over them, or part of their ground.
    Outside,
    Inside,
    Crossing,
}

/// A convex shape: its corners, the radius around them, and the directions of its edges and faces.
#[derive(Debug, Clone, PartialEq)]
pub(super) struct Solid {
    pub points: Vec<P3>,
    pub grown: f64,
    edges: Vec<P3>,
    normals: Vec<P3>,
}

impl Solid {
    pub fn triangle(t: [P3; 3]) -> Self {
        let edges = [sub(t[1], t[0]), sub(t[2], t[1]), sub(t[0], t[2])];
        Self {
            points: t.to_vec(),
            grown: 0.0,
            normals: vec![cross(edges[0], edges[1])],
            edges: edges.to_vec(),
        }
    }

    /// `corners` with bit 0, 1 and 2 of the index naming the side along each axis of the box.
    pub fn block(corners: [P3; 8]) -> Self {
        let edges = [1, 2, 4].map(|k| sub(corners[k], corners[0]));
        let normals = [(0, 1), (1, 2), (2, 0)].map(|(a, b)| cross(edges[a], edges[b]));
        Self {
            points: corners.to_vec(),
            grown: 0.0,
            edges: edges.to_vec(),
            normals: normals.to_vec(),
        }
    }

    /// A ball round one point or a tube between two.
    pub fn round(points: Vec<P3>, grown: f64) -> Self {
        let edges = points.windows(2).map(|w| sub(w[1], w[0])).collect();
        Self {
            points,
            grown,
            edges,
            normals: Vec::new(),
        }
    }

    /// Whether the shape has a surface: a triangle on one line hides, shows and stops nothing.
    pub fn is_flat(&self) -> bool {
        self.points.len() == 3 && self.normals.iter().all(|n| dot(*n, *n) < 1e-12)
    }

    /// Points spread evenly over the shape.
    fn spread(&self) -> Vec<P3> {
        const STEPS: usize = 8;
        let mix = |from: P3, by: &[(P3, usize)]| -> P3 {
            std::array::from_fn(|i| {
                from[i]
                    + by.iter()
                        .map(|(e, n)| e[i] * (*n as f64 + 0.5) / STEPS as f64)
                        .sum::<f64>()
            })
        };
        let p = &self.points;
        match p.len() {
            3 => {
                let (u, v) = (sub(p[1], p[0]), sub(p[2], p[0]));
                (0..STEPS)
                    .flat_map(|a| (0..STEPS - a).map(move |b| (a, b)))
                    .map(|(a, b)| {
                        // The middle of each small triangle that points the same way as the whole.
                        let at = |n: usize| (n as f64 + 1.0 / 3.0) / STEPS as f64;
                        std::array::from_fn(|i| p[0][i] + u[i] * at(a) + v[i] * at(b))
                    })
                    .collect()
            }
            8 => {
                let [u, v, w] = [1, 2, 4].map(|k| sub(p[k], p[0]));
                (0..STEPS.pow(3))
                    .map(|k| {
                        mix(
                            p[0],
                            &[
                                (u, k % STEPS),
                                (v, k / STEPS % STEPS),
                                (w, k / STEPS / STEPS),
                            ],
                        )
                    })
                    .collect()
            }
            2 => (0..STEPS)
                .map(|k| mix(p[0], &[(sub(p[1], p[0]), k)]))
                .collect(),
            _ => p.clone(),
        }
    }

    /// How the shape stands towards `plots` taken together, so that two plots side by side are one.
    pub fn stance(&self, plots: &[Volume]) -> Stance {
        self.judged(plots, GROUND).0
    }

    /// The same, `ground` being how high above a plot's ground its ground may reach, with the share
    /// of the shape inside in plan and the share inside and above the ground.
    fn judged(&self, plots: &[Volume], ground: f64) -> (Stance, f64, f64) {
        let mut reached: Vec<&Volume> = plots.iter().filter(|v| v.crossed(self, ground)).collect();
        if reached.is_empty() {
            return (Stance::Outside, 0.0, 0.0);
        }
        let spread = self.spread();
        reached.retain(|v| v.rises(self, &spread, ground));
        if reached.is_empty() {
            return (Stance::Outside, 0.0, 0.0);
        }
        let out = |p: &P3| {
            (reached.iter())
                .map(|v| v.overhang(v.local(*p)))
                .fold(f64::MAX, f64::min)
        };
        let inside: Vec<&P3> = spread.iter().filter(|p| out(p) <= EDGE).collect();
        let above = (inside.iter())
            .filter(|p| reached.iter().any(|v| v.over(***p) > 0.0))
            .count();
        let share = |n: usize| n as f64 / spread.len() as f64;
        let plan = share(inside.len());
        let farthest = self.points.iter().map(out).fold(0.0, f64::max);
        let whole = farthest <= EDGE || (plan >= MOST && farthest <= SPILL);
        let stance = if whole {
            Stance::Inside
        } else {
            Stance::Crossing
        };
        (stance, plan, share(above))
    }
}

/// How the object whose oriented bounds are `object` stands towards the plots, and the share of it
/// that is inside in plan. An object goes with the plot that holds the greater part of it.
pub(super) fn object_stance(object: &Bounds, plots: &[Volume]) -> (Stance, f64) {
    let (stance, plan, slab) = object_judged(object, plots);
    match stance {
        Stance::Outside => (stance, plan),
        _ if plan >= 0.5 && !slab => (Stance::Inside, plan),
        _ => (Stance::Crossing, plan),
    }
}

/// How an object stands, the share of it inside in plan, and whether it is a wide slab that is
/// mostly under the ground: that is the ground itself, and only what rises from it is cut.
fn object_judged(object: &Bounds, plots: &[Volume]) -> (Stance, f64, bool) {
    let wide = (0..2)
        .map(|i| object.span(i)[1] - object.span(i)[0])
        .fold(0.0, f64::max)
        > WIDE;
    let solid = Solid::block(object.corners());
    let (stance, plan, above) = solid.judged(plots, if wide { GROUND } else { LAID });
    (stance, plan, wide && above < 0.5 * plan)
}

/// Whether an object stands in one of `plots` by its foot, however far its crown reaches: a tree
/// whose trunk is in a plot goes with it. `origin` is where the model is placed.
pub(super) fn stands(object: &Bounds, origin: P3, plots: &[Volume]) -> bool {
    if object_judged(object, plots).2 {
        return false;
    }
    // An origin at the end of a long model says nothing of where its body stands.
    let central = object.half[..2].iter().all(|half| {
        let length = dot(*half, *half);
        length < 1e-12 || (dot(sub(origin, object.centre), *half) / length).abs() <= 0.5
    });
    let [x, y, _] = object.centre;
    let foot = match central {
        true => origin,
        false => [x, y, object.span(2)[0]],
    };
    (plots.iter()).any(|v| {
        let p = v.local(foot);
        (0..2).all(|i| p[i].abs() <= v.half[i]) && p[2] >= -SUNK && p[2] <= v.height
    })
}

impl Volume {
    /// `values` as a plan row states them: centre x and y, zmin, zmax, heading in degrees, half sizes.
    pub fn new(id: &str, values: [f64; 7]) -> Self {
        let [x, y, zmin, zmax, heading, half_x, half_y] = values;
        let (sin, cos) = heading.to_radians().sin_cos();
        Self {
            id: id.to_owned(),
            centre: [x, y],
            zmin,
            height: zmax - zmin,
            axis: [cos, sin],
            half: [half_x, half_y],
            hides: GROUND,
            relief: None,
        }
    }

    /// The volume as one a prop of the mapping fills, from its very bottom.
    pub fn filled(self) -> Self {
        Self {
            hides: FILLED,
            ..self
        }
    }

    pub fn height(&self) -> f64 {
        self.height
    }

    pub fn area(&self) -> f64 {
        4.0 * self.half[0] * self.half[1]
    }

    /// Places spread evenly over the volume in plan, `step` apart or more so that they are at most
    /// `most`.
    pub fn places(&self, step: f64, most: f64) -> Vec<[f64; 2]> {
        let step = step.max((4.0 * self.half[0] * self.half[1] / most).sqrt());
        let count = self
            .half
            .map(|half| (2.0 * half / step).ceil().max(1.0) as usize);
        let [cos, sin] = self.axis;
        (0..count[0] * count[1])
            .map(|k| {
                let at = [k % count[0], k / count[0]];
                let [x, y]: [f64; 2] = std::array::from_fn(|i| {
                    ((at[i] as f64 + 0.5) / count[i] as f64 * 2.0 - 1.0) * self.half[i]
                });
                [
                    self.centre[0] + x * cos - y * sin,
                    self.centre[1] + x * sin + y * cos,
                ]
            })
            .collect()
    }

    /// How far above the ground under it a world point is.
    fn over(&self, p: P3) -> f64 {
        let land = (self.relief.as_ref())
            .and_then(|land| land.under([p[0], p[1]], self.zmin + self.height));
        p[2] - land.map_or(self.zmin, |z| z.max(self.zmin))
    }

    /// Whether `solid`, which crosses the volume, is more than the land that rises in it.
    fn rises(&self, solid: &Solid, spread: &[P3], ground: f64) -> bool {
        if self.relief.is_none() {
            return true;
        }
        let mut within = (spread.iter().chain(&solid.points))
            .filter(|p| {
                let p = self.local(**p);
                (0..2).all(|i| p[i].abs() <= self.half[i]) && p[2] <= self.height
            })
            .peekable();
        within.peek().is_none() || within.any(|p| self.over(*p) + solid.grown > ground)
    }

    /// The volume with its sides and its top moved out; its ground stays.
    pub fn grown(&self, by: f64) -> Self {
        Self {
            height: self.height + by,
            half: self.half.map(|half| half + by),
            ..self.clone()
        }
    }

    /// A world point in the volume's own axes, its height counted from `zmin`.
    pub fn local(&self, p: P3) -> P3 {
        let (x, y) = (p[0] - self.centre[0], p[1] - self.centre[1]);
        let [cos, sin] = self.axis;
        [x * cos + y * sin, y * cos - x * sin, p[2] - self.zmin]
    }

    /// The box parallel to the world's axes that holds the volume in plan.
    pub fn reach(&self) -> [[f64; 2]; 2] {
        let [cos, sin] = self.axis.map(f64::abs);
        let x = self.half[0] * cos + self.half[1] * sin;
        let y = self.half[0] * sin + self.half[1] * cos;
        [
            [self.centre[0] - x, self.centre[1] - y],
            [self.centre[0] + x, self.centre[1] + y],
        ]
    }

    /// How far from the volume a point of the plan is.
    pub fn distance(&self, [x, y]: [f64; 2]) -> f64 {
        self.overhang(self.local([x, y, self.zmin]))
    }

    /// How far beside the volume a point in local axes is, or over it.
    fn overhang(&self, p: P3) -> f64 {
        let beside = (0..2)
            .map(|i| p[i].abs() - self.half[i])
            .fold(0.0, f64::max);
        match p[2] <= self.height + SPILL {
            true => beside,
            false => beside.max(p[2] - self.height),
        }
    }

    /// Whether `solid` passes through the volume more than `ground` above its ground.
    pub fn crossed(&self, solid: &Solid, ground: f64) -> bool {
        let lo = [-self.half[0] + BITE, -self.half[1] + BITE, ground];
        let hi = [self.half[0] - BITE, self.half[1] - BITE, self.height];
        if (0..3).any(|i| lo[i] >= hi[i]) {
            return false;
        }
        let units: [P3; 3] = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
        let mid: P3 = std::array::from_fn(|i| (lo[i] + hi[i]) / 2.0);
        let half: P3 = std::array::from_fn(|i| (hi[i] - lo[i]) / 2.0);
        let points: Vec<P3> = solid
            .points
            .iter()
            .map(|p| sub(self.local(*p), mid))
            .collect();
        // The directions of the shape are those of the world.
        let turn = |v: &P3| sub(self.local(*v), self.local([0.0; 3]));
        let parted = |axis: P3| {
            let length = dot(axis, axis).sqrt();
            if length < 1e-9 {
                return false;
            }
            let reach = (0..3).map(|i| half[i] * axis[i].abs()).sum::<f64>() + solid.grown * length;
            let (mut low, mut high) = (f64::MAX, f64::MIN);
            for p in &points {
                let d = dot(*p, axis);
                low = low.min(d);
                high = high.max(d);
            }
            low >= reach || high <= -reach
        };
        !(units.iter().any(|a| parted(*a))
            || solid.normals.iter().any(|n| parted(turn(n)))
            || solid
                .edges
                .iter()
                .map(turn)
                .any(|e| units.iter().any(|u| parted(cross(e, *u)))))
    }

    /// Whether an occluder of this shape hides something of what stands in the volume.
    pub fn hidden_by(&self, solid: &Solid) -> bool {
        !solid.is_flat() && self.crossed(solid, self.hides)
    }
}

/// A model's box placed in the world: its centre and three half edges.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(super) struct Bounds {
    pub centre: P3,
    pub half: [P3; 3],
}

/// The three axes of a placed model, scale included, then its origin.
pub(super) type Pose = [P3; 4];

pub(super) fn placed(pose: &Pose, p: Point) -> P3 {
    std::array::from_fn(|i| pose[3][i] + (0..3).map(|a| f64::from(p[a]) * pose[a][i]).sum::<f64>())
}

/// The pose a quaternion (x, y, z, w), a scale and a position give.
pub(super) fn turned(rotation: [f32; 4], scale: [f32; 3], position: Point) -> Pose {
    let [x, y, z, w] = rotation.map(f64::from);
    let axes: [P3; 3] = [
        [
            1.0 - 2.0 * (y * y + z * z),
            2.0 * (x * y + z * w),
            2.0 * (x * z - y * w),
        ],
        [
            2.0 * (x * y - z * w),
            1.0 - 2.0 * (x * x + z * z),
            2.0 * (y * z + x * w),
        ],
        [
            2.0 * (x * z + y * w),
            2.0 * (y * z - x * w),
            1.0 - 2.0 * (x * x + y * y),
        ],
    ];
    std::array::from_fn(|k| match k {
        3 => position.map(f64::from),
        _ => axes[k].map(|v| v * f64::from(scale[k])),
    })
}

impl Bounds {
    pub fn new(pose: &Pose, lo: Point, hi: Point) -> Self {
        let mid = std::array::from_fn(|i| (lo[i] + hi[i]) / 2.0);
        Self {
            centre: placed(pose, mid),
            half: std::array::from_fn(|a| {
                pose[a].map(|v| v * (f64::from(hi[a]) - f64::from(lo[a])) / 2.0)
            }),
        }
    }

    /// The point at `at`, from -1 to 1 along each half edge.
    pub fn point(&self, at: P3) -> P3 {
        std::array::from_fn(|i| {
            self.centre[i] + (0..3).map(|a| at[a] * self.half[a][i]).sum::<f64>()
        })
    }

    pub fn corners(&self) -> [P3; 8] {
        std::array::from_fn(|k| {
            self.point([0, 1, 2].map(|a| if k >> a & 1 == 0 { -1.0 } else { 1.0 }))
        })
    }

    pub fn span(&self, axis: usize) -> [f64; 2] {
        let reach: f64 = self.half.iter().map(|h| h[axis].abs()).sum();
        [self.centre[axis] - reach, self.centre[axis] + reach]
    }

    /// Whether `p` lies in the box grown by `margin` metres on every side.
    pub fn holds(&self, p: P3, margin: f64) -> bool {
        let d = sub(p, self.centre);
        self.half.iter().enumerate().all(|(a, h)| {
            let length = dot(*h, *h).sqrt();
            // A box flat along one axis still has a direction there: the normal of the two others.
            let axis = match length > 1e-6 {
                true => h.map(|v| v / length),
                false => {
                    let n = cross(self.half[(a + 1) % 3], self.half[(a + 2) % 3]);
                    let l = dot(n, n).sqrt().max(1e-12);
                    n.map(|v| v / l)
                }
            };
            dot(d, axis).abs() <= length + margin
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plot(heading: f64) -> Volume {
        Volume::new("a", [100.0, 50.0, 10.0, 20.0, heading, 5.0, 2.0])
    }

    fn cube(centre: P3, half: P3) -> Bounds {
        Bounds {
            centre,
            half: [
                [half[0], 0.0, 0.0],
                [0.0, half[1], 0.0],
                [0.0, 0.0, half[2]],
            ],
        }
    }

    #[test]
    fn the_heading_turns_the_local_x_axis_counter_clockwise() {
        let v = plot(90.0);
        let p = v.local([100.0, 54.0, 11.0]);
        assert!((p[0] - 4.0).abs() < 1e-9 && p[1].abs() < 1e-9 && (p[2] - 1.0).abs() < 1e-9);
        let [lo, hi] = v.reach();
        assert!((hi[0] - 102.0).abs() < 1e-9 && (lo[1] - 45.0).abs() < 1e-9);
    }

    #[test]
    fn an_occluder_just_past_the_edge_is_met_once_the_plot_is_grown() {
        let wall =
            |x: f64, z: f64| Solid::triangle([[x, 49.0, z], [x, 51.0, z], [x, 50.0, z + 2.0]]);
        let (v, wide) = (plot(0.0), plot(0.0).grown(0.5));
        assert!(!v.hidden_by(&wall(105.3, 12.0)) && wide.hidden_by(&wall(105.3, 12.0)));
        assert!(!wide.hidden_by(&wall(105.6, 12.0)) && !wide.hidden_by(&wall(105.3, 7.0)));
        assert!(!v.hidden_by(&wall(100.0, 20.2)) && wide.hidden_by(&wall(100.0, 20.2)));
    }

    /// A triangle given in the axes of the plot of heading 0.
    fn crossed(t: [P3; 3]) -> bool {
        plot(0.0).hidden_by(&Solid::triangle(
            t.map(|p| [p[0] + 100.0, p[1] + 50.0, p[2] + 10.0]),
        ))
    }

    #[test]
    fn a_large_triangle_beside_the_volume_does_not_cross_it_though_its_box_does() {
        // Its box covers a corner of the volume, its surface passes diagonally beside it.
        assert!(!crossed([
            [-20.0, 9.0, 1.0],
            [9.0, -20.0, 1.0],
            [-20.0, -20.0, 9.0]
        ]));
        assert!(crossed([
            [-20.0, 20.0, 1.0],
            [20.0, -20.0, 1.0],
            [-20.0, -20.0, 9.0]
        ]));
        // On one line, it hides nothing.
        assert!(!crossed([
            [-9.0, 0.0, 5.0],
            [9.0, 0.0, 5.0],
            [0.0, 0.0, 5.0]
        ]));
        // Level, under the slack above the ground, then above it.
        let level = |z| [[-9.0, -9.0, z], [9.0, -9.0, z], [0.0, 9.0, z]];
        assert!(!crossed(level(0.1)) && crossed(level(0.3)));
        // A wall lying exactly on the edge belongs to the neighbour.
        assert!(!crossed([
            [5.0, -2.0, 0.0],
            [5.0, 2.0, 0.0],
            [5.0, 0.0, 8.0]
        ]));
    }

    #[test]
    fn a_thin_floor_of_the_mapping_is_freed_of_what_passes_through_it() {
        let row = [100.0, 50.0, 10.0, 10.1, 0.0, 5.0, 2.0];
        let wall = Solid::triangle([[99.0, 50.0, 8.0], [101.0, 50.0, 8.0], [100.0, 50.0, 12.0]]);
        assert!(!Volume::new("a", row).hidden_by(&wall));
        assert!(Volume::new("a", row).filled().hidden_by(&wall));
        let under = Solid::triangle([[99.0, 49.0, 9.9], [101.0, 49.0, 9.9], [100.0, 51.0, 9.9]]);
        assert!(!Volume::new("a", row).filled().hidden_by(&under));
    }

    #[test]
    fn an_object_stands_where_its_foot_is() {
        let v = [plot(0.0)];
        // A tree of 24 m round a trunk in the plot, then with the trunk beside it.
        let tree = |x: f64| cube([x + 2.0, 50.0, 17.5], [12.0, 12.0, 8.0]);
        assert!(stands(&tree(100.0), [100.0, 50.0, 9.8], &v));
        assert!(!stands(&tree(106.0), [106.0, 50.0, 9.8], &v));
        // A fence placed by its end goes with its middle; a lamp over the plot is not in it.
        let fence = cube([108.0, 50.0, 11.0], [4.0, 0.1, 1.0]);
        assert!(!stands(&fence, [104.1, 50.0, 10.0], &v));
        assert!(stands(
            &cube([104.0, 50.0, 11.0], [4.0, 0.1, 1.0]),
            [108.0, 50.0, 10.0],
            &v
        ));
        assert!(!stands(
            &cube([100.0, 50.0, 23.0], [1.0; 3]),
            [100.0, 50.0, 22.0],
            &v
        ));
        // A paving slab wider than the plot is its ground, though it is placed in it.
        assert!(!stands(
            &cube([100.0, 50.0, 9.5], [9.0, 9.0, 0.7]),
            [100.0, 50.0, 10.0],
            &v
        ));
    }

    #[test]
    fn a_turned_box_is_told_apart_from_its_axis_aligned_box() {
        let hidden = |x: f64| {
            let b = Bounds {
                centre: [100.0 + x, 50.0, 13.0],
                half: [[3.0, 3.0, 0.0], [-0.1, 0.1, 0.0], [0.0, 0.0, 1.0]],
            };
            plot(0.0).hidden_by(&Solid::block(b.corners()))
        };
        assert!(hidden(5.0) && !hidden(7.3));
    }

    #[test]
    fn a_turned_plot_turns_the_shapes_with_it() {
        let v = plot(45.0);
        // Along the plot's long side, half a metre from its edge, inside then outside.
        let wall = |away: f64| {
            let (s, c) = 45f64.to_radians().sin_cos();
            let at =
                |along: f64, z: f64| [100.0 + along * c - away * s, 50.0 + along * s + away * c, z];
            Solid::triangle([at(-4.0, 10.0), at(4.0, 10.0), at(0.0, 14.0)])
        };
        assert_eq!(wall(1.5).stance(std::slice::from_ref(&v)), Stance::Inside);
        assert_eq!(wall(2.5).stance(&[v]), Stance::Outside);
    }

    #[test]
    fn objects_are_inside_crossing_or_part_of_the_ground() {
        let v = [plot(0.0)];
        let at = |x: f64, z: f64, half: P3| {
            object_stance(&cube([100.0 + x, 50.0, 10.0 + z], half), &v).0
        };
        assert_eq!(at(0.0, 1.0, [1.0, 1.0, 1.0]), Stance::Inside);
        assert_eq!(at(4.6, 1.0, [1.0, 1.0, 1.0]), Stance::Inside);
        assert_eq!(at(5.6, 1.0, [1.0, 1.0, 1.0]), Stance::Crossing);
        assert_eq!(at(6.5, 1.0, [1.0, 1.0, 1.0]), Stance::Outside);
        // A mat on the ground, one under it, a slab whose kerb rises above it, a bridge over the plot.
        assert_eq!(at(0.0, 0.0, [1.0, 1.0, 0.1]), Stance::Inside);
        assert_eq!(at(0.0, -0.1, [1.0, 1.0, 0.1]), Stance::Outside);
        assert_eq!(at(0.0, -0.7, [4.0, 1.5, 1.0]), Stance::Crossing);
        assert_eq!(at(0.0, -0.9, [4.0, 1.5, 1.0]), Stance::Outside);
        assert_eq!(at(0.0, 12.0, [1.0, 1.0, 1.0]), Stance::Outside);
    }

    #[test]
    fn a_canopy_that_barely_overhangs_the_edge_stands_in_the_plot() {
        let slab = |lo: f64, hi: f64| {
            let b = Bounds {
                centre: [100.0 + (lo + hi) / 2.0, 50.0, 13.0],
                half: [
                    [(hi - lo) / 2.0, 0.0, 0.0],
                    [0.0, 1.0, 0.0],
                    [0.0, 0.0, 0.1],
                ],
            };
            Solid::block(b.corners()).stance(&[plot(0.0)])
        };
        assert_eq!(slab(-5.3, 5.0), Stance::Inside);
        assert_eq!(slab(-5.6, 5.0), Stance::Crossing);
        // As far out, but the edge runs through its middle.
        assert_eq!(slab(-5.3, -4.8), Stance::Crossing);
    }

    #[test]
    fn two_plots_side_by_side_are_one() {
        let half = |x: f64| Volume::new("a", [x, 50.0, 10.0, 20.0, 0.0, 2.5, 2.0]);
        let wall = Solid::triangle([[96.0, 50.0, 10.0], [104.0, 50.0, 10.0], [100.0, 50.0, 14.0]]);
        assert_eq!(wall.stance(&[half(97.5)]), Stance::Crossing);
        assert_eq!(wall.stance(&[half(97.5), half(102.5)]), Stance::Inside);
    }

    #[test]
    fn a_quaternion_and_a_scale_place_a_model() {
        let s = std::f32::consts::FRAC_1_SQRT_2;
        let pose = turned([0.0, 0.0, s, s], [2.0, 2.0, 3.0], [10.0, 0.0, 0.0]);
        let p = placed(&pose, [1.0, 0.0, 1.0]);
        assert!((p[0] - 10.0).abs() < 1e-6 && (p[1] - 2.0).abs() < 1e-6);
        assert!((p[2] - 3.0).abs() < 1e-6);
        let b = Bounds::new(&pose, [0.0; 3], [1.0, 1.0, 0.0]);
        assert!(b.holds([9.0, 1.0, 0.05], 0.1) && !b.holds([9.0, 1.0, 0.2], 0.1));
    }
}
