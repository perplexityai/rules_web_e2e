use super::*;

#[test]
fn only_execroot_relative_preloads_are_anchored() {
    assert_eq!(
        anchor_preloads(
            "--import=./bazel-out/a.js --require=./b.cjs --import=tsx --max-old-space-size=4096",
            Path::new("/execroot"),
        ),
        "--import=/execroot/bazel-out/a.js --require=/execroot/b.cjs --import=tsx --max-old-space-size=4096"
    );
}
