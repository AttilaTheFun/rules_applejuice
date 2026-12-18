"""`applejuice_runtime`: juicebox's runtime (its code only), the programs that unpack Apple's files and run their tools.

In a file of its own, apart from apple_files.bzl: a change here then never re-unpacks Apple's files (a repository is
fetched again whenever the file defining its rule changes).
"""

def _runtime_impl(rctx):
    if rctx.attr.path:
        # (its programs, and what `applejuice up` reads: ajd's source, compiled in macOS at boot, and the jobs it
        # disables)
        names = ["applejuice", "unxip", "ipsw", "ajrun", "dscbake", "ajd.c", "ajd_request.h", "disabled-jobs.json"]
        # (Metal on Vulkan: without a GPU, actool renders an Icon Composer icon blank)
        # (watched whether or not it's there: adding or removing it re-fetches)
        rctx.watch(rctx.attr.path + "/mtlvk")
        if rctx.path(rctx.attr.path + "/mtlvk").exists:
            names.append("mtlvk")
        for name in names:
            rctx.symlink(rctx.attr.path + "/" + name, "bin/" + name)
        # (a development runtime is unpinned: its identity is its programs' contents, read again whenever one changes)
        paths = [rctx.attr.path + "/" + name for name in names]
        for path in paths:
            rctx.watch(path)
        result = rctx.execute(["sh", "-c", 'cat "$@" | sha256sum', "sh"] + paths)
        if result.return_code != 0:
            fail("applejuice: hashing the runtime's programs: " + result.stderr)
        identity = "runtime-path:" + result.stdout[:64]
    else:
        if len(rctx.attr.sha256) != 64:
            fail("applejuice.runtime: sha256 must be 64 hex digits")
        rctx.download_and_extract(url = rctx.attr.urls, sha256 = rctx.attr.sha256)
        # juicebox's release: one relocatable directory (its own glibc and loader, Darling, mtlvk and lavapipe), its
        # placeholder prefix rewritten to where it now is, by its own loader (nothing in it runs before this)
        result = rctx.execute(["lib/ld-linux-aarch64.so.1", "--library-path", "lib", "bin/applejuice", "relocate", "."])
        if result.return_code != 0:
            fail("applejuice: relocating juicebox's runtime failed:\n" + result.stdout + result.stderr)
        identity = "runtime:" + rctx.attr.sha256.lower()
    # (part of every action's key, with the toolchain's and the GPU's: applejuice/private/xcode_repo.bzl's up.sh)
    rctx.file("identity.txt", identity + "\n")
    rctx.file("BUILD.bazel", """\
# juicebox's runtime: its code only (rules_applejuice: applejuice/private/apple_files.bzl)
exports_files(glob(["bin/*"]) + ["identity.txt"], visibility = ["//visibility:public"])
""")

applejuice_runtime = repository_rule(
    implementation = _runtime_impl,
    attrs = {
        "path": attr.string(doc = "a directory holding the runtime's programs (development: juicebox's runtime/ built)"),
        "urls": attr.string_list(doc = "juicebox's release of the runtime"),
        "sha256": attr.string(),
    },
)
