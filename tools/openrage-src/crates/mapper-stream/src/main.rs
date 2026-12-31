//! Reads the installed game for the Mapper, without ever writing to it: the detail
//! around the editor's camera, and the models of its library.
use std::fs;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

use anyhow::{Context, Result};
use serde_json::Value;

mod library;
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

/// Threads that prepare models; the editor and the graphics driver need the others.
fn workers() -> usize {
    let logical = thread::available_parallelism().map_or(4, |count| count.get());
    (logical * 5 / 8).clamp(2, 12)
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
            (Some(game), Some(out)) => provider::run(&game, &out, args.get(3).is_some_and(|owner| owner != "0")),
            _ => Err(anyhow::anyhow!("<game> <session folder> [owner]")),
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
