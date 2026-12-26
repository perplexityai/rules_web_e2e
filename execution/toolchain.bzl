"""Toolchains describing how each kind of executor runs a declared browser."""

load("//internal/test_tools:defs.bzl", "TestToolsInfo", "linux_tools")
load("//launcher:static.bzl", "LINUX_CPUS")

TOOLCHAIN_TYPE = Label("//execution:toolchain_type")

# Bubblewrap runs only where the executor does not already supply a closed root.
_EXECUTORS = {
    "actiond": struct(isolation = "worker", bwrap = False, test_tools = True, requirements = {"no-local": "1"}),
    # The namespace replaces Bazel's own sandbox, which cannot nest another one.
    "local": struct(isolation = "namespace", bwrap = True, test_tools = False, requirements = {"no-remote-exec": "1", "no-sandbox": "1"}),
    "rbe": struct(isolation = "auto", bwrap = True, test_tools = True, requirements = {"no-local": "1"}),
}

def _executor_impl(ctx):
    executor = _EXECUTORS[ctx.attr.executor]
    return [platform_common.ToolchainInfo(
        executor = ctx.attr.executor,
        arch = ctx.attr.target_arch,
        isolation = executor.isolation,
        execution_requirements = executor.requirements,
        launcher = ctx.executable.launcher,
        bwrap = ctx.executable.bwrap,
        test_tools = ctx.attr.test_tools[TestToolsInfo] if ctx.attr.test_tools else None,
        runfiles = ctx.runfiles(
            files = [file for file in [ctx.executable.launcher, ctx.executable.bwrap] if file],
            transitive_files = ctx.attr.test_tools[DefaultInfo].files if ctx.attr.test_tools else None,
        ),
    )]

_browser_executor = rule(
    implementation = _executor_impl,
    attrs = {
        "executor": attr.string(mandatory = True, values = _EXECUTORS.keys()),
        "target_arch": attr.string(mandatory = True, values = LINUX_CPUS.keys()),
        "launcher": attr.label(mandatory = True, executable = True, cfg = "target"),
        "bwrap": attr.label(executable = True, cfg = linux_tools),
        "test_tools": attr.label(providers = [TestToolsInfo]),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
    },
)

def browser_executors():
    """Declare a constraint value and one toolchain per CPU for each executor."""
    native.constraint_setting(name = "browser_executor")
    for name, executor in _EXECUTORS.items():
        native.constraint_value(name = name, constraint_setting = ":browser_executor")
        for arch, cpu in LINUX_CPUS.items():
            target = "%s_%s_browser" % (name, arch)
            _browser_executor(
                name = target,
                executor = name,
                target_arch = arch,
                launcher = Label("//launcher:linux_" + arch),
                bwrap = "@bubblewrap//:bwrap" if executor.bwrap else None,
                test_tools = Label("//internal/test_tools:tools" + ("_arm64" if arch == "arm64" else "")) if executor.test_tools else None,
                tags = ["manual"],
            )
            native.toolchain(
                name = target + "_toolchain",
                exec_compatible_with = [":" + name, "@platforms//os:linux", "@platforms//cpu:" + cpu],
                toolchain = ":" + target,
                toolchain_type = ":toolchain_type",
            )
