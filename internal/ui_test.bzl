"""Checks the UI launcher's import path for root and external modules."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":ui.bzl", "runfiles_import")

_CTX = struct(workspace_name = "_main")
_LAUNCHER = struct(short_path = "app/e2e/ui_ui_inputs.mjs")

def _root_module_test_impl(ctx):
    env = unittest.begin(ctx)
    resolver = struct(short_path = "internal/ui-resolver.mjs")
    asserts.equals(env, "./../../internal/ui-resolver.mjs", runfiles_import(_CTX, resolver, _LAUNCHER))
    return unittest.end(env)

def _external_module_test_impl(ctx):
    env = unittest.begin(ctx)
    resolver = struct(short_path = "../rules+/internal/ui-resolver.mjs")
    asserts.equals(env, "./../../../rules+/internal/ui-resolver.mjs", runfiles_import(_CTX, resolver, _LAUNCHER))
    return unittest.end(env)

_root_module_test = unittest.make(_root_module_test_impl)
_external_module_test = unittest.make(_external_module_test_impl)

def ui_tests(name):
    unittest.suite(name, _root_module_test, _external_module_test)
