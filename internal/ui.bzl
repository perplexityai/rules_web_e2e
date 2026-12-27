"""Aggregate browser suites into a declared Playwright UI bundle."""

load("@aspect_rules_js//js:defs.bzl", "js_binary")
load("@bazel_lib//lib:copy_to_directory.bzl", "copy_to_directory_bin_action")
load("@bazel_lib//lib:paths.bzl", "relative_file", "to_repository_relative_path", "to_rlocation_path")
load("//playwright:defs.bzl", "PlaywrightInfo")

BrowserSuiteInfo = provider(fields = {
    "owner": "The test target these inputs belong to.",
    "tests": "Compiled specs.",
    "runfiles": "What the specs need under a UI runner.",
    "mode": "Suite mode.",
    "job": "Launcher job fields that do not depend on the executor.",
    "browser": "The declared BrowserRuntimeInfo, or None for host browsers.",
    "browser_label": "The browser target's label, or None.",
    "platform_arch": "Linux architecture the inputs were built for.",
})
_SuitesInfo = provider(fields = ["suites"])

# Only the UI remembers its platform across the browser's Linux transition.
_UI_PLATFORM = str(Label("//internal:ui_platform"))
_PLATFORMS = "//command_line_option:platforms"

def _remember_platform(settings, _attr):
    return {_UI_PLATFORM: str(settings[_PLATFORMS][0])}

_ui_suites = transition(
    implementation = _remember_platform,
    inputs = [_PLATFORMS],
    outputs = [_UI_PLATFORM],
)

def _restore_platform(settings, _attr):
    if not settings[_UI_PLATFORM]:
        return {}
    return {_PLATFORMS: [settings[_UI_PLATFORM]], _UI_PLATFORM: ""}

suite_platform = transition(
    implementation = _restore_platform,
    inputs = [_UI_PLATFORM],
    outputs = [_PLATFORMS, _UI_PLATFORM],
)

def _clear_host_marker(settings, attr):
    # Host inputs already use the developer platform. Share their entire graph with the test.
    if not settings[_UI_PLATFORM] or getattr(attr, "browser", True):
        return {}
    return {_UI_PLATFORM: ""}

suite_inputs = transition(
    implementation = _clear_host_marker,
    inputs = [_UI_PLATFORM],
    outputs = [_UI_PLATFORM],
)

def _suites_impl(target, ctx):
    suites = []
    if ctx.rule.kind == "test_suite":
        for dependency in ctx.rule.attr.tests:
            suites.extend(dependency[_SuitesInfo].suites)
    elif BrowserSuiteInfo in target:
        suites.append(target[BrowserSuiteInfo])
    elif ctx.rule.kind == "js_test":
        # Ignore unrelated descriptors even if a host test lists them directly in data.
        suites = [dep[BrowserSuiteInfo] for dep in ctx.rule.attr.data if BrowserSuiteInfo in dep and dep[BrowserSuiteInfo].owner == target.label]
    return [_SuitesInfo(suites = suites)]

_suites = aspect(implementation = _suites_impl, attr_aspects = ["tests"])

def _common_directory(files):
    parts = [file.path.split("/")[:-1] for file in files]
    common = []
    for i in range(min([len(value) for value in parts])):
        if any([value[i] != parts[0][i] for value in parts]):
            break
        common.append(parts[0][i])
    return common

def runfiles_import(ctx, file, importer):
    """Relative import between runfiles, where external repositories are siblings of the main one."""
    return "./" + relative_file(to_rlocation_path(ctx, file), to_rlocation_path(ctx, importer))

