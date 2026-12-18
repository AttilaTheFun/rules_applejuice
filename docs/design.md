# rules_applejuice: design

Apple's own build tools (Xcode's swiftc, clang, ld, actool, ibtool, metal, codesign) as Bazel toolchains on arm64
Linux. They run in macOS's userland on juicebox's runtime (Darling with applehost), unchanged. The user brings both
of Apple's files, an Xcode .xip and a macOS restore image (.ipsw); this repository ships only its own code.

**The bar** (Logan, 2026-12-17): an IPA built with rules_applejuice in a generic arm64 Linux container is identical
(apart from what is nondeterministic in Xcode's own output, such as signatures' times) to the same commit's IPA built
by Xcode in a macOS VM on the same machine, with the same Xcode. rules_applecross's `tools/xcode_equivalence.py`
judges it. Visor's iOS app is the proof; the first release ships once it passes.

## What the user writes

```starlark
bazel_dep(name = "rules_applejuice", version = "0.1.0")

applejuice = use_extension("@rules_applejuice//applejuice:extensions.bzl", "applejuice")
applejuice.runtime(urls = ["https://github.com/AttilaTheFun/juicebox/releases/…"], sha256 = "…")  # juicebox's code
# either Apple's two files ...
applejuice.xcode(
    urls = ["file:///srv/apple/Xcode_27.2.xip"],  # your own copy: a private store or a file, never a public URL
    sha256 = "…",
    accept_xcode_license = True,                   # yours to accept; never a default
)
applejuice.macos(urls = ["https://updates.cdn-apple.com/…/UniversalMac_27.0.1_26A434_Restore.ipsw"], sha256 = "…")
# ... or one archive made from them: the fast form
applejuice.toolchain(urls = ["https://artifacts.example.internal/applejuice-27B52-26A434-ios.tar.zst"], sha256 = "…")
use_repo(applejuice, "applejuice")
register_toolchains("@applejuice//:all")
```

## Apple's files: an ordinary Bazel dependency (Logan, 2026-12-17)

