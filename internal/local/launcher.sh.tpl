#!/bin/bash
set -euo pipefail
if (( BASH_VERSINFO[0] < 4 )); then
  echo "Local browser execution requires Bash 4+ (found ${BASH_VERSION:-unknown})." >&2
  exit 1
fi
case "$OSTYPE:$HOSTTYPE:%{arch}" in
  linux*:x86_64:x64|linux*:aarch64:arm64) ;;
  *) echo 'Local browser execution requires a matching Linux %{arch} host; use actiond for VM execution.' >&2; exit 1 ;;
esac
if [[ -z "${RUNFILES_DIR:-}" ]]; then
  if [[ -n "${TEST_SRCDIR:-}" && -d "$TEST_SRCDIR" ]]; then
    RUNFILES_DIR="$TEST_SRCDIR"
  elif [[ -d "$0.runfiles" ]]; then
    RUNFILES_DIR="$0.runfiles"
  fi
fi
[[ -n "${RUNFILES_DIR:-}" && -d "$RUNFILES_DIR" ]] || {
  echo 'Local browser execution requires directory runfiles' >&2; exit 1;
}
runfiles=$(cd "$RUNFILES_DIR" && pwd -P)
export RUNFILES_DIR="$runfiles"
lookup="$runfiles/%{lookup_runfile}"
cut() { "$lookup" cut "$@"; }
grep() { "$lookup" grep "$@"; }
sed() { "$lookup" sed "$@"; }
tr() { "$lookup" tr "$@"; }
uname() { "$lookup" uname "$@"; }
RULES_SHELL_RUNFILES_USE_AWK=0
unset AWK
source "$runfiles/bazel_tools/tools/bash/runfiles/runfiles.bash"
runfiles_export_envvars
bwrap=$(rlocation '%{bwrap}' '')
if ! "$bwrap" --unshare-all --uid 1000 --gid 1000 --die-with-parent --ro-bind "$lookup" /toybox /toybox true; then
  echo 'Local browser execution needs unprivileged user, mount, PID, and network namespaces. Check kernel/AppArmor policy; see docs/local-linux.md. No host fallback is used.' >&2
  exit 1
fi
root=$(rlocation '%{root}' '')
manifest=$(rlocation '%{mounts}' '')
if [[ '%{mode}' == test ]]; then
  output=${TEST_UNDECLARED_OUTPUTS_DIR:?Run browser tests with bazel test}
else
  output=${1:?Capture output directory required}
  shift
fi
"$lookup" mkdir -p "$output"
output=$(cd "$output" && pwd -P)
report_args=()
if [[ -n "${XML_OUTPUT_FILE:-}" ]]; then
  reports=$(cd "${XML_OUTPUT_FILE%/*}" && pwd -P)
  report_args+=(--bind "$reports" /reports --setenv XML_OUTPUT_FILE "/reports/${XML_OUTPUT_FILE##*/}")
fi
for key in TEST_TOTAL_SHARDS TEST_SHARD_INDEX TEST_RANDOM_SEED TEST_RUN_NUMBER TESTBRIDGE_TEST_ONLY TEST_TIMEOUT; do
  if [[ -n "${!key:-}" ]]; then report_args+=(--setenv "$key" "${!key}"); fi
done
if [[ -n "${TEST_SHARD_STATUS_FILE:-}" ]]; then
  shards=$(cd "${TEST_SHARD_STATUS_FILE%/*}" && pwd -P)
  report_args+=(--bind "$shards" /shards --setenv TEST_SHARD_STATUS_FILE "/shards/${TEST_SHARD_STATUS_FILE##*/}")
fi
# Deduplicate mounts with last-wins semantics while preserving first-insertion
# order, matching the Starlark dict previously serialized at analysis time.
declare -A mount_kind=()
declare -A mount_source=()
mount_order=()
while IFS= read -r kind; do
  if ! IFS= read -r scope || ! IFS= read -r source || ! IFS= read -r destination; then
    echo "Malformed local browser mount manifest: $manifest" >&2
    exit 1
  fi
  case "$kind" in
    file|link|alias) ;;
    *) echo "Invalid local browser mount kind '$kind' in $manifest" >&2; exit 1 ;;
  esac
  case "$scope" in
    0) ;;
    S) source="%{workspace}/$source" ;;
    D) destination="/runfiles/%{workspace}/$destination" ;;
    SD) source="%{workspace}/$source"; destination="/runfiles/%{workspace}/$destination" ;;
    *) echo "Invalid local browser mount scope '$scope' in $manifest" >&2; exit 1 ;;
  esac
  if [[ -z "${mount_kind[$destination]+x}" ]]; then
    mount_order+=("$destination")
  fi
  mount_kind[$destination]=$kind
  mount_source[$destination]=$source
done < "$manifest"
# Bubblewrap reads NUL-delimited arguments from an fd, avoiding argv limits.
# Each mount comes from a declared File or a standard Bazel runfiles symlink.
exec 3< <(
  if [[ -f "$runfiles/_repo_mapping" ]]; then
    printf '%s\0' --ro-bind "$runfiles/_repo_mapping" /runfiles/_repo_mapping
  fi
  for destination in "${mount_order[@]}"; do
    kind="${mount_kind[$destination]}"
    source="${mount_source[$destination]}"
    case "$kind" in
      file) printf '%s\0' --ro-bind "$runfiles/$source" "$destination" ;;
      link) printf '%s\0' --symlink "$("$lookup" readlink "$runfiles/$source")" "$destination" ;;
      alias) printf '%s\0' --symlink "/runfiles/$source" "$destination" ;;
      *) echo "Invalid local browser mount kind '$kind' in $manifest" >&2; exit 1 ;;
    esac
  done
)
args=(--unshare-all --uid 1000 --gid 1000 --hostname bazel-browser
  --die-with-parent --new-session --cap-drop ALL
  --proc /proc --dev /dev --tmpfs /tmp --dir /tmp/home
  --args 3 --ro-bind "$root/lib" /lib --symlink lib /lib64
  --ro-bind "$root/bin" /bin --symlink /bin /usr/bin
  --bind "$output" /outputs
  --clearenv --setenv PATH /bin --setenv HOME /tmp/home --setenv USER test
  --setenv LANG C --setenv LC_ALL C --setenv TZ UTC --setenv TMPDIR /tmp
  --setenv LD_LIBRARY_PATH /lib --setenv RUNFILES_DIR /runfiles
  --setenv TEST_SRCDIR /runfiles --setenv TEST_WORKSPACE "${TEST_WORKSPACE:-_main}"
  --setenv TEST_TMPDIR /tmp --setenv TEST_UNDECLARED_OUTPUTS_DIR /outputs
  --setenv JS_BINARY__EXECROOT /execroot
  --chdir /execroot)
if [[ '%{mode}' == capture ]]; then set -- /outputs "$@"; fi
exec "$bwrap" "${args[@]}" "${report_args[@]}" "/runfiles/%{root}/%{node}" "/runfiles/%{bootstrap}" "/runfiles/%{job}" "$@"
