//! Stand in for a browser executable and run it on a declared runtime's libraries.

use std::env;
use std::ffi::OsString;
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::Command;

use crate::job::{self, ExecJob};
use crate::{Result, libraries};

fn command(program: &Path, file: &Path) -> Result<Command> {
    let job: ExecJob = job::read(file)?;
    let here = std::path::absolute(program)?;
    let runfiles = here
        .parent()
        .ok_or("Launcher has no directory")?
        .join(&job.runfiles);
    let root = runfiles.join(&job.root);
    let directories: Vec<_> = job
        .library_dirs
        .iter()
        .map(|path| root.join(path))
        .collect();
    let mut command = Command::new(runfiles.join(&job.executable));
    command
        .env("LD_LIBRARY_PATH", libraries::shared(&directories)?)
        .env("FONTCONFIG_PATH", root.join(&job.fontconfig))
        .env_remove("FONTCONFIG_FILE");
    Ok(command)
}

/// Returns only on failure.
pub fn replace(program: &Path, file: &Path, args: env::ArgsOs) -> Box<dyn std::error::Error> {
    let args: Vec<OsString> = args.collect();
    match command(program, file) {
        Ok(mut command) => {
            let error = command.args(args).exec();
            format!("{}: {error}", command.get_program().display()).into()
        }
        Err(error) => error,
    }
}