`@applejuice_apple_files` is a repository like any other. It is fetched only when a target being built needs it (its
toolchain resolves to it), or on `bazel fetch` / `bazel vendor`, never before. Every download goes through Bazel's
downloader, so the downloader config, the repository cache, `--distdir` and `bazel vendor` work as for any dependency,
and each file is checked against its sha256. The rule (applejuice/private/apple_files.bzl) unpacks with juicebox's
runtime (`@applejuice_runtime`: juicebox's code only).

Two forms, the same toolchain, the user's choice:

- **The xip and the IPSW.** More to download (2 GB and 26.6 GB) and more to unpack: 373 s from the files to a complete
  tree, measured on a lease (the root, Xcode, Xcode's first launch, the license, the build user). The IPSW's disk images
  are encrypted (AEA), and their key isn't in the IPSW: each image's header names a URL on Apple's key server, which
  the rule fetches with `repository_ctx.download` too (through the downloader config). Integrity rests on the IPSW's
  sha256 and on AEA's own authentication: a wrong key fails loudly. For a fully offline IPSW form, a key can be pinned
  by its sha256 (`applejuice.aea_key(dmg = …, sha256 = …)`), but needn't be.
- **The derived archive** (`.tar.zst`, made from the first form by `bazel build @rules_applejuice//toolchain:archive`):
  downloaded and extracted, nothing else. A few GB, no key server: the form to prefer, for CI above all.

**The rule is deterministic**: files it writes carry a fixed time, receipts their fixed dates and tokens, the build
user a salt and UUID derived from it, and plists are written sorted. Two fetches from nothing give the same tree
(measured: the same digest over 715,916 entries), so it can declare itself reproducible and Bazel's repository contents
cache (`--repo_contents_cache`) can share one tree across output bases. Without that cache, **each output base holds its
own tree, about 45 GB.**

**What it costs in a throwaway CI container:** a container whose repository cache is empty fetches Apple's files on its
first build that needs them, even when every action is then a remote cache hit, because the toolchain resolves to the
repository. That is where the derived archive matters (a few GB, extracted in seconds), and where a mirror near the
container keeps it fast (Nimbus serves both the xip and the IPSW by sha256 to its leases: the IPSW reached a lease in
21 s).

**The tree is complete only when `applejuice-complete.json` is written, last** (the identity, the rule's version, the
tree's digest and entry count). The launcher refuses a tree without it, so a half-unpacked repository never runs.

**Vendoring and offline use.** `bazel vendor` captures the tree, Apple's files included (measured: 8 s; its absolute
symlinks, such as `dev -> /Volumes/SystemRoot/dev`, kept as they are, neither rewritten nor rejected; a build from the
vendor directory with no repository cache took 1.7 s and gave the same digest). **A vendor directory holding it must
never be committed, and an archive made from it must never be published: either would redistribute Apple's software,
which isn't allowed.** The archive's URL is a private one (an internal artifact store, `file://`).

## Apple's files are not action inputs (Bazel's Xcode model)

Declaring 715,916 files and 45 GB as inputs would have Bazel stat and hash them for every action and send them to
remote execution. So, as Bazel's own Xcode support on a Mac does with Xcode, the toolchain's files are reached by
the repository's path, not declared:

- the action key carries the toolchain's identity: every input's sha256 and the rule's version
  (`xcode:<sha256>+macos:<sha256>+rule:<n>`, or `toolchain:<sha256>+rule:<n>`), juicebox's runtime
  (`runtime:<sha256>`, or a development runtime's programs' hash), and the GPU actool and ibtool render on
  (`gpu:none`, or `gpu:mtlvk:<sha256>` of mtlvk and the Vulkan driver the loader finds, with
  `+tables:<sha256>` of lavapipe's Mac rcp/rsqrt tables when it loads them, else `+tables:none`), as
  `--action_env=APPLEJUICE_IDENTITY` in the `.applejuice.bazelrc` that `up` writes; so a change of input, rule,
  runtime or GPU re-keys every action (an icon rendered without a GPU is blank, and never shared with one rendered on
  mtlvk);
- the launcher refuses a tree without its marker, or whose marker names another identity;
- the actions that run Apple's tools are tagged `no-remote` (never remote execution), and `no-remote-cache` wherever
  Apple's bytes could reach an output (`@rules_applejuice//toolchain:archive`, whose output is Apple's files, also
  `no-cache`);
- a sandbox that hides those paths (`--experimental_use_hermetic_linux_sandbox`, say) needs them mounted
  (`--sandbox_add_mount_pair`); Bazel's default linux-sandbox shows them (measured in spike 1).

## Repositories the extension makes

| repository | from | holds |
|---|---|---|
| `applejuice_runtime` | juicebox's release (sha256-pinned), or a local path (development) | `applejuice` (make-root, first launch, license, up), `unxip`, `dscbake`, `ajrun`, `ipsw` (blacktop's, MIT), Darling, applehost, mtlvk with lavapipe, and every Linux library they load (glibc and its loader too), relocated where it's unpacked (juicebox's docs/runtime-bundle.md): juicebox's code and its dependencies', never Apple's |
| `applejuice_apple_files` | the user's xip and IPSW, or their archive | Apple's root with Xcode in it, unpacked; `applejuice-complete.json` last |
| `applejuice` | the user's MODULE.bazel | the toolchain's identity and inputs, and the toolchains |

## Toolchains: rules_apple, rules_swift and apple_support with Xcode's own tools

The seams are the ones rules_applecross uses to build with rules_apple from Linux (its toolchain/ and patches/), with
one difference: every tool is Xcode's own, run in macOS, not an open-source stand-in.

- **An Xcode-shaped directory of forwarders** in `@applejuice`, generated from the fetched tree: for every executable
  under `Xcode.app/Contents/Developer` (the toolchain's clang, swiftc, swift-frontend, ld, libtool, lipo, actool,
  ibtool, codesign, xcrun, ...) a link to `ajrun`, which, called by that name, runs the same path in macOS's Xcode
  (`/Applications/Xcode.app/Contents/Developer/<path>`) with the action's directory, arguments, environment and
  descriptors. `DEVELOPER_DIR` and `SDKROOT`, in the environment and in arguments, are the forwarders' directory on
  Linux and are rewritten to Xcode's in macOS; any other absolute path is reached below `/Volumes/SystemRoot`.
- **The C/C++ and Swift toolchains** (`@applejuice//:all`, for apple_support's Apple platforms, Linux execution):
  apple_support's rule-based features with the forwarders as their tools (`wrapped_clang` and `libtool` as Xcode
  calls them), and a rules_swift toolchain whose driver is Xcode's swiftc; `xcode_config` from the fetched Xcode's
  version.
- **rules_apple**, patched as rules_applecross patches it (its actions' macOS execution constraint becomes a
  toolchain type that Linux satisfies; `xcrun` and `codesign` found on PATH), finds actool, ibtool, codesign and
  the rest in the forwarders' directory through `DEVELOPER_DIR` and `PATH`.
- Every action that runs a forwarder carries the toolchain's identity in its key, and is tagged `no-remote`.

