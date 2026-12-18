# rules_applejuice

Bazel rules for Apple builds on arm64 Linux with juicebox: Xcode's own tools (swiftc, clang, ld, actool, ibtool, metal)
as Bazel toolchains, running in macOS's own userland on juicebox's runtime. Bring your own Xcode and macOS: you give
the URLs and sha256s of your Xcode `.xip` and macOS restore image (`.ipsw`), or of one archive made from them; nothing
of Apple's is in this repository or its releases. The goal: an IPA identical to the one Xcode builds on a Mac.

Not released yet: see [docs/design.md](docs/design.md) for the design and what has been measured.

## Requirements

- An arm64 Linux machine (Apple's programs run natively, not emulated).
- In a container, **for now**: Darling's root mode, as the container's root user, with four flags, an init that reaps,
  and a volume for the toolchain's writable layer:

  ```sh
  docker run --init --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
    --security-opt systempaths=unconfined -v <volume>:<volume> ...
  ```

  **This is temporary.** The goal is a stock container (no root, no added capabilities, no security options), the next
  milestone after the first release's end-to-end build ([docs/design.md](docs/design.md), "Containers").
- Apple's files are an ordinary Bazel dependency: fetched only when a target you build needs them (or on `bazel fetch`
  / `bazel vendor`), through Bazel's downloader, each checked against its sha256. From the xip and IPSW that takes a
  few minutes and about 45 GB per output base (shared across output bases by `--repo_contents_cache`); the derived
  toolchain archive is the fast form. A CI container with an empty repository cache fetches them on its first build
  that needs them, even when every action is then a cache hit.
- `bazel vendor` captures Apple's files. **Never commit a vendor directory holding them, and never publish a toolchain
  archive made from them**: either would redistribute Apple's software. Keep their URLs private (an internal store,
  or `file://`).
- Xcode's and macOS's license terms are yours to meet, as on a Mac: Apple's software licensed for Apple-branded
  hardware. Xcode's license is accepted by you, in your MODULE.bazel, never by default.

## Use

In your `MODULE.bazel` (examples/ios_app has the whole of it):

```starlark
bazel_dep(name = "rules_applejuice", version = "…")
# rules_apple and rules_swift with rules_applejuice's two patches (patches/): from AttilaTheFun/bazel_registry
bazel_dep(name = "rules_apple", version = "5.3.1.applejuice.1")
bazel_dep(name = "rules_swift", version = "4.2.2.applejuice.1")

applejuice = use_extension("@rules_applejuice//applejuice:extensions.bzl", "applejuice")
applejuice.xcode(urls = ["file:///…/Xcode_27.2.xip"], sha256 = "…", accept_xcode_license = True)
applejuice.macos(urls = ["https://updates.cdn-apple.com/…/UniversalMac_27.0.1_26A434_Restore.ipsw"], sha256 = "…")
applejuice.runtime(urls = ["https://github.com/AttilaTheFun/juicebox/releases/download/…/applejuice-runtime-….tar.zst"], sha256 = "…")  # juicebox's runtime: open-source code only, with its own glibc
use_repo(applejuice, "applejuice")
```

and in `.bazelrc`, the config Apple builds take (its static flags here define it; `up` writes the rest: the paths, the
socket and the toolchain's identity, all under `build:applejuice`, so no other build changes):

```
build:applejuice --extra_toolchains=@applejuice//:all
build:applejuice --xcode_version_config=@applejuice//:host_xcodes
try-import %workspace%/.applejuice.bazelrc
```

Then, before building (with `--config=applejuice`, or `build --config=applejuice` in `.bazelrc`):

```sh
bazel run @applejuice//:up     # boots macOS on Apple's files; writes .applejuice.bazelrc (don't commit it)
bazel build --config=applejuice //your:app
bazel run @applejuice//:down
```

The toolchains are a Mac's own, declared for a Linux execution platform: apple_support's cc toolchain (its
wrapped_clang built by Xcode's clang and run in macOS) and rules_swift's Xcode toolchain, so every action's command line
is what a Mac's would be; each tool runs in macOS through a forwarder (juicebox's ajrun). The patches let rules_apple
run its Apple actions on Linux and find macOS's programs on PATH, and rules_swift's worker find `swiftc` on PATH; neither
changes what a Mac builds.

Measured: examples/ios_app's `.ipa` is byte for byte a Mac's with the same Xcode (its test, `HelloJuice_is_the_macs`).

## Known differences

Icon Composer icons' rasters differ from a Mac's by one step in a few pixels; everything else is byte for byte
the same. See [docs/known-differences.md](docs/known-differences.md).
