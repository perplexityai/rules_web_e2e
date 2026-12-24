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

_PRESETS = [
    "jammy_20260901",
    "jammy_20260901_chromium",
    "noble_20260901",
    "noble_20260901_chromium",
    "noble_20260901_electron",
    "noble_20260901_arm64",
]

def _merge(preset, base, manifest):
    # An extending preset lists only its additions, so shared pins cannot drift.
    # Pins and paths not added by an extending preset come from the family's base preset.
    owners = dict(base.owners)
    pinned = {package["name"]: package["sha256"] for package in base.manifest["packages"]}
    for package in manifest["packages"]:
        if pinned.get(package["name"], package["sha256"]) != package["sha256"]:
            fail("%s pins %s differently from %s" % (preset, package["name"], owners.get(("package", package["name"]), base.family)))
        owners.setdefault(("package", package["name"]), preset)
    paths = dict(base.manifest["paths"])
    for source, destination in manifest["paths"].items():
        if paths.get(source, destination) != destination:
            fail("%s maps %s differently from %s" % (preset, source, owners.get(("path", source), base.family)))
        owners.setdefault(("path", source), preset)
        paths[source] = destination
    return struct(family = base.family, owners = owners, manifest = {
        "packages": base.manifest["packages"] + [package for package in manifest["packages"] if package["name"] not in pinned],
        "paths": paths,
        "browserPackages": base.manifest["browserPackages"] + [name for name in manifest["browserPackages"] if name not in base.manifest["browserPackages"]],
    })

def _resolve(ctx):
    resolved = {}
    for preset in _PRESETS:
        manifest = json.decode(ctx.read(Label("//playwright/presets:%s.json" % preset)))
        parent = manifest.get("extends")
        if not parent:
            resolved[preset] = struct(family = preset, owners = {}, manifest = manifest)
        elif parent not in resolved:
            fail("%s extends %s, which must be listed before it" % (preset, parent))
        else:
            resolved[preset] = _merge(preset, resolved[parent], manifest)
    return resolved

def _package_repo(family, package):
    return family + "_" + package.replace("+", "_")

def _package_urls(family, urls):
    # Hash pins allow mirrors first; Launchpad retains superseded packages.
    mirror = "https://ports.ubuntu.com/ubuntu-ports/pool/" if family.endswith("_arm64") else "https://archive.ubuntu.com/ubuntu/pool/"
    snapshots = [url for url in urls if url.startswith("https://snapshot.ubuntu.com/ubuntu/") and "/pool/" in url]
    mirrors = [mirror + url.split("/pool/", 1)[1] for url in snapshots]
    archives = ["https://launchpad.net/ubuntu/+archive/primary/+files/" + url.rsplit("/", 1)[1] for url in snapshots]
    return mirrors + archives + urls

def _presets_impl(ctx):
    # Presets in the same family share package repositories, so a package is fetched once.
    pinned = {}
    aliases = {}
    for preset, resolved in _resolve(ctx).items():
        family = resolved.family
        for package in resolved.manifest["packages"]:
            name = _package_repo(family, package["name"])
            if name not in pinned:
                pinned[name] = package["sha256"]
                http_archive(
                    name = name,
                    urls = _package_urls(family, package["urls"]),
                    sha256 = package["sha256"],
                    build_file_content = 'filegroup(name = "data", srcs = glob(["data.tar*"], allow_empty = False), visibility = ["//visibility:public"])',
                )
            elif pinned[name] != package["sha256"]:
                fail("Presets pin different %s packages: %s" % (package["name"], preset))
        _hub(
            name = "rules_web_e2e_%s_files" % preset,
            packages = ["@%s//:BUILD.bazel" % _package_repo(family, name) for name in resolved.manifest["browserPackages"]],
            paths = resolved.manifest["paths"],
        )
        hub = "@rules_web_e2e_%s_files//:" % preset
        if family == preset:
            aliases[preset] = {target: hub + target for target in ["runtime", "fonts", "packages"]}
        else:
            aliases[family][preset] = hub + "runtime"
    for family, targets in aliases.items():
        _aliases(name = "rules_web_e2e_" + family, aliases = targets)
    return ctx.extension_metadata(reproducible = True)

linux_presets = module_extension(implementation = _presets_impl)
