//! One library directory for running declared programs outside a mount namespace.
//!
//! The kernel starts each program with the worker's dynamic loader, which only
//! works with the glibc it was built with. Every other library comes from the
//! declared runtime, so the worker's freetype, fontconfig or NSS are never seen.

use std::collections::BTreeSet;
use std::ffi::OsString;
use std::fs;
use std::io;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, symlink};
use std::path::{Path, PathBuf};

use crate::Result;

const WORKER_DIRECTORIES: [&str; 7] = [
    "/lib/x86_64-linux-gnu",
    "/lib/aarch64-linux-gnu",
    "/lib64",
    "/lib",
    "/usr/lib/x86_64-linux-gnu",
    "/usr/lib/aarch64-linux-gnu",
    "/usr/lib",
];

/// Sonames built from the glibc source tree, which must match the loader.
fn is_glibc(name: &str) -> bool {
    const NAMES: [&str; 14] = [
        "libBrokenLocale",
        "libanl",
        "libc",
        "libc_malloc_debug",
        "libdl",
        "libm",
        "libmvec",
        "libnsl",
        "libpthread",
        "libresolv",
        "librt",
        "libthread_db",
        "libutil",
        "libmemusage",
    ];
    const NSS: [&str; 5] = ["compat", "dns", "files", "hesiod", "db"];
    let Some((stem, _)) = name.split_once(".so") else {
        return false;
    };
    name.starts_with("ld-linux")
        || NAMES.contains(&stem)
        || stem
            .strip_prefix("libnss_")
            .is_some_and(|module| NSS.contains(&module))
}

fn worker_library(name: &str) -> Option<PathBuf> {
    WORKER_DIRECTORIES
        .iter()
        .map(|directory| Path::new(directory).join(name))
        .find(|file| file.exists())
}

fn link_into(directory: &Path, sources: &[PathBuf]) -> Result<()> {
    let mut seen = BTreeSet::<OsString>::new();
    for source in sources {
        let entries = fs::read_dir(source).map_err(|error| {
            format!(
                "Browser runtime library directory {}: {error}",
                source.display()
            )
        })?;
        for entry in entries {
            let entry = entry?;
            let name = entry.file_name();
            let Some(text) = name.to_str().filter(|name| name.contains(".so")) else {
                continue;
            };
            if entry.path().is_dir() || !seen.insert(name.clone()) {
                continue;
            }
            let target = is_glibc(text).then(|| worker_library(text)).flatten();
            symlink(
                target.unwrap_or_else(|| entry.path()),
                directory.join(&name),
            )?;
        }
    }
    Ok(())
}

pub fn create(directory: &Path, sources: &[PathBuf]) -> Result<()> {
    fs::create_dir(directory)?;
    link_into(directory, sources)
}

/// A launcher replaces itself with the browser and cannot clean up, so repeat
/// launches from one runtime share a directory.
pub fn shared(sources: &[PathBuf]) -> Result<PathBuf> {
    let sources = sources
        .iter()
        .map(fs::canonicalize)
        .collect::<io::Result<Vec<_>>>()?;
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for source in &sources {
        let changed = fs::metadata(source)?;
        let identity = format!(
            "{}\0{}.{}\0",
            source.display(),
            changed.ctime(),
            changed.ctime_nsec()
        );
        for byte in identity.bytes() {
            hash = (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3);
        }
    }
    // SAFETY: getuid has no preconditions.
    let user = unsafe { libc::getuid() };
    let parent = std::env::temp_dir().join(format!("web-e2e-libraries-{user}"));
    match fs::DirBuilder::new().mode(0o700).create(&parent) {
        Err(error) if error.kind() != io::ErrorKind::AlreadyExists => return Err(error.into()),
        _ => {}
    }
    // Another user could have planted the predictable name in a shared /tmp.
    let owner = fs::symlink_metadata(&parent)?;
    if !owner.is_dir() || owner.uid() != user || owner.mode() & 0o022 != 0 {
        return Err(format!("{} is not a private directory", parent.display()).into());
    }
    let directory = parent.join(format!("{hash:016x}"));
    if directory.is_dir() {
        return Ok(directory);
    }
    let staged = crate::scratch::create_in(&parent, "staged-")?;
    link_into(&staged, &sources)?;
    match fs::rename(&staged, &directory) {
        Ok(()) => {}
        // A concurrent launch published the same links first.
        Err(_) if directory.is_dir() => crate::scratch::remove(&staged)?,
        Err(error) => return Err(error.into()),
    }
    Ok(directory)
}

#[cfg(test)]
#[path = "libraries.test.rs"]
mod tests;
