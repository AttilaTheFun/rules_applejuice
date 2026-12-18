# signature-check

The last step of rules_applejuice's release check (.github/workflows/release.yml). An app built with rules_applejuice
may differ from Xcode's on a Mac only by Icon Composer rasters (docs/known-differences.md) and the signatures over them.
rules_applecross's `xcode_equivalence.py --approximate-icon-rasters` accepts the rasters; this checks the rest:

    swift run signature-check --accepted <path>... <Xcode's app, unpacked> <ours, unpacked>

`--accepted` names the files the approximate comparison accepted (those its strict run reports and its approximate run
doesn't). Every other file must be byte for byte Xcode's, except a `_CodeSignature/CodeResources` that differs only in
those files' entries (`files`, `files2`) and a Mach-O whose bytes before its code signature are the same (the
signature at the same offset; its size and `__LINKEDIT`'s may differ). Exits 1 otherwise, saying which file and why.

Visor's iPhone app (2026-12-18, against the Mac's plain Xcode 27.2 build): 24 files, 19 identical, 5 differing only as
allowed (Assets.car and the two icon PNGs; CodeResources over them; the executable's signature).
