//! Start the application server, run Playwright, and leave nothing behind.

use std::collections::BTreeMap;
use std::env;
use std::ffi::OsString;
use std::fs;
use std::io::{self, Read};
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde::Serialize;

use crate::Result;
use crate::job::{Job, Mode};
use crate::launch::{Action, Launch};
use crate::merge::REFERENCE;
use crate::process::{self, Processes, exit_code, interrupted};
use crate::{libraries, pinned, scratch, selection};

const EXPORT_SNAPSHOTS: &str = "--export-snapshots";
const SNAPSHOT_OUTPUT: &str = "VRT_SNAPSHOT_CAPTURE_OUTPUT";
const SERVER_STARTUP: Duration = Duration::from_secs(30);

/// Settings the generated Playwright config and the server entry read from `VRT_RUN`.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Context<'a> {
    version: u32,
    mode: &'a str,
    inputs: &'a Path,
    outputs: &'a Path,
    cache: PathBuf,
    /// Consumer configs and servers resolve relative paths here.
    test_root: PathBuf,
    /// Root of the selected specs.
    discovery_root: PathBuf,
    test_files: Vec<PathBuf>,
    /// Compiled modules that must share the declared Playwright package.
    modules: Vec<PathBuf>,
    playwright_package: PathBuf,
    playwright_core: PathBuf,
    config: Option<PathBuf>,
    matching: Option<PathBuf>,
    server: Option<PathBuf>,
    shell: Option<ShellContext<'a>>,
    chromium: Option<PathBuf>,
    /// Chromium's own sandbox needs the user namespace the launcher entered.
    chromium_sandbox: bool,
    app_url: Option<String>,
    discover: bool,
    catalog: Option<PathBuf>,
    update: bool,
    /// Where screenshots are compared or written.
    baselines: Option<PathBuf>,
    export_snapshots: bool,
    snapshots: Option<PathBuf>,
    /// Record hashes of this declared directory, so an update can detect concurrent edits.
    hash: Option<Hash>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ShellContext<'a> {
    directory: PathBuf,
    entry_point: &'a str,
    immutable: bool,
}

#[derive(Serialize)]
struct Hash {
    directory: Option<PathBuf>,
    output: PathBuf,
}

/// Collapse the paths of a run into the directory that contains all of them.
fn common_directory(files: &[PathBuf]) -> Option<PathBuf> {
    let mut parents = files.iter().map(|file| {
        file.parent()
            .unwrap_or(file)
            .components()
            .collect::<Vec<_>>()
    });
    let first = parents.next()?;
    let shared = parents.fold(first.len(), |shared, other| {
        shared.min(
            first
                .iter()
                .zip(&other)
                .take_while(|(left, right)| left == right)
                .count(),
        )
    });
    Some(
        first[..shared]
            .iter()
            .map(|part| part.as_os_str())
            .collect(),
    )
}

fn host_browsers(
    job: &Job,
    inputs: &Path,
    variable: impl Fn(&str) -> Option<OsString>,
) -> Result<PathBuf> {
    let requested = match &job.browsers_path {
        Some(path) => Some(inputs.join(path)),
        None => variable("PLAYWRIGHT_BROWSERS_PATH")
            .filter(|path| !path.is_empty() && path != "0")
            .map(PathBuf::from),
    };
    requested.map(std::path::absolute).transpose()?.filter(|path| path.is_dir()).ok_or_else(|| {
        "Host browser tests require PLAYWRIGHT_BROWSERS_PATH pointing to a provisioned browser directory \
         (absolute or relative to Bazel runfiles). Install Chromium with the selected Playwright version \
         before running Bazel tests."
            .into()
    })
}

/// `file` paths in NODE_OPTIONS are split on spaces unless quoted.
fn import_flag(file: &Path) -> String {
    let path = file
        .to_string_lossy()
        .replace('\\', "\\\\")
        .replace('"', "\\\"");
    format!("--import=\"{path}\"")
}

