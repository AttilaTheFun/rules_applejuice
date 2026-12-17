"""The `@applejuice` repository: the toolchain's identity and inputs, and the toolchains' registrations.

Light: nothing here needs Apple's files. Each `toolchain()` names its implementation in `@applejuice_xcode`, which Bazel
fetches (and with it Apple's files) only when an Apple target resolves to one.
"""

_BUILD = """\
# The toolchain's identity and inputs (rules_applejuice's extension wrote these from the root module's MODULE.bazel),
# and its toolchains: `register_toolchains("@applejuice//:all")`.
load("@apple_support//configs:platforms.bzl", "APPLE_PLATFORMS_CONSTRAINTS")

package(default_visibility = ["//visibility:public"])

exports_files(["inputs.json", "identity.txt"])

_EXEC = ["@platforms//os:linux", "@platforms//cpu:aarch64"]

[
    toolchain(
        name = "cc-toolchain-" + arch,
        exec_compatible_with = _EXEC,
        target_compatible_with = constraints,
        toolchain = "@applejuice_xcode//:cc-compiler-" + arch,
        toolchain_type = "@bazel_tools//tools/cpp:toolchain_type",
    )
    for arch, constraints in APPLE_PLATFORMS_CONSTRAINTS.items()
]

[
    toolchain(
        name = "swift-toolchain-" + arch,
        exec_compatible_with = _EXEC,
        target_compatible_with = constraints,
        toolchain = "@applejuice_xcode//:xcode-swift-toolchain",
        toolchain_type = "@rules_swift//toolchains:toolchain_type",
    )
    for arch, constraints in APPLE_PLATFORMS_CONSTRAINTS.items()
]

alias(
    name = "up",
    actual = "@applejuice_xcode//:up",
)

alias(
    name = "down",
    actual = "@applejuice_xcode//:down",
)

alias(
    name = "host_xcodes",
    actual = "@applejuice_xcode//:host_xcodes",
)
"""

def _impl(rctx):
    rctx.file("inputs.json", rctx.attr.inputs)
    rctx.file("identity.txt", rctx.attr.identity + "\n")
    rctx.file("BUILD.bazel", _BUILD)
    rctx.file("identity.bzl", "IDENTITY = %r\n" % rctx.attr.identity)

applejuice_toolchain_repo = repository_rule(
    implementation = _impl,
    attrs = {
        "inputs": attr.string(mandatory = True),
        "identity": attr.string(mandatory = True),
    },
)
