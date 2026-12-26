# Browser runtimes

## Basic: versioned preset

In `MODULE.bazel`:

```starlark
browsers = use_extension("@rules_web_e2e//playwright:extensions.bzl", "browser_presets")
browsers.linux_amd64(name = "web_browser", release = "20260921")
use_repo(browsers, "web_browser")
```

Set `browser = "@web_browser//:browser"` on visual or isolated interaction targets.
Release `20260921` pins Chromium 153.0.8010.12, Node 24.14.0, and Noble `20260901` libraries/fonts; use Playwright 1.63.0 in consuming project.
`@web_browser//:manifest.json` records selected versions and archive checksums.
New environments get new release identifiers; existing presets do not move.
Downloads lazy.
Use [worker preset](worker-preset.md) for execution; your build supplies specs and app assets.
[standalone consumer](../examples/preset) builds and executes runtime binaries without repository-local configuration in Linux CI on Bazel 8 and 9.

## Advanced: custom binaries and fonts

Use assembly helper:

```starlark
load("@rules_web_e2e//playwright:browser.bzl", "linux_chromium_runtime")

linux_chromium_runtime(
    name = "browser",
    chromium = "@rules_browsers_chrome_linux//:info",
    node = "@nodejs_linux_amd64//:node_bin",
)
```

`chromium` accepts Chrome for Testing headless-shell files or one declared directory.
Bazel selects filegroup paths during analysis.
For a directory with a nested bundle, set `chromium_path = "nested/chrome-headless-shell"`.
Default path: `chrome-headless-shell`.
Its parent supplies the browser bundle.
Use `ffmpeg_path` for a nested helper; default: `ffmpeg-linux`.
Paths must be relative, with no dot segments.
Directories are not scanned.
`node` actual Linux Node executable, not launcher script.
This helper supplies executable/loader paths and assembles default `@rules_web_e2e//playwright/presets:noble_20260901` library/font preset.
For standard Linux RBE workers running glibc 2.35+ (e.g. Ubuntu 22.04/24.04 or Debian 12+), pass `system = "@rules_web_e2e//playwright/presets:jammy_20260901"` (or `jammy_20260901_chromium` with `full_chromium = True`) alongside `execution = "rbe"`.
Its package URLs and checksums checked in; consumers do not resolve APT dependencies.
Bazel extracts these pinned package payloads while fetching the preset.
The TS archive unpacker is not used for default system presets.
If tests record video, pass `ffmpeg = "//:pinned_ffmpeg"`.
Cached Bazel action builds versioned helper directory from declared Playwright core metadata and browser runtime.
Test consumes this immutable directory through `PLAYWRIGHT_BROWSERS_PATH`; it does not stage or download helper at startup.
A Bazel validation action (`_validation` output group) checks declared Playwright package versions.
`linux_chromium_runtime` likewise validates its runtime layout and the ELF architecture of Chromium, Node, Bash, and loader.
Mismatch fails `bazel build`/`bazel test` of any target that depends on the runtime; it does not block assembly of the runtime directory itself.
`--norun_validations` skips these checks: a configured version that differs from the packages, or a non-ELF or wrong-architecture Node or Chromium, then goes unchecked, and the test fails with a generic error or not at all.
Execution checks package identity without inferring another dependency graph.
Add `fonts = [":brand_fonts"]` for declared font files/directories, or set `system` to custom declared directory containing `lib/`, `bin/bash`, `etc/fonts/`, and `fonts/` with same layout.
System preset must not contain Node or Chromium.
Use `browser_runtime` below for other layouts.
Assembled output itself directory, so it can also be exported by caller-owned packaging rules.

Caller selects Chromium's version through its downloader (`rules_browsers` or checksum-pinned archives).
Rules do not silently upgrade it.
Before VRT, runner compares actual binary's `--version` to selected Playwright package's `browsers.json` and reports mismatch with upgrade guidance.

## Advanced: custom runtime layout

Unpack declared filesystem archive:

```starlark
load("@rules_web_e2e//playwright:archive.bzl", "browser_runtime_archive")
load("@rules_web_e2e//playwright:defs.bzl", "browser_runtime")
load("@rules_web_e2e//vrt:defs.bzl", "visual_test")

browser_runtime_archive(
    name = "runtime_files",
    archive = ":runtime_tar",
)

browser_runtime(
    name = "browser",
    root = ":runtime_files",
    executable = "chromium/chrome-headless-shell",
    node = "bin/node",
    loader = "lib/ld-linux-x86-64.so.2",
    bash = "bin/bash",
    library_dirs = ["lib"],
    fontconfig = "etc/fonts",
)

visual_test(
    name = "visuals",
    browser = ":browser",
    tests = ":compiled_visual_specs",
    shell = ":app_shell",
    baselines = glob(["__screenshots__/*.png"]),
)
```

`:runtime_tar` declared file target.
It can be built by caller or fetched with Bazel's downloader using pinned checksum.
Paths above describe example layout; select paths matching your runtime.

Generated archives use Bazel’s BSD tar toolchain for compression, then a TS validator for paths and links.
Compression detected from bytes, not filename.
No network requests.
Absolute archive symlinks resolved within archive root, then links materialized into regular files and directories for output tree.
Missing link targets errors, so runtime packaging cannot silently borrow host files.
Font configuration must use paths relative to its configuration file, rather than absolute system or build-machine paths.

