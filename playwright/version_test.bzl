"""Check that `playwright_runtime` accepts an unset or exact version and rejects unsupported ones."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load(":defs.bzl", "PlaywrightInfo", "playwright_runtime")

def _version_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.equals(env, ctx.attr.version or None, analysistest.target_under_test(env)[PlaywrightInfo].version)
    actions = [action for action in analysistest.target_actions(env) if action.mnemonic == "PlaywrightPackages"]
    asserts.equals(env, 1, len(actions))

    # The action compares this argument, empty when unset, with both packages.
    asserts.equals(env, ctx.attr.version, actions[0].argv[-2])
    return analysistest.end(env)

_version_test = analysistest.make(_version_test_impl, attrs = {"version": attr.string()})

def _unsupported_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "1.63.0")
    return analysistest.end(env)

_unsupported_test = analysistest.make(_unsupported_test_impl, expect_failure = True)

def playwright_version_tests(name, package, version):
    """Tests each way to set `version`; `package` must be a package directory at `version`."""
    tests = []
    for case, value, test in [
        ("unset", None, _version_test),
        ("exact", version, _version_test),
        ("too_old", "1.62.9", _unsupported_test),
        ("prerelease", version + "-beta", _unsupported_test),
    ]:
        runtime = "%s_%s" % (name, case)
        playwright_runtime(
            name = runtime,
            testonly = True,
            core = package,
            # Unsupported versions fail analysis, so wildcard builds must skip them.
            tags = ["manual"],
            test = package,
            **({"version": value} if value else {}),
        )
        test(
            name = runtime + "_test",
            target_under_test = ":" + runtime,
            **({"version": value or ""} if test == _version_test else {}),
        )
        tests.append(":" + runtime + "_test")
    native.test_suite(name = name, tests = tests)
