"""Checks that a platform and CPU select the executor's own runtime."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load(":toolchain.bzl", "TOOLCHAIN_TYPE")

_ResolvedInfo = provider(fields = ["runtime"])

_consumer = rule(
    implementation = lambda ctx: [_ResolvedInfo(runtime = ctx.toolchains[TOOLCHAIN_TYPE])],
    toolchains = [TOOLCHAIN_TYPE],
)

def _resolution_test_impl(ctx):
    env = analysistest.begin(ctx)
    runtime = analysistest.target_under_test(env)[_ResolvedInfo].runtime
    asserts.equals(env, ctx.attr.executor, runtime.executor)
    asserts.equals(env, ctx.attr.arch, runtime.arch)
    asserts.equals(env, ctx.attr.executor != "actiond", runtime.bwrap != None)
    asserts.equals(env, ctx.attr.executor != "local", runtime.test_tools != None)
    return analysistest.end(env)

_resolution_test = analysistest.make(
    _resolution_test_impl,
    attrs = {"arch": attr.string(), "executor": attr.string()},
    config_settings = {
        "//command_line_option:extra_execution_platforms": [
            str(Label("//execution:" + name))
            for name in ["actiond_linux_amd64", "actiond_linux_arm64", "rbe_linux_amd64", "rbe_linux_arm64"]
        ],
        "//command_line_option:extra_toolchains": [str(Label("//execution:all"))],
    },
)

def resolution_tests(name):
    """One test per remote executor and CPU; `local` always matches the machine running Bazel."""
    tests = []
    for executor in ["actiond", "rbe"]:
        for arch, cpu in {"arm64": "aarch64", "x64": "x86_64"}.items():
            test = "%s_%s_%s" % (name, executor, arch)
            _consumer(
                name = test + "_consumer",
                exec_compatible_with = [":" + executor, "@platforms//cpu:" + cpu],
                tags = ["manual"],
            )
            _resolution_test(
                name = test,
                size = "small",
                arch = arch,
                executor = executor,
                target_under_test = ":" + test + "_consumer",
            )
            tests.append(":" + test)
    native.test_suite(name = name, tests = tests)
