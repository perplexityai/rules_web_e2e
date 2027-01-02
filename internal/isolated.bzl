"""Tests and capture actions that run a declared browser on a browser executor."""

load("@bazel_lib//lib:paths.bzl", "to_rlocation_path")
load("//execution:toolchain.bzl", "TOOLCHAIN_TYPE")
load(":job.bzl", "write_job")
load(":snapshots.bzl", "source_update")
load(":ui.bzl", "BrowserSuiteInfo")

def _linux_impl(_settings, attr):
    return {"//command_line_option:platforms": [str(attr.platform)]}

_linux = transition(
    implementation = _linux_impl,
    inputs = [],
    outputs = ["//command_line_option:platforms"],
)

_CACHE_TAGS = ["no-cache", "no-remote-cache", "no-remote-cache-upload"]

# Bazel 9 runs tests in a separate `test` group that ignores the target's
# toolchains and `exec_compatible_with`. Naming the default group keeps a test on
# the platform, and so the worker properties, its launcher was resolved for.
_DEFAULT_EXEC_GROUP = "default-exec-group"

def _launch(ctx, job_suffix, args = [], manifest = None):
    """Declares an executable launcher with its job; returns everything that runs it."""
    suite = ctx.attr.inputs[0][BrowserSuiteInfo]
    browser = suite.browser
    executor = ctx.toolchains[TOOLCHAIN_TYPE]
    for actual, source in [(browser.descriptor["arch"], "browser runtime"), (suite.platform_arch, "platform")]:
        if actual != executor.arch:
            fail("%s is for %s, but arch selects %s" % (source, actual, executor.arch))

    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(output = executable, target_file = executor.launcher, is_executable = True)
    job = ctx.actions.declare_file(ctx.label.name + job_suffix)
    declared = ctx.attr.inputs[0][DefaultInfo].default_runfiles
    inputs = declared.merge(ctx.runfiles(files = [manifest] if manifest else []))
    locations = ctx.attr.data + ctx.attr.inputs
    write_job(ctx, job, suite.job | {
        "self": to_rlocation_path(ctx, job),
        "executor": executor.executor,
        "isolation": executor.isolation,
        "bwrap": to_rlocation_path(ctx, executor.bwrap) if executor.bwrap else None,
        "browser": {key: browser.descriptor[key] for key in ["root", "node", "executable", "libraryDirs", "fontconfig", "arch", "loader"]} | {
            # Names the target in errors about its descriptor.
            "label": suite.browser_label,
        },
        "manifest": to_rlocation_path(ctx, manifest) if manifest else None,
        "env": {key: ctx.expand_location(value, targets = locations) for key, value in ctx.attr.env.items()},
        "args": [ctx.expand_location(value, targets = locations) for value in args],
    }, runfiles = inputs if executor.bwrap else None)
    launcher = ctx.runfiles(files = [executable, job]).merge(executor.runfiles)
    return struct(
        declared = declared.merge(launcher),
        executable = executable,
        executor = executor,
        job = job,
        runfiles = inputs.merge(launcher),
        suite = suite,
    )

def _prerequisites(manifest):
    """What must exist before the browser runs; listing a gallery already runs it."""
    groups = manifest[OutputGroupInfo] if OutputGroupInfo in manifest else None
    return groups.inputs if groups and "inputs" in groups else manifest[DefaultInfo].files

def _runner_inputs(ctx):
    runner = ctx.attr.runner[DefaultInfo]
    return depset(transitive = [runner.files, runner.default_runfiles.files, ctx.attr.runner[_RunnerInfo].located])

