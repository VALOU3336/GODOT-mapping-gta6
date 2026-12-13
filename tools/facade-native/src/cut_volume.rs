use super::*;

#[derive(Clone, Copy)]
struct Frame {
    origin: Point,
    axes: [Point; 3],
}

/// Rectangular opening in model space. The oriented frame follows the wall picked
/// in the editor. Its third axis is vertical and its second axis is the depth.
#[derive(Clone, Copy)]
pub(super) struct CutVolume {
    pub bounds: Opening,
    pub depth: usize,
    frame: Option<Frame>,
}

impl CutVolume {
    pub fn aligned(bounds: Opening, depth: usize) -> Self {
        Self {
            bounds,
            depth,
            frame: None,
        }
    }

    pub fn oriented(origin: Point, width: [f32; 2], depth: [f32; 2], half: Point) -> Result<Self> {
        let unit = |[x, y]: [f32; 2]| -> Result<Point> {
            let len = x.hypot(y);
            if (len - 1.0).abs() > 0.001 {
                return Err("Axes du volume oblique invalides".into());
            }
            Ok([x / len, y / len, 0.0])
        };
        let width = unit(width)?;
        let requested_depth = unit(depth)?;
        if dot(width, requested_depth).abs() > 0.001 {
            return Err("Les axes de l’ouverture doivent être perpendiculaires".into());
        }
        let side = [-width[1], width[0], 0.0];
        let sign = dot(side, requested_depth).signum();
        let depth_axis = side.map(|v| v * sign);
        Ok(Self {
            bounds: Opening::new(half.map(|v| -v), half)?,
            depth: 1,
            frame: Some(Frame {
                origin,
                axes: [width, depth_axis, [0.0, 0.0, 1.0]],
            }),
        })
    }

    pub fn is_oriented(self) -> bool {
        self.frame.is_some()
    }

    pub fn depth_length(self) -> f32 {
        self.bounds.high[self.depth] - self.bounds.low[self.depth]
    }

    pub fn local(self, point: Point) -> Point {
        self.frame.map_or(point, |frame| {
            let offset = sub(point, frame.origin);
            frame.axes.map(|axis| dot(axis, offset))
        })
    }

    pub fn model(self, point: Point) -> Point {
        self.frame.map_or(point, |frame| {
            std::array::from_fn(|i| {
                frame.origin[i] + (0..3).map(|a| frame.axes[a][i] * point[a]).sum::<f32>()
            })
        })
    }

    pub fn centre(self) -> Point {
        self.model(std::array::from_fn(|i| {
            (self.bounds.low[i] + self.bounds.high[i]) * 0.5
        }))
    }

    pub fn contains_placed(self, pose: [[f32; 4]; 4], point: Point, tolerance: f32) -> bool {
        let centre = placed(pose, self.centre());
        let offset = sub(point, centre);
        (0..3).all(|axis| {
            let mut local = [0.0; 3];
            local[axis] = 1.0;
            let basis = sub(
                placed(pose, self.model(local)),
                placed(pose, self.model([0.0; 3])),
            );
            let length = dot(basis, basis).sqrt();
            let half = (self.bounds.high[axis] - self.bounds.low[axis]) * 0.5;
            length > 0.0 && dot(offset, basis).abs() <= length * (length * half + tolerance)
        })
    }

    pub fn ray(self, width_fraction: f32, height_fraction: f32, padding: f32) -> (Point, Point) {
        let width = 1 - self.depth;
        let mut start = [0.0; 3];
        start[self.depth] = self.bounds.low[self.depth] - padding;
        start[width] = self.bounds.low[width]
            + width_fraction * (self.bounds.high[width] - self.bounds.low[width]);
        start[2] =
            self.bounds.low[2] + height_fraction * (self.bounds.high[2] - self.bounds.low[2]);
        let mut end = start;
        end[self.depth] = self.bounds.high[self.depth] + padding;
        (self.model(start), self.model(end))
    }

    pub fn corners(self) -> [Point; 8] {
        std::array::from_fn(|mask| {
            self.model(std::array::from_fn(|axis| {
                if mask & (1 << axis) == 0 {
                    self.bounds.low[axis]
                } else {
                    self.bounds.high[axis]
                }
            }))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upright_cut_preserves_the_requested_size_in_a_rotated_model_frame() -> Result<()> {
        // A reflected horizontal frame also occurs when converting editor coordinates.
        let cut = CutVolume::oriented(
            [17.0, -3.0, 4.0],
            [-0.8, 0.6],
            [0.6, 0.8],
            [0.55, 0.5, 1.075],
        )?;
        let (start, end) = cut.ray(0.25, 0.75, 0.2);
        for (point, expected) in [
            (start, [-0.275, -0.7, 0.5375]),
            (end, [-0.275, 0.7, 0.5375]),
        ] {
            let actual = cut.local(point);
            assert!(actual
                .into_iter()
                .zip(expected)
                .all(|(a, b)| (a - b).abs() < 1e-5));
        }
        Ok(())
    }
}
