"""Check that `browser_runtime` derives its loader from `arch`."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load(":defs.bzl", "BrowserRuntimeInfo", "browser_runtime")

def _loader_test_impl(ctx):
    env = analysistest.begin(ctx)
    descriptor = analysistest.target_under_test(env)[BrowserRuntimeInfo].descriptor
    asserts.equals(env, ctx.attr.loader, descriptor["loader"])
    return analysistest.end(env)

_loader_test = analysistest.make(_loader_test_impl, attrs = {"loader": attr.string()})

def browser_runtime_tests(name):
    cases = [
        ("x64", None, "lib/ld-linux-x86-64.so.2"),
        ("arm64", None, "lib/ld-linux-aarch64.so.1"),
        ("arm64", "lib/custom-loader.so", "lib/custom-loader.so"),
        ("arm64", "", "lib/ld-linux-aarch64.so.1"),
    ]
    tests = []
    for index, (arch, loader, expected) in enumerate(cases):
        runtime = "%s_%s_%d" % (name, arch, index)
        browser_runtime(
            name = runtime,
            testonly = True,
            root = ":assembled_fixture",
            executable = "chromium/chrome-headless-shell",
            node = "bin/node",
            library_dirs = ["lib"],
            fontconfig = "etc/fonts/fonts.conf",
            arch = arch,
            **({"loader": loader} if loader != None else {}),
        )
        _loader_test(name = runtime + "_test", target_under_test = ":" + runtime, loader = expected)
        tests.append(":" + runtime + "_test")
    native.test_suite(name = name, tests = tests)
