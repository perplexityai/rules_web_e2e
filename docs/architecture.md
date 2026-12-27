# Architecture

Consumers build apps/specs and validate types.
Bazel prepares immutable harnesses and owns execution, caching, retries, shards, and deadlines.
Playwright owns fixtures, contexts, assertions, and screenshot comparison.

## Ownership

| Layer              | Owns                                                                                                   |
| ------------------ | ------------------------------------------------------------------------------------------------------ |
| Consumer           | Compiled specs/configs, built assets, servers, executables, fonts, fixtures, baselines, and typechecks |
| Bazel rules        | Runfiles, harnesses, runtime layouts, input platforms, actions, and test lifecycle                     |
| Rust launcher      | Isolation, server and Playwright processes, deadlines, scratch cleanup, and capture shard merging      |
| TypeScript runtime | Playwright config, fixture servers, package checks, reports, and guarded updates                       |
| Consumer CI        | Worker/browser provisioning, environment parity, scheduling, uploads, and baseline review              |

Frameworks, bundlers, providers, authentication, and deployment conventions stay in the consumer repository.
The launcher is a Rust binary, static on Linux and [prebuilt by default](dependencies.md#launcher-binary); browser runtime/build tools use TypeScript, rules_ts, and rules_js.

## Execution paths

```mermaid
flowchart TD
  Inputs[Compiled specs, configs, assets and runtime] --> Build[Bazel input and harness build]
  Build --> Host[Host or process-owned tests]
  Build --> Linux[Declared Linux browser]
  Linux --> Resolve[Executor toolchain and platform]
  Resolve --> VM[actiond worker VM]
  Resolve --> Local[Local Linux namespaces]
  Resolve --> RBE[Ordinary remote workers]
  VM --> Test[Native comparison or interaction test]
  Local --> Test
  RBE --> Test
  Host --> Reports[JUnit, traces and attachments]
  Test --> Reports
  Resolve --> Manifest[Gallery manifest action]
  Manifest --> Test
  Manifest --> Capture[Capture build actions, one per shard]
  Capture --> Update[Guarded local source update]
  Build --> UI[Aggregate compiled Playwright UI]
```

Each executor is a Bazel toolchain that supplies the launcher, its isolation, and any test tools the worker lacks.
Platforms from `browser_platform` accept only that toolchain type, so ordinary actions never run on browser workers.
Tests, manifests, and captures use the same platform and therefore the same worker properties.

| Executor  | Browser root                                                                                                              |
| --------- | ------------------------------------------------------------------------------------------------------------------------- |
| `actiond` | The worker VM supplies a closed root, so the launcher adds no namespace                                                   |
| `local`   | Bubblewrap mounts only declared inputs, with the runtime as `/lib`; missing namespaces are an error                       |
| `rbe`     | Bubblewrap when the worker allows namespaces; otherwise Chromium starts through the runtime's loader on the worker's root |

Host/process-owned tests inherit caller Bazel execution policy and host networking.
See [execution modes](api.md#execution-modes).

VRT comparison is a native Bazel test.
A gallery is listed once in a build action, and every test and capture shard selects its cases from that manifest.
Capture is a build action, with one action per shard and a merge step; `.update` applies successful, nonempty results with edit/concurrency checks.
Host suites can separately own snapshots and filtered updates.
No normal comparison writes source references.

## Built input boundary

`browser_shell` supplies one built asset directory, not producer/compiler runfiles.
Compiled spec/config targets supply defaults and runtime dependencies.
Default `runtime_only` filtering removes source/type/debug inputs while preserving npm packages and explicit `data`.
Browser tests do not request semantic `transitive_typecheck` outputs; consumers run those validation targets separately.

Declare ESM package markers, imports, generated CSS, executable permissions, and npm links.
The runner does not discover packages, repair dependency links, copy harness code, or rewrite executable layouts.
`playwright_runtime` must select physical packages matching consumer imports; a Bazel validation action checks versions, skipped only under `--norun_validations`.

Each target builds an immutable suite harness containing config, helpers, package metadata, and generated capture specs.
Runfiles resolve consumer paths across repositories.
Dynamic URLs, discovery, working snapshots, caches, and reports remain execution state.
Scratch cleanup retains failure artifacts.

Server adapters own readiness/teardown; config-only targets use native `webServer`.
Process-owned specs select and close their own executables.
Aggregate UI builds its own compiled bundle and shared config; it does not merge per-suite servers.

## Implementation map

- [Public API](api.md): rules, attributes, runtime descriptors, and TypeScript exports.
- [Shared macros](../internal/browser.bzl): inputs, harnesses, and execution selection.
- [Executors](../execution/toolchain.bzl) and [platforms](../execution/platforms.bzl): isolation, tools, and worker selection.
- [Declared execution](../internal/isolated.bzl): transitions, tests, manifests, and captures.
- [Job file](../internal/job.bzl): the contract between Bazel rules and the launcher.
- [UI aggregation](../internal/ui.bzl): compiled suite bundles.
- [Launcher](../launcher/src/main.rs): namespaces, processes, deadlines, merging, and cleanup.
- [Playwright config](../runtime/config.ts): projects, reporters, and matching.
- [Source updates](../internal/snapshots.bzl): snapshot capture and guarded writers.
