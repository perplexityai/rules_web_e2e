"""Selects the prebuilt launcher or the one built from source."""

load("@bazel_skylib//rules:common_settings.bzl", "bool_flag")
load(":versions.bzl", "SHA256")

_CPUS = {"amd64": "x86_64", "arm64": "aarch64"}
_OSES = {"darwin": "macos", "linux": "linux"}

def launcher_binary(name, source, visibility):
    """Declares the launcher that rules run, and the `from_source` flag that selects it.

    Args:
      name: Name of the selected launcher.
      source: Launcher built from source.
      visibility: Visibility of the selected launcher.
    """

    # Only this module declares the prebuilt repositories, so copies of the rules inside
    # another repository always build from source.
    if native.module_name() != "rules_web_e2e":
        native.alias(name = name, actual = source, visibility = visibility)
        return

    bool_flag(
        name = "from_source",
        build_setting_default = False,
        visibility = ["//visibility:public"],
    )
    native.config_setting(
        name = "is_from_source",
        flag_values = {":from_source": "True"},
    )

    platforms = {}
    for platform in SHA256:
        os, _, cpu = platform.partition("_")
        native.config_setting(
            name = "is_" + platform,
            constraint_values = [
                "@platforms//cpu:" + _CPUS[cpu],
                "@platforms//os:" + _OSES[os],
            ],
        )
        platforms[":is_" + platform] = "@rules_web_e2e_launcher_{}//file".format(platform)

    # Nested, because a platform and `from_source` can both match.
    native.alias(
        name = name + "_prebuilt",
        actual = select(
            platforms,
            no_match_error = "rules_web_e2e has no prebuilt launcher for this platform. " +
                             "Register a Rust toolchain and set --@rules_web_e2e//launcher:from_source.",
        ),
        visibility = ["//visibility:private"],
    )
    native.alias(
        name = name,
        actual = select({
            ":is_from_source": source,
            "//conditions:default": ":{}_prebuilt".format(name),
        }),
        visibility = visibility,
    )
