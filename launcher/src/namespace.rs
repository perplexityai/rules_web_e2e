//! Re-run the launcher in a root that contains only declared inputs.

use std::collections::HashMap;
use std::ffi::{OsStr, OsString};
use std::fs::{self, File};
use std::io::{Seek, Write};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::Result;
use crate::job::{Browser, Job, RunfilesEntry};
use crate::launch::{Action, Launch};

const UNSHARE: [&str; 10] = [
    "--unshare-user",
    "--unshare-ipc",
    "--unshare-net",
    "--unshare-uts",
    "--unshare-cgroup-try",
    "--uid",
    "1000",
    "--gid",
    "1000",
    "--die-with-parent",
];
const FORWARDED: [&str; 6] = [
    "TEST_TOTAL_SHARDS",
    "TEST_SHARD_INDEX",
    "TEST_RANDOM_SEED",
    "TEST_RUN_NUMBER",
    "TESTBRIDGE_TEST_ONLY",
    "TEST_TIMEOUT",
];

/// Where the namespace gets its process list.
#[derive(Clone, Copy)]
pub enum Processes {
    Own,
    /// Containers that mask parts of `/proc` refuse a new one, but allow a bind
    /// of theirs. The root stays closed; only the process IDs are shared.
    Worker,
}

impl Processes {
    fn arguments(self) -> &'static [&'static str] {
        match self {
            Self::Own => &["--unshare-pid", "--proc", "/proc"],
            Self::Worker => &["--bind", "/proc", "/proc"],
        }
    }
}

/// Whether this machine can create the namespaces, and Bubblewrap's reason if not.
pub fn probe(bwrap: &Path, processes: Processes) -> std::result::Result<Processes, String> {
    let launcher = std::env::current_exe().map_err(|error| error.to_string())?;
    let output = Command::new(bwrap)
        .args(UNSHARE)
        .args(processes.arguments())
        .args(["--dev", "/dev", "--ro-bind"])
        .arg(launcher)
        .args(["/launcher", "/launcher", "probe"])
        .stdin(Stdio::null())
        .output()
        .map_err(|error| error.to_string())?;
    if output.status.success() {
        return Ok(processes);
    }
    Err(String::from_utf8_lossy(&output.stderr).trim().to_owned())
}

struct Arguments(Vec<u8>);

impl Arguments {
    fn add<const N: usize>(&mut self, values: [&OsStr; N]) {
        for value in values {
            self.0.extend_from_slice(value.as_bytes());
            self.0.push(0);
        }
    }

    fn bind(&mut self, source: &Path, destination: &str) {
        self.add(["--ro-bind".as_ref(), source.as_ref(), destination.as_ref()]);
    }

    fn bind_writable(&mut self, source: &Path, destination: &str) {
        self.add(["--bind".as_ref(), source.as_ref(), destination.as_ref()]);
    }

    fn mount(&mut self, destination: &str, mount: &Mount) {
        match mount {
            Mount::Bind(source) => self.bind(source, destination),
            Mount::Link(target) => self.add(["--symlink".as_ref(), target, destination.as_ref()]),
        }
    }

    fn set(&mut self, name: &str, value: impl AsRef<OsStr>) {
        self.add(["--setenv".as_ref(), name.as_ref(), value.as_ref()]);
    }
}

/// An unnamed file that survives exec. `close_on_exec` is off by default.
fn memory_file(content: &[u8]) -> Result<File> {
    // SAFETY: the name is a NUL-terminated literal and the descriptor is owned below.
    let descriptor = unsafe { libc::syscall(libc::SYS_memfd_create, c"launcher".as_ptr(), 0) };
    if descriptor < 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    // SAFETY: memfd_create returned a new descriptor.
    let mut file = unsafe { File::from_raw_fd(descriptor as i32) };
    file.write_all(content)?;
    file.rewind()?;
    Ok(file)
}

enum Mount {
    Bind(PathBuf),
    Link(OsString),
}

