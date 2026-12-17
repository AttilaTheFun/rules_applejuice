"""`applejuice_runtime`: juicebox's runtime (its code only), the programs that unpack Apple's files and run their tools.

In a file of its own, apart from apple_files.bzl: a change here then never re-unpacks Apple's files (a repository is
fetched again whenever the file defining its rule changes).
"""

def _runtime_impl(rctx):
    if rctx.attr.path:
        # (its programs, and what `applejuice up` reads: ajd's source, compiled in macOS at boot, and the jobs it
        # disables)
        for name in ["applejuice", "unxip", "ipsw", "ajrun", "dscbake", "ajd.c", "ajd_request.h", "disabled-jobs.json"]:
            rctx.symlink(rctx.attr.path + "/" + name, "bin/" + name)
        # (Metal on Vulkan: without a GPU, actool renders an Icon Composer icon blank)
        if rctx.path(rctx.attr.path + "/mtlvk").exists:
            rctx.symlink(rctx.attr.path + "/mtlvk", "bin/mtlvk")
    else:
        rctx.download_and_extract(url = rctx.attr.urls, sha256 = rctx.attr.sha256)
    rctx.file("BUILD.bazel", """\
# juicebox's runtime: its code only (rules_applejuice: applejuice/private/apple_files.bzl)
exports_files(glob(["bin/*"]), visibility = ["//visibility:public"])
""")

applejuice_runtime = repository_rule(
    implementation = _runtime_impl,
    attrs = {
        "path": attr.string(doc = "a directory holding the runtime's programs (development: juicebox's runtime/ built)"),
        "urls": attr.string_list(doc = "juicebox's release of the runtime"),
        "sha256": attr.string(),
    },
)
