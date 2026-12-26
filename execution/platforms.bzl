"""Execution platforms that only run browsers."""

def browser_platform(name, executor, cpu, exec_properties = {}):
    """Declares a platform that ordinary actions never select."""
    native.platform(
        name = name,
        # Registering this platform must not move a caller's other actions here.
        allowed_toolchain_types = [Label("//execution:toolchain_type")],
        check_toolchain_types = True,
        constraint_values = [Label("//execution:" + executor)],
        exec_properties = exec_properties,
        parents = [{
            "arm64": Label("//internal:linux_arm64"),
            "host": Label("@platforms//host"),
            "x64": Label("//internal:linux_amd64"),
        }[cpu]],
    )
