//! A bounded list of replacement ranges for one immutable RPF9 archive.
use std::io::{self, Read, Seek, SeekFrom, Write};

pub const MAGIC: &[u8; 8] = b"RPF9OVL1";
pub const MAX_BYTES: usize = 16 << 20;
pub const MAX_BLOCKS: usize = 128;
const HEADER: usize = 20;
const RECORD: usize = 44;

pub struct Overlay {
    archive_len: u64,
    blocks: Vec<Block>,
}

struct Block {
    offset: u64,
    original_hash: [u8; 32],
    data: Box<[u8]>,
}

impl Block {
    fn end(&self) -> u64 {
        self.offset + self.data.len() as u64
    }
}

fn invalid(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

impl Overlay {
    pub fn decode(bytes: &[u8]) -> io::Result<Self> {
        if !(HEADER + 32..=MAX_BYTES).contains(&bytes.len()) || !bytes.starts_with(MAGIC) {
            return Err(invalid("Invalid compact RPF9 addon header or size"));
        }
        let (body, digest) = bytes.split_at(bytes.len() - 32);
        if blake3::hash(body).as_bytes() != digest {
            return Err(invalid("Compact RPF9 addon checksum mismatch"));
        }
        let archive_len = u64::from_le_bytes(body[8..16].try_into().unwrap());
        let count = u32::from_le_bytes(body[16..20].try_into().unwrap()) as usize;
        if !(1..=MAX_BLOCKS).contains(&count) {
            return Err(invalid("Invalid compact RPF9 block count"));
        }

        let mut rest = &body[HEADER..];
        let mut previous_end = 16;
        let mut blocks = Vec::with_capacity(count);
        for _ in 0..count {
            let (record, data) = rest.split_at_checked(RECORD).ok_or_else(|| invalid("Truncated RPF9 addon record"))?;
            let offset = u64::from_le_bytes(record[..8].try_into().unwrap());
            let len = u32::from_le_bytes(record[8..12].try_into().unwrap()) as usize;
            let end = offset.checked_add(len as u64).ok_or_else(|| invalid("RPF9 addon range overflow"))?;
            if len == 0 || offset < previous_end || end > archive_len {
                return Err(invalid("Unordered or out-of-archive RPF9 addon range"));
            }
            let (replacement, remainder) = data.split_at_checked(len).ok_or_else(|| invalid("Truncated RPF9 addon block"))?;
            blocks.push(Block { offset, original_hash: record[12..].try_into().unwrap(), data: replacement.into() });
            previous_end = end;
            rest = remainder;
        }
        if !rest.is_empty() {
            return Err(invalid("Trailing bytes in compact RPF9 addon"));
        }
        Ok(Self { archive_len, blocks })
    }

    pub fn verify_source(&self, source: &mut (impl Read + Seek)) -> io::Result<()> {
        if source.seek(SeekFrom::End(0))? != self.archive_len {
            return Err(invalid("Source RPF9 archive size differs from the addon"));
        }
        let mut magic = [0; 4];
        source.seek(SeekFrom::Start(0))?;
        source.read_exact(&mut magic)?;
        if &magic != b"9FPR" {
            return Err(invalid("Addon source is not an RPF9 archive"));
        }
        let mut buffer = Vec::new();
        for block in &self.blocks {
            buffer.resize(block.data.len(), 0);
            source.seek(SeekFrom::Start(block.offset))?;
            source.read_exact(&mut buffer)?;
            if blake3::hash(&buffer).as_bytes() != &block.original_hash {
                return Err(invalid("Original RPF9 block differs from the addon source"));
            }
        }
        source.seek(SeekFrom::Start(0))?;
        Ok(())
    }

    pub fn count(&self) -> usize { self.blocks.len() }

    pub fn merge(mut self, other: Self) -> io::Result<Self> {
        if self.archive_len != other.archive_len {
            return Err(invalid("Les paquets ciblent des archives de tailles différentes"));
        }
        self.blocks.extend(other.blocks);
        self.blocks.sort_unstable_by_key(|block| block.offset);
        if self.blocks.windows(2).any(|pair| pair[0].end() > pair[1].offset) {
            return Err(invalid("Les ressources de façade et de props modifient des blocs qui se chevauchent"));
        }
        let size = HEADER + 32 + self.blocks.iter().map(|block| RECORD + block.data.len()).sum::<usize>();
        if self.blocks.len() > MAX_BLOCKS || size > MAX_BYTES {
            return Err(invalid("Le paquet combiné dépasse les limites du format compact"));
        }
        Ok(self)
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut bytes = MAGIC.to_vec();
        bytes.extend_from_slice(&self.archive_len.to_le_bytes());
        bytes.extend_from_slice(&(self.blocks.len() as u32).to_le_bytes());
        for block in &self.blocks {
            bytes.extend_from_slice(&block.offset.to_le_bytes());
            bytes.extend_from_slice(&(block.data.len() as u32).to_le_bytes());
            bytes.extend_from_slice(&block.original_hash);
            bytes.extend_from_slice(&block.data);
        }
        bytes.extend_from_slice(blake3::hash(&bytes).as_bytes());
        bytes
    }

    pub fn verify_applied(&self, archive: &mut (impl Read + Seek)) -> io::Result<()> {
        if archive.seek(SeekFrom::End(0))? != self.archive_len {
            return Err(invalid("Patched RPF9 archive size differs from the addon"));
        }
        let mut bytes = Vec::new();
        for block in &self.blocks {
            archive.seek(SeekFrom::Start(block.offset))?;
            bytes.resize(block.data.len(), 0);
            archive.read_exact(&mut bytes)?;
            if bytes.as_slice() != block.data.as_ref() {
                return Err(invalid("Patched RPF9 block differs from the addon"));
            }
        }
        Ok(())
    }

    /// Also used to restore a verified local copy if a refresh fails.
    pub fn write_blocks(&self, archive: &mut (impl Write + Seek)) -> io::Result<()> {
        for block in &self.blocks {
            archive.seek(SeekFrom::Start(block.offset))?;
            archive.write_all(&block.data)?;
        }
        Ok(())
    }

    pub fn same_ranges(&self, other: &Self) -> bool {
        self.archive_len == other.archive_len && self.blocks.len() == other.blocks.len()
            && self.blocks.iter().zip(&other.blocks).all(|(left, right)| {
                left.offset == right.offset && left.end() == right.end()
                    && left.original_hash == right.original_hash
            })
    }

    fn overlaps(&self, offset: u64, len: usize) -> impl Iterator<Item = &Block> {
        let first = self.blocks.partition_point(|block| block.end() <= offset);
        let end = offset.saturating_add(len as u64);
        self.blocks[first..].iter().take_while(move |block| len != 0 && block.offset < end)
    }

    pub fn intersects(&self, offset: u64, len: usize) -> bool {
        self.overlaps(offset, len).next().is_some()
    }

    pub fn apply(&self, offset: u64, output: &mut [u8]) -> usize {
        let end = offset.saturating_add(output.len() as u64);
        let mut changed = 0;
        for block in self.overlaps(offset, output.len()) {
            let first = offset.max(block.offset);
            let last = end.min(block.end());
            let from = (first - block.offset) as usize;
            let to = (first - offset) as usize;
            let len = (last - first) as usize;
            output[to..to + len].copy_from_slice(&block.data[from..from + len]);
            changed += len;
        }
        changed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn verifies_source_and_overlays_only_the_requested_intersection() -> io::Result<()> {
        let mut source = [0; 64];
        source[..4].copy_from_slice(b"9FPR");
        let mut patch = MAGIC.to_vec();
        patch.extend_from_slice(&64u64.to_le_bytes());
        patch.extend_from_slice(&2u32.to_le_bytes());
        for (start, data) in [(25u64, b"xyz"), (30, b"abc")] {
            patch.extend_from_slice(&start.to_le_bytes());
            patch.extend_from_slice(&3u32.to_le_bytes());
            patch.extend_from_slice(blake3::hash(&source[start as usize..start as usize + 3]).as_bytes());
            patch.extend_from_slice(data);
        }
        patch.extend_from_slice(blake3::hash(&patch).as_bytes());
        let overlay = Overlay::decode(&patch)?;
        overlay.verify_source(&mut io::Cursor::new(source))?;
        assert_eq!(overlay.count(), 2);
        assert!(!overlay.intersects(28, 2));
        let mut bytes = [0; 5];
        assert_eq!(overlay.apply(26, &mut bytes), 3);
        assert_eq!(&bytes, b"yz\0\0a");
        source[25] = 4;
        assert!(overlay.verify_source(&mut io::Cursor::new(source)).is_err());
        patch[20] ^= 1;
        assert!(Overlay::decode(&patch).is_err());
        Ok(())
    }

    #[test]
    fn merges_disjoint_blocks_and_rejects_conflicts() -> io::Result<()> {
        fn one(offset: u64) -> Overlay {
            Overlay { archive_len: 64, blocks: vec![Block {
                offset, original_hash: *blake3::hash(&[0; 3]).as_bytes(), data: Box::new(*b"abc"),
            }] }
        }
        let combined = Overlay::decode(&one(30).merge(one(25))?.encode())?;
        let mut source = [0; 64];
        source[..4].copy_from_slice(b"9FPR");
        combined.verify_source(&mut io::Cursor::new(source))?;
        assert_eq!(combined.apply(0, &mut source), 6);
        assert_eq!(&source[25..33], b"abc\0\0abc");
        assert!(one(25).merge(one(27)).is_err());
        Ok(())
    }
}
