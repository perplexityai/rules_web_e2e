"""Locked runtime packages; no APT resolution occurs in consuming workspaces."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

def _hub_impl(ctx):
    # Extract the inner Debian payloads together so package-to-package links resolve.
    for package in ctx.attr.packages:
        payloads = [path for path in ctx.path(package).dirname.readdir() if path.basename.startswith("data.tar")]
        if len(payloads) != 1:
            fail("Expected one Debian data archive in " + str(package))
        ctx.extract(payloads[0], output = "root")
    root = str(ctx.path("root")) + "/"
    for source, destination in ctx.attr.paths.items():
        resolved = ctx.path("root/" + source).realpath
        if not str(resolved).startswith(root) or not resolved.exists:
            fail("Preset path must resolve inside extracted packages: " + source)
        ctx.symlink(resolved, "runtime/" + destination)
    ctx.symlink(ctx.path(ctx.attr._fonts), "runtime/etc/fonts/fonts.conf")
    ctx.file("paths.bzl", "BROWSER_PATHS = " + repr(ctx.attr.paths) + "\n")
    ctx.file("BUILD.bazel", "\n".join([
        'load("@rules_web_e2e//playwright:directory.bzl", "runtime_directory")',
        'filegroup(name = "packages", srcs = %s, visibility = ["//visibility:public"])' % repr([str(package).removesuffix("BUILD.bazel") + "data" for package in ctx.attr.packages]),
        "runtime_directory(",
        '    name = "runtime",',
        '    files = {path: path.removeprefix("runtime/") for path in glob(["runtime/**"], allow_empty = False)},',
        '    visibility = ["//visibility:public"],',
        ")",
        "runtime_directory(",
        '    name = "fonts",',
        '    files = {path: path.removeprefix("runtime/") for path in glob(["runtime/etc/fonts/**", "runtime/fonts/**"], allow_empty = False)},',
        '    visibility = ["//visibility:public"],',
        ")",
    ]))

_hub = repository_rule(implementation = _hub_impl, attrs = {
    "packages": attr.label_list(),
    "paths": attr.string_dict(),
    "_fonts": attr.label(default = Label("//playwright/presets:fonts.conf")),
})

def _aliases_impl(ctx):
    ctx.file("BUILD.bazel", "".join(['alias(name = "%s", actual = "%s", visibility = ["//visibility:public"])\n' % item for item in ctx.attr.aliases.items()]))

# Consumers import one repository per base preset; aliasing keeps each hub's extraction lazy, so a consumer extracts only the runtime it uses.
_aliases = repository_rule(implementation = _aliases_impl, attrs = {"aliases": attr.string_dict()})

def _read(ctx, preset):
    return json.decode(ctx.read(Label("//playwright/presets:" + preset + ".json")))

def _manifest(ctx, preset):
    manifest = _read(ctx, preset)
    if "extends" not in manifest:
        return manifest

    # An extending preset lists only its additions, so shared pins cannot drift.
    base = _read(ctx, manifest["extends"])
    if "extends" in base:
        fail("%s extends %s, which itself extends a preset" % (preset, manifest["extends"]))
    pinned = {package["name"]: package["sha256"] for package in base["packages"]}
    for package in manifest["packages"]:
        if pinned.get(package["name"], package["sha256"]) != package["sha256"]:
            fail("%s pins %s differently from %s" % (preset, package["name"], manifest["extends"]))
    paths = dict(base["paths"])
    for source, destination in manifest["paths"].items():
        if paths.get(source, destination) != destination:
            fail("%s maps %s differently from %s" % (preset, source, manifest["extends"]))
        paths[source] = destination
    return {
        "packages": base["packages"] + [package for package in manifest["packages"] if package["name"] not in pinned],
        "paths": paths,
        "browserPackages": base["browserPackages"] + [name for name in manifest["browserPackages"] if name not in base["browserPackages"]],
    }

def _presets_impl(ctx):
    declared = {}
    presets = [
        "jammy_20260901",
        "jammy_20260901_chromium",
        "noble_20260901",
        "noble_20260901_chromium",
        "noble_20260901_arm64",
    ]
    aliases = {preset: {target: "@rules_web_e2e_%s_files//:%s" % (preset, target) for target in ["runtime", "fonts", "packages"]} for preset in presets}
    parents = {}
    for preset in presets:
        parent = _read(ctx, preset).get("extends")
        if parent:
            parents[preset] = parent
            aliases[parent][preset] = aliases.pop(preset)["runtime"]
    for preset in presets:
        manifest = _manifest(ctx, preset)
        labels = {}

        # Presets in the same base family share package repositories, so a package is fetched and extracted once.
        family = parents.get(preset, preset)
        for package in manifest["packages"]:
            name = family + "_" + package["name"].replace("+", "_")
            labels[package["name"]] = "@" + name + "//:BUILD.bazel"
            if name in declared:
                if declared[name] != package["sha256"]:
                    fail("Presets pin different %s packages: %s" % (package["name"], preset))
                continue
            declared[name] = package["sha256"]
            mirror = "https://ports.ubuntu.com/ubuntu-ports/pool/" if family.endswith("_arm64") else "https://archive.ubuntu.com/ubuntu/pool/"

            # Hash pins allow mirrors first; Launchpad retains superseded packages.
            snapshot_urls = [url for url in package["urls"] if url.startswith("https://snapshot.ubuntu.com/ubuntu/") and "/pool/" in url]
            mirrors = [mirror + url.split("/pool/", 1)[1] for url in snapshot_urls]
            archives = ["https://launchpad.net/ubuntu/+archive/primary/+files/" + url.rsplit("/", 1)[1] for url in snapshot_urls]
            http_archive(
                name = name,
                urls = mirrors + archives + package["urls"],
                sha256 = package["sha256"],
                build_file_content = 'filegroup(name = "data", srcs = glob(["data.tar*"], allow_empty = False), visibility = ["//visibility:public"])',
            )
        _hub(
            name = "rules_web_e2e_%s_files" % preset,
            packages = [labels[name] for name in manifest["browserPackages"]],
            paths = manifest["paths"],
        )
    for preset, targets in aliases.items():
        _aliases(name = "rules_web_e2e_" + preset, aliases = targets)
    return ctx.extension_metadata(reproducible = True)

linux_presets = module_extension(implementation = _presets_impl)
