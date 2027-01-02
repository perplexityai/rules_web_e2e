"""Public helpers for declared Chromium and Playwright browser installations."""

load("@bazel_lib//lib:paths.bzl", "to_rlocation_path")
load("@bazel_skylib//lib:paths.bzl", "paths")
load("//internal:job.bzl", "JOB_VERSION")
load(":assembly.bzl", "browser_directory")
load(":defs.bzl", "BrowserRuntimeInfo", "HostBrowsersInfo", "PlaywrightInfo", "SystemRuntimeInfo")
load(":layout.bzl", "browser_input", "linux_layout")
load(":paths.bzl", "LINUX_LOADERS", "relative_path")

def _chromium(ctx):
    if ctx.attr.chromium_path.split("/")[-1] != "chrome-headless-shell":
        fail("chromium_path must name chrome-headless-shell")
    return browser_input(ctx.files.chromium, ctx.attr.chromium_path)

def _system_impl(ctx):
    if not ctx.file.system.is_directory:
        fail("system must provide a declared runtime directory")
    return [
        DefaultInfo(files = depset([ctx.file.system]), runfiles = ctx.runfiles(files = [ctx.file.system])),
        SystemRuntimeInfo(root_file = ctx.file.system, layout = {"libraryDirs": ["lib"], "fontconfig": "etc/fonts"}),
    ]

linux_system_runtime = rule(
    implementation = _system_impl,
    doc = "A Linux system preset's libraries, shell and fonts, without a browser or Node.",
    attrs = {"system": attr.label(mandatory = True, allow_single_file = True, doc = "Versioned libraries, shell and font preset, e.g. `presets:noble_20260901`.")},
)

def _linux_impl(ctx):
    system = ctx.attr.system[SystemRuntimeInfo]
    chromium = _chromium(ctx)
    ffmpeg = browser_input(ctx.files.ffmpeg, ctx.attr.ffmpeg_path or "ffmpeg-linux").executable if ctx.files.ffmpeg else ""
    browser = browser_directory(
        ctx,
        manifest = {
            "mode": "linux",
            "arch": ctx.attr.arch,
            "loader": LINUX_LOADERS[ctx.attr.arch],
            "chromium": chromium.executable,
            "node": ctx.file.node.path,
            "ffmpeg": ffmpeg,
            "system": system.root_file.path,
        },
        inputs = ctx.files.chromium + ctx.files.ffmpeg + [ctx.file.node, system.root_file] + ctx.files.fonts,
        layout = linux_layout(system.root_file, ctx.file.node, chromium, ffmpeg, ctx.files.fonts),
    )
    output = browser.directory
    return [
        DefaultInfo(files = depset([output]), runfiles = ctx.runfiles(files = [output])),
        OutputGroupInfo(_validation = depset(browser.validation)),
        BrowserRuntimeInfo(root_file = output, full_chromium = ctx.attr.full_chromium, descriptor = {"root": to_rlocation_path(ctx, output)} | system.layout | {
            "executable": "chromium/chrome-headless-shell",
            "node": "bin/node",
            "ffmpeg": "bin/ffmpeg-linux" if ctx.files.ffmpeg else "",
            "loader": LINUX_LOADERS[ctx.attr.arch],
            "bash": "bin/bash",
            "arch": ctx.attr.arch,
        }),
    ]

_linux_chromium_runtime = rule(
    implementation = _linux_impl,
    doc = "Assemble a Linux x64 or ARM64 VRT runtime from caller-pinned Chrome for Testing and Node.",
    attrs = {
        "chromium": attr.label(mandatory = True, allow_files = True, doc = "Headless-shell files or directory, e.g. rules_browsers :info."),
        "node": attr.label(mandatory = True, allow_single_file = True, doc = "Matching Linux Node ELF, e.g. rules_nodejs :node_bin."),
        "ffmpeg": attr.label(allow_files = True, doc = "Pinned Playwright FFmpeg bundle for video recording."),
        "arch": attr.string(default = "x64", values = ["x64", "arm64"]),
        "system": attr.label(mandatory = True, providers = [SystemRuntimeInfo]),
        "fonts": attr.label_list(allow_files = True, doc = "Additional declared font files/directories."),
        "full_chromium": attr.bool(doc = "Whether `system` also covers full Chromium's libraries (the default x64 preset covers only the headless shell); required to pair this runtime with `playwright_browsers_path(chromium=...)`."),
        "chromium_path": attr.string(default = "chrome-headless-shell", doc = "Executable path within a declared Chromium directory, or suffix within declared files. Its parent is the bundle root."),
        "ffmpeg_path": attr.string(doc = "Executable path within declared FFmpeg input; defaults to ffmpeg-linux or ffmpeg-mac."),
        "_browser_files": attr.label(default = Label("//playwright:browser_files"), executable = True, cfg = "exec"),
    },
)