def _test_impl(ctx):
    launch = _launch(ctx, ".job.json", manifest = ctx.file.manifest)
    runfiles = launch.runfiles
    prerequisites = _prerequisites(ctx.attr.manifest) if ctx.attr.manifest else depset()
    environment = {"LANG": "C.UTF-8", "TZ": "UTC", "USER": "test"}
    tools = launch.executor.test_tools
    if tools:
        # Bazel's own wrapper runs on a minimal worker before the launcher does.
        # BASH_ENV is its only hook for supplying the utilities it calls.
        setup = ctx.actions.declare_file(ctx.label.name + ".bash-env")
        ctx.actions.write(setup, "\n".join([
            "unset BASH_ENV",
            'case "$TEST_SRCDIR" in /*) ;; *) export TEST_SRCDIR="$PWD/$TEST_SRCDIR" ;; esac',
            'source "$TEST_SRCDIR/%s"' % to_rlocation_path(ctx, tools.shell_setup),
        ]) + "\n")
        runfiles = runfiles.merge(ctx.runfiles(files = [setup]))
        prerequisites = depset([setup], transitive = [prerequisites])
        environment["BASH_ENV"] = launch.executable.path + ".runfiles/" + to_rlocation_path(ctx, setup)
    return [
        DefaultInfo(executable = launch.executable, runfiles = runfiles),
        OutputGroupInfo(inputs = depset(transitive = [launch.declared.files, prerequisites])),
        testing.TestEnvironment(environment),
        testing.ExecutionInfo(launch.executor.execution_requirements, exec_group = _DEFAULT_EXEC_GROUP),
        launch.suite,
    ]

def _runner_impl(ctx):
    launch = _launch(ctx, ".run.json", args = ctx.attr.arguments)
    return [
        DefaultInfo(executable = launch.executable, runfiles = launch.runfiles),
        _RunnerInfo(
            job = to_rlocation_path(ctx, launch.job),
            located = depset(transitive = [target[DefaultInfo].files for target in ctx.attr.data + ctx.attr.inputs]),
        ),
    ]

_RunnerInfo = provider(fields = {
    "job": "Runfiles path of the launcher job.",
    "located": "Files that `$(execpath ...)` can name, which an action needs outside its runfiles too.",
})

_LAUNCH_ATTRS = {
    "inputs": attr.label(mandatory = True, providers = [BrowserSuiteInfo], cfg = _linux),
    "data": attr.label_list(allow_files = True, cfg = _linux),
    "env": attr.string_dict(),
    "platform": attr.label(mandatory = True),
    "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
}

_isolated_test = rule(
    implementation = _test_impl,
    attrs = _LAUNCH_ATTRS | {"manifest": attr.label(allow_single_file = [".json"])},
    test = True,
    toolchains = [TOOLCHAIN_TYPE],
)

_runner = rule(
    implementation = _runner_impl,
    attrs = _LAUNCH_ATTRS | {"arguments": attr.string_list()},
    executable = True,
    toolchains = [TOOLCHAIN_TYPE],
)

def _run(ctx, action, output, options = [], inputs = [], description = None):
    arguments = ctx.actions.args()
    arguments.add("launch")
    arguments.add(ctx.attr.runner[_RunnerInfo].job, format = "--job=%s")
    arguments.add(action, format = "--action=%s")
    arguments.add_all([output], format_each = "--output=%s", expand_directories = False)
    arguments.add_all(options)
    ctx.actions.run(
        executable = ctx.attr.runner[DefaultInfo].files_to_run,
        arguments = [arguments],
        inputs = depset(inputs, transitive = [ctx.attr.runner[_RunnerInfo].located]),
        outputs = [output],
        execution_requirements = ctx.toolchains[TOOLCHAIN_TYPE].execution_requirements | {tag: "1" for tag in ctx.attr.tags if tag in _CACHE_TAGS},
        mnemonic = "VrtCapture",
        progress_message = description,
        toolchain = TOOLCHAIN_TYPE,
    )

def _manifest_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name + ".json")
    _run(ctx, "discover", output, description = "Listing captures for %{label}")
    return [
        DefaultInfo(files = depset([output]), runfiles = ctx.runfiles(files = [output])),
        OutputGroupInfo(inputs = _runner_inputs(ctx)),
    ]

