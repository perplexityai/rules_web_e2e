"""A reusable, version-matched Playwright runtime."""

load("@bazel_lib//lib:paths.bzl", "to_rlocation_path")
load("//internal:runtime_paths.bzl", "LINUX_LOADERS", "relative_path")

PlaywrightInfo = provider(fields = ["test", "core", "core_file", "version"])

HostBrowsersInfo = provider(fields = {"path": "Runfiles prefix of a Playwright browser cache assembled from links."})

BrowserRuntimeInfo = provider(fields = {
    "descriptor": "Runfiles-relative runtime layout.",
    "root_file": "Declared runtime directory.",
    "full_chromium": "Whether the libraries also cover full Chromium, not only the headless shell.",
})

SystemRuntimeInfo = provider(fields = {
    "root_file": "Declared system preset directory.",
    "layout": "Library and fontconfig paths within it, which every runtime built on it keeps.",
})

def _browser_runtime_impl(ctx):
    if not ctx.file.root.is_directory:
        fail("browser_runtime root must be a declared directory containing the Linux runtime")
    descriptor = {
        "root": to_rlocation_path(ctx, ctx.file.root),
        "executable": relative_path(ctx.attr.executable, "executable"),
        "node": relative_path(ctx.attr.node, "node"),
        "ffmpeg": relative_path(ctx.attr.ffmpeg, "ffmpeg") if ctx.attr.ffmpeg else "",
        "loader": relative_path(ctx.attr.loader or LINUX_LOADERS[ctx.attr.arch], "loader"),
        "bash": relative_path(ctx.attr.bash, "bash"),
        "libraryDirs": [relative_path(p, "library_dirs") for p in ctx.attr.library_dirs],
        "fontconfig": relative_path(ctx.attr.fontconfig, "fontconfig"),
        "arch": ctx.attr.arch,
    }
    return [
        DefaultInfo(files = depset([ctx.file.root]), runfiles = ctx.runfiles(files = [ctx.file.root])),
        BrowserRuntimeInfo(descriptor = descriptor, root_file = ctx.file.root, full_chromium = ctx.attr.full_chromium),
    ]

browser_runtime = rule(
    implementation = _browser_runtime_impl,
    doc = "Caller-owned Linux Chromium, Node, libraries, and fonts for execution inside an isolated action.",
    attrs = {
        "root": attr.label(mandatory = True, allow_single_file = True),
        "executable": attr.string(mandatory = True),
        "node": attr.string(mandatory = True),
        "ffmpeg": attr.string(default = ""),
        "loader": attr.string(doc = "Dynamic loader path within `root`; unset or empty selects the standard glibc loader for `arch`."),
        "bash": attr.string(default = "bin/bash"),
        "library_dirs": attr.string_list(mandatory = True),
        "fontconfig": attr.string(mandatory = True),
        "arch": attr.string(default = "x64", values = ["x64", "arm64"]),
        "full_chromium": attr.bool(doc = "Set when `root` also holds full Chromium's libraries, so `playwright_browsers_path` may run `chromium` on it."),
    },
)

def _runtime_impl(ctx):
    parts = ctx.attr.version.split(".")
    if len(parts) != 3 or any([not p.isdigit() for p in parts]):
        fail("Playwright version must be a stable major.minor.patch version >= 1.63.0")
    if (int(parts[0]), int(parts[1]), int(parts[2])) < (1, 63, 0):
        fail("Playwright >= 1.63.0 is required")
    validation = ctx.actions.declare_file(ctx.label.name + ".validated.json")
    ctx.actions.run(
        executable = ctx.executable._validate_packages,
        arguments = [ctx.file.test.path, ctx.file.core.path, ctx.attr.version, validation.path],
        inputs = [ctx.file.test, ctx.file.core],
        outputs = [validation],
        mnemonic = "PlaywrightPackages",
    )
    files = ctx.files.test + ctx.files.core
    runfiles = ctx.runfiles(files = files)
    for target in [ctx.attr.test, ctx.attr.core]:
        runfiles = runfiles.merge(target[DefaultInfo].default_runfiles)
    return [
        DefaultInfo(files = depset(files), runfiles = runfiles),
        OutputGroupInfo(_validation = depset([validation])),
        PlaywrightInfo(test = to_rlocation_path(ctx, ctx.file.test), core = to_rlocation_path(ctx, ctx.file.core), core_file = ctx.file.core, version = ctx.attr.version),
    ]

playwright_runtime = rule(
    implementation = _runtime_impl,
    attrs = {
        "test": attr.label(mandatory = True, allow_single_file = True),
        "core": attr.label(mandatory = True, allow_single_file = True),
        "version": attr.string(default = "1.63.0"),
        "_validate_packages": attr.label(default = Label("//playwright:validate_packages"), executable = True, cfg = "exec"),
    },
)
