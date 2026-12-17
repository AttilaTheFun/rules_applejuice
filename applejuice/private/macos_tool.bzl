"""`macos_tool`: a Mach-O program the build made, as a tool Bazel runs on Linux.

Its output `<name>` is a link to ajrun (juicebox's runtime), with the program beside it as `<name>.macho/<name>`: run,
ajrun runs the program in macOS by its own name (apple_support's wrapped_clang reads it: wrapped_clang_pp is clang++),
with the action's arguments and environment as a Mac's Bazel would give them.
"""

def _impl(ctx):
    tool = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(output = tool, target_file = ctx.file.ajrun, is_executable = True)
    program = ctx.actions.declare_file("{0}.macho/{0}".format(ctx.label.name))
    ctx.actions.symlink(output = program, target_file = ctx.file.program, is_executable = True)
    return [
        DefaultInfo(files = depset([tool]), runfiles = ctx.runfiles(files = [program, ctx.file.ajrun])),
        # (everything an action running it needs as inputs: the cc toolchain's files take this group)
        OutputGroupInfo(all = depset([tool, program, ctx.file.ajrun])),
    ]

macos_tool = rule(
    implementation = _impl,
    attrs = {
        "program": attr.label(mandatory = True, allow_single_file = True, doc = "the Mach-O program"),
        "ajrun": attr.label(mandatory = True, allow_single_file = True),
    },
)
