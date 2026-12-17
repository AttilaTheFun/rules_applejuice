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
applejuice.xcode(
    url = "file:///srv/apple/Xcode_27.2.xip",          # or https://, their own mirror
    sha256 = "…",
)
applejuice.macos(
    url = "https://updates.cdn-apple.com/…/UniversalMac_27.0.1_26A434_Restore.ipsw",
    sha256 = "…",
)
use_repo(applejuice, "applejuice")
register_toolchains("@applejuice//:all")
```

Or, instead of the two, one archive of only the files the toolchain needs (Logan, 2026-12-17):

```starlark
applejuice.toolchain(
    url = "https://artifacts.example.internal/applejuice/xcode-27.2-macos-26A434-ios.tar.zst",  # theirs, private
    sha256 = "…",
)
```

The archive is made from the first form: `bazel build @rules_applejuice//toolchain:archive` (with the xip and IPSW
configured) writes `applejuice-<xcode build>-<macos build>-<platforms>.tar.zst`. It is deterministic (entries
sorted, owners normalized, Apple's own times kept, zstd at a fixed level and no threads' framing differences), so
the same xip and IPSW always give the same bytes and sha256: a team can pin it and fetch a few GB instead of ~30 GB,
with no unpacking. What goes in:

- from Xcode, only the platforms asked for (`platforms = ["ios"]` keeps iPhoneOS, iPhoneSimulator and MacOSX, the
  host's) and the default toolchain;
- from macOS, the dyld cache (baked for applehost) and the files outside it that the toolchain's tools touch: found by
  tracing (applehost reports every path an Apple process opens, stats or maps) while the archive's own check runs,
  plus a reviewed allowlist (launchd's jobs the tools reach over XPC, their plists and data);
- the check that it is enough: the archive's target builds its test projects (a Swift and an Objective-C package,
  asset catalogs, storyboards, a Metal library, an iOS app) both from the full inputs and from the archive, and fails
  unless every output is identical. Visor's IPA is the release proof of the same.

The archive holds Apple's files: the user keeps it where only they can reach it, as the xip and IPSW themselves.
**Publishing one (a public URL, a public release, a public registry) would redistribute Apple's software, which
isn't allowed.** Its URL in MODULE.bazel is a private one (an internal artifact store, `file://`).

Bazel fetches none of these files. The extension's repository holds only their identity (the sha256s) and URLs; the
launcher fetches each file the first time an action on the machine needs it (`https://` or `file://`, the user's
URLs or a mirror), checks its sha256 before unpacking anything, and keeps the result in its store (below, "Fetching:
on demand only"). Nothing is downloaded from Apple unless the user's URL says so.

**Vendoring and offline use.** `bazel vendor` doesn't capture Apple's files: only their identity is a Bazel
repository. For a machine without network access, `applejuice fetch` fills the launcher's store ahead of time. A
vendor folder holding them, or the store, must never be committed to a repository: that would redistribute Apple's
software.

## Repositories the extension makes

Small ones only: none holds an Apple file.

| repository | from | holds |
|---|---|---|
| `applejuice_runtime` | juicebox's release (sha256-pinned) | Darling, applehost, mldr, the mtlvk host, the launcher (`ajd`, `ajrun`), `applejuice` (`unxip`, the APFS extractor, `dscbake`, make-root, up), their own libraries: juicebox's code only |
| `applejuice` | the user's MODULE.bazel | the toolchain's identity and inputs (URLs, sha256s, the license acceptance), and the toolchains: Swift, C/ObjC, linker, actool, ibtool, metal, plus the `xcode_config` rules_apple reads |

Apple's files go to the launcher's store, not to a repository: an IPSW's root and an Xcode take ~45 GB unpacked, once
per machine (not per output base).

## Fast in throwaway containers (Logan, 2026-12-17)

CI containers start empty, so whatever Bazel fetches it fetches every time. Four layers, cheapest first:

1. **Nothing at all on a fully cached build.** Apple's files are not action inputs Bazel hashes (Bazel's own Xcode
   support does the same on a Mac: actions are keyed by the Xcode version, not by Xcode's files). Every action carries
   the toolchain's identity (the archive's sha256, or the xip's and IPSW's) in its key, and the files are
   materialized on the machine only when an action actually runs there, by the launcher, on first use. A build whose
   actions all hit the remote cache never downloads or unpacks them.
2. **Already on the machine.** `applejuice.toolchain(path = "/opt/applejuice")`: when that directory holds a toolchain
   whose recorded sha256 matches, it is used in place (no copy). For a CI image built with it, or a kept volume (a
   Nimbus lease's `volumes`), or a developer's disk shared by all their workspaces.
3. **Near and compressed.** The launcher fetches the archive (a few GB of zstd) over the local network by sha256 (a
   mirror in `APPLEJUICE_MIRRORS`, the same rewrite as Bazel's downloader config, such as Nimbus' file server), and
   unpacks it with every core: seconds, not minutes.
4. **macOS already up.** The booted macOS the launcher uses comes up in about 4 s; one serves every action of the
   Bazel server.

Layer 1 makes hermeticity rest on the identity in the key, as on a Mac. The launcher refuses to run an action whose
toolchain on disk doesn't match the identity it was keyed with.

## Fetching: on demand only (Logan, 2026-12-17)

One mode. Apple's files are fetched and unpacked on the machine the first time an action there needs them, never at
Bazel's fetch time, and never as action inputs. Its conditions (Manager's, accepted):

1. **The store is content-addressed and checked.** An entry is `<store>/<identity>/` (the identity is made of the
   inputs' sha256s). It is made in `<store>/.tmp-<random>/`: each input fetched to a file there and its sha256
   checked before anything is unpacked from it; unpacked; `complete` written last (the identity, every input's
   sha256, the runtime's version); then renamed into place in one `rename(2)`. A first use on a machine takes an
   exclusive `flock` on `<store>/<identity>.lock` while it makes the entry; others wait on it and then find the entry
   complete. An entry without `complete`, or whose `complete` names another identity, is never used: it is removed
   and made again. A `path` toolchain is used only if its `complete` names the identity the actions were keyed with.
2. **How fetching reaches the network under Bazel's sandbox.** No action fetches. Each Apple tool's action runs
   `ajrun`, which only talks to the launcher over a Unix socket. The launcher is a Bazel persistent worker
   (multiplex), so Bazel starts it outside the actions' sandboxes and keeps it for the server's life: it has the
   machine's network and disk, makes the store entry on first use, and keeps macOS booted. The actions stay
   sandboxed (linux-sandbox, measured in spike 1); their inputs and outputs are Bazel's, as for any worker.
   Remote execution works where the executors are arm64 Linux with the runtime: each executor's worker makes its own
   store entry from the mirrors (or uses a `path` one baked into the executor's image), and since actions are keyed
   by identity, results are shared through the remote cache as for any action.
3. **Offline machines: a pre-seed, not a mode.** `applejuice fetch <inputs>` (the runtime's command) fills the store
   ahead of time, from the same URLs or a local copy, with the same checks; a machine with the entry complete never
   goes to the network. A CI image or a kept volume can carry a store that way (the `path` form uses one in place).
4. **No Apple bytes in Bazel's outputs or cache from this repository: only identities.** Apple's files are never
   action inputs or outputs, and the launcher's store is outside Bazel. The two places Apple's bytes can appear are the
   user's: their own build's outputs hold what Xcode puts in a product on a Mac too (a Swift runtime library copied
   into an app, say); and `@rules_applejuice//toolchain:archive`, whose output *is* Apple's files, is tagged
   `no-remote`, `no-cache` and `no-remote-cache`, so it never enters a shared cache.
5. **Xcode's license is the user's to accept**: `applejuice.xcode(accept_xcode_license = True)`, never a default;
   without it the extension fails and says so.

## The store and the launcher (from what a stock container allows)

A stock container allows Darling only its NonRoot mode, which mounts nothing: the prefix must already be a whole,
writable Apple root owned by the user (measured, below). So the toolchain's unpacked form *is* that prefix:

    $APPLEJUICE_STORE (default ~/.cache/applejuice)/<identity>/
        root/          Apple's root: the IPSW's system volume and cryptexes, Xcode.app in root/Applications, the
                       baked dyld cache, juicebox's edits (its LaunchDaemons, the mount stub, the setup-done mark);
                       the user's own files, written once by `applejuice materialize`, then the prefix of every boot
        complete       written last: the identity, the inputs' sha256s, the runtime's version (nothing is used
                       without it; a half-made root is removed and made again)
        lock           one boot at a time on a root

`applejuice` (Swift, in the runtime bundle) does the launcher's work:

- `applejuice materialize <inputs.json>`: the store entry, made once per machine: each input fetched (its URLs, or
  a mirror from `APPLEJUICE_MIRRORS`, the same rewrite as Bazel's downloader config) and checked against its
  sha256, then unpacked in place (unxip; the IPSW's DMGs out of its zip, AEA-decrypted, apfs-extract) and edited
  as juicebox's make-root.sh edits a root. A `toolchain` archive is only unpacked; a `path` is only checked.
- `applejuice up`: macOS booted on the root (Darling's NonRoot mode, `DARLING_LOWER_PATH` set so the prefix is
  taken as it is) with `ajd` in it; what boot.sh and `juicebox-ci up` do today, without bash, python3, `ip`,
  `pgrep` or `taskset`. Mutable state (`private/var/tmp`, `private/tmp`, the build user's home) is reset at each
  boot, so a boot doesn't see the last one's leftovers.
- `ajrun <tool> <args>`: the action's executable (17 ms a call): its argv, environment, working directory and
  descriptors to `ajd`, which runs the tool in macOS; `applejuice up` (and `materialize`) first if nothing answers.
  It refuses to run when the root's identity isn't the action's.

## Running a tool

Every action's executable is a small wrapper (`ajrun`) that hands its argv, environment, working directory and file
descriptors to `ajd`, the launcher inside a booted macOS, which forks and execs the tool there (17 ms a call,
measured 2026-12-16). One booted macOS serves a Bazel output base: started by the first action that needs it,
keyed by the three repositories' hashes, stopped when Bazel's server goes. Bazel's sandbox paths resolve in macOS
because Apple's root maps Linux's `/` (`/Volumes/SystemRoot`).

Hermeticity: an action sees only its declared inputs, the three repositories and its own outputs. Every compile is
given an explicit, declared module cache (Clang's and Swift's), never `~/.cache` or macOS's `/var/folders`.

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
