"""Execute compiled browser inputs with a reusable Playwright runtime."""

load("@aspect_rules_js//js:defs.bzl", "js_library", "js_test")
load("@bazel_lib//lib:copy_to_directory.bzl", "copy_to_directory_bin_action")
load("@bazel_lib//lib:paths.bzl", "to_repository_relative_path", "to_rlocation_path")
load("//playwright:assembly.bzl", "browser_directory")
load("//playwright:defs.bzl", "BrowserRuntimeInfo", "HostBrowsersInfo", "PlaywrightInfo")
load("//playwright:paths.bzl", "relative_path")
load(":isolated.bzl", "isolated_browser_test")
load(":job.bzl", "write_job")
load(":matching.bzl", "matching_config")
load(":runtime_inputs.bzl", "compiled_runtime_runfiles")
load(":snapshots.bzl", "snapshot_update")
load(":ui.bzl", "BrowserSuiteInfo", "suite_inputs", "suite_platform")

ShellInfo = provider(fields = ["directory", "entry_point"])

def _shell_impl(ctx):
    if not ctx.file.assets.is_directory:
        fail("shell assets must be a built directory target")
    entry = ctx.attr.entry_point
    if entry.startswith("/") or any([p in ["", ".", ".."] for p in entry.split("/")]) or not entry.endswith(".html"):
        fail("entry_point must be a relative HTML path without dot segments")
    return [
        DefaultInfo(files = depset([ctx.file.assets]), runfiles = ctx.runfiles(files = [ctx.file.assets])),
        ShellInfo(directory = to_rlocation_path(ctx, ctx.file.assets), entry_point = entry),
    ]

browser_shell = rule(
    implementation = _shell_impl,
    attrs = {
        "assets": attr.label(mandatory = True, allow_single_file = True),
        "entry_point": attr.string(default = "index.html"),
    },
)

def _compiled(ctx, target, label):
    if not target:
        return None
    files = [f for f in target[DefaultInfo].files.to_list() if f.extension in ["js", "mjs"]]
    if len(files) != 1 or files[0].is_source:
        fail(label + " must supply one compiled JavaScript module")
    return to_rlocation_path(ctx, files[0])

def _host_browser_path(ctx):
    target = ctx.attr.host_browsers
    if not target:
        return None
    if ctx.attr.browser:
        fail("host_browsers cannot be combined with browser")
    if ctx.attr.browser_path_env:
        fail("host_browsers cannot be combined with PLAYWRIGHT_BROWSERS_PATH in env or env_inherit")
    if HostBrowsersInfo in target:
        return target[HostBrowsersInfo].path
    files = ctx.files.host_browsers
    if len(files) != 1 or not files[0].is_directory:
        fail("host_browsers must provide a single directory or playwright_browsers_path")
    return to_rlocation_path(ctx, files[0])

def _linux_arch(ctx):
    if ctx.target_platform_has_constraint(ctx.attr._linux[platform_common.ConstraintValueInfo]):
        for arch in ["x64", "arm64"]:
            if ctx.target_platform_has_constraint(getattr(ctx.attr, "_" + arch)[platform_common.ConstraintValueInfo]):
                return arch
    return "another platform"

