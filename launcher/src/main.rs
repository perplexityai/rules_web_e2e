//! Runs browser tests from one job file: isolation, server, Playwright, cleanup.

mod exec;
mod job;
mod launch;
mod libraries;
mod merge;
#[cfg(target_os = "linux")]
mod namespace;
mod output;
mod pinned;
mod process;
mod run;
mod scratch;
mod selection;

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use job::{Isolation, Job};
use launch::Launch;
#[cfg(target_os = "linux")]
use namespace::Processes;

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

/// Bazel can still run an action tagged `no-local` locally, so nothing else stops an
/// ordinary host from producing screenshots under the worker's cache key. The
/// pinned worker supplies Bash but no `/bin/sh`; ordinary hosts have both.
#[cfg(target_os = "linux")]
fn require_worker(root: &Path) -> Result<()> {
    if root.join("bin/bash").exists() && !root.join("bin/sh").exists() {
        return Ok(());
    }
    Err(
        "The actiond executor runs browsers only on an actiond worker, and this is an ordinary host. \
         Set --remote_executor and --strategy=VrtCapture=remote; see docs/actiond.md. \
         No host fallback is used."
            .into(),
    )
}

#[cfg(target_os = "linux")]
fn isolate(launch: &Launch, job: &Job) -> Result<()> {
    let required = match job.isolation {
        Isolation::Namespace => true,
        Isolation::Auto => false,
        Isolation::Worker => return require_worker(Path::new("/")),
        Isolation::Host => return Ok(()),
    };
    let (Some(browser), Some(bwrap)) = (&job.browser, &job.bwrap) else {
        return Err("Isolated browser jobs need a declared browser and Bubblewrap".into());
    };
    let bwrap = launch.runfiles.join(bwrap);
    let mut available = namespace::probe(&bwrap, Processes::Own);
    if available.is_err() && !required {
        available = namespace::probe(&bwrap, Processes::Worker);
    }
    match available {
        Ok(processes) => match namespace::enter(launch, job, browser, &bwrap, processes)? {},
        Err(reason) if required => Err(format!(
            "Local browser execution needs unprivileged user, mount, PID, and network namespaces. \
             Check kernel/AppArmor policy; see docs/local-linux.md. No host fallback is used. ({reason})"
        )
        .into()),
        Err(reason) => {
            eprintln!("This worker allows no user namespaces, so Node uses its glibc: {reason}");
            Ok(())
        }
    }
}

#[cfg(not(target_os = "linux"))]
fn isolate(_: &Launch, job: &Job) -> Result<()> {
    match job.isolation {
        Isolation::Host => Ok(()),
        _ => {
            Err("Declared browser runtimes run on Linux; select a Linux execution platform".into())
        }
    }
}

fn start(launch: &Launch) -> Result<i32> {
    let job: Job = job::read(&launch.job)?;
    if !launch.inside {
        isolate(launch, &job)?;
    }
    run::run(launch, &job)
}

fn dispatch() -> Result<i32> {
    let mut args = std::env::args_os();
    let program = PathBuf::from(args.next().ok_or("Missing program name")?);
    let beside = |suffix: &str| {
        let mut file = program.clone().into_os_string();
        file.push(suffix);
        PathBuf::from(file)
    };
    let exec_job = beside(".exec.json");
    if exec_job.exists() {
        return Err(exec::replace(&program, &exec_job, args));
    }
    let mut args = launch::utf8(args)?;
    // An action names its job. Unsandboxed, it could also see a test job left by an older build.
    if args.first().is_none_or(|command| command != "launch") && beside(".job.json").exists() {
        return start(&Launch::test(&program, args)?);
    }
    let command = if args.is_empty() {
        String::new()
    } else {
        args.remove(0)
    };
    match command.as_str() {
        "launch" => start(&Launch::parse(&program, args)?),
        "merge" => {
            let [output, shards @ ..] = args.as_slice() else {
                return Err("merge needs an output".into());
            };
            merge::merge(Path::new(output), shards)?;
            Ok(0)
        }
        // Reaching main proves that the namespace started.
        "probe" => Ok(0),
        _ => Err("Run this launcher through a rules_web_e2e target".into()),
    }
}

fn main() -> ExitCode {
    match dispatch() {
        Ok(code) => ExitCode::from(u8::try_from(code).unwrap_or(1)),
        Err(error) => {
            eprintln!("Error: {error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(all(test, target_os = "linux"))]
#[path = "main.test.rs"]
mod tests;
