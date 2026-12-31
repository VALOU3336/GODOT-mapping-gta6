//! Textures the way a graphics card takes them. The game already stores them in
//! blocks with their smaller levels: they are passed on untouched, and only what a
//! card cannot take, or a level the game left out, is worked out here.
use rage_formats::texture::{Format, Texture};

type Pixel = [u8; 4];
type Block = [Pixel; 16];

/// Numbers of Godot's `Image.Format`.
const DXT1: u32 = 17;
const DXT3: u32 = 18;
const DXT5: u32 = 19;
const RGTC_R: u32 = 20;
const RGTC_RG: u32 = 21;
const BPTC_RGBA: u32 = 22;

const MAGIC: &[u8; 4] = b"GM6T";
const VERSION: u32 = 1;
pub const HEADER: usize = 32;

/// A picture with every level down to one pixel, largest first.
#[derive(Debug, PartialEq)]
pub struct Picture {
    pub width: u32,
    pub height: u32,
    pub format: u32,
    pub data: Vec<u8>,
}

impl Picture {
    pub fn file(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(HEADER + self.data.len());
        out.extend(MAGIC);
        for value in [VERSION, self.width, self.height, self.format, self.data.len() as u32, 0, 0] {
            out.extend(value.to_le_bytes());
        }
        out.extend(&self.data);
        out
    }
}

fn same_blocks(format: Format) -> Option<u32> {
    Some(match format.0 {
        71 | 72 => DXT1,
        74 | 75 => DXT3,
        77 | 78 => DXT5,
        80 => RGTC_R,
        83 => RGTC_RG,
        98 | 99 => BPTC_RGBA,
        _ => return None,
    })
}

fn block_bytes(format: u32) -> usize {
    if matches!(format, DXT1 | RGTC_R) { 8 } else { 16 }
}

/// Every level of a picture, down to one pixel.
fn levels(width: u32, height: u32) -> impl Iterator<Item = (u32, u32)> {
    (0..=width.max(height).ilog2()).map(move |l| ((width >> l).max(1), (height >> l).max(1)))
}

fn level_bytes((width, height): (u32, u32), format: u32) -> usize {
    width.div_ceil(4) as usize * height.div_ceil(4) as usize * block_bytes(format)
}

/// A texture of the game with all its levels.
pub fn complete(texture: &Texture) -> Option<Picture> {
    let (width, height) = (texture.width.max(1), texture.height.max(1));
    let Some(format) = same_blocks(texture.format).filter(|_| texture.depth == 1) else {
        return Some(encode(width, height, texture.to_rgba()?));
    };
    let mut data = Vec::with_capacity(texture.data.len() + 64);
    let mut last = None;
    for (l, size) in levels(width, height).enumerate() {
        let bytes = level_bytes(size, format);
        let stored = (l < texture.levels as usize).then(|| texture.data.get(data.len()..data.len() + bytes)).flatten();
        if let Some(stored) = stored {
            data.extend_from_slice(stored);
            last = Some((size, bytes));
            continue;
        }
        // The game leaves out the smallest levels of some textures.
        let ((w, h), bytes) = last?;
        let small = Texture { width: w, height: h, levels: 1, data: data[data.len() - bytes..].to_vec(), ..texture.clone() };
        add_smaller(&mut data, small.to_rgba()?, (w, h), format);
        break;
    }
    Some(Picture { width, height, format, data })
}

/// Pixels the card cannot take as they are, in blocks.
fn encode(width: u32, height: u32, rgba: Vec<u8>) -> Picture {
    let opaque = rgba.as_chunks::<4>().0.iter().all(|p| p[3] == 255);
    let format = if opaque { DXT1 } else { DXT5 };
    let mut data = Vec::new();
    blocks_of(&rgba, (width, height), format, &mut data);
    add_smaller(&mut data, rgba, (width, height), format);
    Picture { width, height, format, data }
}

fn add_smaller(data: &mut Vec<u8>, mut rgba: Vec<u8>, mut size: (u32, u32), format: u32) {
    while size != (1, 1) {
        (rgba, size) = halved(&rgba, size);
        blocks_of(&rgba, size, format, data);
    }
}