def _inputs_impl(ctx):
    host_browser_path = _host_browser_path(ctx)
    tests = [f for f in ctx.files.tests if f.basename.endswith(".spec.js")]
    if ctx.attr.mode == "component":
        tests = [f for f in tests if f.basename.endswith(".browser.spec.js")]
    elif ctx.attr.mode == "e2e":
        tests = [f for f in tests if not f.basename.endswith(".browser.spec.js") and not f.basename.endswith(".visual.spec.js")]
    if ctx.attr.mode != "visual" and (not tests or any([f.is_source for f in tests])):
        fail("tests must supply compiled JavaScript specs")
    runtime = ctx.attr.playwright[PlaywrightInfo]
    shell = ctx.attr.shell[ShellInfo] if ctx.attr.shell else None

    # A directory artifact preserves real spec files during remote runfile
    # mapping. Playwright does not discover individually symlinked specs.
    harness = ctx.actions.declare_directory(ctx.label.name + ".suite")
    package = ctx.actions.declare_file(ctx.label.name + ".suite-package.json")
    ctx.actions.write(package, '{"type":"module"}')
    templates = ctx.files._harness_templates
    destinations = {to_repository_relative_path(file): file.basename for file in templates}
    destinations[to_repository_relative_path(package)] = "package.json"
    if ctx.attr.mode == "visual":
        templates = templates + [ctx.file._capture_template]
        destinations[to_repository_relative_path(ctx.file._capture_template)] = ".rules-visual.spec.js"
    copy_to_directory_bin_action(
        ctx,
        name = ctx.label.name,
        dst = harness,
        copy_to_directory_bin = ctx.toolchains["@bazel_lib//lib:copy_to_directory_toolchain_type"].copy_to_directory_info.bin,
        files = templates + [package],
        root_paths = [],
        include_external_repositories = ["**"],
        replace_prefixes = destinations,
        hardlink = "off",
    )
    browser = ctx.attr.browser[BrowserRuntimeInfo] if ctx.attr.browser else None
    browser_cache = None
    if browser and browser.descriptor.get("ffmpeg"):
        browser_cache = browser_directory(ctx, {
            "mode": "ffmpeg-cache",
            "core": runtime.core_file.path,
            "runtime": browser.root_file.path,
            "ffmpeg": browser.descriptor["ffmpeg"],
        }, [runtime.core_file, browser.root_file], name = ctx.label.name + ".browser-cache").directory
    result = ctx.actions.declare_file(ctx.label.name + ".json")
    source_prefix = ctx.label.package + "/" if ctx.label.package else ""
    job = {
        "workspace": ctx.workspace_name,
        "mode": ctx.attr.mode,
        "playwright": {"test": runtime.test, "core": runtime.core},
        "harness": to_rlocation_path(ctx, harness),
        "hook": to_rlocation_path(ctx, ctx.file._hook),
        "serverEntry": to_rlocation_path(ctx, ctx.file._server_entry),
        "tests": [to_rlocation_path(ctx, f) for f in tests],
        "config": _compiled(ctx, ctx.attr.config, "config"),
        "matching": _compiled(ctx, ctx.attr.matching, "matching"),
        "server": _compiled(ctx, ctx.attr.server, "server"),
        "shell": {
            "directory": shell.directory,
            "entryPoint": shell.entry_point,
            # A declared browser never outlives the build it loads.
            "immutable": browser != None,
        } if shell else None,
        "browsersPath": to_rlocation_path(ctx, browser_cache) if browser_cache else host_browser_path,
        "baseUrl": ctx.attr.base_url or None,
        "baseUrlEnv": ctx.attr.base_url_env or None,
        "envNames": ctx.attr.env_names,
        "baselines": source_prefix + ctx.attr.baseline_dir if ctx.attr.baseline_dir else None,
        "snapshots": source_prefix + ctx.attr.snapshot_dir if ctx.attr.snapshot_dir else None,
        "timeoutSeconds": ctx.attr.timeout_seconds,
    }
    write_job(ctx, result, job | {"self": to_rlocation_path(ctx, result)})
    inputs = ctx.runfiles(files = [result, harness] + ctx.files._runtime + ([browser_cache] if browser_cache else []))
    compiled_inputs = ctx.attr.tests + [ctx.attr.config, ctx.attr.matching, ctx.attr.server, ctx.attr.shell]
    unfiltered_inputs = [ctx.attr.playwright, ctx.attr.browser] + ctx.attr.sources
    directories = {}

    # Explicit data and runtime packages win when also present in compiled inputs.
    for target in unfiltered_inputs:
        if not target:
            continue
        info = target[DefaultInfo]
        files = info.files.to_list()
        for runfiles in [info.default_runfiles, info.data_runfiles]:
            if runfiles:
                files.extend(runfiles.files.to_list())
                files.extend([entry.target_file for entry in runfiles.symlinks.to_list() + runfiles.root_symlinks.to_list()])
        for file in files:
            if file.is_directory:
                directories[file] = file
    for target in compiled_inputs + unfiltered_inputs:
        if target:
            if ctx.attr.runtime_only and target in compiled_inputs:
                inputs = inputs.merge(compiled_runtime_runfiles(ctx, target, directories))
            else:
                inputs = inputs.merge(target[DefaultInfo].default_runfiles)
                inputs = inputs.merge(ctx.runfiles(transitive_files = target[DefaultInfo].files))
    ui_runfiles = ctx.runfiles(files = tests)
    for target in ctx.attr.tests + ctx.attr.sources:
        if target:
            ui_runfiles = ui_runfiles.merge(target[DefaultInfo].default_runfiles).merge(ctx.runfiles(transitive_files = target[DefaultInfo].files))
    return [
        DefaultInfo(files = depset([result]), runfiles = inputs),
        BrowserSuiteInfo(owner = ctx.label.same_package_label(ctx.attr.suite_name), tests = tests, runfiles = ui_runfiles, mode = ctx.attr.mode, job = job, browser = browser, browser_label = str(ctx.attr.browser.label) if browser else None, platform_arch = _linux_arch(ctx)),
    ]

