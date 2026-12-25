# Host browsers and VRT actions

| Target                   | Browser                                                                             | Network behavior                                             |
| ------------------------ | ----------------------------------------------------------------------------------- | ------------------------------------------------------------ |
| `web_e2e_test`           | Version-matched host Chromium                                                       | Host network                                                 |
| `component_browser_test` | Version-matched host Chromium                                                       | Host network                                                 |
| `visual_test`            | Declared Linux runtime; actiond by default, Linux amd64 host with `host_vrt = True` | Loopback in actiond/local mode; host network with `host_vrt` |
| `component_visual_test`  | Declared Linux runtime; actiond by default, Linux amd64 host with `host_vrt = True` | Loopback in actiond/local mode; host network with `host_vrt` |

VRT uses [actiond](actiond.md) by default; host interaction tests keep their existing browser setup.

On controlled Linux amd64 host, VRT can run without actiond by setting `host_vrt = True` on visual target and invoking ordinary `bazel test`.
Declared browser, Node, fonts, and fixtures remain Bazel inputs, while host supplies libc, Bash, and kernel behavior.
Bazel's local sandbox exposes declared inputs through links, which host mode accepts.
Treat CI image as part of screenshot environment and recapture baselines when switching execution modes.
This mode does not provide worker's VM isolation or its cross-host rendering contract.

## Hermetic E2E and component tests

Supply `browser` to run ordinary test's server, Playwright, and Chromium together in actiond Linux amd64 action.
Omit it for native host execution.

```starlark
web_e2e_test(
    name = "e2e_test",
    browser = ":linux_browser",
    server = ":fixture_server",
    tests = ":compiled_specs",
)
```

`component_browser_test` accepts same `browser` and `target_platform` attributes.
Reuse `linux_chromium_runtime` from VRT.
No host cache or `apt-get` setup needed.
Add `--strategy=TestRunner=remote,local` to [actiond configuration](actiond.md).
These native Bazel test actions: retries, `--runs_per_test`, and `--nocache_test_results` launch browser again.
Failures return nonzero test exit status; reports use standard Bazel test outputs.
Ordinary tests have no capture/update targets and do not update baselines.

Action has loopback-only networking and rejects inherited environment values.
Declare fixture assets, APIs, and fonts.
Native Playwright `webServer` and projects supported; browser channels, executable overrides, and headed mode not.
Live-service tests and native macOS coverage should retain host mode.

## Provision once, then test

Install Chromium with same Playwright version as `playwright_runtime.test` and `.core`, using consumer's locked package manager:

```sh
export PLAYWRIGHT_BROWSERS_PATH="$(pwd)/.playwright-browsers"
pnpm exec playwright install chromium
bazel test //path:e2e_test //path:component_test
```

