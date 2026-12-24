"""Declare local browser mounts and a shared namespace launcher."""

load("@bazel_lib//lib:paths.bzl", "to_rlocation_path")

def _check_no_newline(value):
    if "\n" in value:
        fail("Local browser mount path cannot contain newline: " + repr(value))

def _short_to_source(short_path):
    _check_no_newline(short_path)
    if short_path.startswith("../"):
        return False, short_path[3:]
    return True, short_path

def _file_mounts(file):
    ws, source = _short_to_source(file.short_path)
    _check_no_newline(file.path)
    return [
        "link" if file.is_symlink else "file",
        "SD" if ws else "0",
        source,
        source if ws else "/runfiles/" + source,
        "alias",
        "S" if ws else "0",
        source,
        "/execroot/" + file.path,
    ]

def _root_symlink_mounts(link):
    ws, source = _short_to_source(link.target_file.short_path)
    _check_no_newline(link.path)
    return ["alias", "S" if ws else "0", source, "/runfiles/" + link.path]

def _symlink_mounts(link):
    ws, source = _short_to_source(link.target_file.short_path)
    _check_no_newline(link.path)
    return ["alias", "SD" if ws else "D", source, link.path]

def local_browser_launch(ctx, root, descriptor, runfiles, job):
    loader = "lib/ld-linux-" + ("x86-64" if ctx.attr.target_arch == "x64" else "aarch64") + ".so." + ("2" if ctx.attr.target_arch == "x64" else "1")
    if descriptor["bash"] != "bin/bash" or descriptor["loader"] != loader or "lib" not in descriptor["libraryDirs"]:
        fail("execution = local requires bin/bash, the standard lib/ Linux loader, and lib in library_dirs; use linux_chromium_runtime")
    bash = ctx.attr._bash_runfiles[DefaultInfo].default_runfiles
    library_files = depset(
        [link.target_file for link in bash.root_symlinks.to_list()],
        transitive = [bash.files],
    ).to_list()
    library = [file for file in library_files if file.basename == "runfiles.bash"][0]
    hosts = ctx.actions.declare_file(ctx.label.name + ".hosts")
    nsswitch = ctx.actions.declare_file(ctx.label.name + ".nsswitch.conf")
    ctx.actions.write(hosts, "127.0.0.1 localhost bazel-browser\n::1 localhost bazel-browser\n")
    ctx.actions.write(nsswitch, "hosts: files\n")
    inputs = runfiles.merge(ctx.runfiles(files = [hosts, nsswitch])).merge(bash).merge(ctx.runfiles(files = [job, ctx.file.local_tools, ctx.file._runfiles_tools] + library_files))
    manifest = ctx.actions.declare_file(ctx.label.name + ".mounts")
    mounts = ctx.actions.args()
    mounts.set_param_file_format("multiline")
    mounts.add_all(inputs.files, map_each = _file_mounts, expand_directories = False)
    mounts.add_all(inputs.root_symlinks, map_each = _root_symlink_mounts, expand_directories = False)
    mounts.add_all(inputs.symlinks, map_each = _symlink_mounts, expand_directories = False)
    mounts.add_all([
        "file",
        "0",
        to_rlocation_path(ctx, hosts),
        "/etc/hosts",
        "file",
        "0",
        to_rlocation_path(ctx, nsswitch),
        "/etc/nsswitch.conf",
    ])
    ctx.actions.write(manifest, content = mounts)
    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.expand_template(
        template = ctx.file._local_launcher,
        output = executable,
        is_executable = True,
        substitutions = {
            "%{library_execpath}": library.path,
            "%{library_runfile}": to_rlocation_path(ctx, library),
            "%{lookup_execpath}": ctx.file._runfiles_tools.path,
            "%{lookup_runfile}": to_rlocation_path(ctx, ctx.file._runfiles_tools),
            "%{bwrap}": to_rlocation_path(ctx, ctx.file.local_tools),
            "%{root}": to_rlocation_path(ctx, root),
            "%{mounts}": to_rlocation_path(ctx, manifest),
            "%{bootstrap}": to_rlocation_path(ctx, ctx.file._bootstrap),
            "%{job}": to_rlocation_path(ctx, job),
            "%{node}": descriptor["node"],
            "%{mode}": ctx.attr.mode,
            "%{arch}": ctx.attr.target_arch,
            "%{workspace}": ctx.workspace_name,
        },
    )
    providers = [DefaultInfo(executable = executable, runfiles = inputs.merge(ctx.runfiles(files = [manifest]))), OutputGroupInfo(inputs = inputs.files)]
    if ctx.attr.mode == "test":
        requirements = {"no-remote-exec": "1", "no-sandbox": "1"}
        providers.append(testing.ExecutionInfo(requirements))
    return providers