_inputs = rule(
    implementation = _inputs_impl,
    cfg = suite_inputs,
    toolchains = ["@bazel_lib//lib:copy_to_directory_toolchain_type"],
    attrs = {
        "suite_name": attr.string(mandatory = True),
        "tests": attr.label(cfg = suite_platform),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
        "config": attr.label(allow_files = True),
        "matching": attr.label(allow_files = True),
        "server": attr.label(allow_files = True),
        "shell": attr.label(providers = [ShellInfo]),
        "playwright": attr.label(providers = [PlaywrightInfo]),
        "browser": attr.label(providers = [BrowserRuntimeInfo]),
        "sources": attr.label(cfg = suite_platform),
        "mode": attr.string(mandatory = True, values = ["component", "e2e", "process", "visual", "visual-spec"]),
        "runtime_only": attr.bool(default = True),
        "host_browsers": attr.label(),
        "browser_path_env": attr.bool(),
        "base_url": attr.string(),
        "base_url_env": attr.string(),
        "env_names": attr.string_list(),
        "baseline_dir": attr.string(),
        "snapshot_dir": attr.string(),
        "timeout_seconds": attr.int(mandatory = True),
        "_browser_files": attr.label(default = Label("//playwright:browser_files"), executable = True, cfg = "exec"),
        "_capture_template": attr.label(default = Label("//runtime:capture_template"), allow_single_file = True),
        "_harness_templates": attr.label(default = Label("//runtime:harness_templates")),
        "_hook": attr.label(default = Label("//runtime:declared-inputs-hook.js"), allow_single_file = True),
        "_server_entry": attr.label(default = Label("//runtime:server.js"), allow_single_file = True),
        "_runtime": attr.label(default = Label("//runtime:files")),
        "_linux": attr.label(default = "@platforms//os:linux"),
        "_x64": attr.label(default = "@platforms//cpu:x86_64"),
        "_arm64": attr.label(default = "@platforms//cpu:arm64"),
    },
)

