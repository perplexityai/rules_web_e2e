# Changelog

## Unreleased

### Breaking compatibility: preload VRT images

VRT no longer pulls images or authenticates to registries during execution.
Preload every image in the runtime manifest before testing or updating baselines.
Existing Ryuk containers must match the pinned image; unverifiable or mismatched
reapers fail without being stopped. See [setup](docs/api.md#vrt-image-manifest-and-ci-preloading).

### Breaking compatibility: host browser execution

`web_e2e_test` and `component_browser_test` now launch on the host. Provision a
version-matched browser and supply `PLAYWRIGHT_BROWSERS_PATH` before upgrading.
Remove their `network_origins`, `network_origins_env`, and `use.connectOptions`;
host browsers use host networking. Only VRT retains Testcontainers and image
requirements. See [consumer migration guidance](docs/host-browsers.md).

### Breaking compatibility: Playwright suite selection

Before upgrading, remove explicit `testDir`, `testMatch`, and `testIgnore` from
consumer Playwright configs **and every project**. These settings now fail with
an error instead of being silently overwritten, including empty filter arrays.
Select compiled specs through the Bazel target's `tests` attribute. Use separate
Bazel targets for independent suites and suite-owned fixtures for setup; see
[the migration examples](docs/e2e.md#suite-selection-belongs-to-bazel).

## 4.1.0 (2027-01-02)

## What's Changed
* ci: delete build files after BuildBuddy runs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/193
* build: bump buildifier_prebuilt to 10.3.0.2 by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/196


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v4.0.1...v4.1.0

## 4.0.1 (2026-12-27)

## What's Changed
* ci: release prebuilt launchers from launcher-v* tags by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/190
* fix: download a prebuilt launcher by default by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/192


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v4.0.0...v4.0.1

## 4.0.0 (2026-12-27)

## What's Changed
* ci: prefer the Bazel musl mirror for nested actiond worker builds by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/179
* test(platforms): accept package validation from validation output groups by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/178
* fix(deps): bump llvm to 0.8.28 for mirrored musl sources by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/177
* test(e2e): check public .update target instead of internal snapshot_capture by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/180
* test(platforms): give browser_runtime fixtures a minimal runtime layout by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/176
* test(platforms): require package validation as a validation action by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/181
* test(e2e): rely on browser_runtime's default loader for each arch by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/182
* test(platforms): drop direct job input assertion for VrtCapture by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/183
* test(e2e): load the deadline preload from runfiles by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/185
* ci: run Linux Bazel tests on BuildBuddy Workflows by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/184
* build: add Rust toolchain for the browser launcher by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/186
* feat: run browser tests through one native launcher by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/187
* docs: use neutral wording in changelog and tooling comments by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/188
* test(ui): run web_e2e_ui from an external module by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/189


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.12.0...v4.0.0

## 3.12.0 (2026-12-21)

## What's Changed
* feat(presets): expose rules_web_e2e_jammy_20260901 in MODULE.bazel by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/174


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.11.0...v3.12.0

## 3.11.0 (2026-12-07)

## What's Changed
* chore: format Starlark with shared buildifier settings by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/157
* chore: format sources with shared oxfmt settings by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/159
* test: split credential-bearing URLs in fixtures by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/160
* test: allow cold local browser runtime downloads by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/161
* ci: prefer responsive official Ubuntu mirrors by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/162
* chore(deps): update dependency bazel to v9.3.3 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/147
* chore(deps): update dependency lefthook to v2.2.4 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/148
* chore(deps): update dependency vite to v8.4.0 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/149
* chore(deps): update pnpm to v12.25.1 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/150
* chore(deps): update react by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/151
* chore(deps): update dependency tar to v8 [security] by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/163
* chore(deps): update bazel-contrib/setup-bazel action to v0.19.2 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/164
* chore(deps): update dependency node to v24.22.3 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/165
* chore(deps): update dependency tar to v8.0.4 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/166
* chore(deps): update bazel-contrib/publish-to-bcr action to v1.7.0 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/167


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.10.2...v3.11.0

## 3.10.2 (2026-11-17)

## What's Changed
* fix(runtime): disable font hinting in declared Chromium by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/153


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.10.1...v3.10.2

## 3.10.1 (2026-11-10)

## What's Changed
* ci: migrate CI back to GitHub Actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/142
* fix: resolve Playwright modules from declared test inputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/141
* chore(deps): update actions/setup-node digest to 2499707 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/134
* chore(deps): update bazel-contrib/.github action to v7.7.0 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/137
* chore(deps): update commitlint by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/135
* chore(deps): update dependency vite to v8.2.4 [security] by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/138
* chore(deps): update bazel-contrib/publish-to-bcr action to v1.6.0 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/145
* chore(deps): update bazel-contrib/setup-bazel action to v0.19.1 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/144
* chore(deps): pin dependencies by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/131
* chore(deps): update dependency @vitejs/plugin-react to v6.2.1 by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/136


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.10.0...v3.10.1

## 3.10.0 (2026-10-26)

## What's Changed
* ci: migrate CI to Buildkite by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/124
* ci: isolate caches and gate releases on main Buildkite checks by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/126
* fix(ci): smoke-test artifacts from one cross-build by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/127
* ci: smoke cross-built Windows worker artifacts by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/128
* docs: audit guides and complete public API reference by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/129
* build: configure Renovate dependency updates by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/130
* chore(deps): update actions/checkout digest to d23441a by @renovate[bot] in https://github.com/perplexityai/rules_web_e2e/pull/132
* feat(vrt): support per-visual forced-colors emulation by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/139

## New Contributors
* @renovate[bot] made their first contribution in https://github.com/perplexityai/rules_web_e2e/pull/132

**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.9.0...v3.10.0

## 3.9.0 (2026-10-09)

## What's Changed
* feat: prune source maps from browser input directories by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/114
* fix: let callers control browser test selection by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/116
* fix: preserve npm package paths in runtime inputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/117
* fix: allow remote caching for local browser tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/119
* fix: leave host browser execution restrictions to callers by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/120
* feat: aggregate E2E suites in local Playwright UI by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/121
* fix: resolve caller data paths in Playwright UI by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/122
* fix: build Playwright UI bundles as declared Bazel outputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/123


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.8.1...v3.9.0

## 3.8.1 (2026-10-08)

## What's Changed
* fix: scope development-only module dependencies by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/111
* fix: use Bazel inputs for local result caching by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/113


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.8.0...v3.8.1

## 3.8.0 (2026-10-06)

## What's Changed
* fix(vrt): guard baseline edits and concurrent updates by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/72
* fix(runtime): harden browser output and cleanup boundaries by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/74
* feat(e2e): support caller-owned browser processes by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/75
* feat: allow opt-in local caching for host browser tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/77
* feat(e2e): add generic snapshot export and update targets by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/76
* refactor: build suite harnesses as declared Bazel outputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/78
* refactor: prepare Playwright video helpers in Bazel actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/79
* fix: run amd64 visual comparisons as native Bazel tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/80
* docs: use caveman prose across guides and readmes by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/81
* refactor: use Bazel runfiles for capture actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/83
* refactor: run ARM64 visual comparisons as native Bazel tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/84
* refactor: compare snapshots directly from Bazel runfiles by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/86
* refactor: use bazel-lib for harness assembly and runfiles paths by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/87
* refactor: validate declared Playwright packages during build by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/88
* refactor: replace Python tools with TypeScript by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/89
* refactor: move runtime assembly into Bazel tool actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/90
* refactor: assemble browser presets with native Bazel inputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/91
* feat: support local Linux browser tests with declared runtimes by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/92
* fix: honor Bazel test selection and JUnit outputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/93
* refactor: run native browser tests in the launcher process by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/94
* refactor: use Bazel source writers for VRT updates by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/95
* refactor: make declared Playwright packages authoritative by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/96
* feat: accept declared gallery capture manifests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/97
* refactor: let Bazel own browser test deadlines by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/98
* refactor: merge snapshots with Bazel directory actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/99
* refactor: load config-only URLs inside Playwright by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/101
* refactor: capture screenshots directly into Bazel outputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/102
* build: keep tests out of production TypeScript targets by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/104
* refactor: use the BSD tar toolchain for archive compression by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/105
* refactor: generate suite environment mappings in Bazel by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/106
* refactor: reuse MIME data and native streams for built assets by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/107
* feat: use runtime-only browser inputs by default by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/109
* fix: assemble read-only browser runtimes without unused namespace tools by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/110


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.7.0...v3.8.0

## 3.7.0 (2026-10-01)

## What's Changed
* fix(browser): stage declared ffmpeg for isolated video by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/68
* feat(worker): expose supervisor config for forwarded clients by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/69


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.6.0...v3.7.0

## 3.6.0 (2026-09-30)

## What's Changed
* feat: add opt-in Linux host VRT execution by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/66


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.5.1...v3.6.0

## 3.5.1 (2026-09-30)

## What's Changed
* fix: scope worker identity to browser actions by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/64


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.5.0...v3.5.1

## 3.5.0 (2026-09-29)

## What's Changed
* fix(vrt): allow empty remote artifact trees by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/61
* feat: execute caller packages without runfile repair by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/63
* feat(worker): allow sizing actiond VM and CAS by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/56
* fix(runtime): bound remote VRT child lifetime by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/57
* fix(runtime): keep Chromium profile sockets under short temp root by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/58
* feat(vrt): support real pointer hover before capture by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/59


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.4.3...v3.5.0

## 3.4.3 (2026-09-29)

## What's Changed
* fix(runtime): clean read-only staged runfiles after passing tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/52


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.4.2...v3.4.3

## 3.4.2 (2026-09-22)

## What's Changed
* fix: make preset onboarding runnable end to end by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/50


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.4.1...v3.4.2

## 3.4.1 (2026-09-22)

## What's Changed
* fix: declare worker package import root by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/48


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.4.0...v3.4.1

## 3.4.0 (2026-09-22)

## What's Changed
* feat: add versioned Linux amd64 browser preset by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/45
* feat: add a pinned Linux actiond worker supervisor by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/46


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.3.1...v3.4.0

## 3.3.1 (2026-09-20)

## What's Changed
* fix: replace procps-ng with Toybox process probes by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/43


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.3.0...v3.3.1

## 3.3.0 (2026-09-17)

## What's Changed
* feat: accept declarative VRT matching options by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/41


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.2.0...v3.3.0

## 3.2.0 (2026-09-16)

## What's Changed
* fix: run VRT on all CI events by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/38
* feat: support local ARM64 VRT on macOS by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/40


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.1.0...v3.2.0

## 3.1.0 (2026-09-14)

## What's Changed
* test: prototype declared Chromium execution with actiond by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/27
* feat: run VRT with declared Linux browser inputs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/28
* feat: replace Testcontainers with actiond for VRT by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/29
* feat: run VRT without actiond rootfs mappings by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/31
* docs: remove obsolete actiond rootfs proposal references by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/32
* feat: replace OCI with public Chromium runtime helpers by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/35
* feat: support hermetic E2E and component tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/36
* fix: support Node 26 runtimes and preserve VRT JUnit by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/37


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v3.0.0...v3.1.0

## 3.0.0 (2026-09-13)

## What's Changed
* feat: expose runtime image manifest for CI preloading by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/19
* feat: support viewport capture for component visuals by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/18
* feat: scope Testcontainers to visual regression tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/21
* fix: use an available context for CI browser cache by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/25
* fix: reject native spec selection overrides by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/17
* fix: enforce preloaded VRT images and verified reaper reuse by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/26


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v2.0.0...v3.0.0

## 2.0.0 (2026-09-11)

## What's Changed
* docs: document public APIs and consumer setup by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/8
* feat: consume built browser specs and shells by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/11
* feat: support native Playwright configs and visual specs by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/13


**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/compare/v1.0.0...v2.0.0

## 1.0.0 (2026-09-10)

## What's Changed
* feat: scaffold Bazel builds and BCR publishing by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/1
* docs: plan OSS browser testing APIs and delivery by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/2
* feat: add configurable Playwright visual regression tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/3
* feat: add Playwright E2E, remote endpoints, and component mounting by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/4
* feat: add first-class component browser tests by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/5
* feat: generate VRT captures from visual modules by @longlho in https://github.com/perplexityai/rules_web_e2e/pull/6

## New Contributors
* @longlho made their first contribution in https://github.com/perplexityai/rules_web_e2e/pull/1

**Full Changelog**: https://github.com/perplexityai/rules_web_e2e/commits/v1.0.0

## Changelog

Release notes are maintained by Release Please.
