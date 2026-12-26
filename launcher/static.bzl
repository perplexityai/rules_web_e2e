"""Static Linux launchers, which run in roots that have no libraries of their own."""

load("//internal/test_tools:defs.bzl", "linux_tools")

LINUX_CPUS = {"x64": "x86_64", "arm64": "aarch64"}

def _launcher_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(output = output, target_file = ctx.executable.binary, is_executable = True)
    return [DefaultInfo(executable = output, files = depset([output]), runfiles = ctx.runfiles(files = [output]))]

static_launcher = rule(
    implementation = _launcher_impl,
    executable = True,
    attrs = {
        "target_arch": attr.string(mandatory = True, values = LINUX_CPUS.keys()),
        "binary": attr.label(mandatory = True, executable = True, cfg = linux_tools),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
    },
)