def linux_chromium_runtime(name, arch = "x64", system = None, full_chromium = False, **kwargs):
    """Assemble a browser with the matching default Linux system preset.

    `full_chromium` selects the x64 preset that also covers full Chromium; with
    a custom `system`, it declares that `system` covers it.
    """
    if arch not in ["x64", "arm64"]:
        fail("arch must be x64 or arm64")
    if system == None:
        if full_chromium and arch != "x64":
            fail("Only x64 has a full-Chromium preset")
        system = Label("//playwright/presets:noble_20260901" + ("_arm64" if arch == "arm64" else "_chromium" if full_chromium else ""))
    linux_system_runtime(
        name = name + "_system",
        system = system,
        target_compatible_with = kwargs.get("target_compatible_with"),
        testonly = kwargs.get("testonly"),
        tags = kwargs.get("tags"),
    )
    _linux_chromium_runtime(
        name = name,
        arch = arch,
        full_chromium = full_chromium,
        system = ":" + name + "_system",
        **kwargs,
    )

def _installation_impl(ctx):
    playwright = ctx.attr.playwright[PlaywrightInfo]
    core = playwright.core_file
    if ctx.target_platform_has_constraint(ctx.attr._linux[platform_common.ConstraintValueInfo]):
        platform = "linux64"
        if not ctx.target_platform_has_constraint(ctx.attr._x64[platform_common.ConstraintValueInfo]):
            fail("Chrome for Testing host installation supports Linux x64 and macOS x64/arm64")
    elif ctx.target_platform_has_constraint(ctx.attr._mac[platform_common.ConstraintValueInfo]):
        platform = "mac-arm64" if ctx.target_platform_has_constraint(ctx.attr._arm64[platform_common.ConstraintValueInfo]) else "mac-x64"
    else:
        fail("Chrome for Testing host installation supports Linux x64 and macOS x64/arm64")
    chromium = _chromium(ctx)
    ffmpeg = browser_input(ctx.files.ffmpeg, ctx.attr.ffmpeg_path or ("ffmpeg-linux" if platform == "linux64" else "ffmpeg-mac")).executable
    output = browser_directory(ctx, {
        "mode": "installation",
        "core": core.path,
        "chromium": chromium.files,
        "chromiumExecutable": chromium.executable,
        "ffmpeg": ffmpeg,
        "platform": platform,
    }, ctx.files.chromium + ctx.files.ffmpeg + [core]).directory
    return [DefaultInfo(files = depset([output]), runfiles = ctx.runfiles(files = [output]))]

playwright_browser_installation = rule(
    implementation = _installation_impl,
    doc = "Lay out declared host Chromium/FFmpeg using the selected Playwright package's browser revisions.",
    attrs = {
        "chromium": attr.label(mandatory = True, allow_files = True),
        "ffmpeg": attr.label(mandatory = True, allow_files = True),
        "playwright": attr.label(default = Label("//runtime:playwright"), providers = [PlaywrightInfo]),
        "chromium_path": attr.string(default = "chrome-headless-shell", doc = "Executable path within a declared Chromium directory, or suffix within declared files. Its parent is the bundle root."),
        "ffmpeg_path": attr.string(doc = "Executable path within declared FFmpeg input; defaults to ffmpeg-linux or ffmpeg-mac."),
        "_browser_files": attr.label(default = Label("//playwright:browser_files"), executable = True, cfg = "exec"),
        "_linux": attr.label(default = "@platforms//os:linux"),
        "_mac": attr.label(default = "@platforms//os:macos"),
        "_x64": attr.label(default = "@platforms//cpu:x86_64"),
        "_arm64": attr.label(default = "@platforms//cpu:arm64"),
    },
)

def _launcher(ctx, descriptor, entry, executable):
    """Stands a launcher in for `executable`; its job names the libraries to run on."""
    launcher = ctx.actions.declare_file(paths.join(ctx.label.name, entry))
    ctx.actions.symlink(output = launcher, target_file = ctx.executable._launcher, is_executable = True)
    job = ctx.actions.declare_file(launcher.basename + ".exec.json", sibling = launcher)
    ctx.actions.write(job, json.encode({
        "version": JOB_VERSION,
        "runfiles": "/".join([".."] * (len(paths.join(ctx.workspace_name, ctx.label.package, ctx.label.name, entry).split("/")) - 1)),
        "root": descriptor["root"],
        "libraryDirs": descriptor["libraryDirs"],
        "fontconfig": descriptor["fontconfig"],
        "executable": executable,
    }))
    return struct(file = launcher, job = job)

_LAUNCHER_ATTR = attr.label(default = Label("//launcher:target"), executable = True, cfg = "target")

