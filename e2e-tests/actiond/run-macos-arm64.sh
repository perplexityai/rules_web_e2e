#!/usr/bin/env bash
# Build and exercise VRT through a local Apple Virtualization Linux ARM64 VM.
set -euo pipefail
work=${1:?usage: run-macos-arm64.sh ABSOLUTE_WORK_DIRECTORY [--build-only]}
mode=${2:-}
[[ -z $mode || $mode == --build-only ]] || { echo 'Unknown option' >&2; exit 1; }
[[ $work = /* && $work != *' '* ]] || { echo 'Use an absolute work directory without spaces' >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
export ACTIOND_ARCH=arm64
bazel_bin=${ACTIOND_BAZEL:-bazelisk}
export ACTIOND_BAZEL="$bazel_bin"
command -v "$bazel_bin" >/dev/null
command -v node >/dev/null
if [[ $mode != --build-only ]]; then
  [[ $(uname -s)-$(uname -m) == Darwin-arm64 ]] || {
    echo 'VM execution requires an Apple Silicon Mac' >&2; exit 1;
  }
fi
bash "$here/prepare.sh" "$work"
node "$here/../run.ts" prepare "$work"
(
  cd "$work/actiond"
  flags=(--bes_backend= --remote_executor= --remote_cache= --spawn_strategy=local --jobs=2)
  flags+=("--downloader_config=$here/downloader.config")
  target=//cmd/darwin-actiond:darwin-actiond_macos_arm64
  if ! "$bazel_bin" --output_base="$work/worker-output" build "${flags[@]}" "$target" > "$work/worker-build.log" 2>&1; then
    echo "Worker build failed; see $work/worker-build.log" >&2
    tail -n 60 "$work/worker-build.log" >&2
    exit 1
  fi
  worker=$("$bazel_bin" --output_base="$work/worker-output" cquery "${flags[@]}" "$target" --output=starlark '--starlark:expr=providers(target)["DefaultInfo"].files_to_run.executable.path')
  cp -f "$worker" "$work/actiond-worker"
)
if [[ $mode == --build-only ]]; then
  if [[ $(uname -s) == Darwin ]]; then
    codesign --verify --strict "$work/actiond-worker"
  fi
  cd "$work/public"
  "$bazel_bin" --output_base="$work/public-bazel-output" build \
    //:actiond_native_test_capture //:actiond_native_test \
    //:actiond_gallery_test_capture //:actiond_gallery_test \
    --output_groups=inputs --jobs=2 \
    --extra_execution_platforms=@platforms//host:host,@rules_web_e2e//execution:actiond_linux_arm64
  exit 0
fi
# The upstream target signs the executable with the virtualization entitlement.
# Port 8980 must be free: do not accidentally test an unrelated worker.
node --input-type=module -e 'import net from "node:net"; const server = net.createServer(); server.on("error", error => { throw error }); server.listen(8980, "127.0.0.1", () => server.close())'
"$work/actiond-worker" serve-vm --root="$work/vm" --listen=127.0.0.1:8980 --memory-mib=6144 --cpus=2 --cas-image-size-mib=4096 > "$work/vm.log" 2>&1 &
worker_pid=$!
trap 'kill "$worker_pid" 2>/dev/null || true' EXIT
ready=false
for ((attempt=0; attempt<90; attempt++)); do
  kill -0 "$worker_pid" || { cat "$work/vm.log" >&2; exit 1; }
  if (echo > /dev/tcp/127.0.0.1/8980) 2>/dev/null; then ready=true; break; fi
  sleep 1
done
"$ready" || { cat "$work/vm.log" >&2; exit 1; }
node "$here/../vm.ts" "$work" grpc://127.0.0.1:8980
