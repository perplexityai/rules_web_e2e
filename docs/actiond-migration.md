# Actiond migration

Actiond replaced Testcontainers, Ryuk, image manifests, relay services, and preload jobs.
Browser/client packages, fixtures, and baselines remain caller-owned.

## Caller changes

- Select a [browser preset or custom runtime](browser-runtime.md) with `browser`.
- Use the [worker supervisor](worker-preset.md) or [manual setup](actiond.md).
- Preserve compiled specs/configs, built shells, matching, data, and baseline names.
- Declare fixture services and explicit environment values; origin exceptions and inherited environment are unsupported with declared browsers.
- Set `platform` for Linux ABI constraints and declare a [`browser_platform`](actiond.md#worker-and-bazel-configuration) for custom workers.
- Remove Docker preparation and network/image tags from the isolated lane.

Actiond supplies pinned glibc 2.39/Bash; caller artifacts execute unchanged.
Host tests still support deployed services.
Local Linux namespaces and ordinary remote workers are separate [execution choices](api.md#execution-modes).

## Upgrading from 3.x

The next major version selects where a browser runs through Bazel toolchains and execution platforms.
Register both in `MODULE.bazel` as shown in [executors and platforms](api.md#executors-and-platforms), then rename these attributes:

| 3.x                                                    | New                                                                   |
| ------------------------------------------------------ | --------------------------------------------------------------------- |
| `execution = "actiond"`                                | `executor = "@rules_web_e2e//execution:actiond"`                      |
| `execution = "local"`                                  | `executor = "@rules_web_e2e//execution:local"`                        |
| `execution = "rbe"`                                    | `executor = "@rules_web_e2e//execution:rbe"`                          |
| No `execution` (actiond)                               | First matching registered platform; set `executor` to require one     |
| `target_arch`                                          | `arch`                                                                |
| `target_platform`                                      | `platform`                                                            |
| `worker_sha256`                                        | `browser_platform` with an `actiond-worker-sha256` execution property |
| `host_vrt = True`                                      | The `local` executor; recapture and review baselines                  |
| `@rules_web_e2e//internal:linux_*` execution platforms | `@rules_web_e2e//execution:actiond_linux_*`                           |

Behavior also changes:

- Local execution requires namespaces and has no unrestricted host fallback.
- As in 3.x, the actiond executor fails without a worker instead of running on the host.
- A failed capture fails its build action and leaves no results directory.
- `shard_count` also splits `.update` captures.
- `network_origins` and `network_origins_env`, which already rejected every value, are removed.
- `<name>_runner`, `<name>_manifest`, and `<name>_capture` are reserved target names.

## Validation scope

[Production KVM CI](../.github/workflows/actiond-production.yaml) exercises public rules, isolation, failure artifacts, deadlines, retries, cancellation, and baseline protection.
[Apple Silicon evidence](macos-arm64-vrt.md) records local ARM64 VRT; CI cross-build/artifact smoke does not boot the macOS VM.

Cross-architecture pixel equivalence and complete downstream CI migrations are not established by repository checks.
See [consumer migration](host-browsers.md#consumer-migration).
