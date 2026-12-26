//! The versioned job contract written by `internal/job.bzl`.
//!
//! Paths are runfiles-relative unless a field says otherwise.

use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

use serde::Deserialize;
use serde::de::DeserializeOwned;

use crate::Result;

pub const VERSION: u32 = 1;

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum Mode {
    Component,
    E2e,
    Process,
    Visual,
    VisualSpec,
}

impl Mode {
    pub fn is_visual(self) -> bool {
        matches!(self, Mode::Visual | Mode::VisualSpec)
    }

    pub fn name(self) -> &'static str {
        match self {
            Mode::Component => "component",
            Mode::E2e => "e2e",
            Mode::Process => "process",
            Mode::Visual => "visual",
            Mode::VisualSpec => "visual-spec",
        }
    }
}

/// How a declared browser runtime is kept apart from the machine's own libraries.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum Isolation {
    /// The target tests a browser installed on the host.
    #[default]
    Host,
    /// Namespaces are part of the contract; fail without them.
    Namespace,
    /// Prefer namespaces, else run Node on the worker's glibc and Chromium on the runtime's.
    Auto,
    /// The executor is already a closed root; fail on an ordinary host. Its glibc runs Node; Chromium keeps the runtime's.
    Worker,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Job {
    /// This file, so the launcher can find it again inside a namespace.
    #[serde(rename = "self")]
    pub own_path: String,
    pub workspace: String,
    pub mode: Mode,
    #[serde(default)]
    pub executor: String,
    #[serde(default)]
    pub isolation: Isolation,
    #[serde(default)]
    pub bwrap: Option<String>,
    pub browser: Option<Browser>,
    pub playwright: Playwright,
    pub harness: String,
    pub hook: String,
    pub server_entry: String,
    pub tests: Vec<String>,
    pub config: Option<String>,
    pub matching: Option<String>,
    pub server: Option<String>,
    pub shell: Option<Shell>,
    pub manifest: Option<String>,
    pub browsers_path: Option<String>,
    pub base_url: Option<String>,
    pub base_url_env: Option<String>,
    /// Variables Bazel has not already placed in the environment.
    #[serde(default)]
    pub env: BTreeMap<String, String>,
    /// Caller variables that may reach the test.
    pub env_names: Vec<String>,
    #[serde(default)]
    pub args: Vec<String>,
    /// Source-relative directories of the declared baselines or snapshots.
    pub baselines: Option<String>,
    pub snapshots: Option<String>,
    pub timeout_seconds: u64,
    #[serde(default)]
    pub files: Vec<RunfilesEntry>,
    #[serde(default)]
    pub symlinks: Vec<RunfilesEntry>,
    #[serde(default)]
    pub root_symlinks: Vec<RunfilesEntry>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Browser {
    /// The runtime target, for errors about its descriptor.
    pub label: String,
    pub root: String,
    /// The remaining paths are relative to `root`.
    pub node: String,
    pub executable: String,
    pub library_dirs: Vec<String>,
    pub fontconfig: String,
    pub loader: String,
    pub arch: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Playwright {
    pub test: String,
    pub core: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Shell {
    pub directory: String,
    pub entry_point: String,
    pub immutable: bool,
}

/// One declared input, in the runfiles tree and (for files) at its exec path.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RunfilesEntry {
    pub path: String,
    #[serde(default)]
    pub exec: Option<String>,
    /// The artifact is itself a symlink, whose target text must survive.
    #[serde(default)]
    pub link: bool,
}

/// Run one declared executable on a declared runtime's libraries.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ExecJob {
    /// Path from the launcher's own directory to the runfiles root.
    pub runfiles: String,
    pub root: String,
    pub library_dirs: Vec<String>,
    pub fontconfig: String,
    pub executable: String,
}

pub fn read<T: DeserializeOwned>(file: &Path) -> Result<T> {
    let text = fs::read_to_string(file).map_err(|error| format!("{}: {error}", file.display()))?;
    let invalid = |error: serde_json::Error| format!("{}: {error}", file.display());
    let mut fields: serde_json::Map<String, serde_json::Value> =
        serde_json::from_str(&text).map_err(invalid)?;
    if fields.remove("version") != Some(VERSION.into()) {
        return Err(format!("{}: launcher expects job version {VERSION}", file.display()).into());
    }
    Ok(serde_json::from_value(fields.into()).map_err(invalid)?)
}
