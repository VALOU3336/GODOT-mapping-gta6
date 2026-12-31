//! The editor's loading threads take prepared files over a local connection, not from the disk.
//!
//! A connection starts with the 32 characters of the key. Then, as often as wanted: the length
//! of a name in one byte and the name; the answer is a length, `u32` little endian, and as many
//! bytes. A length of 0 means there is no such file.
use std::hash::{BuildHasher, Hasher, RandomState};
use std::io::{ErrorKind, Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::thread::{self, Scope};
use std::time::Duration;

use serde_json::{Value, json};

use crate::memory::Blob;

/// How often a quiet connection looks whether it should end.
const LOOK: Duration = Duration::from_millis(50);

pub struct Line {
    /// None where the system refuses one: the editor then asks for files.
    listener: Option<TcpListener>,
    key: String,
    pub closing: AtomicBool,
    /// Connections open now, and all there have been.
    pub open: AtomicUsize,
    pub met: AtomicUsize,
}

impl Line {
    /// Only this computer can reach it, and only who has read the key is answered.
    pub fn new() -> Self {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).ok().filter(|listener| listener.set_nonblocking(true).is_ok());
        // Two hashers with the random keys the system gave this process.
        let key = [(); 2].map(|()| format!("{:016x}", RandomState::new().build_hasher().finish())).concat();
        Self { listener, key, closing: AtomicBool::new(false), open: AtomicUsize::new(0), met: AtomicUsize::new(0) }
    }

    /// What the editor needs to know to call.
    pub fn address(&self) -> Value {
        let port = self.listener.as_ref().and_then(|listener| listener.local_addr().ok()).map(|address| address.port());
        json!({"state": "ready", "version": 8, "port": port, "key": self.key})
    }

    /// Answers every connection on a thread of its own until `closing`.
    pub fn serve<'scope>(&'scope self, scope: &'scope Scope<'scope, '_>, answer: &'scope (dyn Fn(&str) -> Option<Blob> + Sync)) {
        let Some(listener) = &self.listener else { return };
        scope.spawn(move || while !self.closing.load(Ordering::Relaxed) {
            let Ok((stream, _)) = listener.accept() else {
                thread::sleep(Duration::from_millis(5));
                continue;
            };
            self.open.fetch_add(1, Ordering::Relaxed);
            self.met.fetch_add(1, Ordering::Relaxed);
            scope.spawn(move || {
                let _ = self.talk(stream, answer);
                self.open.fetch_sub(1, Ordering::Relaxed);
            });
        });
    }

    fn talk(&self, mut stream: TcpStream, answer: &(dyn Fn(&str) -> Option<Blob> + Sync)) -> std::io::Result<()> {
        stream.set_nonblocking(false)?;
        stream.set_nodelay(true)?;
        stream.set_read_timeout(Some(LOOK))?;
        stream.set_write_timeout(Some(Duration::from_secs(20)))?;
        let mut key = [0; 32];
        self.read(&mut stream, &mut key)?;
        if key != *self.key.as_bytes() { return Ok(()); }
        let (mut length, mut name) = ([0], [0; 255]);
        loop {
            self.read(&mut stream, &mut length)?;
            let name = &mut name[..usize::from(length[0])];
            self.read(&mut stream, name)?;
            let blob = std::str::from_utf8(name).ok().and_then(answer).unwrap_or_default();
            stream.write_all(&(blob.len() as u32).to_le_bytes())?;
            stream.write_all(&blob)?;
        }
    }

    /// Fills a buffer, however long the other side takes, unless everything ends.
    fn read(&self, stream: &mut TcpStream, mut buffer: &mut [u8]) -> std::io::Result<()> {
        while !buffer.is_empty() {
            if self.closing.load(Ordering::Relaxed) { return Err(ErrorKind::Interrupted.into()); }
            match stream.read(buffer) {
                Ok(0) => return Err(ErrorKind::UnexpectedEof.into()),
                Ok(count) => buffer = &mut buffer[count..],
                Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut | ErrorKind::Interrupted) => {}
                Err(error) => return Err(error),
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    fn ask(stream: &mut TcpStream, name: &str) -> std::io::Result<Vec<u8>> {
        stream.write_all(&[&[name.len() as u8], name.as_bytes()].concat())?;
        let mut length = [0; 4];
        stream.read_exact(&mut length)?;
        let mut bytes = vec![0; u32::from_le_bytes(length) as usize];
        stream.read_exact(&mut bytes)?;
        Ok(bytes)
    }

    #[test]
    fn files_are_handed_over_to_who_has_the_key() {
        let line = Line::new();
        let address = line.address();
        let call = |key: &str| {
            let mut stream = TcpStream::connect(("127.0.0.1", address["port"].as_u64().unwrap() as u16)).unwrap();
            stream.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
            stream.write_all(key.as_bytes()).unwrap();
            stream
        };
        let answer = |name: &str| (name != "absent").then(|| Arc::new(name.repeat(100_000).into_bytes()));
        thread::scope(|scope| {
            line.serve(scope, &answer);
            let key = address["key"].as_str().unwrap();
            assert_eq!(key.len(), 32);
            let (mut one, mut two) = (call(key), call(key));
            assert_eq!(ask(&mut one, "0a.model").unwrap(), "0a.model".repeat(100_000).as_bytes());
            assert_eq!(ask(&mut two, "absent").unwrap(), b"");
            thread::sleep(LOOK * 3);
            assert_eq!(ask(&mut two, "b.tex").unwrap().len(), 500_000, "a quiet connection stays");
            assert!(ask(&mut call(&"0".repeat(32)), "0a.model").is_err(), "without the key nothing is told");
            line.closing.store(true, Ordering::Relaxed);
        });
        assert_eq!((line.open.load(Ordering::Relaxed), line.met.load(Ordering::Relaxed)), (0, 3));
    }
}
