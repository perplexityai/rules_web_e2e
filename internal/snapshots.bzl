"""Declared snapshot updates and Bazel-managed VRT source updates."""

load("@aspect_rules_js//js:defs.bzl", "js_binary")
load("@bazel_lib//lib:directory_path.bzl", "directory_path")
load("@bazel_lib//lib:write_source_files.bzl", "write_source_files")
load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")

def _snapshot_update_config_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name + ".json")
    ctx.actions.write(
        output,
        json.encode({
            "args": ctx.attr.args,
            "filter": ctx.attr._filter[BuildSettingInfo].value,
            "refresh": ctx.attr._refresh[BuildSettingInfo].value,
        }),
    )
    return [DefaultInfo(files = depset([output]), runfiles = ctx.runfiles(files = [output]))]

_snapshot_update_config = rule(
    implementation = _snapshot_update_config_impl,
    attrs = {
        "args": attr.string_list(),
        "_filter": attr.label(default = Label("//:snapshot_filter")),
        "_refresh": attr.label(default = Label("//:snapshot_refresh")),
    },
)

def snapshot_update(name, snapshot_dir, common, args, tags, target_compatible_with = []):
    # Only the invoking module's sources are writable; dependency repositories are read-only.
    if native.repo_name() != "":
        return
    manual_tags = [tag for tag in tags if tag == "manual"]
    runner = name + "_snapshot_runner"
    js_binary(name = runner, patch_node_fs = False, tags = manual_tags, target_compatible_with = target_compatible_with, **common)
    config = name + "_snapshot_config"
    _snapshot_update_config(name = config, args = args, tags = manual_tags, target_compatible_with = target_compatible_with)
    relative = (native.package_name() + "/" if native.package_name() else "") + snapshot_dir
    js_binary(
        name = name + ".update",
        entry_point = Label("//runtime:snapshot_update_entry"),
        data = [
            ":" + runner,
            ":" + config,
            Label("//runtime:snapshot_update_files"),
        ],
        env = {
            "VRT_SNAPSHOT_RUNNER": "$(rlocationpath :%s)" % runner,
            "VRT_SNAPSHOT_CONFIG": "$(rlocationpath :%s)" % config,
            "VRT_SNAPSHOT_RELATIVE": relative,
        },
        tags = tags,
        target_compatible_with = target_compatible_with,
    )

def source_update(name, capture, directory, destination, visual = False, tags = [], tree = None, target_compatible_with = []):
    """Use one guarded bazel-lib writer for VRT source updates."""

    # Only the invoking module's sources are writable; dependency repositories are read-only.
    if native.repo_name() != "":
        return
    if tree == None:
        directory_path(name = name + "_snapshot_tree", directory = ":" + capture, path = directory, tags = ["manual"], target_compatible_with = target_compatible_with)
        tree = ":" + name + "_snapshot_tree"
    writer = name + "_snapshot_write"
    write_source_files(
        name = writer,
        files = {destination: tree},
        diff_test = False,
        check_that_out_file_exists = False,
        tags = ["manual"],
        target_compatible_with = target_compatible_with,
        visibility = ["//visibility:private"],
    )
    relative = (native.package_name() + "/" if native.package_name() else "") + destination
    js_binary(
        name = name + ".update",
        entry_point = Label("//runtime:snapshot_result_entry"),
        data = [":" + capture, ":" + writer, Label("//runtime:capture_result_files")],
        env = {
            "VRT_RESULT": "$(rlocationpath :%s)" % capture,
            "VRT_SNAPSHOT_WRITER": "$(rlocationpath :%s)" % writer,
            "VRT_BASELINE_RELATIVE" if visual else "VRT_SNAPSHOT_RELATIVE": relative,
        },
        tags = ["manual"] + tags,
        target_compatible_with = target_compatible_with,
    )
