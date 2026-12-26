//! Child process groups that never outlive the run.

use std::collections::HashSet;
use std::io;
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::process::{Child, Command, ExitStatus};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Receiver;
use std::thread::sleep;
use std::time::{Duration, Instant};

const POLL: Duration = Duration::from_millis(20);
const GRACE: Duration = Duration::from_secs(3);

static INTERRUPTED: AtomicBool = AtomicBool::new(false);

extern "C" fn interrupt(_: libc::c_int) {
    INTERRUPTED.store(true, Ordering::Relaxed);
}

pub fn interrupted() -> bool {
    INTERRUPTED.load(Ordering::Relaxed)
}

pub fn supervise() {
    // SAFETY: the handler only stores to an atomic; prctl takes plain integers.
    unsafe {
        let handler = interrupt as extern "C" fn(libc::c_int) as libc::sighandler_t;
        libc::signal(libc::SIGTERM, handler);
        libc::signal(libc::SIGINT, handler);
        // Processes orphaned by an exiting parent stay ours to find and stop.
        #[cfg(target_os = "linux")]
        libc::prctl(libc::PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0);
    }
}

struct Row {
    pid: i32,
    parent: i32,
    group: i32,
    zombie: bool,
}

#[cfg(target_os = "linux")]
fn table() -> io::Result<Vec<Row>> {
    let mut rows = Vec::new();
    for entry in std::fs::read_dir("/proc")? {
        let Some(pid) = entry?
            .file_name()
            .to_str()
            .and_then(|name| name.parse().ok())
        else {
            continue;
        };
        // A process may exit between the listing and the read.
        let Ok(stat) = std::fs::read_to_string(format!("/proc/{pid}/stat")) else {
            continue;
        };
        // The command name is parenthesized and may itself contain spaces or parentheses.
        let Some((_, fields)) = stat.rsplit_once(") ") else {
            continue;
        };
        let mut fields = fields.split(' ');
        let (Some(state), Some(parent), Some(group)) = (
            fields.next(),
            fields.next().and_then(|value| value.parse().ok()),
            fields.next().and_then(|value| value.parse().ok()),
        ) else {
            continue;
        };
        rows.push(Row {
            pid,
            parent,
            group,
            zombie: state == "Z",
        });
    }
    Ok(rows)
}

#[cfg(not(target_os = "linux"))]
fn table() -> io::Result<Vec<Row>> {
    let output = Command::new("/bin/ps")
        .args(["-axo", "pid=,ppid=,pgid=,stat="])
        .output()?;
    Ok(String::from_utf8_lossy(&output.stdout)
        .lines()
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            Some(Row {
                pid: fields.next()?.parse().ok()?,
                parent: fields.next()?.parse().ok()?,
                group: fields.next()?.parse().ok()?,
                zombie: fields.next()?.starts_with('Z'),
            })
        })
        .collect())
}

/// Every child runs in its own group, so the launcher's group is never signalled.
pub struct Processes {
    groups: HashSet<i32>,
    streams: Vec<Receiver<()>>,
}

impl Processes {
    pub fn new() -> Self {
        Self {
            groups: HashSet::new(),
            streams: Vec::new(),
        }
    }

    pub fn spawn(&mut self, command: &mut Command) -> io::Result<Child> {
        let mut child = command.process_group(0).spawn()?;
        self.groups.insert(child.id() as i32);
        if let Some(stdout) = child.stdout.take() {
            self.streams
                .push(crate::output::forward(stdout, io::stdout()));
        }
        if let Some(stderr) = child.stderr.take() {
            self.streams
                .push(crate::output::forward(stderr, io::stderr()));
        }
        Ok(child)
    }

    /// Browsers start their own groups; find them before their parents exit.
    fn discover(&mut self) -> io::Result<bool> {
        let rows = table()?;
        let mut owned = HashSet::from([std::process::id() as i32]);
        loop {
            let before = owned.len();
            owned.extend(
                rows.iter()
                    .filter(|row| owned.contains(&row.parent))
                    .map(|row| row.pid)
                    .collect::<Vec<_>>(),
            );
            if owned.len() == before {
                break;
            }
        }
        owned.remove(&(std::process::id() as i32));
        for row in rows.iter().filter(|row| owned.contains(&row.pid)) {
            // Only a group its own member leads belongs to this run.
            if owned.contains(&row.group) {
                self.groups.insert(row.group);
            }
        }
        Ok(rows
            .iter()
            .any(|row| !row.zombie && self.groups.contains(&row.group)))
    }

    fn signal(&self, signal: i32) {
        for group in &self.groups {
            // SAFETY: a group that already exited returns ESRCH.
            unsafe { libc::kill(-group, signal) };
        }
    }

    /// Wait for a child, stopping early on interruption or the deadline.
    pub fn wait(
        &mut self,
        child: &mut Child,
        deadline: Option<Instant>,
    ) -> io::Result<Option<ExitStatus>> {
        loop {
            if let Some(status) = child.try_wait()? {
                return Ok(Some(status));
            }
            if interrupted() || deadline.is_some_and(|deadline| Instant::now() >= deadline) {
                return Ok(None);
            }
            sleep(POLL);
        }
    }

    /// Stop everything this run started and drain its output.
    pub fn stop(&mut self) -> io::Result<()> {
        let mut alive = self.discover()?;
        for signal in [libc::SIGTERM, libc::SIGKILL] {
            if !alive {
                break;
            }
            self.signal(signal);
            let deadline = Instant::now() + GRACE;
            while alive && Instant::now() < deadline {
                sleep(POLL);
                reap();
                alive = self.discover()?;
            }
        }
        reap();
        // A descendant that left every known group could still hold a pipe open.
        let deadline = Instant::now() + Duration::from_secs(1);
        for stream in self.streams.drain(..) {
            let _ = stream.recv_timeout(deadline.saturating_duration_since(Instant::now()));
        }
        if alive {
            return Err(io::Error::other(
                "Browser process groups did not exit after SIGKILL",
            ));
        }
        Ok(())
    }
}

fn reap() {
    // SAFETY: a null status pointer discards the exit status.
    while unsafe { libc::waitpid(-1, std::ptr::null_mut(), libc::WNOHANG) } > 0 {}
}

pub fn exit_code(status: ExitStatus) -> i32 {
    status
        .code()
        .unwrap_or_else(|| 128 + status.signal().unwrap_or(0))
}
