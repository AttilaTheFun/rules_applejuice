"""The `@applejuice` repository: the toolchain's identity and inputs, for the launcher and the toolchain rules."""

def _impl(rctx):
    rctx.file("inputs.json", rctx.attr.inputs)
    rctx.file("identity.txt", rctx.attr.identity + "\n")
    rctx.file("BUILD.bazel", """\
# The toolchain's identity and inputs (rules_applejuice's extension wrote these from the root module's MODULE.bazel).
exports_files(["inputs.json", "identity.txt"], visibility = ["//visibility:public"])
""")
    rctx.file("identity.bzl", "IDENTITY = %r\n" % rctx.attr.identity)

applejuice_toolchain_repo = repository_rule(
    implementation = _impl,
    attrs = {
        "inputs": attr.string(mandatory = True),
        "identity": attr.string(mandatory = True),
    },
)
