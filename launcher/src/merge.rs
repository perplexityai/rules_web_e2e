//! Combine sharded captures into the directory a single capture would have written.

use std::fs;
use std::path::Path;

use crate::Result;

pub const REFERENCE: &str = "artifacts/reference";
pub const BEFORE: &str = "artifacts/baseline-before.json";

pub fn merge(output: &Path, shards: &[impl AsRef<Path>]) -> Result<()> {
    let reference = output.join(REFERENCE);
    fs::create_dir_all(&reference)?;
    let first = shards.first().ok_or("No capture shards to merge")?.as_ref();
    fs::copy(first.join(BEFORE), output.join(BEFORE))?;
    let mut captured = false;
    for shard in shards {
        let images = shard.as_ref().join(REFERENCE);
        // Bazel drops empty directories, so a shard without tests may have none.
        if !images.exists() {
            continue;
        }
        for entry in fs::read_dir(images)? {
            let entry = entry?;
            let destination = reference.join(entry.file_name());
            // Projects may share a screenshot; only a disagreement is a mistake.
            if destination.exists() && fs::read(&destination)? != fs::read(entry.path())? {
                return Err(format!(
                    "{} differs between two shards; screenshot names must be unique",
                    entry.file_name().display()
                )
                .into());
            }
            fs::copy(entry.path(), destination)?;
            captured = true;
        }
    }
    if !captured {
        return Err("Capture produced no screenshots".into());
    }
    Ok(())
}

#[cfg(test)]
#[path = "merge.test.rs"]
mod tests;