def _browsers_path_impl(ctx):
    shell = ctx.file.chromium_headless_shell
    chromium = ctx.file.chromium
    prefix = paths.join(ctx.label.package, ctx.label.name)
    symlinks = {paths.join(prefix, ctx.file.ffmpeg.basename): ctx.file.ffmpeg}
    runfiles = ctx.runfiles(files = [ctx.file.ffmpeg] + ([chromium] if chromium else []))
    if ctx.attr.runtime:
        runtime = ctx.attr.runtime[BrowserRuntimeInfo]
        if chromium and not runtime.full_chromium:
            fail("runtime %s does not declare full_chromium, so its libraries may cover only the headless shell" % ctx.attr.runtime.label)
        descriptor = runtime.descriptor
        executable = relative_path(ctx.attr.headless_shell_path, "headless_shell_path")
        shell_launcher = _launcher(ctx, descriptor, paths.join(shell.basename, executable), paths.join(descriptor["root"], descriptor["executable"]))
        aliases = {paths.join(prefix, "chromium-headless-shell", executable): shell_launcher}
        if chromium:
            chromium_path = relative_path(ctx.attr.chromium_path, "chromium_path")

            # Full Chrome runs from its own directory, which holds its resources, on the same libraries.
            chromium_launcher = _launcher(ctx, descriptor, paths.join(chromium.basename, chromium_path), paths.join(to_rlocation_path(ctx, chromium), chromium_path))
            aliases[paths.join(prefix, "chromium", chromium_path)] = chromium_launcher

        # A launcher finds its job by its own name, so each alias needs both files.
        for alias, launcher in aliases.items():
            symlinks[alias] = launcher.file
            symlinks[alias + ".exec.json"] = launcher.job
        runfiles = runfiles.merge(ctx.runfiles(files = [file for launcher in aliases.values() for file in [launcher.file, launcher.job]])).merge(ctx.attr.runtime[DefaultInfo].default_runfiles)
    else:
        symlinks[paths.join(prefix, shell.basename)] = shell
        symlinks[paths.join(prefix, "chromium-headless-shell")] = shell
        if chromium:
            symlinks[paths.join(prefix, chromium.basename)] = chromium
            symlinks[paths.join(prefix, "chromium")] = chromium
        runfiles = runfiles.merge(ctx.runfiles(files = [shell]))
    runfiles = runfiles.merge(ctx.runfiles(symlinks = symlinks))
    return [
        DefaultInfo(files = runfiles.files, runfiles = runfiles),
        HostBrowsersInfo(path = paths.join(ctx.workspace_name, prefix)),
    ]

playwright_browsers_path = rule(
    implementation = _browsers_path_impl,
    doc = """Lay out Playwright cache directories as runfiles under `<package>/<name>`.

    With `runtime`, the headless shell runs on that closed
    Linux runtime's libraries and fonts, on a host without them.
    Full Chromium does too when that runtime declares `full_chromium`.
    `chromium-headless-shell/` and `chromium/` alias the browser directories for
    callers that launch them without Playwright.
    """,
    attrs = {
        "chromium_headless_shell": attr.label(mandatory = True, allow_single_file = True, doc = "Cache directory named `chromium_headless_shell-<revision>`."),
        "chromium": attr.label(allow_single_file = True, doc = "Cache directory named `chromium-<revision>`."),
        "chromium_path": attr.string(default = "chrome-linux64/chrome", doc = "Executable path Playwright expects within the Chromium directory."),
        "ffmpeg": attr.label(mandatory = True, allow_single_file = True, doc = "Cache directory named `ffmpeg-<revision>`."),
        "runtime": attr.label(providers = [BrowserRuntimeInfo], doc = "Linux runtime from `linux_chromium_runtime`."),
        "headless_shell_path": attr.string(default = "chrome-headless-shell-linux64/chrome-headless-shell", doc = "Executable path Playwright expects within the headless-shell directory."),
        "_launcher": _LAUNCHER_ATTR,
    },
)

def _system_launcher_impl(ctx):
    system = ctx.attr.system[SystemRuntimeInfo]
    descriptor = {"root": to_rlocation_path(ctx, system.root_file)} | system.layout
    launcher = _launcher(ctx, descriptor, ctx.file.executable.basename, to_rlocation_path(ctx, ctx.file.executable))
    runfiles = ctx.runfiles(files = [launcher.file, launcher.job, ctx.file.executable]).merge_all([
        ctx.attr.executable[DefaultInfo].default_runfiles,
        ctx.attr.system[DefaultInfo].default_runfiles,
    ])

    # A single default output keeps `$(location)` usable; the job travels in runfiles.
    return [DefaultInfo(files = depset([launcher.file]), executable = launcher.file, runfiles = runfiles)]

linux_system_launcher = rule(
    implementation = _system_launcher_impl,
    doc = "Run a Chromium-based Linux executable, such as Electron, on a `linux_system_runtime`'s libraries and fonts.",
    attrs = {
        "executable": attr.label(mandatory = True, allow_single_file = True),
        "system": attr.label(mandatory = True, providers = [SystemRuntimeInfo]),
        "_launcher": _LAUNCHER_ATTR,
    },
    executable = True,
)
