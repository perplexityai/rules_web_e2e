"""Prebuilt launchers; Bazel fetches only the ones that a build selects."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_file")
load(":versions.bzl", "SHA256", "VERSION")

_URL = "https://github.com/perplexityai/rules_web_e2e/releases/download/launcher-v{version}/launcher_{platform}"

def _launchers_impl(ctx):
    for platform, sha256 in SHA256.items():
        http_file(
            name = "rules_web_e2e_launcher_" + platform,
            downloaded_file_path = "launcher",
            executable = True,
            sha256 = sha256,
            url = _URL.format(platform = platform, version = VERSION),
        )
    return ctx.extension_metadata(reproducible = True)

launchers = module_extension(implementation = _launchers_impl)
