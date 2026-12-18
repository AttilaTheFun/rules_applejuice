# Known differences: Icon Composer icons

An app built with rules_applejuice is byte for byte the one Xcode builds on a Mac, except for one kind of file: the
raster images actool renders from an Icon Composer (`.icon`) document. actool draws those on the GPU (RenderBox, through
Metal), and juicebox runs Metal on Linux through mtlvk, metal2vulkan and lavapipe (Mesa's CPU Vulkan driver). Every
GPU operation actool's renderer was measured to use has been brought to the Mac's rounding where it could be (see
juicebox's `tools/gpu-precision/FINDINGS.md`), but a few passes still round differently.

What differs, for Visor's icon (Xcode 27.2, compared with a Nimbus macOS VM, 2026-12-18):

| Rendering | Pixels that differ | By |
|---|---|---|
| The 120 px app icon (`Visor60x60@2x.png`) | 54 of 14,400 | 1 in one 8-bit channel |
| The 1024 px icon in the asset catalog, any appearance | 2,843 of 1,048,576 | 1 (88 channels by 2) |
| Dark appearance | 3,557 of 1,048,576 | 1 or 2 |
| Tinted appearance | 324 of 1,048,576 | 1 or 2 |

Their causes, as far as they are known:

- **Blending into 8-bit single-channel (R8Unorm) targets.** A Mac blends in half precision from the shader's half
  value; lavapipe converts the source to a byte first and blends in 8-bit fixed point. RenderBox's mask pass blends
  into R8Unorm, and about a third of the 1024 px image's differing pixels lie where that mask differs. (Four-channel
  8-bit targets already blend as a Mac does.)
- **RenderBox's distance filter.** Its first pass differs in a few hundred pixels on the shapes' edges, and the
  jump-flood passes after it carry that further; every operation in it, measured alone, now matches a Mac.

Everything else in the app (the other assets, code, signatures over them) is identical. The release check therefore
compares Icon Composer rasters approximately (`xcode_equivalence.py --approximate-icon-rasters`) and accepts the
signatures over them; every other file must match exactly.