Prepare Linux system dependencies in CI image/setup step (Playwright's `install --with-deps chromium` can do this where supported).
Tests do not download browsers or install system packages.
Existing cache with wrong browser revision fails with Playwright's missing-executable error.
Before host tests run, setup check launches each project's selected Chromium, validates its reported version against Playwright metadata, and closes it.
This also rejects stale binaries placed into newer revision's cache directory.
Do not use `0` for `PLAYWRIGHT_BROWSERS_PATH`; rules need explicit provisioned directory.

For a Bazel-managed cache, prefer `host_browsers = ":browsers"`.
The test and snapshot runner use the declared cache without consulting the shell for its path.
To select among installations, pass a `label_flag` as `host_browsers`:

```starlark
label_flag(
    name = "host_cache",
    build_setting_default = ":browsers",
)
```

With `host_browsers = ":host_cache"` in package `//app`, use `--//app:host_cache=//app:alternate_browsers` to select another cache.
Omit `host_browsers` to keep inheriting absolute `PLAYWRIGHT_BROWSERS_PATH` automatically.
Alternatively, declare browser artifacts in `data` and supply runfiles-relative path in target `env`.
Runner resolves that path against its original runfiles working directory before it resets fixture HOME/cache directories.
Browser files must include Chromium/headless shell and any FFmpeg binary required by suite.
Caller-owned Bazel browser repositories supported; these rules do not introduce another browser downloader or repository format.

Tests use caller-owned execution policy and [normal Bazel result caching](e2e.md#result-caching), including remote cache reuse.
Declare browser executables and select compatible execution platforms with their required OS libraries and sandbox support.
Add `no-remote-exec` at the callsite only when a suite requires a local host, such as an externally provisioned display or browser installation unavailable on remote workers.
Non-hermetic suites must opt out with caller tags such as `external` plus `no-cache`.
An externally provisioned host browser cache is an undeclared environmental input; such suites must opt out unless that environment is tracked in their cache key.
Bazel-provisioned browser artifacts make browser files declared inputs.
Reuse results only across compatible, controlled host environments.
Neither choice provides VRT's controlled OS/fonts rendering environment.

## Consumer migration

For AGI, keep existing host browser data and `PLAYWRIGHT_BROWSERS_PATH` wiring.
In shared component/page VRT wrappers, add `browser` pointing to `browser_runtime` built from caller's pinned packages and browser archive.
Preserve built galleries, custom configs, server executables, `data`, matching, and baseline directories.
VRT rule expands `$(rootpath ...)` in server environment JSON and configures inputs for Linux amd64.
Set `target_platform` when native toolchains need additional ABI constraints.
Remove Docker preparation, image manifests, and Docker/network tags from VRT lane; route it to actiond worker.

Existing VRT external-origin exceptions cannot carry over: vendor those assets or serve declared fixtures inside action.
Keep live external checks in host E2E targets.
Do not silently remove assertions or retain networked VRT fallback.

For FormatJS, editor keeps its Vite/StyleX bundle, matching, shell, and host interaction targets.
Its VRT change :

```starlark
component_visual_test(
    name = "visual_test",
    browser = ":linux_browser",
    target_platform = "//platforms:linux_x86_64_gnu",
    shell = ":editor_shell",
    matching = ":vrt_matching",
    playwright = ":playwright",
    baselines = glob(["__screenshots__/*.png"], allow_empty = True),
)
```

`:linux_browser` caller-owned [browser_runtime](browser-runtime.md).
Actual editor gallery built, captured, locally applied references, and compared eight screenshots in the recorded actiond process-sandbox check.
That evidence does not establish downstream CI migration; see the [Apple Silicon guide](macos-arm64-vrt.md) for separate ARM64 VM evidence.

`playwright_runtime` now groups only matching npm packages and their version.
Replace its former `image` setting with declared package/browser runtime assembled by `browser_runtime_archive`.
Remove `playwright_images` and Ryuk preload jobs.

## Assemble an existing browser download

`playwright_browser_installation` accepts caller-owned Chrome for Testing headless-shell and FFmpeg downloads.
It reads cache revisions from declared Playwright package; no handwritten `chromium_headless_shell-<revision>` paths needed:

```starlark
load("@rules_web_e2e//playwright:browser.bzl", "playwright_browser_installation")

playwright_browser_installation(
    name = "browsers",
    chromium = "@rules_browsers_chrome_linux//:info",
    ffmpeg = ":downloaded_ffmpeg",
    playwright = ":playwright",
)
```

Use platform `select()` for Linux x64 and macOS x64/arm64 browser/FFmpeg labels.
For nested declared directories, set `chromium_path` and `ffmpeg_path`.
Defaults: `chrome-headless-shell` and `ffmpeg-linux` (Linux) or `ffmpeg-mac` (macOS).
Paths relative.
No dot segments.
No directory scan.
Use `host_browsers = ":browsers"` instead of listing the installation in `data` and setting its path in `env`.

## Run the headless shell from a declared runtime

`playwright_browsers_path` lays out Playwright cache directories as runfiles without copying them.
With `runtime`, the headless-shell entry is a launcher that runs the `linux_chromium_runtime` binary with its libraries and fonts, so hosts need no browser packages:

```starlark
load("@rules_web_e2e//playwright:browser.bzl", "playwright_browsers_path")

playwright_browsers_path(
    name = "browsers",
    chromium_headless_shell = ":chromium_headless_shell",  # chromium_headless_shell-<revision>
    ffmpeg = ":ffmpeg",  # ffmpeg-<revision>
    runtime = select({
        "@platforms//os:linux": ":linux_browser",
        "//conditions:default": None,
    }),
)
```

Pass `host_browsers = ":browsers"` to the host test.
This virtual cache requires a runfiles tree because its entries point to separate artifacts.
The launcher uses the worker-first library path of native runtime tests, so the host glibc must be at least the preset's.
An optional `chromium` directory (`chromium-<revision>`) gets the same launcher at `chromium_path`, running the real binary from its own directory on the runtime's libraries.
It requires `linux_chromium_runtime(full_chromium = True)`, whose preset adds the libraries the headless shell does not load.
`chromium-headless-shell/` and `chromium/` alias both directories for callers that launch Chromium without Playwright.

To upgrade, change caller's Chromium pin and compatible Playwright npm packages (including `playwright_runtime(version = ...)`).
Update `rules_browsers` catalog pin if necessary.
Select FFmpeg download revision listed in new Playwright package's `browsers.json`; helper handles its cache directory name.
Re-run host and VRT suites and review any intentional baseline changes.
Library/font preset upgrades remain explicit separate choice.