def _check_options(
        mode,
        browser,
        server,
        shell,
        base_url,
        base_url_env,
        capture_manifest,
        config,
        matching,
        snapshot_dir,
        snapshots,
        baseline_dir,
        placement,
        env,
        env_inherit,
        test_env_inherit,
        execution_timeout_seconds):
    visual = mode in ["visual", "visual-spec"]
    if visual and not browser:
        fail("VRT requires browser = <caller-owned browser_runtime target>")
    if placement and not browser:
        fail("%s select a browser executor and require browser" % ", ".join(placement))
    if browser and (env_inherit or test_env_inherit != None):
        fail("Isolated browser tests require explicit env values instead of env_inherit")
    if type(test_env_inherit) == "list":
        missing = [key for key in test_env_inherit if key not in env_inherit]
        if missing:
            fail("test_env_inherit names must also be listed in env_inherit so the launcher forwards them: %s" % ", ".join(missing))
    if browser and base_url_env and base_url_env not in env:
        fail("base_url_env must have an explicit env value when browser is set")
    if mode == "process" and (browser or server or shell or base_url or base_url_env):
        fail("Process-owned tests use their own executables and config; browser, server, shell, and remote URL options are unsupported")
    if any([key.startswith("VRT_") for key in env.keys() + env_inherit]):
        fail("VRT_* environment names are reserved for the browser runtime")
    if capture_manifest and mode != "visual":
        fail("capture_manifest is only supported by component_visual_test")
    if matching != None and not visual:
        fail("matching is only supported by visual targets")
    if snapshot_dir != None:
        if browser:
            fail("snapshot_dir supports host E2E, component, and process-owned tests; visual targets use baseline_dir")
        relative_path(snapshot_dir, "snapshot_dir")
    elif snapshots:
        fail("snapshots requires snapshot_dir")
    relative_path(baseline_dir, "baseline_dir")
    if execution_timeout_seconds <= 0:
        fail("execution_timeout_seconds must be positive")
    sources = len([v for v in [server, shell, base_url, base_url_env] if v != None])
    if mode != "process" and (sources > 1 or (sources == 0 and not config)):
        fail("Supply one of server, shell, base_url, base_url_env, or a config with use.baseURL")
    if base_url_env != None and (not base_url_env or base_url_env.startswith("VRT_")):
        fail("base_url_env must be a nonempty consumer environment name")
    if base_url == "":
        fail("base_url must not be empty")