/// Whether a sandbox staged this directory as links to files outside it.
fn is_linked(directory: &Path) -> Result<bool> {
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        let kind = entry.file_type()?;
        if (kind.is_symlink() && fs::read_link(entry.path())?.is_absolute())
            || (kind.is_dir() && is_linked(&entry.path())?)
        {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Mounts one path. The namespace hides the targets of a sandbox's links, so a
/// directory of them needs every file mounted from its target.
fn tree(source: &Path, destination: &str, put: &mut dyn FnMut(String, Mount)) -> Result<()> {
    // A link to a directory is already a single mountable tree.
    if !fs::symlink_metadata(source).is_ok_and(|metadata| metadata.is_dir()) || !is_linked(source)?
    {
        put(destination.into(), Mount::Bind(source.into()));
        return Ok(());
    }
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let destination = format!(
            "{destination}/{}",
            entry
                .file_name()
                .to_str()
                .ok_or("Expected a UTF-8 file name")?
        );
        match fs::read_link(entry.path()) {
            Ok(target) if target.is_relative() => put(destination, Mount::Link(target.into())),
            _ => tree(&entry.path(), &destination, put)?,
        }
    }
    Ok(())
}

fn mounts(job: &Job, runfiles: &Path) -> Result<Vec<(String, Mount)>> {
    let mut order = Vec::new();
    let mut mounts = HashMap::new();
    let mut put = |destination: String, mount: Mount| {
        // Explicit runfiles links win over a file at the same path.
        if mounts.insert(destination.clone(), mount).is_none() {
            order.push(destination);
        }
    };
    let mut stage = |entry: &RunfilesEntry, relative: String| -> Result<()> {
        let source = runfiles.join(&relative);
        let destination = format!("/runfiles/{relative}");
        if entry.link {
            put(destination, Mount::Link(fs::read_link(source)?.into()));
        } else {
            tree(&source, &destination, &mut put)?;
        }
        if let Some(exec) = &entry.exec {
            put(
                format!("/execroot/{exec}"),
                Mount::Link(format!("/runfiles/{relative}").into()),
            );
        }
        Ok(())
    };
    let within = |path: &str| match path.strip_prefix("../") {
        Some(external) => external.to_owned(),
        None => format!("{}/{path}", job.workspace),
    };
    for entry in &job.files {
        stage(entry, within(&entry.path))?;
    }
    for entry in &job.root_symlinks {
        stage(entry, entry.path.clone())?;
    }
    for entry in &job.symlinks {
        stage(entry, within(&entry.path))?;
    }
    Ok(order
        .into_iter()
        .map(|path| {
            let mount = mounts.remove(&path).unwrap();
            (path, mount)
        })
        .collect())
}

fn parent(file: &Path) -> Result<(PathBuf, String)> {
    let name = file
        .file_name()
        .ok_or("Expected a file path")?
        .to_string_lossy()
        .into_owned();
    let directory = file
        .parent()
        .filter(|path| !path.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    Ok((directory.canonicalize()?, name))
}

/// Replace this process with the same launch inside the namespace.
pub fn enter(
    launch: &Launch,
    job: &Job,
    browser: &Browser,
    bwrap: &Path,
    processes: Processes,
) -> Result<std::convert::Infallible> {
    let runfiles = launch.runfiles.canonicalize()?;
    let root = runfiles.join(&browser.root);
    let mut arguments = Arguments(Vec::new());
    let repository_mapping = runfiles.join("_repo_mapping");
    if repository_mapping.is_file() {
        arguments.bind(&repository_mapping, "/runfiles/_repo_mapping");
    }
    for (destination, mount) in mounts(job, &runfiles)? {
        arguments.mount(&destination, &mount);
    }
    let hosts = memory_file(b"127.0.0.1 localhost bazel-browser\n::1 localhost bazel-browser\n")?;
    let name_service = memory_file(b"hosts: files\n")?;
    for (file, destination) in [
        (&hosts, "/etc/hosts"),
        (&name_service, "/etc/nsswitch.conf"),
    ] {
        let descriptor = file.as_raw_fd().to_string();
        arguments.add([
            "--ro-bind-data".as_ref(),
            descriptor.as_ref(),
            destination.as_ref(),
        ]);
    }
    arguments.bind(&std::env::current_exe()?, "/launcher");
    tree(&root.join("lib"), "/lib", &mut |destination, mount| {
        arguments.mount(&destination, &mount)
    })?;
    arguments.add(["--symlink", "lib", "/lib64"].map(OsStr::new));
    tree(&root.join("bin"), "/bin", &mut |destination, mount| {
        arguments.mount(&destination, &mount)
    })?;
    arguments.add(["--symlink", "/bin", "/usr/bin"].map(OsStr::new));
    arguments.add(["--clearenv"].map(OsStr::new));
    for (name, value) in [
        ("PATH", "/bin"),
        ("HOME", "/tmp/home"),
        ("USER", "test"),
        ("LANG", "C"),
        ("LC_ALL", "C"),
        ("TZ", "UTC"),
        ("TMPDIR", "/tmp"),
        ("TEST_TMPDIR", "/tmp"),
        ("LD_LIBRARY_PATH", "/lib"),
        ("RUNFILES_DIR", "/runfiles"),
        ("TEST_SRCDIR", "/runfiles"),
        ("JS_BINARY__EXECROOT", "/execroot"),
    ] {
        arguments.set(name, value);
    }
    arguments.set("TEST_WORKSPACE", &job.workspace);
    for name in FORWARDED {
        if let Some(value) = std::env::var_os(name).filter(|value| !value.is_empty()) {
            arguments.set(name, value);
        }
    }

    let mut inner: Vec<OsString> = ["launch", "--inside", "--runfiles=/runfiles"]
        .map(Into::into)
        .into();
    inner.push(format!("--job=/runfiles/{}", job.own_path).into());
    match &launch.action {
        Action::Test => {
            let directory = std::env::var_os("TEST_UNDECLARED_OUTPUTS_DIR")
                .ok_or("Run browser tests with bazel test")?;
            fs::create_dir_all(&directory)?;
            arguments.bind_writable(&Path::new(&directory).canonicalize()?, "/outputs");
            for (variable, destination) in [
                ("XML_OUTPUT_FILE", "/reports"),
                ("TEST_SHARD_STATUS_FILE", "/shards"),
            ] {
                if let Some(file) = std::env::var_os(variable).filter(|value| !value.is_empty()) {
                    let (directory, name) = parent(Path::new(&file))?;
                    arguments.bind_writable(&directory, destination);
                    arguments.set(variable, format!("{destination}/{name}"));
                }
            }
            arguments.set("TEST_UNDECLARED_OUTPUTS_DIR", "/outputs");
        }
        Action::Capture {
            output: directory,
            manifest,
            shard,
        } => {
            fs::create_dir_all(directory)?;
            arguments.bind_writable(&directory.canonicalize()?, "/outputs");
            inner.extend(["--action=capture".into(), "--output=/outputs".into()]);
            if let Some(manifest) = manifest {
                arguments.bind(&manifest.canonicalize()?, "/manifest.json");
                inner.push("--manifest=/manifest.json".into());
            }
            if let Some((index, total)) = shard {
                inner.push(format!("--shard={index}/{total}").into());
            }
        }
        Action::Discover { output: file } => {
            let (directory, name) = parent(file)?;
            arguments.bind_writable(&directory, "/outputs");
            inner.extend([
                "--action=discover".into(),
                format!("--output=/outputs/{name}").into(),
            ]);
        }
    }
    inner.push("--".into());
    inner.extend(launch.args.iter().map(Into::into));

    // An argument file avoids argv limits for large runfiles trees.
    let arguments = memory_file(&arguments.0)?;
    let error = Command::new(bwrap)
        .args(UNSHARE)
        .args([
            "--hostname",
            "bazel-browser",
            "--new-session",
            "--cap-drop",
            "ALL",
        ])
        .args(processes.arguments())
        .args(["--dev", "/dev", "--tmpfs", "/tmp", "--dir", "/tmp/home"])
        .args([
            "--dir",
            "/execroot",
            "--args",
            &arguments.as_raw_fd().to_string(),
        ])
        .args(["--chdir", "/execroot", "/launcher"])
        .args(inner)
        .exec();
    Err(format!("{}: {error}", bwrap.display()).into())
}
