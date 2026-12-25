"""Declared static Linux utilities used by Bazel's native test launcher."""

load("@bazel_lib//lib:paths.bzl", "to_rlocation_path")

TestToolsInfo = provider(fields = ["shell_setup"])

_MULTICALL_COMMANDS = ["cat", "date", "dirname", "find", "grep", "ln", "mkdir", "ps", "rm", "sed", "sleep", "sort", "stat", "touch"]

def _linux_impl(settings, attr):
    return {
        "//command_line_option:platforms": [str(Label("@llvm//platforms:linux_" + ("aarch64" if attr.target_arch == "arm64" else "x86_64") + "_musl"))],
        "//command_line_option:extra_toolchains": [str(Label("@llvm//toolchain:all"))] + settings["//command_line_option:extra_toolchains"],
    }

linux_tools = transition(
    implementation = _linux_impl,
    inputs = ["//command_line_option:extra_toolchains"],
    outputs = ["//command_line_option:platforms", "//command_line_option:extra_toolchains"],
)

def _tools_impl(ctx):
    commands = {name: (ctx.executable.toybox, [name]) for name in _MULTICALL_COMMANDS}
    commands.update({name: (getattr(ctx.executable, name), []) for name in ["file", "zip"]})
    setup = ctx.actions.declare_file(ctx.label.name + ".bash-env")
    ctx.actions.write(setup, "\n".join([
        'export MAGIC="$TEST_SRCDIR/%s"' % to_rlocation_path(ctx, ctx.file.magic),
    ] + [
        '%s() { "$TEST_SRCDIR/%s" %s "$@"; }; export -f %s' % (command, to_rlocation_path(ctx, binary), " ".join(args), command)
        for command, (binary, args) in commands.items()
    ] + [
        # Bazel checks only whether this exact process-group probe has output.
        # Toybox has -g but not procps's -a (print full command line).
        "pgrep() {",
        "  if [[ $# == 3 && $1 == -a && $2 == -g ]]; then shift; fi",
        '  "$TEST_SRCDIR/%s" pgrep "$@"' % to_rlocation_path(ctx, ctx.executable.toybox),
        "}; export -f pgrep",
    ]) + "\n")
    files = depset([ctx.executable.toybox, ctx.executable.file, ctx.executable.zip, ctx.file.magic, setup])
    runfiles = ctx.runfiles(transitive_files = files)
    return [
        DefaultInfo(files = files, runfiles = runfiles),
        TestToolsInfo(shell_setup = setup),
        platform_common.ToolchainInfo(
            arch = ctx.attr.target_arch,
            shell_setup = setup,
            files = files,
            runfiles = runfiles,
        ),
    ]

test_tools = rule(
    implementation = _tools_impl,
    cfg = linux_tools,
    attrs = dict(
        {name: attr.label(executable = True, cfg = "target", mandatory = True) for name in ["toybox", "file", "zip"]},
        _allowlist_function_transition = attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
        target_arch = attr.string(default = "x64", values = ["x64", "arm64"]),
        magic = attr.label(allow_single_file = True, mandatory = True),
    ),
)

# Bash runfiles needs a few Unix commands even before it can locate user files.
# Keep capture bootstrap independent of the larger native-test tool bundle.
def _runfiles_tools_impl(ctx):
    files = depset([ctx.executable.toybox])
    return [
        DefaultInfo(files = files),
        platform_common.ToolchainInfo(
            arch = ctx.attr.target_arch,
            toybox = ctx.executable.toybox,
            files = files,
        ),
    ]

runfiles_tools = rule(
    implementation = _runfiles_tools_impl,
    cfg = linux_tools,
    attrs = {
        "target_arch": attr.string(default = "x64", values = ["x64", "arm64"]),
        "toybox": attr.label(executable = True, cfg = "target", mandatory = True),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
    },
)

def _shell_path_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(output, ctx.toolchains["@rules_shell//shell:toolchain_type"].path + "\n")
    return [DefaultInfo(files = depset([output]))]

shell_path = rule(
    implementation = _shell_path_impl,
    toolchains = ["@rules_shell//shell:toolchain_type"],
)
