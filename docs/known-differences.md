# Known differences: Icon Composer icons

(These numbers are for juicebox's runtime 0.1.0, 2026-12-18. What has changed since, and everything else that still
differs from building on a Mac, is in [burndown.md](burndown.md).)

An app built with rules_applejuice is byte for byte the one Xcode builds on a Mac, except for one kind of file: the
raster images actool renders from an Icon Composer (`.icon`) document. actool draws those on the GPU (RenderBox, through
Metal), and juicebox runs Metal on Linux through mtlvk, metal2vulkan and lavapipe (Mesa's CPU Vulkan driver). Every
GPU operation actool's renderer was measured to use has been brought to the Mac's rounding where it could be (see
juicebox's `tools/gpu-precision/FINDINGS.md`), but a few passes still round differently.

What differs, for Visor's icon (Xcode 27.2; juicebox's runtime bundle as rules_applejuice fetches it, so without the
Mac's rcp/rsqrt tables, which no release carries; compared with Xcode's own rendering on a Mac VM, 2026-12-18):

| Rendering | Pixels that differ | By |
|---|---|---|
| iOS: the 120 px app icon (`60x60@2x`) | 54 of 14,400 | 1 in one 8-bit channel |
| iOS: the 152 px iPad icon (`76x76@2x~ipad`) | 77 of 23,104 | 1 |
| iOS: the 1024 px icon in the asset catalog, any appearance | 2,846 of 1,048,576 | 1 (88 channels by 2) |
| iOS: dark appearance | 3,563 of 1,048,576 | 1 or 2 |
| iOS: tinted appearance | 326 of 1,048,576 | 1 or 2 |
| macOS: 1024 pt @1x and 512 pt @2x | 2,599 and 2,439 of 1,048,576 | 1 or 2 |
| macOS: 256 pt @2x down to 16 pt @2x | 643, 210, 101, 51, 17 | up to 8 (128 pt), mostly 1 |
| macOS: the `.icns` members (16, 32, 128, 256 px) | 0, 4, 64, 182 | 1 to 4 |

(The images are rules_applecross's `tools/icon_flattened.py` set, rendered once by Xcode on a Mac and once by Xcode's
own actool on juicebox's mtlvk and lavapipe. With lavapipe's optional tables of a Mac's rcp/rsqrt, which a user can
make on their own Mac with juicebox's `tools/gpu-precision/sweep.swift` and point the runtime at with
`JUICEBOX_APPLE_MATH_DIR`, the iOS numbers are 54, 2,843, 3,557 and 324: almost the same.)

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