fn halved(rgba: &[u8], (w, h): (u32, u32)) -> (Vec<u8>, (u32, u32)) {
    let (nw, nh) = ((w / 2).max(1), (h / 2).max(1));
    let mut out = Vec::with_capacity((nw * nh * 4) as usize);
    for (y, x) in (0..nh).flat_map(|y| (0..nw).map(move |x| (y, x))) {
        for c in 0..4 {
            let at = |dx: u32, dy: u32| u32::from(rgba[(((y * 2 + dy).min(h - 1) * w + (x * 2 + dx).min(w - 1)) * 4 + c) as usize]);
            out.push(((at(0, 0) + at(1, 0) + at(0, 1) + at(1, 1) + 2) / 4) as u8);
        }
    }
    (out, (nw, nh))
}

fn blocks_of(rgba: &[u8], (w, h): (u32, u32), format: u32, out: &mut Vec<u8>) {
    let pixels = rgba.as_chunks::<4>().0;
    for (by, bx) in (0..h.div_ceil(4)).flat_map(|y| (0..w.div_ceil(4)).map(move |x| (y, x))) {
        let block: Block = std::array::from_fn(|i| {
            let (x, y) = ((bx * 4 + i as u32 % 4).min(w - 1), (by * 4 + i as u32 / 4).min(h - 1));
            pixels[(y * w + x) as usize]
        });
        match format {
            DXT1 => out.extend(colour_block(&block)),
            DXT3 => {
                out.extend((0..8).map(|i| block[i * 2][3] >> 4 | (block[i * 2 + 1][3] & 0xF0)));
                out.extend(colour_block(&block));
            }
            DXT5 => {
                out.extend(channel_block(&block, 3));
                out.extend(colour_block(&block));
            }
            RGTC_R => out.extend(channel_block(&block, 0)),
            RGTC_RG => {
                out.extend(channel_block(&block, 0));
                out.extend(channel_block(&block, 1));
            }
            _ => out.extend(plain_block(&block)),
        }
    }
}

fn to_565(c: [f32; 3]) -> u16 {
    let bits = |v: f32, max: f32| (v.clamp(0.0, 255.0) / 255.0 * max + 0.5) as u16;
    bits(c[0], 31.0) << 11 | bits(c[1], 63.0) << 5 | bits(c[2], 31.0)
}

fn from_565(v: u16) -> [f32; 3] {
    let wide = |v: u16, max: f32| f32::from(v) / max * 255.0;
    [wide(v >> 11, 31.0), wide(v >> 5 & 63, 63.0), wide(v & 31, 31.0)]
}

