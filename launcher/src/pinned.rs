//! Run Chromium on the runtime's own loader outside a closed root.
//!
//! There the kernel would start it with the worker's dynamic loader, which cannot
//! load the runtime's libc. Started through the runtime's loader, `/proc/self/exe`
//! names that loader, which has two consequences. Chromium looks for its resources
//! beside `/proc/self/exe`, so the loader is copied into a directory that links
//! every bundle file; a link would resolve back to the loader's own directory.
//! Children re-exec `/proc/self/exe`, so the browser is told to start them through
//! these scripts instead: `--browser-subprocess-path` covers renderer, GPU and
//! utility processes, and `--zygote-cmd-prefix` covers the zygote, which ignores it.

use std::ffi::OsStr;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt, symlink};
use std::path::{Path, PathBuf};

use crate::Result;

pub struct Pinned<'a> {
    pub label: &'a str,
    pub root: &'a Path,
    /// Relative to `root`.
    pub loader: &'a str,
    pub executable: &'a Path,
    pub libraries: &'a [PathBuf],
}

/// The ELF header's machine field. Every supported runtime is little-endian.
fn machine(file: &Path) -> Result<Option<[u8; 2]>> {
    let mut header = Vec::new();
    fs::File::open(file)?.take(20).read_to_end(&mut header)?;
    Ok((header.len() == 20 && header.starts_with(b"\x7fELF")).then(|| [header[18], header[19]]))
}

fn problem(loader: &Path, executable: &Path) -> Result<Option<&'static str>> {
    let Ok(metadata) = fs::metadata(loader) else {
        return Ok(Some("does not exist in the runtime root"));
    };
    if !metadata.is_file() {
        return Ok(Some("is not a file"));
    }
    Ok(match machine(loader)? {
        None => Some("is not an ELF file"),
        found if found != machine(executable)? => {
            Some("targets a different architecture than the browser")
        }
        _ => None,
    })
}

fn quote(value: &OsStr) -> Vec<u8> {
    let mut quoted = vec![b'\''];
    for &byte in value.as_bytes() {
        match byte {
            b'\'' => quoted.extend_from_slice(b"'\\''"),
            _ => quoted.push(byte),
        }
    }
    quoted.push(b'\'');
    quoted
}

fn script(file: &Path, prelude: &[u8], command: &[&OsStr]) -> Result<()> {
    let mut content = b"#!/bin/bash\n".to_vec();
    content.extend_from_slice(prelude);
    content.extend_from_slice(b"exec");
    for argument in command {
        content.push(b' ');
        content.extend(quote(argument));
    }
    content.extend_from_slice(b" \"$@\"\n");
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o555)
        .open(file)?
        .write_all(&content)?;
    Ok(())
}

fn flag(name: &str, value: &Path) -> std::ffi::OsString {
    let mut flag = std::ffi::OsString::from(name);
    flag.push(value);
    flag
}

/// Creates `directory` and returns the script in it that starts the browser.
pub fn create(directory: &Path, pinned: &Pinned) -> Result<PathBuf> {
    let loader = pinned.root.join(pinned.loader);
    if let Some(problem) = problem(&loader, pinned.executable)? {
        return Err(format!(
            "browser_runtime {}: loader \"{}\" {problem}; set its loader attribute to the glibc \
             dynamic loader shipped in root for its arch",
            pinned.label, pinned.loader
        )
        .into());
    }
    let (Some(bundle), Some(browser), Some(name)) = (
        pinned.executable.parent(),
        pinned.executable.file_name(),
        loader.file_name(),
    ) else {
        return Err("Browser runtime paths must name files".into());
    };
    // The scripts sit outside the linked bundle so no bundle entry can collide with them.
    let linked = directory.join("bundle");
    fs::create_dir_all(&linked)?;
    for entry in fs::read_dir(bundle)? {
        let entry = entry?;
        if entry.file_name() != name {
            symlink(entry.path(), linked.join(entry.file_name()))?;
        }
    }
    let copy = linked.join(name);
    fs::copy(&loader, &copy)?;
    fs::set_permissions(&copy, fs::Permissions::from_mode(0o555))?;

    let launcher = directory.join("launch-chromium");
    let zygote = directory.join("launch-zygote");
    script(
        &launcher,
        b"",
        &[
            copy.as_os_str(),
            "--library-path".as_ref(),
            &std::env::join_paths(pinned.libraries)?,
            linked.join(browser).as_os_str(),
            &flag("--browser-subprocess-path=", &launcher),
            &flag("--zygote-cmd-prefix=", &zygote),
        ],
    )?;
    // A command prefix receives the program Chromium would have run, here the loader.
    script(&zygote, b"shift\n", &[launcher.as_os_str()])?;
    Ok(launcher)
}

#[cfg(test)]
#[path = "pinned.test.rs"]
mod tests;