/// Build actions name files relative to the execroot, but Node starts elsewhere.
fn anchor_preloads(options: &str, execroot: &Path) -> String {
    options
        .split(' ')
        .map(|option| {
            for name in ["--import=", "--require="] {
                if let Some(file) = option.strip_prefix(name)
                    && let Some(file) = file.strip_prefix("./")
                {
                    return format!("{name}{}", execroot.join(file).display());
                }
            }
            option.to_owned()
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// The server entry writes its URL to descriptor 3 once it accepts connections.
fn start_server(
    processes: &mut Processes,
    mut command: Command,
    deadline: Option<Instant>,
) -> Result<String> {
    let (mut ready, writer) = io::pipe()?;
    let descriptor = writer.as_raw_fd();
    // SAFETY: only async-signal-safe calls run between fork and exec.
    unsafe {
        command.pre_exec(move || {
            // dup2 onto itself would keep the close-on-exec flag.
            let result = if descriptor == 3 {
                libc::fcntl(3, libc::F_SETFD, 0)
            } else {
                libc::dup2(descriptor, 3)
            };
            if result < 0 {
                Err(io::Error::last_os_error())
            } else {
                Ok(())
            }
        });
    }
    let mut child = processes.spawn(&mut command)?;
    // Only the server holds the pipe now, so its exit ends the read.
    drop(writer);
    let startup = deadline.map(|deadline| deadline.min(Instant::now() + SERVER_STARTUP));
    loop {
        let mut poll = libc::pollfd {
            fd: ready.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        // SAFETY: one valid pollfd that outlives the call.
        if unsafe { libc::poll(&mut poll, 1, 50) } > 0 {
            let mut url = String::new();
            ready.read_to_string(&mut url)?;
            if !url.is_empty() {
                return Ok(url);
            }
            return Err(match processes
                .wait(&mut child, Some(Instant::now() + Duration::from_secs(1)))?
            {
                Some(status) => format!("Fixture server exited: {}", exit_code(status)),
                None => "Fixture server closed its readiness pipe without a URL".into(),
            }
            .into());
        }
        if interrupted() {
            return Err("Browser run interrupted".into());
        }
        if startup.is_some_and(|startup| Instant::now() >= startup) {
            return Err("Fixture server startup timed out".into());
        }
    }
}

pub fn run(launch: &Launch, job: &Job) -> Result<i32> {
    let directory = scratch::create("vrt-")?;
    process::supervise();
    let result = run_in(launch, job, &directory);
    if let Err(error) = scratch::remove(&directory) {
        if matches!(result, Ok(0)) {
            return Err(error.into());
        }
        // The run's own failure is the actionable one.
        eprintln!("VRT scratch cleanup also failed: {error}");
    }
    result
}

fn run_in(launch: &Launch, job: &Job, directory: &Path) -> Result<i32> {
    let inputs = launch.runfiles.as_path();
    let input = |path: &String| inputs.join(path);
    // Bazel expands a test's own `env`; build actions receive theirs from the job.
    let variable = |name: &str| {
        job.env
            .get(name)
            .map(OsString::from)
            .or_else(|| env::var_os(name))
    };
    let text = |name: &str| variable(name).and_then(|value| value.into_string().ok());

    let discover = matches!(launch.action, Action::Discover { .. });
    let update = matches!(launch.action, Action::Capture { .. });
    let mut args: Vec<String> = job.args.iter().chain(&launch.args).cloned().collect();
    let export = !job.mode.is_visual() && args.iter().any(|arg| arg == EXPORT_SNAPSHOTS);
    args.retain(|arg| !export || arg != EXPORT_SNAPSHOTS);
    if (update || discover) && !job.mode.is_visual() {
        return Err("Only visual targets have captures".into());
    }

    let snapshot_output = text(SNAPSHOT_OUTPUT)
        .filter(|value| !value.is_empty())
        .map(|path| {
            // rules_js changes directory before starting the runner.
            text("JS_BINARY__EXECROOT")
                .map_or_else(PathBuf::new, PathBuf::from)
                .join(path)
        });
    if snapshot_output.is_some() && (!export || job.snapshots.is_none()) {
        return Err("Snapshot capture requires export mode and snapshot_dir".into());
    }
    let mut temporary_outputs = false;
    let outputs = match (
        &launch.action,
        &snapshot_output,
        env::var_os("TEST_UNDECLARED_OUTPUTS_DIR"),
    ) {
        (Action::Capture { output, .. }, ..) => output.join("artifacts"),
        (Action::Discover { .. }, ..) => directory.join("artifacts"),
        (Action::Test, Some(output), _) => output.join("artifacts"),
        (Action::Test, None, Some(output)) => std::path::absolute(PathBuf::from(output))?,
        (Action::Test, None, None) => {
            temporary_outputs = true;
            scratch::create_in(&env::temp_dir(), "vrt-artifacts-")?
        }
    };
    fs::create_dir_all(&outputs)?;

    let mut bazel = selection::Bazel::from_env(|name| env::var(name).ok())?;
    match &launch.action {
        Action::Capture { shard, .. } => bazel.shard = *shard,
        Action::Discover { .. } => bazel.shard = None,
        Action::Test if export && (bazel.shard.is_some() || bazel.filter.is_some()) => {
            return Err("Snapshot updates cannot be filtered or sharded by Bazel".into());
        }
        Action::Test => {}
    }
    let selectors = selection::arguments(job.mode.is_visual(), &args, &job.tests, &bazel)?;
    if let Some(file) = env::var_os("TEST_SHARD_STATUS_FILE").filter(|_| bazel.shard.is_some()) {
        fs::write(file, "")?;
    }

    // rules_js patches Node to keep host modules inside runfiles. A declared Node is
    // unpatched, and Playwright then skips symlinked specs, so give it real paths.
    let resolved = |file: PathBuf| -> Result<PathBuf> {
        if job.browser.is_none() {
            return Ok(file);
        }
        Ok(file
            .canonicalize()
            .map_err(|error| format!("{}: {error}", file.display()))?)
    };
    let test_files = job
        .tests
        .iter()
        .map(|test| resolved(inputs.join(test)))
        .collect::<Result<Vec<_>>>()?;
    let discovery_root = common_directory(&test_files).unwrap_or_else(|| inputs.to_path_buf());
    if export {
        let sources: BTreeMap<_, _> = test_files
            .iter()
            .zip(&job.tests)
            .map(|(file, test)| (file.strip_prefix(&discovery_root).unwrap_or(file), test))
            .collect();
        fs::write(
            outputs.join("snapshot-sources.json"),
            serde_json::to_vec(&sources)?,
        )?;
    }

    let workspace = inputs.join(&job.workspace);
    let test_root = match job.mode {
        Mode::Process => workspace.clone(),
        _ => inputs
            .join(&job.own_path)
            .parent()
            .ok_or("Job must be a runfile")?
            .to_path_buf(),
    };
    let harness = resolved(input(&job.harness).join("suite-config.js"))?;
    // The gallery's only spec is generated next to the config.
    let discovery_root = match (job.mode, harness.parent()) {
        (Mode::Visual, Some(directory)) => directory.to_path_buf(),
        _ => discovery_root,
    };
    // Bazel may create runfile directories while linking their files. Resolve a
    // file so every alias of a package has one identity.
    let test_package = resolved(input(&job.playwright.test).join("package.json"))?;
    let core_package = resolved(input(&job.playwright.core).join("package.json"))?;
    let core = core_package
        .parent()
        .ok_or("Playwright core has no directory")?
        .to_path_buf();

    let mut child_env = BTreeMap::<OsString, OsString>::new();
    let mut set = |name: &str, value: OsString| child_env.insert(name.into(), value);
    for name in job.env_names.iter().map(String::as_str).chain([
        "TEST_RUN_NUMBER",
        "TEST_RANDOM_SEED",
        "XML_OUTPUT_FILE",
    ]) {
        if let Some(value) = variable(name) {
            set(name, value);
        }
    }
    let mut node_options =
        text("NODE_OPTIONS").filter(|_| job.env_names.iter().any(|name| name == "NODE_OPTIONS"));
    if update || discover {
        let execroot = env::current_dir()?;
        node_options = node_options.map(|options| anchor_preloads(&options, &execroot));
        set("JS_BINARY__EXECROOT", execroot.into());
    }
    // The Node wrapper and rules_js patches read their configuration from these.
    for (name, value) in
        env::vars_os().filter(|(name, _)| name.to_string_lossy().starts_with("JS_BINARY__"))
    {
        set(&name.to_string_lossy(), value);
    }
    for name in ["HOME", "TMPDIR", "XDG_CACHE_HOME", "XDG_CONFIG_HOME"] {
        let path = directory.join(name.to_lowercase());
        fs::create_dir_all(&path)?;
        set(name, path.into());
    }
    // The isolated root deliberately omits locale archives.
    let locale = if launch.inside { "C" } else { "C.UTF-8" };
    for (name, value) in [
        ("CI", "1"),
        ("TZ", "UTC"),
        ("LANG", locale),
        ("LC_ALL", locale),
        ("PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD", "1"),
        ("RUNFILES_MANIFEST_FILE", ""),
        ("TEST_WORKSPACE", &job.workspace),
        ("BAZEL_WORKSPACE", &job.workspace),
        ("BAZEL_BINDIR", "."),
        // Contract with consumer specs and configs; docs/api.md lists it.
        ("VRT_MODE", job.mode.name()),
        ("VRT_EXECUTION", &job.executor),
        ("VRT_UPDATE", if update { "1" } else { "0" }),
    ] {
        set(name, value.into());
    }
    for (name, path) in [
        ("RUNFILES_DIR", inputs),
        ("RUNFILES", inputs),
        ("TEST_TMPDIR", directory),
        ("TEST_UNDECLARED_OUTPUTS_DIR", &outputs),
        ("VRT_INPUTS", inputs),
        ("VRT_OUTPUTS", &outputs),
    ] {
        set(name, path.into());
    }
    let mut chromium = None;
    let node = match &job.browser {
        Some(browser) => {
            if env::consts::OS != "linux"
                || env::consts::ARCH
                    != if browser.arch == "x64" {
                        "x86_64"
                    } else {
                        "aarch64"
                    }
            {
                return Err(format!(
                    "Browser runtime requires Linux {}; select a matching execution platform",
                    browser.arch
                )
                .into());
            }
            let root = input(&browser.root);
            // The loader and fontconfig skip missing directories, so a mis-staged
            // runtime would otherwise fall through to the worker's own files.
            let declared = |field: &str, path: &str| {
                let file = root.join(path);
                if file.exists() {
                    return Ok(file);
                }
                Err(format!(
                    "Browser runtime {field} is missing from its declared root: {path}"
                ))
            };
            let executable = declared("executable", &browser.executable)?;
            set(
                "FONTCONFIG_PATH",
                declared("fontconfig", &browser.fontconfig)?.into(),
            );
            let directories = browser
                .library_dirs
                .iter()
                .map(|path| declared("library_dirs", path))
                .collect::<std::result::Result<Vec<_>, _>>()?;
            // Inside, /lib is the runtime's, so the kernel already starts its loader.
            let executable = if launch.inside {
                executable
            } else {
                pinned::create(
                    &directory.join("chromium"),
                    &pinned::Pinned {
                        label: &browser.label,
                        root: &root,
                        loader: &browser.loader,
                        executable: &executable,
                        libraries: &directories,
                    },
                )?
            };
            set("VRT_CHROMIUM_EXECUTABLE", executable.clone().into());
            chromium = Some(executable);
            let search_path = if launch.inside {
                // The root's own lib is mounted at /lib; name the rest explicitly.
                env::join_paths([PathBuf::from("/lib")].into_iter().chain(directories))?
            } else {
                let linked = directory.join("libraries");
                libraries::create(&linked, &directories)?;
                linked.into()
            };
            set("LD_LIBRARY_PATH", search_path);
            if let Some(path) = &job.browsers_path {
                set("PLAYWRIGHT_BROWSERS_PATH", input(path).into());
            }
            let node = declared("node", &browser.node)?;
            set("JS_BINARY__NODE_BINARY", node.clone().into());
            node
        }
        None => {
            if job.mode != Mode::Process {
                set(
                    "PLAYWRIGHT_BROWSERS_PATH",
                    host_browsers(job, inputs, variable)?.into(),
                );
            }
            launch
                .node
                .clone()
                .ok_or("Host browser tests require --node")?
        }
    };
    let mut path = node
        .parent()
        .ok_or("Node has no directory")?
        .as_os_str()
        .to_owned();
    path.push(":/usr/bin:/bin");
    set("PATH", path);
    let hook = import_flag(&input(&job.hook));
    set(
        "NODE_OPTIONS",
        node_options
            .map_or(hook.clone(), |options| format!("{options} {hook}"))
            .into(),
    );
    let context_file = directory.join("run.json");
    set("VRT_RUN", context_file.clone().into());

    let baseline_inputs = job.baselines.as_ref().map(|path| workspace.join(path));
    let snapshot_inputs = job.snapshots.as_ref().map(|path| workspace.join(path));
    let reference = match &launch.action {
        Action::Capture { output, .. } => Some(output.join(REFERENCE)),
        _ => None,
    };
    if let Some(reference) = &reference {
        fs::create_dir_all(reference)?;
    }
    let hash = if update {
        Some(Hash {
            directory: baseline_inputs.clone(),
            output: outputs.join("baseline-before.json"),
        })
    } else {
        snapshot_output.as_ref().map(|output| Hash {
            directory: snapshot_inputs.clone(),
            output: output.join("baseline-before.json"),
        })
    };
    let app_url = match (&job.base_url, &job.base_url_env) {
        (Some(url), _) => Some(url.clone()),
        (None, Some(name)) => Some(
            text(name)
                .filter(|url| !url.is_empty())
                .ok_or_else(|| format!("{name} must name the remote application URL"))?,
        ),
        (None, None) => None,
    };
    let mut context = Context {
        version: crate::job::VERSION,
        mode: job.mode.name(),
        inputs,
        outputs: &outputs,
        cache: directory.join("server-cache"),
        test_root: test_root.clone(),
        discovery_root,
        test_files,
        modules: job.tests.iter().chain(&job.config).map(input).collect(),
        playwright_package: test_package.clone(),
        playwright_core: core,
        config: job.config.as_ref().map(input),
        matching: job.matching.as_ref().map(input),
        server: job.server.as_ref().map(input),
        shell: job.shell.as_ref().map(|shell| ShellContext {
            directory: input(&shell.directory),
            entry_point: &shell.entry_point,
            immutable: shell.immutable,
        }),
        chromium,
        chromium_sandbox: launch.inside,
        app_url,
        discover,
        catalog: match &launch.action {
            Action::Discover { output } => Some(output.clone()),
            Action::Capture {
                manifest: Some(manifest),
                ..
            } => Some(manifest.clone()),
            _ => job.manifest.as_ref().map(input),
        },
        update,
        baselines: reference.or(baseline_inputs),
        export_snapshots: export,
        snapshots: snapshot_inputs,
        hash,
    };
    if job.mode == Mode::Visual && context.catalog.is_none() {
        return Err("Gallery tests need a capture manifest".into());
    }

    // Bazel already bounds a test; a build action has no other limit.
    let deadline = env::var_os("TEST_TIMEOUT")
        .is_none()
        .then(|| Instant::now() + Duration::from_secs(job.timeout_seconds));
    let mut processes = Processes::new();
    let node_command = |script: &Path| {
        let mut command = Command::new(&node);
        command
            .arg(script)
            .current_dir(&test_root)
            .env_clear()
            .envs(&child_env);
        command.stdout(Stdio::piped()).stderr(Stdio::piped());
        command
    };
    let mut playwright = || -> Result<i32> {
        if context.app_url.is_none() && (context.server.is_some() || context.shell.is_some()) {
            fs::write(&context_file, serde_json::to_vec(&context)?)?;
            let command = node_command(&input(&job.server_entry));
            context.app_url = Some(start_server(&mut processes, command, deadline)?);
        }
        fs::write(&context_file, serde_json::to_vec(&context)?)?;
        let mut command = node_command(&test_package.with_file_name("cli.js"));
        command
            .arg("test")
            .arg("--config")
            .arg(&harness)
            .args(&selectors);
        command.envs(context.app_url.iter().map(|url| ("VRT_APP_URL", url)));
        let mut child = processes.spawn(&mut command)?;
        match processes.wait(&mut child, deadline)? {
            Some(status) => Ok(exit_code(status)),
            None if interrupted() => Err("Browser run interrupted".into()),
            None => Err(format!(
                "Browser run exceeded its {}s execution timeout",
                job.timeout_seconds
            )
            .into()),
        }
    };
    let result = playwright();
    let stopped = processes.stop();
    if interrupted() {
        if let Err(error) = result {
            eprintln!("Error: {error}");
        }
        return Ok(143);
    }
    let code = result?;
    stopped?;
    if code != 0 {
        eprintln!("VRT artifacts: {}", outputs.display());
        if matches!(launch.action, Action::Capture { .. }) {
            eprintln!(
                "Bazel discards a failed action's outputs; run the test target for its report and images."
            );
        }
        return Ok(code);
    }
    if temporary_outputs && !export {
        scratch::remove(&outputs)?;
    }
    Ok(0)
}

#[cfg(test)]
#[path = "run.test.rs"]
mod tests;
