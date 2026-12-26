"""Analysis checks for browser suite inputs."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _directory_impl(ctx):
    output = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run_shell(outputs = [output], command = 'mkdir -p "$1"', arguments = [output.path])
    return [DefaultInfo(files = depset([output]))]

directory = rule(implementation = _directory_impl)

def _runtime_root_impl(ctx):
    # The smallest tree a browser_runtime descriptor can point at: both
    # architectures' loaders so the x64 and arm64 runtimes can share one root.
    output = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run_shell(
        outputs = [output],
        command = "\n".join([
            "set -eu",
            'cd "$1"',
            "mkdir -p bin fonts lib",
            "for f in chrome node lib/ld-linux-x86-64.so.2 lib/ld-linux-aarch64.so.1; do printf '#!/bin/sh\\n' > \"$f\"; chmod 755 \"$f\"; done",
            ": > bin/bash",
            ": > fonts/fonts.conf",
        ]),
        arguments = [output.path],
    )
    return [DefaultInfo(files = depset([output]))]

runtime_root = rule(implementation = _runtime_root_impl)

def _typed_fixture_impl(ctx):
    spec = ctx.actions.declare_file("typed.browser.spec.js")
    asset = ctx.actions.declare_file("fixture-asset.txt")
    check = ctx.actions.declare_file("semantic-check.txt")
    for output in [spec, asset, check]:
        ctx.actions.write(output, "")
    return [
        DefaultInfo(files = depset([spec]), runfiles = ctx.runfiles(files = [asset])),
        OutputGroupInfo(transitive_typecheck = depset([check])),
    ]

typed_fixture = rule(implementation = _typed_fixture_impl)

def _runtime_inputs_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)
    files = target[DefaultInfo].default_runfiles.files.to_list()
    names = [file.basename for file in files]
    asserts.true(env, "typed.browser.spec.js" in names)
    asserts.true(env, "fixture-asset.txt" in names)
    asserts.false(env, "semantic-check.txt" in names)

    # Bazel folds the validation outputs it will run for this target, excluding
    # exec and tool dependencies, into its own `_validation` output group.
    groups = target[OutputGroupInfo] if OutputGroupInfo in target else struct()
    validations = [file.basename for file in getattr(groups, "_validation", depset()).to_list()]
    asserts.true(env, any([name.endswith(".validated.json") for name in validations]), "Tests must depend on package validation")
    asserts.false(env, any([name.endswith(".validated.json") for name in names]), "Package validation must not be a runtime input")
    harness = [file for file in files if file.basename.endswith(".suite")]
    asserts.equals(env, 1, len(harness))
    asserts.true(env, harness[0].is_directory)
    actions = [action for action in analysistest.target_actions(env) if action.mnemonic == "CopyToDirectory" and harness[0] in action.outputs.to_list()]
    asserts.equals(env, 1, len(actions))
    asserts.true(env, harness[0] in actions[0].outputs.to_list())
    return analysistest.end(env)

runtime_inputs_test = analysistest.make(_runtime_inputs_test_impl)

def _harness_selection_test_impl(ctx):
    env = analysistest.begin(ctx)
    action = [action for action in analysistest.target_actions(env) if action.mnemonic == "CopyToDirectory"][0]
    config = [a for a in analysistest.target_actions(env) if a.mnemonic == "FileWrite" and a.outputs.to_list()[0].path == action.argv[1]][0]
    configuration = json.decode(config.content)
    destinations = configuration["replace_prefixes"]
    captures = [source for source, destination in destinations.items() if destination == ".rules-visual.spec.js"]
    asserts.equals(env, 1 if ctx.attr.gallery else 0, len(captures))
    inputs = [file.path for file in action.inputs.to_list()]
    for source in configuration["files"]:
        asserts.true(env, source["path"] in inputs, "Mapped source must be a declared action input: " + source["path"])

    # Ordinary suites should not depend on an unused capture template either.
    asserts.equals(env, ctx.attr.gallery, any([file.basename == "capture.js" for file in action.inputs.to_list()]))
    return analysistest.end(env)

harness_selection_test = analysistest.make(
    _harness_selection_test_impl,
    attrs = {"gallery": attr.bool()},
)
