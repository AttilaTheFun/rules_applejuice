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
- Apple's files are fetched on demand: the first action on a machine fetches and unpacks them into a store (about two
  minutes), and later ones use it. A build whose actions all hit a remote cache fetches nothing. For a machine without
  network access, `applejuice fetch` fills the store ahead of time.
- `bazel vendor` doesn't capture Apple's files (only their identity is a Bazel repository): for offline use, run
  `applejuice fetch`. Never commit a vendor folder or the store that holds them, and never publish a toolchain
  archive made from them: either would redistribute Apple's software. Keep their URLs private (an internal store, or
  `file://`).
- Xcode's and macOS's license terms are yours to meet, as on a Mac: Apple's software licensed for Apple-branded
  hardware. Xcode's license is accepted by you, in your MODULE.bazel, never by default.
