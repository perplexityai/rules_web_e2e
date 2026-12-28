#!/usr/bin/env bash
# Runs the module, BCR consumer and Linux browser preset checks on BuildBuddy Workflows.
set -euo pipefail

root=$PWD
work=$(mktemp -d)
{
  echo "common --downloader_config=$root/.github/bazel-downloader.config"
  echo 'build --remote_cache=grpcs://remote.buildbuddy.io --remote_cache_compression'
  # Only post-merge builds may write the cache that main reads.
  if [[ "${GIT_PR_NUMBER:-}" != 0 || "${GIT_BRANCH:-}" != main ]]; then
    echo 'build --remote_instance_name=pr'
  fi
} > "$work/bazelrc"

# BuildBuddy sets one output base for the whole run, so give each workspace its own.
bazel_in() {
  local directory=$1
  shift
  (cd "$root/$directory" && bazel "--bazelrc=$work/bazelrc" "--output_base=$work/${directory//[.\/]/_}" "$@")
}

# BuildBuddy saves the runner's disk for later runs, so leftover output bases would fill it.
clean_up() {
  local directory
  for directory in . bcr_test examples/preset; do
    bazel_in "$directory" shutdown || true
  done
  # Bazel makes some outputs read-only.
  chmod -R u+rwX "$work" || true
  rm -rf "$work" || echo "Could not delete $work" >&2
}
trap clean_up EXIT

bazel_in . build //...
bazel_in . test //... //tests/process:owned_test //tests/process:without_config_test //tests/process:timeout_contract_test
bazel_in . shutdown
bazel_in bcr_test build @rules_web_e2e//:distribution //...
bazel_in bcr_test test //...
bazel_in bcr_test test //... --config=launcher_from_source
bazel_in bcr_test shutdown
bazel_in examples/preset test //... --test_output=errors
