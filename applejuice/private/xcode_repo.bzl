"""`applejuice_xcode`: Xcode's own tools as Bazel toolchains, run in macOS through ajrun (juicebox's runtime).

Made from Apple's files (`applejuice_apple_files`, fetched first) without copying any of them: an Xcode-shaped tree of
forwarders (`Xcode.app/Contents/Developer/...`, each a link to ajrun that runs Xcode's own tool of that path in macOS),
forwarders to macOS's own tools (`applejuice-root/usr/bin/xcrun`, ...), and the toolchains a Mac's Bazel makes from its
Xcode, declared for a Linux execution platform:

- C, C++ and Objective-C: apple_support's own `cc_toolchain_config` (the same features, flags and command lines as on
  a Mac), its wrapped_clang and libtool wrapper built from apple_support's sources by Xcode's clang, as apple_support
  builds them, and run in macOS (`macos_tool`); its absolute /usr/bin tools are macOS's, through forwarders.
- Swift: rules_swift's `xcode_swift_toolchain`; its worker (built for Linux) runs `swiftc`, Xcode's through the
  forwarders on PATH.
- `host_xcodes`: the `xcode_config` a Mac's local_config_xcode declares, read from this Xcode.

Nothing here is Apple's: the tree's own files stay in `applejuice_apple_files`.
"""

# macOS's own programs that rules_apple, apple_support and Xcode's tools run by path (/usr/bin/xcrun, ...)
ROOT_TOOLS = [
    "usr/bin/xcrun",
    "usr/bin/codesign",
    "usr/bin/ditto",
    "usr/bin/plutil",
    "usr/bin/lipo",
    "usr/bin/libtool",
    "usr/bin/ld",
    "usr/bin/strip",
    "usr/bin/nm",
    "usr/bin/objdump",
    "usr/bin/cpp",
    "usr/bin/gcov",
    "usr/bin/dsymutil",
    "usr/bin/install_name_tool",
    "usr/bin/otool",
    "usr/bin/xcodebuild",
    "usr/bin/xcode-select",
    "usr/bin/sw_vers",
    "usr/bin/actool",
    "usr/bin/ibtool",
    "usr/bin/derq",
    "usr/bin/bitcode_strip",
    "usr/bin/security",
    "usr/libexec/PlistBuddy",
]

# What an action finds on PATH (the directory `applejuice-path`, first on the actions' PATH): only macOS's programs that
# rules_apple and rules_swift's worker run by name, under names Linux doesn't use, so that the actions that run on
# Linux (Python, shell, Linux's compilers) find Linux's own as before. Each is a link to its forwarder.
PATH_TOOLS = {
    "xcrun": "../applejuice-root/usr/bin/xcrun",
    "codesign": "../applejuice-root/usr/bin/codesign",
    "ditto": "../applejuice-root/usr/bin/ditto",
    "derq": "../applejuice-root/usr/bin/derq",
    "plutil": "../applejuice-root/usr/bin/plutil",
    "sw_vers": "../applejuice-root/usr/bin/sw_vers",
    "xcodebuild": "../applejuice-root/usr/bin/xcodebuild",
    "PlistBuddy": "../applejuice-root/usr/libexec/PlistBuddy",
    "otool": "../applejuice-root/usr/bin/otool",
    "lipo": "../applejuice-root/usr/bin/lipo",
    "bitcode_strip": "../applejuice-root/usr/bin/bitcode_strip",
    "security": "../applejuice-root/usr/bin/security",
    # (rules_swift's worker, built for Linux, runs `swiftc` by name where on a Mac it runs `/usr/bin/xcrun swiftc`)
    "swiftc": "../Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc",
}

# The SDK platforms whose versions a Mac's xcode_config gives (xcodebuild -showsdks)
_SDKS = {"ios": "iPhoneOS", "macos": "MacOSX", "tvos": "AppleTVOS", "visionos": "XROS", "watchos": "WatchOS"}

def _plist_string(text, key):
    """The <string> after <key>key</key> in an XML property list, or None."""
    marker = "<key>%s</key>" % key
    at = text.find(marker)
    if at < 0:
        return None
    start = text.find("<string>", at)
    end = text.find("</string>", start)
    return text[start + len("<string>"):end] if start >= 0 and end > start else None