/// Two colours on the longest axis of the block's colours, and two between them.
fn colour_block(block: &Block) -> [u8; 8] {
    let colours = block.map(|p| [f32::from(p[0]), f32::from(p[1]), f32::from(p[2])]);
    let mean: [f32; 3] = std::array::from_fn(|c| colours.iter().map(|p| p[c]).sum::<f32>() / 16.0);
    let spread = |a: usize, b: usize| colours.iter().map(|p| (p[a] - mean[a]) * (p[b] - mean[b])).sum::<f32>();
    let widest = (0..3).max_by(|a, b| spread(*a, *a).total_cmp(&spread(*b, *b))).unwrap_or(0);
    let mut axis: [f32; 3] = std::array::from_fn(|c| if c == widest { 1.0 } else { 0.0 });
    for _ in 0..4 {
        let next: [f32; 3] = std::array::from_fn(|c| (0..3).map(|k| spread(c, k) * axis[k]).sum());
        let size = next.iter().fold(0.0f32, |m, v| m.max(v.abs()));
        if size < 1e-3 {
            break;
        }
        axis = next.map(|v| v / size);
    }
    let length: f32 = axis.iter().map(|v| v * v).sum();
    let along = colours.map(|p| (0..3).map(|c| (p[c] - mean[c]) * axis[c]).sum::<f32>() / length);
    let (lo, hi) = along.iter().fold((f32::MAX, f32::MIN), |(lo, hi), v| (lo.min(*v), hi.max(*v)));
    let end = |t: f32| to_565(std::array::from_fn(|c| mean[c] + axis[c] * t));
    // The two in between are only read as such when the first colour is the larger number.
    let (a, b) = (end(hi), end(lo));
    let (a, b) = (a.max(b), a.min(b));
    let (ca, cb) = (from_565(a), from_565(b));
    let mix = |s: f32| -> [f32; 3] { std::array::from_fn(|c| ca[c] + (cb[c] - ca[c]) * s) };
    let palette = [ca, cb, mix(1.0 / 3.0), mix(2.0 / 3.0)];
    let mut picks = 0u32;
    if a != b {
        for (i, p) in colours.iter().enumerate() {
            let far = |q: &[f32; 3]| (0..3).map(|c| (p[c] - q[c]).powi(2)).sum::<f32>();
            let best = (0..4).min_by(|x, y| far(&palette[*x]).total_cmp(&far(&palette[*y]))).unwrap_or(0);
            picks |= (best as u32) << (2 * i);
        }
    }
    let mut out = [0u8; 8];
    out[..2].copy_from_slice(&a.to_le_bytes());
    out[2..4].copy_from_slice(&b.to_le_bytes());
    out[4..].copy_from_slice(&picks.to_le_bytes());
    out
}

/// One channel: its largest and smallest value, and six between them.
fn channel_block(block: &Block, channel: usize) -> [u8; 8] {
    let values = block.map(|p| u32::from(p[channel]));
    let (lo, hi) = values.iter().fold((255, 0), |(lo, hi), v| (lo.min(*v), hi.max(*v)));
    let mut picks = 0u64;
    if hi > lo {
        for (i, v) in values.iter().enumerate() {
            // Steps from the largest value down; the numbers are not in that order.
            let step = ((hi - v) * 7 + (hi - lo) / 2) / (hi - lo);
            let number = match step { 0 => 0, 7 => 1, s => u64::from(s) + 1 };
            picks |= number << (3 * i);
        }
    }
    let mut out = [0u8; 8];
    (out[0], out[1]) = (hi as u8, lo as u8);
    out[2..].copy_from_slice(&picks.to_le_bytes()[..6]);
    out
}

/// A BC7 block of one colour (mode 6, both ends alike): for the levels of a few pixels.
fn plain_block(block: &Block) -> [u8; 16] {
    let mean: [u32; 4] = std::array::from_fn(|c| (block.iter().map(|p| u32::from(p[c])).sum::<u32>() + 8) / 16);
    let odd = u128::from(mean.iter().filter(|v| **v & 1 == 1).count() >= 2);
    let mut bits = 1u128 << 6;
    for (c, value) in mean.iter().enumerate() {
        let high = u128::from(value >> 1);
        bits |= high << (7 + 14 * c) | high << (14 + 14 * c);
    }
    (bits | odd << 63 | odd << 64).to_le_bytes()
}

/// Four terrain layers side by side, each `side / 2` wide and high. Layers alike in
/// size and format keep their blocks and their own smaller levels.
pub fn atlas(layers: [&Texture; 4], side: u32) -> Option<Picture> {
    let half = side / 2;
    let format = same_blocks(layers[0].format);
    let whole = |t: &&Texture| (t.width, t.height, t.depth) == (half, half, 1) && t.levels > half.ilog2() - 2
        && same_blocks(t.format) == format;
    let Some(format) = format.filter(|_| layers.iter().all(whole)) else {
        let picture = openrage_app::render::terrain_atlas("", layers, side)?;
        return Some(encode(side, side, picture.data));
    };
    let block = block_bytes(format);
    let mut data = Vec::new();
    let mut from = 0;
    let mut size = half;
    while size >= 4 {
        let (row, rows) = ((size / 4) as usize * block, (size / 4) as usize);
        for pair in layers.chunks(2) {
            for y in 0..rows {
                for layer in pair {
                    data.extend_from_slice(layer.data.get(from + y * row..from + (y + 1) * row)?);
                }
            }
        }
        from += row * rows;
        size /= 2;
    }
    // Below a block per layer the four share one.
    let bytes = level_bytes((8, 8), format);
    let last = Texture { width: 8, height: 8, levels: 1, data: data[data.len() - bytes..].to_vec(), ..layers[0].clone() };
    add_smaller(&mut data, last.to_rgba()?, (8, 8), format);
    Some(Picture { width: side, height: side, format, data })
}

