"""The `applejuice` module extension: what the user's MODULE.bazel says about Apple's files, as one repository.

Apple's files are never fetched here. The extension writes the toolchain's identity (the URLs and sha256s the user
gave) and the toolchain definitions; the launcher fetches and unpacks Apple's files on the machine the first time an
action runs there (docs/design.md, "Fast in throwaway containers").

    applejuice = use_extension("@rules_applejuice//applejuice:extensions.bzl", "applejuice")

    # either Apple's two files ...
    applejuice.xcode(
        urls = ["file:///srv/apple/Xcode_27.2.xip"],  # your own copy: a private store or a file, never a public URL
        sha256 = "…",
        accept_xcode_license = True,  # you, accepting Xcode's license (its LicenseInfo), as `xcodebuild -license accept` does
    )
    applejuice.macos(urls = ["https://updates.cdn-apple.com/…/UniversalMac_27.0.1_26A434_Restore.ipsw"], sha256 = "…")  # Apple's own
    # ... or one archive made from them (`bazel build @rules_applejuice//toolchain:archive`)
    applejuice.toolchain(urls = ["https://artifacts.example.internal/applejuice-27B52-26A434-ios.tar.zst"], sha256 = "…")  # private
    # (an archive holds the license as whoever made it accepted it: making one takes accept_xcode_license = True.
    # It holds Apple's files: keep it private, never publish it, as the xip and IPSW themselves)
    # optional: a directory that already holds the unpacked toolchain (a CI image, a kept volume)
    applejuice.toolchain(path = "/opt/applejuice", sha256 = "…")

    use_repo(applejuice, "applejuice")
    register_toolchains("@applejuice//:all")
"""

load("//applejuice/private:identity.bzl", "toolchain_identity")
load("//applejuice/private:toolchain_repo.bzl", "applejuice_toolchain_repo")

_file = {
    "urls": attr.string_list(doc = "https:// or file:// URLs of the file, tried in order"),
    "sha256": attr.string(mandatory = True, doc = "the file's sha256: its identity, checked whenever it is fetched"),
}

_xcode = tag_class(
    attrs = dict(_file, accept_xcode_license = attr.bool(
        doc = "True: you accept Xcode's license (the one this Xcode carries, Contents/Resources/LicenseInfo.plist), " +
              "as `sudo xcodebuild -license accept` does on a Mac. Xcode's tools refuse to run without it. Never a " +
              "default: accepting Apple's license is yours to do.",
    )),
    doc = "The user's Xcode .xip.",
)
_macos = tag_class(attrs = _file, doc = "The user's macOS restore image (.ipsw) for the host's userland.")
_toolchain = tag_class(
    attrs = dict(_file, path = attr.string(doc = "an unpacked toolchain already on the machine, used in place if its recorded sha256 matches")),
    doc = "One archive of only the files the toolchain needs, made from an xip and an IPSW, instead of them.",
)

def _one(tags, what):
    if len(tags) > 1:
        fail("applejuice: at most one applejuice.%s(...) in the root module" % what)
    return tags[0] if tags else None

def _impl(mctx):
    root = [m for m in mctx.modules if m.is_root]
    if not root:
        return
    tags = root[0].tags
    xcode, macos, toolchain = _one(tags.xcode, "xcode"), _one(tags.macos, "macos"), _one(tags.toolchain, "toolchain")
    if toolchain and (xcode or macos):
        fail("applejuice: give either applejuice.toolchain(...) or applejuice.xcode(...) with applejuice.macos(...), not both")
    if not toolchain and not (xcode and macos):
        fail("applejuice: applejuice.xcode(...) and applejuice.macos(...) both, or applejuice.toolchain(...)")
    if xcode and not xcode.accept_xcode_license:
        fail("applejuice.xcode: Xcode's tools need Xcode's license accepted, and that is yours to do. If you accept " +
             "it (the license this Xcode carries, as `sudo xcodebuild -license accept` accepts it on a Mac), add " +
             "accept_xcode_license = True to applejuice.xcode(...).")
    inputs = {}
    for name, tag in [("xcode", xcode), ("macos", macos), ("toolchain", toolchain)]:
        if tag:
            if len(tag.sha256) != 64:
                fail("applejuice.%s: sha256 must be 64 hex digits" % name)
            inputs[name] = {"urls": tag.urls, "sha256": tag.sha256.lower()}
            if name == "xcode":
                inputs[name]["accept_xcode_license"] = True
            if name == "toolchain" and tag.path:
                inputs[name]["path"] = tag.path
            if not tag.urls and not (name == "toolchain" and tag.path):
                fail("applejuice.%s: urls (or, for a toolchain, path) needed" % name)
    applejuice_toolchain_repo(
        name = "applejuice",
        inputs = json.encode(inputs),
        identity = toolchain_identity(inputs),
    )
    return mctx.extension_metadata(reproducible = True)

applejuice = module_extension(
    implementation = _impl,
    tag_classes = {"xcode": _xcode, "macos": _macos, "toolchain": _toolchain},
)
