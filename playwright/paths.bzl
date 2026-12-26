"""Path checks shared by the browser runtime rules."""

# The standard glibc dynamic loader of each supported runtime architecture.
LINUX_LOADERS = {
    "x64": "lib/ld-linux-x86-64.so.2",
    "arm64": "lib/ld-linux-aarch64.so.1",
}

def relative_path(value, name):
    """Rejects paths that would escape the directory they are joined to."""
    if not value or value.startswith("/") or any([p in ["", ".", ".."] for p in value.split("/")]):
        fail(name + " must be a nonempty relative path without dot segments")
    return value
