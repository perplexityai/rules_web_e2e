"""Expose the resolved bsdtar to runtime unpack integration tests."""

def _bsd_tar_impl(ctx):
    return [ctx.toolchains["@tar.bzl//tar/toolchain:type"].default]

bsd_tar = rule(
    implementation = _bsd_tar_impl,
    toolchains = ["@tar.bzl//tar/toolchain:type"],
)
