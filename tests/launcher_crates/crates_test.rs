use serde::{Deserialize, Serialize};

#[derive(Debug, Deserialize, PartialEq, Serialize)]
struct Process {
    id: i32,
}

#[test]
fn builds_the_locked_crates_for_this_host() {
    // SAFETY: getpid has no preconditions.
    let process = Process { id: unsafe { libc::getpid() } };
    let json = serde_json::to_string(&process).unwrap();
    assert_eq!(json, format!("{{\"id\":{}}}", std::process::id()));
    assert_eq!(serde_json::from_str::<Process>(&json).unwrap(), process);
}
