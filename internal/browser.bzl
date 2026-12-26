"""Execute compiled browser inputs with a reusable Playwright runtime."""

load("@aspect_rules_js//js:defs.bzl", "js_library", "js_test")
load("@bazel_lib//lib:copy_to_directory.bzl", "copy_to_directory_bin_action")
load("@bazel_lib//lib:paths.bzl", "to_repository_relative_path", "to_rlocation_path")
load("//playwright:assembly.bzl", "browser_directory")
load("//playwright:defs.bzl", "BrowserRuntimeInfo", "HostBrowsersInfo", "PlaywrightInfo")
load(":matching.bzl", "matching_config")
load(":remote.bzl", "remote_browser_test")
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
    visual = ctx.attr.mode in ["visual", "visual-spec"]
    if visual and not ctx.attr.browser:
        fail("VRT requires a declared browser_runtime via browser")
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
    file_environment = {
        "VRT_CONFIG_OVERRIDE": _compiled(ctx, ctx.attr.config, "config"),
        "VRT_MATCHING": _compiled(ctx, ctx.attr.matching, "matching"),
        "VRT_CUSTOM_SERVER": _compiled(ctx, ctx.attr.server, "server"),
        "VRT_SHELL": shell.directory if shell else None,
        "VRT_VISUAL_CATALOG": to_rlocation_path(ctx, ctx.file.capture_manifest) if ctx.file.capture_manifest else None,
        "PLAYWRIGHT_BROWSERS_PATH": to_rlocation_path(ctx, browser_cache) if browser_cache else host_browser_path,
    }
    result = ctx.actions.declare_file(ctx.label.name + ".json")
    job = {
        "fileEnvironment": {name: value for name, value in file_environment.items() if value != None},
        "environment": {
            "VRT_SHELL_ENTRY": shell.entry_point,
            "VRT_CACHE_STATIC": "1" if ctx.attr.cache_static else "0",
        } if shell else {},
        "harness": to_rlocation_path(ctx, harness),
        "tests": [to_rlocation_path(ctx, f) for f in tests],
        "playwright": {
            "test": runtime.test,
            "core": runtime.core,
            "version": runtime.version,
        },
        "browser": ctx.attr.browser[BrowserRuntimeInfo].descriptor if ctx.attr.browser else None,
    }
    if ctx.attr.browser:
        # Names the target in runtime errors about its descriptor.
        job["browserLabel"] = str(ctx.attr.browser.label)
    ctx.actions.write(result, json.encode(job))
    inputs = ctx.runfiles(files = [result, harness] + ([ctx.file.capture_manifest] if ctx.file.capture_manifest else []) + ([browser_cache] if browser_cache else []))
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
        BrowserSuiteInfo(owner = ctx.label.same_package_label(ctx.attr.suite_name), tests = tests, runfiles = ui_runfiles, mode = ctx.attr.mode),
    ]