_RUN_ATTRS = {"runner": attr.label(mandatory = True, executable = True, cfg = "target")}

# Listing captures once lets every shard select from the same gallery.
_manifest = rule(
    implementation = _manifest_impl,
    attrs = _RUN_ATTRS,
    toolchains = [TOOLCHAIN_TYPE],
)

def _capture_impl(ctx):
    output = ctx.actions.declare_directory(ctx.label.name + ".results")
    manifest = ctx.files.manifest
    options = ["--manifest=" + file.path for file in manifest]
    shards = ctx.attr.shards
    outputs = [output] if shards == 1 else [
        ctx.actions.declare_directory("%s.shards/%d" % (ctx.label.name, index + 1))
        for index in range(shards)
    ]
    for index, shard in enumerate(outputs):
        _run(
            ctx,
            "capture",
            shard,
            options = options + (["--shard=%d/%d" % (index + 1, shards)] if shards > 1 else []),
            inputs = manifest,
            description = "Capturing %%{label}%s" % (" (%d of %d)" % (index + 1, shards) if shards > 1 else ""),
        )
    if shards > 1:
        executor = ctx.toolchains[TOOLCHAIN_TYPE]
        merge = ctx.actions.args()
        merge.add("merge")
        merge.add_all([output] + outputs, expand_directories = False)
        ctx.actions.run(
            executable = executor.launcher,
            arguments = [merge],
            inputs = outputs,
            outputs = [output],
            execution_requirements = executor.execution_requirements,
            # Worker configs route this mnemonic to the browser executor.
            mnemonic = "VrtCapture",
            toolchain = TOOLCHAIN_TYPE,
        )
    return [
        DefaultInfo(files = depset([output]), runfiles = ctx.runfiles(files = [output])),
        OutputGroupInfo(inputs = _runner_inputs(ctx)),
    ]

_capture = rule(
    implementation = _capture_impl,
    attrs = _RUN_ATTRS | {
        "manifest": attr.label(allow_single_file = [".json"]),
        "shards": attr.int(default = 1),
    },
    toolchains = [TOOLCHAIN_TYPE],
)

def isolated_browser_test(
        name,
        gallery,
        baseline_dir,
        capture_manifest,
        env,
        args,
        data,
        arch,
        executor,
        platform,
        exec_properties,
        tags,
        timeout,
        shard_count,
        target_compatible_with):
    """Test on a browser executor and, for visual suites, capture new baselines there."""
    execution = dict(
        exec_compatible_with = [
            Label("@platforms//os:linux"),
            Label("@platforms//cpu:" + {"x64": "x86_64", "arm64": "aarch64"}[arch]),
        ] + ([executor] if executor else []),
        exec_properties = exec_properties,
        target_compatible_with = target_compatible_with,
    )
    launch = dict(
        inputs = ":" + name + "_inputs",
        data = data,
        env = env,
        platform = platform,
    ) | execution
    visual = baseline_dir != None
    manual = [tag for tag in tags if tag == "manual"]
    runner = name + "_runner"
    if visual:
        _runner(name = runner, arguments = args, tags = manual, **launch)
    manifest = capture_manifest
    if gallery and not manifest:
        manifest = name + "_manifest"
        _manifest(name = manifest, runner = ":" + runner, tags = ["manual"] + [tag for tag in tags if tag != "manual"], **execution)
    _isolated_test(
        name = name,
        args = args,
        manifest = manifest,
        tags = ["visual_test" if visual else "browser_test"] + tags,
        timeout = timeout,
        shard_count = shard_count,
        **launch,
    )
    if not visual:
        return
    capture = name + "_capture"
    _capture(
        name = capture,
        runner = ":" + runner,
        manifest = manifest,
        shards = max(shard_count or 1, 1),
        tags = ["manual"] + [tag for tag in tags if tag != "manual"],
        **execution,
    )
    source_update(name, capture, "artifacts/reference", baseline_dir, visual = True, target_compatible_with = target_compatible_with)
