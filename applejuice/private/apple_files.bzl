"""`applejuice_apple_files`: Apple's files as an ordinary Bazel repository.

Fetched as any repository is: only when a target being built needs it (its toolchain resolves to it), or on
`bazel fetch` / `bazel vendor`. Every download goes through Bazel's downloader (the downloader config, the repository
cache, `--distdir`), each checked against its sha256. Two forms, the same toolchain:

- the user's Xcode .xip and macOS restore image (.ipsw): downloaded and unpacked here (more to download, a few minutes
  to unpack). The IPSW's disk images are encrypted (AEA); each names the URL of its key on Apple's key server, which is
  fetched here through the downloader too. The IPSW's sha256 and AEA's own authentication make a wrong key fail
  loudly; a key's sha256 can be pinned (`aea_key_sha256`) for a fully offline IPSW form, but needn't be.
- a toolchain archive made from them (`@rules_applejuice//toolchain:archive`): downloaded and extracted, the fast form,
  with no key server.

What it holds is Apple's software, the user's own: never commit a vendor directory holding it, and never publish an
archive of it. The unpacking is juicebox's runtime (`applejuice`, `unxip`, `ipsw`), deterministic, so that Bazel's
repository contents cache can share one tree across output bases (without it, each output base holds its own, about
45 GB). The tree is complete only once `applejuice-complete.json` is written, last: the launcher refuses one without it.
"""

# Bumped whenever what this rule writes changes: part of the toolchain's identity, so that every action re-keys.
RULE_VERSION = "1"

_MARKER = "applejuice-complete.json"
_DEVICE = "Mac14,8"  # whose cryptexes are taken from a universal restore image (juicebox's make-root.sh's)

def _run(rctx, what, arguments, timeout = 3600):
    result = rctx.execute(arguments, timeout = timeout, quiet = True)
    if result.return_code != 0:
        fail("applejuice: %s failed (%d):\n%s\n%s" % (what, result.return_code, result.stdout[-4000:], result.stderr[-4000:]))
    return result.stdout

def _files(path, suffix):
    """Every file below `path` whose name ends with `suffix`, sorted (readdir, recursively)."""
    found = []
    pending = [path]
    for _ in range(10000):
        if not pending:
            break
        directory = pending.pop()
        for entry in directory.readdir():
            if entry.is_dir:
                pending.append(entry)
            elif entry.basename.endswith(suffix):
                found.append(entry)
    return sorted(found, key = lambda p: str(p))

def _key_url(info):
    """The key URL `ipsw fw aea --info` prints after its `[com.apple.wkms.fcs-key-url]:` line."""
    lines = info.splitlines()
    for i, line in enumerate(lines):
        if line.strip() == "[com.apple.wkms.fcs-key-url]:" and i + 1 < len(lines):
            return lines[i + 1].strip()
    return None

def _dmg(rctx, ipsw, kind, device):
    """The restore image's DMG of `kind` (fs, sys, app), out of its zip and decrypted, its AEA key fetched here."""
    directory = "dmg/" + kind
    arguments = [ipsw, "extract", "--dmg", kind]
    if device:
        arguments += ["--device", device]
    _run(rctx, "taking the %s DMG out of the restore image" % kind, arguments + ["macos.ipsw", "-o", directory])
    for encrypted in _files(rctx.path(directory), ".aea"):
        name = encrypted.basename
        url = _key_url(_run(rctx, "reading %s's key URL" % name, [ipsw, "fw", "aea", "--info", str(encrypted)]))
        if not url:
            fail("applejuice: %s names no key URL" % name)
        key = "keys/%s.pem" % name
        rctx.download(url = url, output = key, sha256 = rctx.attr.aea_key_sha256.get(name, ""))
        _run(rctx, "decrypting " + name, [ipsw, "fw", "aea", "--pem", key, str(encrypted), "-o", directory])
        rctx.delete(encrypted)
    dmgs = [d for d in _files(rctx.path(directory), ".dmg")]
    if len(dmgs) != 1:
        fail("applejuice: %d %s DMGs in the restore image, not 1" % (len(dmgs), kind))
    return str(dmgs[0])

def _impl(rctx):
    inputs = json.decode(rctx.attr.inputs)
    tools = rctx.path(rctx.attr.runtime).dirname.get_child("bin")
    applejuice, unxip, ipsw = str(tools.get_child("applejuice")), str(tools.get_child("unxip")), str(tools.get_child("ipsw"))
    rctx.delete(_MARKER)
    if "toolchain" in inputs:
        archive = inputs["toolchain"]
        rctx.download_and_extract(url = archive["urls"], sha256 = archive["sha256"], output = "root", type = "tar.zst")
    else:
        macos, xcode = inputs["macos"], inputs["xcode"]
        rctx.report_progress("macOS's restore image")
        rctx.download(url = macos["urls"], output = "macos.ipsw", sha256 = macos["sha256"])
        dmgs = [_dmg(rctx, ipsw, kind, device) for kind, device in [("fs", None), ("sys", _DEVICE), ("app", _DEVICE)]]
        rctx.report_progress("macOS's root")
        _run(rctx, "making macOS's root", [applejuice, "make-root", "--dmgs"] + dmgs + ["."])
        for scratch in ["macos.ipsw", "dmg", "keys"]:
            rctx.delete(scratch)
        rctx.report_progress("Xcode")
        rctx.download(url = xcode["urls"], output = "xcode.xip", sha256 = xcode["sha256"])
        _run(rctx, "unpacking Xcode", [unxip, "xcode.xip", "root/Applications"])
        rctx.delete("xcode.xip")
        _run(rctx, "Xcode's first launch", [applejuice, "xcode-first-launch", "root"])
        if xcode.get("accept_xcode_license"):
            # (only because the user said so in MODULE.bazel: applejuice.xcode(accept_xcode_license = True))
            _run(rctx, "accepting Xcode's license, as you asked", [applejuice, "accept-xcode-license", "root"])
        _run(rctx, "the build user", [applejuice, "make-user", "root", "tester", "tester", "--admin", "--autologin", "--sudo-nopasswd"])
    digest = _run(rctx, "the tree's digest", [applejuice, "tree-digest", "root"]).strip().split(" ")
    rctx.file("BUILD.bazel", """\
# Apple's files, the user's own (rules_applejuice: applejuice/private/apple_files.bzl). Never commit or publish them.
exports_files(["{marker}"], visibility = ["//visibility:public"])
""".format(marker = _MARKER))
    # last: the tree is complete
    rctx.file(_MARKER, json.encode_indent({
        "identity": rctx.attr.identity,
        "rule_version": RULE_VERSION,
        "tree_digest": digest[0],
        "entries": int(digest[1]),
    }) + "\n")
    if hasattr(rctx, "repo_metadata"):
        return rctx.repo_metadata(reproducible = True)
    return None

applejuice_apple_files = repository_rule(
    implementation = _impl,
    attrs = {
        "inputs": attr.string(mandatory = True, doc = "the extension's inputs (JSON): urls and sha256 of each file"),
        "identity": attr.string(mandatory = True),
        "runtime": attr.label(mandatory = True, doc = "the runtime repository's BUILD file (its bin/ beside it)"),
        "aea_key_sha256": attr.string_dict(doc = "optional: an encrypted DMG's name -> its key's sha256, for a fully offline IPSW form"),
    },
)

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
