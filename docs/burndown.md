# Burn-down: where rules_applejuice still differs from rules_apple on a Mac

The bar (Logan, 2026-12-17; [design.md](design.md)): an IPA built with rules_applejuice in an arm64 Linux container is
identical to the one rules_apple builds with Xcode on a Mac. This file lists every known way it isn't yet, and where
building with it costs more or asks more than building on a Mac. It's updated as items move. Each item says how it was
measured, where it stands and what comes next. The environment underneath (juicebox: Apple's userland on Darling, with
Metal through mtlvk and lavapipe) keeps its own list in juicebox's `docs/burndown.md`, and many items here come from
there.

Last updated 2026-12-21. Releases at that point: rules_applejuice 0.1.0 and juicebox's runtime 0.1.0 (2026-12-18).
juicebox's main is ahead of that runtime (see O1).

## Outputs: what isn't byte for byte

| # | What differs | Measured | Status, next |
|---|---|---|---|
| O1 | **Icon Composer (`.icon`) rasters**: the images actool renders on the GPU | With runtime 0.1.0, as rules_applejuice fetches it: the numbers in [known-differences.md](known-differences.md) (2026-12-18). For example, 54 of 14,400 pixels in the 120 px icon and 2,846 in the 1024 px one, mostly by 1. juicebox's main has since fixed more operations: the distance filter's sum order, rcp/rsqrt, half → unorm8 stores, vertex interpolation, and float blending into RGBA16Float. Visor's icon went from 13,176 to 9,137 differing pixels in total on juicebox's CI image (2026-12-20). The causes left are in juicebox's burndown (R1, R2, R5) | Open. Next: a runtime release carrying juicebox's main, then rules_applejuice's numbers re-measured from it and known-differences.md updated (its causes there predate the fixes) |
| O2 | **Signatures over those rasters** | They differ because O1's files do | Follows O1. The release check accepts them for now: `xcode_equivalence.py --approximate-icon-rasters` and tools/signature-check |
| — | Everything else in the IPA: code, other assets, plists and the other signatures | Identical to Xcode's on a Mac for the measured apps | Closed for what was measured (Visor, examples/ios_app) |

## What the build asks of the machine

| # | What | Now | Status, next |
|---|---|---|---|
| M1 | **A privileged container** | Darling's root mode: the container's root, `--cap-add SYS_ADMIN`, unconfined seccomp, AppArmor and system paths, an init that reaps, and a volume for the toolchain's writable layer ([README](../README.md)). A Mac needs none of this | Open. Next: a stock container, the milestone after 0.1's end-to-end build ([design.md](design.md), "Containers"; "What a generic container must allow" is still to be written) |
| M2 | **Apple's files, fetched** | From the xip and the IPSW: 2 GB + 26.6 GB to download, and 373 s to a complete tree of about 45 GB per output base (shared with `--repo_contents_cache`). The derived archive is a few GB and extracts in seconds. On a Mac, Xcode is just installed | Accepted (no redistribution). Use the derived archive in CI, kept private |
| M3 | **arm64 Linux only** | Apple's programs run natively, not emulated | By design |

## Performance against a Mac

| # | What | Measured | Status, next |
|---|---|---|---|
| P1 | **A clean build** (Visor's iOS app, 1,649 actions) | 292 s in juicebox against 190–202 s on a Mac VM (1.45–1.54×), with 1.66× the CPU (juicebox's build-time.md, 2026-12-08). One action runs close to a Mac's speed; starting processes is what costs (P2) | Open |
| P2 | **Process start** under Darling | 10–12× a Mac's `posix_spawn` (juicebox's process-start.md) | Open, in juicebox |
| P3 | **Rendering Icon Composer icons** on a CPU (lavapipe) | Visor's icon set in about 17–19 s in juicebox's CI image (2026-12-20); not measured against a Mac's GPU | To measure |

## Not measured yet

- Tests through rules_apple (`ios_unit_test`, `ios_ui_test`) and the simulator from rules_applejuice. In juicebox
  itself, XCUITest runs again with juicebox#169 (2026-12-21): its own Counter UI test passes, and so does Visor's
  `testFixtureSlashCommands`; Visor's `testFixtureScreens` shoots 11 of its 12 screens (juicebox's burndown, S1).
  Swift Testing's exit tests pass there too (S9).
- Apps other than Visor and examples/ios_app; macOS, watchOS and visionOS bundles.
- Signing with a real identity in the container.
