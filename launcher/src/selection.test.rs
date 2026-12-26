use super::*;

fn run(visual: bool, args: &[&str], bazel: &Bazel) -> Result<Vec<String>> {
    let args: Vec<_> = args.iter().map(|arg| arg.to_string()).collect();
    let tests = ["_main/pkg/checkout+(new).spec.js".to_owned()];
    arguments(visual, &args, &tests, bazel)
}

#[test]
fn selectors_match_compiled_and_source_locations_literally() {
    assert_eq!(
        run(false, &["pkg/checkout+(new).spec.tsx"], &Bazel::default()).unwrap(),
        ["pkg/checkout\\+\\(new\\)\\.spec\\.(?:js|ts|tsx)$"],
    );
    // A suffix must start at a path boundary.
    assert!(run(false, &["out+(new).spec.ts"], &Bazel::default()).is_err());
}

#[test]
fn managed_flags_are_rejected() {
    for arg in [
        "--config=other",
        "--update-snapshots",
        "--reporter=null",
        "--grep",
        "--grep=",
    ] {
        assert!(run(false, &[arg], &Bazel::default()).is_err(), "{arg}");
    }
    assert!(run(true, &["--grep=one"], &Bazel::default()).is_err());
}

#[test]
fn bazel_filter_and_shards_reach_every_mode_once() {
    let env = |name: &str| {
        Some(
            match name {
                "TEST_TOTAL_SHARDS" => "4",
                "TEST_SHARD_INDEX" => "3",
                "TESTBRIDGE_TEST_ONLY" => "pays",
                _ => return None,
            }
            .to_owned(),
        )
    };
    let bazel = Bazel::from_env(env).unwrap();
    for visual in [true, false] {
        assert_eq!(
            run(visual, &[], &bazel).unwrap(),
            ["--grep", "pays", "--shard=4/4"]
        );
    }
    assert!(run(false, &["--shard=1/2"], &bazel).is_err());
    assert!(run(false, &["--grep=x"], &bazel).is_err());
    let past_end = |name: &str| name.starts_with("TEST_").then(|| "4".to_owned());
    assert!(Bazel::from_env(past_end).is_err());
}