_inputs = rule(
    implementation = _inputs_impl,
    cfg = suite_inputs,
    toolchains = ["@bazel_lib//lib:copy_to_directory_toolchain_type"],
    attrs = {
        "suite_name": attr.string(mandatory = True),
        "tests": attr.label(cfg = suite_platform),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
        "capture_manifest": attr.label(allow_single_file = [".json"]),
        "config": attr.label(allow_files = True),
        "matching": attr.label(allow_files = True),
        "server": attr.label(allow_files = True),
        "shell": attr.label(providers = [ShellInfo]),
        "cache_static": attr.bool(),
        "playwright": attr.label(providers = [PlaywrightInfo]),
        "browser": attr.label(providers = [BrowserRuntimeInfo]),
        "sources": attr.label(cfg = suite_platform),
        "mode": attr.string(mandatory = True, values = ["component", "e2e", "process", "visual", "visual-spec"]),
        "runtime_only": attr.bool(default = True),
        "host_browsers": attr.label(),
        "browser_path_env": attr.bool(),
        "_browser_files": attr.label(default = Label("//playwright:browser_files"), executable = True, cfg = "exec"),
        "_capture_template": attr.label(default = Label("//runtime:capture_template"), allow_single_file = True),
        "_harness_templates": attr.label(default = Label("//runtime:harness_templates")),
    },
)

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
        target_platform = None,
        target_arch = "x64",
        worker_sha256 = None,
        host_vrt = False,
        execution = "actiond",
        config = None,
        matching = None,
        baselines = [],
        baseline_dir = "__screenshots__",
        snapshot_dir = None,
        snapshots = [],
        data = [],
        env = {},
        env_inherit = [],
        network_origins = [],
        network_origins_env = [],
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
    component = mode == "component"
    process_owned = mode == "process"
    if execution not in ["actiond", "local", "rbe"]:
        fail("execution must be actiond, local, or rbe")
    if execution in ["local", "rbe"] and (not browser or host_vrt or process_owned):
        fail("execution = %s requires a declared browser and cannot use host_vrt or process_owned" % execution)
    if snapshot_dir != None:
        if visual or browser:
            fail("snapshot_dir supports host E2E, component, and process-owned tests; visual targets use baseline_dir")
        if not snapshot_dir or snapshot_dir.startswith("/") or "\\" in snapshot_dir or any([p in ["", ".", ".."] for p in snapshot_dir.split("/")]):
            fail("snapshot_dir must be a relative directory without dot segments")
    elif snapshots:
        fail("snapshots requires snapshot_dir")
    if exec_properties and browser and execution not in ["local", "rbe"]:
        fail("exec_properties is supported for execution = local or rbe")
    if target_arch not in ["x64", "arm64"]:
        fail("target_arch must be x64 or arm64")
    if target_platform == None:
        target_platform = Label("//internal:linux_" + ("amd64" if target_arch == "x64" else "arm64"))
    if any([key.startswith("VRT_") for key in env.keys() + env_inherit + network_origins_env]):
        fail("VRT_* environment names are reserved for the browser runtime")
    if capture_manifest and mode != "visual":
        fail("capture_manifest is only supported by component_visual_test")
    if process_owned and (browser or host_vrt or server or shell or base_url or base_url_env):
        fail("Process-owned tests use their own executables and config; browser, server, shell, and remote URL options are unsupported")
    if visual and not browser:
        fail("VRT requires browser = <caller-owned browser_runtime target>")
    if host_vrt and not visual:
        fail("host_vrt is only supported for visual tests")
    if host_vrt and target_arch != "x64":
        fail("host_vrt currently requires target_arch = x64")
    if network_origins or network_origins_env:
        fail("Network origin exceptions are unsupported: VRT uses action-local fixtures and host tests use the host network")
    if browser and env_inherit:
        fail("Remote browser tests require explicit env values instead of env_inherit")
    if browser and base_url_env and base_url_env not in env:
        fail("Remote browser base_url_env must have an explicit env value")
    if not visual and matching != None:
        fail("matching is only supported by visual targets")
    if execution_timeout_seconds <= 0:
        fail("execution_timeout_seconds must be positive")
    if not baseline_dir or baseline_dir.startswith("/") or any([p in ["", ".", ".."] for p in baseline_dir.split("/")]):
        fail("baseline_dir must be a nonempty relative directory without dot segments")
    sources = len([v for v in [server, shell, base_url, base_url_env] if v != None])
    if not process_owned and (sources > 1 or (sources == 0 and not config)):
        fail("Supply one of server, shell, base_url, base_url_env, or a config with use.baseURL")
    if base_url_env != None and (not base_url_env or base_url_env.startswith("VRT_")):
        fail("base_url_env must be a nonempty consumer environment name")
    if base_url == "":
        fail("base_url must not be empty")
    if base_url_env and base_url_env not in env and base_url_env not in env_inherit:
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
        capture_manifest = capture_manifest,
        server = server,
        shell = shell,
        cache_static = bool(browser) and not host_vrt,
        playwright = playwright,
        browser = browser,
        host_browsers = host_browsers,
        browser_path_env = "PLAYWRIGHT_BROWSERS_PATH" in env or "PLAYWRIGHT_BROWSERS_PATH" in env_inherit,
        config = config,
        matching = matching,
        sources = ":" + name + "_sources",
        mode = mode,
        runtime_only = runtime_only,
        target_compatible_with = target_compatible_with,
    )
    common = dict(
        copy_data_to_bin = False,
        entry_point = Label("//runtime:runner_entry"),
        data = [":" + name + "_inputs", Label("//runtime:files")] + data,
        env = env | {
            # Keep module resolution inside runfiles, including when a nested
            # js_binary caller exported a different value.
            "JS_BINARY__PATCH_NODE_FS": "1",
            "VRT_DESCRIPTOR": "$(rlocationpath :%s_inputs)" % name,
            "VRT_BASE_URL": base_url or "",
            "VRT_BASE_URL_ENV": base_url_env or "",
            "VRT_MODE": mode,
            "VRT_SNAPSHOT_RELATIVE": (native.package_name() + "/" if native.package_name() else "") + snapshot_dir if snapshot_dir else "",
            "VRT_BASELINE_RELATIVE": (native.package_name() + "/" if native.package_name() else "") + baseline_dir if visual else "",
            "VRT_ENV_NAMES": json.encode(env.keys() + env_inherit),
            "VRT_TIMEOUT_MS": str(execution_timeout_seconds * 1000),
        },
    )
    browser_env_inherit = [
        key
        for key in ["PLAYWRIGHT_BROWSERS_PATH"]
        if not process_owned and not host_browsers and key not in env and key not in env_inherit
    ]
    if browser:
        remote_browser_test(name, browser, common["env"], args, tags, timeout, data, target_platform, visual, target_arch, worker_sha256, host_vrt, execution, exec_properties, shard_count, target_compatible_with)
        return

    # A remote executor would receive the caller's inherited values, often
    # credentials, in the action it stores and runs. PLAYWRIGHT_BROWSERS_PATH
    # carries none.
    host_tags = ["no-remote-exec"] if env_inherit and "no-remote-exec" not in tags else []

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
        env_inherit = browser_env_inherit + env_inherit,
        tags = ["browser_process_test" if process_owned else "visual_test" if visual else "component_browser_test" if component else "e2e_test"] + tags + host_tags,
        timeout = timeout,
        shard_count = shard_count,
        exec_properties = exec_properties,
        target_compatible_with = target_compatible_with,
        **host
    )

    if snapshot_dir:
        snapshot_update(name, snapshot_dir, common, args, tags)
