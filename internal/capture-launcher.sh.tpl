#!/bin/bash
set -euo pipefail

# Resolve the Bazel runfiles tree, bootstrap the standard Bash runfiles library
# from its documented root-symlink location, and resolve all tools/inputs via runfiles.
if [[ -z "${RUNFILES_DIR:-}" ]]; then
  if [[ -n "${TEST_SRCDIR:-}" && -d "$TEST_SRCDIR" ]]; then
    RUNFILES_DIR="$TEST_SRCDIR"
  elif [[ -d "$0.runfiles" ]]; then
    RUNFILES_DIR="$0.runfiles"
  fi
fi
# Playwright discovery and the Node runner require a directory runfiles tree.
[[ -n "${RUNFILES_DIR:-}" && -d "$RUNFILES_DIR" ]] || {
  echo 'Browser capture requires directory runfiles' >&2
  exit 1
}
export RUNFILES_DIR="$(cd "$RUNFILES_DIR" && pwd)"
lookup="$RUNFILES_DIR/%{lookup_runfile}"
cut() { "$lookup" cut "$@"; }
grep() { "$lookup" grep "$@"; }
sed() { "$lookup" sed "$@"; }
tr() { "$lookup" tr "$@"; }
uname() { "$lookup" uname "$@"; }
RULES_SHELL_RUNFILES_USE_AWK=0
unset AWK
source "$RUNFILES_DIR/bazel_tools/tools/bash/runfiles/runfiles.bash"
runfiles_export_envvars
root="$(rlocation '%{runtime}' '')"
bootstrap="$(rlocation '%{bootstrap}' '')"
job="$(rlocation '%{job}' '')"
export LD_LIBRARY_PATH="%{library_path}"
exec "$root/%{node}" "$bootstrap" "$job" "$@"
