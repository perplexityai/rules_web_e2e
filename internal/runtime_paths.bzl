"""Worker library search order and runtime path validation shared by the browser rules."""

# Prefer worker glibc to bundled libc so its loader and libraries stay paired.
_WORKER_LIBRARIES = ":".join([
    "/lib/x86_64-linux-gnu",
    "/lib/aarch64-linux-gnu",
    "/lib64",
    "/lib",
    "/usr/lib/x86_64-linux-gnu",
    "/usr/lib/aarch64-linux-gnu",
    "/usr/lib",
])

# The standard glibc dynamic loader of each supported runtime architecture.
LINUX_LOADERS = {
    "x64": "lib/ld-linux-x86-64.so.2",
    "arm64": "lib/ld-linux-aarch64.so.1",
}

def runtime_library_path(root, descriptor):
    """LD_LIBRARY_PATH for running a runtime's binaries on the worker's glibc."""
    return ":".join([_WORKER_LIBRARIES] + [root + "/" + p for p in descriptor["libraryDirs"]])

def relative_path(value, name):
    """Rejects paths that would escape the directory they are joined to."""
    if not value or value.startswith("/") or any([p in ["", ".", ".."] for p in value.split("/")]):
        fail(name + " must be a nonempty relative path without dot segments")
    return value
