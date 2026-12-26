# End-to-end tests

`web_e2e_test` runs ordinary Playwright specs against managed or existing application server.
Write clicks, navigation, form interactions, and assertions with `@playwright/test`.
No screenshot baseline or `.update` target required.

Use [aggregate Playwright UI](ui.md) to run one local UI session over split E2E targets using compiled inputs.
Rebuild/relaunch after source edits.

```ts
import { expect, test } from '@playwright/test';

test('saves a draft', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('textbox', { name: 'Title' }).fill('My draft');
  await page.getByRole('button', { name: 'Save' }).click();
  await expect(page.getByText('Draft saved')).toBeVisible();
});
```

## Setup

Compile `*.spec.ts` with strict typechecking and declare its runtime dependencies.
Pass resulting target and compiled server adapter to `web_e2e_test`:

```starlark
load("@rules_web_e2e//e2e:defs.bzl", "web_e2e_test")

web_e2e_test(
    name = "e2e_test",
    tests = ":compiled_specs",
    server = ":app_test_server",
)
```

For existing Playwright setup, pass `config = ":compiled_config"` instead of `server`.
Set `use.baseURL` and optional `webServer` in that config; Playwright starts and stops declared server.
Declare its executable and assets as data.
The Playwright config load resolves the URL; no separate config-reader process.
Built `shell` or existing URL also supported.
See [setup guide](getting-started.md) and [all attributes](api.md).
Runner selects emitted `*.spec.js`, excluding component/visual specs.
It supplies `baseURL` and `VRT_APP_URL`; use `page.goto('./')` to preserve server base path.
Most consumers need no Playwright config.
Pass optional compiled config for custom fixtures, timeouts, global setup, or E2E projects.

```sh
# After materializing the launcher in Getting started
cd examples/react
.web-e2e/run test //:e2e_test
.web-e2e/run test //:e2e_test --test_arg=--grep=save
```

