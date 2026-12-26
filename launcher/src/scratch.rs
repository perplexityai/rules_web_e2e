//! Private scratch space that is always removed, whatever the test left in it.

use std::ffi::CString;
use std::fs;
use std::io;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

pub fn create(prefix: &str) -> io::Result<PathBuf> {
    let requested = std::env::var_os("TEST_TMPDIR")
        .filter(|value| !value.is_empty())
        .map_or_else(std::env::temp_dir, PathBuf::from)
        .canonicalize()?;
    // Chromium's profile socket exceeds the Unix path limit under deep Bazel temp roots.
    let root = if requested.as_os_str().len() > 40 {
        PathBuf::from("/tmp")
    } else {
        requested
    };
    create_in(&root, prefix)
}

pub fn create_in(root: &Path, prefix: &str) -> io::Result<PathBuf> {
    let template = root.join(format!("{prefix}XXXXXX"));
    let mut bytes = CString::new(template.as_os_str().as_bytes())?.into_bytes_with_nul();
    // SAFETY: mkdtemp rewrites the NUL-terminated template in place.
    if unsafe { libc::mkdtemp(bytes.as_mut_ptr().cast()) }.is_null() {
        return Err(io::Error::last_os_error());
    }
    bytes.pop();
    fs::canonicalize(std::ffi::OsString::from_vec(bytes))
}

pub fn remove(directory: &Path) -> io::Result<()> {
    match fs::remove_dir_all(directory) {
        Err(error) if error.kind() == io::ErrorKind::PermissionDenied => {
            unlock(directory)?;
            fs::remove_dir_all(directory)
        }
        result => result,
    }
}

/// Listing needs a directory's read bit; unlinking its entries needs write and search.
fn unlock(directory: &Path) -> io::Result<()> {
    let mode = fs::symlink_metadata(directory)?.permissions().mode();
    if mode & 0o700 != 0o700 {
        fs::set_permissions(directory, fs::Permissions::from_mode(mode | 0o700))?;
    }
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        if entry.file_type()?.is_dir() {
            unlock(&entry.path())?;
        }
    }
    Ok(())
}