#[cfg(test)]
mod tests {
    use super::*;
    use rage_formats::texture::Dimension;

    fn texture(format: u32, side: u32, levels: u32, data: Vec<u8>) -> Texture {
        Texture { name: String::new(), width: side, height: side, depth: 1, levels, format: Format(format), dimension: Dimension::Texture2D, usage: 0, data }
    }

    fn picture_bytes(side: u32, format: u32) -> usize {
        levels(side, side).map(|size| level_bytes(size, format)).sum()
    }

    fn decoded(format: u32, blocks: Vec<u8>) -> Vec<u8> {
        texture(format, 4, 1, blocks).to_rgba().unwrap()
    }

    #[test]
    fn blocks_of_the_game_are_not_touched() {
        let stored: Vec<u8> = (0..picture_bytes(16, DXT1)).map(|i| i as u8).collect();
        let found = complete(&texture(71, 16, 5, stored.clone())).unwrap();
        assert_eq!((found.format, found.data), (DXT1, stored));
        let file = Picture { width: 16, height: 8, format: DXT1, data: vec![7; 9] }.file();
        assert_eq!((&file[..4], file.len(), file[8], file[12], file[20]), (&MAGIC[..], HEADER + 9, 16, 8, 9));
    }

    #[test]
    fn levels_the_game_left_out_are_added() {
        for (stored, godot) in [(71, DXT1), (77, DXT5), (80, RGTC_R), (83, RGTC_RG), (98, BPTC_RGBA)] {
            let mut data = Vec::new();
            blocks_of(&[200, 100, 50, 255].repeat(64), (8, 8), godot, &mut data);
            let found = complete(&texture(stored, 8, 1, data)).unwrap();
            assert_eq!(found.data.len(), picture_bytes(8, godot));
            let last = decoded(stored, found.data[found.data.len() - block_bytes(godot)..].to_vec());
            assert!(last[0].abs_diff(200) <= 6, "format {stored} : {:?}", &last[..4]);
        }
    }

    #[test]
    fn pixels_become_blocks_close_to_them() {
        let rgba: Vec<u8> = (0..16u32).flat_map(|i| [(i * 16) as u8, 128, 255 - (i * 16) as u8, if i < 8 { 255 } else { 40 }]).collect();
        let found = encode(4, 4, rgba.clone());
        assert_eq!(found.format, DXT5);
        let back = decoded(77, found.data[..16].to_vec());
        let worst = rgba.iter().zip(&back).map(|(a, b)| a.abs_diff(*b)).max().unwrap();
        assert!(worst <= 48, "écart {worst}");
    }

    #[test]
    fn alike_layers_keep_their_blocks_in_an_atlas() {
        let layer = |v: u8| texture(71, 8, 2, vec![v; 4 * 8 + 8]);
        let [a, b, c, d] = [1, 2, 3, 4].map(layer);
        let found = atlas([&a, &b, &c, &d], 16).unwrap();
        assert_eq!((found.width, found.data.len()), (16, picture_bytes(16, DXT1)));
        assert_eq!([0, 16, 64, 80].map(|at| found.data[at]), [1, 2, 3, 4], "the four quarters");
        assert_eq!([128, 136, 144, 152].map(|at| found.data[at]), [1, 2, 3, 4], "each at half its size");
        let other = texture(28, 8, 1, [9, 9, 9, 255].repeat(64));
        assert_eq!(atlas([&a, &b, &c, &other], 16).unwrap().data.len(), picture_bytes(16, DXT1));
    }
}
