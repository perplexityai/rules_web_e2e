//! Command line of a browser run, shared by tests, build actions and the namespace.

use std::ffi::OsString;
use std::path::{Path, PathBuf};

use crate::Result;

#[derive(Debug, PartialEq, Eq)]
pub enum Action {
    Test,
    /// Write every screenshot of one shard to a declared directory.
    Capture {
        output: PathBuf,
        manifest: Option<PathBuf>,
        shard: Option<(u32, u32)>,
    },
    /// Write the gallery's capture manifest to a declared file.
    Discover {
        output: PathBuf,
    },
}

#[derive(Debug)]
pub struct Launch {
    pub runfiles: PathBuf,
    pub job: PathBuf,
    pub action: Action,
    /// Already inside the namespace.
    pub inside: bool,
    /// Node for host browser tests, which have no declared runtime.
    pub node: Option<PathBuf>,
    pub args: Vec<String>,
}

fn absolute(path: impl Into<PathBuf>) -> Result<PathBuf> {
    Ok(std::path::absolute(path.into())?)
}

fn default_runfiles(program: &Path) -> Result<PathBuf> {
    let mut beside = program.as_os_str().to_owned();
    beside.push(".runfiles");
    // Bazel sets TEST_SRCDIR for the test itself; RUNFILES_DIR may describe a caller.
    let named = ["TEST_SRCDIR", "RUNFILES_DIR"].map(std::env::var_os);
    named
        .into_iter()
        .flatten()
        .chain([beside])
        .find(|path| !path.is_empty() && Path::new(path).is_dir())
        .ok_or("Browser execution requires a runfiles directory")
        .map_err(Into::into)
        .and_then(absolute)
}

impl Launch {
    /// Bazel runs a test by its own name, with the job beside it.
    pub fn test(program: &Path, args: Vec<String>) -> Result<Self> {
        let program = absolute(program)?;
        let mut job = program.clone().into_os_string();
        job.push(".job.json");
        Ok(Self {
            runfiles: default_runfiles(&program)?,
            job: job.into(),
            action: Action::Test,
            inside: false,
            node: None,
            args,
        })
    }

    pub fn parse(program: &Path, args: impl IntoIterator<Item = String>) -> Result<Self> {
        let mut args = args.into_iter();
        let (mut runfiles, mut job, mut node, mut output, mut manifest) =
            (None, None, None, None, None);
        let (mut action, mut shard, mut inside) = (String::from("test"), None, false);
        for arg in args.by_ref() {
            if arg == "--" {
                break;
            }
            if arg == "--inside" {
                inside = true;
                continue;
            }
            let (name, value) = arg
                .split_once('=')
                .ok_or_else(|| format!("Invalid launcher option: {arg}"))?;
            match name {
                "--runfiles" => runfiles = Some(absolute(value)?),
                "--job" => job = Some(PathBuf::from(value)),
                "--node" => node = Some(PathBuf::from(value)),
                "--output" => output = Some(absolute(value)?),
                "--manifest" => manifest = Some(absolute(value)?),
                "--action" => action = value.to_owned(),
                "--shard" => {
                    let parsed = value.split_once('/').and_then(|(index, total)| {
                        Some((index.parse().ok()?, total.parse().ok()?))
                    });
                    shard = Some(parsed.ok_or_else(|| format!("Invalid shard: {value}"))?);
                }
                _ => return Err(format!("Invalid launcher option: {arg}").into()),
            }
        }
        let output = output.ok_or("--output is required for this action");
        let action = match action.as_str() {
            "test" => Action::Test,
            "capture" => Action::Capture {
                output: output?,
                manifest,
                shard,
            },
            "discover" => Action::Discover { output: output? },
            other => return Err(format!("Unknown launcher action: {other}").into()),
        };
        let runfiles = match runfiles {
            Some(runfiles) => runfiles,
            None => default_runfiles(program)?,
        };
        Ok(Self {
            job: runfiles.join(job.ok_or("--job is required")?),
            runfiles,
            action,
            inside,
            node,
            args: args.collect(),
        })
    }
}

pub fn utf8(args: impl IntoIterator<Item = OsString>) -> Result<Vec<String>> {
    args.into_iter()
        .map(|arg| {
            arg.into_string()
                .map_err(|arg| format!("Argument is not UTF-8: {}", arg.display()).into())
        })
        .collect()
}
