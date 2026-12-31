//! Reads the installed game for the Mapper, without ever writing to it: the detail
//! around the editor's camera, and the models of its library.
use std::fs;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

use anyhow::{Context, Result};
use serde_json::Value;

mod library;
mod line;
mod memory;
mod package;
mod provider;
mod selection;
mod store;
mod texture;
mod unreal;

fn atomic(path: &Path, value: &Value) -> Result<()> {
    let tmp = path.with_extension("tmp");
    retry_sharing(|| fs::write(&tmp, serde_json::to_vec(value).map_err(std::io::Error::other)?))
        .with_context(|| format!("Writing {}", tmp.display()))?;
    retry_sharing(|| fs::rename(&tmp, path)).with_context(|| format!("Publishing {}", path.display()))
}

fn retry_sharing<T>(mut operation: impl FnMut() -> std::io::Result<T>) -> std::io::Result<T> {
    for attempt in 0..25 {
        match operation() {
            Err(error) if attempt < 24 && cfg!(windows) && matches!(error.raw_os_error(), Some(5 | 32 | 33)) => {
                thread::sleep(Duration::from_millis(4 + attempt));
            }
            result => return result,
        }
    }
    unreachable!()
}

/// The editor draws while this works: it comes first.
fn give_way() {
    #[cfg(windows)]
    {
        const BELOW_NORMAL: u32 = 0x4000;
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentProcess() -> isize;
            fn SetPriorityClass(process: isize, class: u32) -> i32;
        }
        // SAFETY: both only concern this process, whose pseudo handle is always valid.
        unsafe { SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL) };
    }
}

/// The bytes left on the disk of a folder.
fn free_space(folder: &Path) -> Option<u64> {
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetDiskFreeSpaceExW(folder: *const u16, available: *mut u64, total: *mut u64, free: *mut u64) -> i32;
        }
        let name: Vec<u16> = folder.as_os_str().encode_wide().chain([0]).collect();
        let mut available = 0;
        // SAFETY: the name ends with a zero, and the numbers not wanted may be null.
        let found = unsafe { GetDiskFreeSpaceExW(name.as_ptr(), &mut available, std::ptr::null_mut(), std::ptr::null_mut()) };
        (found != 0).then_some(available)
    }
    #[cfg(not(windows))]
    {
        let _ = folder;
        None
    }
}

/// Threads that prepare models; the editor and the graphics driver need the others.
fn workers() -> usize {
    let logical = thread::available_parallelism().map_or(4, |count| count.get());
    (logical * 5 / 8).clamp(2, 12)
}

/// Threads of their own for long work nobody is waiting for. In the shared ones, the answers
/// to the camera would queue behind it; and the processor goes to all the others first.
fn quiet_threads() -> Result<rayon::ThreadPool, rayon::ThreadPoolBuildError> {
    rayon::ThreadPoolBuilder::new().num_threads(workers()).start_handler(|_| {
        #[cfg(windows)]
        {
            const LOWEST: i32 = -2;
            #[link(name = "kernel32")]
            unsafe extern "system" {
                fn GetCurrentThread() -> isize;
                fn SetThreadPriority(thread: isize, priority: i32) -> i32;
            }
            // SAFETY: both only concern this thread, whose pseudo handle is always valid.
            unsafe { SetThreadPriority(GetCurrentThread(), LOWEST) };
        }
    }).build()
}

fn main() {
    let args: Vec<_> = std::env::args_os().collect();
    let mode = args.get(1).and_then(|arg| arg.to_str()).unwrap_or_default();
    let gltf = matches!(mode, "--city-terrain" | "--extract-model") || args.len() > 5;
    give_way();
    // The index has the names of the game's files: looking for them again takes most of a start.
    rage_rpf::rpf9::names_are_known();
    rayon::ThreadPoolBuilder::new().num_threads(if gltf { workers().min(6) } else { workers() }).build_global().ok();
    let path = |i: usize| args.get(i).map(PathBuf::from);
    let result = if gltf {
        unreal::run()
    } else if mode == "--library" {
        match (path(2), path(3)) {
            (Some(game), Some(job)) => library::run(&game, &job),
            _ => Err(anyhow::anyhow!("--library <game> <job folder>")),
        }
    } else {
        match (path(1), path(2)) {
            (Some(game), Some(out)) => {
                provider::run(&game, &out, args.get(3).is_some_and(|owner| owner != "0"), args.get(4).is_some_and(|way| way == "files"))
            }
            _ => Err(anyhow::anyhow!("<game> <session folder> [owner] [files]")),
        }
    };
    if let Err(error) = result {
        let out = if mode == "--extract-model" || mode == "--city-terrain" || mode == "--library" { path(3) } else { path(2) };
        if let Some(out) = out {
            let _ = fs::write(out.join("error.txt"), format!("{error:#}"));
        }
        eprintln!("DETAIL ERROR: {error:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::mpsc;
    use std::time::Duration;

    use rayon::prelude::*;

    #[test]
    fn answers_do_not_queue_behind_quiet_work() {
        static RELEASED: AtomicBool = AtomicBool::new(false);
        let quiet = super::quiet_threads().unwrap();
        let (ended, end) = mpsc::channel();
        // More tasks than there are threads anywhere, all of them busy until the answer has come.
        std::thread::spawn(move || {
            quiet.install(|| (0..256).into_par_iter().for_each(|_| {
                while !RELEASED.load(Ordering::Relaxed) { std::thread::sleep(Duration::from_millis(1)); }
            }));
            ended.send(()).unwrap();
        });
        std::thread::sleep(Duration::from_millis(50));
        let (answer, answered) = mpsc::channel();
        std::thread::spawn(move || answer.send((0..64).into_par_iter().map(|i| i as u64).sum::<u64>()));
        let sum = answered.recv_timeout(Duration::from_secs(10));
        RELEASED.store(true, Ordering::Relaxed);
        assert_eq!(sum, Ok(2016));
        end.recv_timeout(Duration::from_secs(10)).unwrap();
    }
}