def browser_test(
        name,
        mode,
        tests = None,
        capture_manifest = None,
        server = None,
        shell = None,
        base_url = None,
        base_url_env = None,
        playwright = Label("//runtime:playwright"),
        browser = None,
        host_browsers = None,
        executor = None,
        arch = None,
        platform = None,
        config = None,
        matching = None,
        baselines = [],
        baseline_dir = "__screenshots__",
        snapshot_dir = None,
        snapshots = [],
        data = [],
        env = {},
        env_inherit = [],
        test_env_inherit = None,
        tags = [],
        timeout = "long",
        shard_count = 0,
        execution_timeout_seconds = 180,
        args = [],
        exec_properties = {},
        runtime_only = True,
        target_compatible_with = []):
    """Internal common implementation; public wrappers select the test mode."""
    visual = mode in ["visual", "visual-spec"]
    process_owned = mode == "process"
    _check_options(
        mode = mode,
        browser = browser,
        server = server,
        shell = shell,
        base_url = base_url,
        base_url_env = base_url_env,
        capture_manifest = capture_manifest,
        config = config,
        matching = matching,
        snapshot_dir = snapshot_dir,
        snapshots = snapshots,
        baseline_dir = baseline_dir,
        placement = [option for option, value in {"executor": executor, "arch": arch, "platform": platform}.items() if value],
        env = env,
        env_inherit = env_inherit,
        test_env_inherit = test_env_inherit,
        execution_timeout_seconds = execution_timeout_seconds,
    )
    if base_url_env and base_url_env not in env and base_url_env not in env_inherit:
        if test_env_inherit != None:
            fail("base_url_env must be in env or env_inherit when test_env_inherit is set")
        env_inherit = env_inherit + [base_url_env]
    if type(matching) == "dict":
        matching_config(
            name = name + "_matching",
            options = matching,
            tags = tags,
            target_compatible_with = target_compatible_with,
        )
        matching = ":" + name + "_matching"
    if host_browsers:
        data = data + [host_browsers]
    js_library(name = name + "_sources", srcs = baselines + snapshots, data = data, copy_data_to_bin = not process_owned, target_compatible_with = target_compatible_with)
    _inputs(
        name = name + "_inputs",
        suite_name = name,
        tests = tests,
        server = server,
        shell = shell,
        playwright = playwright,
        browser = browser,
        host_browsers = host_browsers,
        browser_path_env = "PLAYWRIGHT_BROWSERS_PATH" in env or "PLAYWRIGHT_BROWSERS_PATH" in env_inherit,
        base_url = base_url,
        base_url_env = base_url_env,
        env_names = env.keys() + env_inherit,
        baseline_dir = baseline_dir if visual else None,
        snapshot_dir = snapshot_dir,
        timeout_seconds = execution_timeout_seconds,
        config = config,
        matching = matching,
        sources = ":" + name + "_sources",
        mode = mode,
        runtime_only = runtime_only,
        target_compatible_with = target_compatible_with,
    )
    if browser:
        arch = arch or "x64"
        if arch not in ["x64", "arm64"]:
            fail("arch must be x64 or arm64")
        isolated_browser_test(
            name = name,
            gallery = mode == "visual",
            baseline_dir = baseline_dir if visual else None,
            capture_manifest = capture_manifest,
            env = env,
            args = args,
            data = data,
            arch = arch,
            executor = executor,
            platform = platform or Label("//internal:linux_" + ("amd64" if arch == "x64" else "arm64")),
            exec_properties = exec_properties,
            tags = tags,
            timeout = timeout,
            shard_count = shard_count,
            target_compatible_with = target_compatible_with,
        )
        return
    launcher = Label("//launcher:target")
    common = dict(
        copy_data_to_bin = False,
        entry_point = Label("//runtime:host_entry"),
        data = [":" + name + "_inputs", launcher] + data,
        env = env | {
            # Keep module resolution inside runfiles, including when a nested
            # js_binary caller exported a different value.
            "JS_BINARY__PATCH_NODE_FS": "1",
            "VRT_JOB": "$(rlocationpath :%s_inputs)" % name,
            "VRT_LAUNCHER": "$(rlocationpath %s)" % launcher,
        },
    )
    browser_env_inherit = [
        key
        for key in ["PLAYWRIGHT_BROWSERS_PATH"]
        if not process_owned and not host_browsers and key not in env and key not in env_inherit
    ]

    # A remote executor would receive the caller's inherited values, often
    # credentials, in the action it stores and runs. PLAYWRIGHT_BROWSERS_PATH
    # carries none. A caller passing test_env_inherit guards those values itself.
    host_tags = ["no-remote-exec"] if test_env_inherit == None and env_inherit and "no-remote-exec" not in tags else []

    # UI collection needs the descriptor, not a separate copy of the test runtime.
    # Leave configurable data intact: Bazel does not support nested selects.
    host = dict(common)
    if type(data) == "list":
        test_execution = Label("//internal:test_execution")
        host["data"] = select({test_execution: common["data"], "//conditions:default": [":" + name + "_inputs"]})
        host["env"] = select({test_execution: common["env"], "//conditions:default": {}})
    js_test(
        name = name,
        patch_node_fs = True,
        args = args,
        env_inherit = browser_env_inherit + (env_inherit if test_env_inherit == None else test_env_inherit),
        tags = [{"component": "component_browser_test", "e2e": "e2e_test", "process": "browser_process_test"}[mode]] + tags + host_tags,
        timeout = timeout,
        shard_count = shard_count,
        exec_properties = exec_properties,
        target_compatible_with = target_compatible_with,
        **host,
    )

    if snapshot_dir:
        snapshot_update(name, snapshot_dir, common, args, tags, target_compatible_with)