Chromium runs under the runtime's `loader` with `library_dirs` as its library path, so no host library replaces a declared one: `execution = "local"` mounts the runtime as `/lib`, and every other execution starts Chromium through the loader explicitly.
Outside local execution, `VRT_CHROMIUM_EXECUTABLE` names a launcher script that starts the declared executable this way, including the processes Chromium starts for itself; pass it to Playwright unchanged rather than running the executable directly.
Outside local execution, `loader` must therefore name the glibc dynamic loader in `root` for Chromium's architecture.
The runner checks only that it exists, is a regular file, is ELF, and has Chromium's ELF machine; if any check fails, the test fails before launch with an error naming the `browser_runtime` target and its `loader` attribute.
These checks do not detect an ELF file of the right architecture that is not a loader, such as `bin/node`.
Under the launcher, Chromium's `/proc/self/exe` is a private copy of the loader beside links to the Chromium bundle, and `/proc/<pid>/cmdline` starts with that loader; a process forked from a zygote and retitled shows only the loader path.
Known limit: libraries absent from `library_dirs` still resolve from the loader's default directories, so a host can supply libraries the runtime omits.
On linux-sandbox and processwrapper-sandbox the GPU process maps host `libva.so.2`, `libva-drm.so.2` and `libwayland-client.so.0` this way; none replaces a runtime library.
Node and caller programs run unchanged under the execution host's ELF interpreter, so outside `execution = "local"` Node loads the execution host's libc rather than the runtime's; its `/proc/self/exe` remains the declared executable.
Runner resolves descriptor paths lexically from staged runtime root; it does not follow symlinks.
Missing `executable`, `node`, `library_dirs` or `fontconfig` entries fail the test rather than falling back to host libraries or fonts.
Under non-hermetic `linux-sandbox` and `processwrapper-sandbox` strategies, Bazel stages runtime files as symlinks into execroot.
Kernel resolves executable symlink, so Node's `/proc/self/exe` and `process.execPath` name execroot copy of same declared artifact: different path, same content.
Full filesystem containment needs `--experimental_use_hermetic_linux_sandbox` or remote execution.
`execution = "local"` uses the declared shell/loader layout.
See [actiond](actiond.md) and [local Linux](local-linux.md).

By default, VRT inputs configured for Linux amd64 even when Bazel client runs on macOS.
Caller with additional native toolchain constraints can set `target_platform = "//platforms:linux_x86_64_gnu"` on its visual target.
That platform must target Linux, match `target_arch`, and match runtime's ABI.
`data` and `$(rootpath ...)` expressions in `env` evaluated in this configuration, including expressions nested inside JSON strings used by fixture servers.

For caller-supplied or generated archives, use `browser_runtime_archive`.
Unlike pinned preset downloads, generated archives need build-time extraction.
This path retains the custom archive/link validation.

To assemble runtime from distribution packages, use `archives` for package data tars and `paths` to select their runtime files.
`files` adds declared files or single directory outputs, such as checksum-pinned Chromium download:

```starlark
browser_runtime_archive(
    name = "runtime_files",
    archives = ["@vrt_noble//:packages"],
    paths = {
        "usr/bin/bash": "bin/bash",
        "usr/lib/x86_64-linux-gnu": "lib",
        "usr/share/fonts": "fonts",
        "etc/fonts/conf.d": "etc/fonts/conf.d",
    },
    files = {
        ":chromium_directory": "chromium",
        ":node_binary": "bin/node",
        ":fonts.conf": "etc/fonts/fonts.conf",
    },
)
```

Caller owns package selection and pins.
[complete example](../examples/browser-runtime) uses public runtime helper with versioned Ubuntu Noble preset, plus checksum-pinned Chrome for Testing and Node downloads.
It also includes shell utilities for fixture launchers.
Only filesystem archives and declared files accepted; there no container image interface.

Archives extracted in order into one filesystem.
Selected links may resolve across packages, but never outside that filesystem.
Unselected package contents omitted.
`exclude` omits archive-relative files or directories before selection; links to excluded targets still fail.
Destination paths must not overlap, and added files cannot overwrite archive content.
Assembler does not discover library dependencies or run package installation scripts.
Preserve distribution's fontconfig policy files alongside top-level configuration with relative font paths.

## Build the example runtime

[custom assembly example](../examples/browser-runtime/BUILD.bazel) supplies its own pinned Chromium and Node archives:

```sh
cd examples/browser-runtime
bazel build //:browser
bazel cquery //:browser --output=files
```

Pass its declared directory to `browser_runtime(root=...)` when composing runtime.
[React example](../examples/react/README.md) uses complete preset instead and needs no tar export.

## ARM64 VRT runtimes

`linux_chromium_runtime(arch = "arm64", ...)` selects ARM64 Noble system preset and AArch64 loader.
Supply matching Linux ARM64 Chromium and Node archives; the validation action checks ELF architecture of Chromium, Node, Bash, and loader.
Existing calls default to `arch = "x64"`.
Use `target_arch = "arm64"` on VRT target to select matching Linux inputs and worker constraints.
See [local Apple Silicon guide](macos-arm64-vrt.md) and [ARM64 example](../examples/browser-runtime/BUILD.bazel).

For execution on a matching Linux host without a VM, set `execution = "local"`.
See [local Linux execution](local-linux.md) for namespace requirements, caching, and validation.
Default declared-browser execution remains actiond.

## Declare the Playwright package graph

`playwright` selects the test and core packages.
Omit it only when using this module's packages.
Consumer specs/configs that import their own `@playwright/test` must pass a caller-owned `playwright_runtime`.
Runtime no longer infers a different package graph.
Package versions are checked once by the `PlaywrightPackages` build action.
Execution still checks module identity to prevent duplicate test harnesses and verifies the browser actually launched.