Selection flags `--grep`, `--grep-invert`, `--project`, and `--shard` forwarded through `--test_arg`.
Use the [compiled config](api.md#optional-playwright-configuration) for other settings and reporters.
CLI config/reporter/output overrides and in-place snapshot updates are rejected.

## Snapshot updates

Host E2E, component, and process-owned targets can own snapshots:

```starlark
web_e2e_test(
    name = "e2e_test",
    tests = ":compiled_specs",
    config = ":compiled_config",
    snapshot_dir = "snapshots",
    snapshots = glob(["snapshots/**"], allow_empty = True),
)
```

```sh
bazel run //path:e2e_test.update
bazel run //path:e2e_test.update --@rules_web_e2e//:snapshot_filter=checkout
bazel test //path:e2e_test
```

`snapshot_dir` package-relative; define update targets in consuming workspace.
Targets in dependency repositories get no `.update` target, since their sources are read-only.
Normal tests read declared `snapshots`.
`.update` uses the host browser and shell environment at `bazel run` time and merges captured files into `snapshot_dir`.
Building alone never runs capture or changes sources.
Missing/mismatched baselines fail normal tests.
Failed or empty captures apply nothing.
Filtered updates preserve unselected files, and undeclared files already in `snapshot_dir` survive an update instead of blocking it.
Declare entire snapshot directory in `snapshots` so normal tests read every baseline.
Edits during capture block application.
Use separate directories per target.
Updates share VRT lock and change checks; directory updates are not atomic.
Review diffs before committing.

Capture runs locally on every `bazel run`.
`--@rules_web_e2e//:snapshot_refresh=<value>` remains accepted and is forwarded to the runner.
Selection belongs in `snapshot_filter` or target `args`, not arguments after `--`.
For inherited browser installation, export `PLAYWRIGHT_BROWSERS_PATH` in the shell environment (or pass `--action_env=PLAYWRIGHT_BROWSERS_PATH` when running tests).

Layout: `default/<compiled-spec-path>-snapshots/<snapshot-name>`, or `project-<URL-encoded-project-name>/...` for configured projects.
Screenshot names retain Playwright's platform suffix.
Managed paths override caller snapshot templates, including screenshot/ARIA matcher templates.
Existing custom layouts need migration.
No source filename guessing or consumer-specific paths.

For export only, use `bazel test //path:e2e_test --test_arg=--export-snapshots`.
Captures stay under `test.outputs/snapshots/` using same layout.
`snapshot-sources.json` maps compiled spec paths to declared runfiles paths.
Export alone never applies files.
`snapshot_dir` optional for export.

Isolated browser tests support export only.
Visual targets retain full-suite `.update` and `baseline_dir`; they reject snapshot export and `snapshot_dir`.

No matching tests fail by default.
Visual targets keep their separate full-capture policy.
See [the example BUILD file](../examples/react/BUILD.bazel).

## Execution and larger applications

```mermaid
flowchart LR
  Target[Bazel E2E target] --> Inputs[Declared server, app, specs and fixtures]
  Inputs --> Runtime[Shared browser runtime]
  Runtime --> Server[Consumer server adapter]
  Runtime --> Tests[Native Playwright Test]
  Tests --> Browser[Host Chromium]
  Browser -->|Allowed fixture endpoint| Server
  Tests --> Results[JUnit, failure screenshots and traces]
```

Server adapter can coordinate existing dev server and local test services, returning one ready frontend URL and cleanup callback.
UI shells, provider setup, route registries, and framework conventions remain in consuming repository.
Page objects and `test.extend` fixtures work normally.
Prefer `page.route` or local fixture APIs for deterministic data; declare any authentication state files in `data`.
Keep credentials in explicitly declared environment variables rather than checked-in state.
VRT uses separate offline Linux actions.

Host E2E uses caller execution policy and Bazel test caching by default.
It requires a provisioned host browser, not Docker; see [host setup](host-browsers.md).
Server processes and browser resources cleaned up after completion.
Failures return nonzero status and preserve JUnit, screenshots, and traces in Bazel's undeclared outputs.
Host test processes, custom servers, and setup scripts follow Bazel's sandbox and network policy.
Callers that need external network access must add `requires-network`; callers that need unsandboxed execution must add `no-sandbox`.
Remote endpoints are caller-owned; automatic backend provisioning and authentication conventions remain consumer responsibilities.

## Result caching

Tests use normal Bazel caching.
Unchanged inputs reuse passing results.
Execution restrictions are caller-owned, independently of result caching.
Non-hermetic suites must set `tags = ["external", "no-cache"]` at the callsite to force execution and disable cache storage.
`no-cache` alone does not prevent local test-result reuse.

```starlark
load("@rules_web_e2e//playwright:browser.bzl", "playwright_browser_installation")

playwright_browser_installation(
    name = "browsers",
    chromium = "@rules_browsers_chrome_linux//:info",
    ffmpeg = ":downloaded_ffmpeg",
    playwright = ":playwright",
)

web_e2e_test(
    name = "local_e2e_test",
    tests = ":compiled_specs",
    server = ":app_test_server",
    playwright = ":playwright",
    host_browsers = ":browsers",
    data = [":mock_fixtures"],
)
```

Use caller-pinned browser downloads; see [browser provisioning](host-browsers.md#assemble-an-existing-browser-download).
Declare specs, app assets, servers, mocks, fixtures, and browser files.
Mock external services, including calls from Node setup/server code.
Reject unexpected requests.

Caching assumes results depend on declared inputs plus a controlled host environment.
Rules cannot verify mocks or browser pinning.
Explicit `PLAYWRIGHT_BROWSERS_PATH` prevents implicit browser inheritance; it does not prove browser files declared.
Live URLs hidden in config remain undeclared inputs.

Host-browser tests do not opt out of remote execution or Bazel sandboxing.
After host OS/library changes, force execution with `--cache_test_results=no`.
Caller `external` tags force fresh tests; `no-cache` and `no-remote-cache` restrict cache storage.

## Test selection

Public browser and visual test macros do not add `manual`.
Tests participate in wildcard patterns and test suites by default.
Callers that provision browsers or services in a separate workflow can opt out with `tags = ["manual"]` and select those targets explicitly.
This selection policy is independent of caching and `execution`; capture and update helpers remain manual.

Platform validators, Linux tools, and browser presets do not use `manual` to hide platform variants.
Platform validation uses compatibility constraints; Linux tools use their architecture transition.
Analysis fixtures and host-browser integration tests that need explicit selection set `manual` at their callsites.

Host-browser and process-owned tests do not add execution restrictions.
Declare browser executables and select compatible execution platforms with the required OS libraries and sandbox support.
Callers that require a local host must add `no-remote-exec` themselves.
Cache restrictions are also caller-owned: declare browser artifacts and control the host environment for shared result reuse, or supply cache opt-out tags.
Neither mode adds `requires-network` or `no-sandbox`.
The isolated local Linux backend retains its execution constraints because it provides its own namespace sandbox.

## Runtime-only inputs

`runtime_only` defaults to `True`, keeping source/type/debug files out of compiled `tests`, `config`, `server`, and `matching` runfiles.
Set it to `False` to restore unfiltered compiled inputs, including sources and maps used for debugging.
The option applies to the shared browser rules, independently of cache policy.

```starlark
web_e2e_test(
    name = "e2e_test",
    tests = ":compiled_specs",
    config = ":compiled_config",
    runtime_only = False,  # Retain source/debug inputs for this suite.
)
```

This excludes individual `.ts`, `.tsx`, `.mts`, `.cts`, `.map`, and `.tsbuildinfo` files owned by the test target's repository, including TypeScript declarations.
Emitted JavaScript, runtime assets, and their runfile aliases remain.
Directory artifacts owned by the test's repository are copied without `*.map` files, including nested maps, while preserving their runfiles paths and aliases.
This also applies to built `browser_shell` assets.
Other files within directories are preserved.
A map-only change may rerun the copy action without invalidating the browser result when the projected contents are identical.
Other repositories' files, npm packages under `node_modules`, browser/runtime packages, explicit `data`, and snapshot inputs are not filtered.
npm package trees retain their original artifact paths so Node can resolve imports from real compiled-file paths without relying on previously materialized build outputs.
Explicit `data` wins when the same directory also appears in compiled inputs.
Declare a source file or map in `data` if the test intentionally reads it.

When result caching is enabled, erased type edits or source-map changes can reuse passing browser results if all runtime inputs remain identical.
Upstream build actions may still run.
Changes that affect emitted JavaScript must invalidate results.
Keep separate typecheck targets enabled; runtime filtering does not validate types.
Excluding maps can also remove mapped stack traces for those modules, so set `runtime_only = False` when source-level debugging is required.

This option does not enable caching, make a live service deterministic, or change execution/network policy.
See the caching contract above.

## Existing application URLs

Choose exactly one endpoint source: `server`, `shell`, `base_url`, or `base_url_env`.
For deployed app, replace server attributes:

```starlark
web_e2e_test(
    name = "deployed_test",
    base_url_env = "TEST_APP_URL",
    tests = ":compiled_specs",
)
```

```sh
bazel test //path:deployed_test --test_env=TEST_APP_URL=https://preview.example.test/app/
```

`base_url_env` explicitly inherits that one variable; unset or empty value fails.
For fixed endpoint use `base_url = "https://preview.example.test/app/"`.
HTTP(S) paths and queries preserved; credentials, fragments, and wildcard hosts rejected.
Use `page.goto('./')` to retain base path.

Runner starts no app process, performs no provisioning or health-check login, and never stops endpoint.
Specs or consumer setup own readiness and auth.
Browser traffic originates on runner host, which must have required DNS/VPN access.
E2E does not enforce origin allowlist.
Supply credentials through declared environment or private generated inputs.

Version-matched host browser, staged specs, clean environment, and artifacts shared with local E2E.
Live data and remote deployments are external inputs: add `tags = ["external", "no-cache", "requires-network"]` to these tests.
They do not promise reproducible application state.
VRT fixtures must run inside their Linux action; deployed URLs belong in host E2E.

`//:remote_integration_test` in React example starts independent fixture on random port and verifies base paths, interactions, host-network access and caller-owned server lifetime.
CI needs no public test site.

## Interaction-driven visual tests

Use `visual_test` from `@rules_web_e2e//vrt:defs.bzl` for ordinary Playwright specs that click around and call `expect(page).toHaveScreenshot('saved.png')`.
Pass compiled specs, config (or server/shell/URL), matching policy, and baseline inputs.
`bazel run //:visual_test.update` replaces baselines only after full suite succeeds.
[native example](../examples/react/native.visual.spec.ts) exercises this path.

VRT requires declared `browser` and action-local fixture services.
See [actiond execution](actiond.md); external origin exceptions unsupported.

## Suite selection belongs to Bazel

Explicit `testMatch`, `testIgnore`, and `testDir` settings rejected at config and project level.
Declare preselected compiled specs through `tests`.
Projects can vary execution settings (such as viewport) over that same suite.
For independent suites, use separate targets and configs without discovery filters:

```starlark
web_e2e_test(name = "auth_test", tests = ":compiled_auth_specs", config = ":config")
web_e2e_test(name = "app_test", tests = ":compiled_app_specs", config = ":config")
```

If authentication setup rather than test suite, put it in app-suite fixture.
Bazel tests do not order other tests or consume their mutable outputs.
Declare hermetically generated static fixture files through `data` instead.

## Process-owned tests

Use `browser_process_test` from `@rules_web_e2e//e2e:defs.bzl` for compiled Playwright specs that launch their own Electron app or persistent browser process.
Pass compiled `tests`, optional compiled `config`, and executable runfiles in `data`.
Rule does not provision Chromium, discover application URL, or override native launch settings.
Caller owns executable selection and any native Playwright `webServer` setup.
It host execution, not sandboxed browser mode.

Bazel still owns spec selection, timeouts, output reports, and scratch cleanup.
Fixtures must close their browser/context during normal teardown.
Runner snapshots descendant process groups before timeout/cancellation, terminates them, and waits before deleting scratch.
Host process suites read `/proc` on Linux and require `/bin/ps` on macOS.
Callers remain responsible for processes that reparent themselves before cleanup.
Do not set `testDir`, `testMatch`, or `testIgnore` in compiled config.
`browser`, `server`, `shell`, and base-URL rule options not supported; use `web_e2e_test` for managed browser/server execution.
Process-owned suites run with runfiles workspace as their working directory, so `$(rootpath ...)` values in declared environment variables resolve without depending on config package's location.
Runtime `data` stays in runfiles; native executables not copied into test package.

## Bazel selection

Set `shard_count` on the test target.
Bazel shard indices map to Playwright shards.
Use `bazel test --test_filter=<regex>` to select test names.
Do not combine it with `--test_arg=--grep`; do not combine Bazel sharding with `--test_arg=--shard`.
Snapshot updates require the full baseline set.
JUnit goes to Bazel’s `test.xml`.

Bazel test deadlines use `timeout` or `--test_timeout`.
The runtime adds no second whole-suite timer under `bazel test`.
Playwright still owns per-test timeouts.
`execution_timeout_seconds` bounds capture actions and standalone invocations.

Host `.update` runs capture locally at `bazel run` time into a temporary directory and merges captured files into `snapshot_dir` in place under the update lock.
Filtered updates keep unselected files (and any undeclared files already in `snapshot_dir`) untouched.