def _impl(rctx):
    marker = rctx.path(rctx.attr.apple_files)
    xcode = marker.dirname.get_child("root").get_child("Applications").get_child("Xcode.app")
    developer = xcode.get_child("Contents").get_child("Developer")
    runtime = rctx.path(rctx.attr.runtime).dirname.get_child("bin")
    ajrun = runtime.get_child("ajrun")

    rctx.report_progress("Xcode's forwarders")
    result = rctx.execute([str(runtime.get_child("applejuice")), "forwarders", str(developer), "Xcode.app", str(ajrun)], quiet = True)
    if result.return_code != 0:
        fail("applejuice: making Xcode's forwarders failed:\n" + result.stdout + result.stderr)
    for tool in ROOT_TOOLS:
        rctx.symlink(ajrun, "applejuice-root/" + tool)
    rctx.file("applejuice-path/.keep", "")
    for name, target in PATH_TOOLS.items():
        result = rctx.execute(["ln", "-s", target, "applejuice-path/" + name])
        if result.return_code != 0:
            fail("applejuice: linking %s: %s" % (name, result.stderr))

    # Xcode's version, as a Mac's xcode-locator gives it (27.2.0.27B52), and each SDK's (xcodebuild -showsdks)
    version_plist = rctx.read(xcode.get_child("Contents").get_child("version.plist"))
    short = _plist_string(version_plist, "CFBundleShortVersionString")
    build = _plist_string(version_plist, "ProductBuildVersion")
    if not short or not build:
        fail("applejuice: no version in %s/Contents/version.plist" % xcode)
    parts = (short.split(".") + ["0", "0"])[:3]
    version = ".".join(parts) + "." + build
    aliases = sorted({a: True for a in [short, ".".join(parts), parts[0], build, version]}.keys())
    sdk_versions = {}
    for os, platform in _SDKS.items():
        settings = developer.get_child("Platforms/%s.platform/Developer/SDKs/%s.sdk/SDKSettings.json" % (platform, platform))
        if not settings.exists:
            fail("applejuice: Xcode has no %s SDK (%s)" % (platform, settings))
        sdk_versions[os] = json.decode(rctx.read(settings))["Version"]

    rctx.template("BUILD.bazel", rctx.attr._build_template, {
        "%{ajrun}": str(rctx.attr.runtime.same_package_label("bin/ajrun")),
        "%{xcode_version}": version,
        "%{xcode_aliases}": repr(aliases),
        "%{ios_sdk_version}": sdk_versions["ios"],
        "%{macos_sdk_version}": sdk_versions["macos"],
        "%{tvos_sdk_version}": sdk_versions["tvos"],
        "%{visionos_sdk_version}": sdk_versions["visionos"],
        "%{watchos_sdk_version}": sdk_versions["watchos"],
        "%{developer_dir}": str(rctx.path("Xcode.app/Contents/Developer")),
        "%{root_dir}": str(rctx.path("applejuice-root")),
        "%{apple_developer_dir}": str(developer),
    }, executable = False)
    # `bazel run @applejuice//:up`: macOS booted on Apple's files (juicebox's runtime: root mode, for now), and the
    # flags that point a build at it written to the workspace's .applejuice.bazelrc (`try-import` it)
    tree = str(marker.dirname.get_child("root"))
    # Darling's launcher: a runtime bundle's own (juicebox's release), else the one installed on the machine
    launcher = str(runtime.get_child("darling")) if runtime.get_child("darling").exists else rctx.attr.launcher
    forwarders = str(rctx.path("Xcode.app/Contents/Developer"))
    rctx.file("up.sh", """#!/bin/sh
# (generated by rules_applejuice: applejuice/private/xcode_repo.bzl)
set -eu
state="${{XDG_CACHE_HOME:-$HOME/.cache}}/applejuice/{key}"
mkdir -p "$state"
# Every action's key carries what decides its outputs: Apple's files and this rule (the toolchain's identity), juicebox's
# runtime, and the GPU actool and ibtool render on: none, or mtlvk with the Vulkan driver the loader finds (its
# manifests and the libraries they name). A build with another GPU, or none, never reuses this one's results.
gpu=none
if [ -x {bin}/mtlvk ]; then
  manifests=$(echo "${{VK_DRIVER_FILES:-${{VK_ICD_FILENAMES:-}}}}" | tr : ' ')
  # (a runtime bundle's own lavapipe, which its boot hands mtlvk)
  [ ! -f {bin}/../share/vulkan/icd.d/lvp_icd.json ] || manifests={bin}/../share/vulkan/icd.d/lvp_icd.json
  [ -n "$manifests" ] || manifests=$(ls /etc/vulkan/icd.d/*.json /usr/local/share/vulkan/icd.d/*.json /usr/share/vulkan/icd.d/*.json 2>/dev/null || true)
  files={bin}/mtlvk
  for m in $manifests; do
    [ -f "$m" ] || continue
    files="$files $m"
    lib=$(sed -n 's/.*"library_path"[^"]*"\\([^"]*\\)".*/\\1/p' "$m")
    # (a bare name is the loader's dlopen: found as ldconfig finds it)
    case "$lib" in /*) ;; ?*) lib=$(ldconfig -p 2>/dev/null | awk -v n="$lib" '$1 == n {{ print $NF; exit }}') ;; esac
    if [ -n "$lib" ] && [ -f "$lib" ]; then files="$files $lib"; fi
  done
  # lavapipe's Mac rcp/rsqrt tables (juicebox's mesa/README.md: optional, private): loaded only when the directory is
  # set and holds all three at their size, so the same test here; their bytes, or none
  tables=none
  d=${{JUICEBOX_APPLE_MATH_DIR:-}}
  if [ -n "$d" ] && [ "$(stat -c %s "$d/rcp.b0.bin" "$d/rsqrt.b0.bin" "$d/rsqrt.b1.bin" 2>/dev/null | sort -u)" = 33554432 ] \
    && [ "$(stat -c %s "$d/rcp.b0.bin" "$d/rsqrt.b0.bin" "$d/rsqrt.b1.bin" 2>/dev/null | wc -l)" = 3 ]; then
    tables=$(cat "$d/rcp.b0.bin" "$d/rsqrt.b0.bin" "$d/rsqrt.b1.bin" | sha256sum | cut -c1-64)
  fi
  gpu="mtlvk:$(cat $files | sha256sum | cut -c1-64)+tables:$tables"
fi
identity="{identity}+{runtime_identity}+gpu:$gpu"
{bin}/applejuice up {tree} --mode root --prefix "$state/prefix" --state "$state/run" --launcher {launcher} \\
  --jobs {bin}/disabled-jobs.json --ajd {bin}/ajd.c $(test -x {bin}/mtlvk && echo --mtlvk {bin}/mtlvk) "$@"
rc="${{BUILD_WORKSPACE_DIRECTORY:-.}}/.applejuice.bazelrc"
cat > "$rc" <<RC
# rules_applejuice: Apple builds through macOS booted by bazel run @applejuice//:up (written by it; not to commit).
# Under --config=applejuice only, so that try-importing it changes no other build.
build:applejuice --extra_toolchains=@applejuice//:all
build:applejuice --xcode_version_config=@applejuice//:host_xcodes
build:applejuice --action_env=APPLEJUICE_IDENTITY=$identity
build:applejuice --action_env=APPLEJUICE_SOCKET=$state/run/aj.sock
build:applejuice --action_env=DEVELOPER_DIR={forwarders}
build:applejuice --action_env=SDKROOT=__APPLEJUICE_SDKROOT__
# (rules_swift's worker: its __BAZEL_SWIFT_TOOLCHAIN_PATH__, which on a Mac it asks /usr/bin/xcrun for)
build:applejuice --action_env=TOOLCHAIN_PATH=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain
build:applejuice --action_env=PATH={path_tools}:/usr/bin:/bin:/usr/sbin:/sbin
RC
echo "applejuice: macOS is up; $rc written"
""".format(
        key = rctx.attr.key,
        identity = rctx.attr.identity,
        runtime_identity = rctx.read(rctx.attr.runtime_identity).strip(),
        bin = str(runtime),
        tree = tree,
        launcher = launcher,
        forwarders = forwarders,
        path_tools = str(rctx.path("applejuice-path")),
    ), executable = True)
    rctx.file("down.sh", """#!/bin/sh
set -eu
state="${{XDG_CACHE_HOME:-$HOME/.cache}}/applejuice/{key}"
exec {bin}/applejuice down {tree} --prefix "$state/prefix" --state "$state/run" --launcher {launcher} \\
  $(test -x {bin}/mtlvk && echo --mtlvk {bin}/mtlvk) "$@"
""".format(key = rctx.attr.key, bin = str(runtime), tree = tree, launcher = launcher), executable = True)

    rctx.file("paths.bzl", "DEVELOPER_DIR = %r\nROOT_DIR = %r\nAPPLE_DEVELOPER_DIR = %r\n" % (
        str(rctx.path("Xcode.app/Contents/Developer")),
        str(rctx.path("applejuice-root")),
        str(developer),
    ))

applejuice_xcode = repository_rule(
    implementation = _impl,
    attrs = {
        "apple_files": attr.label(mandatory = True, doc = "applejuice_apple_files' marker (fetches the tree first)"),
        "runtime": attr.label(mandatory = True, doc = "the runtime repository's BUILD file (its bin/ beside it)"),
        "runtime_identity": attr.label(mandatory = True, doc = "the runtime repository's identity.txt"),
        "key": attr.string(mandatory = True, doc = "a short name for this toolchain's boot state (from its identity)"),
        "identity": attr.string(mandatory = True, doc = "the toolchain's identity (Apple's files and the rule's version)"),
        "launcher": attr.string(default = "/usr/local/bin/darling", doc = "Darling's launcher where the runtime has none of its own (a development runtime)"),
        "_build_template": attr.label(default = "//applejuice/private:xcode.BUILD.tpl"),
    },
)
