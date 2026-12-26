use std::fs;

use super::*;

#[test]
fn only_the_worker_root_is_accepted() {
    let root = scratch::create("worker-root-").unwrap();
    fs::create_dir(root.join("bin")).unwrap();
    assert!(require_worker(&root).is_err());
    fs::write(root.join("bin/bash"), "").unwrap();
    require_worker(&root).unwrap();
    fs::write(root.join("bin/sh"), "").unwrap();
    assert!(require_worker(&root).is_err());
    scratch::remove(&root).unwrap();
}

/// This test runs on an ordinary host, as a capture does when Bazel has no worker.
#[test]
fn worker_actions_fail_on_a_host_without_writing_output() {
    let root = scratch::create("worker-action-").unwrap();
    fs::write(
        root.join("job.json"),
        r#"{
            "version": 1, "self": "job.json", "workspace": "_main", "mode": "visual",
            "executor": "actiond", "isolation": "worker",
            "playwright": {"test": "test", "core": "core"},
            "harness": "harness", "hook": "hook", "serverEntry": "server",
            "tests": [], "envNames": [], "timeoutSeconds": 1
        }"#,
    )
    .unwrap();
    let output = root.join("results");
    for action in ["capture", "discover"] {
        let launch = Launch::parse(
            Path::new("launcher"),
            [
                format!("--runfiles={}", root.display()),
                "--job=job.json".into(),
                format!("--action={action}"),
                format!("--output={}", output.display()),
            ],
        )
        .unwrap();
        let error = start(&launch).unwrap_err().to_string();
        assert!(error.contains("only on an actiond worker"), "{error}");
        assert!(!output.exists());
    }
    scratch::remove(&root).unwrap();
}
