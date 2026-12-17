# Xcode's own tools as Bazel toolchains on Linux, run in macOS through ajrun (rules_applejuice:
# applejuice/private/xcode_repo.bzl). Generated: forwarders, and the toolchains a Mac's Bazel makes from its Xcode.

load("@apple_support//configs:platforms.bzl", "APPLE_PLATFORMS_CONSTRAINTS")
load("@apple_support//crosstool:cc_toolchain_config.bzl", "cc_toolchain_config")
load("@apple_support//xcode:xcode_config.bzl", "xcode_config")
load("@apple_support//xcode:xcode_version.bzl", "xcode_version")
load("@rules_cc//cc:defs.bzl", "cc_toolchain")
load("@rules_shell//shell:sh_binary.bzl", "sh_binary")
load("@rules_applejuice//applejuice/private:macos_tool.bzl", "macos_tool")
load("@rules_swift//swift/toolchains:xcode_swift_toolchain.bzl", "xcode_swift_toolchain")

package(default_visibility = ["//visibility:public"])

_APPLE_ARCHS = APPLE_PLATFORMS_CONSTRAINTS.keys()

# macOS booted on Apple's files for the build, and shut down (`bazel run @applejuice//:up`, `:down`)
sh_binary(
    name = "up",
    srcs = ["up.sh"],
)

sh_binary(
    name = "down",
    srcs = ["down.sh"],
)

# What a Mac's local_config_xcode declares for its Xcode
xcode_version(
    name = "xcode",
    aliases = %{xcode_aliases},
    default_ios_sdk_version = "%{ios_sdk_version}",
    default_macos_sdk_version = "%{macos_sdk_version}",
    default_tvos_sdk_version = "%{tvos_sdk_version}",
    default_visionos_sdk_version = "%{visionos_sdk_version}",
    default_watchos_sdk_version = "%{watchos_sdk_version}",
    version = "%{xcode_version}",
)

xcode_config(
    name = "host_xcodes",
    default = ":xcode",
    versions = [":xcode"],
)

filegroup(
    name = "forwarders",
    srcs = glob(["Xcode.app/**", "applejuice-root/**", "applejuice-path/**"]),
)

# apple_support's tools, built from its sources by Xcode's clang as apple_support's universal_exec_tool builds them
# (xcrun clang for macOS, arm64 and x86_64), then run in macOS
[
    genrule(
        name = name + "_program",
        srcs = [src],
        outs = [name + ".program"],
        cmd = """
env -i APPLEJUICE_SOCKET="$${APPLEJUICE_SOCKET:-}" DEVELOPER_DIR="$${DEVELOPER_DIR:-}" \\
  $(execpath applejuice-root/usr/bin/xcrun) \\
    --sdk macosx \\
    clang \\
    -mmacosx-version-min=11.0 \\
    -std=c++17 \\
    -lc++ \\
    -arch arm64 \\
    -arch x86_64 \\
    -O3 \\
    -o $@ \\
    $(SRCS)
""",
        tags = ["no-remote"],
        tools = ["applejuice-root/usr/bin/xcrun"],
    )
    for name, src in [
        ("wrapped_clang", "@apple_support//crosstool:wrapped_clang.cc"),
        ("wrapped_clang_pp", "@apple_support//crosstool:wrapped_clang.cc"),
        ("apple-support-ar-wrapper", "@apple_support//crosstool:libtool.cc"),
    ]
]

[
    macos_tool(
        name = name,
        ajrun = "%{ajrun}",
        program = name + "_program",
    )
    for name in ["wrapped_clang", "wrapped_clang_pp", "apple-support-ar-wrapper"]
]

[
    filegroup(
        name = name + "_all",
        srcs = [":" + name],
        output_group = "all",
    )
    for name in ["wrapped_clang", "wrapped_clang_pp", "apple-support-ar-wrapper"]
]

# apple_support's layering check module map: every header of the developer directory (generate-modulemap.sh, which
# lists them relative to it: the same here as on a Mac, read from the tree)
genrule(
    name = "layering_check_modulemap",
    outs = ["layering_check.modulemap"],
    cmd = "DEVELOPER_DIR=%{apple_developer_dir} $(execpath @apple_support//crosstool:generate-modulemap.sh) > $@",
    tags = ["no-remote"],
    tools = ["@apple_support//crosstool:generate-modulemap.sh"],
)

filegroup(
    name = "modulemap",
    srcs = [":layering_check_modulemap"],
)

filegroup(
    name = "tools",
    srcs = [
        ":apple-support-ar-wrapper_all",
        ":forwarders",
        ":modulemap",
        ":wrapped_clang_all",
        ":wrapped_clang_pp_all",
        "%{ajrun}",
    ],
)

filegroup(
    name = "empty",
    srcs = [],
)

[
    cc_toolchain(
        name = "cc-compiler-" + arch,
        all_files = ":tools",
        ar_files = ":tools",
        as_files = ":tools",
        compiler_files = ":tools",
        dwp_files = ":empty",
        linker_files = ":tools",
        module_map = "@apple_support//crosstool:module.modulemap",
        objcopy_files = ":empty",
        strip_files = ":tools",
        supports_header_parsing = 1,
        supports_param_files = 1,
        toolchain_config = arch,
        toolchain_identifier = arch,
    )
    for arch in _APPLE_ARCHS
]

# (as a Mac's apple_cc_autoconf configures them for an Xcode whose ld takes -no_warn_duplicate_libraries and
# -reproducible, as every Xcode from 15 does; its /usr/bin tools macOS's own, through the forwarders)
[
    cc_toolchain_config(
        name = arch,
        c_flags = [],
        conly_flags = [],
        cpu = arch,
        cxx_builtin_include_directories = [
            "/Applications/",
            "/Library/",
        ],
        cxx_flags = ["-std=c++17"],
        features = [
            "no_warn_duplicate_libraries",
            "reproducible_linker_flag",
        ],
        libtool = ":apple-support-ar-wrapper",
        link_flags = [],
        module_map = ":modulemap",
        tool_paths_overrides = {
            tool: "applejuice-root/usr/bin/" + tool
            for tool in ["cpp", "gcov", "ld", "nm", "objdump", "strip"]
        },
        wrapped_clang = ":wrapped_clang",
        wrapped_clang_pp = ":wrapped_clang_pp",
    )
    for arch in _APPLE_ARCHS
]

# rules_swift's Xcode toolchain, as rules_swift declares it for a Mac (swift/toolchains/BUILD: xcode-toolchain)
xcode_swift_toolchain(
    name = "xcode-swift-toolchain",
    cross_import_overlays = ["@system_sdk//:all_cross_import_overlays"],
    features = ["swift.module_map_no_private_headers"],
    implicit_system_modules = "@system_sdk//:implicit_modules",
    system_modules = "@system_sdk//:all_modules",
    tags = ["manual"],
)
