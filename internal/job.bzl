"""The versioned job file read by the launcher; `launcher/src/job.rs` is its schema."""

JOB_VERSION = 1

def _file(file):
    entry = {"path": file.short_path, "exec": file.path}
    if file.is_symlink:
        entry["link"] = True
    return json.encode(entry)

def _symlink(link):
    entry = {"path": link.path}
    if link.target_file.is_symlink:
        entry["link"] = True
    return json.encode(entry)

def write_job(ctx, output, fields, runfiles = None):
    """Writes one job. `runfiles` lists the only inputs an isolated root will contain."""
    content = ctx.actions.args()
    content.set_param_file_format("multiline")
    content.add(json.encode({"version": JOB_VERSION} | fields).removesuffix("}"))
    if runfiles:
        # Args keeps these depsets unexpanded until the job is written.
        for name, entries, encode in [
            ("files", depset([output], transitive = [runfiles.files]), _file),
            ("symlinks", runfiles.symlinks, _symlink),
            ("rootSymlinks", runfiles.root_symlinks, _symlink),
        ]:
            content.add_joined(
                entries,
                expand_directories = False,
                format_joined = ',"%s":[%%s]' % name,
                join_with = ",\n",
                map_each = encode,
            )
    content.add("}")
    ctx.actions.write(output, content)
