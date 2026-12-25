"""Generate an ESM comparison policy from declared Bazel options."""

def _matching_config_impl(ctx):
    options = ctx.attr.options
    for name, literal in options.items():
        if name not in ["threshold", "maxDiffPixels", "maxDiffPixelRatio"]:
            fail("Unknown VRT matching option: " + name)
        value = json.decode(literal, None)
        if type(value) == "int":
            # Starlark integers are unbounded; JSON.parse uses doubles even for counts.
            value = json.decode(str(value) + ".0", None)
        if type(value) != "float" or value < 0 or value >= float("inf"):
            fail("Invalid VRT matching option: %s must be a finite nonnegative JSON number" % name)
        if name == "maxDiffPixels":
            if value != int(value):
                fail("maxDiffPixels must be an integer")
        elif value > 1:
            fail("%s must be between 0 and 1" % name)
    if "maxDiffPixels" in options and "maxDiffPixelRatio" in options:
        fail("Choose maxDiffPixels or maxDiffPixelRatio, not both")
    module = ctx.actions.declare_file(ctx.label.name + ".mjs")

    # Preserve the original literals for the JavaScript JSON parser.
    ctx.actions.expand_template(
        template = ctx.file._template,
        output = module,
        substitutions = {
            quote + "__RULES_WEB_E2E_MATCHING_OPTIONS__" + quote: json.encode(json.encode(ctx.attr.options))
            for quote in ["\"", "'"]
        },
    )
    return [DefaultInfo(files = depset([module]), runfiles = ctx.runfiles(files = [module]))]

matching_config = rule(
    implementation = _matching_config_impl,
    attrs = {
        "options": attr.string_dict(),
        "_template": attr.label(default = Label("//internal:matching-config.ts"), allow_single_file = True),
    },
)