def _inputs_impl(ctx):
    tests = []
    suite_runfiles = []
    for target in ctx.attr.suites:
        suites = target[_SuitesInfo].suites
        if not suites:
            fail("suites must contain web_e2e_test targets directly or through test_suite: " + str(target.label))
        for suite in suites:
            if suite.mode != "e2e":
                fail("web_e2e_ui supports managed-server E2E suites only")
            tests.extend(suite.tests)
            suite_runfiles.append(suite.runfiles)
    runfiles = ctx.runfiles().merge_all(suite_runfiles)
    tests = depset(tests).to_list()
    if not tests:
        fail("suites must select at least one compiled spec")
    config_files = [file for file in ctx.files.config if file.extension in ["js", "mjs"]]
    if len(config_files) != 1 or config_files[0].is_source:
        fail("config must supply one compiled JavaScript module")
    runtime = ctx.attr.playwright[PlaywrightInfo]
    bundle = ctx.actions.declare_directory(ctx.label.name + ".suite")
    generated = []
    destinations = {}
    wrappers = []
    expected_maps = {file.path + ".map": True for file in tests}
    maps = {file.path: file for file in runfiles.files.to_list() if file.path in expected_maps}
    for file in tests:
        destination = "specs/" + to_rlocation_path(ctx, file) + ".js"
        wrapper = ctx.actions.declare_file(ctx.label.name + ".generated/" + destination)
        helper = "../" * (len(destination.split("/")) - 1) + "runfiles.mjs"
        wrappers.append({
            "input": file.path,
            "sourceMap": file.path + ".map" if file.path + ".map" in maps else None,
            "output": wrapper.path,
            "destination": bundle.path + "/" + destination,
            "helper": helper,
            "runfile": to_rlocation_path(ctx, file),
        })
        generated.append(wrapper)
        destinations[to_repository_relative_path(wrapper)] = destination
    manifest = ctx.actions.declare_file(ctx.label.name + ".wrappers.json")
    ctx.actions.write(manifest, json.encode(wrappers))
    ctx.actions.run(
        executable = ctx.executable._wrapper_tool,
        arguments = [manifest.path],
        inputs = depset([manifest] + tests + maps.values()),
        outputs = generated[:],
        env = {"BAZEL_BINDIR": ctx.bin_dir.path},
        mnemonic = "PlaywrightUiWrappers",
    )
    package = ctx.actions.declare_file(ctx.label.name + ".generated/package.json")
    ctx.actions.write(package, '{"type":"module"}')
    generated.append(package)
    destinations[to_repository_relative_path(package)] = "package.json"
    root_up = "/".join([".."] * (len(tests[0].path.split("/")) - 1 - len(_common_directory(tests)))) or "."
    substitutions = {
        "%{resolver}": json.encode("./" + relative_file(ctx.file._resolver.path, bundle.path + "/runfiles.mjs")),
        "%{config}": json.encode(to_rlocation_path(ctx, config_files[0])),
        "%{playwright}": json.encode(runtime.test),
        "%{root_anchor}": json.encode(to_rlocation_path(ctx, tests[0])),
        "%{root_up}": json.encode(root_up),
        "%{output_path}": json.encode(ctx.label.package + "/" + ctx.attr.output_name),
    }
    for template, destination in [
        (ctx.file._config_template, "playwright.config.mjs"),
        (ctx.file._runfiles_template, "runfiles.mjs"),
    ]:
        output = ctx.actions.declare_file(ctx.label.name + ".generated/" + destination)
        ctx.actions.expand_template(template = template, output = output, substitutions = substitutions)
        generated.append(output)
        destinations[to_repository_relative_path(output)] = destination

    # Playwright ignores individually symlinked specs. A tree artifact contains real
    # files and bounds directory watching to the selected specs, not Bazel runfiles.
    copy_to_directory_bin_action(
        ctx,
        name = ctx.label.name,
        dst = bundle,
        copy_to_directory_bin = ctx.toolchains["@bazel_lib//lib:copy_to_directory_toolchain_type"].copy_to_directory_info.bin,
        files = generated,
        root_paths = [],
        include_external_repositories = ["**"],
        replace_prefixes = destinations,
        hardlink = "off",
    )
    runfiles = runfiles.merge_all([
        ctx.runfiles(files = [ctx.file._resolver]),
        ctx.attr._resolver[DefaultInfo].default_runfiles,
    ])
    launcher = ctx.actions.declare_file(ctx.label.name + ".mjs")
    ctx.actions.expand_template(
        template = ctx.file._launcher_template,
        output = launcher,
        substitutions = {
            "%{bundle}": json.encode(to_rlocation_path(ctx, bundle)),
            "%{resolver}": json.encode(runfiles_import(ctx, ctx.file._resolver, launcher)),
            "%{workspace}": json.encode(ctx.workspace_name),
        },
    )
    dependencies = [target[DefaultInfo] for target in [ctx.attr.config, ctx.attr.playwright] + ctx.attr.data]
    bundle_runfiles = ctx.runfiles(
        files = [launcher, bundle],
        transitive_files = depset(transitive = [info.files for info in dependencies]),
    ).merge_all([runfiles] + [info.default_runfiles for info in dependencies])
    return [
        DefaultInfo(files = depset([launcher]), runfiles = bundle_runfiles),
        OutputGroupInfo(ui_bundle = depset([bundle])),
    ]

_inputs = rule(
    implementation = _inputs_impl,
    attrs = {
        "suites": attr.label_list(mandatory = True, aspects = [_suites], cfg = _ui_suites),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
        "config": attr.label(mandatory = True, allow_files = True),
        "playwright": attr.label(mandatory = True, providers = [PlaywrightInfo]),
        "data": attr.label_list(allow_files = True),
        "output_name": attr.string(mandatory = True),
        "_resolver": attr.label(default = Label("//internal:ui_resolver"), allow_single_file = True),
        "_wrapper_tool": attr.label(default = Label("//internal:ui_wrapper_tool"), executable = True, cfg = "exec"),
        "_config_template": attr.label(default = Label("//internal:ui-config.mjs.tpl"), allow_single_file = True),
        "_runfiles_template": attr.label(default = Label("//internal:ui-runfiles.mjs.tpl"), allow_single_file = True),
        "_launcher_template": attr.label(default = Label("//internal:ui-launcher.mjs.tpl"), allow_single_file = True),
    },
    toolchains = ["@bazel_lib//lib:copy_to_directory_toolchain_type"],
)

def web_e2e_ui(name, suites, config, playwright = Label("//runtime:playwright"), data = [], env = {}, args = [], visibility = None):
    """Build an aggregate UI bundle and run it with declared Node and Playwright."""
    _inputs(
        name = name + "_ui_inputs",
        suites = depset(suites).to_list(),
        config = config,
        playwright = playwright,
        data = data,
        output_name = name,
        testonly = True,
    )
    js_binary(
        name = name,
        entry_point = ":" + name + "_ui_inputs",
        data = [":" + name + "_ui_inputs"] + data,
        env = env,
        args = args,
        patch_node_fs = False,
        copy_data_to_bin = False,
        testonly = True,
        visibility = visibility,
    )