First version: the booted macOS is `applejuice up`'s, started before the build, its socket given to the actions
(`--action_env=APPLEJUICE_SOCKET`); then the persistent worker starts it on the first action that needs it.

## The launcher

`applejuice up` boots macOS on the repository's tree, as Darling's lower layer, with a writable prefix of its own (an
overlay's upper layer, outside the repository, so that the repository stays as fetched), and starts `ajd` in it.
`ajrun` is each action's executable: it hands its argv, environment, working directory and descriptors to `ajd`,
which runs the tool in macOS (17 ms a call). One booted macOS serves a Bazel server, started by its first action that
needs it (a persistent worker, outside the actions' sandboxes).

## Containers: Darling's root mode for now, a stock container next (Logan, 2026-12-17)

**For now (temporary):** Darling's root mode, the mode juicebox's CI uses: the container's root user, Darling's setuid
launcher, and in Docker four flags, plus an init that reaps and a volume for the prefix:

    docker run --init --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
      --security-opt systempaths=unconfined -v <volume>:<volume> ...

Measured on a Nimbus lease: macOS booted whole (WindowServer, loginwindow; 173 processes), the launcher listening after
3 s, `xcrun --show-sdk-path` in 1 s, a first swiftc compile in 11 s.

Why not the rootless mode (a user namespace; two flags) that was the plan: it doesn't boot macOS whole, in Docker or on
the machine itself as an ordinary user. About 90 processes against root mode's 386, stuck in an early boot phase (no
WindowServer, no login), and launchd never answers the XPC lookup of `com.apple.logd`, so every `xcodebuild` (and every
`xcrun`, which asks it for the SDK) waits for ever. The same root in root mode answers in a second or two.

**The goal, committed (Logan: "ultimately i want to not need that or the flags"):** a stock container. No root, no
added capabilities, no security options. It is the next milestone after the first end-to-end build (Visor's IPA), and
nothing may come to depend on root mode in the meantime: root mode is a temporary requirement of the documentation, not
an assumption of the code. The way there:

- Darling's NonRoot mode (no namespaces at all: what a stock container allows) already runs Apple's programs one by one
  (measured: sw_vers, swiftc, actool). What it can't run is Apple's launchd, which runs only as process 1. juicebox's
  emulation presents launchd as process 1 (its pid and 1 swapped wherever a pid crosses into or out of Apple's code:
  getpid, getppid, kill, wait4, proc_info, sysctl, spawn results, darlingserver's audit tokens).
- Or the rootless mode done right: why it stalls early (above) found and fixed, which would leave a user namespace's two
  flags; and then those too.

## What a generic container must allow

To be measured and written here before 0.1: the kernel features and container privileges applehost and Darling need
(seccomp user notification or SIGSYS trapping, `prctl`, the mount namespace for Apple's root), with the exact
`docker run` / `podman run` flags. No FUSE: the APFS images are read in user space.

## What is where

rules_applejuice is Starlark, docs and tests: no compiled code and no releases of tools. Everything that runs is
juicebox's (AttilaTheFun/juicebox): Darling, applehost, mtlvk, the launcher, and `runtime/`, the Swift tools
(unxip, apfs-extract, the root maker, `applejuice`'s commands), released together as the runtime bundle that this
repository's extension fetches by sha256. juicebox's own CI image is made with the same tools.

## Not in this repository

Apple's files, ever: no xip, IPSW, SDK, framework or dyld cache in the repository, its releases, its CI's
artifacts or any registry. The README states Apple's license terms as the user's to meet (macOS and Xcode on
Apple-branded hardware).

## Measured (2026-12-17, Nimbus container leases on local/ci:6, 8 CPUs)

- **IPSW, no FUSE** (`apfs-extract`, in juicebox's runtime/): macOS 27.0.1 (26A434)'s system volume (unsealed in the IPSW: 484,021 inodes,
  22 GB, LZVN-compressed files) in 32 s; its system cryptex (sealed, LZBITMAP, the dyld caches; 7.5 GB) in 19 s and
  its app cryptex in under 1 s. Against juicebox's CI root (made through apfs-fuse): every regular file's bytes the
  same (311,248 paths; the three that differ are the ones make-root.sh changes), the cryptexes' too (9,342 paths),
  and the 82 dyld cache files the same as `ipsw extract --dyld`'s; owners, modes, sizes, link targets and times (to
  the nanosecond) the same for all 514,410 entries. juicebox's make-root.sh with apfs-extract in place of apfs-fuse
  and `ipsw extract --dyld` (which mounts through FUSE too) makes a root in 94 s from the IPSW, which boots (launchd,
  405 jobs; WindowServer, loginwindow; codesign and plutil work).
- **xip** (`unxip`, in juicebox's runtime/): Xcode 27.2 (27B52; 2,045,843,072 bytes) in 60 s: 99,964 files (9.5 GB), 29,961 directories,
  11,204 symbolic links, 26,063 hard links (each later link's "NULLcanary" placeholder checked). Against the App
  Store's Xcode 27.2 (the CI image's, which has `_MASReceipt`): 1,995 binaries differ only in their signatures (the
  App Store's are re-signed with a timestamp; the same CDHashes, every one sampled), and some SDK headers' modes
  (444 in the xip, 644 there). The code is the same.
- **The runtime** (fanotify over a boot, an Xcode Swift compile and an actool compile): of Darling's installed tree
  (683 MB, 41,762 files) only 75 files are opened (39 MB: `usr/lib/system`, the libraries juicebox's iokitd loads,
  mldr, applehost); its Linux programs (`darling`, `darlingserver`, `mldr`; `mtlvk`, the GPU's host) link only glibc,
  libstdc++, libcrypto, zlib and zstd, and mtlvk loads the host's Vulkan loader and Mesa's software driver (lavapipe,
  with libLLVM). Six files hold absolute install paths (`mldr`'s interpreter, `/opt/darling-glibc`, among them).
  Today's boot scripts (juicebox's `boot.sh`, `juicebox-ci`) also call bash, python3, `ip`, `pgrep`, `taskset`.
  So the bundle is: those Linux programs with their libraries and their own glibc and loader (the interpreter path
  written in at fetch time, the repository's absolute path, over a fixed-length placeholder), Darling's opened files
  (with a margin: its whole `usr/lib/system`, iokitd's closure), mtlvk with lavapipe and the Vulkan loader, and the
  boot logic as a Swift program instead of the scripts. A few tens of MB compressed, before mtlvk and Mesa.
- **A stock container** (2026-12-17, on a Nimbus lease: Docker 29, `ubuntu:26.04`, Docker's default seccomp profile,
  no added capabilities, not privileged, an ordinary user, no setuid): Darling's root mode can't make its UTS
  namespace (no `CAP_SYS_ADMIN`) and its rootless mode can't make a user namespace (Docker's profile refuses it).
  Its NonRoot mode works, with the prefix already a whole writable Apple root owned by the user (what the extension
  makes) and two fixes: darlingserver takes such a prefix as it is (AttilaTheFun/darlingserver#1) and applehost
  installs its own seccomp filter over a container's (AttilaTheFun/juicebox#129). Then macOS 27.0.1's `sh`, Xcode
  27.2's `swiftc` (a small program in 3 s) and `actool` (an `Assets.car`) run. (`process_vm_readv`/`writev` are
  missing on these leases' kernel, Docker or not: darlingserver's `/proc/<pid>/mem` fallback does their work.)
- **Booting macOS's own launchd in a container** (2026-12-17, the same lease: a root from the served IPSW with the
  served Xcode and a build user, made in 151 s, 46 GB). Apple's launchd refuses to run unless it is process 1
  ("launchd cannot be run directly"); Darling's own launchd had a flag for the NonRoot mode, Apple's has none. So:
  - Stock Docker (no flags): NonRoot mode boots up to launchd and stops there. Making it work means the emulation
    presenting the first process as pid 1 (launchd's pid and 1 swapped wherever a pid crosses: getpid, getppid,
    kill, wait4, proc_info, sysctl, spawn results, darlingserver's audit tokens). Not done.
  - Two flags, `--security-opt seccomp=unconfined --security-opt systempaths=unconfined` (user namespaces; a procfs
    of its own under Docker's masked paths), an ordinary user, no setuid: Darling's rootless mode, Apple's launchd as
    process 1 of its own PID namespace, the root as the overlay's read-only lower layer. macOS 27.0.1 up in 3 s, 85
    processes (loginwindow, configd, opendirectoryd). The prefix and its work directory (`<prefix>.workdir`, beside
    it) must be on one filesystem that isn't Docker's overlay: a volume (a mount of the prefix's parent).
  - Still to do for a build: Xcode's license accepted in the root (the user's own act: a setting in MODULE.bazel,
    then what `xcodebuild -license accept` writes); iokitd loads the host's libX11 (the runtime bundle carries it,
    or iokitd stops needing it without a display); `applejuice up` and the runtime static (done: built with
    `--static-swift-stdlib`, and property lists written as XML by hand, as PropertyListSerialization fails linked
    so on Linux).
